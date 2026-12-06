import 'dart:async';
import 'dart:ffi';
import 'dart:math';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:iptv_domain/iptv_domain.dart';

import 'ffmpeg.dart';
import 'file_ends.dart';

/// Octets d'un fichier que le relais connaît encore.
abstract interface class KnownBytes {
  /// Taille du fichier.
  int get size;

  /// Copie les octets connus à partir de [position], et retourne leur nombre :
  /// 0 s'ils ne sont pas connus.
  int copy(int position, Uint8List into);
}

/// Écoute le son d'une partie d'un fichier relayé, entre les positions
/// [from] et [to], et en retourne les passages parlés.
///
/// Le travail est découpé en tranches de quelques millisecondes : il tourne
/// dans l'isolate du relais, qui doit continuer à servir le lecteur.
/// [cancelled] l'interrompt entre deux tranches.
///
/// [startSeconds] est l'origine du temps du lecteur dans le fichier, et
/// [streamIndex] la piste audio qu'il joue, si elle est connue.
Future<SpeechListening> listenToExcerpt(
  FFmpeg ffmpeg, {
  required MediaLayout layout,
  required Uint8List head,
  required KnownBytes bytes,
  required int from,
  required int to,
  double startSeconds = 0,
  int? streamIndex,
  Duration maxHeard = const Duration(minutes: 3),
  bool Function()? cancelled,
}) async {
  final _Source source;
  switch (layout) {
    case MediaLayout.matroska:
      final prefix = matroskaPrefix(head);
      if (prefix == null) {
        return SpeechListening.failed(
          SpeechFailure.unsupported,
          details:
              'MKV : en-tête incomplet dans les ${mebibytes(head.length)} '
              'gardés du début',
        );
      }
      final cluster = findMatroskaCluster(bytes, from, to);
      if (cluster == null) {
        return SpeechListening.failed(
          SpeechFailure.notBuffered,
          details:
              'MKV : aucune grappe entre ${mebibytes(from)} '
              'et ${mebibytes(to)}',
        );
      }
      source = _Sequence(prefix, bytes, cluster, to);
    case MediaLayout.mpegts:
      final sync = findTransportSync(bytes, from, to);
      if (sync == null) {
        return SpeechListening.failed(
          SpeechFailure.notBuffered,
          details:
              'MPEG-TS : aucun paquet entre ${mebibytes(from)} '
              'et ${mebibytes(to)}',
        );
      }
      source = _Sequence(Uint8List(0), bytes, sync, to);
    case MediaLayout.mp4:
      source = _WholeFile(bytes);
  }
  final listener = _Listener(
    ffmpeg,
    source,
    layout: layout,
    from: from,
    startSeconds: startSeconds,
    streamIndex: streamIndex,
    maxFrames: maxHeard.inMilliseconds ~/ speechFrame.inMilliseconds,
    cancelled: cancelled ?? () => false,
  );
  try {
    return await listener.run();
  } finally {
    listener.close();
  }
}

/// Taille en Mio, pour le journal.
String mebibytes(int bytes) => '${(bytes / (1 << 20)).toStringAsFixed(1)} Mio';

/// Début d'un MKV réduit à ce que le décodeur doit savoir : l'en-tête EBML,
/// puis un segment de taille inconnue avec ses informations et ses pistes.
/// Des grappes prises au milieu du fichier peuvent ainsi le suivre.
///
/// `null` si ces éléments ne sont pas entiers dans [head].
Uint8List? matroskaPrefix(Uint8List head) {
  final ebml = _element(head, 0);
  if (ebml == null || ebml.id != _ebmlId) return null;
  final segment = _element(head, ebml.end);
  if (segment == null || segment.id != _segmentId) return null;
  Uint8List? info;
  Uint8List? tracks;
  var offset = segment.dataStart;
  while (info == null || tracks == null) {
    final child = _element(head, offset);
    if (child == null || child.id == _clusterId || child.size == null) break;
    final end = child.end;
    if (end > head.length) break;
    switch (child.id) {
      case _infoId:
        info = Uint8List.sublistView(head, offset, end);
      case _tracksId:
        tracks = Uint8List.sublistView(head, offset, end);
    }
    offset = end;
  }
  if (info == null || tracks == null) return null;
  return (BytesBuilder(copy: false)
        ..add(Uint8List.sublistView(head, 0, ebml.end))
        ..add(const [0x18, 0x53, 0x80, 0x67])
        ..add(const [0x01, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF])
        ..add(info)
        ..add(tracks))
      .takeBytes();
}

/// Position de la première grappe MKV entre [from] et [to].
int? findMatroskaCluster(KnownBytes bytes, int from, int to) => _scan(
  bytes,
  from,
  to,
  overlap: 12,
  match: (buffer, i) {
    if (buffer[i] != 0x1F ||
        buffer[i + 1] != 0x43 ||
        buffer[i + 2] != 0xB6 ||
        buffer[i + 3] != 0x75) {
      return false;
    }
    final length = _vintLength(buffer[i + 4]);
    if (length == 0) return false;
    // Une grappe commence par son horodatage, parfois après une somme de
    // contrôle ou sa position.
    final first = buffer[i + 4 + length];
    return first == 0xE7 || first == 0xBF || first == 0xA7 || first == 0xAB;
  },
);

/// Position du premier paquet MPEG-TS entre [from] et [to].
int? findTransportSync(KnownBytes bytes, int from, int to) => _scan(
  bytes,
  from,
  to,
  overlap: 188 * 3 + 1,
  match: (buffer, i) =>
      buffer[i] == 0x47 &&
      buffer[i + 188] == 0x47 &&
      buffer[i + 376] == 0x47 &&
      buffer[i + 564] == 0x47,
);

/// Une recherche ne parcourt pas plus : au-delà, le flux n'est pas celui
/// attendu.
const int _scanLimit = 16 << 20;

int? _scan(
  KnownBytes bytes,
  int from,
  int to, {
  required int overlap,
  required bool Function(Uint8List buffer, int index) match,
}) {
  final buffer = Uint8List(_scanChunk + overlap);
  final limit = min(to, from + _scanLimit);
  var position = from;
  while (position < limit) {
    final count = _fill(bytes, position, buffer);
    if (count <= overlap) return null;
    for (var i = 0; i < count - overlap; i++) {
      if (match(buffer, i)) return position + i;
    }
    position += count - overlap;
  }
  return null;
}

const int _scanChunk = 64 << 10;

/// Remplit [buffer] autant que possible : la copie peut s'arrêter à la
/// frontière entre deux parties connues.
int _fill(KnownBytes bytes, int position, Uint8List buffer) {
  var count = 0;
  while (count < buffer.length) {
    final copied = bytes.copy(
      position + count,
      Uint8List.sublistView(buffer, count),
    );
    if (copied <= 0) break;
    count += copied;
  }
  return count;
}

const int _ebmlId = 0x1A45DFA3;
const int _segmentId = 0x18538067;
const int _infoId = 0x1549A966;
const int _tracksId = 0x1654AE6B;
const int _clusterId = 0x1F43B675;

typedef _Element = ({int id, int dataStart, int? size, int end});

/// Élément EBML commençant à [offset], ou `null` s'il est tronqué.
_Element? _element(Uint8List bytes, int offset) {
  if (offset >= bytes.length) return null;
  final idLength = _vintLength(bytes[offset]);
  if (idLength == 0 || idLength > 4 || offset + idLength >= bytes.length) {
    return null;
  }
  var id = 0;
  for (var i = 0; i < idLength; i++) {
    id = id << 8 | bytes[offset + i];
  }
  final sizeAt = offset + idLength;
  final sizeLength = _vintLength(bytes[sizeAt]);
  if (sizeLength == 0 || sizeAt + sizeLength > bytes.length) return null;
  var size = bytes[sizeAt] & (0xFF >> sizeLength);
  var unknown = size == (0xFF >> sizeLength);
  for (var i = 1; i < sizeLength; i++) {
    final byte = bytes[sizeAt + i];
    size = size << 8 | byte;
    unknown = unknown && byte == 0xFF;
  }
  final dataStart = sizeAt + sizeLength;
  return (
    id: id,
    dataStart: dataStart,
    size: unknown ? null : size,
    end: unknown ? bytes.length : dataStart + size,
  );
}

/// Longueur d'un entier EBML, d'après son premier octet ; 0 si invalide.
int _vintLength(int first) {
  for (var length = 1; length <= 8; length++) {
    if (first & (0x100 >> length) != 0) return length;
  }
  return 0;
}

/// Ce que FFmpeg lit.
sealed class _Source {
  int read(Uint8List into);
}

/// Un début construit, suivi d'octets lus d'affilée : le décodeur ne peut pas
/// s'y déplacer.
final class _Sequence implements _Source {
  _Sequence(this._prefix, this._bytes, this._start, this._end);

  final Uint8List _prefix;
  final KnownBytes _bytes;
  final int _start;
  final int _end;
  int _position = 0;

  @override
  int read(Uint8List into) {
    final int count;
    if (_position < _prefix.length) {
      count = min(into.length, _prefix.length - _position);
      into.setRange(0, count, _prefix, _position);
    } else {
      final at = _start + _position - _prefix.length;
      final room = min(into.length, _end - at);
      if (room <= 0) return 0;
      count = _bytes.copy(at, Uint8List.sublistView(into, 0, room));
    }
    _position += count;
    return count;
  }
}

/// Le fichier entier, aux positions réelles : un MP4 désigne ses
/// échantillons par leur position.
final class _WholeFile implements _Source {
  _WholeFile(this._bytes);

  final KnownBytes _bytes;
  int _position = 0;

  int get size => _bytes.size;

  @override
  int read(Uint8List into) {
    final count = _bytes.copy(_position, into);
    _position += count;
    return count;
  }

  int seek(int offset, int whence) {
    if (whence & AV.seekSize != 0) return _bytes.size;
    final target = switch (whence & 3) {
      0 => offset,
      1 => _position + offset,
      2 => _bytes.size + offset,
      _ => -1,
    };
    if (target < 0) return AV.inputOutput;
    _position = target;
    return target;
  }
}

/// Fréquence du son analysé.
const int _rate = voiceSampleRate;

/// Taille du tampon de lecture de FFmpeg.
const int _ioBuffer = 32 << 10;

/// Durée d'une tranche de travail avant de rendre la main.
const Duration _slice = Duration(milliseconds: 8);

/// Écart toléré entre l'horodatage d'un bloc de son et la durée déjà
/// décodée : au-delà, l'extrait a un trou.
const double _gapTolerance = 0.25;

final class _Listener {
  _Listener(
    this._ffmpeg,
    this._source, {
    required this.layout,
    required this.from,
    required this.startSeconds,
    required this.streamIndex,
    required this.maxFrames,
    required this.cancelled,
  });

  final FFmpeg _ffmpeg;
  final _Source _source;
  final MediaLayout layout;
  final int from;
  final double startSeconds;
  final int? streamIndex;
  final int maxFrames;
  final bool Function() cancelled;

  final Arena _arena = Arena();
  NativeCallable<ReadPacketNative>? _reader;
  NativeCallable<SeekNative>? _seeker;
  Pointer<Void> _io = nullptr;
  Pointer<AVFormatContext> _format = nullptr;
  Pointer<Void> _codec = nullptr;
  Pointer<Void> _resampler = nullptr;
  Pointer<AVPacket> _packet = nullptr;
  Pointer<AVFrame> _frame = nullptr;
  Pointer<Int16> _output = nullptr;
  int _outputCapacity = 0;

  final VoiceDetector _detector = VoiceDetector();
  final Int16List _pending = Int16List(voiceFrameSamples);
  int _pendingLength = 0;
  final BytesBuilder _frames = BytesBuilder(copy: false);
  final Uint8List _frameBuffer = Uint8List(4096);
  int _frameBufferLength = 0;

  double? _firstSeconds;
  int _inputSamples = 0;
  ({int format, int rate, int channels, int mask})? _input;

  /// Pour le journal : pistes audio vues, paquets lus, raison de l'arrêt.
  final List<String> _streams = [];
  int _packets = 0;
  int _audioPackets = 0;
  int _refused = 0;
  String? _stop;
  final Stopwatch _watch = Stopwatch();

  int get _heardFrames => _frames.length + _frameBufferLength;

  Future<SpeechListening> run() async {
    _watch.start();
    final failure = _open();
    if (failure != null) {
      return SpeechListening.failed(failure, details: _details());
    }
    final audio = _chooseAudio();
    if (audio == null) {
      _stop ??= 'aucune piste audio décodable';
      return SpeechListening.failed(
        SpeechFailure.undecodable,
        details: _details(),
      );
    }
    final stream = _format.ref.streams[audio];
    if (layout == MediaLayout.mp4 && !_seekToExcerpt(stream, audio)) {
      _stop = "extrait introuvable dans l'index MP4";
      return SpeechListening.failed(
        SpeechFailure.notBuffered,
        details: _details(),
      );
    }
    final timeBase = stream.ref.timeBase;
    final secondsPerTick = timeBase.den == 0
        ? 0.0
        : timeBase.num / timeBase.den;

    final slice = Stopwatch()..start();
    _packet = _ffmpeg.packetAlloc();
    _frame = _ffmpeg.frameAlloc();
    var decoding = true;
    while (decoding && _heardFrames < maxFrames) {
      final read = _ffmpeg.readFrame(_format, _packet);
      if (read < 0) {
        _stop = read == AV.endOfFile
            ? 'fin des octets en mémoire'
            : 'lecture du conteneur interrompue (code $read)';
        break;
      }
      _packets++;
      if (_packet.ref.streamIndex == audio) {
        _audioPackets++;
        if (_ffmpeg.sendPacket(_codec, _packet) >= 0) {
          while (decoding && _ffmpeg.receiveFrame(_codec, _frame) >= 0) {
            decoding = _take(_frame.ref, secondsPerTick);
          }
        } else {
          _refused++;
        }
      }
      _ffmpeg.packetUnref(_packet);
      if (slice.elapsed >= _slice) {
        await Future<void>.delayed(Duration.zero);
        if (cancelled()) {
          _stop = 'film changé';
          break;
        }
        slice.reset();
      }
    }
    _stop ??= 'durée voulue atteinte';

    _flushFrames();
    final first = _firstSeconds;
    var frames = _frames.takeBytes();
    if (frames.length > maxFrames) {
      frames = Uint8List.sublistView(frames, 0, maxFrames);
    }
    if (first == null || frames.isEmpty) {
      return SpeechListening.failed(
        SpeechFailure.notBuffered,
        details: _details(),
      );
    }
    final start = Duration(
      microseconds: ((first - startSeconds) * 1e6).round(),
    );
    return SpeechListening.heard(
      SpeechTrack(start: start, frames: frames),
      details: _details(),
    );
  }

  /// Ce que l'écoute a relevé, pour le journal de diagnostic.
  String _details() {
    final input = _input;
    final decoded = input == null ? 0.0 : _inputSamples / input.rate;
    return [
      'conteneur ${layout.name}',
      if (_streams.isNotEmpty) 'pistes audio ${_streams.join(', ')}',
      if (input != null)
        'son ${input.rate} Hz, ${input.channels} canaux, '
            '${_ffmpeg.sampleFormatName(input.format)}',
      '$_packets paquets lus dont $_audioPackets audio'
          '${_refused == 0 ? '' : ' ($_refused refusés par le décodeur)'}',
      'décodé ${decoded.toStringAsFixed(1)} s',
      'arrêt : ${_stop ?? '?'}',
      'en ${_watch.elapsedMilliseconds} ms',
    ].join(', ');
  }

  /// Ouvre le fichier et son décodage, ou retourne la raison de l'échec.
  SpeechFailure? _open() {
    final ffmpeg = _ffmpeg;
    final source = _source;
    _reader = NativeCallable<ReadPacketNative>.isolateLocal((
      Pointer<Void> _,
      Pointer<Uint8> buffer,
      int size,
    ) {
      final count = source.read(buffer.asTypedList(size));
      return count > 0 ? count : AV.endOfFile;
    }, exceptionalReturn: AV.inputOutput);
    if (source is _WholeFile) {
      _seeker = NativeCallable<SeekNative>.isolateLocal(
        (Pointer<Void> _, int offset, int whence) =>
            source.seek(offset, whence),
        exceptionalReturn: AV.inputOutput,
      );
    }

    final buffer = ffmpeg.malloc(_ioBuffer).cast<Uint8>();
    if (buffer == nullptr) {
      _stop = 'mémoire refusée par FFmpeg';
      return SpeechFailure.undecodable;
    }
    _io = ffmpeg.ioAlloc(
      buffer,
      _ioBuffer,
      0,
      nullptr,
      _reader!.nativeFunction,
      nullptr,
      _seeker?.nativeFunction ?? nullptr,
    );
    if (_io == nullptr) {
      ffmpeg.freep(_arena<Pointer<Void>>()..value = buffer.cast());
      _stop = 'mémoire refusée par FFmpeg';
      return SpeechFailure.undecodable;
    }

    final format = ffmpeg.findInputFormat(
      _text(switch (layout) {
        MediaLayout.matroska => 'matroska',
        MediaLayout.mp4 => 'mov',
        MediaLayout.mpegts => 'mpegts',
      }),
    );
    final context = ffmpeg.formatAlloc();
    if (format == nullptr || context == nullptr) {
      _stop = format == nullptr
          ? 'format ${layout.name} absent de FFmpeg'
          : 'mémoire refusée par FFmpeg';
      return SpeechFailure.undecodable;
    }
    context.ref.pb = _io;
    final options = _arena<Pointer<Void>>()..value = nullptr;
    ffmpeg
      ..dictSet(options, _text('probesize'), _text('1000000'), 0)
      ..dictSet(options, _text('analyzeduration'), _text('1000000'), 0);
    final holder = _arena<Pointer<AVFormatContext>>()..value = context;
    final opened = ffmpeg.openInput(holder, _text(''), format, options);
    ffmpeg.dictFree(options);
    // En cas d'échec, FFmpeg a déjà libéré le contexte.
    if (opened < 0) {
      _stop = 'ouverture du conteneur refusée (code $opened)';
      return SpeechFailure.notBuffered;
    }
    _format = holder.value;
    // Les pistes d'un MPEG-TS ne se déclarent qu'au fil des paquets.
    if (layout == MediaLayout.mpegts) {
      final found = ffmpeg.findStreamInfo(_format, nullptr);
      if (found < 0) {
        _stop = 'pistes du MPEG-TS introuvables (code $found)';
        return SpeechFailure.notBuffered;
      }
    }
    return null;
  }

  /// Ouvre le décodeur de la piste jouée, ou de la première piste audio
  /// décodable ; les autres pistes sont ignorées par le démultiplexeur.
  int? _chooseAudio() {
    final ffmpeg = _ffmpeg;
    final count = _format.ref.nbStreams;
    final streams = _format.ref.streams;
    bool isAudio(int index) =>
        streams[index].ref.codecpar.ref.codecType == AV.mediaTypeAudio;
    final candidates = [
      if (streamIndex case final int wanted
          when wanted >= 0 && wanted < count && isAudio(wanted))
        wanted,
      for (var i = 0; i < count; i++)
        if (isAudio(i) && i != streamIndex) i,
    ];
    if (candidates.isEmpty) {
      _stop = 'aucune piste audio parmi les $count pistes du conteneur';
    }
    for (final index in candidates) {
      final parameters = streams[index].ref.codecpar;
      final name = 'n°$index ${ffmpeg.codecName(parameters.ref.codecId)}';
      final decoder = ffmpeg.findDecoder(parameters.ref.codecId);
      if (decoder == nullptr) {
        _streams.add('$name (décodeur absent)');
        continue;
      }
      final codec = ffmpeg.codecAlloc(decoder);
      if (codec == nullptr) {
        _streams.add('$name (mémoire refusée)');
        continue;
      }
      final copied = ffmpeg.parametersToContext(codec, parameters);
      final opened = copied < 0
          ? copied
          : ffmpeg.codecOpen(codec, decoder, nullptr);
      if (opened >= 0) {
        _streams.add('$name (écoutée)');
        _codec = codec;
        for (var i = 0; i < count; i++) {
          if (i != index) streams[i].ref.discard = AV.discardAll;
        }
        return index;
      }
      _streams.add('$name (décodeur refusé, code $opened)');
      ffmpeg.codecFree(_arena<Pointer<Void>>()..value = codec);
    }
    return null;
  }

  /// Place la lecture d'un MP4 sur le premier échantillon de la piste qui
  /// se trouve dans la partie voulue.
  bool _seekToExcerpt(Pointer<AVStream> stream, int index) {
    final ffmpeg = _ffmpeg;
    final count = ffmpeg.indexEntriesCount(stream);
    for (var i = 0; i < count; i++) {
      final entry = ffmpeg.indexEntry(stream, i);
      if (entry == nullptr || entry.ref.pos < from) continue;
      return ffmpeg.seekFrame(
            _format,
            index,
            entry.ref.timestamp,
            AV.seekBackward,
          ) >=
          0;
    }
    return false;
  }

  /// Ajoute un bloc décodé, et retourne faux si l'extrait s'arrête là.
  bool _take(AVFrame frame, double secondsPerTick) {
    final samples = frame.nbSamples;
    final rate = frame.sampleRate;
    final layout = frame.chLayout;
    final channels = layout.nbChannels;
    // Garde-fou : un FFmpeg d'une autre version aurait d'autres champs.
    if (samples <= 0 ||
        samples > 1 << 20 ||
        rate < 1000 ||
        rate > 400000 ||
        channels <= 0 ||
        channels > 64 ||
        frame.format < 0 ||
        frame.format > 11) {
      _stop =
          'bloc de son invalide ($samples échantillons, $rate Hz, '
          '$channels canaux, format ${frame.format})';
      return false;
    }
    final stamp = frame.bestEffortTimestamp != AV.noTimestamp
        ? frame.bestEffortTimestamp
        : frame.pts;
    final seconds = stamp == AV.noTimestamp ? null : stamp * secondsPerTick;
    final first = _firstSeconds;
    if (first == null) {
      if (seconds == null) return true;
      _firstSeconds = seconds;
    } else if (seconds != null &&
        (seconds - (first + _inputSamples / rate)).abs() > _gapTolerance) {
      _stop = 'trou dans le son à ${seconds.toStringAsFixed(2)} s';
      return false;
    }

    final input = (
      format: frame.format,
      rate: rate,
      channels: channels,
      mask: layout.order == AV.channelOrderNative ? layout.mask : 0,
    );
    if (_input == null) {
      _input = input;
      if (!_openResampler(frame)) {
        _stop = 'rééchantillonneur refusé';
        return false;
      }
    } else if (_input != input) {
      _stop = "format du son changé en cours d'extrait";
      return false;
    }

    final needed = _ffmpeg.resamplerOutSamples(_resampler, samples);
    if (needed > _outputCapacity) {
      _outputCapacity = needed + 256;
      _output = _arena<Int16>(_outputCapacity);
    }
    final outputs = _arena<Pointer<Uint8>>()..value = _output.cast();
    final produced = _ffmpeg.resample(
      _resampler,
      outputs,
      _outputCapacity,
      frame.extendedData,
      samples,
    );
    if (produced < 0) {
      _stop = 'rééchantillonnage en erreur (code $produced)';
      return false;
    }
    _inputSamples += samples;
    _detect(_output.asTypedList(produced));
    return true;
  }

  bool _openResampler(AVFrame frame) {
    final ffmpeg = _ffmpeg;
    final mono = _arena<AVChannelLayout>()
      ..ref.order = AV.channelOrderNative
      ..ref.nbChannels = 1
      ..ref.mask = AV.frontCenter;
    var input = _arena<AVChannelLayout>()..ref = frame.chLayout;
    if (frame.chLayout.order == AV.channelOrderUnspecified) {
      input = _arena<AVChannelLayout>();
      ffmpeg.channelLayoutDefault(input, frame.chLayout.nbChannels);
    }
    final holder = _arena<Pointer<Void>>()..value = nullptr;
    final ready =
        ffmpeg.resamplerSetup(
              holder,
              mono,
              AV.sampleS16,
              _rate,
              input,
              frame.format,
              frame.sampleRate,
              0,
              nullptr,
            ) >=
            0 &&
        ffmpeg.resamplerInit(holder.value) >= 0;
    _resampler = holder.value;
    return ready;
  }

  /// Passe le son à 8 kHz au détecteur de voix, 10 ms à la fois.
  void _detect(Int16List samples) {
    var offset = 0;
    while (offset < samples.length) {
      final count = min(
        voiceFrameSamples - _pendingLength,
        samples.length - offset,
      );
      _pending.setRange(
        _pendingLength,
        _pendingLength + count,
        samples,
        offset,
      );
      _pendingLength += count;
      offset += count;
      if (_pendingLength == voiceFrameSamples) {
        _frameBuffer[_frameBufferLength++] = _detector.isSpeech(_pending)
            ? speechVoice
            : speechQuiet;
        _pendingLength = 0;
        if (_frameBufferLength == _frameBuffer.length) _flushFrames();
      }
    }
  }

  void _flushFrames() {
    _frames.add(
      Uint8List.fromList(_frameBuffer.sublist(0, _frameBufferLength)),
    );
    _frameBufferLength = 0;
  }

  Pointer<Uint8> _text(String value) =>
      value.toNativeUtf8(allocator: _arena).cast();

  void close() {
    final ffmpeg = _ffmpeg;
    final arena = _arena;
    if (_packet != nullptr) {
      ffmpeg.packetFree(arena<Pointer<AVPacket>>()..value = _packet);
    }
    if (_frame != nullptr) {
      ffmpeg.frameFree(arena<Pointer<AVFrame>>()..value = _frame);
    }
    if (_resampler != nullptr) {
      ffmpeg.resamplerFree(arena<Pointer<Void>>()..value = _resampler);
    }
    if (_codec != nullptr) {
      ffmpeg.codecFree(arena<Pointer<Void>>()..value = _codec);
    }
    if (_format != nullptr) {
      ffmpeg.closeInput(arena<Pointer<AVFormatContext>>()..value = _format);
    }
    if (_io != nullptr) {
      // Le tampon a pu être remplacé par FFmpeg : c'est celui du contexte
      // qu'il faut libérer.
      ffmpeg
        ..freep(_io.cast<Pointer<Void>>() + 1)
        ..ioFree(arena<Pointer<Void>>()..value = _io);
    }
    _reader?.close();
    _seeker?.close();
    arena.releaseAll();
  }
}
