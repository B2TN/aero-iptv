import 'dart:async';

import 'package:iptv_domain/iptv_domain.dart';
import 'package:media_kit/media_kit.dart' as mk;

import 'live_buffer_policy.dart';
import 'memory_tier.dart';
import 'mpv_profile.dart';
import 'playback_log_policy.dart';
import 'stream_relay.dart';
import 'track_mapper.dart';

/// Chapitres lus au plus : un fichier peut en déclarer des centaines, et seuls
/// l'intro et le générique servent.
const int _maxChapters = 64;

/// Fréquence de lecture des répliques d'une piste de référence.
const Duration _cuePoll = Duration(milliseconds: 200);

/// Initialise libmpv. À appeler une seule fois, au démarrage de l'application.
///
/// [libmpv] remplace la bibliothèque embarquée, ce qui sert aux tests.
void initializePlaybackEngine({String? libmpv}) =>
    mk.MediaKit.ensureInitialized(libmpv: libmpv);

/// Moteur vidéo basé sur libmpv.
///
/// Une instance correspond à un écran de lecture. Elle peut enchaîner plusieurs
/// flux, puis doit être libérée avec [dispose].
final class MediaKitEngine implements PlaybackEngine {
  ///
  /// [ffmpegDirectory] désigne le FFmpeg de Windows qui sert à écouter le son,
  /// pour les tests ; sinon il est cherché à côté de l'application.
  MediaKitEngine({
    MemoryTier tier = MemoryTier.standard,
    String? ffmpegDirectory,
  }) : _tier = tier,
       _ffmpegDirectory = ffmpegDirectory,
       player = mk.Player(
         configuration: mk.PlayerConfiguration(
           title: 'Aero IPTV',
           bufferSize: tier.forwardBytes,
           // Seules les erreurs sont demandées, et leur texte n'est pas gardé.
           logLevel: mk.MPVLogLevel.error,
         ),
       ) {
    final stream = player.stream;
    _subscriptions.addAll([
      stream.position.listen(_onPosition),
      stream.duration.listen(_onDuration),
      stream.playing.listen(_onPlaying),
      stream.buffering.listen(_onBuffering),
      stream.completed.listen(_onCompleted),
      stream.tracks.listen(_onTracks),
      stream.track.listen(_onSelectedTracks),
      stream.log.listen(_onLog),
    ]);
  }

  final MemoryTier _tier;
  final String? _ffmpegDirectory;

  /// Lecteur sous-jacent, réservé à `VideoSurface`.
  final mk.Player player;

  final List<StreamSubscription<Object?>> _subscriptions = [];
  final StreamController<PlaybackState> _states =
      StreamController<PlaybackState>.broadcast();

  PlaybackState _state = const PlaybackState();
  Map<String, mk.AudioTrack> _audioById = const {};
  Map<String, mk.SubtitleTrack> _subtitleById = const {};
  final Set<String> _unreadableAudio = {};

  /// Pistes de sous-titres ajoutées depuis un fichier : media_kit ne les
  /// distingue pas de celles du flux.
  final Set<String> _externalSubtitles = {};
  Iterable<mk.SubtitleTrack> _subtitleTracks = const [];
  bool _buffering = false;
  bool _disposed = false;

  /// Relais des flux, créé à la première ouverture.
  StreamRelay? _relay;

  /// Vrai si le flux en cours passe par le relais.
  bool _relayed = false;

  /// Vrai dès que la position avance. `playing` ne suffit pas : media_kit le
  /// passe à vrai dès l'ouverture, avant la moindre donnée reçue.
  bool _started = false;

  @override
  PlaybackState get state => _state;

  @override
  Stream<PlaybackState> get states => _states.stream;

  /// Répliques de la piste affichée seulement. media_kit y ajoute celles de
  /// la piste secondaire de mpv, qui sert de référence à la synchronisation
  /// et ne doit jamais s'afficher ; il ne vide pas non plus cette seconde
  /// ligne quand la piste secondaire est rendue.
  @override
  Stream<String> get subtitleCues =>
      player.stream.subtitle.map((lines) => lines.isEmpty ? '' : lines.first);

  @override
  Future<void> open(PlaybackRequest request) async {
    _buffering = false;
    _started = false;
    _audioById = const {};
    _subtitleById = const {};
    _unreadableAudio.clear();
    _externalSubtitles.clear();
    _subtitleTracks = const [];
    _emit(const PlaybackState(status: PlaybackStatus.opening));

    final native = player.platform! as mk.NativePlayer;
    final options = {
      ...MpvProfile.base(_tier),
      ...LiveBufferPolicy.optionsFor(request, _tier),
    };
    for (final option in options.entries) {
      await native.setProperty(option.key, option.value);
    }

    final stream = request.stream;
    final address = await _addressOf(request);
    if (_disposed) return;
    _relayed = address != stream.url;
    await player.open(
      mk.Media(
        address,
        // Le relais applique lui-même les en-têtes du flux.
        httpHeaders: address != stream.url || stream.headers.isEmpty
            ? null
            : stream.headers,
        start: request.startAt,
      ),
    );
  }

  /// Le relais n'ouvre qu'une connexion à la fois, et cache au lecteur le mot de
  /// passe du compte.
  Future<String> _addressOf(PlaybackRequest request) async {
    final stream = request.stream;
    if (!StreamRelay.canCarry(stream.url)) return stream.url;
    final relay = _relay ??= await StreamRelay.start(
      windowBytes: _tier.relayWindowBytes,
      endsBytes: _tier.relayEndsBytes,
      ffmpegDirectory: _ffmpegDirectory,
    );
    // L'écran a pu se fermer pendant le démarrage du relais.
    if (_disposed) {
      relay.close();
      return stream.url;
    }
    return relay.addressOf(stream, live: request.isLive);
  }

  @override
  Future<void> play() => player.play();

  @override
  Future<void> pause() => player.pause();

  @override
  Future<void> seek(Duration position) => player.seek(position);

  @override
  Future<Duration> currentPosition() async {
    if (_disposed) return _state.position;
    final native = player.platform! as mk.NativePlayer;
    try {
      final seconds = double.tryParse(await native.getProperty('time-pos'));
      if (seconds != null) {
        return Duration(microseconds: (seconds * 1e6).round());
      }
    } on Object {
      // Le lecteur a pu être libéré entre-temps.
    }
    return player.state.position;
  }

  @override
  Future<void> setVolume(double percent) => player.setVolume(percent);

  @override
  Future<void> selectAudio(MediaTrack track) async {
    final audio = _audioById[track.id];
    if (audio != null) await player.setAudioTrack(audio);
  }

  @override
  Future<void> selectSubtitle(MediaTrack? track) async {
    if (track == null) {
      await player.setSubtitleTrack(mk.SubtitleTrack.no());
      return;
    }
    final subtitle = _subtitleById[track.id];
    if (subtitle != null) await player.setSubtitleTrack(subtitle);
  }

  /// Cadence d'images annoncée par le fichier, `null` si elle est inconnue.
  Future<double?> frameRate() async {
    if (_disposed) return null;
    final native = player.platform! as mk.NativePlayer;
    try {
      return double.tryParse(await native.getProperty('container-fps'));
    } on Object {
      return null;
    }
  }

  @override
  Future<void> loadSubtitleFile(String path) async {
    if (_disposed) return;
    await player.setSubtitleTrack(
      mk.SubtitleTrack.uri(Uri.file(path).toString()),
    );
    await _markExternalSubtitles();
  }

  /// Relève dans mpv les pistes de sous-titres venues d'un fichier.
  Future<void> _markExternalSubtitles() async {
    if (_disposed) return;
    final native = player.platform! as mk.NativePlayer;
    try {
      final count =
          int.tryParse(await native.getProperty('track-list/count')) ?? 0;
      for (var index = 0; index < count; index++) {
        final at = 'track-list/$index';
        if (await native.getProperty('$at/type') != 'sub') continue;
        if (await native.getProperty('$at/external') != 'yes') continue;
        _externalSubtitles.add(await native.getProperty('$at/id'));
      }
    } on Object {
      // Le lecteur a pu être libéré entre deux lectures de propriété.
      return;
    }
    _emit(
      _state.copyWith(
        subtitleTracks: TrackMapper.subtitle(
          _subtitleTracks,
          external: _externalSubtitles,
        ),
      ),
    );
  }

  @override
  Future<void> setSubtitleDelay(Duration delay) async {
    if (_disposed) return;
    final native = player.platform! as mk.NativePlayer;
    await native.setProperty(
      'sub-delay',
      (delay.inMilliseconds / Duration.millisecondsPerSecond).toString(),
    );
  }

  @override
  Future<void> setSubtitleFrameRate(double? framesPerSecond) async {
    if (_disposed) return;
    final native = player.platform! as mk.NativePlayer;
    // 0 rend sa valeur par défaut à mpv : la cadence de la vidéo.
    await native.setProperty('sub-fps', '${framesPerSecond ?? 0}');
  }

  @override
  Stream<Duration> referenceCueStarts(MediaTrack track) {
    final native = player.platform! as mk.NativePlayer;
    Timer? timer;
    String? last;
    late final StreamController<Duration> controller;
    controller = StreamController<Duration>(
      onListen: () async {
        try {
          await native.setProperty('secondary-sid', track.id);
          await native.setProperty('secondary-sub-visibility', 'no');
        } on Object {
          await controller.close();
          return;
        }
        timer = Timer.periodic(_cuePoll, (_) async {
          if (_disposed) return;
          final String start;
          try {
            start = await native.getProperty('secondary-sub-start');
          } on Object {
            return;
          }
          if (start.isEmpty || start == last) return;
          last = start;
          final seconds = double.tryParse(start);
          if (seconds != null && !controller.isClosed) {
            controller.add(Duration(milliseconds: (seconds * 1000).round()));
          }
        });
      },
      onCancel: () async {
        timer?.cancel();
        if (_disposed) return;
        try {
          await native.setProperty('secondary-sid', 'no');
        } on Object {
          // Le lecteur a pu être libéré entre-temps.
        }
      },
    );
    return controller.stream;
  }

  @override
  Future<SpeechListening> listenToSpeech() async {
    final relay = _relay;
    if (_disposed || relay == null || !_relayed) {
      return const SpeechListening.failed(
        SpeechFailure.unsupported,
        details: 'flux ouvert sans le relais',
      );
    }
    final native = player.platform! as mk.NativePlayer;
    final double start;
    final int? index;
    try {
      // Le lecteur compte le temps depuis le début du fichier, et numérote
      // les pistes à sa façon : ff-index est leur rang dans le fichier.
      start =
          double.tryParse(await native.getProperty('demuxer-start-time')) ?? 0;
      index = int.tryParse(
        await native.getProperty('current-tracks/audio/ff-index'),
      );
    } on Object {
      return const SpeechListening.failed(
        SpeechFailure.unsupported,
        details: 'propriétés du lecteur illisibles',
      );
    }
    final listening = await relay.listen(
      streamIndex: index,
      startSeconds: start,
    );
    return listening.noted(
      'origine ${start.toStringAsFixed(3)} s, piste audio jouée '
      '${index == null ? 'inconnue' : 'n°$index'}',
    );
  }

  @override
  Future<List<MediaChapter>> chapters() async {
    if (_disposed) return const [];
    final native = player.platform! as mk.NativePlayer;
    try {
      final count = int.tryParse(
        await native.getProperty('chapter-list/count'),
      );
      if (count == null) return const [];
      return [
        for (var index = 0; index < count && index < _maxChapters; index++)
          MediaChapter(
            title: await native.getProperty('chapter-list/$index/title'),
            start: _secondsToDuration(
              await native.getProperty('chapter-list/$index/time'),
            ),
          ),
      ];
    } on Object {
      // Le lecteur a pu être libéré entre deux lectures de propriété.
      return const [];
    }
  }

  Duration _secondsToDuration(String seconds) => Duration(
    milliseconds:
        ((double.tryParse(seconds) ?? 0) * Duration.millisecondsPerSecond)
            .round(),
  );

  @override
  Future<void> dispose() async {
    _disposed = true;
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    _subscriptions.clear();
    await player.dispose();
    _relay?.close();
    await _states.close();
  }

  /// La position ne change qu'une fois par seconde : l'interface n'a pas à se
  /// reconstruire aux dizaines de mises à jour émises par mpv.
  void _onPosition(Duration position) {
    if (!_started && position > Duration.zero) {
      _started = true;
      _updateStatus();
    }
    if (position.inSeconds != _state.position.inSeconds) {
      _emit(_state.copyWith(position: position));
    }
  }

  void _onDuration(Duration duration) =>
      _emit(_state.copyWith(duration: duration));

  void _onPlaying(bool playing) => _updateStatus();

  void _onBuffering(bool buffering) {
    _buffering = buffering;
    _updateStatus();
  }

  /// Un flux en échec se termine aussi : son message doit rester à l'écran.
  void _onCompleted(bool completed) {
    if (completed && _state.status != PlaybackStatus.failed) {
      _emit(_state.copyWith(status: PlaybackStatus.ended));
    }
  }

  void _onTracks(mk.Tracks tracks) {
    _audioById = {
      for (final track in tracks.audio.where(TrackMapper.isRealAudio))
        track.id: track,
    };
    _subtitleById = {
      for (final track in tracks.subtitle.where(TrackMapper.isRealSubtitle))
        track.id: track,
    };
    final audio = TrackMapper.audio(tracks.audio);
    final hasMedia =
        audio.isNotEmpty ||
        tracks.video.any((track) => track.id != 'auto' && track.id != 'no');
    _subtitleTracks = tracks.subtitle;
    _emit(
      _state.copyWith(
        tracksReady: hasMedia,
        audioTracks: audio,
        subtitleTracks: TrackMapper.subtitle(
          tracks.subtitle,
          external: _externalSubtitles,
        ),
      ),
    );
  }

  void _onSelectedTracks(mk.Track track) => _emit(
    _state.copyWith(
      selectedAudioId: track.audio.id,
      selectedSubtitleId: track.subtitle.id,
    ),
  );

  /// Lit le journal plutôt que `stream.error` : ce flux ignore les erreurs
  /// fatales de mpv, et mêle les vraies pannes aux pistes illisibles.
  void _onLog(mk.PlayerLog log) {
    final starting =
        _state.status == PlaybackStatus.opening ||
        _state.status == PlaybackStatus.buffering;
    switch (PlaybackLogPolicy.judge(
      prefix: log.prefix,
      level: log.level,
      text: log.text,
    )) {
      case LogVerdict.fail:
        _fail(log.text);
      case LogVerdict.failWhileStarting when starting:
        _fail(log.text);
      case LogVerdict.tryNextAudioTrack:
        unawaited(_skipUnreadableAudio());
      case LogVerdict.failWhileStarting || LogVerdict.ignore:
        break;
    }
  }

  /// mpv peut continuer après une erreur : un flux abandonné ne doit pas garder
  /// la seule connexion d'un abonnement.
  void _fail(String text) {
    _emit(
      _state.copyWith(
        status: PlaybackStatus.failed,
        failureDetail: PlaybackLogPolicy.detailOf(text),
      ),
    );
    unawaited(player.stop());
    _relay?.release();
  }

  /// Sans cela, un film dont la première piste est en TrueHD resterait muet
  /// alors qu'une piste AC-3 lisible l'accompagne.
  Future<void> _skipUnreadableAudio() async {
    final current = _state.selectedAudioId;
    if (current != null) _unreadableAudio.add(current);
    final next = _audioById.entries
        .where((entry) => !_unreadableAudio.contains(entry.key))
        .firstOrNull;
    if (next != null) await player.setAudioTrack(next.value);
  }

  void _updateStatus() {
    final current = _state.status;
    if (current == PlaybackStatus.ended || current == PlaybackStatus.failed) {
      return;
    }
    final next = _buffering
        ? PlaybackStatus.buffering
        : !_started
        ? PlaybackStatus.opening
        : player.state.playing
        ? PlaybackStatus.playing
        : PlaybackStatus.paused;
    if (next != current) _emit(_state.copyWith(status: next));
  }

  void _emit(PlaybackState state) {
    _state = state;
    if (!_states.isClosed) _states.add(state);
  }
}
