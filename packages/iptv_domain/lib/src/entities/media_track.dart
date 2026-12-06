/// Nature d'une piste.
enum MediaTrackKind { audio, subtitle }

/// Piste audio ou de sous-titres d'un flux.
final class MediaTrack {
  const MediaTrack({
    required this.id,
    required this.kind,
    this.title,
    this.language,
    this.codec,
    this.channelCount,
    this.external = false,
  });

  final String id;
  final MediaTrackKind kind;
  final String? title;

  /// Langue déclarée par le flux, dans le format de celui-ci (`fre`, `fr`...).
  final String? language;
  final String? codec;

  /// Nombre de canaux d'une piste audio, s'il est connu.
  final int? channelCount;

  /// Piste ajoutée depuis un fichier, comme un sous-titre téléchargé : elle
  /// ne vient pas du flux.
  final bool external;

  /// Résumé pour le journal de diagnostic.
  String describe() => [
    'n°$id',
    ?codec,
    if (language case final language?) 'langue $language',
    if (title case final title?) '« $title »',
    if (external) 'fichier ajouté',
  ].join(' ');
}
