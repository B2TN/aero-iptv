// Captures de la recherche de sous-titres, pour validation : le vrai lecteur,
// avec un moteur d'essai et des résultats d'exemple, sans réseau ni compte.
//
//   AERO_SHOTS=dossier flutter test integration_test/subtitle_shots_test.dart -d windows
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:aero_iptv/app/app_state.dart';
import 'package:aero_iptv/app/di/repository_providers.dart';
import 'package:aero_iptv/features/player/player_target.dart';
import 'package:aero_iptv/features/player/screens/player_screen.dart';
import 'package:aero_iptv/focus/dpad_shortcuts.dart';
import 'package:aero_iptv/l10n/generated/app_localizations.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:iptv_domain/iptv_domain.dart';
import 'package:path/path.dart' as p;

final class _Engine implements PlaybackEngine {
  final StreamController<PlaybackState> _states =
      StreamController<PlaybackState>.broadcast();

  @override
  PlaybackState state = const PlaybackState();

  @override
  Stream<PlaybackState> get states => _states.stream;

  void emit(PlaybackState next) => _states.add(state = next);

  // Vit autant que le test.
  // ignore: close_sinks
  final StreamController<String> _cues = StreamController<String>.broadcast();

  @override
  Stream<String> get subtitleCues => _cues.stream;

  @override
  Future<void> open(PlaybackRequest request) async {}

  @override
  Future<void> play() async {}

  @override
  Future<void> pause() async {}

  @override
  Future<void> seek(Duration position) async {}

  @override
  Future<void> setVolume(double percent) async {}

  @override
  Future<void> selectAudio(MediaTrack track) async {}

  @override
  Future<void> selectSubtitle(MediaTrack? track) async {}

  /// Le sous-titre choisi affiche aussitôt sa réplique.
  @override
  Future<void> loadSubtitleFile(String path) async =>
      _cues.add('Le phare se remet à tourner.');

  @override
  Future<void> setSubtitleDelay(Duration delay) async {}

  @override
  Future<void> setSubtitleFrameRate(double? framesPerSecond) async {}

  /// La piste de référence est suivie sans fin : la synchro reste en cours.
  @override
  Stream<Duration> referenceCueStarts(MediaTrack track) =>
      StreamController<Duration>().stream;

  @override
  Future<Duration> currentPosition() async => Duration.zero;

  @override
  Future<SpeechListening> listenToSpeech() async =>
      const SpeechListening.failed(SpeechFailure.unsupported);

  @override
  Future<List<MediaChapter>> chapters() async => const [];

  @override
  Future<void> dispose() async {}
}

final class _Translator implements SubtitleTranslator {
  @override
  Future<List<String>> translateTexts(
    List<String> texts, {
    required String language,
  }) async => texts;
}

final class _Credentials implements CredentialStore {
  @override
  Future<PlaylistCredentials?> read(int sourceId) async => null;

  @override
  Future<void> write(int sourceId, PlaylistCredentials credentials) async {}

  @override
  Future<void> delete(int sourceId) async {}
}

final class _Progress extends Fake implements WatchProgressRepository {
  @override
  Future<void> save(WatchProgress progress) async {}

  @override
  Future<List<WatchProgress>> progressOf(int sourceId, String key) async =>
      const [];
}

final class _Catalog extends Fake implements CatalogRepository {
  @override
  Future<String?> tmdbIdOfEpisode(int sourceId, String contentKey) async =>
      null;
}

SubtitleResult _result(
  String release,
  SubtitleSource source, {
  double? fps,
  bool hearingImpaired = false,
}) => SubtitleResult(
  id: release,
  source: source,
  language: 'fr',
  release: release,
  address: 'https://exemple/$release',
  framesPerSecond: fps,
  hearingImpaired: hearingImpaired,
);

/// Résultats d'exemple, comme ceux des deux bases.
final class _Search implements SubtitleSearchRepository {
  @override
  Future<List<SubtitleResult>> search(SubtitleQuery query) async => [
    _result(
      'Abysses.S02E04.720p.HDTV.x264-SYNCOPY',
      SubtitleSource.openSubtitles,
      fps: 25,
    ),
    _result('NTb', SubtitleSource.addic7ed),
    _result(
      'Abysses.S02E04.1080p.WEB.H264-NTb',
      SubtitleSource.openSubtitles,
      fps: 23.976,
    ),
    _result(
      'Abysses.S02E04.1080p.WEB.H264-NTb.HI',
      SubtitleSource.openSubtitles,
      fps: 23.976,
      hearingImpaired: true,
    ),
    _result(
      'Abysses.S02E04.MULTi.1080p.WEB.x264-FW',
      SubtitleSource.openSubtitles,
    ),
  ];

  @override
  Future<String> download(SubtitleResult result) async =>
      '1\n00:00:01,000 --> 00:00:03,000\nLe phare se remet à tourner.\n';
}

const PlaybackState _playing = PlaybackState(
  status: PlaybackStatus.playing,
  position: Duration(minutes: 12, seconds: 31),
  duration: Duration(minutes: 52),
  tracksReady: true,
  subtitleTracks: [
    MediaTrack(
      id: '1',
      kind: MediaTrackKind.subtitle,
      language: 'eng',
      codec: 'subrip',
    ),
  ],
);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final shots = Platform.environment['AERO_SHOTS'];
  final root = GlobalKey();

  Future<void> wait(WidgetTester tester, int milliseconds) async {
    final clock = Stopwatch()..start();
    do {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      await tester.pump();
    } while (clock.elapsedMilliseconds < milliseconds);
  }

  Future<void> shot(WidgetTester tester, String name) async {
    debugPrint('CAPTURE $name');
    if (shots == null) return;
    await tester.runAsync(() async {
      final boundary =
          root.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage();
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      final file = File(p.join(shots, '$name.png'));
      await file.create(recursive: true);
      await file.writeAsBytes(data!.buffer.asUint8List());
    });
  }

  testWidgets('menu des sous-titres et recherche', (tester) async {
    tester.view
      ..physicalSize = const Size(1920, 1080)
      ..devicePixelRatio = 1;
    final engine = _Engine();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsProvider.overrideWithValue(const AppSettings()),
          subtitleTranslatorProvider.overrideWithValue(_Translator()),
          subtitleSearchRepositoryProvider.overrideWithValue(_Search()),
          videoFrameRateProvider.overrideWithValue((_) async => 23.976),
          playbackEngineFactoryProvider.overrideWithValue(() => engine),
          findMediaSegmentsProvider.overrideWithValue(
            const FindMediaSegments(null),
          ),
          // Une image sombre à la place de la vidéo.
          videoSurfaceBuilderProvider.overrideWithValue(
            (_) => const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    Color(0xFF0E2A3B),
                    Color(0xFF1B4D5C),
                    Color(0xFF07131C),
                  ],
                ),
              ),
              child: SizedBox.expand(),
            ),
          ),
          watchProgressRepositoryProvider.overrideWithValue(_Progress()),
          catalogRepositoryProvider.overrideWithValue(_Catalog()),
          resolveStreamUrlProvider.overrideWithValue(
            ResolveStreamUrl(_Credentials()),
          ),
        ],
        child: RepaintBoundary(
          key: root,
          child: WidgetsApp(
            color: const Color(0xFF000000),
            debugShowCheckedModeBanner: false,
            locale: const Locale('fr'),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            shortcuts: dpadShortcuts,
            pageRouteBuilder: <T>(settings, builder) => PageRouteBuilder<T>(
              settings: settings,
              pageBuilder: (context, _, _) => builder(context),
            ),
            home: const PlayerScreen(
              target: PlayerTarget(
                item: PlaybackItem(
                  sourceId: 1,
                  contentKey: 'e:abysses:2:4',
                  title: 'Abysses',
                  kind: ContentKind.series,
                  locator: DirectStream('http://127.0.0.1/flux'),
                  year: 2026,
                  season: 2,
                  episode: 4,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await wait(tester, 300);
    engine.emit(_playing);
    await wait(tester, 600);

    await tester.tap(find.text('Sous-titres'));
    await wait(tester, 400);
    await shot(tester, '01_menu_sous_titres');

    await tester.tap(find.text('Rechercher des sous-titres'));
    await wait(tester, 800);
    await shot(tester, '02_recherche');

    await tester.tap(find.text('Abysses.S02E04.1080p.WEB.H264-NTb'));
    await wait(tester, 800);
    await shot(tester, '03_synchro_en_cours');
    // Les commandes se cachent : il ne reste que la réplique et la mention.
    await wait(tester, 6000);
    await shot(tester, '03b_synchro_commandes_cachees');
    // Un clic sur la vidéo rouvre les commandes.
    await tester.tapAt(const Offset(960, 400));
    await wait(tester, 400);
    await tester.tap(find.text('Sous-titres'));
    await wait(tester, 400);
    await shot(tester, '03_menu_avec_decalage');
    await tester.tap(find.text('Décalage des sous-titres'));
    await wait(tester, 400);
    await tester.tap(find.text('Plus tard'));
    await tester.tap(find.text('Plus tard'));
    await tester.tap(find.text('Plus tard'));
    await wait(tester, 300);
    await shot(tester, '04_decalage');
  });
}
