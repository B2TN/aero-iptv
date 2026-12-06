import 'dart:ffi';

import 'package:ffi/ffi.dart';
import 'package:iptv_player/src/ffmpeg.dart';
import 'package:test/test.dart';

/// Positions des champs relevées avec `offsetof` sur les en-têtes de FFmpeg
/// 6.0, compilés pour Windows x64.
const Map<String, int> _x64 = {
  'AVFormatContext.pb': 32,
  'AVFormatContext.nb_streams': 44,
  'AVFormatContext.streams': 48,
  'AVStream.codecpar': 16,
  'AVStream.time_base': 32,
  'AVStream.discard': 68,
  'AVPacket.pts': 8,
  'AVPacket.size': 32,
  'AVPacket.stream_index': 36,
  'AVFrame.extended_data': 96,
  'AVFrame.nb_samples': 112,
  'AVFrame.format': 116,
  'AVFrame.pts': 136,
  'AVFrame.sample_rate': 208,
  'AVFrame.best_effort_timestamp': 344,
  'AVFrame.ch_layout': 448,
  'AVIndexEntry.timestamp': 8,
};

/// Écrit un repère à la position relevée, et le relit par le champ Dart.
int _readBack<T extends Struct>(
  int offset,
  int Function(Pointer<T>) field, {
  int width = 4,
}) {
  final memory = calloc<Uint8>(1024);
  try {
    final marker = memory + offset;
    switch (width) {
      case 4:
        marker.cast<Int32>().value = 0x1234567;
      case 8:
        marker.cast<Int64>().value = 0x123456789AB;
    }
    return field(memory.cast<T>());
  } finally {
    calloc.free(memory);
  }
}

void main() {
  final is64 = sizeOf<IntPtr>() == 8;

  test('les structures suivent FFmpeg 6.0', () {
    expect(
      _readBack<AVFormatContext>(
        _x64['AVFormatContext.pb']!,
        (p) => p.ref.pb.address,
        width: 8,
      ),
      0x123456789AB,
    );
    expect(
      _readBack<AVFormatContext>(
        _x64['AVFormatContext.nb_streams']!,
        (p) => p.ref.nbStreams,
      ),
      0x1234567,
    );
    expect(
      _readBack<AVFormatContext>(
        _x64['AVFormatContext.streams']!,
        (p) => p.ref.streams.address,
        width: 8,
      ),
      0x123456789AB,
    );
    expect(
      _readBack<AVStream>(
        _x64['AVStream.codecpar']!,
        (p) => p.ref.codecpar.address,
        width: 8,
      ),
      0x123456789AB,
    );
    expect(
      _readBack<AVStream>(
        _x64['AVStream.time_base']!,
        (p) => p.ref.timeBase.num,
      ),
      0x1234567,
    );
    expect(
      _readBack<AVStream>(_x64['AVStream.discard']!, (p) => p.ref.discard),
      0x1234567,
    );
    expect(
      _readBack<AVPacket>(_x64['AVPacket.pts']!, (p) => p.ref.pts, width: 8),
      0x123456789AB,
    );
    expect(
      _readBack<AVPacket>(_x64['AVPacket.size']!, (p) => p.ref.size),
      0x1234567,
    );
    expect(
      _readBack<AVPacket>(
        _x64['AVPacket.stream_index']!,
        (p) => p.ref.streamIndex,
      ),
      0x1234567,
    );
    expect(
      _readBack<AVFrame>(
        _x64['AVFrame.extended_data']!,
        (p) => p.ref.extendedData.address,
        width: 8,
      ),
      0x123456789AB,
    );
    expect(
      _readBack<AVFrame>(_x64['AVFrame.nb_samples']!, (p) => p.ref.nbSamples),
      0x1234567,
    );
    expect(
      _readBack<AVFrame>(_x64['AVFrame.format']!, (p) => p.ref.format),
      0x1234567,
    );
    expect(
      _readBack<AVFrame>(_x64['AVFrame.pts']!, (p) => p.ref.pts, width: 8),
      0x123456789AB,
    );
    expect(
      _readBack<AVFrame>(_x64['AVFrame.sample_rate']!, (p) => p.ref.sampleRate),
      0x1234567,
    );
    expect(
      _readBack<AVFrame>(
        _x64['AVFrame.best_effort_timestamp']!,
        (p) => p.ref.bestEffortTimestamp,
        width: 8,
      ),
      0x123456789AB,
    );
    expect(
      _readBack<AVFrame>(
        _x64['AVFrame.ch_layout']!,
        (p) => p.ref.chLayout.order,
      ),
      0x1234567,
    );
    expect(
      _readBack<AVIndexEntry>(
        _x64['AVIndexEntry.timestamp']!,
        (p) => p.ref.timestamp,
        width: 8,
      ),
      0x123456789AB,
    );
    expect(sizeOf<AVChannelLayout>(), 24);
    expect(sizeOf<AVIndexEntry>(), 24);
  }, skip: is64 ? false : 'positions relevées pour 64 bits');
}
