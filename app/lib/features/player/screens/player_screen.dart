import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart' show Icons;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iptv_domain/iptv_domain.dart';

import '../../../app/app_state.dart';
import '../../../app/daily_sync.dart';
import '../../../app/di/infrastructure_providers.dart';
import '../../../app/di/repository_providers.dart';
import '../../../app/platform/diagnostic_log.dart';
import '../../../app/platform/external_player.dart';
import '../../../app/platform/window_fullscreen.dart';
import '../../../design_system/components/aero_button.dart';
import '../../../design_system/components/aero_canvas.dart';
import '../../../design_system/components/aero_menu.dart';
import '../../../design_system/components/aero_states.dart';
import '../../../design_system/components/subtitle_text.dart';
import '../../../design_system/glass/glass_panel.dart';
import '../../../design_system/tokens/aero_tokens.dart';
import '../../../focus/focus_frame.dart';
import '../../../focus/dpad_shortcuts.dart';
import '../../../focus/focus_guard.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../../l10n/language_names.dart';
import '../playback_time.dart';
import '../player_target.dart';
import '../widgets/ear_sync_sheet.dart';
import '../widgets/episode_picker.dart';
import '../widgets/subtitle_search_sheet.dart';

const Duration _overlayDuration = Duration(seconds: 5);
const Duration _noticeDuration = Duration(seconds: 4);

/// Répliques de référence relevées avant de calculer le décalage, et part
/// d'entre elles qu'il doit expliquer pour être appliqué.
const int _syncCues = 12;
const double _syncConfidence = 0.6;

/// Au bout de ce temps de lecture, une tentative conclut avec ce qu'elle a,
/// s'il y a au moins [_syncMinCues] répliques. Trois tentatives au plus.
const Duration _syncTimeout = Duration(minutes: 4);
const int _syncMinCues = 6;
const int _syncAttempts = 3;
const Duration _syncTick = Duration(seconds: 1);

/// Le temps de lire l'échec du recalage, une phrase de plus qu'une notice.
const Duration _syncNoticeDuration = Duration(seconds: 7);

/// Une fois le sous-titre calé sur la piste du flux, une correction ne
/// s'applique qu'au-delà de cet écart : les décalages y sont comptés au
/// dixième de seconde.
const Duration _trackRefine = Duration(milliseconds: 200);

/// Une correction plus grande se signale, comme le premier recalage ; les
/// plus petites passent sans bruit.
const Duration _syncNoticeGap = Duration(milliseconds: 500);

/// Écart relatif à partir duquel deux cadences d'images diffèrent.
const double _fpsTolerance = 0.001;

/// Statut de DeepL quand le quota de la clé est atteint.
const int _deeplQuotaStatus = 456;

/// Attente avant de recharger un sous-titre gardé : la session choisit
/// d'abord les pistes du flux, à l'arrivée des pistes.
const Duration _restoreDelay = Duration(milliseconds: 800);
const Duration _seekStep = Duration(seconds: 30);

/// Attente avant d'appliquer un saut : plusieurs appuis n'en font qu'un.
const Duration _seekDelay = Duration(milliseconds: 350);

/// Temps laissé au moteur pour rejoindre la position demandée.
const Duration _seekSettle = Duration(seconds: 4);

/// Le moteur s'arrête sur une image clé, parfois à quelques secondes de la cible.
const Duration _seekTolerance = Duration(seconds: 6);

/// Une fin de film atteinte d'un saut fermerait le lecteur par surprise.
const Duration _seekEndMargin = Duration(seconds: 1);

/// Code renvoyé par les panneaux quand toutes les connexions sont occupées.
const int _connectionsFull = 458;

/// Un panneau met un moment à libérer une connexion fermée : après un changement
/// de chaîne, un compte limité à une connexion serait refusé sans raison.
const int _maxConnectionRetries = 3;
const Duration _connectionRetryDelay = Duration(seconds: 3);

/// Durée d'affichage de « Passer l'intro » et d'« Épisode suivant », depuis le
/// début du passage ou l'ouverture des commandes.
const Duration _promptDuration = Duration(seconds: 7);

/// Après un recalage automatique impossible, « Synchroniser à l'oreille »
/// reste proposé sur la vidéo pendant ce temps.
const Duration _earOfferDuration = Duration(seconds: 10);

const double _maxVolume = 100;
const double _seekBarHeight = 36;

String _two(int number) => number.toString().padLeft(2, '0');

String _timeOfDay(DateTime time) => '${_two(time.hour)}:${_two(time.minute)}';

/// Action proposée sur la vidéo, sans ouvrir les commandes.
/// Bouton posé sur la vidéo, commandes fermées.
enum _VideoAction { skipIntro, nextEpisode, syncByEar }

/// Écran de lecture.
///
/// Il possède le moteur vidéo : quitter l'écran libère libmpv et ses tampons.
class PlayerScreen extends ConsumerStatefulWidget {
  const PlayerScreen({required this.target, super.key});

  final PlayerTarget target;

  @override
  ConsumerState<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends ConsumerState<PlayerScreen> {
  late final PlaybackEngine _engine = ref.read(playbackEngineFactoryProvider)();
  late final PlaybackSession _session = PlaybackSession(
    engine: _engine,
    progress: ref.read(watchProgressRepositoryProvider),
    onSubtitleFailure: (failure) {
      if (mounted) unawaited(_onTranslationFailed(failure));
    },
  );
  final FocusNode _rootNode = FocusNode(debugLabel: 'Player');
  final FocusNode _firstAction = FocusNode(debugLabel: 'PlayerAction');
  final FocusNode _seekNode = FocusNode(debugLabel: 'PlayerSeekBar');

  /// Bouton « Passer l'intro » ou « Épisode suivant » posé sur la vidéo.
  final FocusNode _promptNode = FocusNode(debugLabel: 'PlayerPrompt');

  /// Distinct de [_firstAction] : un nœud repris par un autre bouton garde son
  /// focus sans le signaler, et le nouveau bouton n'afficherait pas son halo.
  final FocusNode _failureAction = FocusNode(debugLabel: 'PlayerFailure');
  final WindowFullscreen? _fullscreen = Platform.isWindows
      ? WindowFullscreen()
      : null;

  /// Sous-titre affiché. Une réplique ne reconstruit pas le reste de l'écran.
  final ValueNotifier<String> _cue = ValueNotifier('');
  StreamSubscription<PlaybackState>? _states;
  StreamSubscription<String>? _cues;
  Timer? _hideTimer;
  Timer? _noticeTimer;
  Timer? _seekTimer;
  Timer? _retryTimer;
  PlaybackState _state = const PlaybackState();

  /// Un sous-titre téléchargé s'affiche, avec ce décalage.
  bool _externalSubtitle = false;
  Duration _subtitleDelay = Duration.zero;

  /// Répliques du sous-titre téléchargé, et la remise à l'échelle de leurs
  /// horaires quand il suit une autre cadence que la vidéo.
  List<SubtitleCue>? _externalCues;
  double _externalScale = 1;

  /// Le sous-titre gardé de la lecture précédente a été recherché.
  bool _subtitleRestored = false;

  /// Répliques de la piste du flux qui sert à recaler un sous-titre
  /// téléchargé, et décalage réglé à la main, qui l'emporte.
  StreamSubscription<Duration>? _referenceCues;
  bool _manualDelay = false;

  /// Synchronisation en cours : une mention discrète le dit à l'écran.
  bool _syncing = false;

  /// Compte le temps de lecture de la synchronisation, pauses exclues.
  Timer? _syncClock;

  /// Synchronisation sur la voix du film, quand le flux n'a pas de piste de
  /// texte, ou qu'elle n'a pas suffi.
  SpeechSyncSession? _speechSync;

  /// Bilan du dernier recalage automatique, montré avec le décalage : sur la
  /// piste de texte, ou sur la voix.
  Duration? _trackSyncOffset;
  SpeechSyncReport? _speechReport;
  bool _searchOpen = false;

  /// Position visée, affichée tant que le moteur ne l'a pas rejointe.
  Duration? _seekTarget;
  bool _seekSent = false;
  bool _overlayVisible = true;

  /// La surcouche s'ouvre sur la barre de temps, après un saut.
  bool _focusSeekBar = false;

  /// La fin du film a déjà demandé le retour à l'écran précédent.
  bool _closing = false;

  /// Épisode qui suit, connu peu après l'ouverture.
  PlayerTarget? _next;
  bool _introSkipped = false;

  /// Intro et générique, connus quand une source les donne. Sans eux, aucun
  /// bouton n'est proposé.
  MediaSegments _segments = MediaSegments.none;
  bool _segmentsRequested = false;

  /// Bouton proposé, pendant [_promptDuration].
  _VideoAction? _prompt;
  Timer? _promptTimer;

  /// « Synchroniser à l'oreille » proposé sur la vidéo, après un échec.
  bool _earOffer = false;

  /// Vérification d'un sous-titre repris d'une lecture précédente : elle ne
  /// s'annonce pas, et ne se signale que si elle change le décalage.
  bool _verifying = false;
  Timer? _earOfferTimer;

  /// Passage où se trouvait la lecture au dernier état reçu.
  _VideoAction? _lastSegment;

  /// Flux en cours, interrogé directement si son ouverture échoue.
  ResolvedStream? _stream;

  /// Réponse du serveur à ce flux, connue seulement après un échec.
  StreamProbeResult? _serverAnswer;

  /// Entre un échec et son explication : un nouvel essai est peut-être en cours.
  bool _explaining = false;
  int _connectionRetries = 0;
  double _volume = _maxVolume;
  String? _notice;

  /// Issue d'une synchronisation, quand les commandes sont cachées : elle
  /// s'affiche à la place de la mention, le temps de la lire.
  ({IconData icon, String text})? _syncOutcome;
  Timer? _syncOutcomeTimer;
  late final AppLifecycleListener _lifecycle;

  /// Lu dès l'ouverture : `dispose` ne peut plus lire les fournisseurs.
  late final WatchedRevision _watched = ref.read(
    watchedRevisionProvider.notifier,
  );

  /// La synchronisation quotidienne attend la fermeture du lecteur.
  late final OpenPlayers _openPlayers = ref.read(openPlayersProvider.notifier);

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onStateChange: _onLifecycle);
    _watched;
    // Un fournisseur ne change pas pendant la construction de l'écran.
    unawaited(Future.microtask(_openPlayers.opened));
    _states = _session.states.listen(_onState);
    _cues = _session.subtitleCues.listen((text) => _cue.value = text);
    // La clé DeepL sort du coffre de façon asynchrone, parfois après ce point.
    ref.listenManual(
      subtitleTranslatorProvider,
      (_, translator) => _session.translator = translator,
      fireImmediately: true,
    );
    unawaited(_start());
    unawaited(_findNext());
    _scheduleHide();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _hideTimer?.cancel();
    _noticeTimer?.cancel();
    _syncOutcomeTimer?.cancel();
    _seekTimer?.cancel();
    _retryTimer?.cancel();
    _promptTimer?.cancel();
    _earOfferTimer?.cancel();
    unawaited(_referenceCues?.cancel());
    _syncClock?.cancel();
    _speechSync?.stop();
    _fullscreen?.exit();
    unawaited(_states?.cancel());
    unawaited(_cues?.cancel());
    // La position finale enregistrée, l'accueil et la fiche se mettent à
    // jour, sans attendre la libération du moteur, parfois lente. La
    // synchronisation quotidienne, elle, attend le moteur libéré.
    unawaited(
      _session.close(onSaved: _watched.bump).whenComplete(_openPlayers.closed),
    );
    _cue.dispose();
    _rootNode.dispose();
    _firstAction.dispose();
    _seekNode.dispose();
    _promptNode.dispose();
    _failureAction.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    final target = widget.target;
    final item = target.item;
    final settings = ref.read(settingsProvider);
    try {
      final stream = await ref.read(resolveStreamUrlProvider)(
        item.sourceId,
        item.locator,
      );
      _stream = stream;
      await _session.play(
        PlaybackRequest(
          stream: stream,
          isLive: target.isLive,
          liveDelaySeconds: settings.liveDelaySeconds,
          startAt: target.resumeAt,
        ),
        item,
        preferredLanguage: settings.languageCode,
      );
    } on Failure {
      if (mounted) _apply(const PlaybackState(status: PlaybackStatus.failed));
    }
  }

  /// Sans lui, le lecteur reste utilisable : le bouton n'apparaît simplement pas.
  Future<void> _findNext() async {
    try {
      final next = await widget.target.next?.call(ref);
      if (!mounted || next == null) return;
      setState(() => _next = next);
      // Connu pendant le générique, l'épisode suivant s'y propose aussitôt.
      _followSegments();
    } on Failure {
      return;
    }
  }

  void _onState(PlaybackState state) {
    if (!mounted) return;
    final finished = state.status == PlaybackStatus.ended;
    _apply(state);
    if (!finished || widget.target.isLive || _closing) return;
    // Le moteur émet encore des états après la fin : chaque retour de plus
    // remonterait l'accueil, jusqu'à quitter l'application.
    _closing = true;
    Navigator.of(context).pop();
  }

  /// En cas d'échec, le bouton du message est la seule issue : il reçoit le
  /// focus, et la surcouche disparue ne doit plus le reprendre.
  void _apply(PlaybackState state) {
    final failedNow =
        state.status == PlaybackStatus.failed &&
        _state.status != PlaybackStatus.failed;
    final target = _seekTarget;
    final reached =
        _seekSent &&
        target != null &&
        (state.position - target).abs() < _seekTolerance;
    if (reached) _seekTimer?.cancel();
    if (!_subtitleRestored && state.tracksReady) {
      _subtitleRestored = true;
      unawaited(_restoreSubtitle());
    }
    setState(() {
      _state = state;
      if (reached) _seekTarget = null;
      _explaining = state.status == PlaybackStatus.failed && _explaining;
      if (failedNow) _explaining = true;
    });
    _requestSegments(state);
    _followSegments();
    if (!failedNow) return;
    _hideTimer?.cancel();
    unawaited(_askServer());
  }

  /// mpv ne dit que « Failed to open », et FFmpeg ne journalise même pas un
  /// refus 401 : seul le serveur peut donner la raison d'un échec.
  Future<void> _askServer() async {
    final stream = _stream;
    final answer = stream == null
        ? null
        : await ref.read(streamProbeProvider).probe(stream);
    if (!mounted) return;
    if (answer?.status == _connectionsFull &&
        _connectionRetries < _maxConnectionRetries) {
      _connectionRetries++;
      _retryTimer = Timer(_connectionRetryDelay, () {
        _scheduleHide();
        unawaited(_start());
      });
      return;
    }
    setState(() {
      _serverAnswer = answer;
      _explaining = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _failureAction.requestFocus();
    });
  }

  /// Réponse du serveur, sans l'adresse complète : elle contient le mot de passe.
  String? _describeAnswer(AppLocalizations l10n) {
    final answer = _serverAnswer;
    if (answer == null) return null;
    final status = answer.status;
    if (status == null) return l10n.playerServerSilent;
    final parts = [
      'HTTP $status',
      if (answer.isVideo == false) 'page web',
      if (answer.redirectedTo != null) answer.redirectedTo!,
    ];
    return l10n.playerServerAnswer(parts.join(', '));
  }

  void _showOverlay({bool onSeekBar = false}) {
    // Ouvrir les commandes pendant l'intro ou le générique repropose le bouton.
    final segment = _segmentAction;
    if (segment != null) _propose(segment);
    setState(() {
      _overlayVisible = true;
      _focusSeekBar = onSeekBar;
    });
    (onSeekBar ? _seekNode : _firstAction).requestFocus();
    _scheduleHide();
  }

  /// Sous Windows, un clic sur la vidéo fait réapparaître les commandes.
  void _onVideoTap() {
    if (_state.status == PlaybackStatus.failed) return;
    _overlayVisible ? _scheduleHide() : _showOverlay();
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    _hideTimer = Timer(_overlayDuration, () {
      if (!mounted || _state.status == PlaybackStatus.paused) return;
      // Un menu ouvert par-dessus (audio, sous-titres, version) garde les
      // commandes : à sa fermeture, le focus retrouve le bouton qui l'a ouvert.
      if (!(ModalRoute.isCurrentOf(context) ?? true)) {
        _scheduleHide();
        return;
      }
      _hideOverlay();
    });
  }

  /// Ferme les commandes. Le focus va au bouton posé sur la vidéo s'il y en a
  /// un, pour que la validation l'active en le montrant.
  void _hideOverlay() {
    _hideTimer?.cancel();
    setState(() => _overlayVisible = false);
    _rootNode.requestFocus();
    _focusPrompt();
  }

  /// Retour ferme d'abord ce qui est ouvert : les commandes, puis le bouton
  /// posé sur la vidéo. Faux s'il n'y avait rien : Retour quitte alors.
  bool _closeOpenLayer() {
    if (_state.status == PlaybackStatus.failed) return false;
    if (_overlayVisible) {
      _hideOverlay();
      return true;
    }
    if (_floatingAction case final action?) {
      if (action == _VideoAction.syncByEar) {
        _withdrawEarOffer();
      } else {
        _withdraw();
      }
      _rootNode.requestFocus();
      return true;
    }
    return false;
  }

  /// Faux tant qu'un Retour a quelque chose à fermer avant de quitter.
  bool get _canLeave =>
      _state.status == PlaybackStatus.failed ||
      (!_overlayVisible && _floatingAction == null);

  /// Donne le focus au bouton posé sur la vidéo, une fois dessiné.
  void _focusPrompt() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _floatingAction != null && _promptNode.context != null) {
        _promptNode.requestFocus();
      }
    });
  }

  /// Issue d'une synchronisation : une notice si les commandes sont ouvertes,
  /// sinon une mention discrète, sans ouvrir les commandes sur la vidéo.
  void _showSyncOutcome(
    String text, {
    IconData icon = Icons.check_rounded,
    Duration duration = _noticeDuration,
  }) {
    if (_overlayVisible) {
      _showNotice(text, duration: duration);
      return;
    }
    _syncOutcomeTimer?.cancel();
    setState(() => _syncOutcome = (icon: icon, text: text));
    _syncOutcomeTimer = Timer(duration, () {
      if (mounted) setState(() => _syncOutcome = null);
    });
  }

  void _showNotice(String text, {Duration duration = _noticeDuration}) {
    _noticeTimer?.cancel();
    setState(() => _notice = text);
    _scheduleHide();
    _noticeTimer = Timer(duration, () {
      if (mounted) setState(() => _notice = null);
    });
  }

  /// L'application passe au second plan, touche Accueil par exemple : la
  /// position s'enregistre aussitôt, car Android peut l'arrêter sans prévenir.
  /// Sur TV, la lecture se met aussi en pause, pour ne pas garder occupée la
  /// connexion de l'abonnement.
  void _onLifecycle(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed ||
        state == AppLifecycleState.inactive) {
      return;
    }
    unawaited(_session.saveNow());
    if (Platform.isAndroid &&
        state != AppLifecycleState.detached &&
        _state.status == PlaybackStatus.playing) {
      unawaited(_engine.pause());
    }
  }

  void _togglePlay() {
    _scheduleHide();
    if (_state.status == PlaybackStatus.paused) {
      unawaited(_engine.play());
    } else {
      unawaited(_engine.pause());
    }
  }

  /// Les sauts s'additionnent : le moteur n'a pas encore rejoint le précédent.
  void _seekBy(Duration offset) =>
      _seekTo((_seekTarget ?? _state.position) + offset);

  void _seekTo(Duration position) {
    final last = _state.duration - _seekEndMargin;
    final target = position > last ? last : position;
    _scheduleHide();
    _seekSent = false;
    setState(
      () => _seekTarget = target < Duration.zero ? Duration.zero : target,
    );
    _seekTimer?.cancel();
    _seekTimer = Timer(_seekDelay, _applySeek);
  }

  void _applySeek() {
    final target = _seekTarget;
    if (target == null) return;
    _seekSent = true;
    unawaited(_engine.seek(target));
    _seekTimer = Timer(_seekSettle, () {
      if (mounted) setState(() => _seekTarget = null);
    });
  }

  /// Les passages ne se cherchent qu'une fois la durée connue : elle départage
  /// deux montages, et les chapitres du fichier ne sont pas lus avant.
  void _requestSegments(PlaybackState state) {
    if (_segmentsRequested ||
        widget.target.isLive ||
        state.duration <= Duration.zero) {
      return;
    }
    _segmentsRequested = true;
    unawaited(_loadSegments(state.duration));
  }

  /// Sans réponse, la lecture continue simplement sans bouton.
  Future<void> _loadSegments(Duration duration) async {
    SegmentQuery? query;
    try {
      query = await _segmentQuery(duration);
    } on Object {
      // Les chapitres du fichier restent utilisables sans le catalogue.
      query = null;
    }
    try {
      final segments = await ref.read(findMediaSegmentsProvider)(
        _engine,
        duration,
        query: query,
      );
      if (!mounted) return;
      setState(() => _segments = segments);
      _followSegments();
    } on Object {
      return;
    }
  }

  /// Seul un épisode retrouvé dans le catalogue s'identifie auprès des bases :
  /// d'un film, seuls les chapitres comptent.
  Future<SegmentQuery?> _segmentQuery(Duration duration) async {
    final item = widget.target.item;
    if (item.kind != ContentKind.series) return null;
    final catalog = ref.read(catalogRepositoryProvider);
    final found = await catalog.episodeByContentKey(
      item.sourceId,
      item.contentKey,
    );
    if (found == null) return null;
    final (series, episode) = found;
    return SegmentQuery(
      title: series.title,
      year: series.year,
      season: episode.season,
      episode: episode.number,
      tmdbId: await catalog.tmdbIdOfEpisode(item.sourceId, item.contentKey),
      duration: duration,
    );
  }

  /// Passage en cours de lecture, s'il appelle un bouton.
  _VideoAction? get _segmentAction {
    final started =
        _state.status == PlaybackStatus.playing ||
        _state.status == PlaybackStatus.paused;
    if (!started || widget.target.isLive) return null;
    final position = _state.position;
    final duration = _state.duration;
    final credits = _segments.credits;
    if (_next != null &&
        credits != null &&
        credits.contains(position, duration)) {
      return _VideoAction.nextEpisode;
    }
    final intro = _segments.intro;
    if (!_introSkipped && intro != null && intro.contains(position, duration)) {
      return _VideoAction.skipIntro;
    }
    return null;
  }

  /// Bouton affiché en ce moment : celui du passage en cours, pendant les
  /// [_promptDuration] qui suivent son début ou l'ouverture des commandes.
  _VideoAction? get _shownAction {
    final segment = _segmentAction;
    return segment != null && segment == _prompt ? segment : null;
  }

  /// En entrant dans l'intro ou le générique, le bouton se propose seul.
  void _followSegments() {
    final segment = _segmentAction;
    if (segment == _lastSegment) return;
    _lastSegment = segment;
    if (segment != null) {
      _propose(segment);
    } else if (_prompt != null) {
      _withdraw();
    }
  }

  void _propose(_VideoAction action) {
    _promptTimer?.cancel();
    setState(() => _prompt = action);
    if (!_overlayVisible) _focusPrompt();
    _promptTimer = Timer(_promptDuration, () {
      if (mounted) _withdraw();
    });
  }

  void _withdraw() {
    _promptTimer?.cancel();
    setState(() => _prompt = null);
  }

  void _skipIntro() {
    final intro = _segments.intro;
    if (intro == null) return;
    _promptTimer?.cancel();
    setState(() {
      _introSkipped = true;
      _prompt = null;
    });
    _seekTo(intro.endIn(_state.duration));
  }

  void _openNext() {
    final next = _next;
    if (next == null) return;
    unawaited(Navigator.of(context).pushReplacement(playerRoute(next)));
  }

  /// Commandes fermées, le bouton reste posé sur la vidéo : celui du passage
  /// en cours, sinon la synchro à l'oreille proposée après un échec.
  _VideoAction? get _floatingAction => _overlayVisible
      ? null
      : _shownAction ?? (_earOffer ? _VideoAction.syncByEar : null);

  void _run(_VideoAction action) => switch (action) {
    _VideoAction.skipIntro => _skipIntro(),
    _VideoAction.nextEpisode => _openNext(),
    _VideoAction.syncByEar => _acceptEarOffer(),
  };

  /// Propose « Synchroniser à l'oreille » sur la vidéo, sans ouvrir les
  /// commandes : OK l'ouvre, Retour ou le temps le retirent.
  void _offerEarSync() {
    _earOfferTimer?.cancel();
    setState(() => _earOffer = true);
    if (!_overlayVisible) _focusPrompt();
    _earOfferTimer = Timer(_earOfferDuration, () {
      if (mounted) _withdrawEarOffer();
    });
  }

  void _withdrawEarOffer() {
    _earOfferTimer?.cancel();
    if (_earOffer) setState(() => _earOffer = false);
  }

  void _acceptEarOffer() {
    _withdrawEarOffer();
    _rootNode.requestFocus();
    unawaited(_syncByEar());
  }

  void _setVolume(double level) {
    _scheduleHide();
    setState(() => _volume = level.clamp(0, _maxVolume));
    unawaited(_engine.setVolume(_volume));
  }

  void _toggleFullscreen() {
    _scheduleHide();
    setState(() => _fullscreen?.toggle());
  }

  Future<void> _chooseVersion() async {
    final load = widget.target.versions;
    if (load == null) return;
    final l10n = context.l10n;
    final navigator = Navigator.of(context);
    final versions = await load(ref, context);
    if (!mounted) return;
    if (versions.length < 2) {
      _showNotice(l10n.playerNoOtherVersion);
      return;
    }
    final choice = await showAeroMenu(
      context,
      title: l10n.playerVersion,
      options: [for (final version in versions) version.label],
    );
    if (choice == null || !mounted) return;
    final target = await versions[choice].open();
    if (!mounted) return;
    if (target == null) {
      _showNotice(l10n.playerVersionMissing);
      return;
    }
    await navigator.pushReplacement(
      playerRoute(
        widget.target.isLive ? target : target.resumingAt(_state.position),
      ),
    );
  }

  /// Ouvre le choix des épisodes de la série, sur l'épisode en cours.
  Future<void> _chooseEpisode() async {
    final load = widget.target.episodes;
    if (load == null) return;
    final navigator = Navigator.of(context);
    final sourceId = widget.target.item.sourceId;
    // La barre de l'épisode en cours part de sa position du moment.
    await _session.saveNow();
    final found = await load(ref);
    if (!mounted || found == null) return;
    final seen = SeriesProgress(
      await ref
          .read(watchProgressRepositoryProvider)
          .progressOf(sourceId, found.series.groupingKey),
    );
    if (!mounted) return;
    final picked = await showEpisodePicker(
      context,
      series: found.series,
      seasons: found.seasons,
      current: found.current,
      seen: seen,
    );
    if (picked == null ||
        !mounted ||
        picked.contentKey == found.current.contentKey) {
      return;
    }
    await navigator.pushReplacement(
      playerRoute(episodeTarget(sourceId, found.series, picked, seen)),
    );
  }

  Future<void> _openExternally() async {
    final l10n = context.l10n;
    final item = widget.target.item;
    try {
      final stream = await ref.read(resolveStreamUrlProvider)(
        item.sourceId,
        item.locator,
      );
      final opened = await ExternalPlayer.open(stream.url, title: item.title);
      if (!mounted) return;
      if (opened) {
        await _engine.pause();
      } else {
        _showNotice(l10n.playerExternalMissing);
      }
    } on Failure {
      if (mounted) _showNotice(l10n.playerExternalMissing);
    }
  }

  Future<void> _chooseAudio() async {
    final tracks = _state.audioTracks;
    final l10n = context.l10n;
    final choice = await showAeroMenu(
      context,
      title: l10n.playerAudio,
      options: [
        for (final (index, track) in tracks.indexed)
          _audioLabel(l10n, index, track),
      ],
    );
    if (choice != null) await _engine.selectAudio(tracks[choice]);
  }

  /// Pistes du flux, puis « Traduire » s'il y a une clé DeepL et du texte à
  /// traduire, et toujours « Rechercher des sous-titres ». Un sous-titre
  /// téléchargé ajoute le réglage de son décalage et la synchro à l'oreille.
  Future<void> _chooseSubtitles() async {
    // Le sous-titre téléchargé figure aussi parmi les pistes du lecteur : il
    // a ses propres entrées, plus bas.
    final tracks = _state.subtitleTracks
        .where((track) => !track.external)
        .toList(growable: false);
    final l10n = context.l10n;
    final canTranslate =
        ref.read(subtitleTranslatorProvider) != null && _session.hasTextTracks;
    final choices = <(String, Future<void> Function())>[
      (l10n.playerSubtitlesOff, () => _selectTrack(null)),
      for (final (index, track) in tracks.indexed)
        (
          _trackLabel(l10n.playerTrack(index + 1), track),
          () => _selectTrack(track),
        ),
      if (canTranslate) (l10n.playerSubtitlesTranslate, _translateSubtitles),
      (l10n.playerSubtitlesSearch, () => _openSubtitleSearch()),
      if (_externalSubtitle) (l10n.playerSubtitlesDelay, _adjustDelay),
      if (_externalSubtitle && _externalCues != null)
        (l10n.subtitleSyncByEar, _syncByEar),
    ];
    final choice = await showAeroMenu(
      context,
      title: l10n.playerSubtitles,
      options: [for (final (label, _) in choices) label],
    );
    if (choice == null) return;
    await choices[choice].$2();
  }

  /// Une piste du flux, ou aucune : le sous-titre téléchargé est oublié.
  Future<void> _selectTrack(MediaTrack? track) async {
    _stopSync();
    _session.stopSubtitleTranslation();
    if (_externalSubtitle) {
      _externalSubtitle = false;
      _externalCues = null;
      unawaited(
        ref.read(savedSubtitlesProvider).forget(widget.target.item.contentKey),
      );
    }
    await _engine.selectSubtitle(track);
  }

  /// La traduction a échoué, quota DeepL atteint par exemple : la recherche
  /// de sous-titres s'ouvre d'elle-même, en disant pourquoi.
  Future<void> _onTranslationFailed(Failure failure) async {
    final l10n = context.l10n;
    final quota =
        failure is RateLimitFailure ||
        (failure is ServerFailure && failure.status == _deeplQuotaStatus);
    await _openSubtitleSearch(
      reason: quota
          ? l10n.subtitleSearchQuota
          : l10n.subtitleSearchTranslateFailed,
    );
  }

  /// Ouvre la recherche par-dessus la lecture, en pause, puis reprend.
  Future<void> _openSubtitleSearch({String? reason}) async {
    if (_searchOpen) return;
    _searchOpen = true;
    final wasPlaying = _state.status == PlaybackStatus.playing;
    final item = widget.target.item;
    try {
      await _engine.pause();
      String? tmdbId;
      if (item.season != null) {
        try {
          tmdbId = await ref
              .read(catalogRepositoryProvider)
              .tmdbIdOfEpisode(item.sourceId, item.contentKey);
        } on Failure {
          tmdbId = null;
        }
      }
      final fps = await ref.read(videoFrameRateProvider)(_engine);
      if (!mounted) return;
      final applied = await showSubtitleSearch(
        context,
        query: SubtitleQuery(
          title: item.title,
          language: ref.read(settingsProvider).languageCode,
          year: item.year,
          season: item.season,
          episode: item.episode,
          tmdbId: tmdbId,
        ),
        videoFps: fps,
        reason: reason,
        apply: _applyDownloaded,
      );
      if (applied != null && mounted) {
        _showNotice(context.l10n.playerSubtitlesLoaded);
      }
    } finally {
      _searchOpen = false;
      if (wasPlaying && mounted) await _engine.play();
    }
  }

  /// Garde le sous-titre choisi pour ce contenu, puis l'affiche.
  Future<void> _applyDownloaded(SubtitleResult result, String subtitle) async {
    final contentKey = widget.target.item.contentKey;
    final videoFps = await ref.read(videoFrameRateProvider)(_engine);
    final subtitleFps = result.framesPerSecond;
    // Écrit pour une autre cadence, il dériverait peu à peu : ses horaires
    // sont remis à l'échelle de la vidéo.
    final rescale =
        subtitleFps != null &&
            videoFps != null &&
            (subtitleFps / videoFps - 1).abs() > _fpsTolerance
        ? subtitleFps
        : null;
    final path =
        await ref
            .read(savedSubtitlesProvider)
            .save(contentKey, subtitle, fps: rescale) ??
        await _temporarySubtitle(subtitle);
    _session.stopSubtitleTranslation();
    await _engine.loadSubtitleFile(path);
    await _engine.setSubtitleFrameRate(rescale);
    await _engine.setSubtitleDelay(Duration.zero);
    _externalSubtitle = true;
    _subtitleDelay = Duration.zero;
    _manualDelay = false;
    final cues = _externalCues = subripCues(subtitle);
    _externalScale = rescale == null ? 1 : rescale / videoFps!;
    _trackSyncOffset = null;
    _speechReport = null;
    _verifying = false;
    _diag(
      'sous-titre choisi « ${result.release} » (${result.source.name}, '
      '${result.language}) : ${cues.length} répliques'
      '${cues.isEmpty ? '' : ' de ${_logTime(cues.first.start)} à ${_logTime(cues.last.end)}'}'
      ', cadence ${subtitleFps ?? '?'} pour une vidéo à ${videoFps ?? '?'} '
      'images/s${rescale == null ? '' : ', remis à l’échelle ×$_externalScale'}',
    );
    _syncWithStream(subtitle, scale: _externalScale);
  }

  /// Journal de diagnostic de la synchro des sous-titres.
  void _diag(String message) =>
      ref.read(diagnosticLogProvider).write('synchro', message);

  String _logTime(Duration value) =>
      '${(value.inMilliseconds / 1000).toStringAsFixed(2)} s';

  String _logOffset(Duration value) =>
      '${value.isNegative ? '' : '+'}${_logTime(value)}';

  /// Recale le sous-titre téléchargé sur une piste de texte du flux, dont
  /// les horaires sont justes : ses répliques, relevées pendant la lecture,
  /// donnent le décalage. Il ne s'applique que si l'accord est net, et
  /// jamais par-dessus un réglage fait à la main.
  ///
  /// Une tentative s'arrête à [_syncCues] répliques, ou après [_syncTimeout]
  /// de lecture avec au moins [_syncMinCues] répliques. Sans accord net, une
  /// nouvelle tentative repart sur les répliques suivantes, [_syncAttempts]
  /// fois au plus ; la voix du film prend alors le relais. Une fois calé, la
  /// piste reste suivie : toutes les [_syncCues] répliques, un nouvel accord
  /// net corrige le décalage s'il s'en écarte d'au moins [_trackRefine].
  /// La piste suivie n'est jamais affichée. Sans piste de texte, la voix
  /// sert d'emblée.
  void _syncWithStream(String subtitle, {required double scale}) {
    _stopSync();
    final tracks = _state.subtitleTracks;
    _diag(
      'pistes de sous-titres : '
      '${tracks.isEmpty ? 'aucune' : tracks.map((track) => track.describe()).join(' | ')}',
    );
    final reference = _session.referenceTextTrack;
    if (reference == null) {
      _diag('aucune piste de texte du flux : synchro sur la voix');
      _syncWithSpeech();
      return;
    }
    _diag('synchro sur la piste de référence ${reference.describe()}');
    final candidate = subripStarts(subtitle);
    // En millisecondes : un retour en arrière ne compte pas deux fois une
    // réplique déjà relevée.
    final starts = <int>{};
    var played = Duration.zero;
    var attempt = 1;
    var synced = false;

    void conclude() {
      final sync = starts.length < _syncMinCues
          ? null
          : alignSubtitles(
              reference: [
                for (final ms in starts.toList()..sort())
                  Duration(milliseconds: ms),
              ],
              candidate: candidate,
              scale: scale,
            );
      if (!mounted || _manualDelay) {
        _stopSync();
        return;
      }
      final heard =
          '${starts.length} répliques de référence en '
          '${played.inSeconds} s de lecture ; '
          '${sync == null ? 'trop peu pour comparer' : 'décalage ${_logOffset(sync.offset)}, confiance ${sync.confidence.toStringAsFixed(2)}'}';
      starts.clear();
      played = Duration.zero;
      if (sync != null && sync.confidence >= _syncConfidence) {
        if (!synced) {
          synced = true;
          _diag('piste, essai $attempt : $heard → appliqué');
          if (_syncing) setState(() => _syncing = false);
          _trackSyncOffset = sync.offset;
          _applyAutoDelay(sync.offset, first: true);
        } else if ((sync.offset - _subtitleDelay).abs() >= _trackRefine) {
          _diag('piste, vérification : $heard → corrigé');
          _trackSyncOffset = sync.offset;
          _applyAutoDelay(sync.offset, first: false);
        } else {
          _diag('piste, vérification : $heard → toujours calé');
        }
      } else if (!synced) {
        // Pas encore calé : nouvel essai, puis la voix. Une fois calé, un
        // passage sans accord net laisse le décalage tel quel.
        if (attempt < _syncAttempts) {
          _diag('piste, essai $attempt : $heard → pas assez net, nouvel essai');
          attempt++;
        } else {
          _diag('piste, essai $attempt : $heard → synchro sur la voix');
          _syncWithSpeech();
        }
      } else {
        _diag('piste, vérification : $heard → décalage gardé');
      }
    }

    setState(() => _syncing = !_verifying);
    _referenceCues = _engine.referenceCueStarts(reference).listen((start) {
      starts.add(start.inMilliseconds);
      if (starts.length >= _syncCues) conclude();
    });
    _syncClock = Timer.periodic(_syncTick, (_) {
      if (_state.status != PlaybackStatus.playing) return;
      played += _syncTick;
      if (played >= _syncTimeout) conclude();
    });
  }

  /// Recale le sous-titre téléchargé sur la voix du film : de courts extraits
  /// du son, écoutés pendant la lecture, donnent le décalage. Une fois calé,
  /// il est revérifié toutes les douze répliques environ, et après un saut.
  void _syncWithSpeech() {
    _stopSync();
    final cues = _externalCues;
    if (cues == null) return;
    _diag(
      'synchro sur la voix : ${cues.length} répliques, '
      'échelle ×$_externalScale',
    );
    late final SpeechSyncSession session;
    session = SpeechSyncSession(
      listen: _engine.listenToSpeech,
      cues: cues,
      scale: _externalScale,
      onEvent: (event) => _onSpeechSync(session, event),
      note: (message) => _diag('voix, $message'),
    );
    _speechSync = session;
    setState(() => _syncing = !_verifying);
    _syncClock = Timer.periodic(_syncTick, (_) {
      if (_state.status != PlaybackStatus.playing) return;
      unawaited(session.tick(_state.position, step: _syncTick));
    });
  }

  void _onSpeechSync(SpeechSyncSession session, SpeechSyncEvent event) {
    if (!mounted || _speechSync != session || _manualDelay) return;
    final l10n = context.l10n;
    switch (event) {
      case SpeechSyncFound(:final offset, :final first):
        // La mention s'efface, la vérification continue sans bruit.
        if (_syncing) setState(() => _syncing = false);
        _applyAutoDelay(offset, first: first);
      case SpeechSyncFailed(:final reason):
        _diag(
          'voix : échec (${reason?.name ?? 'pas assez de dialogues'}), '
          'sous-titre laissé tel quel',
        );
        _stopSync();
        // Une vérification ratée laisse le décalage gardé, sans bruit.
        if (_verifying) {
          _verifying = false;
          return;
        }
        _showSyncOutcome(
          l10n.subtitleSyncFailed,
          icon: Icons.info_outline_rounded,
          duration: _syncNoticeDuration,
        );
        _offerEarSync();
    }
  }

  /// Applique un décalage trouvé seul. Le premier se signale ; une
  /// correction, seulement si elle se voit.
  void _applyAutoDelay(Duration offset, {required bool first}) {
    final change = (offset - _subtitleDelay).abs();
    unawaited(_setDelay(offset));
    final shown = (first && !_verifying) || change >= _syncNoticeGap;
    _verifying = false;
    _diag(
      'décalage appliqué ${_logOffset(offset)} '
      '(${first ? 'premier' : 'correction de ${_logTime(change)}'}'
      '${shown ? ', annoncé' : ''})',
    );
    if (shown) {
      _showSyncOutcome(context.l10n.subtitleAutoSynced(_formatDelay(offset)));
    }
  }

  /// Arrête la synchronisation : un autre sous-titre, une piste du flux, un
  /// réglage à la main, ou sa fin.
  void _stopSync() {
    unawaited(_referenceCues?.cancel());
    _referenceCues = null;
    _syncClock?.cancel();
    _syncClock = null;
    if (_speechSync case final speech?) {
      speech.stop();
      _speechReport = speech.report;
      _speechSync = null;
    }
    if (_syncing && mounted) setState(() => _syncing = false);
  }

  /// Bilan du dernier recalage automatique, `null` s'il n'y en a pas eu.
  String? _syncNote() {
    final l10n = context.l10n;
    if (_trackSyncOffset case final offset?) {
      return l10n.subtitleSyncReportTrack(_formatDelay(offset));
    }
    final speech = _speechSync;
    final report = speech?.report ?? _speechReport;
    if (report == null || report.listens == 0) return null;
    final excerpts = l10n.subtitleSyncExcerpts(report.listens);
    final seconds = _decimal(report.computing.inMilliseconds / 1000);
    if (report.offset case final offset?) {
      return l10n.subtitleSyncReportVoice(
        _formatDelay(offset),
        excerpts,
        seconds,
      );
    }
    // Encore en recherche : la mention à l'écran le dit déjà.
    if (speech != null && speech.searching) return null;
    final reason = switch (report.failure) {
      SpeechFailure.unsupported => l10n.subtitleSyncReasonUnsupported,
      SpeechFailure.noDecoder => l10n.subtitleSyncReasonNoDecoder,
      SpeechFailure.notBuffered => l10n.subtitleSyncReasonNotBuffered,
      SpeechFailure.undecodable => l10n.subtitleSyncReasonUndecodable,
      null => l10n.subtitleSyncReasonNoSpeech,
    };
    return l10n.subtitleSyncReportFailed(reason, excerpts, seconds);
  }

  /// [manual] : réglé à la main, le décalage ne sera pas revérifié à la
  /// prochaine lecture.
  Future<void> _setDelay(Duration delay, {bool manual = false}) async {
    _subtitleDelay = delay;
    await _engine.setSubtitleDelay(delay);
    await ref
        .read(savedSubtitlesProvider)
        .saveDelay(widget.target.item.contentKey, delay, manual: manual);
  }

  /// Espace insécable : « 2,4 s » ne se coupe pas en fin de ligne.
  String _formatDelay(Duration delay) =>
      '${delay > Duration.zero ? '+' : ''}'
      '${_decimal(delay.inMilliseconds / 1000)} s';

  /// Un chiffre après la virgule, décimale à l'anglaise en anglais seulement.
  String _decimal(double value) {
    final number = value.toStringAsFixed(1);
    return context.l10n.localeName == 'en'
        ? number
        : number.replaceAll('.', ',');
  }

  Future<String> _temporarySubtitle(String subtitle) async {
    final file = File(
      '${Directory.systemTemp.path}/aero_subtitle_${identityHashCode(this)}.srt',
    );
    await file.writeAsString(subtitle);
    return file.path;
  }

  /// Le sous-titre choisi à la lecture précédente revient, avec son décalage.
  /// Il passe après le choix automatique des pistes du flux.
  Future<void> _restoreSubtitle() async {
    await Future<void>.delayed(_restoreDelay);
    final saved = await ref
        .read(savedSubtitlesProvider)
        .load(widget.target.item.contentKey);
    if (saved == null || !mounted) return;
    _session.stopSubtitleTranslation();
    await _engine.loadSubtitleFile(saved.path);
    await _engine.setSubtitleFrameRate(saved.fps);
    await _engine.setSubtitleDelay(saved.delay);
    _externalSubtitle = true;
    _subtitleDelay = saved.delay;
    _manualDelay = saved.manual;
    final fps = saved.fps;
    final videoFps = fps == null
        ? null
        : await ref.read(videoFrameRateProvider)(_engine);
    _externalScale = fps != null && videoFps != null ? fps / videoFps : 1;
    String? subtitle;
    try {
      subtitle = await File(saved.path).readAsString();
      _externalCues = subripCues(subtitle);
    } on Exception {
      _externalCues = null;
    }
    _diag(
      'sous-titre gardé rechargé avec son décalage '
      '${_logOffset(saved.delay)}'
      '${saved.manual ? ' réglé à la main, gardé tel quel' : ', revérifié'}',
    );
    // Un décalage trouvé seul est revérifié sans bruit : il a pu être faux,
    // comme les « 0 s » des versions 0.3.2 à 0.3.4. Réglé à la main, il reste.
    if (subtitle != null && !saved.manual && mounted) {
      _verifying = true;
      _syncWithStream(subtitle, scale: _externalScale);
    }
  }

  Future<void> _adjustDelay() => showSubtitleDelay(
    context,
    initial: _subtitleDelay,
    note: _syncNote(),
    onChanged: (delay) {
      if (!_manualDelay) _diag('réglage à la main : synchro arrêtée');
      _manualDelay = true;
      _stopSync();
      unawaited(_setDelay(delay, manual: true));
    },
  );

  /// « Synchroniser à l'oreille » : l'utilisateur appuie sur OK quand il
  /// entend une réplique annoncée, et le décalage en découle. La lecture
  /// continue pendant ce temps.
  Future<void> _syncByEar() async {
    final cues = _externalCues;
    if (cues == null) return;
    final position = await _engine.currentPosition();
    if (!mounted) return;
    final delay = await showEarSync(
      context,
      cues: cues,
      scale: _externalScale,
      delay: _subtitleDelay,
      position: position,
      currentPosition: _engine.currentPosition,
    );
    if (delay == null || !mounted) return;
    _diag('synchro à l’oreille : ${_logOffset(delay)}, synchro arrêtée');
    _manualDelay = true;
    _stopSync();
    unawaited(_setDelay(delay, manual: true));
    _showNotice(context.l10n.subtitleEarApplied(_formatDelay(delay)));
  }

  Future<void> _translateSubtitles() async {
    _stopSync();
    final l10n = context.l10n;
    final appLanguage = ref.read(settingsProvider).languageCode;
    final languages = translationLanguages(appLanguage);
    final choice = await showAeroMenu(
      context,
      title: l10n.playerSubtitlesLanguage,
      options: [
        for (final code in languages) languageName(code, appLanguage) ?? code,
      ],
    );
    if (choice == null || !mounted) return;
    try {
      final result = await _session.showSubtitles(language: languages[choice]);
      if (!mounted) return;
      _showNotice(switch (result) {
        SubtitleOutcome.loaded => l10n.playerSubtitlesLoaded,
        SubtitleOutcome.imagesOnly => l10n.playerSubtitlesImagesOnly,
        SubtitleOutcome.none => l10n.playerSubtitlesNotFound,
      });
    } on Failure {
      if (mounted) _showNotice(l10n.playerSubtitlesFailed);
    }
  }

  String? _languageOf(MediaTrack track) => languageName(
    normalizeLanguageCode(track.language),
    ref.read(settingsProvider).languageCode,
  );

  /// Langue et nombre de canaux : « Français (stéréo) ».
  String _audioLabel(AppLocalizations l10n, int index, MediaTrack track) {
    final name =
        _languageOf(track) ??
        track.title ??
        track.language ??
        l10n.playerTrack(index + 1);
    final layout = switch (track.channelCount) {
      null => null,
      1 => l10n.playerMono,
      2 => l10n.playerStereo,
      6 => '5.1',
      8 => '7.1',
      final count => '$count',
    };
    return layout == null ? name : '$name ($layout)';
  }

  String _trackLabel(String fallback, MediaTrack track) {
    final name = _languageOf(track);
    final title = track.title;
    if (name != null) return title == null ? name : '$name ($title)';
    return title ?? track.language ?? fallback;
  }

  /// Tant que la surcouche est masquée, toute touche la fait réapparaître.
  /// Les touches multimédias et de déplacement agissent directement.
  KeyEventResult _onKeyEvent(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent || _state.status == PlaybackStatus.failed) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    // OK maintenu se répète : une seule action par appui.
    if (event is KeyRepeatEvent && isConfirmKey(key)) {
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.mediaPlayPause ||
        key == LogicalKeyboardKey.mediaPlay ||
        key == LogicalKeyboardKey.mediaPause) {
      _togglePlay();
      return KeyEventResult.handled;
    }
    // Touches avance et retour rapides des télécommandes Fire TV et Android TV.
    if ((key == LogicalKeyboardKey.mediaFastForward ||
            key == LogicalKeyboardKey.mediaRewind) &&
        !widget.target.isLive &&
        _state.duration > Duration.zero) {
      _showOverlay(onSeekBar: true);
      _seekBy(
        key == LogicalKeyboardKey.mediaFastForward ? _seekStep : -_seekStep,
      );
      return KeyEventResult.handled;
    }
    // Retour suit son chemin jusqu'au `PopScope` de l'écran, qui ferme d'abord
    // ce qui est ouvert : il ne doit pas non plus rouvrir les commandes.
    if (isBackKey(key)) return KeyEventResult.ignored;
    if (!_overlayVisible) {
      final action = _floatingAction;
      if (action != null && isConfirmKey(key)) {
        _run(action);
        return KeyEventResult.handled;
      }
      final isArrow =
          key == LogicalKeyboardKey.arrowLeft ||
          key == LogicalKeyboardKey.arrowRight;
      if (isArrow && !widget.target.isLive && _state.duration > Duration.zero) {
        final isRtl = Directionality.of(context) == TextDirection.rtl;
        final forward = (key == LogicalKeyboardKey.arrowRight) != isRtl;
        _showOverlay(onSeekBar: true);
        _seekBy(forward ? _seekStep : -_seekStep);
        return KeyEventResult.handled;
      }
      _showOverlay();
      return KeyEventResult.handled;
    }
    _scheduleHide();
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final surface = ref.watch(videoSurfaceBuilderProvider);
    final l10n = context.l10n;
    final failed = _state.status == PlaybackStatus.failed;
    final connectionsFull = _serverAnswer?.status == _connectionsFull;
    final detail = _state.failureDetail;
    final fullscreen = _fullscreen;
    final isLive = widget.target.isLive;
    final floating = _floatingAction;
    final shown = _shownAction;
    // Le retour système d'Android, sans touche (geste, autre télécommande),
    // suit la même règle que la touche Retour.
    return PopScope(
      canPop: _canLeave,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _closeOpenLayer();
      },
      child: FocusGuard(
        // Un bouton qui disparaît sous le focus le rend aux commandes ouvertes.
        fallback: () => _overlayVisible && _firstAction.context != null
            ? _firstAction
            : _rootNode,
        child: Focus(
          focusNode: _rootNode,
          skipTraversal: true,
          onKeyEvent: _onKeyEvent,
          child: Stack(
            fit: StackFit.expand,
            children: [
              const ColoredBox(color: Color(0xFF000000)),
              RepaintBoundary(child: surface(_engine)),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _onVideoTap,
              ),
              AeroScale(
                child: SubtitleLayer(
                  text: _cue,
                  style: ref.watch(
                    settingsProvider.select(
                      (settings) => settings.subtitleStyle,
                    ),
                  ),
                  raised: _overlayVisible,
                ),
              ),
              if (!failed && !_overlayVisible && _syncOutcome != null)
                AeroScale(
                  child: _SyncMention(
                    icon: _syncOutcome!.icon,
                    text: _syncOutcome!.text,
                  ),
                )
              else if (_syncing && !failed)
                AeroScale(
                  child: _SyncMention(
                    icon: Icons.sync_rounded,
                    text: l10n.subtitleSyncing,
                  ),
                ),
              AeroScale(
                child: _explaining
                    ? AeroLoading(label: l10n.playerConnecting)
                    : failed
                    ? AeroMessage(
                        title: connectionsFull
                            ? l10n.playerConnectionsFullTitle
                            : l10n.playerFailedTitle,
                        body: [
                          if (connectionsFull)
                            l10n.playerConnectionsFullBody
                          else ...[
                            l10n.playerFailedBody,
                            ?detail,
                          ],
                          ?_describeAnswer(l10n),
                        ].join('\n\n'),
                        actionLabel: l10n.actionBack,
                        onAction: () => Navigator.of(context).maybePop(),
                        focusNode: _failureAction,
                      )
                    : _overlayVisible
                    ? _Overlay(
                        title: widget.target.item.title,
                        state: _state,
                        position: _seekTarget ?? _state.position,
                        isLive: isLive,
                        notice: _notice,
                        volume: Platform.isWindows ? _volume : null,
                        firstAction: _firstAction,
                        seekNode: _seekNode,
                        focusSeekBar: _focusSeekBar,
                        onSeekStep: (forward) =>
                            _seekBy(forward ? _seekStep : -_seekStep),
                        onSeek: _seekTo,
                        onClose: () => Navigator.of(context).pop(),
                        onTogglePlay: _togglePlay,
                        onVolume: _setVolume,
                        onEpisodes: widget.target.episodes == null
                            ? null
                            : _chooseEpisode,
                        onVersion: widget.target.versions == null
                            ? null
                            : _chooseVersion,
                        onExternal: _openExternally,
                        onAudio: !isLive && _state.audioTracks.length > 1
                            ? _chooseAudio
                            : null,
                        onSubtitles: isLive ? null : _chooseSubtitles,
                        onSkipIntro: shown == _VideoAction.skipIntro
                            ? _skipIntro
                            : null,
                        onNextEpisode: shown == _VideoAction.nextEpisode
                            ? _openNext
                            : null,
                        fullscreen: fullscreen?.isActive,
                        onFullscreen: _toggleFullscreen,
                      )
                    : floating != null
                    ? _FloatingAction(
                        focusNode: _promptNode,
                        label: switch (floating) {
                          _VideoAction.skipIntro => l10n.playerSkipIntro,
                          _VideoAction.nextEpisode => l10n.playerNextEpisode,
                          _VideoAction.syncByEar => l10n.subtitleSyncByEar,
                        },
                        icon: floating == _VideoAction.syncByEar
                            ? Icons.hearing_rounded
                            : Icons.skip_next,
                        onSelect: () => _run(floating),
                      )
                    : const SizedBox.shrink(),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Mention discrète, sous l'heure : un sous-titre téléchargé est en train
/// d'être recalé. Immobile : rien ne s'anime pendant la lecture.
/// Mention discrète sous l'heure : synchronisation en cours, ou son issue.
class _SyncMention extends StatelessWidget {
  const _SyncMention({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    const shadow = [Shadow(color: Color(0x99020D1C), blurRadius: 6)];
    return Align(
      alignment: AlignmentDirectional.topEnd,
      child: Padding(
        padding: const EdgeInsetsDirectional.only(
          end: AeroMetrics.pagePadding,
          top: 92,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: AeroColors.foam, shadows: shadow),
            const SizedBox(width: 6),
            Text(
              text,
              style: AeroText.caption.copyWith(
                color: AeroColors.foam,
                shadows: shadow,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Bouton posé sur la vidéo, commandes fermées. Il prend le focus en
/// apparaissant : la validation l'active, et son halo montre ce qu'elle fera.
class _FloatingAction extends StatelessWidget {
  const _FloatingAction({
    required this.label,
    required this.icon,
    required this.onSelect,
    required this.focusNode,
  });

  final String label;
  final IconData icon;
  final VoidCallback onSelect;
  final FocusNode focusNode;

  @override
  Widget build(BuildContext context) => Align(
    alignment: AlignmentDirectional.bottomEnd,
    child: Padding(
      // Au-dessus des sous-titres, qui peuvent occuper toute la largeur.
      padding: const EdgeInsetsDirectional.only(
        end: AeroMetrics.pagePadding,
        bottom: 110,
      ),
      child: AeroButton(
        label: label,
        icon: icon,
        focusNode: focusNode,
        onSelect: onSelect,
      ),
    ),
  );
}

/// Piste d'un curseur : la partie parcourue et son bouton.
class _SliderTrack extends StatelessWidget {
  const _SliderTrack({
    required this.width,
    required this.fraction,
    required this.color,
  });

  final double width;
  final double fraction;
  final Color color;

  @override
  Widget build(BuildContext context) => Stack(
    clipBehavior: Clip.none,
    alignment: AlignmentDirectional.centerStart,
    children: [
      SizedBox(
        width: width,
        height: 5,
        child: const DecoratedBox(
          decoration: BoxDecoration(
            color: Color(0x40FFFFFF),
            borderRadius: BorderRadius.all(Radius.circular(3)),
          ),
        ),
      ),
      SizedBox(
        width: width * fraction,
        height: 5,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: color,
            borderRadius: const BorderRadius.all(Radius.circular(3)),
          ),
        ),
      ),
      PositionedDirectional(
        start: width * fraction - 8,
        child: SizedBox(
          width: 16,
          height: 16,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: AeroColors.foam,
              shape: BoxShape.circle,
              border: Border.all(color: color, width: 3),
            ),
          ),
        ),
      ),
    ],
  );
}

/// Temps de la barre : des chiffres de largeur égale, qui ne dansent pas.
const TextStyle _timeStyle = TextStyle(
  color: AeroColors.foam,
  fontFamily: AeroText.family,
  fontFamilyFallback: AeroText.fallback,
  fontSize: 15,
  fontWeight: FontWeight.w500,
  fontFeatures: [FontFeature.tabularFigures()],
);

/// Barre de temps : un clic y place la lecture, les flèches sautent de 30 s.
class _SeekBar extends StatefulWidget {
  const _SeekBar({
    required this.position,
    required this.duration,
    required this.waitingLabel,
    required this.focusNode,
    required this.autofocus,
    required this.onStep,
    required this.onSeek,
  });

  final Duration position;
  final Duration duration;

  /// Remplace le temps écoulé tant que le flux n'a pas démarré.
  final String? waitingLabel;
  final FocusNode focusNode;
  final bool autofocus;

  /// `true` pour avancer, `false` pour reculer.
  final ValueChanged<bool> onStep;
  final ValueChanged<Duration> onSeek;

  @override
  State<_SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends State<_SeekBar> {
  bool _focused = false;

  /// Position suivie pendant un glissement, appliquée au relâchement.
  double? _dragged;

  bool get _enabled => widget.duration > Duration.zero;

  bool get _isRtl => Directionality.of(context) == TextDirection.rtl;

  @override
  void initState() {
    super.initState();
    if (!widget.autofocus) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.focusNode.requestFocus();
    });
  }

  double _fractionAt(double x, double width) {
    final fraction = (x / width).clamp(0.0, 1.0);
    return _isRtl ? 1 - fraction : fraction;
  }

  KeyEventResult _onKeyEvent(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent || !_enabled) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key != LogicalKeyboardKey.arrowLeft &&
        key != LogicalKeyboardKey.arrowRight) {
      return KeyEventResult.ignored;
    }
    widget.onStep((key == LogicalKeyboardKey.arrowRight) != _isRtl);
    return KeyEventResult.handled;
  }

  Widget _buildTrack(double width, double fraction, Color color) {
    void seekTo(double x) {
      widget.focusNode.requestFocus();
      widget.onSeek(widget.duration * _fractionAt(x, width));
    }

    return MouseRegion(
      cursor: _enabled ? SystemMouseCursors.click : MouseCursor.defer,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: _enabled
            ? (details) => seekTo(details.localPosition.dx)
            : null,
        onHorizontalDragUpdate: _enabled
            ? (details) => setState(
                () => _dragged = _fractionAt(details.localPosition.dx, width),
              )
            : null,
        onHorizontalDragEnd: _enabled
            ? (_) {
                final dragged = _dragged;
                setState(() => _dragged = null);
                if (dragged != null) {
                  widget.focusNode.requestFocus();
                  widget.onSeek(widget.duration * dragged);
                }
              }
            : null,
        child: SizedBox(
          width: width,
          height: _seekBarHeight,
          child: _SliderTrack(width: width, fraction: fraction, color: color),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final total = widget.duration.inMilliseconds;
    final dragged = _dragged;
    final fraction =
        dragged ??
        (total == 0
            ? 0.0
            : (widget.position.inMilliseconds / total).clamp(0.0, 1.0));
    final shown = dragged == null ? widget.position : widget.duration * dragged;
    final color = _focused ? AeroColors.leaf : AeroColors.foam;
    return Focus(
      focusNode: widget.focusNode,
      canRequestFocus: _enabled,
      onKeyEvent: _onKeyEvent,
      onFocusChange: (focused) => setState(() => _focused = focused),
      child: Semantics(
        slider: true,
        value: formatPlaybackTime(shown),
        child: FocusFrame(
          focused: _focused,
          scale: 1,
          halo: HaloShape.pill,
          child: SizedBox(
            height: _seekBarHeight,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Row(
                children: [
                  Text(
                    widget.waitingLabel ?? formatPlaybackTime(shown),
                    style: _timeStyle,
                  ),
                  const SizedBox(width: 18),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, constraints) =>
                          _buildTrack(constraints.maxWidth, fraction, color),
                    ),
                  ),
                  const SizedBox(width: 18),
                  Text(
                    formatPlaybackTime(widget.duration),
                    style: _timeStyle.copyWith(color: AeroColors.mist),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Curseur de volume, à la souris comme au clavier.
class _VolumeSlider extends StatefulWidget {
  const _VolumeSlider({required this.level, required this.onChanged});

  final double level;
  final ValueChanged<double> onChanged;

  @override
  State<_VolumeSlider> createState() => _VolumeSliderState();
}

class _VolumeSliderState extends State<_VolumeSlider> {
  static const double _trackWidth = 130;
  static const double _keyStep = 5;

  bool _focused = false;

  void _setFromPosition(double x) =>
      widget.onChanged((x / _trackWidth * _maxVolume).clamp(0, _maxVolume));

  /// Aux extrémités, la flèche redevient un déplacement du focus.
  KeyEventResult _onKeyEvent(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final level = widget.level;
    if (event.logicalKey == LogicalKeyboardKey.arrowLeft && level > 0) {
      widget.onChanged(level - _keyStep);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowRight &&
        level < _maxVolume) {
      widget.onChanged(level + _keyStep);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final color = _focused ? AeroColors.leaf : AeroColors.foam;
    return Focus(
      onKeyEvent: _onKeyEvent,
      onFocusChange: (focused) => setState(() => _focused = focused),
      child: FocusFrame(
        focused: _focused,
        scale: 1,
        halo: HaloShape.pill,
        child: _volumeRow(color),
      ),
    );
  }

  Widget _volumeRow(Color color) => SizedBox(
    height: 48,
    child: Padding(
      // Le bouton du curseur dépasse de sa piste aux extrémités.
      padding: const EdgeInsetsDirectional.only(end: 10),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            widget.level == 0 ? Icons.volume_off : Icons.volume_up,
            color: color,
            size: 22,
          ),
          const SizedBox(width: 10),
          MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (details) =>
                  _setFromPosition(details.localPosition.dx),
              onHorizontalDragUpdate: (details) =>
                  _setFromPosition(details.localPosition.dx),
              child: SizedBox(
                width: _trackWidth,
                height: 48,
                child: _SliderTrack(
                  width: _trackWidth,
                  fraction: widget.level / _maxVolume,
                  color: color,
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

/// Heure courante, et heure de fin d'une VOD. L'heure courante se met à jour
/// seule, à chaque changement de minute.
class _Clock extends StatefulWidget {
  const _Clock({this.endsAt});

  final String? endsAt;

  @override
  State<_Clock> createState() => _ClockState();
}

class _ClockState extends State<_Clock> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _schedule();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _schedule() {
    final seconds = 60 - DateTime.now().second;
    _timer = Timer(Duration(seconds: seconds), () {
      if (!mounted) return;
      setState(() {});
      _schedule();
    });
  }

  @override
  Widget build(BuildContext context) {
    final endsAt = widget.endsAt;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Text(
          _timeOfDay(DateTime.now()),
          style: AeroText.title.copyWith(fontSize: 26),
        ),
        if (endsAt != null)
          Text(
            endsAt,
            style: AeroText.caption.copyWith(
              color: AeroColors.foam,
              shadows: const [Shadow(color: Color(0x99020D1C), blurRadius: 6)],
            ),
          ),
      ],
    );
  }
}

class _Overlay extends StatelessWidget {
  const _Overlay({
    required this.title,
    required this.state,
    required this.position,
    required this.isLive,
    required this.notice,
    required this.volume,
    required this.firstAction,
    required this.seekNode,
    required this.focusSeekBar,
    required this.onSeekStep,
    required this.onSeek,
    required this.onClose,
    required this.onTogglePlay,
    required this.onVolume,
    required this.onEpisodes,
    required this.onVersion,
    required this.onExternal,
    required this.onAudio,
    required this.onSubtitles,
    required this.onSkipIntro,
    required this.onNextEpisode,
    required this.fullscreen,
    required this.onFullscreen,
  });

  final String title;
  final PlaybackState state;

  /// Position affichée : celle du moteur, ou celle d'un saut en cours.
  final Duration position;
  final bool isLive;
  final String? notice;

  /// `null` sur les plateformes sans réglage de volume dans le lecteur.
  final double? volume;
  final FocusNode firstAction;
  final FocusNode seekNode;
  final bool focusSeekBar;
  final ValueChanged<bool> onSeekStep;
  final ValueChanged<Duration> onSeek;
  final VoidCallback onClose;
  final VoidCallback onTogglePlay;
  final ValueChanged<double> onVolume;

  /// `null` hors d'une série.
  final VoidCallback? onEpisodes;
  final VoidCallback? onVersion;
  final VoidCallback onExternal;
  final VoidCallback? onAudio;
  final VoidCallback? onSubtitles;
  final VoidCallback? onSkipIntro;
  final VoidCallback? onNextEpisode;

  /// `null` sur les plateformes sans plein écran à piloter.
  final bool? fullscreen;
  final VoidCallback onFullscreen;

  List<Widget> _buildActions(AppLocalizations l10n, {required bool paused}) {
    final level = volume;
    return [
      AeroButton(
        label: paused ? l10n.playerPlay : l10n.playerPause,
        icon: paused ? Icons.play_arrow : Icons.pause,
        focusNode: firstAction,
        autofocus: !focusSeekBar,
        onSelect: onTogglePlay,
      ),
      if (level != null) _VolumeSlider(level: level, onChanged: onVolume),
      if (onEpisodes != null)
        AeroButton(
          label: l10n.playerEpisodes,
          icon: Icons.format_list_bulleted_rounded,
          onSelect: onEpisodes,
        ),
      if (onVersion != null)
        AeroButton(label: l10n.playerVersion, onSelect: onVersion),
      AeroButton(label: l10n.playerExternal, onSelect: onExternal),
      if (onAudio != null)
        AeroButton(label: l10n.playerAudio, onSelect: onAudio),
      if (onSubtitles != null)
        AeroButton(label: l10n.playerSubtitles, onSelect: onSubtitles),
      if (onSkipIntro != null)
        AeroButton(label: l10n.playerSkipIntro, onSelect: onSkipIntro),
      if (onNextEpisode != null)
        AeroButton(
          label: l10n.playerNextEpisode,
          icon: Icons.skip_next,
          onSelect: onNextEpisode,
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final paused = state.status == PlaybackStatus.paused;
    final waiting =
        state.status == PlaybackStatus.opening ||
        state.status == PlaybackStatus.buffering;
    final remaining = state.duration - position;
    final actions = _buildActions(l10n, paused: paused);
    final inFullscreen = fullscreen;
    final message = notice;
    return Stack(
      fit: StackFit.expand,
      children: [
        const IgnorePointer(child: _Scrims()),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AeroMetrics.rowGutter,
            32,
            AeroMetrics.rowGutter,
            36,
          ),
          child: Stack(
            children: [
              Align(
                alignment: AlignmentDirectional.topStart,
                child: Semantics(
                  label: l10n.playerClose,
                  child: AeroButton(
                    label: '',
                    icon: Icons.close,
                    onSelect: onClose,
                  ),
                ),
              ),
              Align(
                alignment: AlignmentDirectional.topEnd,
                child: _Clock(
                  endsAt: !isLive && !waiting && remaining > Duration.zero
                      ? l10n.playerEndsAt(
                          _timeOfDay(DateTime.now().add(remaining)),
                        )
                      : null,
                ),
              ),
              Align(
                alignment: Alignment.bottomCenter,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (message != null) ...[
                      Center(
                        child: GlassPanel(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 20,
                            vertical: 10,
                          ),
                          child: Text(message, style: AeroText.body),
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (!isLive) ...[
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            child: Text(
                              title,
                              style: AeroText.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(height: 6),
                          _SeekBar(
                            position: position,
                            duration: state.duration,
                            waitingLabel: waiting ? l10n.loading : null,
                            focusNode: seekNode,
                            autofocus: focusSeekBar,
                            onStep: onSeekStep,
                            onSeek: onSeek,
                          ),
                          const SizedBox(height: 14),
                        ],
                        Row(
                          children: [
                            // Une seule ligne, toujours : si les libellés ne
                            // tiennent pas, les commandes rétrécissent ensemble.
                            Expanded(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: AlignmentDirectional.centerStart,
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    for (final (index, action)
                                        in actions.indexed)
                                      Padding(
                                        padding: EdgeInsetsDirectional.only(
                                          start: index == 0 ? 0 : 12,
                                        ),
                                        child: action,
                                      ),
                                  ],
                                ),
                              ),
                            ),
                            if (inFullscreen != null) ...[
                              const SizedBox(width: 12),
                              Semantics(
                                label: inFullscreen
                                    ? l10n.playerExitFullscreen
                                    : l10n.playerFullscreen,
                                child: AeroButton(
                                  label: '',
                                  icon: inFullscreen
                                      ? Icons.fullscreen_exit
                                      : Icons.fullscreen,
                                  onSelect: onFullscreen,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Voiles du haut et du bas : l'heure et les commandes se lisent sur
/// n'importe quelle image, sans panneau qui la cache.
class _Scrims extends StatelessWidget {
  const _Scrims();

  @override
  Widget build(BuildContext context) => const Column(
    children: [
      SizedBox(
        height: 150,
        width: double.infinity,
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xB3020D1C), Color(0x00020D1C)],
            ),
          ),
        ),
      ),
      Spacer(),
      SizedBox(
        height: 330,
        width: double.infinity,
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0x00020D1C), Color(0xA6020D1C), Color(0xE6020D1C)],
              stops: [0, 0.5, 1],
            ),
          ),
        ),
      ),
    ],
  );
}
