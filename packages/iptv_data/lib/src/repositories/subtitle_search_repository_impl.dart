import 'package:iptv_domain/iptv_domain.dart';

import '../remote/subtitle_clients.dart';
import '../remote/tmdb_client.dart';

/// Sous-titres d'OpenSubtitles (module public de Stremio) et d'Addic7ed
/// (Gestdown), dans la langue demandée. Les deux bases sont interrogées ;
/// l'une en panne, l'autre suffit.
final class SubtitleSearchRepositoryImpl implements SubtitleSearchRepository {
  SubtitleSearchRepositoryImpl({
    required StremioSubtitlesClient stremio,
    required GestdownClient gestdown,
    TmdbClient? tmdb,
  }) : _stremio = stremio,
       _gestdown = gestdown,
       _tmdb = tmdb;

  final StremioSubtitlesClient _stremio;
  final GestdownClient _gestdown;
  final TmdbClient? _tmdb;

  /// Identifiants IMDb déjà trouvés pendant la session.
  final Map<String, String?> _imdbIds = {};

  @override
  Future<List<SubtitleResult>> search(SubtitleQuery query) async {
    final failures = <Failure>[];
    final results = <SubtitleResult>[];
    try {
      final imdb = await _imdbFor(query);
      if (imdb != null) {
        results.addAll(
          (await _stremio.search(
            imdb,
            season: query.season,
            episode: query.episode,
          )).where((result) => result.language == query.language),
        );
      }
    } on Failure catch (failure) {
      failures.add(failure);
    }
    if (query.isEpisode) {
      try {
        results.addAll(
          await _gestdown.search(
            title: query.title,
            season: query.season!,
            episode: query.episode!,
            language: query.language,
            tmdbId: query.tmdbId,
          ),
        );
      } on Failure catch (failure) {
        failures.add(failure);
      }
    }
    if (results.isEmpty && failures.isNotEmpty) {
      throw failures.whereType<RateLimitFailure>().firstOrNull ??
          failures.first;
    }
    return results;
  }

  @override
  Future<String> download(SubtitleResult result) => switch (result.source) {
    SubtitleSource.openSubtitles => _stremio.download(result),
    SubtitleSource.addic7ed => _gestdown.download(result),
  };

  /// D'abord TMDB, qui connaît l'identifiant exact du titre et le retrouve
  /// même sous son nom traduit ; sinon une recherche par nom dans Cinemeta.
  Future<String?> _imdbFor(SubtitleQuery query) async {
    final key =
        '${query.isEpisode}|${query.tmdbId}|'
        '${lowerWithoutDiacritics(query.title)}|${query.year}';
    if (_imdbIds.containsKey(key)) return _imdbIds[key];
    String? found;
    final tmdb = _tmdb;
    final kind = query.isEpisode ? ContentKind.series : ContentKind.movie;
    if (tmdb != null) {
      try {
        final known = int.tryParse(query.tmdbId ?? '');
        final tmdbId = known != null && known > 0
            ? known
            : await tmdb.findId(kind, query.title, year: query.year);
        if (tmdbId != null) found = await tmdb.imdbId(kind, tmdbId);
      } on Failure {
        // Cinemeta prend le relais.
      }
    }
    found ??= await _stremio.imdbId(
      query.title,
      series: query.isEpisode,
      year: query.year,
    );
    return _imdbIds[key] = found;
  }
}
