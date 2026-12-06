import 'dart:math';
import 'dart:typed_data';

/// Organisation d'un fichier vidéo, vue à ses premiers octets.
enum MediaLayout { matroska, mp4, mpegts }

/// Début et fin d'un fichier relayé, gardés pour en décoder plus tard un
/// extrait du milieu : un MKV y décrit ses pistes, un MP4 y range son index.
///
/// Le lecteur lit toujours ces parties à l'ouverture : il suffit de les garder
/// au passage.
final class FileEnds {
  FileEnds({required this.limit});

  /// Octets gardés au plus, pour chaque bout.
  final int limit;

  Uint8List _head = Uint8List(0);
  int _headLength = 0;

  /// Le début est gardé jusque-là ; la limite tant que le format est inconnu.
  int? _headWanted;
  bool _decided = false;
  MediaLayout? _layout;

  /// Taille du fichier, telle qu'annoncée par le serveur.
  int _size = 0;

  /// Début de la partie finale à garder, s'il y en a une.
  int? _tailStart;
  Uint8List? _tail;

  /// Partie de la fin effectivement reçue.
  int _tailFrom = 0;
  int _tailTo = 0;

  /// Format reconnu, ou `null` s'il ne l'est pas, ou pas encore.
  MediaLayout? get layout => _layout;

  /// Premiers octets du fichier.
  Uint8List get head => Uint8List.sublistView(_head, 0, _headLength);

  /// Garde ce qui, dans [chunk] reçu à [position], fait partie des bouts.
  void offer(int position, List<int> chunk, {required int size}) {
    _size = size;
    _offerHead(position, chunk);
    _offerTail(position, chunk);
  }

  /// Copie les octets connus à partir de [position], et retourne leur nombre :
  /// 0 s'ils ne sont pas gardés.
  int copy(int position, Uint8List into) {
    if (position >= 0 && position < _headLength) {
      final count = min(into.length, _headLength - position);
      into.setRange(0, count, _head, position);
      return count;
    }
    final tail = _tail;
    final tailStart = _tailStart;
    if (tail != null &&
        tailStart != null &&
        position >= _tailFrom &&
        position < _tailTo) {
      final count = min(into.length, _tailTo - position);
      into.setRange(0, count, tail, position - tailStart);
      return count;
    }
    return 0;
  }

  void _offerHead(int position, List<int> chunk) {
    final wanted = _headWanted ?? limit;
    if (position > _headLength || _headLength >= wanted) return;
    final from = _headLength - position;
    final count = min(chunk.length - from, wanted - _headLength);
    if (count <= 0) return;
    if (_head.length < _headLength + count) {
      final grown = Uint8List(
        min(wanted, max(_headLength + count, _head.length * 2)),
      )..setRange(0, _headLength, _head);
      _head = grown;
    }
    _head.setRange(_headLength, _headLength + count, chunk, from);
    _headLength += count;
    if (!_decided) _decide();
  }

  void _offerTail(int position, List<int> chunk) {
    final start = _tailStart;
    if (start == null || position + chunk.length <= start) return;
    final tail = _tail ??= Uint8List(_size - start);
    final from = max(position, start);
    final to = min(position + chunk.length, _size);
    if (from >= to) return;
    tail.setRange(from - start, to - start, chunk, from - position);
    if (from >= _tailFrom && from <= _tailTo && _tailTo > _tailFrom) {
      _tailTo = max(_tailTo, to);
    } else {
      _tailFrom = from;
      _tailTo = to;
    }
  }

  void _decide() {
    final head = this.head;
    if (_isMatroska(head)) {
      _settle(MediaLayout.matroska, min(limit, _matroskaHead));
    } else if (_isMp4(head)) {
      _walkMp4(head);
    } else if (head.length >= _tsProbe) {
      _settle(_isTransportStream(head) ? MediaLayout.mpegts : null, 0);
    } else if (head.length >= 8 && !_couldBeTransportStream(head)) {
      _settle(null, 0);
    }
  }

  /// Parcourt les boîtes de premier niveau jusqu'à l'index, `moov`.
  void _walkMp4(Uint8List head) {
    var offset = 0;
    while (offset + 16 <= head.length) {
      final data = ByteData.sublistView(head);
      var size = data.getUint32(offset);
      final type = String.fromCharCodes(head, offset + 4, offset + 8);
      if (size == 1) size = data.getUint64(offset + 8);
      if (size == 0) size = _size - offset;
      if (size < 8) return _settle(null, 0);
      final end = offset + size;
      if (type == 'moov') {
        return end <= limit ? _settle(MediaLayout.mp4, end) : _settle(null, 0);
      }
      if (type == 'mdat') {
        // L'index suit les données : le lecteur ira le lire à la fin.
        final rest = _size - end;
        if (rest <= 0 || rest > limit) return _settle(null, 0);
        _tailStart = end;
        return _settle(MediaLayout.mp4, offset + 16);
      }
      offset = end;
    }
    if (offset >= limit) _settle(null, 0);
  }

  void _settle(MediaLayout? layout, int headWanted) {
    _decided = true;
    _layout = layout;
    _headWanted = headWanted;
    if (_headLength > headWanted) _headLength = headWanted;
    if (_head.length > headWanted) {
      _head = Uint8List.fromList(Uint8List.sublistView(_head, 0, headWanted));
    }
  }
}

/// Début de MKV gardé : ses pistes y sont décrites, souvent en quelques Ko.
const int _matroskaHead = 1 << 20;

/// Octets lus pour reconnaître un flux MPEG-TS : quatre paquets.
const int _tsProbe = 188 * 3 + 1;

bool _isMatroska(Uint8List head) =>
    head.length >= 4 &&
    head[0] == 0x1A &&
    head[1] == 0x45 &&
    head[2] == 0xDF &&
    head[3] == 0xA3;

bool _isMp4(Uint8List head) =>
    head.length >= 8 && String.fromCharCodes(head, 4, 8) == 'ftyp';

bool _couldBeTransportStream(Uint8List head) => head[0] == 0x47;

bool _isTransportStream(Uint8List head) =>
    head[0] == 0x47 && head[188] == 0x47 && head[376] == 0x47;
