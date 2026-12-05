import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:iptv_data/iptv_data.dart';
import 'package:iptv_domain/iptv_domain.dart';
import 'package:test/test.dart';

http.Response _json(Object body, [int status = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(body)), status);

/// Les deux bases, telles qu'elles répondent aujourd'hui.
http.Response _bases(http.Request request, {bool stremioDown = false}) {
  final host = request.url.host;
  final path = request.url.path;
  if (host == 'v3-cinemeta.strem.io') {
    if (stremioDown) return _json({}, 503);
    return _json({
      'metas': [
        {'id': 'tt9999', 'name': 'Abysses: Origines', 'releaseInfo': '2024'},
        {'id': 'tt1234', 'name': 'Abysses', 'releaseInfo': '2026-'},
      ],
    });
  }
  if (host == 'opensubtitles-v3.strem.io') {
    expect(path, '/subtitles/series/tt1234:2:4.json');
    return _json({
      'subtitles': [
        {
          'id': '11',
          'url': 'https://subs5.strem.io/fr/11',
          'lang': 'fra',
          'movieReleaseName': 'Abysses.S02E04.1080p.WEB',
          'subtitleFileName': 'Abysses.S02E04.HI.srt',
          'fpsMilli': 23976,
        },
        {'id': '12', 'url': 'https://subs5.strem.io/en/12', 'lang': 'eng'},
      ],
    });
  }
  if (path == '/shows/search/Abysses') {
    return _json({
      'shows': [
        {'id': 'autre', 'name': 'Abysses', 'tmdbId': 1},
        {'id': 'bonne', 'name': 'Abysses (2026)', 'tmdbId': 4242},
      ],
    });
  }
  if (path == '/subtitles/get/bonne/2/4/French') {
    return _json({
      'matchingSubtitles': [
        {
          'subtitleId': 'a7',
          'version': 'NTb',
          'completed': true,
          'hearingImpaired': false,
          'downloadUri': '/subtitles/download/a7',
        },
        {
          'subtitleId': 'a8',
          'version': 'EN COURS',
          'completed': false,
          'downloadUri': '/subtitles/download/a8',
        },
      ],
    });
  }
  return _json('Not found', 404);
}

SubtitleSearchRepositoryImpl _repository(
  http.Response Function(http.Request) answer,
) {
  final client = MockClient((request) async => answer(request));
  return SubtitleSearchRepositoryImpl(
    stremio: StremioSubtitlesClient(client),
    gestdown: GestdownClient(client),
  );
}

const SubtitleQuery _episode = SubtitleQuery(
  title: 'Abysses',
  language: 'fr',
  year: 2026,
  season: 2,
  episode: 4,
  tmdbId: '4242',
);

void main() {
  test('réunit les deux bases, dans la langue demandée', () async {
    final results = await _repository(_bases).search(_episode);

    expect(results.map((result) => result.id), ['11', 'a7']);
    final open = results.first;
    expect(open.source, SubtitleSource.openSubtitles);
    expect(open.language, 'fr');
    expect(open.release, 'Abysses.S02E04.1080p.WEB');
    expect(open.hearingImpaired, isTrue);
    expect(open.framesPerSecond, closeTo(23.976, 0.001));
    final addic7ed = results.last;
    expect(addic7ed.source, SubtitleSource.addic7ed);
    expect(addic7ed.release, 'NTb');
    expect(addic7ed.address, 'https://api.gestdown.info/subtitles/download/a7');
  });

  test('une base en panne laisse les résultats de l autre', () async {
    final results = await _repository(
      (request) => _bases(request, stremioDown: true),
    ).search(_episode);
    expect(results.map((result) => result.id), ['a7']);
  });

  test('toutes en panne, la recherche échoue', () async {
    expect(
      _repository((_) => _json({}, 503)).search(_episode),
      throwsA(isA<ServerFailure>()),
    );
  });

  test('une limite atteinte est dite comme telle', () async {
    expect(
      _repository((_) => _json({}, 429)).search(_episode),
      throwsA(isA<RateLimitFailure>()),
    );
  });

  test('une série inconnue d Addic7ed ne donne rien, sans erreur', () async {
    final results = await _repository(_bases).search(
      const SubtitleQuery(
        title: 'Inconnue',
        language: 'fr',
        season: 1,
        episode: 1,
      ),
    );
    expect(results, isEmpty);
  });

  test('un film ne passe que par OpenSubtitles', () async {
    final asked = <String>[];
    await _repository((request) {
      asked.add(request.url.host);
      return request.url.host == 'v3-cinemeta.strem.io'
          ? _json({'metas': <Object>[]})
          : _json({'subtitles': <Object>[]});
    }).search(const SubtitleQuery(title: 'Le Récif', language: 'fr'));
    expect(asked, ['v3-cinemeta.strem.io']);
  });
}
