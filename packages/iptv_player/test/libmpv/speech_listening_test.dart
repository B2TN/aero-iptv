@Tags(['libmpv'])
library;

import 'dart:async';
import 'dart:io';

import 'package:iptv_domain/iptv_domain.dart';
import 'package:iptv_player/src/media_kit_engine.dart';
import 'package:iptv_player/src/memory_tier.dart';
import 'package:media_kit/media_kit.dart' as mk;
import 'package:test/test.dart';

import '../support/one_connection_panel.dart';
import '../support/speech_mkv.dart';

/// Lancement : voir real_engine_test.dart. Le FFmpeg de Windows est pris dans
/// app/windows/ffmpeg.
const String _ffmpeg = '../../app/windows/ffmpeg';

const Duration _mpvShutdown = Duration(seconds: 6);

void main() {
  const length = Duration(minutes: 3);
  final bursts = randomBursts(length, seed: 8);
  final file = buildSpeechMkv(length: length, bursts: bursts);
  final cues = [
    for (final burst in bursts)
      (
        start: burst.start,
        end: burst.end + const Duration(milliseconds: 400),
        text: '',
      ),
  ];

  setUpAll(
    () => initializePlaybackEngine(libmpv: Platform.environment['LIBMPV_PATH']),
  );

  tearDownAll(() => Future<void>.delayed(_mpvShutdown));

  test('le son relayé est écouté pendant la lecture', () async {
    final panel = await OneConnectionPanel.start(file);
    addTearDown(panel.close);
    final engine = MediaKitEngine(
      tier: MemoryTier.low,
      ffmpegDirectory: _ffmpeg,
    );
    await (engine.player.platform! as mk.NativePlayer).setProperty(
      'ao',
      'null',
    );
    await engine.open(
      PlaybackRequest(
        stream: ResolvedStream(url: panel.url),
        isLive: false,
        startAt: const Duration(seconds: 50),
      ),
    );
    await engine.states
        .firstWhere((state) => state.position > const Duration(seconds: 52))
        .timeout(const Duration(seconds: 30));

    final clock = Stopwatch()..start();
    final listening = await engine.listenToSpeech();
    final took = clock.elapsed;

    final speech = listening.speech!;
    final sync = alignToSpeech(speech: speech, cues: cues)!;
    expect(sync.offset.inMilliseconds.abs(), lessThanOrEqualTo(60));
    expect(isSureSpeechSync(sync), isTrue);
    // Autour de la position de lecture.
    expect(speech.start, lessThan(const Duration(seconds: 52)));
    expect(speech.end, greaterThan(const Duration(seconds: 53)));
    expect(took, lessThan(const Duration(seconds: 5)));
    await engine.dispose();
  }, timeout: const Timeout(Duration(minutes: 1)));

  test('un flux qui ne passe pas par le relais n est pas écouté', () async {
    final engine = MediaKitEngine(
      tier: MemoryTier.low,
      ffmpegDirectory: _ffmpeg,
    );
    final listening = await engine.listenToSpeech();
    expect(listening.failure, SpeechFailure.unsupported);
    await engine.dispose();
  });
}
