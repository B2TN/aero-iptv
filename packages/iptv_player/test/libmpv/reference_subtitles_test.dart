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
import '../support/test_mkv.dart';

const Duration _mpvShutdown = Duration(seconds: 6);

/// Sous-titre téléchargé : une réplique française toutes les 4 secondes.
String _frenchSubtitle() {
  String time(int seconds) =>
      '00:${(seconds ~/ 60).toString().padLeft(2, '0')}:'
      '${(seconds % 60).toString().padLeft(2, '0')},000';
  return [
    for (var line = 0; line < 30; line++)
      '${line + 1}\n${time(line * 4)} --> ${time(line * 4 + 3)}\n'
          'Réplique française $line\n',
  ].join('\n');
}

void main() {
  // La piste du fichier dit « Line N » toutes les 5 secondes.
  final file = buildTestMkv(clusters: 120);

  setUpAll(
    () => initializePlaybackEngine(libmpv: Platform.environment['LIBMPV_PATH']),
  );

  tearDownAll(() => Future<void>.delayed(_mpvShutdown));

  test('la piste de référence de la synchro n est jamais affichée', () async {
    final panel = await OneConnectionPanel.start(file);
    addTearDown(panel.close);
    final engine = MediaKitEngine(tier: MemoryTier.low);
    await (engine.player.platform! as mk.NativePlayer).setProperty(
      'ao',
      'null',
    );
    await engine.open(
      PlaybackRequest(stream: ResolvedStream(url: panel.url), isLive: false),
    );
    await engine.states
        .firstWhere((state) => state.tracksReady)
        .timeout(const Duration(seconds: 30));
    final reference = engine.state.subtitleTracks.single;

    final folder = await Directory.systemTemp.createTemp('aero_reference');
    addTearDown(() => folder.delete(recursive: true));
    final subtitle = File('${folder.path}/fr.srt');
    await subtitle.writeAsString(_frenchSubtitle());

    final shown = <String>[];
    final watcher = engine.subtitleCues.listen(shown.add);
    await engine.loadSubtitleFile(subtitle.path);
    final starts = <Duration>[];
    final follow = engine.referenceCueStarts(reference).listen(starts.add);
    await Future<void>.delayed(const Duration(seconds: 12));
    // Fin de la synchro : la piste de référence est rendue.
    await follow.cancel();
    final afterSync = shown.length;
    await Future<void>.delayed(const Duration(seconds: 6));
    await watcher.cancel();

    expect(starts, isNotEmpty, reason: 'la référence a été suivie');
    expect(shown.where((text) => text.contains('Réplique')), isNotEmpty);
    expect(shown.where((text) => text.contains('Line')), isEmpty);
    // Plus aucune ligne résiduelle après la synchro.
    expect(shown.skip(afterSync).where((text) => text.contains('\n')), isEmpty);
    await engine.dispose();
  }, timeout: const Timeout(Duration(minutes: 1)));
}
