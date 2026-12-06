import 'dart:math';
import 'dart:typed_data';

import 'package:iptv_player/src/file_ends.dart';
import 'package:iptv_player/src/speech_listener.dart';
import 'package:test/test.dart';

import 'support/speech_mkv.dart';

/// Passe [file] à [ends] par morceaux, comme le serveur, jusqu'à [to].
void _stream(FileEnds ends, Uint8List file, {int? to, int chunk = 7000}) {
  final end = to ?? file.length;
  for (var position = 0; position < end; position += chunk) {
    ends.offer(
      position,
      Uint8List.sublistView(file, position, min(end, position + chunk)),
      size: file.length,
    );
  }
}

Uint8List _box(String type, int size) {
  final box = Uint8List(size);
  ByteData.sublistView(box).setUint32(0, size);
  box.setRange(4, 8, type.codeUnits);
  for (var i = 8; i < size; i++) {
    box[i] = i % 251;
  }
  return box;
}

Uint8List _concat(List<Uint8List> parts) {
  final builder = BytesBuilder(copy: false);
  parts.forEach(builder.add);
  return builder.takeBytes();
}

final class _Region implements KnownBytes {
  _Region(this._file, this._from, this._to);

  final Uint8List _file;
  final int _from;
  final int _to;

  @override
  int get size => _file.length;

  @override
  int copy(int position, Uint8List into) {
    if (position < _from || position >= _to) return 0;
    final count = min(into.length, _to - position);
    into.setRange(0, count, _file, position);
    return count;
  }
}

void main() {
  group('FileEnds', () {
    test('garde le début d un MKV, où ses pistes sont décrites', () {
      final file = buildSpeechMkv(
        length: const Duration(seconds: 30),
        bursts: const [],
        rate: 8000,
        channels: 1,
      );
      final ends = FileEnds(limit: 4 << 20);
      _stream(ends, file);

      expect(ends.layout, MediaLayout.matroska);
      expect(ends.head.length, min(file.length, 1 << 20));
      expect(ends.head, Uint8List.sublistView(file, 0, ends.head.length));
      final into = Uint8List(10);
      expect(ends.copy(ends.head.length, into), 0);
    });

    test('garde l index d un MP4 qui le place en tête', () {
      final file = _concat([
        _box('ftyp', 24),
        _box('moov', 3000),
        _box('mdat', 50000),
      ]);
      final ends = FileEnds(limit: 4 << 20);
      _stream(ends, file, chunk: 100);

      expect(ends.layout, MediaLayout.mp4);
      expect(ends.head, Uint8List.sublistView(file, 0, 3024));
    });

    test('garde l index d un MP4 qui le place à la fin', () {
      final file = _concat([
        _box('ftyp', 24),
        _box('mdat', 50000),
        _box('moov', 3000),
      ]);
      final ends = FileEnds(limit: 4 << 20);
      // Le lecteur lit le début, puis va chercher l'index à la fin.
      _stream(ends, file, to: 20000, chunk: 100);
      ends.offer(
        50024,
        Uint8List.sublistView(file, 50024, 51024),
        size: file.length,
      );
      ends.offer(51024, Uint8List.sublistView(file, 51024), size: file.length);

      expect(ends.layout, MediaLayout.mp4);
      expect(ends.head.length, 24 + 16);
      final into = Uint8List(3000);
      expect(ends.copy(50024, into), 3000);
      expect(into, Uint8List.sublistView(file, 50024));
      expect(ends.copy(30000, into), 0);
    });

    test('renonce à un index trop grand', () {
      final file = _concat([_box('ftyp', 24), _box('moov', 9000)]);
      final ends = FileEnds(limit: 4000);
      _stream(ends, file, chunk: 1000);

      expect(ends.layout, isNull);
      expect(ends.head, isEmpty);
    });

    test('reconnaît un MPEG-TS, qui n a besoin d aucun bout', () {
      final file = Uint8List(188 * 20);
      for (var i = 0; i < file.length; i += 188) {
        file[i] = 0x47;
      }
      final ends = FileEnds(limit: 4 << 20);
      _stream(ends, file, chunk: 1000);

      expect(ends.layout, MediaLayout.mpegts);
      expect(ends.head, isEmpty);
    });

    test('ignore un format inconnu', () {
      final ends = FileEnds(limit: 4 << 20);
      _stream(ends, Uint8List.fromList(List.filled(5000, 0x52)));

      expect(ends.layout, isNull);
      expect(ends.head, isEmpty);
    });
  });

  group('MKV pris au milieu', () {
    final file = buildSpeechMkv(
      length: const Duration(seconds: 40),
      bursts: const [],
      rate: 8000,
      channels: 1,
    );

    test('le début réduit garde l en-tête, les informations et les pistes', () {
      final prefix = matroskaPrefix(file)!;
      // En-tête EBML, puis segment de taille inconnue.
      expect(prefix.sublist(0, 4), [0x1A, 0x45, 0xDF, 0xA3]);
      final segment = prefix.indexOf(0x18);
      expect(prefix.sublist(segment, segment + 12), [
        0x18, 0x53, 0x80, 0x67, //
        0x01, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF,
      ]);
      expect(prefix.length, lessThan(400));
    });

    test('la première grappe trouvée commence bien une grappe', () {
      final from = file.length ~/ 2;
      final cluster = findMatroskaCluster(
        _Region(file, from, file.length),
        from,
        file.length,
      )!;
      expect(cluster, greaterThanOrEqualTo(from));
      expect(file.sublist(cluster, cluster + 4), [0x1F, 0x43, 0xB6, 0x75]);
      expect(file[cluster + 12], 0xE7);
    });

    test('aucune grappe hors de la partie connue', () {
      expect(
        findMatroskaCluster(_Region(file, 0, 0), 100, file.length),
        isNull,
      );
    });
  });
}
