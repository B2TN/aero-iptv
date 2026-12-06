import 'dart:typed_data';

import 'package:iptv_domain/iptv_domain.dart';
import 'package:test/test.dart';

int _floorDiv(int a, int b) => (a - a % b) ~/ b;

/// Signal entier reproductible à 8 kHz : une voix grossière (triangles
/// modulés par syllabe) qui alterne avec des silences bruités.
Int16List _signal() {
  var x = 7;
  int next() {
    x = (x * 1103515245 + 12345) % 2147483648;
    return x >> 8;
  }

  final out = <int>[];
  var voiced = false;
  while (out.length < 30 * 8000) {
    final length = 2400 + next() % 13600;
    final period = 48 + next() % 16;
    for (var i = 0; i < length; i++) {
      final noise = next() % 301 - 150;
      var value = noise;
      if (voiced) {
        final envelope = 1600 - ((i % 1600) * 2 - 1600).abs();
        final tri1 = ((i % period) * 2 - period).abs() * 2 - period;
        final tri2 = ((i % 9) * 2 - 9).abs() * 2 - 9;
        value =
            _floorDiv(envelope * 6 * tri1, period) +
            _floorDiv(envelope * 2 * tri2, 9) +
            noise;
      }
      out.add(value.clamp(-32767, 32767));
    }
    voiced = !voiced;
  }
  return Int16List.fromList(out.sublist(0, 30 * 8000));
}

/// Décisions du détecteur C de WebRTC sur ce signal, en longueurs de plages
/// alternées, la première étant de la voix.
const Map<int, List<int>> _reference = {
  0: [
    9, 67, 74, 132, 151, 150, 127, 33, 9, 90, 208, 140, 57, 85, 76, 73, 121, //
    137, 9, 11, 9, 10, 213, 18, 115, 52, 54, 19, 192, 51, 77, 73, 9, 30, 125,
    39, 143, 12,
  ],
  3: [
    7, 70, 68, 138, 145, 157, 120, 137, 203, 147, 47, 93, 68, 81, 113, 184, //
    207, 26, 105, 60, 47, 26, 186, 59, 67, 123, 116, 47, 132, 21,
  ],
};

void main() {
  test('décide exactement comme le détecteur C de WebRTC', () {
    final samples = _signal();
    for (final MapEntry(key: mode, value: runs) in _reference.entries) {
      final detector = VoiceDetector(mode: mode);
      final decisions = <bool>[
        for (
          var i = 0;
          i + voiceFrameSamples <= samples.length;
          i += voiceFrameSamples
        )
          detector.isSpeech(samples, i),
      ];
      final found = <int>[];
      var voice = true;
      var run = 0;
      for (final decision in decisions) {
        if (decision == voice) {
          run++;
        } else {
          found.add(run);
          voice = decision;
          run = 1;
        }
      }
      found.add(run);
      expect(found, runs, reason: 'mode $mode');
    }
  });

  test('le silence numérique n est jamais de la voix', () {
    final detector = VoiceDetector();
    final silence = Int16List(voiceFrameSamples);
    for (var i = 0; i < 200; i++) {
      expect(detector.isSpeech(silence), isFalse);
    }
  });

  test('accepte la valeur la plus basse sur 16 bits', () {
    final detector = VoiceDetector();
    final square = Int16List.fromList([
      for (var i = 0; i < voiceFrameSamples; i++) i.isEven ? -32768 : 32767,
    ]);
    expect(() => detector.isSpeech(square), returnsNormally);
  });
}
