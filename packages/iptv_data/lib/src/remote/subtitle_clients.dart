import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:iptv_domain/iptv_domain.dart';

import '../adapters/http_text_stream.dart';

const String _cinemeta = 'v3-cinemeta.strem.io';
const String _openSubtitles = 'opensubtitles-v3.strem.io';
const String _gestdown = 'api.gestdown.info';

/// Codes ISO 639-2 des bases, ramenés au code ISO 639-1 de l'application.
const Map<String, String> _iso6391 = {
  'fra': 'fr',
  'fre': 'fr',
  'eng': 'en',
  'spa': 'es',
  'spl': 'es',
  'deu': 'de',
  'ger': 'de',
  'ara': 'ar',
  'ita': 'it',
  'por': 'pt',
  'pob': 'pt',
  'nld': 'nl',
  'dut': 'nl',
  'tur': 'tr',
  'pol': 'pl',
  'ron': 'ro',
  'rum': 'ro',
  'rus': 'ru',
  'ell': 'el',
  'gre': 'el',
  'heb': 'he',
  'hun': 'hu',
  'ces': 'cs',
  'cze': 'cs',
  'swe': 'sv',
  'dan': 'da',
  'fin': 'fi',
  'nor': 'no',
  'hrv': 'hr',
  'srp': 'sr',
  'bul': 'bg',
  'fas': 'fa',
  'per': 'fa',
  'zho': 'zh',
  'chi': 'zh',
  'jpn': 'ja',
  'kor': 'ko',
  'vie': 'vi',
  'ind': 'id',
  'tha': 'th',
};

/// Noms de langue d'Addic7ed, pour les codes de l'application.
const Map<String, String> _addic7edLanguages = {
  'fr': 'French',
  'en': 'English',
  'es': 'Spanish',
  'de': 'German',
  'ar': 'Arabic',
  'it': 'Italian',
  'pt': 'Portuguese',
  'nl': 'Dutch',
};

/// Un nom de fichier qui annonce des descriptions pour sourds et
/// malentendants.
final RegExp _hearingImpaired = RegExp(
  r'(^|[ ._\-\[(])(hi|sdh|cc)([ ._\-\])]|$)',
  caseSensitive: false,
);

Future<Object?> _json(http.Client client, Uri uri) async {
  final response = await openGet(client, uri);
  try {
    return jsonDecode(await textChunks(response).join());
  } on FormatException {
    throw const ParseFailure('Réponse de la base de sous-titres illisible.');
  }
}

/// Texte d'un sous-titre téléchargé : UTF-8, sinon Windows-1252, encore
/// courant pour les anciens fichiers.
Future<String> _subtitleText(http.Client client, Uri uri) async {
  final response = await openGet(client, uri);
  final bytes = await response.stream.toBytes();
  try {
    return utf8.decode(bytes).replaceFirst('﻿', '');
  } on FormatException {
    return latin1.decode(bytes);
  }
}

/// OpenSubtitles, par le module public de Stremio, et Cinemeta, le catalogue
/// public de Stremio, qui donne l'identifiant IMDb d'un titre. Ni l'un ni
/// l'autre ne demande de clé.
final class StremioSubtitlesClient {
  const StremioSubtitlesClient(this._client);

  final http.Client _client;

  /// Identifiant IMDb du titre nommé [title], de préférence sorti en [year].
  Future<String?> imdbId(
    String title, {
    required bool series,
    int? year,
  }) async {
    final kind = series ? 'series' : 'movie';
    final json = await _json(
      _client,
      Uri.https(_cinemeta, '/catalog/$kind/top/search=$title.json'),
    );
    final metas = json is Map<String, dynamic> ? json['metas'] : null;
    if (metas is! List) return null;
    final wanted = GroupingKey.of(title);
    final candidates = [
      for (final meta in metas.whereType<Map<String, dynamic>>())
        if ('${meta['id'] ?? ''}'.startsWith('tt')) meta,
    ];
    bool sameYear(Map<String, dynamic> meta) =>
        year == null || '${meta['releaseInfo'] ?? ''}'.startsWith('$year');
    final exact = candidates.where(
      (meta) => GroupingKey.of('${meta['name'] ?? ''}') == wanted,
    );
    // Un autre titre donnerait les sous-titres d'une autre œuvre : seul un
    // nom identique compte, de préférence de la même année.
    final best = exact.where(sameYear).firstOrNull ?? exact.firstOrNull;
    return best?['id'] as String?;
  }

  /// Sous-titres du film [imdbId], ou de son épisode.
  Future<List<SubtitleResult>> search(
    String imdbId, {
    int? season,
    int? episode,
  }) async {
    final series = season != null && episode != null;
    final path = series
        ? '/subtitles/series/$imdbId:$season:$episode.json'
        : '/subtitles/movie/$imdbId.json';
    final json = await _json(_client, Uri.https(_openSubtitles, path));
    final items = json is Map<String, dynamic> ? json['subtitles'] : null;
    if (items is! List) return const [];
    return [
      for (final item in items.whereType<Map<String, dynamic>>())
        if (item['url'] case final String url when url.startsWith('https://'))
          _result(item, url),
    ];
  }

  SubtitleResult _result(Map<String, dynamic> item, String url) {
    final lang = '${item['lang'] ?? ''}';
    final file = '${item['subtitleFileName'] ?? ''}';
    final release = '${item['movieReleaseName'] ?? ''}'.trim();
    final fps = item['fpsMilli'];
    return SubtitleResult(
      id: '${item['id'] ?? url}',
      source: SubtitleSource.openSubtitles,
      language: _iso6391[lang] ?? lang,
      release: release.isNotEmpty ? release : file,
      address: url,
      hearingImpaired: _hearingImpaired.hasMatch(file),
      framesPerSecond: fps is num && fps > 0 ? fps / 1000 : null,
    );
  }

  Future<String> download(SubtitleResult result) =>
      _subtitleText(_client, Uri.parse(result.address));
}

/// Addic7ed par Gestdown, service libre et sans clé : séries seulement.
final class GestdownClient {
  const GestdownClient(this._client);

  final http.Client _client;

  /// Sous-titres de l'épisode, dans [language] seulement.
  Future<List<SubtitleResult>> search({
    required String title,
    required int season,
    required int episode,
    required String language,
    String? tmdbId,
  }) async {
    final name = _addic7edLanguages[language];
    if (name == null) return const [];
    final Object? shows;
    try {
      shows = await _json(
        _client,
        Uri.https(_gestdown, '/shows/search/$title'),
      );
    } on ServerFailure catch (failure) {
      // Une série inconnue d'Addic7ed répond 404 : ce n'est pas une panne.
      if (failure.status == 404) return const [];
      rethrow;
    }
    final list = shows is Map<String, dynamic> ? shows['shows'] : null;
    if (list is! List) return const [];
    final candidates = list.whereType<Map<String, dynamic>>().toList();
    final wanted = GroupingKey.of(title);
    final show =
        candidates
            .where((show) => tmdbId != null && '${show['tmdbId']}' == tmdbId)
            .firstOrNull ??
        candidates
            .where((show) => GroupingKey.of('${show['name'] ?? ''}') == wanted)
            .firstOrNull;
    final id = show?['id'];
    if (id is! String) return const [];
    final Object? found;
    try {
      found = await _json(
        _client,
        Uri.https(_gestdown, '/subtitles/get/$id/$season/$episode/$name'),
      );
    } on ServerFailure catch (failure) {
      if (failure.status == 404) return const [];
      rethrow;
    }
    final items = found is Map<String, dynamic>
        ? found['matchingSubtitles']
        : null;
    if (items is! List) return const [];
    return [
      for (final item in items.whereType<Map<String, dynamic>>())
        if (item['completed'] == true && item['downloadUri'] is String)
          SubtitleResult(
            id: '${item['subtitleId']}',
            source: SubtitleSource.addic7ed,
            language: language,
            release: '${item['version'] ?? ''}'.trim(),
            address: 'https://$_gestdown${item['downloadUri']}',
            hearingImpaired: item['hearingImpaired'] == true,
          ),
    ];
  }

  Future<String> download(SubtitleResult result) =>
      _subtitleText(_client, Uri.parse(result.address));
}
