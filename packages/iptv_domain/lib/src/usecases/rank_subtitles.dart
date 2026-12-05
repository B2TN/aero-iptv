import '../entities/subtitle_result.dart';

/// Écart toléré entre deux cadences d'images pour les tenir pour égales.
const double _fpsTolerance = 0.01;

/// Range les sous-titres trouvés, les meilleurs d'abord : la langue voulue,
/// puis ceux écrits pour la même cadence d'images que la vidéo, puis ceux
/// sans descriptions pour sourds et malentendants. L'ordre des bases est
/// gardé à égalité.
List<SubtitleResult> rankSubtitles(
  List<SubtitleResult> results, {
  required String language,
  double? videoFps,
}) {
  final marked = [
    for (final result in results)
      result.matching(
        matches:
            videoFps != null &&
            result.framesPerSecond != null &&
            (result.framesPerSecond! - videoFps).abs() < _fpsTolerance,
      ),
  ];
  int score(SubtitleResult result) =>
      (result.language == language ? 4 : 0) +
      (result.matchesVersion ? 2 : 0) +
      (result.hearingImpaired ? 0 : 1);
  final indexed = marked.indexed.toList()
    ..sort((a, b) {
      final byScore = score(b.$2).compareTo(score(a.$2));
      return byScore != 0 ? byScore : a.$1.compareTo(b.$1);
    });
  return [for (final (_, result) in indexed) result];
}
