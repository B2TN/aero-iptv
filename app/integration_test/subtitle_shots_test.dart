// Captures de la recherche de sous-titres, pour validation : le vrai lecteur,
// avec un moteur d'essai et des résultats d'exemple, sans réseau ni compte.
//
//   AERO_SHOTS=dossier flutter test integration_test/subtitle_shots_test.dart -d windows
import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:aero_iptv/app/app_state.dart';
import 'package:aero_iptv/app/di/repository_providers.dart';
import 'package:aero_iptv/features/player/player_target.dart';
import 'package:aero_iptv/features/player/screens/player_screen.dart';
import 'package:aero_iptv/focus/dpad_shortcuts.dart';
import 'package:aero_iptv/l10n/generated/app_localizations.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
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

  /// Le sous-titre choisi affiche aussitôt sa réplique, et rejoint les
  /// pistes du lecteur, comme avec mpv.
  @override
  Future<void> loadSubtitleFile(String path) async {
    _cues.add('Le phare se remet à tourner.');
    emit(
      state.copyWith(
        subtitleTracks: [
          ...state.subtitleTracks,
          const MediaTrack(
            id: '9',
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
  Future<void> setSubtitleDelay(Duration delay) async {}

  @override
  Future<void> setSubtitleFrameRate(double? framesPerSecond) async {}

  /// La piste de référence est suivie sans fin : la synchro reste en cours.
  @override
  Stream<Duration> referenceCueStarts(MediaTrack track) =>
      StreamController<Duration>().stream;

  /// Position exacte, réglée par le test.
  Duration exact = Duration.zero;

  @override
  Future<Duration> currentPosition() async => exact;

  /// Écoutes du son rendues dans l'ordre, puis un flux qu'on ne peut écouter.
  final List<SpeechListening> listenings = [];

  @override
  Future<SpeechListening> listenToSpeech() async => listenings.isEmpty
      ? const SpeechListening.failed(SpeechFailure.unsupported)
      : listenings.removeAt(0);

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

const List<String> _lines = [
  'Le phare se remet à tourner.',
  'Tu as entendu ce bruit ?',
  'La marée monte plus vite que prévu.',
  'Il faut prévenir le port avant la nuit.',
  'Personne ne descend sans moi.',
  'Les relevés ne mentent pas.',
  'On a perdu le contact avec la station.',
  'Remonte, la pression baisse.',
  'Je reste encore cinq minutes.',
  'Ce n’est pas un écho.',
  'Regarde, là, sous la coque.',
  'On rentre. Maintenant.',
];

/// Une réplique toutes les 4 à 9 s sur tout l'épisode.
final List<SubtitleCue> _episodeCues = () {
  final random = Random(7);
  final cues = <SubtitleCue>[];
  var at = 4000;
  while (at < 52 * 60000) {
    final length = 1200 + random.nextInt(2300);
    cues.add((
      start: Duration(milliseconds: at),
      end: Duration(milliseconds: at + length),
      text: _lines[cues.length % _lines.length],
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

final String _episodeSubrip = [
  for (final (index, cue) in _episodeCues.indexed)
    '${index + 1}\n${_srtTime(cue.start)} --> ${_srtTime(cue.end)}\n'
        '${cue.text}\n',
].join('\n');

/// 90 s de son à partir de 12 minutes, où l'on parle 2,4 s après l'horaire
/// des répliques.
SpeechListening _voice() {
  const from = Duration(minutes: 12);
  const shift = Duration(milliseconds: 2400);
  final frames = Uint8List(9000);
  for (final cue in _episodeCues) {
    final start = (cue.start + shift - from).inMilliseconds ~/ 10;
    final end = (cue.end + shift - from).inMilliseconds ~/ 10 - 30;
    for (var i = max(0, start); i < min(frames.length, end); i++) {
      frames[i] = speechVoice;
    }
  }
  return SpeechListening.heard(SpeechTrack(start: from, frames: frames));
}

/// Résultats d'exemple, comme ceux des deux bases.
final class _Search implements SubtitleSearchRepository {
  _Search({this.subtitle});

  /// Sous-titre téléchargé ; une seule réplique par défaut.
  final String? subtitle;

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
      subtitle ??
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

/// Le flux n'a aucune piste de texte : la synchro passe par la voix.
const PlaybackState _noText = PlaybackState(
  status: PlaybackStatus.playing,
  position: Duration(minutes: 12, seconds: 31),
  duration: Duration(minutes: 52),
  tracksReady: true,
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

  Future<_Engine> open(
    WidgetTester tester, {
    required PlaybackState state,
    _Search? search,
  }) async {
    tester.view
      ..physicalSize = const Size(1920, 1080)
      ..devicePixelRatio = 1;
    final engine = _Engine();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsProvider.overrideWithValue(const AppSettings()),
          subtitleTranslatorProvider.overrideWithValue(_Translator()),
          subtitleSearchRepositoryProvider.overrideWithValue(
            search ?? _Search(),
          ),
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
    engine.emit(state);
    await wait(tester, 600);
    return engine;
  }

  testWidgets('menu des sous-titres et recherche', (tester) async {
    await open(tester, state: _playing);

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

  Future<void> chooseSubtitle(WidgetTester tester) async {
    await tester.tap(find.text('Sous-titres'));
    await wait(tester, 400);
    await tester.tap(find.text('Rechercher des sous-titres'));
    await wait(tester, 800);
    await tester.tap(find.text('Abysses.S02E04.1080p.WEB.H264-NTb'));
    await wait(tester, 800);
  }

  Future<void> openSubtitleMenu(WidgetTester tester) async {
    if (find.text('Sous-titres').evaluate().isEmpty) {
      await tester.tapAt(const Offset(960, 400));
      await wait(tester, 400);
    }
    await tester.tap(find.text('Sous-titres'));
    await wait(tester, 400);
  }

  testWidgets('synchro sur la voix, puis à l oreille', (tester) async {
    final engine = await open(
      tester,
      state: _noText,
      search: _Search(subtitle: _episodeSubrip),
    );
    engine.listenings.add(_voice());
    await chooseSubtitle(tester);
    await shot(tester, '05_voix_synchro_en_cours');
    // Première écoute après 4 s de lecture.
    await wait(tester, 5200);
    await shot(tester, '06_voix_recale');

    await openSubtitleMenu(tester);
    await shot(tester, '07_menu_avec_oreille');
    await tester.tap(find.text('Décalage des sous-titres'));
    await wait(tester, 400);
    await shot(tester, '08_decalage_avec_bilan');
    await tester.tap(find.text('Terminé'));
    await wait(tester, 400);

    // La réplique proposée laisse 3 s pour la lire, décalage compris.
    const delay = Duration(milliseconds: 2400);
    const position = Duration(minutes: 12, seconds: 31);
    final upcoming = _episodeCues.indexWhere(
      (cue) => cue.start + delay >= position + const Duration(seconds: 3),
    );
    engine.exact = position;
    await openSubtitleMenu(tester);
    await tester.tap(find.text("Synchroniser à l'oreille"));
    await wait(tester, 500);
    await shot(tester, '09_oreille');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await wait(tester, 300);
    await shot(tester, '10_oreille_replique_suivante');
    // Entendue 2,4 s après son horaire, avec 0,35 s de réaction.
    engine.exact =
        _episodeCues[upcoming + 1].start +
        delay +
        const Duration(milliseconds: 350);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await wait(tester, 600);
    await shot(tester, '11_oreille_appliquee');
  });

  testWidgets('issue de la synchro, commandes cachées', (tester) async {
    final engine = await open(
      tester,
      state: _noText,
      search: _Search(subtitle: _episodeSubrip),
    );
    // Première écoute trop tôt : la suivante, 20 s plus tard, trouve le
    // décalage alors que les commandes se sont cachées.
    engine.listenings.addAll([
      const SpeechListening.failed(SpeechFailure.notBuffered),
      _voice(),
    ]);
    await chooseSubtitle(tester);
    await wait(tester, 25000);
    await shot(tester, '14_recale_commandes_cachees');
  });

  testWidgets('échec de la synchro, commandes cachées', (tester) async {
    final engine = await open(
      tester,
      state: _noText,
      search: _Search(subtitle: _episodeSubrip),
    );
    engine.listenings.add(
      const SpeechListening.failed(SpeechFailure.notBuffered),
    );
    await chooseSubtitle(tester);
    await wait(tester, 25000);
    await shot(tester, '15_echec_commandes_cachees');
    // Le bouton part de lui-même au bout de 10 s.
    await wait(tester, 10000);
    await shot(tester, '15b_echec_bouton_parti');
  });

  testWidgets('menu après le choix d un sous-titre', (tester) async {
    final engine = await open(
      tester,
      state: _noText,
      search: _Search(subtitle: _episodeSubrip),
    );
    engine.listenings.add(_voice());
    await chooseSubtitle(tester);
    await wait(tester, 5200);
    await openSubtitleMenu(tester);
    await shot(tester, '16_menu_apres_choix');
  });

  testWidgets('synchro sur la voix impossible', (tester) async {
    await open(
      tester,
      state: _noText,
      search: _Search(subtitle: _episodeSubrip),
    );
    await chooseSubtitle(tester);
    await wait(tester, 5200);
    await shot(tester, '12_voix_impossible');
    await openSubtitleMenu(tester);
    await tester.tap(find.text('Décalage des sous-titres'));
    await wait(tester, 400);
    await shot(tester, '13_decalage_bilan_echec');
  });
}
