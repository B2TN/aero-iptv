// Liaisons vers FFmpeg 6.0, réduites à ce qu'il faut pour décoder l'audio
// d'un extrait de film.
//
// Sur Android, FFmpeg est celui de libmpv, qui en exporte les fonctions. Sur
// Windows, libmpv ne les exporte pas : un FFmpeg réduit est livré à côté de
// l'application (voir tool/build_ffmpeg_windows.sh).
//
// Les structures ne reprennent que leurs premiers champs, dans l'ordre de
// FFmpeg 6.0 (libavutil 58, libavcodec 60, libavformat 60) : la version est
// vérifiée au chargement, et une autre version désactive simplement l'écoute.

import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

/// Valeurs de FFmpeg 6.0 dont Dart a besoin.
abstract final class AV {
  static const int mediaTypeAudio = 1;
  static const int discardAll = 48;
  static const int seekBackward = 1;
  static const int sampleS16 = 1;
  static const int channelOrderUnspecified = 0;
  static const int channelOrderNative = 1;
  static const int frontCenter = 0x4;
  static const int noTimestamp = -0x8000000000000000;
  static const int seekSize = 0x10000;
  static const int logQuiet = -8;

  /// `AVERROR_EOF`.
  static const int endOfFile = -0x20464F45;

  /// `AVERROR(EAGAIN)`, qui vaut -11 sur Android comme sous Windows.
  static const int again = -11;

  /// `AVERROR(EIO)`.
  static const int inputOutput = -5;
}

final class AVRational extends Struct {
  @Int32()
  external int num;
  @Int32()
  external int den;
}

final class AVFormatContext extends Struct {
  external Pointer<Void> avClass;
  external Pointer<Void> iformat;
  external Pointer<Void> oformat;
  external Pointer<Void> privData;
  external Pointer<Void> pb;
  @Int32()
  external int ctxFlags;
  @Uint32()
  external int nbStreams;
  external Pointer<Pointer<AVStream>> streams;
}

final class AVStream extends Struct {
  external Pointer<Void> avClass;
  @Int32()
  external int index;
  @Int32()
  external int id;
  external Pointer<AVCodecParameters> codecpar;
  external Pointer<Void> privData;
  external AVRational timeBase;
  @Int64()
  external int startTime;
  @Int64()
  external int duration;
  @Int64()
  external int nbFrames;
  @Int32()
  external int disposition;
  @Int32()
  external int discard;
}

final class AVCodecParameters extends Struct {
  @Int32()
  external int codecType;
  @Int32()
  external int codecId;
}

final class AVPacket extends Struct {
  external Pointer<Void> buf;
  @Int64()
  external int pts;
  @Int64()
  external int dts;
  external Pointer<Uint8> data;
  @Int32()
  external int size;
  @Int32()
  external int streamIndex;
}

final class AVChannelLayout extends Struct {
  @Int32()
  external int order;
  @Int32()
  external int nbChannels;
  @Uint64()
  external int mask;
  external Pointer<Void> opaque;
}

final class AVIndexEntry extends Struct {
  @Int64()
  external int pos;
  @Int64()
  external int timestamp;
  @Int32()
  external int flagsAndSize;
  @Int32()
  external int minDistance;
}

/// Tous les champs jusqu'à `ch_layout`, champs dépréciés compris : ils sont
/// encore présents dans libavutil 58.
final class AVFrame extends Struct {
  @Array(8)
  external Array<Pointer<Uint8>> data;
  @Array(8)
  external Array<Int32> linesize;
  external Pointer<Pointer<Uint8>> extendedData;
  @Int32()
  external int width;
  @Int32()
  external int height;
  @Int32()
  external int nbSamples;
  @Int32()
  external int format;
  @Int32()
  external int keyFrame;
  @Int32()
  external int pictType;
  external AVRational sampleAspectRatio;
  @Int64()
  external int pts;
  @Int64()
  external int pktDts;
  external AVRational timeBase;
  @Int32()
  external int codedPictureNumber;
  @Int32()
  external int displayPictureNumber;
  @Int32()
  external int quality;
  external Pointer<Void> opaque;
  @Int32()
  external int repeatPict;
  @Int32()
  external int interlacedFrame;
  @Int32()
  external int topFieldFirst;
  @Int32()
  external int paletteHasChanged;
  @Int64()
  external int reorderedOpaque;
  @Int32()
  external int sampleRate;
  @Uint64()
  external int channelLayout;
  @Array(8)
  external Array<Pointer<Void>> buf;
  external Pointer<Void> extendedBuf;
  @Int32()
  external int nbExtendedBuf;
  external Pointer<Void> sideData;
  @Int32()
  external int nbSideData;
  @Int32()
  external int flags;
  @Int32()
  external int colorRange;
  @Int32()
  external int colorPrimaries;
  @Int32()
  external int colorTrc;
  @Int32()
  external int colorspace;
  @Int32()
  external int chromaLocation;
  @Int64()
  external int bestEffortTimestamp;
  @Int64()
  external int pktPos;
  @Int64()
  external int pktDuration;
  external Pointer<Void> metadata;
  @Int32()
  external int decodeErrorFlags;
  @Int32()
  external int channels;
  @Int32()
  external int pktSize;
  external Pointer<Void> hwFramesCtx;
  external Pointer<Void> opaqueRef;
  @Size()
  external int cropTop;
  @Size()
  external int cropBottom;
  @Size()
  external int cropLeft;
  @Size()
  external int cropRight;
  external Pointer<Void> privateRef;
  external AVChannelLayout chLayout;
}

typedef ReadPacketNative =
    Int32 Function(Pointer<Void> opaque, Pointer<Uint8> buffer, Int32 size);
typedef SeekNative =
    Int64 Function(Pointer<Void> opaque, Int64 offset, Int32 whence);

/// Fonctions de FFmpeg utilisées pour décoder l'audio.
final class FFmpeg {
  FFmpeg._(DynamicLibrary Function(String) find, {required this.quietLogs})
    : avutilVersion = find(
        'avutil_version',
      ).lookupFunction<Uint32 Function(), int Function()>('avutil_version'),
      avcodecVersion = find(
        'avcodec_version',
      ).lookupFunction<Uint32 Function(), int Function()>('avcodec_version'),
      avformatVersion = find(
        'avformat_version',
      ).lookupFunction<Uint32 Function(), int Function()>('avformat_version'),
      swresampleVersion = find(
        'swresample_version',
      ).lookupFunction<Uint32 Function(), int Function()>('swresample_version'),
      malloc = find('av_malloc')
          .lookupFunction<
            Pointer<Void> Function(Size),
            Pointer<Void> Function(int)
          >('av_malloc', isLeaf: true),
      freep = find('av_freep')
          .lookupFunction<
            Void Function(Pointer<Pointer<Void>>),
            void Function(Pointer<Pointer<Void>>)
          >('av_freep', isLeaf: true),
      logSetLevel = find('av_log_set_level')
          .lookupFunction<Void Function(Int32), void Function(int)>(
            'av_log_set_level',
            isLeaf: true,
          ),
      frameAlloc = find('av_frame_alloc')
          .lookupFunction<
            Pointer<AVFrame> Function(),
            Pointer<AVFrame> Function()
          >('av_frame_alloc', isLeaf: true),
      frameFree = find('av_frame_free')
          .lookupFunction<
            Void Function(Pointer<Pointer<AVFrame>>),
            void Function(Pointer<Pointer<AVFrame>>)
          >('av_frame_free', isLeaf: true),
      channelLayoutDefault = find('av_channel_layout_default')
          .lookupFunction<
            Void Function(Pointer<AVChannelLayout>, Int32),
            void Function(Pointer<AVChannelLayout>, int)
          >('av_channel_layout_default', isLeaf: true),
      channelLayoutUninit = find('av_channel_layout_uninit')
          .lookupFunction<
            Void Function(Pointer<AVChannelLayout>),
            void Function(Pointer<AVChannelLayout>)
          >('av_channel_layout_uninit', isLeaf: true),
      dictSet = find('av_dict_set')
          .lookupFunction<
            Int32 Function(
              Pointer<Pointer<Void>>,
              Pointer<Uint8>,
              Pointer<Uint8>,
              Int32,
            ),
            int Function(
              Pointer<Pointer<Void>>,
              Pointer<Uint8>,
              Pointer<Uint8>,
              int,
            )
          >('av_dict_set', isLeaf: true),
      dictFree = find('av_dict_free')
          .lookupFunction<
            Void Function(Pointer<Pointer<Void>>),
            void Function(Pointer<Pointer<Void>>)
          >('av_dict_free', isLeaf: true),
      findDecoder = find('avcodec_find_decoder')
          .lookupFunction<
            Pointer<Void> Function(Int32),
            Pointer<Void> Function(int)
          >('avcodec_find_decoder', isLeaf: true),
      codecAlloc = find('avcodec_alloc_context3')
          .lookupFunction<
            Pointer<Void> Function(Pointer<Void>),
            Pointer<Void> Function(Pointer<Void>)
          >('avcodec_alloc_context3', isLeaf: true),
      parametersToContext = find('avcodec_parameters_to_context')
          .lookupFunction<
            Int32 Function(Pointer<Void>, Pointer<AVCodecParameters>),
            int Function(Pointer<Void>, Pointer<AVCodecParameters>)
          >('avcodec_parameters_to_context', isLeaf: true),
      codecOpen = find('avcodec_open2')
          .lookupFunction<
            Int32 Function(Pointer<Void>, Pointer<Void>, Pointer<Void>),
            int Function(Pointer<Void>, Pointer<Void>, Pointer<Void>)
          >('avcodec_open2', isLeaf: true),
      sendPacket = find('avcodec_send_packet')
          .lookupFunction<
            Int32 Function(Pointer<Void>, Pointer<AVPacket>),
            int Function(Pointer<Void>, Pointer<AVPacket>)
          >('avcodec_send_packet', isLeaf: true),
      receiveFrame = find('avcodec_receive_frame')
          .lookupFunction<
            Int32 Function(Pointer<Void>, Pointer<AVFrame>),
            int Function(Pointer<Void>, Pointer<AVFrame>)
          >('avcodec_receive_frame', isLeaf: true),
      codecFree = find('avcodec_free_context')
          .lookupFunction<
            Void Function(Pointer<Pointer<Void>>),
            void Function(Pointer<Pointer<Void>>)
          >('avcodec_free_context', isLeaf: true),
      packetAlloc = find('av_packet_alloc')
          .lookupFunction<
            Pointer<AVPacket> Function(),
            Pointer<AVPacket> Function()
          >('av_packet_alloc', isLeaf: true),
      packetFree = find('av_packet_free')
          .lookupFunction<
            Void Function(Pointer<Pointer<AVPacket>>),
            void Function(Pointer<Pointer<AVPacket>>)
          >('av_packet_free', isLeaf: true),
      packetUnref = find('av_packet_unref')
          .lookupFunction<
            Void Function(Pointer<AVPacket>),
            void Function(Pointer<AVPacket>)
          >('av_packet_unref', isLeaf: true),
      formatAlloc = find('avformat_alloc_context')
          .lookupFunction<
            Pointer<AVFormatContext> Function(),
            Pointer<AVFormatContext> Function()
          >('avformat_alloc_context', isLeaf: true),
      openInput = find('avformat_open_input')
          .lookupFunction<
            Int32 Function(
              Pointer<Pointer<AVFormatContext>>,
              Pointer<Uint8>,
              Pointer<Void>,
              Pointer<Pointer<Void>>,
            ),
            int Function(
              Pointer<Pointer<AVFormatContext>>,
              Pointer<Uint8>,
              Pointer<Void>,
              Pointer<Pointer<Void>>,
            )
          >('avformat_open_input'),
      closeInput = find('avformat_close_input')
          .lookupFunction<
            Void Function(Pointer<Pointer<AVFormatContext>>),
            void Function(Pointer<Pointer<AVFormatContext>>)
          >('avformat_close_input'),
      findStreamInfo = find('avformat_find_stream_info')
          .lookupFunction<
            Int32 Function(Pointer<AVFormatContext>, Pointer<Void>),
            int Function(Pointer<AVFormatContext>, Pointer<Void>)
          >('avformat_find_stream_info'),
      readFrame = find('av_read_frame')
          .lookupFunction<
            Int32 Function(Pointer<AVFormatContext>, Pointer<AVPacket>),
            int Function(Pointer<AVFormatContext>, Pointer<AVPacket>)
          >('av_read_frame'),
      seekFrame = find('av_seek_frame')
          .lookupFunction<
            Int32 Function(Pointer<AVFormatContext>, Int32, Int64, Int32),
            int Function(Pointer<AVFormatContext>, int, int, int)
          >('av_seek_frame'),
      findInputFormat = find('av_find_input_format')
          .lookupFunction<
            Pointer<Void> Function(Pointer<Uint8>),
            Pointer<Void> Function(Pointer<Uint8>)
          >('av_find_input_format', isLeaf: true),
      ioAlloc = find('avio_alloc_context')
          .lookupFunction<
            Pointer<Void> Function(
              Pointer<Uint8>,
              Int32,
              Int32,
              Pointer<Void>,
              Pointer<NativeFunction<ReadPacketNative>>,
              Pointer<Void>,
              Pointer<NativeFunction<SeekNative>>,
            ),
            Pointer<Void> Function(
              Pointer<Uint8>,
              int,
              int,
              Pointer<Void>,
              Pointer<NativeFunction<ReadPacketNative>>,
              Pointer<Void>,
              Pointer<NativeFunction<SeekNative>>,
            )
          >('avio_alloc_context', isLeaf: true),
      ioFree = find('avio_context_free')
          .lookupFunction<
            Void Function(Pointer<Pointer<Void>>),
            void Function(Pointer<Pointer<Void>>)
          >('avio_context_free', isLeaf: true),
      indexEntriesCount = find('avformat_index_get_entries_count')
          .lookupFunction<
            Int32 Function(Pointer<AVStream>),
            int Function(Pointer<AVStream>)
          >('avformat_index_get_entries_count', isLeaf: true),
      indexEntry = find('avformat_index_get_entry')
          .lookupFunction<
            Pointer<AVIndexEntry> Function(Pointer<AVStream>, Int32),
            Pointer<AVIndexEntry> Function(Pointer<AVStream>, int)
          >('avformat_index_get_entry', isLeaf: true),
      resamplerSetup = find('swr_alloc_set_opts2')
          .lookupFunction<
            Int32 Function(
              Pointer<Pointer<Void>>,
              Pointer<AVChannelLayout>,
              Int32,
              Int32,
              Pointer<AVChannelLayout>,
              Int32,
              Int32,
              Int32,
              Pointer<Void>,
            ),
            int Function(
              Pointer<Pointer<Void>>,
              Pointer<AVChannelLayout>,
              int,
              int,
              Pointer<AVChannelLayout>,
              int,
              int,
              int,
              Pointer<Void>,
            )
          >('swr_alloc_set_opts2', isLeaf: true),
      resamplerInit = find('swr_init')
          .lookupFunction<
            Int32 Function(Pointer<Void>),
            int Function(Pointer<Void>)
          >('swr_init', isLeaf: true),
      resamplerOutSamples = find('swr_get_out_samples')
          .lookupFunction<
            Int32 Function(Pointer<Void>, Int32),
            int Function(Pointer<Void>, int)
          >('swr_get_out_samples', isLeaf: true),
      resample = find('swr_convert')
          .lookupFunction<
            Int32 Function(
              Pointer<Void>,
              Pointer<Pointer<Uint8>>,
              Int32,
              Pointer<Pointer<Uint8>>,
              Int32,
            ),
            int Function(
              Pointer<Void>,
              Pointer<Pointer<Uint8>>,
              int,
              Pointer<Pointer<Uint8>>,
              int,
            )
          >('swr_convert', isLeaf: true),
      resamplerFree = find('swr_free')
          .lookupFunction<
            Void Function(Pointer<Pointer<Void>>),
            void Function(Pointer<Pointer<Void>>)
          >('swr_free', isLeaf: true),
      _codecName = _optional(
        find,
        'avcodec_get_name',
        (library) =>
            library.lookupFunction<
              Pointer<Utf8> Function(Int32),
              Pointer<Utf8> Function(int)
            >('avcodec_get_name', isLeaf: true),
      ),
      _sampleFormatName = _optional(
        find,
        'av_get_sample_fmt_name',
        (library) =>
            library.lookupFunction<
              Pointer<Utf8> Function(Int32),
              Pointer<Utf8> Function(int)
            >('av_get_sample_fmt_name', isLeaf: true),
      );

  /// Fonction qui ne sert qu'au journal : son absence n'empêche pas
  /// d'écouter.
  static T? _optional<T>(
    DynamicLibrary Function(String) find,
    String symbol,
    T Function(DynamicLibrary library) lookup,
  ) {
    try {
      final library = find(symbol);
      return library.providesSymbol(symbol) ? lookup(library) : null;
    } on Object {
      return null;
    }
  }

  /// Charge FFmpeg, ou retourne `null` s'il manque ou n'est pas en 6.0 :
  /// [onProblem] reçoit alors la raison, pour le journal de diagnostic.
  ///
  /// [directory] désigne le dossier des DLL de Windows, ce qui sert aux tests ;
  /// sinon elles sont cherchées à côté de l'application.
  static FFmpeg? load({
    String? directory,
    void Function(String problem)? onProblem,
  }) {
    try {
      final FFmpeg ffmpeg;
      if (Platform.isAndroid) {
        final mpv = DynamicLibrary.open('libmpv.so');
        ffmpeg = FFmpeg._((_) => mpv, quietLogs: false);
      } else if (Platform.isWindows) {
        String path(String name) => directory == null
            ? name
            : '$directory${Platform.pathSeparator}$name';
        // Dans l'ordre des dépendances : chacune trouve ainsi les précédentes.
        final libraries = [
          for (final name in _windowsLibraries) DynamicLibrary.open(path(name)),
        ];
        ffmpeg = FFmpeg._(
          (symbol) =>
              libraries.firstWhere((library) => library.providesSymbol(symbol)),
          quietLogs: true,
        );
      } else {
        onProblem?.call('système sans FFmpeg');
        return null;
      }
      if (!ffmpeg._expectedVersions) {
        onProblem?.call('versions inattendues : ${ffmpeg.versions}');
        return null;
      }
      // Celui de libmpv reste réglé par libmpv.
      if (ffmpeg.quietLogs) ffmpeg.logSetLevel(AV.logQuiet);
      return ffmpeg;
    } on ArgumentError catch (error) {
      onProblem?.call(
        'bibliothèque ou fonction introuvable : ${error.message}',
      );
      return null;
    } on StateError catch (error) {
      onProblem?.call('fonction introuvable : ${error.message}');
      return null;
    }
  }

  /// Versions des bibliothèques, pour le journal.
  String get versions {
    String of(int version) =>
        '${version >> 16}.${version >> 8 & 0xFF}.${version & 0xFF}';
    return 'avutil ${of(avutilVersion())}, avcodec ${of(avcodecVersion())}, '
        'avformat ${of(avformatVersion())}, '
        'swresample ${of(swresampleVersion())}';
  }

  /// Nom d'un codec, ou son numéro si libmpv n'exporte pas la fonction.
  String codecName(int id) => _name(_codecName, id) ?? 'codec $id';

  /// Nom d'un format d'échantillons, ou son numéro.
  String sampleFormatName(int format) =>
      _name(_sampleFormatName, format) ?? 'format $format';

  static String? _name(Pointer<Utf8> Function(int)? function, int value) {
    if (function == null) return null;
    final name = function(value);
    return name == nullptr ? null : name.toDartString();
  }

  static const List<String> _windowsLibraries = [
    'avutil-58.dll',
    'swresample-4.dll',
    'avcodec-60.dll',
    'avformat-60.dll',
  ];

  bool get _expectedVersions =>
      avutilVersion() >> 16 == 58 &&
      avcodecVersion() >> 16 == 60 &&
      avformatVersion() >> 16 == 60 &&
      swresampleVersion() >> 16 == 4;

  /// Vrai pour le FFmpeg livré avec l'application, dont les messages sont tus.
  final bool quietLogs;

  final int Function() avutilVersion;
  final int Function() avcodecVersion;
  final int Function() avformatVersion;
  final int Function() swresampleVersion;
  final Pointer<Void> Function(int) malloc;
  final void Function(Pointer<Pointer<Void>>) freep;
  final void Function(int) logSetLevel;
  final Pointer<AVFrame> Function() frameAlloc;
  final void Function(Pointer<Pointer<AVFrame>>) frameFree;
  final void Function(Pointer<AVChannelLayout>, int) channelLayoutDefault;
  final void Function(Pointer<AVChannelLayout>) channelLayoutUninit;
  final int Function(
    Pointer<Pointer<Void>>,
    Pointer<Uint8>,
    Pointer<Uint8>,
    int,
  )
  dictSet;
  final void Function(Pointer<Pointer<Void>>) dictFree;
  final Pointer<Void> Function(int) findDecoder;
  final Pointer<Void> Function(Pointer<Void>) codecAlloc;
  final int Function(Pointer<Void>, Pointer<AVCodecParameters>)
  parametersToContext;
  final int Function(Pointer<Void>, Pointer<Void>, Pointer<Void>) codecOpen;
  final int Function(Pointer<Void>, Pointer<AVPacket>) sendPacket;
  final int Function(Pointer<Void>, Pointer<AVFrame>) receiveFrame;
  final void Function(Pointer<Pointer<Void>>) codecFree;
  final Pointer<AVPacket> Function() packetAlloc;
  final void Function(Pointer<Pointer<AVPacket>>) packetFree;
  final void Function(Pointer<AVPacket>) packetUnref;
  final Pointer<AVFormatContext> Function() formatAlloc;
  final int Function(
    Pointer<Pointer<AVFormatContext>>,
    Pointer<Uint8>,
    Pointer<Void>,
    Pointer<Pointer<Void>>,
  )
  openInput;
  final void Function(Pointer<Pointer<AVFormatContext>>) closeInput;
  final int Function(Pointer<AVFormatContext>, Pointer<Void>) findStreamInfo;
  final int Function(Pointer<AVFormatContext>, Pointer<AVPacket>) readFrame;
  final int Function(Pointer<AVFormatContext>, int, int, int) seekFrame;
  final Pointer<Void> Function(Pointer<Uint8>) findInputFormat;
  final Pointer<Void> Function(
    Pointer<Uint8>,
    int,
    int,
    Pointer<Void>,
    Pointer<NativeFunction<ReadPacketNative>>,
    Pointer<Void>,
    Pointer<NativeFunction<SeekNative>>,
  )
  ioAlloc;
  final void Function(Pointer<Pointer<Void>>) ioFree;
  final int Function(Pointer<AVStream>) indexEntriesCount;
  final Pointer<AVIndexEntry> Function(Pointer<AVStream>, int) indexEntry;
  final int Function(
    Pointer<Pointer<Void>>,
    Pointer<AVChannelLayout>,
    int,
    int,
    Pointer<AVChannelLayout>,
    int,
    int,
    int,
    Pointer<Void>,
  )
  resamplerSetup;
  final int Function(Pointer<Void>) resamplerInit;
  final int Function(Pointer<Void>, int) resamplerOutSamples;
  final int Function(
    Pointer<Void>,
    Pointer<Pointer<Uint8>>,
    int,
    Pointer<Pointer<Uint8>>,
    int,
  )
  resample;
  final void Function(Pointer<Pointer<Void>>) resamplerFree;
  final Pointer<Utf8> Function(int)? _codecName;
  final Pointer<Utf8> Function(int)? _sampleFormatName;
}
