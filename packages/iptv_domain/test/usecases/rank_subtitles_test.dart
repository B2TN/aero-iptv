import 'package:iptv_domain/iptv_domain.dart';
import 'package:test/test.dart';

SubtitleResult _result(
  String id, {
  String language = 'fr',
  double? fps,
  bool hearingImpaired = false,
}) => SubtitleResult(
  id: id,
  source: SubtitleSource.openSubtitles,
  language: language,
  release: id,
  address: 'https://s/$id',
  framesPerSecond: fps,
  hearingImpaired: hearingImpaired,
);

void main() {
  test('la langue, puis la même cadence, puis sans malentendants', () {
    final ranked = rankSubtitles(
      [
        _result('anglais', language: 'en', fps: 23.976),
        _result('malentendants', hearingImpaired: true, fps: 23.976),
        _result('autre cadence', fps: 25),
        _result('meme cadence', fps: 23.976),
      ],
      language: 'fr',
      videoFps: 23.976025,
    );

    expect(ranked.map((result) => result.id), [
      'meme cadence',
      'malentendants',
      'autre cadence',
      'anglais',
    ]);
    expect(ranked.first.matchesVersion, isTrue);
    expect(ranked[2].matchesVersion, isFalse);
  });

  test('sans cadence connue, l ordre des bases est gardé', () {
    final ranked = rankSubtitles([
      _result('a'),
      _result('b'),
      _result('c'),
    ], language: 'fr');
    expect(ranked.map((result) => result.id), ['a', 'b', 'c']);
    expect(ranked.every((result) => !result.matchesVersion), isTrue);
  });
}
