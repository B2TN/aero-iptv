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
    );
  }

  final List<SpeechListening> _answers;
  late final SpeechSyncSession session;
  final List<SpeechSyncEvent> events = [];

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

  test('vérifie toutes les 5 minutes, et ne change que sur deux extraits '
      'qui s accordent', () async {
    final harness = _Harness([
      _heard(_voice(const Duration(seconds: 1))),
      // Même décalage : rien ne change.
      _heard(_voice(const Duration(seconds: 1))),
      // Un écart isolé n'est pas suivi...
      _heard(_voice(const Duration(seconds: 6))),
      _heard(_voice(const Duration(seconds: 1))),
      // ...un écart confirmé l'est.
      _heard(_voice(const Duration(seconds: 6))),
      _heard(_voice(const Duration(seconds: 6))),
    ]);
    await harness.play(4 + 300 * 3 + 50);

    expect(harness.calls, [4, 304, 604, 624, 924, 944]);
    final found = harness.events.whereType<SpeechSyncFound>().toList();
    expect(found, hasLength(2));
    expect(found[0].first, isTrue);
    expect(found[1].first, isFalse);
    expect(
      (found[1].offset.inMilliseconds - 6000).abs(),
      lessThanOrEqualTo(150),
    );
  });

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

  test('arrêtée, elle n écoute plus et n annonce plus rien', () async {
    final harness = _Harness([_heard(_voice(const Duration(seconds: 1)))]);
    await harness.play(2);
    harness.session.stop();
    await harness.play(60);

    expect(harness.calls, isEmpty);
    expect(harness.events, isEmpty);
  });
}
