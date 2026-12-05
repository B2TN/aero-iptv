import '../entities/subtitle_result.dart';

/// Recherche de sous-titres dans des bases ouvertes, sans clé.
abstract interface class SubtitleSearchRepository {
  /// Sous-titres de [query], de toutes les bases qui répondent. Une base en
  /// panne est ignorée tant qu'une autre répond : la recherche n'échoue, avec
  /// une `Failure`, que si aucune ne répond. Une limite de téléchargement
  /// atteinte lève une `RateLimitFailure`.
  Future<List<SubtitleResult>> search(SubtitleQuery query);

  /// Texte du sous-titre, au format SubRip, en UTF-8.
  Future<String> download(SubtitleResult result);
}
