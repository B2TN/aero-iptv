/// Début de chaque réplique d'un fichier SubRip, dans l'ordre du fichier.
List<Duration> subripStarts(String subrip) => [
  for (final match in _subripTiming.allMatches(subrip))
    Duration(
      hours: int.parse(match.group(1)!),
      minutes: int.parse(match.group(2)!),
      seconds: int.parse(match.group(3)!),
      milliseconds: int.parse(match.group(4)!.padRight(3, '0')),
    ),
];

final RegExp _subripTiming = RegExp(
  r'(\d{1,2}):(\d{2}):(\d{2})[,.](\d{1,3})\s*-->',
);

/// Décalage trouvé, et la part des répliques de référence qu'il explique.
typedef SubtitleSync = ({Duration offset, double confidence});

/// Écart toléré entre deux débuts de réplique pour les tenir pour la même.
const Duration _tolerance = Duration(milliseconds: 300);

/// Au-delà, ce n'est plus un décalage mais un autre montage.
const Duration _maxOffset = Duration(seconds: 90);
const int _bucketMs = 100;

/// Décalage à donner à [candidate] pour que ses répliques tombent sur celles
/// de [reference], une piste dont on sait qu'elle est synchronisée.
///
/// Chaque paire de répliques propose un décalage ; le plus fréquent, à un
/// dixième de seconde près, l'emporte. [scale] corrige d'abord une cadence
/// différente : 25 / 23,976 pour un sous-titre écrit pour une version à
/// 25 images par seconde. `null` sans assez de répliques pour conclure.
SubtitleSync? alignSubtitles({
  required List<Duration> reference,
  required List<Duration> candidate,
  double scale = 1,
}) {
  if (reference.length < 3 || candidate.isEmpty) return null;
  final scaled = [
    for (final start in candidate) (start.inMilliseconds * scale).round(),
  ];
  final votes = <int, int>{};
  for (final ref in reference) {
    for (final start in scaled) {
      final offset = ref.inMilliseconds - start;
      if (offset.abs() > _maxOffset.inMilliseconds) continue;
      final bucket = (offset / _bucketMs).round();
      votes.update(bucket, (count) => count + 1, ifAbsent: () => 1);
    }
  }
  if (votes.isEmpty) return null;
  // Un décalage vrai réunit aussi les voix des cases voisines.
  int around(int bucket) =>
      (votes[bucket - 1] ?? 0) + votes[bucket]! + (votes[bucket + 1] ?? 0);
  final best = votes.keys.reduce((a, b) => around(a) >= around(b) ? a : b);
  final offset = best * _bucketMs;
  final matched = reference.where((ref) {
    final target = ref.inMilliseconds - offset;
    return scaled.any(
      (start) => (start - target).abs() <= _tolerance.inMilliseconds,
    );
  }).length;
  return (
    offset: Duration(milliseconds: offset),
    confidence: matched / reference.length,
  );
}
