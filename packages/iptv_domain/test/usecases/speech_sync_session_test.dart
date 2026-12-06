import 'dart:math';
import 'dart:typed_data';

import 'package:iptv_domain/iptv_domain.dart';
import 'package:test/test.dart';

/// Une réplique toutes les 4 à 9 s, pendant 10 minutes.
final List<SubtitleCue> _cues = () {
  final random = Random(4);
  final cues = <SubtitleCue>[];
  var at = 3000;
  while (at < 600000) {
    final length = 1000 + random.nextInt(2500);
    cues.add((
      start: Duration(milliseconds: at),
      end: Duration(milliseconds: at + length),
      text: '',
    ));
    at += length + 1000 + random.nextInt(4500);
  }
  return cues;
}();

/// 90 s de voix à partir de [from], là où les répliques décalées de [shift]
/// sont dites.
SpeechTrack _voice(
  Duration shift, {
  Duration from = const Duration(minutes: 2),
}) {
  final frames = Uint8List(9000);
  for (final cue in _cues) {
    final start = (cue.start + shift - from).inMilliseconds ~/ 10;
    final end = (cue.end + shift - from).inMilliseconds ~/ 10 - 30;
    for (var i = max(0, start); i < min(frames.length, end); i++) {
      frames[i] = speechVoice;
    }
  }
  return SpeechTrack(start: from, frames: frames);
}

/// Un extrait sans aucune voix : rien à juger.
SpeechTrack _music() =>
    SpeechTrack(start: const Duration(minutes: 2), frames: Uint8List(9000));

final class _Harness {
  _Harness(List<SpeechListening> answers) : _answers = answers {
    session = SpeechSyncSession(
      listen: () async {
        calls.add(played);
        return _answers.isEmpty
            ? const SpeechListening.failed(SpeechFailure.notBuffered)
            : _answers.removeAt(0);
      },
      cues: _cues,
      onEvent: events.add,
      note: notes.add,
    );
  }

  final List<SpeechListening> _answers;
  late final SpeechSyncSession session;
  final List<SpeechSyncEvent> events = [];

  /// Lignes du journal de diagnostic.
  final List<String> notes = [];

  /// Secondes de lecture au moment de chaque écoute.
  final List<int> calls = [];
  int played = 0;
  Duration position = Duration.zero;

  Future<void> play(int seconds) async {
    for (var i = 0; i < seconds; i++) {
      played++;
      position += const Duration(seconds: 1);
      await session.tick(position);
    }
  }

  Future<void> seek(Duration to) async {
    position = to;
    played++;
    await session.tick(position);
  }
}

SpeechListening _heard(SpeechTrack speech) => SpeechListening.heard(speech);

/// Seconde de lecture où la vérification suivante a lieu, si la précédente
/// a eu lieu à [from] avec le décalage [delay] : douze répliques affichées
/// depuis, et au moins 45 s plus tard.
int _nextCheck(int from, Duration delay) {
  var shown = 0;
  for (final cue in _cues) {
    final at = (cue.start + delay).inMilliseconds;
    if (at > from * 1000 && ++shown == 12) {
      return max(from + 45, (at + 999) ~/ 1000);
    }
  }
  throw StateError('pas assez de répliques');
}

void main() {
  test('un extrait net recale le sous-titre dès la première écoute', () async {
    final harness = _Harness([
      _heard(_voice(const Duration(milliseconds: 2300))),
    ]);
    await harness.play(10);

    expect(harness.calls, [4]);
    final found = harness.events.single as SpeechSyncFound;
    expect(found.first, isTrue);
    expect((found.offset.inMilliseconds - 2300).abs(), lessThanOrEqualTo(150));
    expect(harness.session.searching, isFalse);
    expect(harness.session.report.listens, 1);
    expect(harness.session.report.offset, found.offset);
  });

  test('sans dialogues, réécoute toutes les 20 s puis renonce', () async {
    final harness = _Harness([for (var i = 0; i < 10; i++) _heard(_music())]);
    await harness.play(200);

    expect(harness.calls, [4, 24, 44, 64, 84, 104, 124, 144]);
    final failed = harness.events.single as SpeechSyncFailed;
    expect(failed.reason, isNull);
    expect(harness.session.report.lacksSpeech, isTrue);
    expect(harness.session.searching, isFalse);
  });

  test('un flux sans relais échoue tout de suite', () async {
    final harness = _Harness([
      const SpeechListening.failed(SpeechFailure.unsupported),
    ]);
    await harness.play(60);

    expect(harness.calls, [4]);
    expect(
      (harness.events.single as SpeechSyncFailed).reason,
      SpeechFailure.unsupported,
    );
  });

  test('un son pas encore en mémoire est réécouté plus tard', () async {
    final harness = _Harness([
      const SpeechListening.failed(SpeechFailure.notBuffered),
      _heard(_voice(const Duration(seconds: -4))),
    ]);
    await harness.play(30);

    expect(harness.calls, [4, 24]);
    final found = harness.events.single as SpeechSyncFound;
    expect((found.offset.inMilliseconds + 4000).abs(), lessThanOrEqualTo(150));
  });

  test('une fois calé, vérifie toutes les douze répliques affichées', () async {
    const delay = Duration(seconds: 1);
    final harness = _Harness([
      for (var i = 0; i < 6; i++) _heard(_voice(delay)),
    ]);
    await harness.play(400);

    final expected = [4];
    while (true) {
      final next = _nextCheck(expected.last, delay);
      if (next > 400) break;
      expected.add(next);
    }
    expect(harness.calls, expected);
    // Une minute et demie environ entre deux vérifications.
    expect(expected.length, greaterThanOrEqualTo(4));
    for (var i = 1; i < expected.length; i++) {
      expect(expected[i] - expected[i - 1], inInclusiveRange(45, 150));
    }
    // Même décalage : rien ne change.
    expect(harness.events, hasLength(1));
  });

  test('un extrait net affine aussitôt un petit écart', () async {
    final harness = _Harness([
      _heard(_voice(const Duration(seconds: 1))),
      _heard(_voice(const Duration(milliseconds: 1600))),
    ]);
    await harness.play(200);

    final found = harness.events.whereType<SpeechSyncFound>().toList();
    expect(found, hasLength(2));
    expect(found[1].first, isFalse);
    expect(
      (found[1].offset.inMilliseconds - 1600).abs(),
      lessThanOrEqualTo(150),
    );
    expect(harness.calls[1], _nextCheck(4, const Duration(seconds: 1)));
  });

  test('un grand écart ne change rien sans être confirmé par l extrait '
      'suivant', () async {
    const one = Duration(seconds: 1);
    final harness = _Harness([
      _heard(_voice(one)),
      // Un écart isolé n'est pas suivi...
      _heard(_voice(const Duration(seconds: 6))),
      _heard(_voice(one)),
      // ...un écart confirmé l'est.
      _heard(_voice(const Duration(seconds: 6))),
      _heard(_voice(const Duration(seconds: 6))),
    ]);
    await harness.play(400);

    final first = _nextCheck(4, one);
    final second = _nextCheck(first + 20, one);
    expect(harness.calls.take(5), [4, first, first + 20, second, second + 20]);
    final found = harness.events.whereType<SpeechSyncFound>().toList();
    expect(found, hasLength(2));
    expect(found[0].first, isTrue);
    expect(found[1].first, isFalse);
    expect(
      (found[1].offset.inMilliseconds - 6000).abs(),
      lessThanOrEqualTo(150),
    );
  });

  test(
    'une vérification sans voix attend les douze répliques suivantes',
    () async {
      const one = Duration(seconds: 1);
      final harness = _Harness([
        _heard(_voice(one)),
        _heard(_music()),
        _heard(_voice(one)),
      ]);
      await harness.play(300);

      final first = _nextCheck(4, one);
      expect(harness.calls.take(3), [4, first, _nextCheck(first, one)]);
      expect(harness.events, hasLength(1));
    },
  );

  test('un saut relance une écoute 20 s plus tard', () async {
    final harness = _Harness([
      _heard(_voice(const Duration(seconds: 1))),
      _heard(_voice(const Duration(seconds: 1))),
    ]);
    await harness.play(10);
    await harness.seek(const Duration(minutes: 40));
    await harness.play(30);

    expect(harness.calls, [4, 31]);
  });

  test(
    'le journal note chaque écoute, ce qu elle a entendu et la décision',
    () async {
      final harness = _Harness([
        SpeechListening.heard(_music(), details: 'conteneur mp4'),
        const SpeechListening.failed(
          SpeechFailure.notBuffered,
          details: 'fenêtre trop courte',
        ),
        _heard(_voice(const Duration(milliseconds: 2300))),
      ]);
      await harness.play(50);

      expect(harness.notes, hasLength(3));
      expect(harness.notes[0], contains('écoute 1'));
      expect(harness.notes[0], contains('conteneur mp4'));
      expect(harness.notes[0], contains('voix 0 %'));
      expect(harness.notes[0], contains('alignement impossible'));
      expect(harness.notes[0], contains('nouvelle écoute dans 20 s (1/8)'));
      expect(harness.notes[1], contains('échec notBuffered'));
      expect(harness.notes[1], contains('fenêtre trop courte'));
      expect(harness.notes[2], contains('(sûr)'));
      expect(harness.notes[2], contains('→ appliqué : +2.'));
    },
  );

  test('arrêtée, elle n écoute plus et n annonce plus rien', () async {
    final harness = _Harness([_heard(_voice(const Duration(seconds: 1)))]);
    await harness.play(2);
    harness.session.stop();
    await harness.play(60);

    expect(harness.calls, isEmpty);
    expect(harness.events, isEmpty);
  });
}
