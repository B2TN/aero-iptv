import 'package:iptv_domain/iptv_domain.dart';
import 'package:test/test.dart';

String _srt(List<int> startsMs) => [
  for (final (index, ms) in startsMs.indexed)
    '${index + 1}\n${_time(ms)} --> ${_time(ms + 1500)}\nRéplique $index\n',
].join('\n');

String _time(int ms) {
  String two(int value) => value.toString().padLeft(2, '0');
  final d = Duration(milliseconds: ms);
  return '${two(d.inHours)}:${two(d.inMinutes % 60)}:${two(d.inSeconds % 60)},'
      '${(ms % 1000).toString().padLeft(3, '0')}';
}

/// Débuts de répliques irréguliers, comme dans un vrai dialogue.
const List<int> _dialogue = [
  61200,
  64900,
  66100,
  70800,
  75300,
  77050,
  82400,
  86900,
  90100,
  94800,
  99300,
  101700,
  108200,
  113900,
  117400,
  121000,
  126500,
  131200,
];

void main() {
  test('lit les débuts de répliques d un SubRip', () {
    expect(subripStarts(_srt([1000, 62500, 3723004])), const [
      Duration(seconds: 1),
      Duration(seconds: 62, milliseconds: 500),
      Duration(hours: 1, minutes: 2, seconds: 3, milliseconds: 4),
    ]);
  });

  test('trouve un décalage constant', () {
    final reference = [for (final ms in _dialogue) Duration(milliseconds: ms)];
    // Le sous-titre téléchargé arrive 2,4 s trop tôt.
    final candidate = subripStarts(
      _srt([for (final ms in _dialogue) ms - 2400]),
    );

    final sync = alignSubtitles(reference: reference, candidate: candidate)!;

    expect(sync.offset, const Duration(milliseconds: 2400));
    expect(sync.confidence, 1);
  });

  test('tient compte d une autre cadence d images', () {
    final reference = [for (final ms in _dialogue) Duration(milliseconds: ms)];
    // Écrit pour une version à 25 i/s : chaque horaire est plus court.
    const scale = 25 / 23.976;
    final candidate = [
      for (final ms in _dialogue) Duration(milliseconds: (ms / scale).round()),
    ];

    final sync = alignSubtitles(
      reference: reference,
      candidate: candidate,
      scale: scale,
    )!;

    expect(sync.offset.inMilliseconds.abs(), lessThanOrEqualTo(100));
    expect(sync.confidence, greaterThan(0.9));
  });

  test('un autre texte ne donne qu une confiance faible', () {
    final reference = [for (final ms in _dialogue) Duration(milliseconds: ms)];
    final unrelated = [
      for (var ms = 5000; ms < 200000; ms += 7300) Duration(milliseconds: ms),
    ];

    final sync = alignSubtitles(reference: reference, candidate: unrelated);

    expect(sync == null || sync.confidence < 0.5, isTrue);
  });

  test('trop peu de répliques de référence pour conclure', () {
    expect(
      alignSubtitles(
        reference: const [Duration(seconds: 1), Duration(seconds: 3)],
        candidate: const [Duration(seconds: 1)],
      ),
      isNull,
    );
  });
}
