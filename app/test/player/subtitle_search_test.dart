import 'package:aero_iptv/app/app_state.dart';
import 'package:aero_iptv/app/di/repository_providers.dart';
import 'package:aero_iptv/features/player/widgets/subtitle_search_sheet.dart';
import 'package:aero_iptv/focus/dpad_shortcuts.dart';
import 'package:aero_iptv/l10n/generated/app_localizations.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_domain/iptv_domain.dart';

SubtitleResult _result(String release, {double? fps}) => SubtitleResult(
  id: release,
  source: SubtitleSource.openSubtitles,
  language: 'fr',
  release: release,
  address: 'https://s/$release',
  framesPerSecond: fps,
);

final class _Search implements SubtitleSearchRepository {
  _Search(this.answer);

  final Future<List<SubtitleResult>> Function(SubtitleQuery) answer;
  final List<SubtitleQuery> asked = [];

  @override
  Future<List<SubtitleResult>> search(SubtitleQuery query) {
    asked.add(query);
    return answer(query);
  }

  @override
  Future<String> download(SubtitleResult result) async =>
      '1\n00:00:01,000 --> 00:00:02,000\n${result.release}\n';
}

const SubtitleQuery _query = SubtitleQuery(
  title: 'Abysses',
  language: 'fr',
  season: 2,
  episode: 4,
);

void main() {
  late List<(SubtitleResult, String)> applied;
  late SubtitleResult? closedWith;

  Future<void> open(WidgetTester tester, _Search search) async {
    applied = [];
    closedWith = null;
    tester.view
      ..physicalSize = const Size(1280, 720)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsProvider.overrideWithValue(const AppSettings()),
          subtitleSearchRepositoryProvider.overrideWithValue(search),
        ],
        child: WidgetsApp(
          color: const Color(0xFF000000),
          locale: const Locale('fr'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          shortcuts: dpadShortcuts,
          pageRouteBuilder: <T>(settings, builder) => PageRouteBuilder<T>(
            settings: settings,
            pageBuilder: (context, _, _) => builder(context),
          ),
          home: Builder(
            builder: (context) => GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () async => closedWith = await showSubtitleSearch(
                context,
                query: _query,
                videoFps: 23.976,
                reason: 'Quota DeepL atteint',
                apply: (result, text) async => applied.add((result, text)),
              ),
              child: const SizedBox.expand(),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byType(GestureDetector));
    for (var i = 0; i < 4; i++) {
      await tester.pump();
    }
  }

  testWidgets('cherche aussitôt, et range les mêmes cadences d abord', (
    tester,
  ) async {
    final search = _Search(
      (_) async => [
        _result('Autre.cadence', fps: 25),
        _result('Bonne', fps: 23.976),
      ],
    );
    await open(tester, search);

    expect(search.asked.single.season, 2);
    expect(find.text('Quota DeepL atteint'), findsOneWidget);
    final good = tester.getTopLeft(find.text('Bonne')).dy;
    final other = tester.getTopLeft(find.text('Autre.cadence')).dy;
    expect(good, lessThan(other));
    expect(find.textContaining('Même cadence que la vidéo'), findsOneWidget);
  });

  testWidgets('choisir un résultat l applique et ferme la page', (
    tester,
  ) async {
    await open(tester, _Search((_) async => [_result('Bonne', fps: 23.976)]));

    await tester.tap(find.text('Bonne'));
    for (var i = 0; i < 4; i++) {
      await tester.pump();
    }

    expect(applied.single.$1.release, 'Bonne');
    expect(applied.single.$2, contains('00:00:01,000'));
    expect(closedWith?.release, 'Bonne');
    expect(find.text('Bonne'), findsNothing);
  });

  testWidgets('dit quand rien n est trouvé', (tester) async {
    await open(tester, _Search((_) async => const []));
    expect(find.textContaining('Aucun sous-titre trouvé'), findsOneWidget);
  });

  testWidgets('dit quand la limite est atteinte', (tester) async {
    await open(
      tester,
      _Search((_) async => throw const RateLimitFailure('Trop de demandes.')),
    );
    expect(find.textContaining('Limite de téléchargement'), findsOneWidget);
  });

  testWidgets('dit quand les bases ne répondent pas', (tester) async {
    await open(
      tester,
      _Search((_) async => throw const NetworkFailure('Hors ligne.')),
    );
    expect(find.textContaining('ne répondent pas'), findsOneWidget);
  });
}
