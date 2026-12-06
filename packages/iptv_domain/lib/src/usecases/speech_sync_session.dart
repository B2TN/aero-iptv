import 'speech_alignment.dart';

/// Ce qu'une [SpeechSyncSession] annonce.
sealed class SpeechSyncEvent {
  const SpeechSyncEvent();
}

/// Un décalage à appliquer au sous-titre : le premier trouvé, ou une
/// correction trouvée plus tard dans le film.
final class SpeechSyncFound extends SpeechSyncEvent {
  const SpeechSyncFound(this.offset, {required this.first});

  final Duration offset;
  final bool first;
}

/// Le décalage n'a pas pu être trouvé : le sous-titre reste tel quel.
final class SpeechSyncFailed extends SpeechSyncEvent {
  const SpeechSyncFailed(this.reason);

  /// `null` quand le son a été écouté sans assez de dialogues pour juger.
  final SpeechFailure? reason;
}

/// Bilan de la synchro sur la voix, montré avec le réglage du décalage pour
/// aider à comprendre un recalage raté.
final class SpeechSyncReport {
  const SpeechSyncReport({
    required this.listens,
    required this.computing,
    this.offset,
    this.failure,
    this.lacksSpeech = false,
  });

  /// Extraits écoutés.
  final int listens;

  /// Temps passé à écouter et à comparer, sur l'appareil.
  final Duration computing;

  /// Dernier décalage appliqué.
  final Duration? offset;

  /// Dernier échec d'écoute.
  final SpeechFailure? failure;

  /// Le son a été entendu, mais sans assez de dialogues pour juger.
  final bool lacksSpeech;
}

/// Lecture avant la première écoute : le relais doit d'abord recevoir assez
/// du film.
const Duration _firstListen = Duration(seconds: 4);

/// Nouvelle écoute après un extrait sans résultat net.
const Duration _retry = Duration(seconds: 20);

/// Vérification d'un sous-titre déjà calé, après ce nombre de répliques
/// affichées : une coupure du film, ou une autre version, peut le décaler
/// plus loin.
const int _recheckCues = 12;

/// Mais pas plus souvent : chaque écoute décode une minute et demie de son.
const Duration _recheckMin = Duration(seconds: 45);

/// Après un saut, le relais repart de la nouvelle position.
const Duration _afterSeek = Duration(seconds: 20);

/// Un écart plus grand entre deux secondes de lecture est un saut.
const Duration _seekJump = Duration(seconds: 5);

/// Un nouveau décalage plus proche de l'ancien ne change rien.
const Duration _unchanged = Duration(milliseconds: 100);

/// Jusqu'à cet écart, un extrait net suffit à affiner le décalage ; au-delà,
/// l'extrait suivant doit le confirmer.
const Duration _refine = Duration(seconds: 1);

/// Écoutes sans résultat avant de renoncer, soit environ trois minutes.
const int _attempts = 8;

/// Recale un sous-titre sur la voix du film, extrait après extrait, puis
/// vérifie toutes les [_recheckCues] répliques qu'il reste calé.
///
/// Un décalage s'applique quand un extrait le donne avec netteté, ou quand
/// deux extraits successifs s'accordent. Plus tard dans le film, un extrait
/// net l'affine de moins de [_refine] ; un plus grand écart doit être
/// confirmé par l'extrait suivant.
final class SpeechSyncSession {
  SpeechSyncSession({
    required Future<SpeechListening> Function() listen,
    required List<SubtitleCue> cues,
    required void Function(SpeechSyncEvent event) onEvent,
    double scale = 1,
    Stopwatch Function() clock = Stopwatch.new,
    void Function(String message)? note,
  }) : _listen = listen,
       _cues = cues,
       _scale = scale,
       _onEvent = onEvent,
       _clock = clock,
       _note = note;

  final Future<SpeechListening> Function() _listen;
  final List<SubtitleCue> _cues;
  final double _scale;
  final void Function(SpeechSyncEvent event) _onEvent;
  final Stopwatch Function() _clock;

  /// Journal de diagnostic : une ligne par écoute.
  final void Function(String message)? _note;

  Duration _played = Duration.zero;
  Duration _next = _firstListen;
  Duration? _position;

  /// Position de la dernière vérification : les répliques affichées depuis
  /// sont comptées. `null` après un saut, où la vérification n'attend pas.
  Duration? _checkFrom;
  bool _busy = false;
  bool _stopped = false;
  int _misses = 0;

  /// Décalage appliqué, `null` tant qu'aucun n'a été trouvé.
  Duration? _applied;

  /// Résultat précédent, pour l'accord de deux extraits. Une fois calé, un
  /// écart en attente de confirmation.
  SpeechSync? _previous;

  int _listens = 0;
  Duration _computing = Duration.zero;
  SpeechFailure? _failure;
  bool _lacksSpeech = false;

  /// Vrai tant que le premier décalage n'est ni trouvé, ni abandonné.
  bool get searching => !_stopped && _applied == null;

  SpeechSyncReport get report => SpeechSyncReport(
    listens: _listens,
    computing: _computing,
    offset: _applied,
    failure: _failure,
    lacksSpeech: _lacksSpeech,
  );

  /// À appeler à chaque seconde de lecture, avec la position atteinte.
  Future<void> tick(
    Duration position, {
    Duration step = const Duration(seconds: 1),
  }) async {
    if (_stopped) return;
    _played += step;
    final last = _position;
    _position = position;
    if (last != null && (position - last - step).abs() > _seekJump) {
      _next = _played + _afterSeek;
      _previous = null;
      _checkFrom = null;
    }
    if (_busy || _played < _next) return;
    if (_applied != null && _previous == null && !_cuesShownSince(position)) {
      return;
    }
    _busy = true;
    try {
      await _listenOnce();
    } finally {
      _busy = false;
    }
  }

  void stop() => _stopped = true;

  /// Vrai quand [_recheckCues] répliques se sont affichées depuis la
  /// dernière vérification.
  bool _cuesShownSince(Duration position) {
    final from = _checkFrom;
    if (from == null) return true;
    final delay = _applied ?? Duration.zero;
    var shown = 0;
    for (final cue in _cues) {
      final at = cue.start * _scale + delay;
      if (at > position) break;
      if (at > from && ++shown >= _recheckCues) return true;
    }
    return false;
  }

  void _scheduleCheck() {
    _next = _played + _recheckMin;
    _checkFrom = _position;
  }

  Future<void> _listenOnce() async {
    final clock = _clock()..start();
    final listening = await _listen();
    final heard = clock.elapsed;
    final speech = listening.speech;
    final sync = speech == null
        ? null
        : alignToSpeech(speech: speech, cues: _cues, scale: _scale);
    _computing += clock.elapsed;
    _listens++;
    if (_stopped) return;
    _failure = listening.failure;
    _lacksSpeech = speech != null && sync == null;

    final failure = listening.failure;
    final String decision;
    if (failure == SpeechFailure.unsupported ||
        failure == SpeechFailure.noDecoder) {
      // Rien à espérer d'une nouvelle écoute.
      if (_applied == null) _fail(failure);
      _stopped = true;
      decision = "abandon : rien à espérer d'une autre écoute";
    } else if (_applied == null) {
      decision = _decideFirst(sync);
    } else {
      decision = _check(sync);
    }
    _note?.call(
      [
        'écoute $_listens à ${_seconds(_position ?? Duration.zero)} '
            "(${_seconds(heard)} d'écoute, "
            "${_seconds(clock.elapsed - heard)} d'alignement)",
        if (failure != null) 'échec ${failure.name}',
        ?listening.details,
        if (speech != null) _describeSpeech(speech),
        if (speech != null) _describeSync(sync),
        '→ $decision',
      ].join(' ; '),
    );
  }

  String _decideFirst(SpeechSync? sync) {
    final previous = _previous;
    _previous = sync;
    final sure = sync != null && isSureSpeechSync(sync);
    final chosen = sync == null
        ? null
        : sure
        ? sync
        : previous != null && speechSyncsAgree(previous, sync)
        ? (sync.strength >= previous.strength ? sync : previous)
        : null;
    if (chosen != null) {
      _apply(chosen.offset, first: true);
      return sure
          ? 'appliqué : ${_signed(chosen.offset)}'
          : "appliqué, deux extraits d'accord : ${_signed(chosen.offset)}";
    }
    if (++_misses >= _attempts) {
      _fail(_failure);
      _stopped = true;
      return 'échec après $_misses écoutes sans résultat net';
    }
    _next = _played + _retry;
    return 'pas assez net, nouvelle écoute dans ${_retry.inSeconds} s '
        '($_misses/$_attempts)';
  }

  /// Vérifie un sous-titre déjà calé : un extrait net affine le décalage, un
  /// grand écart attend la confirmation de l'extrait suivant.
  String _check(SpeechSync? sync) {
    final applied = _applied!;
    final previous = _previous;
    if (sync == null) {
      // Sans voix à comparer, un écart en attente est oublié.
      _previous = null;
      _scheduleCheck();
      return 'vérification sans voix nette : décalage gardé';
    }
    final gap = (sync.offset - applied).abs();
    if (gap <= _unchanged) {
      _previous = null;
      _scheduleCheck();
      return 'toujours calé';
    }
    if (gap <= _refine && isSureSpeechSync(sync)) {
      _apply(sync.offset, first: false);
      return 'affiné : ${_signed(sync.offset)}';
    }
    _previous = sync;
    if (previous != null && speechSyncsAgree(previous, sync)) {
      final chosen = sync.strength >= previous.strength ? sync : previous;
      _apply(chosen.offset, first: false);
      return "corrigé, deux extraits d'accord : ${_signed(chosen.offset)}";
    }
    _next = _played + _retry;
    return 'écart de ${_seconds(gap)} à confirmer';
  }

  void _apply(Duration offset, {required bool first}) {
    _applied = offset;
    _previous = null;
    _misses = 0;
    _scheduleCheck();
    _onEvent(SpeechSyncFound(offset, first: first));
  }

  void _fail(SpeechFailure? reason) => _onEvent(SpeechSyncFailed(reason));
}

/// Durée en secondes, au centième, pour le journal.
String _seconds(Duration value) =>
    '${(value.inMilliseconds / 1000).toStringAsFixed(2)} s';

String _signed(Duration value) =>
    '${value.isNegative ? '' : '+'}${_seconds(value)}';

/// Ce que le détecteur a entendu dans un extrait.
String _describeSpeech(SpeechTrack speech) {
  final frames = speech.frames;
  var voiced = 0;
  var unknown = 0;
  var passages = 0;
  for (var i = 0; i < frames.length; i++) {
    switch (frames[i]) {
      case speechVoice:
        voiced++;
        if (i == 0 || frames[i - 1] != speechVoice) passages++;
      case speechUnknown:
        unknown++;
    }
  }
  final share = frames.isEmpty ? 0 : 100 * voiced ~/ frames.length;
  return 'entendu ${_seconds(speech.heard)} depuis ${_seconds(speech.start)}, '
      'voix $share % en $passages passages'
      '${unknown == 0 ? '' : ', $unknown cases illisibles'}';
}

String _describeSync(SpeechSync? sync) => sync == null
    ? 'alignement impossible (extrait trop court, trop peu de répliques, '
          'ou voix absente ou continue)'
    : 'alignement ${_signed(sync.offset)}, '
          'force ${sync.strength.toStringAsFixed(1)}, '
          'netteté ${sync.prominence.toStringAsFixed(2)}'
          '${isSureSpeechSync(sync) ? ' (sûr)' : ''}';
