import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:iptv_domain/iptv_domain.dart';
import 'package:iptv_player/src/ffmpeg.dart';
import 'package:iptv_player/src/file_ends.dart';
import 'package:iptv_player/src/speech_listener.dart';
import 'package:test/test.dart';

import 'support/speech_mkv.dart';

/// FFmpeg livré avec l'application Windows.
const String _dlls = '../../app/windows/ffmpeg';

/// Ce que le relais connaît d'un film : ses bouts, et une fenêtre au milieu.
final class _Relayed implements KnownBytes {
  _Relayed(this._file, this._ends, this._from, this._to);

  final Uint8List _file;
  final FileEnds _ends;
  final int _from;
  final int _to;

  @override
  int get size => _file.length;

  @override
  int copy(int position, Uint8List into) {
    if (position >= _from && position < _to) {
      final count = min(into.length, _to - position);
      into.setRange(0, count, _file, position);
      return count;
    }
    return _ends.copy(position, into);
  }
}

FileEnds _endsOf(Uint8List file) {
  final ends = FileEnds(limit: 4 << 20);
  for (var position = 0; position < file.length; position += 65536) {
    ends.offer(
      position,
      Uint8List.sublistView(file, position, min(file.length, position + 65536)),
      size: file.length,
    );
  }
  return ends;
}

void main() {
  final ffmpeg = Platform.isWindows ? FFmpeg.load(directory: _dlls) : null;
  final skip = ffmpeg == null ? 'FFmpeg 6.0 de Windows absent' : false;

  const length = Duration(seconds: 100);
  final bursts = randomBursts(length);
  final cues = [
    for (final burst in bursts)
      (
        start: burst.start,
        end: burst.end + const Duration(milliseconds: 400),
        text: '',
      ),
  ];

  test('entend les passages parlés au milieu d un MKV', () async {
    final file = buildSpeechMkv(length: length, bursts: bursts);
    final ends = _endsOf(file);
    final from = file.length * 2 ~/ 10;
    final to = file.length * 9 ~/ 10;

    final listening = await listenToExcerpt(
      ffmpeg!,
      layout: ends.layout!,
      head: ends.head,
      bytes: _Relayed(file, ends, from, to),
      from: from,
      to: to,
      // La piste de texte est demandée : la piste audio est prise à sa place.
      streamIndex: 0,
    );

    final speech = listening.speech!;
    // La fenêtre commence vers 20 s, au début de la grappe suivante.
    expect(speech.start.inMilliseconds, inInclusiveRange(20000, 21100));
    expect(speech.heard.inSeconds, inInclusiveRange(65, 70));
    final sync = alignToSpeech(speech: speech, cues: cues)!;
    expect(sync.offset.inMilliseconds.abs(), lessThanOrEqualTo(60));
    expect(isSureSpeechSync(sync), isTrue);
  }, skip: skip);

  test('le temps compté part de l origine du lecteur', () async {
    final file = buildSpeechMkv(length: length, bursts: bursts);
    final ends = _endsOf(file);
    final from = file.length ~/ 2;

    final listening = await listenToExcerpt(
      ffmpeg!,
      layout: ends.layout!,
      head: ends.head,
      bytes: _Relayed(file, ends, from, file.length),
      from: from,
      to: file.length,
      startSeconds: 1.5,
    );

    final speech = listening.speech!;
    expect(speech.start.inMilliseconds, inInclusiveRange(48500, 49600));
    final sync = alignToSpeech(speech: speech, cues: cues)!;
    expect(
      (sync.offset + const Duration(milliseconds: 1500)).inMilliseconds.abs(),
      lessThanOrEqualTo(60),
    );
  }, skip: skip);

  test('s arrête à la limite d écoute', () async {
    final file = buildSpeechMkv(length: length, bursts: bursts);
    final ends = _endsOf(file);

    final listening = await listenToExcerpt(
      ffmpeg!,
      layout: ends.layout!,
      head: ends.head,
      bytes: _Relayed(file, ends, 0, file.length),
      from: 0,
      to: file.length,
      maxHeard: const Duration(seconds: 30),
    );

    expect(listening.speech!.heard, const Duration(seconds: 30));
  }, skip: skip);

  test('rend la main au relais pendant le travail', () async {
    final file = buildSpeechMkv(length: length, bursts: bursts);
    final ends = _endsOf(file);
    var turns = 0;
    var cancel = false;

    final listening = listenToExcerpt(
      ffmpeg!,
      layout: ends.layout!,
      head: ends.head,
      bytes: _Relayed(file, ends, 0, file.length),
      from: 0,
      to: file.length,
      cancelled: () {
        turns++;
        return cancel;
      },
    );
    cancel = true;
    final result = await listening;

    expect(turns, greaterThan(0));
    expect(result.speech?.heard ?? Duration.zero, lessThan(length));
  }, skip: skip);

  test('sans les pistes du début, l extrait est refusé', () async {
    final file = buildSpeechMkv(length: length, bursts: bursts);
    final ends = _endsOf(file);

    final listening = await listenToExcerpt(
      ffmpeg!,
      layout: MediaLayout.matroska,
      head: Uint8List.sublistView(ends.head, 0, 30),
      bytes: _Relayed(file, ends, 0, file.length),
      from: file.length ~/ 2,
      to: file.length,
    );

    expect(listening.failure, SpeechFailure.unsupported);
  }, skip: skip);

  test('une fenêtre vide ne donne rien', () async {
    final file = buildSpeechMkv(length: length, bursts: bursts);
    final ends = _endsOf(file);

    final listening = await listenToExcerpt(
      ffmpeg!,
      layout: MediaLayout.matroska,
      head: ends.head,
      bytes: _Relayed(file, FileEnds(limit: 0), 0, 0),
      from: file.length ~/ 2,
      to: file.length,
    );

    expect(listening.failure, SpeechFailure.notBuffered);
  }, skip: skip);
}
