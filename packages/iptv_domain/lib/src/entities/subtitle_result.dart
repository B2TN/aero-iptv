/// Base de sous-titres interrogée sans clé.
enum SubtitleSource {
  /// OpenSubtitles, par le module public de Stremio : films et séries.
  openSubtitles,

  /// Addic7ed, par le service libre Gestdown : séries seulement.
  addic7ed,
}

/// Ce que l'on cherche : un film, ou un épisode quand [season] et [episode]
/// sont connus.
final class SubtitleQuery {
  const SubtitleQuery({
    required this.title,
    required this.language,
    this.year,
    this.season,
    this.episode,
    this.tmdbId,
  });

  final String title;

  /// Code ISO 639-1, par exemple `fr`.
  final String language;
  final int? year;
  final int? season;
  final int? episode;
  final String? tmdbId;

  bool get isEpisode => season != null && episode != null;

  SubtitleQuery copyWith({
    String? title,
    String? language,
    int? Function()? year,
    int? Function()? season,
    int? Function()? episode,
  }) => SubtitleQuery(
    title: title ?? this.title,
    language: language ?? this.language,
    year: year == null ? this.year : year(),
    season: season == null ? this.season : season(),
    episode: episode == null ? this.episode : episode(),
    tmdbId: title == null || title == this.title ? tmdbId : null,
  );
}

/// Un sous-titre trouvé.
final class SubtitleResult {
  const SubtitleResult({
    required this.id,
    required this.source,
    required this.language,
    required this.release,
    required this.address,
    this.hearingImpaired = false,
    this.framesPerSecond,
    this.matchesVersion = false,
  });

  /// Identifiant dans sa base.
  final String id;
  final SubtitleSource source;

  /// Code ISO 639-1.
  final String language;

  /// Nom de la version (release) pour laquelle il a été écrit.
  final String release;

  /// Adresse de téléchargement, propre à la base.
  final String address;
  final bool hearingImpaired;

  /// Cadence d'images de la version d'origine, quand la base la donne.
  final double? framesPerSecond;

  /// Vrai quand on sait qu'il a été écrit pour la même cadence que la vidéo :
  /// il a alors toutes les chances d'être synchronisé.
  final bool matchesVersion;

  SubtitleResult matching({required bool matches}) => SubtitleResult(
    id: id,
    source: source,
    language: language,
    release: release,
    address: address,
    hearingImpaired: hearingImpaired,
    framesPerSecond: framesPerSecond,
    matchesVersion: matches,
  );
}
