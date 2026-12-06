import 'dart:math';
import 'dart:typed_data';

import 'package:iptv_domain/iptv_domain.dart';
import 'package:test/test.dart';

/// Répliques d'un film : 0,8 à 4 s chacune, séparées de 0,3 à 6 s.
List<SubtitleCue> _cues(Random random, {required Duration until}) {
  final cues = <SubtitleCue>[];
  var at = 2000;
  while (at < until.inMilliseconds) {
    final length = 800 + random.nextInt(3200);
    cues.add((
      start: Duration(milliseconds: at),
      end: Duration(milliseconds: at + length),
      text: 'Réplique ${cues.length}',
    ));
    at += length + 300 + random.nextInt(5700);
  }
  return cues;
}

/// Voix entendue pour ces répliques, décalées de [shift] : elle commence
/// jusqu'à 0,15 s après l'apparition du texte, qui reste affiché 0,2 à 0,8 s
/// après elle. Des bruitages passent pour de la voix, et quelques mots se
/// perdent.
SpeechTrack _speech(
  Random random,
  List<SubtitleCue> cues, {
  required Duration from,
  required Duration length,
  required Duration shift,
  double falseVoice = 0.08,
  double missed = 0.1,
}) {
  final frames = Uint8List(length.inMilliseconds ~/ 10);
  final origin = from.inMilliseconds;
  for (final cue in cues) {
    if (random.nextDouble() < missed) continue;
    final start =
        (cue.start + shift).inMilliseconds + random.nextInt(150) - origin;
    final end =
        (cue.end + shift).inMilliseconds - 200 - random.nextInt(600) - origin;
    for (var ms = start; ms < end; ms += 10) {
      final index = ms ~/ 10;
      if (index >= 0 && index < frames.length) frames[index] = speechVoice;
    }
  }
  // Bruitages : des rafales de 0,3 à 1,5 s.
  var at = 0;
  while (at < frames.length) {
    final burst = 30 + random.nextInt(120);
    if (random.nextDouble() < falseVoice) {
      for (var i = at; i < at + burst && i < frames.length; i++) {
        frames[i] = speechVoice;
      }
    }
    at += burst;
  }
  return SpeechTrack(start: from, frames: frames);
}

void main() {
  group('subripCues', () {
    test('lit début, fin et texte sans balises', () {
      const subrip =
          '1\r\n00:00:01,500 --> 00:00:03,250\r\n<i>Bonjour</i>\r\n'
          '{\\an8}toi\r\n\r\n'
          '2\n00:01:02.1 --> 00:01:04,000 X1:0\nAu revoir\n';
      final cues = subripCues(subrip);
      expect(cues, hasLength(2));
      expect(cues[0].start, const Duration(milliseconds: 1500));
      expect(cues[0].end, const Duration(milliseconds: 3250));
      expect(cues[0].text, 'Bonjour\ntoi');
      expect(cues[1].start, const Duration(minutes: 1, milliseconds: 2100));
      expect(cues[1].text, 'Au revoir');
    });
  });

  group('alignToSpeech', () {
    for (final (name, shift) in [
      ('en avance', const Duration(milliseconds: 2400)),
      ('en retard', const Duration(milliseconds: -12730)),
      ('juste', Duration.zero),
      ('très décalé', const Duration(seconds: 61, milliseconds: 380)),
    ]) {
      test('retrouve un sous-titre $name sur une minute de son', () {
        final random = Random(shift.inMilliseconds);
        final cues = _cues(random, until: const Duration(minutes: 30));
        final speech = _speech(
          random,
          cues,
          from: const Duration(minutes: 12),
          length: const Duration(minutes: 1),
          shift: shift,
        );
        final sync = alignToSpeech(speech: speech, cues: cues)!;
        expect(
          (sync.offset - shift).inMilliseconds.abs(),
          lessThanOrEqualTo(200),
          reason: 'trouvé ${sync.offset}',
        );
        expect(isSureSpeechSync(sync), isTrue, reason: '$sync');
      });
    }

    test('tient compte d une cadence différente', () {
      final random = Random(7);
      final cues = _cues(random, until: const Duration(minutes: 50));
      const scale = 25 / 23.976;
      final scaled = [
        for (final cue in cues)
          (start: cue.start * scale, end: cue.end * scale, text: cue.text),
      ];
      final speech = _speech(
        random,
        scaled,
        from: const Duration(minutes: 40),
        length: const Duration(seconds: 70),
        shift: const Duration(milliseconds: 800),
      );
      final sync = alignToSpeech(speech: speech, cues: cues, scale: scale)!;
      expect((sync.offset.inMilliseconds - 800).abs(), lessThanOrEqualTo(200));
    });

    test('ignore les passages illisibles', () {
      final random = Random(11);
      final cues = _cues(random, until: const Duration(minutes: 20));
      final speech = _speech(
        random,
        cues,
        from: const Duration(minutes: 5),
        length: const Duration(seconds: 90),
        shift: const Duration(seconds: 3),
      );
      speech.frames.fillRange(2000, 4000, speechUnknown);
      final sync = alignToSpeech(speech: speech, cues: cues)!;
      expect((sync.offset.inMilliseconds - 3000).abs(), lessThanOrEqualTo(200));
    });

    test('trouve presque toujours, et juste, le décalage', () {
      var sure = 0;
      for (var seed = 0; seed < 40; seed++) {
        final random = Random(seed);
        final shift = Duration(milliseconds: random.nextInt(160000) - 80000);
        final cues = _cues(random, until: const Duration(minutes: 30));
        final speech = _speech(
          random,
          cues,
          from: const Duration(minutes: 12),
          length: const Duration(minutes: 1),
          shift: shift,
        );
        final sync = alignToSpeech(speech: speech, cues: cues);
        if (sync == null || !isSureSpeechSync(sync)) continue;
        sure++;
        expect(
          (sync.offset - shift).inMilliseconds.abs(),
          lessThanOrEqualTo(200),
          reason: 'graine $seed : $sync pour $shift',
        );
      }
      expect(sure, greaterThanOrEqualTo(32));
    });

    test('deux extraits qui s accordent suffisent', () {
      final random = Random(21);
      final cues = _cues(random, until: const Duration(minutes: 30));
      const shift = Duration(milliseconds: -4300);
      SpeechSync excerpt(Duration from) => alignToSpeech(
        speech: _speech(
          random,
          cues,
          from: from,
          length: const Duration(minutes: 1),
          shift: shift,
          falseVoice: 0.15,
          missed: 0.2,
        ),
        cues: cues,
      )!;
      final first = excerpt(const Duration(minutes: 5));
      final second = excerpt(const Duration(minutes: 9));
      expect(speechSyncsAgree(first, second), isTrue, reason: '$first $second');
    });

    test('ne se fie pas à un son sans rapport avec les répliques', () {
      var confident = 0;
      SpeechSync? previous;
      for (var seed = 0; seed < 40; seed++) {
        final random = Random(100 + seed);
        final cues = _cues(random, until: const Duration(minutes: 20));
        final other = _cues(random, until: const Duration(minutes: 20));
        final speech = _speech(
          random,
          other,
          from: const Duration(minutes: 8),
          length: const Duration(minutes: 1),
          shift: Duration.zero,
        );
        final sync = alignToSpeech(speech: speech, cues: cues);
        if (sync == null) continue;
        if (isSureSpeechSync(sync)) confident++;
        if (previous != null && speechSyncsAgree(previous, sync)) confident++;
        previous = sync;
      }
      expect(confident, 0);
    });

    test('ne juge pas sur un extrait trop court ou sans voix', () {
      final random = Random(3);
      final cues = _cues(random, until: const Duration(minutes: 10));
      final short = _speech(
        random,
        cues,
        from: const Duration(minutes: 2),
        length: const Duration(seconds: 15),
        shift: Duration.zero,
      );
      expect(alignToSpeech(speech: short, cues: cues), isNull);
      final silent = SpeechTrack(
        start: const Duration(minutes: 2),
        frames: Uint8List(6000),
      );
      expect(alignToSpeech(speech: silent, cues: cues), isNull);
    });

    test('ne juge pas sans répliques près de l extrait', () {
      final random = Random(5);
      final cues = _cues(random, until: const Duration(minutes: 10));
      final speech = _speech(
        random,
        cues,
        from: const Duration(minutes: 40),
        length: const Duration(minutes: 1),
        shift: Duration.zero,
        falseVoice: 0.3,
      );
      expect(alignToSpeech(speech: speech, cues: cues), isNull);
    });
  });
}
