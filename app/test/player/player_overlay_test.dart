import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:aero_iptv/app/app_state.dart';
import 'package:aero_iptv/app/di/infrastructure_providers.dart';
import 'package:aero_iptv/app/di/repository_providers.dart';
import 'package:aero_iptv/app/platform/api_key_store.dart';
import 'package:aero_iptv/app/platform/saved_subtitles.dart';
import 'package:aero_iptv/design_system/components/progress_track.dart';
import 'package:aero_iptv/features/media_detail/widgets/episode_lines.dart';
import 'package:aero_iptv/features/player/player_target.dart';
import 'package:aero_iptv/features/player/screens/player_screen.dart';
import 'package:aero_iptv/focus/focus_frame.dart';
import 'package:aero_iptv/focus/dpad_shortcuts.dart';
import 'package:aero_iptv/l10n/generated/app_localizations.dart';
import 'package:flutter/material.dart' show Icons;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_domain/iptv_domain.dart';

final class _Engine implements PlaybackEngine {
  final StreamController<PlaybackState> _states =
      StreamController<PlaybackState>.broadcast();
  final List<double> volumes = [];
  final List<PlaybackRequest> opened = [];
  final List<Duration> seeks = [];
  final List<MediaTrack?> selectedSubtitles = [];
  final StreamController<String> cues = StreamController<String>.broadcast();

  @override
  PlaybackState state = const PlaybackState();

  @override
  Stream<PlaybackState> get states => _states.stream;

  void emit(PlaybackState next) {
    state = next;
    _states.add(next);
  }

  @override
  Future<void> open(PlaybackRequest request) async => opened.add(request);

  @override
  Future<void> play() async {}

  @override
  Future<void> pause() async => paused = true;

  /// Vrai après une mise en pause demandée.
  bool paused = false;

  @override
  Future<void> seek(Duration position) async => seeks.add(position);

  @override
  Stream<String> get subtitleCues => cues.stream;

  @override
  Future<void> setVolume(double percent) async => volumes.add(percent);

  @override
  Future<void> selectAudio(MediaTrack track) async {}

  @override
  Future<void> selectSubtitle(MediaTrack? track) async =>
      selectedSubtitles.add(track);

  /// Chapitres du fichier simulé.
  List<MediaChapter> chapterList = const [];

  /// Comme mpv : le fichier chargé rejoint les pistes du lecteur.
  @override
  Future<void> loadSubtitleFile(String path) async {
    loadedSubtitles.add(path);
    emit(
      state.copyWith(
        subtitleTracks: [
          ...state.subtitleTracks,
          MediaTrack(
            id: 'fichier${loadedSubtitles.length}',
            kind: MediaTrackKind.subtitle,
            title: 'external',
            language: 'auto',
            codec: 'subrip',
            external: true,
          ),
        ],
      ),
    );
  }

  @override
  Future<void> setSubtitleDelay(Duration delay) async => delays.add(delay);

  @override
  Future<void> setSubtitleFrameRate(double? framesPerSecond) async =>
      frameRates.add(framesPerSecond);

  @override
  Stream<Duration> referenceCueStarts(MediaTrack track) {
    referenceTracks.add(track);
    return referenceCues.stream;
  }

  @override
  Future<SpeechListening> listenToSpeech() async {
    listenCalls++;
    return listenings.isEmpty
        ? const SpeechListening.failed(SpeechFailure.unsupported)
        : listenings.removeAt(0);
  }

  @override
  Future<Duration> currentPosition() async => exactPosition;

  /// Position exacte rendue au lecteur, réglée par le test.
  Duration exactPosition = Duration.zero;

  /// Écoutes du son rendues dans l'ordre, puis des échecs.
  final List<SpeechListening> listenings = [];
  int listenCalls = 0;

  /// Cadences données aux sous-titres, pistes suivies comme référence, et
  /// leurs répliques, envoyées par le test.
  final List<double?> frameRates = [];
  final List<MediaTrack> referenceTracks = [];
  // Vit autant que le test.
  // ignore: close_sinks
  final StreamController<Duration> referenceCues =
      StreamController<Duration>.broadcast();

  /// Fichiers de sous-titres affichés, et décalages demandés.
  final List<String> loadedSubtitles = [];
  final List<Duration> delays = [];

  @override
  Future<List<MediaChapter>> chapters() async => chapterList;

  @override
  Future<void> dispose() => cues.close();
}

/// Marque chaque réplique de la langue demandée.
final class _Translator implements SubtitleTranslator {
  @override
  Future<List<String>> translateTexts(
    List<String> texts, {
    required String language,
  }) async => [for (final text in texts) '$language:$text'];
}

/// Sous-titres gardés en mémoire : les tests n'écrivent pas sur le disque.
final class _MemorySubtitles extends SavedSubtitles {
  _MemorySubtitles() : super(null);

  final Map<String, Duration> delays = {};

  /// Contenus dont le décalage a été réglé à la main.
  final Set<String> manual = {};

  /// Sous-titre à rendre au prochain chargement, comme une lecture
  /// précédente l'aurait gardé.
  SavedSubtitle? saved;

  @override
  Future<SavedSubtitle?> load(String contentKey) async => saved;

  @override
  Future<String?> save(
    String contentKey,
    String subtitle, {
    double? fps,
  }) async => 'memoire/$contentKey.srt';

  @override
  Future<void> saveDelay(
    String contentKey,
    Duration delay, {
    bool manual = false,
  }) async {
    delays[contentKey] = delay;
    if (manual) {
      this.manual.add(contentKey);
    } else {
      this.manual.remove(contentKey);
    }
  }

  @override
  Future<void> forget(String contentKey) async => delays.remove(contentKey);
}

/// Un seul sous-titre trouvé, en avance de 2,4 s sur la vidéo.
final class _ShiftedSubtitles implements SubtitleSearchRepository {
  static const List<int> starts = [
    61200,
    64900,
    66100,
    70800,
    75300,
    77050,
    82400,
    86900,
    90100,
    94800,
    99300,
    101700,
    108200,
    113900,
  ];

  @override
  Future<List<SubtitleResult>> search(SubtitleQuery query) async => const [
    SubtitleResult(
      id: '1',
      source: SubtitleSource.openSubtitles,
      language: 'fr',
      release: 'Lagon.1080p.WEB',
      address: 'https://s/1',
      framesPerSecond: 23.976,
    ),
  ];

  @override
  Future<String> download(SubtitleResult result) async => [
    for (final (index, ms) in starts.indexed)
      '${index + 1}\n00:01:${((ms - 2400 - 60000) / 1000).toStringAsFixed(3).padLeft(6, '0').replaceAll('.', ',')}'
          ' --> 00:03:00,000\nRéplique $index\n',
  ].join('\n');
}

/// Une réplique toutes les 4 à 9 s pendant 10 minutes, chacune nommée.
final List<SubtitleCue> _spokenCues = () {
  final random = Random(4);
  final cues = <SubtitleCue>[];
  var at = 3000;
  while (at < 600000) {
    final length = 1000 + random.nextInt(2500);
    cues.add((
      start: Duration(milliseconds: at),
      end: Duration(milliseconds: at + length),
      text: 'Réplique ${cues.length}',
    ));
    at += length + 1000 + random.nextInt(4500);
  }
  return cues;
}();

String _srtTime(Duration time) {
  String two(int value) => value.toString().padLeft(2, '0');
  final ms = (time.inMilliseconds % 1000).toString().padLeft(3, '0');
  return '${two(time.inHours)}:${two(time.inMinutes % 60)}:'
      '${two(time.inSeconds % 60)},$ms';
}

/// Un seul sous-titre trouvé, à la même cadence que la vidéo :
/// [_spokenCues].
final class _SpokenSubtitles implements SubtitleSearchRepository {
  @override
  Future<List<SubtitleResult>> search(SubtitleQuery query) async => const [
    SubtitleResult(
      id: '2',
      source: SubtitleSource.openSubtitles,
      language: 'fr',
      release: 'Lagon.VOSTFR',
      address: 'https://s/2',
      framesPerSecond: 23.976,
    ),
  ];

  @override
  Future<String> download(SubtitleResult result) async => [
    for (final (index, cue) in _spokenCues.indexed)
      '${index + 1}\n${_srtTime(cue.start)} --> ${_srtTime(cue.end)}\n'
          '${cue.text}\n',
  ].join('\n');
}

const SubtitleResult _anyResult = SubtitleResult(
  id: '2',
  source: SubtitleSource.openSubtitles,
  language: 'fr',
  release: 'Lagon.VOSTFR',
  address: 'https://s/2',
);

/// 90 s de son à partir de 2 minutes, où l'on parle quand les répliques
/// décalées de [shift] s'affichent.
SpeechListening _voice(Duration shift) {
  const from = Duration(minutes: 2);
  final frames = Uint8List(9000);
  for (final cue in _spokenCues) {
    final start = (cue.start + shift - from).inMilliseconds ~/ 10;
    final end = (cue.end + shift - from).inMilliseconds ~/ 10 - 30;
    for (var i = max(0, start); i < min(frames.length, end); i++) {
      frames[i] = speechVoice;
    }
  }
  return SpeechListening.heard(SpeechTrack(start: from, frames: frames));
}

/// Une clé DeepL dont le quota est atteint : HTTP 456.
final class _QuotaTranslator implements SubtitleTranslator {
  @override
  Future<List<String>> translateTexts(
    List<String> texts, {
    required String language,
  }) async => throw const ServerFailure('Quota atteint.', status: 456);
}

/// La clé n'arrive du coffre qu'au moment où le test le décide.
final class _LateKeyStore implements ApiKeyStore {
  final Completer<String?> key = Completer();

  @override
  Future<String?> read(String name) => key.future;

  @override
  Future<void> write(String name, String? value) async {}
}

final class _NoProgress implements WatchProgressRepository {
  _NoProgress([this.known = const []]);

  /// Positions déjà enregistrées, toutes versions confondues.
  final List<WatchProgress> known;
  final List<WatchProgress> saved = [];

  @override
  Future<List<WatchProgress>> progressOf(int sourceId, String key) async => [
    for (final item in known)
      if (item.workKey == key || item.seriesKey == key) item,
  ];

  @override
  Future<List<WatchProgress>> history(int sourceId, {int limit = 500}) async =>
      const [];

  @override
  Future<void> hide(int sourceId, String groupKey) async {}

  @override
  Future<void> save(WatchProgress progress) async => saved.add(progress);

  @override
  Future<List<WatchProgress>> continueWatching(
    int sourceId, {
    int limit = 20,
  }) async => const [];

  @override
  Future<void> remove(int sourceId, String contentKey) async {}
}

final class _NoCredentials implements CredentialStore {
  @override
  Future<PlaylistCredentials?> read(int sourceId) async => null;

  @override
  Future<void> write(int sourceId, PlaylistCredentials credentials) async {}

  @override
  Future<void> delete(int sourceId) async {}
}

PlayerTarget _target(
  ContentKind kind, {
  PlayerVersionLoader? versions,
  String title = 'Lagon',
}) => PlayerTarget(
  versions: versions,
  item: PlaybackItem(
    sourceId: 1,
    contentKey: 'cle',
    title: title,
    kind: kind,
    locator: const DirectStream('http://127.0.0.1/flux'),
  ),
);

PlayerTarget _episode({PlayerTarget? next}) => PlayerTarget(
  next: (_) async => next,
  item: const PlaybackItem(
    sourceId: 1,
    contentKey: 'e1',
    title: 'Lagon S1 E1',
    kind: ContentKind.series,
    locator: DirectStream('http://127.0.0.1/flux'),
    season: 1,
    episode: 1,
  ),
);

PlaybackState _playingAt(Duration position) => PlaybackState(
  status: PlaybackStatus.playing,
  position: position,
  duration: _playing.duration,
  audioTracks: _playing.audioTracks,
  subtitleTracks: _playing.subtitleTracks,
);

const PlaybackState _playing = PlaybackState(
  status: PlaybackStatus.playing,
  position: Duration(minutes: 10),
  duration: Duration(minutes: 40),
  audioTracks: [
    MediaTrack(
      id: '1',
      kind: MediaTrackKind.audio,
      language: 'fre',
      channelCount: 2,
    ),
    MediaTrack(
      id: '2',
      kind: MediaTrackKind.audio,
      language: 'eng',
      channelCount: 1,
    ),
    MediaTrack(
      id: '3',
      kind: MediaTrackKind.audio,
      language: 'jpn',
      channelCount: 6,
    ),
  ],
  subtitleTracks: [
    MediaTrack(id: '1', kind: MediaTrackKind.subtitle, language: 'ger'),
  ],
);

const PlaybackState _withEnglishSubtitles = PlaybackState(
  status: PlaybackStatus.playing,
  position: Duration(minutes: 10),
  duration: Duration(minutes: 40),
  subtitleTracks: [
    MediaTrack(
      id: '1',
      kind: MediaTrackKind.subtitle,
      language: 'ger',
      codec: 'subrip',
    ),
    MediaTrack(
      id: '2',
      kind: MediaTrackKind.subtitle,
      language: 'eng',
      codec: 'subrip',
    ),
  ],
);

Future<_Engine> _pump(
  WidgetTester tester,
  PlayerTarget target, {
  String language = 'fr',
  Size window = const Size(1920, 1080),
  Widget home = const SizedBox.shrink(),
  ApiKeyStore keys = const MemorylessApiKeyStore(),
  PlaybackState state = _playing,
  SubtitleTranslator? translator,
  List<MediaChapter> chapters = const [],
  _NoProgress? progress,
  CatalogRepository? catalog,
  SubtitleSearchRepository? subtitles,
  _MemorySubtitles? saved,
}) async {
  tester.view
    ..physicalSize = window
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final engine = _Engine()..chapterList = chapters;
  final navigator = GlobalKey<NavigatorState>();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        settingsProvider.overrideWithValue(AppSettings(languageCode: language)),
        apiKeyStoreProvider.overrideWithValue(keys),
        if (translator != null)
          subtitleTranslatorProvider.overrideWithValue(translator),
        playbackEngineFactoryProvider.overrideWithValue(() => engine),
        // Aucune base communautaire : seuls les chapitres du fichier comptent.
        findMediaSegmentsProvider.overrideWithValue(
          const FindMediaSegments(null),
        ),
        videoSurfaceBuilderProvider.overrideWithValue(
          (_) => const SizedBox.expand(),
        ),
        watchProgressRepositoryProvider.overrideWithValue(
          progress ?? _NoProgress(),
        ),
        resolveStreamUrlProvider.overrideWithValue(
          ResolveStreamUrl(_NoCredentials()),
        ),
        if (catalog != null)
          catalogRepositoryProvider.overrideWithValue(catalog),
        if (subtitles != null)
          subtitleSearchRepositoryProvider.overrideWithValue(subtitles),
        videoFrameRateProvider.overrideWithValue((_) async => 23.976),
        savedSubtitlesProvider.overrideWithValue(saved ?? _MemorySubtitles()),
      ],
      child: WidgetsApp(
        navigatorKey: navigator,
        color: const Color(0xFF000000),
        locale: Locale(language),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        shortcuts: dpadShortcuts,
        // Comme l'application : Retour ferme l'écran du dessus.
        actions: {
          ...WidgetsApp.defaultActions,
          BackIntent: CallbackAction<BackIntent>(
            onInvoke: (_) => navigator.currentState?.maybePop(),
          ),
        },
        home: home,
        pageRouteBuilder: <T>(settings, builder) => PageRouteBuilder<T>(
          settings: settings,
          pageBuilder: (context, _, _) => builder(context),
        ),
      ),
    ),
  );
  unawaited(navigator.currentState!.push(playerRoute(target)));
  await tester.pump();
  await tester.pump();
  engine.emit(state);
  await tester.pump();
  await tester.pump();
  // Les chapitres arrivent juste après la durée.
  await tester.pump();
  return engine;
}

/// Vrai si l'élément qui a le focus le montre par son cadre.
bool _focusIsVisible(WidgetTester tester) {
  final context = FocusManager.instance.primaryFocus?.context;
  if (context == null) return false;
  var visible = false;
  void visit(Element element) {
    if (element.widget case FocusFrame(focused: true)) visible = true;
    if (!visible) element.visitChildren(visit);
  }

  (context as Element).visitChildren(visit);
  context.visitAncestorElements((element) {
    if (element.widget case FocusFrame(focused: true)) visible = true;
    return !visible;
  });
  return visible;
}

/// Touche de télécommande. Retour s'y simule par Échap : le simulateur n'a pas
/// de touche physique pour le Retour d'Android, que le lecteur traite pareil.
Future<void> _press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pump();
  await tester.pump();
}

/// Ferme l'écran, ce qui annule ses minuteries.
Future<void> _leave(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 6));
}

void main() {
  testWidgets('le direct n affiche que les commandes demandées', (
    tester,
  ) async {
    await _pump(
      tester,
      _target(ContentKind.live, versions: (_, _) async => const []),
    );

    expect(find.text('Pause'), findsOneWidget);
    expect(find.text('Version'), findsOneWidget);
    expect(find.text('Lecteur externe'), findsOneWidget);
    expect(find.text('Lagon'), findsNothing);
    expect(find.text('Audio'), findsNothing);
    expect(find.text('Sous-titres'), findsNothing);
    expect(find.textContaining('Fin à'), findsNothing);
    await _leave(tester);
  });

  testWidgets('la VOD affiche titre, heure de fin et pistes', (tester) async {
    await _pump(
      tester,
      _target(ContentKind.movie, versions: (_, _) async => const []),
    );

    expect(find.text('Lagon'), findsOneWidget);
    expect(find.textContaining('Fin à'), findsOneWidget);
    expect(find.text('Audio'), findsOneWidget);
    expect(find.text('Sous-titres'), findsOneWidget);
    await _leave(tester);
  });

  testWidgets('l heure de fin est dans l horloge, en haut à droite', (
    tester,
  ) async {
    await _pump(tester, _target(ContentKind.movie));

    final end = tester.getRect(find.textContaining('Fin à'));
    expect(end.top, lessThan(150));
    expect(end.left, greaterThan(tester.view.physicalSize.width / 2));
    await _leave(tester);
  });

  group('barre de temps', () {
    Future<void> focusSeekBar(WidgetTester tester) async {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'PlayerSeekBar');
    }

    testWidgets('chaque flèche saute de 30 secondes', (tester) async {
      final engine = await _pump(tester, _target(ContentKind.movie));
      await focusSeekBar(tester);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump(const Duration(seconds: 1));

      expect(engine.seeks, [const Duration(minutes: 10, seconds: 30)]);

      engine.emit(_playingAt(const Duration(minutes: 10, seconds: 30)));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump(const Duration(seconds: 1));

      expect(engine.seeks.last, const Duration(minutes: 10));
      await _leave(tester);
    });

    testWidgets('des appuis rapides s additionnent', (tester) async {
      final engine = await _pump(tester, _target(ContentKind.movie));
      await focusSeekBar(tester);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump(const Duration(seconds: 1));

      // Un seul saut pour le moteur : un stick ne suivrait pas trois recherches.
      expect(engine.seeks, [const Duration(minutes: 11, seconds: 30)]);
      expect(find.text('11:30'), findsOneWidget);
      await _leave(tester);
    });

    testWidgets('s arrête au début et avant la fin', (tester) async {
      final engine = await _pump(tester, _target(ContentKind.movie));
      await focusSeekBar(tester);
      engine.emit(_playingAt(const Duration(seconds: 10)));
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump(const Duration(seconds: 1));
      expect(engine.seeks.last, Duration.zero);

      engine.emit(_playingAt(const Duration(minutes: 39, seconds: 50)));
      await tester.pump(const Duration(seconds: 5));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump(const Duration(seconds: 1));
      expect(engine.seeks.last, const Duration(minutes: 39, seconds: 59));
      await _leave(tester);
    });

    testWidgets('un clic place la lecture', (tester) async {
      final engine = await _pump(tester, _target(ContentKind.movie));
      final start = tester.getRect(find.text('10:00'));
      final end = tester.getRect(find.text('40:00'));

      await tester.tapAt(Offset((start.right + end.left) / 2, start.center.dy));
      await tester.pump(const Duration(seconds: 1));

      expect(engine.seeks.single.inSeconds, closeTo(20 * 60, 10));
      await _leave(tester);
    });

    testWidgets('glisser ne saute qu au relâchement', (tester) async {
      final engine = await _pump(tester, _target(ContentKind.movie));
      final start = tester.getRect(find.text('10:00'));
      final end = tester.getRect(find.text('40:00'));
      final y = start.center.dy;

      final gesture = await tester.startGesture(Offset(start.right + 60, y));
      await gesture.moveTo(Offset((start.right + end.left) / 2, y));
      await tester.pump();
      await gesture.moveBy(const Offset(20, 0));
      await tester.pump(const Duration(seconds: 1));
      expect(engine.seeks, isEmpty);

      await gesture.up();
      await tester.pump(const Duration(seconds: 1));

      expect(engine.seeks, hasLength(1));
      await _leave(tester);
    });

    testWidgets('surcouche fermée, une flèche saute et l ouvre', (
      tester,
    ) async {
      final engine = await _pump(tester, _target(ContentKind.movie));
      await tester.pump(const Duration(seconds: 6));
      expect(find.text('Audio'), findsNothing);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      await tester.pump();

      expect(find.text('Audio'), findsOneWidget);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'PlayerSeekBar');
      await tester.pump(const Duration(seconds: 1));
      expect(engine.seeks, [const Duration(minutes: 10, seconds: 30)]);
      await _leave(tester);
    });

    testWidgets('le direct n a pas de barre de temps', (tester) async {
      await _pump(tester, _target(ContentKind.live));
      expect(find.text('40:00'), findsNothing);
      await _leave(tester);
    });
  });

  group('télécommande', () {
    testWidgets('Retour masque d abord les commandes, puis quitte', (
      tester,
    ) async {
      await _pump(tester, _target(ContentKind.movie));
      expect(find.text('Pause'), findsOneWidget);

      await _press(tester, LogicalKeyboardKey.escape);
      expect(find.text('Pause'), findsNothing);
      expect(find.byType(PlayerScreen), findsOneWidget);

      await _press(tester, LogicalKeyboardKey.escape);
      expect(find.byType(PlayerScreen), findsNothing);
      await _leave(tester);
    });

    testWidgets('le retour système d Android suit la même règle', (
      tester,
    ) async {
      await _pump(tester, _target(ContentKind.movie));

      // Retour sans touche : geste, ou télécommande qui ne passe pas par
      // Flutter.
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump();
      expect(find.text('Pause'), findsNothing);
      expect(find.byType(PlayerScreen), findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump();
      expect(find.byType(PlayerScreen), findsNothing);
      await _leave(tester);
    });

    testWidgets('la croix ferme, même commandes ouvertes', (tester) async {
      await _pump(tester, _target(ContentKind.movie));

      await tester.tap(find.byIcon(Icons.close));
      await tester.pump();
      await tester.pump();

      expect(find.byType(PlayerScreen), findsNothing);
      await _leave(tester);
    });

    testWidgets('Retour masque aussi les commandes en pause', (tester) async {
      await _pump(
        tester,
        _target(ContentKind.movie),
        state: const PlaybackState(
          status: PlaybackStatus.paused,
          position: Duration(minutes: 10),
          duration: Duration(minutes: 40),
        ),
      );

      await _press(tester, LogicalKeyboardKey.escape);

      expect(find.byType(PlayerScreen), findsOneWidget);
      expect(find.text('40:00'), findsNothing);
      await _leave(tester);
    });

    testWidgets('la croix se rejoint au D-pad et ferme la lecture', (
      tester,
    ) async {
      await _pump(tester, _target(ContentKind.movie));

      await _press(tester, LogicalKeyboardKey.arrowUp);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'PlayerSeekBar');
      await _press(tester, LogicalKeyboardKey.arrowUp);
      expect(_focusIsVisible(tester), isTrue);
      await _press(tester, LogicalKeyboardKey.enter);

      expect(find.byType(PlayerScreen), findsNothing);
      await _leave(tester);
    });

    testWidgets('le focus reste visible partout dans les commandes', (
      tester,
    ) async {
      await _pump(tester, _target(ContentKind.movie));
      for (final key in [
        LogicalKeyboardKey.arrowRight,
        LogicalKeyboardKey.arrowRight,
        LogicalKeyboardKey.arrowRight,
        LogicalKeyboardKey.arrowRight,
        LogicalKeyboardKey.arrowRight,
        LogicalKeyboardKey.arrowRight,
        LogicalKeyboardKey.arrowUp,
        LogicalKeyboardKey.arrowUp,
        LogicalKeyboardKey.arrowUp,
        LogicalKeyboardKey.arrowDown,
        LogicalKeyboardKey.arrowDown,
        LogicalKeyboardKey.arrowDown,
        LogicalKeyboardKey.arrowLeft,
      ]) {
        await _press(tester, key);
        expect(_focusIsVisible(tester), isTrue, reason: key.keyLabel);
      }
      await _leave(tester);
    });

    testWidgets('avance et retour rapides sautent de 30 secondes', (
      tester,
    ) async {
      final engine = await _pump(tester, _target(ContentKind.movie));

      await _press(tester, LogicalKeyboardKey.mediaFastForward);
      await tester.pump(const Duration(seconds: 1));
      await _press(tester, LogicalKeyboardKey.mediaRewind);
      await _press(tester, LogicalKeyboardKey.mediaRewind);
      await tester.pump(const Duration(seconds: 1));

      expect(engine.seeks, [
        const Duration(minutes: 10, seconds: 30),
        const Duration(minutes: 9, seconds: 30),
      ]);
      await _leave(tester);
    });

    testWidgets('OK maintenu ne valide qu une fois', (tester) async {
      final engine = await _pump(
        tester,
        _episode(),
        state: _playingAt(const Duration(seconds: 45)),
        chapters: const [
          MediaChapter(title: 'Intro', start: Duration(seconds: 30)),
          MediaChapter(
            title: 'Épisode',
            start: Duration(minutes: 1, seconds: 30),
          ),
        ],
      );
      await tester.pump(const Duration(seconds: 6));
      await tester.pump();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
      for (var i = 0; i < 5; i++) {
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
      }
      await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
      await tester.pump(const Duration(seconds: 1));

      expect(engine.seeks, [const Duration(minutes: 1, seconds: 30)]);
      // Les commandes ne se sont pas ouvertes sous les répétitions.
      expect(find.text('Pause'), findsNothing);
      await _leave(tester);
    });

    testWidgets('passer au second plan enregistre la position', (tester) async {
      final progress = _NoProgress();
      await _pump(tester, _target(ContentKind.movie), progress: progress);
      expect(progress.saved, isEmpty);

      // Touche Accueil : l'application passe au second plan.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();

      expect(progress.saved.single.position, const Duration(minutes: 10));
      // Retour au premier plan, en repassant par « inactif ».
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await _leave(tester);
    });

    testWidgets('un menu ouvert garde les commandes', (tester) async {
      await _pump(tester, _target(ContentKind.movie));

      await tester.tap(find.text('Audio'));
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(seconds: 8));
      await _press(tester, LogicalKeyboardKey.escape);

      expect(find.text('Pause'), findsOneWidget);
      expect(_focusIsVisible(tester), isTrue);
      await _leave(tester);
    });
  });

  group('épisode', () {
    const skipIntro = "Passer l'intro";
    const nextEpisode = 'Épisode suivant';
    const inIntro = Duration(seconds: 45);
    const introEnd = Duration(minutes: 1, seconds: 30);
    const inCredits = Duration(minutes: 38, seconds: 30);

    /// Chapitres d'un épisode de 40 minutes : intro, épisode, générique.
    const chapters = [
      MediaChapter(title: 'Intro', start: Duration(seconds: 30)),
      MediaChapter(title: 'Épisode', start: introEnd),
      MediaChapter(title: 'Credits', start: Duration(minutes: 38)),
    ];

    PlayerTarget withNext() =>
        _episode(next: _target(ContentKind.series, title: 'Lagon S1 E2'));

    testWidgets('passer l intro va à sa fin, une seule fois', (tester) async {
      final engine = await _pump(
        tester,
        _episode(),
        state: _playingAt(inIntro),
        chapters: chapters,
      );

      await tester.tap(find.text(skipIntro));
      await tester.pump(const Duration(seconds: 1));

      expect(engine.seeks, [introEnd]);
      expect(find.text(skipIntro), findsNothing);
      await _leave(tester);
    });

    testWidgets('hors de l intro, aucun bouton', (tester) async {
      await _pump(
        tester,
        _episode(),
        state: _playingAt(const Duration(minutes: 5)),
        chapters: chapters,
      );

      expect(find.text(skipIntro), findsNothing);
      await _leave(tester);
    });

    testWidgets('sans donnée, aucun bouton à une position devinée', (
      tester,
    ) async {
      final engine = await _pump(
        tester,
        withNext(),
        state: _playingAt(inIntro),
      );
      expect(find.text(skipIntro), findsNothing);

      engine.emit(_playingAt(inCredits));
      await tester.pump();
      await tester.pump();

      expect(find.text(nextEpisode), findsNothing);
      await _leave(tester);
    });

    testWidgets('un film sans chapitre n a ni intro ni suite', (tester) async {
      await _pump(
        tester,
        _target(ContentKind.movie),
        state: _playingAt(inIntro),
      );

      expect(find.text(skipIntro), findsNothing);
      expect(find.text(nextEpisode), findsNothing);
      await _leave(tester);
    });

    testWidgets('le bouton se propose seul, puis part au bout de 7 s', (
      tester,
    ) async {
      await _pump(
        tester,
        _episode(),
        state: _playingAt(inIntro),
        chapters: chapters,
      );
      // Les commandes se ferment : le bouton reste posé sur la vidéo.
      await tester.pump(const Duration(seconds: 6));
      expect(find.text('Pause'), findsNothing);
      expect(find.text(skipIntro), findsOneWidget);

      await tester.pump(const Duration(seconds: 2));

      expect(find.text(skipIntro), findsNothing);
      await _leave(tester);
    });

    testWidgets('ouvrir les commandes pendant l intro le repropose', (
      tester,
    ) async {
      await _pump(
        tester,
        _episode(),
        state: _playingAt(inIntro),
        chapters: chapters,
      );
      await tester.pump(const Duration(seconds: 8));
      expect(find.text(skipIntro), findsNothing);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();

      expect(find.text('Pause'), findsOneWidget);
      expect(find.text(skipIntro), findsOneWidget);
      await _leave(tester);
    });

    testWidgets('même en pause, le bouton part au bout de 7 s', (tester) async {
      final engine = await _pump(
        tester,
        _episode(),
        state: PlaybackState(
          status: PlaybackStatus.paused,
          position: inIntro,
          duration: _playing.duration,
        ),
        chapters: chapters,
      );
      expect(find.text(skipIntro), findsOneWidget);

      await tester.pump(const Duration(seconds: 8));

      // Les commandes restent ouvertes pendant la pause, sans le bouton.
      expect(
        find.text(lookupAppLocalizations(const Locale('fr')).playerPlay),
        findsOneWidget,
      );
      expect(find.text(skipIntro), findsNothing);
      expect(engine.seeks, isEmpty);
      await _leave(tester);
    });

    testWidgets('commandes fermées, le bouton d intro a le focus', (
      tester,
    ) async {
      await _pump(
        tester,
        _episode(),
        state: _playingAt(inIntro),
        chapters: chapters,
      );
      await tester.pump(const Duration(seconds: 6));
      await tester.pump();

      expect(FocusManager.instance.primaryFocus?.debugLabel, 'PlayerPrompt');
      expect(_focusIsVisible(tester), isTrue);
      await _leave(tester);
    });

    testWidgets('Retour retire le bouton d intro avant de quitter', (
      tester,
    ) async {
      await _pump(
        tester,
        _episode(),
        state: _playingAt(inIntro),
        chapters: chapters,
      );
      await tester.pump(const Duration(seconds: 6));
      await tester.pump();

      await _press(tester, LogicalKeyboardKey.escape);
      expect(find.text(skipIntro), findsNothing);
      expect(find.byType(PlayerScreen), findsOneWidget);

      await _press(tester, LogicalKeyboardKey.escape);
      expect(find.byType(PlayerScreen), findsNothing);
      await _leave(tester);
    });

    testWidgets('commandes fermées, valider passe l intro', (tester) async {
      final engine = await _pump(
        tester,
        _episode(),
        state: _playingAt(inIntro),
        chapters: chapters,
      );
      await tester.pump(const Duration(seconds: 6));
      expect(find.text('Pause'), findsNothing);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump(const Duration(seconds: 1));

      expect(engine.seeks, [introEnd]);
      expect(find.text('Pause'), findsNothing);
      await _leave(tester);
    });

    testWidgets('l épisode suivant n est proposé que pendant le générique', (
      tester,
    ) async {
      final engine = await _pump(
        tester,
        withNext(),
        state: _playingAt(const Duration(minutes: 20)),
        chapters: chapters,
      );
      await tester.pump();
      expect(find.text('Pause'), findsOneWidget);
      expect(find.text(nextEpisode), findsNothing);

      await tester.pump(const Duration(seconds: 6));
      engine.emit(_playingAt(inCredits));
      // L'état passe par la session avant d'atteindre l'écran.
      await tester.pump();
      await tester.pump();
      expect(find.text('Pause'), findsNothing);
      expect(find.text(nextEpisode), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      await tester.pump();

      expect(find.text('Lagon S1 E2'), findsOneWidget);
      expect(engine.opened, hasLength(2));
      await _leave(tester);
    });

    testWidgets('le dernier épisode n a pas de bouton suivant', (tester) async {
      await _pump(
        tester,
        _episode(),
        state: _playingAt(inCredits),
        chapters: chapters,
      );

      expect(find.text(nextEpisode), findsNothing);
      await _leave(tester);
    });

    testWidgets('au milieu de l épisode, rien ne recouvre la vidéo', (
      tester,
    ) async {
      await _pump(
        tester,
        withNext(),
        state: _playingAt(const Duration(minutes: 20)),
        chapters: chapters,
      );
      await tester.pump(const Duration(seconds: 6));

      expect(find.text(skipIntro), findsNothing);
      expect(find.text(nextEpisode), findsNothing);
      await _leave(tester);
    });

    testWidgets('une recherche de suite en échec ne gêne pas la lecture', (
      tester,
    ) async {
      await _pump(
        tester,
        PlayerTarget(
          next: (_) async => throw const NetworkFailure('hors ligne'),
          item: _episode().item,
        ),
        state: _playingAt(inCredits),
        chapters: chapters,
      );

      expect(tester.takeException(), isNull);
      expect(find.text(nextEpisode), findsNothing);
      await _leave(tester);
    });
  });

  testWidgets('le menu audio donne la langue et les canaux', (tester) async {
    await _pump(tester, _target(ContentKind.movie));

    await tester.tap(find.text('Audio'));
    await tester.pump();
    await tester.pump();

    expect(find.text('Français (stéréo)'), findsOneWidget);
    expect(find.text('Anglais (mono)'), findsOneWidget);
    expect(find.text('Japonais (5.1)'), findsOneWidget);
    await _leave(tester);
  });

  testWidgets('le menu des sous-titres suit l ordre demandé', (tester) async {
    await _pump(tester, _target(ContentKind.movie));

    await tester.tap(find.text('Sous-titres'));
    await tester.pump();
    await tester.pump();

    final disable = tester.getTopLeft(find.text('Désactiver')).dy;
    final track = tester.getTopLeft(find.text('Allemand')).dy;
    expect(disable, lessThan(track));
    expect(find.text('Traduire les sous-titres'), findsNothing);
    await _leave(tester);
  });

  testWidgets(
    'une clé DeepL lue après l ouverture du lecteur sert quand même',
    (tester) async {
      final store = _LateKeyStore();
      final engine = await _pump(
        tester,
        _target(ContentKind.movie),
        keys: store,
        state: _withEnglishSubtitles,
      );

      store.key.complete('cle:fx');
      await tester.pump();
      await tester.pump();

      await tester.tap(find.text('Sous-titres'));
      await tester.pump();
      await tester.pump();
      await tester.tap(find.text('Traduire les sous-titres'));
      await tester.pump();
      await tester.pump();
      await tester.tap(find.text('Français'));
      await tester.pump();
      await tester.pump();
      await tester.pump();

      expect(find.textContaining('ne contient aucun'), findsNothing);
      expect(engine.selectedSubtitles.single?.language, 'eng');
      await _leave(tester);
    },
  );

  group('traduire les sous-titres', () {
    Future<_Engine> openLanguages(
      WidgetTester tester, {
      PlaybackState state = _withEnglishSubtitles,
    }) async {
      final engine = await _pump(
        tester,
        _target(ContentKind.movie),
        state: state,
        translator: _Translator(),
      );
      await tester.tap(find.text('Sous-titres'));
      await tester.pump();
      await tester.pump();
      await tester.tap(find.text('Traduire les sous-titres'));
      await tester.pump();
      await tester.pump();
      return engine;
    }

    testWidgets('demande d abord la langue, celle de l application en tête', (
      tester,
    ) async {
      final engine = await openLanguages(tester);

      expect(find.text('Traduire les sous-titres en'), findsOneWidget);
      expect(engine.selectedSubtitles, isEmpty);
      final first = tester.getTopLeft(find.text('Français')).dy;
      final next = tester.getTopLeft(find.text('Allemand')).dy;
      expect(first, lessThan(next));
      await _leave(tester);
    });

    testWidgets('traduit la piste anglaise vers la langue choisie', (
      tester,
    ) async {
      final engine = await openLanguages(tester);

      // Le français est en tête : l'espagnol est plus bas dans la liste.
      await tester.tap(find.text('Bulgare'));
      await tester.pump();
      await tester.pump();
      await tester.pump();
      expect(engine.selectedSubtitles.single?.language, 'eng');

      engine.cues.add('Hello');
      await tester.pump();
      await tester.pump();
      await tester.pump();

      expect(find.text('bg:Hello'), findsOneWidget);
      await _leave(tester);
    });

    testWidgets('annuler le choix ne touche à rien', (tester) async {
      final engine = await openLanguages(tester);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await tester.pump();

      expect(engine.selectedSubtitles, isEmpty);
      await _leave(tester);
    });
  });

  testWidgets('un sous-titre téléchargé se recale seul sur la piste du '
      'flux', (tester) async {
    final engine = await _pump(
      tester,
      _target(ContentKind.movie),
      state: _withEnglishSubtitles,
      subtitles: _ShiftedSubtitles(),
    );
    await tester.tap(find.text('Sous-titres'));
    await tester.pump();
    await tester.pump();
    await tester.tap(find.text('Rechercher des sous-titres'));
    for (var i = 0; i < 4; i++) {
      await tester.pump();
    }
    await tester.tap(find.text('Lagon.1080p.WEB'));
    for (var i = 0; i < 6; i++) {
      await tester.pump();
    }
    expect(engine.loadedSubtitles, hasLength(1));
    expect(find.text('Synchronisation des sous-titres…'), findsOneWidget);
    // Même cadence que la vidéo : rien à remettre à l'échelle.
    expect(engine.frameRates.last, isNull);
    // Une piste de texte du flux, quelle que soit sa langue : ses horaires
    // sont justes.
    expect(engine.referenceTracks, hasLength(1));

    for (final ms in _ShiftedSubtitles.starts) {
      engine.referenceCues.add(Duration(milliseconds: ms));
    }
    for (var i = 0; i < 4; i++) {
      await tester.pump();
    }

    expect(engine.delays.last, const Duration(milliseconds: 2400));
    expect(
      find.text('Sous-titres recalés automatiquement (+2,4 s)'),
      findsOneWidget,
    );
    expect(find.text('Synchronisation des sous-titres…'), findsNothing);
    // La piste reste suivie, pour corriger le décalage plus loin.
    expect(engine.referenceCues.hasListener, isTrue);
    await _leave(tester);
  });

  group('synchronisation d un sous-titre téléchargé', () {
    Future<_Engine> chooseSubtitle(WidgetTester tester) async {
      final engine = await _pump(
        tester,
        _target(ContentKind.movie),
        state: _withEnglishSubtitles,
        subtitles: _ShiftedSubtitles(),
      );
      await tester.tap(find.text('Sous-titres'));
      await tester.pump();
      await tester.pump();
      await tester.tap(find.text('Rechercher des sous-titres'));
      for (var i = 0; i < 4; i++) {
        await tester.pump();
      }
      await tester.tap(find.text('Lagon.1080p.WEB'));
      for (var i = 0; i < 6; i++) {
        await tester.pump();
      }
      return engine;
    }

    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 4; i++) {
        await tester.pump();
      }
    }

    testWidgets('sans accord, trois essais, puis la voix, puis une notice '
        'discrète', (tester) async {
      final engine = await chooseSubtitle(tester);
      // Des répliques sans rapport avec le sous-titre choisi.
      for (var i = 0; i < 36; i++) {
        engine.referenceCues.add(Duration(milliseconds: 5000 + i * 7300));
        await tester.pump();
      }
      await settle(tester);

      // La voix prend le relais : la mention reste.
      expect(engine.referenceCues.hasListener, isFalse);
      expect(find.text('Synchronisation des sous-titres…'), findsOneWidget);
      expect(engine.listenCalls, 0);

      // Ce flux ne se laisse pas écouter.
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      await settle(tester);

      expect(engine.listenCalls, 1);
      expect(engine.delays.where((delay) => delay != Duration.zero), isEmpty);
      expect(
        find.textContaining('Synchronisation automatique impossible'),
        findsOneWidget,
      );
      expect(find.text('Synchronisation des sous-titres…'), findsNothing);
      await _leave(tester);
    });

    testWidgets('choisir une piste du flux arrête la synchronisation', (
      tester,
    ) async {
      final engine = await chooseSubtitle(tester);
      expect(engine.referenceCues.hasListener, isTrue);

      await tester.tap(find.text('Sous-titres'));
      await tester.pump();
      await tester.pump();
      await tester.tap(find.text('Désactiver'));
      await settle(tester);

      expect(engine.referenceCues.hasListener, isFalse);
      expect(find.text('Synchronisation des sous-titres…'), findsNothing);
      for (final ms in _ShiftedSubtitles.starts) {
        engine.referenceCues.add(Duration(milliseconds: ms));
      }
      await settle(tester);
      expect(engine.delays.where((delay) => delay != Duration.zero), isEmpty);
      await _leave(tester);
    });

    testWidgets('après 4 minutes, conclut avec les répliques relevées', (
      tester,
    ) async {
      final engine = await chooseSubtitle(tester);
      for (final ms in _ShiftedSubtitles.starts.take(8)) {
        engine.referenceCues.add(Duration(milliseconds: ms));
      }
      await settle(tester);
      expect(engine.delays.last, Duration.zero);

      await tester.pump(const Duration(minutes: 4, seconds: 1));
      await settle(tester);

      expect(engine.delays.last, const Duration(milliseconds: 2400));
      await _leave(tester);
    });

    group('une fois calé', () {
      /// Recale d'abord à +2,4 s, puis envoie douze répliques de la piste
      /// du flux, décalées de [extra] en plus.
      Future<_Engine> resync(WidgetTester tester, Duration extra) async {
        final engine = await chooseSubtitle(tester);
        for (final ms in _ShiftedSubtitles.starts) {
          engine.referenceCues.add(Duration(milliseconds: ms));
        }
        await settle(tester);
        expect(engine.delays.last, const Duration(milliseconds: 2400));
        // La notice du premier recalage repart.
        await tester.pump(const Duration(seconds: 8));
        for (final ms in _ShiftedSubtitles.starts.take(12)) {
          engine.referenceCues.add(Duration(milliseconds: ms) + extra);
        }
        await settle(tester);
        return engine;
      }

      testWidgets('douze répliques plus loin, un écart visible est corrigé '
          'et signalé', (tester) async {
        final engine = await resync(tester, const Duration(seconds: 1));

        expect(engine.delays.last, const Duration(milliseconds: 3400));
        expect(
          find.text('Sous-titres recalés automatiquement (+3,4 s)'),
          findsOneWidget,
        );
        expect(find.text('Synchronisation des sous-titres…'), findsNothing);
        expect(engine.referenceCues.hasListener, isTrue);
        await _leave(tester);
      });

      testWidgets('un petit écart est corrigé sans notice', (tester) async {
        final engine = await resync(tester, const Duration(milliseconds: 300));

        expect(engine.delays.last, const Duration(milliseconds: 2700));
        expect(find.textContaining('recalés automatiquement'), findsNothing);
        await _leave(tester);
      });

      testWidgets('sous 0,2 s, rien ne change', (tester) async {
        final engine = await resync(tester, const Duration(milliseconds: 100));

        expect(engine.delays.last, const Duration(milliseconds: 2400));
        await _leave(tester);
      });

      testWidgets('un réglage à la main arrête le suivi', (tester) async {
        final engine = await chooseSubtitle(tester);
        for (final ms in _ShiftedSubtitles.starts) {
          engine.referenceCues.add(Duration(milliseconds: ms));
        }
        await settle(tester);
        await tester.tap(find.text('Sous-titres'));
        await tester.pump();
        await tester.pump();
        await tester.tap(find.text('Décalage des sous-titres'));
        await tester.pump();
        await tester.pump();
        await tester.tap(find.text('Plus tard'));
        await tester.pump();

        expect(engine.referenceCues.hasListener, isFalse);
        expect(engine.delays.last, const Duration(milliseconds: 2500));
        await _leave(tester);
      });
    });

    testWidgets('un retour en arrière ne compte pas deux fois une réplique', (
      tester,
    ) async {
      final engine = await chooseSubtitle(tester);
      // Les 6 premières répliques, revues après un retour en arrière.
      for (var pass = 0; pass < 2; pass++) {
        for (final ms in _ShiftedSubtitles.starts.take(6)) {
          engine.referenceCues.add(Duration(milliseconds: ms));
        }
      }
      await settle(tester);

      // Douze relevés, mais six répliques : la synchro continue.
      expect(find.text('Synchronisation des sous-titres…'), findsOneWidget);
      expect(engine.delays.last, Duration.zero);
      await _leave(tester);
    });
  });

  group('synchronisation sur la voix', () {
    const noText = PlaybackState(
      status: PlaybackStatus.playing,
      position: Duration(minutes: 2),
      duration: Duration(minutes: 40),
    );

    Future<_Engine> chooseSubtitle(
      WidgetTester tester, {
      List<SpeechListening> listenings = const [],
    }) async {
      final engine = await _pump(
        tester,
        _target(ContentKind.movie),
        state: noText,
        subtitles: _SpokenSubtitles(),
      );
      engine.listenings.addAll(listenings);
      await tester.tap(find.text('Sous-titres'));
      await tester.pump();
      await tester.pump();
      await tester.tap(find.text('Rechercher des sous-titres'));
      for (var i = 0; i < 4; i++) {
        await tester.pump();
      }
      await tester.tap(find.text('Lagon.VOSTFR'));
      for (var i = 0; i < 6; i++) {
        await tester.pump();
      }
      return engine;
    }

    /// Secondes de lecture, une à une, comme l'horloge de la synchro.
    Future<void> play(WidgetTester tester, int seconds) async {
      for (var i = 0; i < seconds; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      for (var i = 0; i < 4; i++) {
        await tester.pump();
      }
    }

    Future<void> openSubtitleMenu(WidgetTester tester, String entry) async {
      // Les commandes, reparties d'elles-mêmes, reviennent d'un clic.
      if (find.text('Sous-titres').evaluate().isEmpty) {
        await tester.tapAt(const Offset(960, 300));
        await tester.pump();
        await tester.pump();
      }
      await tester.tap(find.text('Sous-titres'));
      await tester.pump();
      await tester.pump();
      await tester.tap(find.text(entry));
      await tester.pump();
      await tester.pump();
    }

    testWidgets('sans piste de texte, la voix recale le sous-titre', (
      tester,
    ) async {
      final engine = await chooseSubtitle(
        tester,
        listenings: [_voice(const Duration(milliseconds: 2400))],
      );
      expect(engine.loadedSubtitles, hasLength(1));
      expect(engine.referenceTracks, isEmpty);
      expect(find.text('Synchronisation des sous-titres…'), findsOneWidget);

      // Le relais reçoit d'abord assez du film.
      await play(tester, 3);
      expect(engine.listenCalls, 0);
      await play(tester, 2);

      expect(engine.listenCalls, 1);
      expect(engine.delays.last, const Duration(milliseconds: 2400));
      expect(
        find.text('Sous-titres recalés automatiquement (+2,4 s)'),
        findsOneWidget,
      );
      expect(find.text('Synchronisation des sous-titres…'), findsNothing);

      // Le bilan accompagne le réglage du décalage.
      await openSubtitleMenu(tester, 'Décalage des sous-titres');
      expect(
        find.textContaining('+2,4 s, sur la voix (1 extrait écouté'),
        findsOneWidget,
      );
      await _leave(tester);
    });

    testWidgets('une fois calée, la voix revérifie toutes les douze '
        'répliques et affine sans bruit', (tester) async {
      final engine = await chooseSubtitle(
        tester,
        listenings: [
          _voice(const Duration(milliseconds: 2400)),
          _voice(const Duration(milliseconds: 2700)),
        ],
      );
      // La lecture avance, seconde après seconde.
      Future<void> advance(int seconds) async {
        for (var i = 0; i < seconds; i++) {
          engine.emit(
            noText.copyWith(
              position: engine.state.position + const Duration(seconds: 1),
            ),
          );
          await tester.pump(const Duration(seconds: 1));
        }
        for (var i = 0; i < 4; i++) {
          await tester.pump();
        }
      }

      await advance(5);
      expect(engine.listenCalls, 1);
      expect(engine.delays.last, const Duration(milliseconds: 2400));
      // Avant douze répliques, rien.
      await advance(40);
      expect(engine.listenCalls, 1);

      // Douze répliques après la première écoute, faite vers 2:04.
      final checkFrom = const Duration(minutes: 2, seconds: 4);
      final twelfth = _spokenCues
          .where(
            (cue) => cue.start + const Duration(milliseconds: 2400) > checkFrom,
          )
          .elementAt(11);
      final due =
          (twelfth.start + const Duration(milliseconds: 2400) - checkFrom)
              .inSeconds;
      // La première écoute a eu lieu à la 4e seconde, 45 sont passées.
      await advance(4 + due + 1 - 45);
      expect(engine.listenCalls, 2);
      expect(
        (engine.delays.last.inMilliseconds - 2700).abs(),
        lessThanOrEqualTo(30),
      );
      // 0,3 s d'écart : pas de notice.
      expect(find.textContaining('recalés automatiquement'), findsNothing);
      await _leave(tester);
    });

    testWidgets('en pause, la synchro attend', (tester) async {
      final engine = await chooseSubtitle(
        tester,
        listenings: [_voice(const Duration(milliseconds: 2400))],
      );
      engine.emit(noText.copyWith(status: PlaybackStatus.paused));
      await play(tester, 10);
      expect(engine.listenCalls, 0);

      engine.emit(noText);
      await play(tester, 5);
      expect(engine.listenCalls, 1);
      await _leave(tester);
    });

    testWidgets('un son illisible laisse le sous-titre et le dit', (
      tester,
    ) async {
      final engine = await chooseSubtitle(
        tester,
        listenings: [const SpeechListening.failed(SpeechFailure.noDecoder)],
      );
      await play(tester, 5);

      expect(engine.delays.where((delay) => delay != Duration.zero), isEmpty);
      expect(
        find.text('Synchronisation automatique impossible'),
        findsOneWidget,
      );
      expect(find.text('Synchronisation des sous-titres…'), findsNothing);

      // Plus aucune écoute.
      await play(tester, 60);
      expect(engine.listenCalls, 1);
      await openSubtitleMenu(tester, 'Décalage des sous-titres');
      expect(find.textContaining('décodeur audio absent'), findsOneWidget);
      await _leave(tester);
    });

    testWidgets('un réglage à la main arrête la synchro', (tester) async {
      final engine = await chooseSubtitle(
        tester,
        listenings: [_voice(const Duration(milliseconds: 2400))],
      );
      await openSubtitleMenu(tester, 'Décalage des sous-titres');
      await tester.tap(find.text('Plus tard'));
      await tester.pump();
      await _press(tester, LogicalKeyboardKey.escape);
      expect(find.text('Synchronisation des sous-titres…'), findsNothing);

      await play(tester, 30);
      expect(engine.listenCalls, 0);
      expect(engine.delays.last, const Duration(milliseconds: 100));
      await _leave(tester);
    });

    testWidgets('un second choix ne se cale pas sur le premier sous-titre', (
      tester,
    ) async {
      final engine = await chooseSubtitle(
        tester,
        listenings: [
          _voice(const Duration(milliseconds: 2400)),
          _voice(const Duration(milliseconds: 2400)),
        ],
      );
      await play(tester, 5);
      expect(engine.delays.last, const Duration(milliseconds: 2400));

      // Le sous-titre chargé figure parmi les pistes du lecteur, mais ni le
      // menu ni la synchro ne le prennent pour une piste du flux.
      await openSubtitleMenu(tester, 'Rechercher des sous-titres');
      for (var i = 0; i < 4; i++) {
        await tester.pump();
      }
      await tester.tap(find.text('Lagon.VOSTFR'));
      for (var i = 0; i < 6; i++) {
        await tester.pump();
      }
      expect(engine.state.subtitleTracks, hasLength(2));
      expect(engine.referenceTracks, isEmpty);
      expect(find.text('Synchronisation des sous-titres…'), findsOneWidget);

      await play(tester, 5);
      expect(engine.listenCalls, 2);
      expect(engine.delays.last, const Duration(milliseconds: 2400));
      expect(
        engine.delays.where((delay) => delay == Duration.zero),
        hasLength(2),
        reason: 'seulement la remise à zéro de chaque chargement',
      );

      // Le menu ne présente pas le fichier comme une piste du flux.
      if (find.text('Sous-titres').evaluate().isEmpty) {
        await tester.tapAt(const Offset(960, 300));
        await tester.pump();
        await tester.pump();
      }
      await tester.tap(find.text('Sous-titres'));
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('external'), findsNothing);
      expect(find.text('Décalage des sous-titres'), findsOneWidget);
      await _press(tester, LogicalKeyboardKey.escape);
      await _leave(tester);
    });

    testWidgets('après un échec, la synchro à l oreille se propose sur la '
        'vidéo', (tester) async {
      final engine = await chooseSubtitle(tester);
      await play(tester, 5);
      expect(engine.listenCalls, 1);
      expect(
        find.textContaining('Synchronisation automatique impossible'),
        findsOneWidget,
      );

      // Commandes fermées, le bouton reste posé et prend le focus.
      await tester.pump(const Duration(seconds: 6));
      await tester.pump();
      expect(find.text('Pause'), findsNothing);
      expect(find.text("Synchroniser à l'oreille"), findsOneWidget);
      expect(_focusIsVisible(tester), isTrue);

      engine.exactPosition = const Duration(minutes: 2);
      await _press(tester, LogicalKeyboardKey.enter);
      await tester.pump();
      expect(find.byKey(const ValueKey('earLine')), findsOneWidget);
      await _press(tester, LogicalKeyboardKey.escape);
      await _leave(tester);
    });

    testWidgets('le bouton de synchro à l oreille part au bout de 10 s', (
      tester,
    ) async {
      await chooseSubtitle(tester);
      await play(tester, 5);
      await tester.pump(const Duration(seconds: 6));
      await tester.pump();
      expect(find.text("Synchroniser à l'oreille"), findsOneWidget);

      await tester.pump(const Duration(seconds: 5));
      await tester.pump();
      expect(find.text("Synchroniser à l'oreille"), findsNothing);
      await _leave(tester);
    });

    group('sous-titre repris d une lecture précédente', () {
      Future<_Engine> resume(
        WidgetTester tester, {
        required bool manual,
        List<SpeechListening> listenings = const [],
      }) async {
        final file = File(
          '${Directory.systemTemp.createTempSync('aero_test').path}/garde.srt',
        )..writeAsStringSync(await _SpokenSubtitles().download(_anyResult));
        addTearDown(() => file.parent.deleteSync(recursive: true));
        final saved = _MemorySubtitles()
          ..saved = (
            path: file.path,
            delay: Duration.zero,
            fps: null,
            manual: manual,
          );
        // Les pistes connues, le sous-titre gardé revient.
        final engine = await _pump(
          tester,
          _target(ContentKind.movie),
          state: const PlaybackState(
            status: PlaybackStatus.playing,
            position: Duration(minutes: 2),
            duration: Duration(minutes: 40),
            tracksReady: true,
          ),
          subtitles: _SpokenSubtitles(),
          saved: saved,
        );
        engine.listenings.addAll(listenings);
        // Le sous-titre revient un instant après le début, lu sur le disque.
        await tester.pump(const Duration(seconds: 1));
        for (var i = 0; i < 10; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 30)),
          );
          await tester.pump();
        }
        expect(engine.loadedSubtitles, hasLength(1));
        return engine;
      }

      testWidgets('un décalage trouvé seul est revérifié sans mention', (
        tester,
      ) async {
        final engine = await resume(
          tester,
          manual: false,
          listenings: [_voice(const Duration(milliseconds: 2400))],
        );
        expect(find.text('Synchronisation des sous-titres…'), findsNothing);

        await play(tester, 5);
        expect(engine.listenCalls, 1);
        expect(engine.delays.last, const Duration(milliseconds: 2400));
        // Le faux 0 s d'une version précédente est corrigé, et se voit.
        expect(
          find.text('Sous-titres recalés automatiquement (+2,4 s)'),
          findsOneWidget,
        );
        await _leave(tester);
      });

      testWidgets('un décalage réglé à la main reste tel quel', (tester) async {
        final engine = await resume(
          tester,
          manual: true,
          listenings: [_voice(const Duration(milliseconds: 2400))],
        );
        await play(tester, 30);
        expect(engine.listenCalls, 0);
        expect(engine.referenceTracks, isEmpty);
        await _leave(tester);
      });

      testWidgets('une vérification ratée ne dit rien', (tester) async {
        final engine = await resume(tester, manual: false);
        await play(tester, 5);
        expect(engine.listenCalls, 1);
        expect(
          find.textContaining('Synchronisation automatique impossible'),
          findsNothing,
        );
        await tester.pump(const Duration(seconds: 6));
        await tester.pump();
        expect(find.text("Synchroniser à l'oreille"), findsNothing);
        await _leave(tester);
      });
    });

    group('à l oreille', () {
      /// Première réplique proposée, à 2 minutes de lecture : celle qui
      /// laisse 3 s pour la lire.
      final first = _spokenCues.indexWhere(
        (cue) => cue.start >= const Duration(minutes: 2, seconds: 3),
      );

      String line(WidgetTester tester) =>
          tester.widget<Text>(find.byKey(const ValueKey('earLine'))).data!;

      Future<_Engine> openEar(WidgetTester tester) async {
        final engine = await chooseSubtitle(tester);
        engine.exactPosition = const Duration(minutes: 2);
        await openSubtitleMenu(tester, "Synchroniser à l'oreille");
        await tester.pump();
        return engine;
      }

      testWidgets('OK quand la réplique est dite donne le décalage', (
        tester,
      ) async {
        final engine = await openEar(tester);
        expect(line(tester), 'Réplique $first');
        expect(find.text("Je l'entends"), findsOneWidget);

        // Les flèches choisissent une autre réplique.
        await _press(tester, LogicalKeyboardKey.arrowRight);
        await _press(tester, LogicalKeyboardKey.arrowRight);
        await _press(tester, LogicalKeyboardKey.arrowLeft);
        expect(line(tester), 'Réplique ${first + 1}');

        // Elle est dite 2,4 s après son horaire ; l'appui suit d'un temps
        // de réaction.
        engine.exactPosition =
            _spokenCues[first + 1].start +
            const Duration(milliseconds: 2400) +
            const Duration(milliseconds: 350);
        await _press(tester, LogicalKeyboardKey.enter);
        await tester.pump();

        expect(find.byKey(const ValueKey('earLine')), findsNothing);
        expect(engine.delays.last, const Duration(milliseconds: 2400));
        expect(find.text('Sous-titres décalés de +2,4 s'), findsOneWidget);
        // Un réglage à la main : la synchro automatique s'arrête.
        expect(find.text('Synchronisation des sous-titres…'), findsNothing);
        await _leave(tester);
      });

      testWidgets('Retour annule sans rien changer', (tester) async {
        final engine = await openEar(tester);
        final delays = engine.delays.length;
        await _press(tester, LogicalKeyboardKey.escape);

        expect(find.byKey(const ValueKey('earLine')), findsNothing);
        expect(engine.delays, hasLength(delays));
        expect(find.text('Synchronisation des sous-titres…'), findsOneWidget);
        await _leave(tester);
      });

      testWidgets('une réplique passée laisse place à la suivante', (
        tester,
      ) async {
        final engine = await openEar(tester);
        expect(line(tester), 'Réplique $first');

        engine.exactPosition =
            _spokenCues[first].start + const Duration(seconds: 9);
        await tester.pump(const Duration(seconds: 1));
        await tester.pump();
        expect(line(tester), isNot('Réplique $first'));
        await _leave(tester);
      });
    });
  });

  group('menu des sous-titres', () {
    const imagesOnly = PlaybackState(
      status: PlaybackStatus.playing,
      duration: Duration(minutes: 40),
      subtitleTracks: [
        MediaTrack(
          id: '1',
          kind: MediaTrackKind.subtitle,
          language: 'eng',
          codec: 'hdmv_pgs_subtitle',
        ),
      ],
    );
    const noSubtitles = PlaybackState(
      status: PlaybackStatus.playing,
      duration: Duration(minutes: 40),
    );

    Future<void> openMenu(
      WidgetTester tester, {
      required PlaybackState state,
      SubtitleTranslator? translator,
    }) async {
      await _pump(
        tester,
        _target(ContentKind.movie),
        state: state,
        translator: translator,
      );
      await tester.tap(find.text('Sous-titres'));
      await tester.pump();
      await tester.pump();
    }

    for (final (name, state, translator, translate) in [
      ('clé DeepL et texte dans la source', _withEnglishSubtitles, true, true),
      ('sans clé DeepL', _withEnglishSubtitles, false, false),
      ('sans sous-titre dans la source', noSubtitles, true, false),
      ('avec des sous-titres en images seulement', imagesOnly, true, false),
    ]) {
      testWidgets(name, (tester) async {
        await openMenu(
          tester,
          state: state,
          translator: translator ? _Translator() : null,
        );

        expect(
          find.text('Traduire les sous-titres'),
          translate ? findsOneWidget : findsNothing,
        );
        expect(find.text('Rechercher des sous-titres'), findsOneWidget);
        await _leave(tester);
      });
    }

    testWidgets('une traduction impossible ouvre la recherche, en disant '
        'pourquoi', (tester) async {
      final engine = await _pump(
        tester,
        _target(ContentKind.movie),
        state: _withEnglishSubtitles,
        translator: _QuotaTranslator(),
      );
      await tester.tap(find.text('Sous-titres'));
      await tester.pump();
      await tester.pump();
      await tester.tap(find.text('Traduire les sous-titres'));
      await tester.pump();
      await tester.pump();
      await tester.tap(find.text('Français'));
      await tester.pump();
      await tester.pump();
      engine.cues.add('Hello');
      for (var i = 0; i < 6; i++) {
        await tester.pump();
      }

      expect(find.text('Rechercher des sous-titres'), findsWidgets);
      expect(find.textContaining('Quota DeepL atteint'), findsOneWidget);
      // La lecture attend sous la recherche.
      expect(engine.paused, isTrue);
      await _leave(tester);
    });
  });

  testWidgets('un clic sur la vidéo affiche les commandes', (tester) async {
    await _pump(tester, _target(ContentKind.movie));
    await tester.pump(const Duration(seconds: 6));
    expect(find.text('Pause'), findsNothing);

    await tester.tapAt(const Offset(960, 300));
    await tester.pump();
    await tester.pump();

    expect(find.text('Pause'), findsOneWidget);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'PlayerAction');

    // Les commandes repartent ensuite d'elles-mêmes.
    await tester.pump(const Duration(seconds: 6));
    expect(find.text('Pause'), findsNothing);
    await _leave(tester);
  });

  testWidgets('la croix en haut à gauche quitte la lecture', (tester) async {
    await _pump(tester, _target(ContentKind.movie));

    final close = find.byIcon(Icons.close);
    expect(tester.getCenter(close).dx, lessThan(300));
    expect(tester.getCenter(close).dy, lessThan(200));

    await tester.tap(close);
    await tester.pump();
    await tester.pump();

    expect(find.text('Pause'), findsNothing);
    await _leave(tester);
  });

  testWidgets('en direct, la croix est à gauche et l heure à droite', (
    tester,
  ) async {
    await _pump(tester, _target(ContentKind.live));

    expect(tester.getCenter(find.byIcon(Icons.close)).dx, lessThan(300));
    final clock = find.textContaining(RegExp(r'^\d\d:\d\d$'));
    expect(tester.getCenter(clock).dx, greaterThan(1500));
    await _leave(tester);
  });

  testWidgets('la fin d un film ne revient qu une seule fois en arrière', (
    tester,
  ) async {
    var backsReachingHome = 0;
    final engine = await _pump(
      tester,
      _target(ContentKind.movie),
      home: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) backsReachingHome++;
        },
        child: const SizedBox.shrink(),
      ),
    );

    // Le moteur émet encore la durée et les pistes après la fin du flux.
    const ended = PlaybackState(status: PlaybackStatus.ended);
    engine
      ..emit(ended)
      ..emit(ended)
      ..emit(ended);
    await tester.pump();
    await tester.pump();

    expect(find.text('Pause'), findsNothing);
    expect(backsReachingHome, 0);
    await _leave(tester);
  });

  testWidgets('le curseur règle le volume', (tester) async {
    final engine = await _pump(tester, _target(ContentKind.movie));

    // La rangée peut être réduite pour tenir sur une ligne.
    final icon = find.byIcon(Icons.volume_up);
    final scale = tester.getRect(icon).width / 22;
    await tester.tapAt(tester.getCenter(icon) + Offset((21 + 65) * scale, 0));
    await tester.pump();

    expect(engine.volumes.single, closeTo(50, 2));
    await _leave(tester);
  });

  testWidgets('une autre version reprend à la même position', (tester) async {
    final next = _target(ContentKind.movie, title: 'Lagon VF');
    await _pump(
      tester,
      _target(
        ContentKind.movie,
        versions: (_, _) async => [
          PlayerVersion(label: 'EN', open: () async => null),
          PlayerVersion(label: 'FR', open: () async => next),
        ],
      ),
    );

    await tester.tap(find.text('Version'));
    await tester.pump();
    await tester.pump();
    await tester.pump();
    await tester.tap(find.text('FR'));
    await tester.pump();
    await tester.pump();
    await tester.pump();

    expect(find.text('Lagon VF'), findsOneWidget);
    await _leave(tester);
  });

  testWidgets('signale l absence d autre version', (tester) async {
    await _pump(
      tester,
      _target(ContentKind.movie, versions: (_, _) async => const []),
    );

    await tester.tap(find.text('Version'));
    await tester.pump();
    await tester.pump();

    expect(find.text('Aucune autre version disponible'), findsOneWidget);
    await _leave(tester);
  });

  for (final language in AppLocalizations.supportedLocales) {
    for (final window in const [Size(1920, 1080), Size(1024, 768)]) {
      final code = language.languageCode;
      testWidgets('la barre d un épisode tient dans l écran ($code, $window)', (
        tester,
      ) async {
        const chapters = [
          MediaChapter(title: 'Intro', start: Duration.zero),
          MediaChapter(title: 'Episode', start: Duration(minutes: 2)),
          MediaChapter(title: 'Credits', start: Duration(minutes: 38)),
        ];
        final engine = await _pump(
          tester,
          _episode(next: _target(ContentKind.series)),
          language: code,
          window: window,
          state: _playingAt(const Duration(minutes: 1)),
          chapters: chapters,
        );
        await tester.pump();
        expect(tester.takeException(), isNull);

        final l10n = lookupAppLocalizations(language);
        double line(String label) => tester.getCenter(find.text(label)).dy;
        expect(line(l10n.playerSkipIntro), line(l10n.playerPause));

        engine.emit(_playingAt(const Duration(minutes: 39)));
        await tester.pump();
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(line(l10n.playerNextEpisode), line(l10n.playerPause));
        await _leave(tester);
      });

      testWidgets('la barre tient dans l écran ($code, $window)', (
        tester,
      ) async {
        await _pump(
          tester,
          _target(ContentKind.movie, versions: (_, _) async => const []),
          language: code,
          window: window,
        );
        expect(tester.takeException(), isNull);

        // Une seule ligne de commandes, quelle que soit la langue.
        final l10n = lookupAppLocalizations(language);
        final lines = {
          for (final label in [
            l10n.playerPause,
            l10n.playerVersion,
            l10n.playerExternal,
            l10n.playerAudio,
            l10n.playerSubtitles,
          ])
            tester.getCenter(find.text(label)).dy.round(),
        };
        expect(lines, hasLength(1));
        await _leave(tester);
      });
    }
  }

  group('choix des épisodes', () {
    const abysses = Series(
      id: 7,
      title: 'Abysses',
      groupingKey: 'abysses',
      versionCount: 1,
    );
    Episode episode(int season, int number) => Episode(
      id: season * 10 + number,
      seriesEntryId: 7,
      season: season,
      number: number,
      title: 'Abysses',
      contentKey: 'x:e:$season$number',
      locator: DirectStream('http://127.0.0.1/e$season$number'),
    );
    final seasons = [
      Season(
        number: 1,
        episodes: [episode(1, 1), episode(1, 2), episode(1, 3)],
      ),
      Season(number: 2, episodes: [episode(2, 1)]),
    ];

    /// S1 É2 commencé dans une autre version, à 12 minutes.
    final started = WatchProgress(
      sourceId: 1,
      contentKey: 'y:e:12',
      kind: ContentKind.series,
      title: 'Abysses',
      position: const Duration(minutes: 12),
      duration: const Duration(minutes: 40),
      updatedAt: DateTime.utc(2026, 11, 18),
      locator: const DirectStream('http://127.0.0.1/vo/e12'),
      workKey: WorkKeys.episode('abysses', 1, 2),
      seriesKey: 'abysses',
      season: 1,
      episode: 2,
    );

    Future<_Engine> openPicker(WidgetTester tester) async {
      final engine = await _pump(
        tester,
        PlayerTarget.episode(1, abysses, episode(1, 1)),
        catalog: _Seasons(seasons),
        progress: _NoProgress([started]),
      );
      await tester.tap(find.text('Épisodes'));
      for (var i = 0; i < 4; i++) {
        await tester.pump();
      }
      return engine;
    }

    testWidgets('un film n a pas de bouton Épisodes', (tester) async {
      await _pump(tester, _target(ContentKind.movie));

      expect(find.text('Épisodes'), findsNothing);
      await _leave(tester);
    });

    testWidgets('s ouvre sur l épisode en cours, avec ce qui a été vu', (
      tester,
    ) async {
      await openPicker(tester);

      expect(find.text('Saison 1'), findsOneWidget);
      expect(find.text('Saison 2'), findsOneWidget);
      expect(find.text('Épisode 3'), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is Icon && widget.semanticLabel == 'En cours de lecture',
        ),
        findsOneWidget,
      );
      // L'épisode 2, commencé dans une autre version, a sa barre.
      final bar = tester.widget<ProgressTrack>(find.byType(ProgressTrack));
      expect(bar.fraction, 12 / 40);
      expect(_focusIsVisible(tester), isTrue);
      await _leave(tester);
    });

    testWidgets('change d épisode au D-pad, en le reprenant', (tester) async {
      final engine = await openPicker(tester);
      final before = engine.opened.length;

      await _press(tester, LogicalKeyboardKey.arrowDown);
      await _press(tester, LogicalKeyboardKey.enter);
      for (var i = 0; i < 4; i++) {
        await tester.pump();
      }

      expect(engine.opened, hasLength(before + 1));
      expect(engine.opened.last.stream.url, 'http://127.0.0.1/e12');
      expect(engine.opened.last.startAt, const Duration(minutes: 12));
      await _leave(tester);
    });

    testWidgets('passe à une autre saison', (tester) async {
      final engine = await openPicker(tester);

      await _press(tester, LogicalKeyboardKey.arrowLeft);
      await _press(tester, LogicalKeyboardKey.arrowDown);
      expect(find.text('Épisode 3'), findsNothing);
      await _press(tester, LogicalKeyboardKey.arrowRight);
      await _press(tester, LogicalKeyboardKey.enter);
      for (var i = 0; i < 4; i++) {
        await tester.pump();
      }

      expect(engine.opened.last.stream.url, 'http://127.0.0.1/e21');
      // Jamais commencé : depuis le début.
      expect(engine.opened.last.startAt ?? Duration.zero, Duration.zero);
      await _leave(tester);
    });

    testWidgets('changer de saison laisse le focus sur la saison', (
      tester,
    ) async {
      await openPicker(tester);

      await _press(tester, LogicalKeyboardKey.arrowLeft);
      await _press(tester, LogicalKeyboardKey.arrowDown);

      // La saison 2 s'affiche à côté, et le focus reste sur elle.
      expect(find.text('Épisode 3'), findsNothing);
      expect(
        tester
            .widgetList<SeasonLine>(find.byType(SeasonLine))
            .where((line) => line.focused)
            .map((line) => line.text),
        ['Saison 2'],
      );
      expect(
        tester
            .widgetList<EpisodeLine>(find.byType(EpisodeLine))
            .where((line) => line.focused),
        isEmpty,
      );
      // Remonter revient donc à la saison 1.
      await _press(tester, LogicalKeyboardKey.arrowUp);
      expect(find.text('Épisode 3'), findsOneWidget);
      await _leave(tester);
    });

    testWidgets('Retour referme le choix et garde la lecture', (tester) async {
      final engine = await openPicker(tester);
      final before = engine.opened.length;

      await _press(tester, LogicalKeyboardKey.escape);

      expect(find.text('Saison 1'), findsNothing);
      expect(find.text('Pause'), findsOneWidget);
      expect(engine.opened, hasLength(before));
      expect(_focusIsVisible(tester), isTrue);
      await _leave(tester);
    });

    testWidgets('choisir l épisode en cours ne relance rien', (tester) async {
      final engine = await openPicker(tester);
      final before = engine.opened.length;

      await _press(tester, LogicalKeyboardKey.enter);
      for (var i = 0; i < 4; i++) {
        await tester.pump();
      }

      expect(find.text('Saison 1'), findsNothing);
      expect(engine.opened, hasLength(before));
      await _leave(tester);
    });
  });
}

/// Saisons d'une série, pour le choix des épisodes et l'épisode suivant.
final class _Seasons extends Fake implements CatalogRepository {
  _Seasons(this.seasons);

  final List<Season> seasons;

  @override
  Future<List<Season>> seasonsOf(int sourceId, int seriesEntryId) async =>
      seasons;
}
