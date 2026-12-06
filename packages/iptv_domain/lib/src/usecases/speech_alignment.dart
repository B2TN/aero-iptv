import 'dart:math';
import 'dart:typed_data';

/// Durée d'une case de [SpeechTrack].
const Duration speechFrame = Duration(milliseconds: 10);

/// Case d'une [SpeechTrack] : quelqu'un parle.
const int speechVoice = 1;

/// Case d'une [SpeechTrack] : silence, musique ou bruitages.
const int speechQuiet = 0;

/// Case d'une [SpeechTrack] dont le son n'a pas pu être lu.
const int speechUnknown = 2;

/// Passages parlés d'un extrait du son, par tranches de 10 ms.
final class SpeechTrack {
  const SpeechTrack({required this.start, required this.frames});

  /// Position de la première case, dans le temps du lecteur.
  final Duration start;

  /// [speechVoice], [speechQuiet] ou [speechUnknown], case après case.
  final Uint8List frames;

  Duration get end => start + speechFrame * frames.length;

  Duration get heard => speechFrame * frames.length;
}

/// Pourquoi le son du film n'a pas pu être écouté.
enum SpeechFailure {
  /// Le flux ne passe pas par le relais, ou son format n'est pas pris en
  /// charge.
  unsupported,

  /// Le décodeur audio manque, ou n'a pas la version attendue.
  noDecoder,

  /// La partie du fichier voulue n'est pas, ou plus, en mémoire.
  notBuffered,

  /// Aucune piste audio n'a pu être décodée.
  undecodable,
}

/// Résultat d'une écoute du son : les passages parlés, ou la raison de
/// l'échec.
final class SpeechListening {
  const SpeechListening.heard(SpeechTrack this.speech, {this.details})
    : failure = null;

  const SpeechListening.failed(SpeechFailure this.failure, {this.details})
    : speech = null;

  final SpeechTrack? speech;
  final SpeechFailure? failure;

  /// Ce que l'écoute a relevé, étape par étape, pour le journal de
  /// diagnostic : jamais d'adresse.
  final String? details;

  /// Le même résultat, précédé de [note].
  SpeechListening noted(String note) {
    final all = details == null ? note : '$note ; $details';
    return switch (speech) {
      final SpeechTrack speech => SpeechListening.heard(speech, details: all),
      null => SpeechListening.failed(failure!, details: all),
    };
  }
}

/// Une réplique d'un fichier SubRip.
typedef SubtitleCue = ({Duration start, Duration end, String text});

/// Répliques d'un fichier SubRip, sans balises de mise en forme.
List<SubtitleCue> subripCues(String subrip) {
  final cues = <SubtitleCue>[];
  final blocks = subrip.replaceAll('\r\n', '\n').split(RegExp(r'\n\s*\n'));
  for (final block in blocks) {
    final match = _cueTiming.firstMatch(block);
    if (match == null) continue;
    final text = block
        .substring(match.end)
        .replaceAll(_markup, '')
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .join('\n');
    cues.add((start: _time(match, 1), end: _time(match, 5), text: text));
  }
  return cues;
}

final RegExp _cueTiming = RegExp(
  r'(\d{1,2}):(\d{2}):(\d{2})[,.](\d{1,3})\s*-->\s*'
  r'(\d{1,2}):(\d{2}):(\d{2})[,.](\d{1,3})[^\n]*',
);
final RegExp _markup = RegExp(r'<[^>]*>|\{\\[^}]*\}');

Duration _time(RegExpMatch match, int first) => Duration(
  hours: int.parse(match.group(first)!),
  minutes: int.parse(match.group(first + 1)!),
  seconds: int.parse(match.group(first + 2)!),
  milliseconds: int.parse(match.group(first + 3)!.padRight(3, '0')),
);

/// Décalage trouvé sur la voix.
///
/// `strength` : de combien d'écarts-types la coïncidence au meilleur décalage
/// dépasse la moyenne de tous les décalages permis. `prominence` : de combien
/// elle dépasse le meilleur décalage éloigné de plus d'une seconde, rapporté
/// au son entendu.
typedef SpeechSync = ({Duration offset, double strength, double prominence});

/// Moins de son connu ne suffit pas à juger.
const Duration _minHeard = Duration(seconds: 20);

/// Répliques à retrouver dans l'extrait, au minimum.
const int _minCues = 6;

/// Deux décalages plus proches, en cases, désignent le même pic.
const int _peakWidth = 100;

/// Largeur, en cases, du replat cherché autour du meilleur décalage.
const int _plateauWidth = 100;

/// Distance, en cases, au-delà de laquelle un début de réplique ne compte plus
/// pour un début de voix.
const int _onsetReach = 30;

/// Seuils d'un décalage sûr, trouvé sur un seul extrait.
const double _sureStrength = 3.8;
const double _sureProminence = 0.1;

/// Seuil de deux extraits qui s'accordent.
const double _agreeingStrength = 3;
const Duration _agreement = Duration(milliseconds: 300);

/// Décalage à donner aux répliques [cues] pour qu'elles tombent sur la voix
/// de [speech], à la manière de ffsubsync.
///
/// Chaque case de 10 ms vaut +1 si quelqu'un parle, -1 sinon ; de même pour
/// les sous-titres, +1 quand une réplique est affichée. Le décalage retenu est
/// celui qui fait le plus coïncider les deux. Une réplique reste souvent
/// affichée après la fin de la voix : parmi les décalages presque aussi bons,
/// celui qui fait apparaître les répliques quand la voix commence l'emporte.
///
/// [scale] corrige d'abord une cadence différente. `null` quand l'extrait ne
/// permet pas de juger : trop court, trop peu de répliques, aucune voix.
SpeechSync? alignToSpeech({
  required SpeechTrack speech,
  required List<SubtitleCue> cues,
  double scale = 1,
  Duration maxOffset = const Duration(seconds: 90),
}) {
  final frames = speech.frames;
  final count = frames.length;
  final frameMs = speechFrame.inMilliseconds;
  // Somme cumulée des cases, +1 pour la voix, -1 pour le reste.
  final sums = Int32List(count + 1);
  final onsets = <int>[];
  var heard = 0;
  var voiced = 0;
  for (var i = 0; i < count; i++) {
    final value = switch (frames[i]) {
      speechVoice => 1,
      speechQuiet => -1,
      _ => 0,
    };
    if (value != 0) heard++;
    if (value > 0) {
      voiced++;
      if (i == 0 || frames[i - 1] != speechVoice) onsets.add(i);
    }
    sums[i + 1] = sums[i] + value;
  }
  if (heard * frameMs < _minHeard.inMilliseconds) return null;
  if (voiced < heard ~/ 20 || voiced > heard - heard ~/ 20) return null;

  final range = maxOffset.inMilliseconds ~/ frameMs;
  final origin = speech.start.inMilliseconds;
  // Répliques en cases depuis le début de l'extrait, fusionnées si elles se
  // chevauchent, et limitées à celles qu'un décalage permis peut y amener.
  final ordered = [
    for (final cue in cues)
      (
        ((cue.start.inMilliseconds * scale - origin) / frameMs).round(),
        ((cue.end.inMilliseconds * scale - origin) / frameMs).round(),
      ),
  ]..sort((a, b) => a.$1.compareTo(b.$1));
  final starts = <int>[];
  final spans = <(int, int)>[];
  for (final (start, end) in ordered) {
    if (end <= start || end < -range || start > count + range) continue;
    starts.add(start);
    if (spans.isNotEmpty && start <= spans.last.$2) {
      final last = spans.removeLast();
      spans.add((last.$1, end > last.$2 ? end : last.$2));
    } else {
      spans.add((start, end));
    }
  }
  if (spans.length < _minCues) return null;

  int clamp(int value) => value < 0 ? 0 : (value > count ? count : value);
  // Pour un décalage d, une réplique [a, b) recouvre les cases [a + d, b + d).
  final total = sums[count];
  final scores = Int32List(2 * range + 1);
  var best = -range;
  var mean = 0.0;
  for (var offset = -range; offset <= range; offset++) {
    var covered = 0;
    for (final (start, end) in spans) {
      covered += sums[clamp(end + offset)] - sums[clamp(start + offset)];
    }
    // Les cases sans réplique comptent à l'envers.
    final score = 2 * covered - total;
    scores[offset + range] = score;
    mean += score;
    if (score > scores[best + range]) best = offset;
  }
  mean /= scores.length;
  var variance = 0.0;
  var runnerUp = -2 * heard;
  for (var offset = -range; offset <= range; offset++) {
    final score = scores[offset + range];
    variance += (score - mean) * (score - mean);
    if ((offset - best).abs() > _peakWidth && score > runnerUp) {
      runnerUp = score;
    }
  }
  final top = scores[best + range];
  final deviation = sqrt(variance / scores.length);

  final inside = spans
      .where((span) => span.$2 + best > 0 && span.$1 + best < count)
      .length;
  if (inside < _minCues) return null;

  // Sur le replat du pic, caler les débuts de réplique sur les débuts de voix.
  final tolerance = max(4, heard ~/ 20);
  var chosen = best;
  var chosenFit = -1;
  for (
    var offset = max(-range, best - _plateauWidth);
    offset <= min(range, best + _plateauWidth);
    offset++
  ) {
    if (scores[offset + range] < top - tolerance) continue;
    final fit = _onsetFit(starts, onsets, offset, count);
    if (fit > chosenFit ||
        (fit == chosenFit && (offset - best).abs() < (chosen - best).abs())) {
      chosen = offset;
      chosenFit = fit;
    }
  }

  return (
    offset: speechFrame * chosen,
    strength: deviation == 0 ? 0 : (top - mean) / deviation,
    prominence: (top - runnerUp) / heard,
  );
}

/// Proximité des débuts de réplique, décalés de [offset], aux débuts de voix.
int _onsetFit(List<int> starts, List<int> onsets, int offset, int count) {
  if (onsets.isEmpty) return 0;
  var fit = 0;
  var index = 0;
  for (final start in starts) {
    final at = start + offset;
    if (at < 0 || at >= count) continue;
    while (index + 1 < onsets.length && onsets[index + 1] <= at) {
      index++;
    }
    var distance = (onsets[index] - at).abs();
    if (index + 1 < onsets.length) {
      distance = min(distance, (onsets[index + 1] - at).abs());
    }
    if (distance < _onsetReach) fit += _onsetReach - distance;
  }
  return fit;
}

/// Vrai si [sync] est sûr à lui seul.
bool isSureSpeechSync(SpeechSync sync) =>
    sync.strength >= _sureStrength && sync.prominence >= _sureProminence;

/// Vrai si deux extraits différents donnent le même décalage, chacun avec une
/// force suffisante : le hasard ne s'accorde pas ainsi.
bool speechSyncsAgree(SpeechSync first, SpeechSync second) =>
    first.strength >= _agreeingStrength &&
    second.strength >= _agreeingStrength &&
    (first.offset - second.offset).abs() <= _agreement;
