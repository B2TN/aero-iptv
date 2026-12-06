import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

/// Passage parlé d'un fichier de test.
typedef Burst = ({Duration start, Duration end});

/// Passages parlés tirés au hasard, de 1 à 3 s, séparés de 1 à 4 s.
List<Burst> randomBursts(Duration length, {int seed = 3}) {
  final random = Random(seed);
  final bursts = <Burst>[];
  var at = const Duration(milliseconds: 1500);
  while (true) {
    final end = at + Duration(milliseconds: 1000 + random.nextInt(2000));
    if (end > length - const Duration(seconds: 1)) return bursts;
    bursts.add((start: at, end: end));
    at = end + Duration(milliseconds: 1000 + random.nextInt(3000));
  }
}

List<int> _size(int value) => [
  0x01,
  for (var shift = 48; shift >= 0; shift -= 8) (value >> shift) & 0xFF,
];

List<int> _element(List<int> id, List<int> data) => [
  ...id,
  ..._size(data.length),
  ...data,
];

List<int> _uint(int value) {
  final bytes = <int>[];
  var rest = value;
  do {
    bytes.insert(0, rest & 0xFF);
    rest >>= 8;
  } while (rest > 0);
  return bytes;
}

List<int> _float(double value) =>
    (ByteData(8)..setFloat64(0, value)).buffer.asUint8List();

/// Un MKV dont la piste audio, en PCM, ne contient une voix synthétique que
/// pendant [bursts] ; un léger souffle remplit le reste. Une piste de texte
/// est entrelacée, comme dans un vrai film.
///
/// Les grappes durent une seconde.
Uint8List buildSpeechMkv({
  required Duration length,
  required List<Burst> bursts,
  int rate = 48000,
  int channels = 2,
}) {
  final header = _element(
    const [0x1A, 0x45, 0xDF, 0xA3],
    [
      ..._element(const [0x42, 0x82], ascii.encode('matroska')),
      ..._element(const [0x42, 0x87], _uint(4)),
      ..._element(const [0x42, 0x85], _uint(2)),
    ],
  );
  final info = _element(
    const [0x15, 0x49, 0xA9, 0x66],
    [
      ..._element(const [0x2A, 0xD7, 0xB1], _uint(1000000)),
      ..._element(const [0x44, 0x89], _float(length.inMilliseconds.toDouble())),
      ..._element(const [0x4D, 0x80], ascii.encode('aero')),
      ..._element(const [0x57, 0x41], ascii.encode('aero')),
    ],
  );
  final subtitles = _element(
    const [0xAE],
    [
      ..._element(const [0xD7], _uint(1)),
      ..._element(const [0x73, 0xC5], _uint(1)),
      ..._element(const [0x83], _uint(17)),
      ..._element(const [0x86], ascii.encode('S_TEXT/UTF8')),
    ],
  );
  final audio = _element(
    const [0xAE],
    [
      ..._element(const [0xD7], _uint(2)),
      ..._element(const [0x73, 0xC5], _uint(2)),
      ..._element(const [0x83], _uint(2)),
      ..._element(const [0x86], ascii.encode('A_PCM/INT/LIT')),
      ..._element(
        const [0xE1],
        [
          ..._element(const [0xB5], _float(rate.toDouble())),
          ..._element(const [0x9F], _uint(channels)),
          ..._element(const [0x62, 0x64], _uint(16)),
        ],
      ),
    ],
  );
  final tracks = _element(
    const [0x16, 0x54, 0xAE, 0x6B],
    [...subtitles, ...audio],
  );

  final signal = _voice(length, bursts, rate);
  final blockSamples = rate ~/ 50;
  final body = BytesBuilder(copy: false);
  final seconds = (length.inMilliseconds / 1000).ceil();
  for (var second = 0; second < seconds; second++) {
    final cluster = BytesBuilder(copy: false)
      ..add(_element(const [0xE7], _uint(second * 1000)));
    for (var block = 0; block < 50; block++) {
      final first = second * rate + block * blockSamples;
      if (first >= signal.length) break;
      final count = min(blockSamples, signal.length - first);
      final pcm = ByteData(count * channels * 2);
      for (var i = 0; i < count; i++) {
        for (var channel = 0; channel < channels; channel++) {
          pcm.setInt16(
            (i * channels + channel) * 2,
            signal[first + i],
            Endian.little,
          );
        }
      }
      final timecode = block * 20;
      cluster.add(
        _element(
          const [0xA3],
          [
            0x82,
            (timecode >> 8) & 0xFF,
            timecode & 0xFF,
            0x80,
            ...pcm.buffer.asUint8List(),
          ],
        ),
      );
      if (block == 25) {
        cluster.add(
          _element(
            const [0xA3],
            [
              0x81,
              (timecode >> 8) & 0xFF,
              timecode & 0xFF,
              0x80,
              ...utf8.encode('Sous-titre $second'),
            ],
          ),
        );
      }
    }
    body.add(_element(const [0x1F, 0x43, 0xB6, 0x75], cluster.takeBytes()));
  }

  final segment = BytesBuilder(copy: false)
    ..add(info)
    ..add(tracks)
    ..add(body.takeBytes());
  final content = segment.takeBytes();
  return (BytesBuilder(copy: false)
        ..add(header)
        ..add(const [0x18, 0x53, 0x80, 0x67])
        ..add(_size(content.length))
        ..add(content))
      .takeBytes();
}

/// Voix synthétique : des harmoniques d'une fondamentale qui varie, par
/// syllabes, et un souffle très faible ailleurs.
Int16List _voice(Duration length, List<Burst> bursts, int rate) {
  final total = length.inMicroseconds * rate ~/ 1000000;
  final samples = Int16List(total);
  final random = Random(5);
  for (var i = 0; i < total; i++) {
    samples[i] = random.nextInt(61) - 30;
  }
  for (final burst in bursts) {
    final from = burst.start.inMicroseconds * rate ~/ 1000000;
    final to = min(total, burst.end.inMicroseconds * rate ~/ 1000000);
    var phase = 0.0;
    for (var i = from; i < to; i++) {
      final t = (i - from) / rate;
      final pitch = 140 + 25 * sin(2 * pi * 0.7 * t);
      phase += 2 * pi * pitch / rate;
      var value = 0.0;
      for (var k = 1; k <= 12; k++) {
        value += sin(k * phase) / k;
      }
      final syllable = pow(sin(pi * 3.5 * t).abs(), 0.5);
      samples[i] = (value * 5000 * syllable).round().clamp(-32767, 32767);
    }
  }
  return samples;
}
