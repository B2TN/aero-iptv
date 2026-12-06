import 'speech_alignment.dart';

/// Ce qu'une [SpeechSyncSession] annonce.
sealed class SpeechSyncEvent {
  const SpeechSyncEvent();
}

/// Un décalage à appliquer au sous-titre : le premier trouvé, ou une
/// correction confirmée plus tard dans le film.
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

/// Vérification d'un sous-titre déjà calé : une coupure du film, ou une autre
/// version, peut le décaler plus loin.
const Duration _recheck = Duration(minutes: 5);

/// Après un saut, le relais repart de la nouvelle position.
const Duration _afterSeek = Duration(seconds: 20);

/// Un écart plus grand entre deux secondes de lecture est un saut.
const Duration _seekJump = Duration(seconds: 5);

/// Un nouveau décalage plus proche de l'ancien ne change rien.
const Duration _tolerance = Duration(milliseconds: 300);

/// Écoutes sans résultat avant de renoncer, soit environ trois minutes.
const int _attempts = 8;

/// Recale un sous-titre sur la voix du film, extrait après extrait, puis
/// vérifie de temps en temps qu'il reste calé.
///
/// Un décalage s'applique quand un extrait le donne avec netteté, ou quand
/// deux extraits successifs s'accordent. Plus tard dans le film, il ne change
/// que si deux extraits s'accordent sur un autre.
final class SpeechSyncSession {
  SpeechSyncSession({
    required Future<SpeechListening> Function() listen,
    required List<SubtitleCue> cues,
    required void Function(SpeechSyncEvent event) onEvent,
    double scale = 1,
    Stopwatch Function() clock = Stopwatch.new,
  }) : _listen = listen,
       _cues = cues,
       _scale = scale,
       _onEvent = onEvent,
       _clock = clock;

  final Future<SpeechListening> Function() _listen;
  final List<SubtitleCue> _cues;
  final double _scale;
  final void Function(SpeechSyncEvent event) _onEvent;
  final Stopwatch Function() _clock;

  Duration _played = Duration.zero;
  Duration _next = _firstListen;
  Duration? _position;
  bool _busy = false;
  bool _stopped = false;
  int _misses = 0;

  /// Décalage appliqué, `null` tant qu'aucun n'a été trouvé.
  Duration? _applied;

  /// Résultat précédent, pour l'accord de deux extraits.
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
    }
    if (_busy || _played < _next) return;
    _busy = true;
    try {
      await _listenOnce();
    } finally {
      _busy = false;
    }
  }

  void stop() => _stopped = true;

  Future<void> _listenOnce() async {
    final clock = _clock()..start();
    final listening = await _listen();
    final sync = switch (listening.speech) {
      final SpeechTrack speech => alignToSpeech(
        speech: speech,
        cues: _cues,
        scale: _scale,
      ),
      null => null,
    };
    _computing += clock.elapsed;
    _listens++;
    if (_stopped) return;
    _failure = listening.failure;
    _lacksSpeech = listening.speech != null && sync == null;

    final failure = listening.failure;
    if (failure == SpeechFailure.unsupported ||
        failure == SpeechFailure.noDecoder) {
      // Rien à espérer d'une nouvelle écoute.
      if (_applied == null) _fail(failure);
      _stopped = true;
      return;
    }
    if (_applied == null) {
      _decideFirst(sync);
    } else {
      _check(sync);
    }
  }

  void _decideFirst(SpeechSync? sync) {
    final previous = _previous;
    _previous = sync;
    final chosen = sync == null
        ? null
        : isSureSpeechSync(sync)
        ? sync
        : previous != null && speechSyncsAgree(previous, sync)
        ? (sync.strength >= previous.strength ? sync : previous)
        : null;
    if (chosen != null) {
      _apply(chosen.offset, first: true);
      return;
    }
    if (++_misses >= _attempts) {
      _fail(_failure);
      _stopped = true;
      return;
    }
    _next = _played + _retry;
  }

  /// Vérifie un sous-titre déjà calé ; un écart ne compte qu'une fois
  /// confirmé par l'extrait suivant.
  void _check(SpeechSync? sync) {
    final applied = _applied!;
    final previous = _previous;
    if (sync == null) {
      // Un écart en attente de confirmation est réécouté bientôt.
      _next = _played + (previous == null ? _recheck : _retry);
      return;
    }
    if ((sync.offset - applied).abs() <= _tolerance) {
      _previous = null;
      _next = _played + _recheck;
      return;
    }
    _previous = sync;
    if (previous != null && speechSyncsAgree(previous, sync)) {
      _apply(
        (sync.strength >= previous.strength ? sync : previous).offset,
        first: false,
      );
      return;
    }
    _next = _played + _retry;
  }

  void _apply(Duration offset, {required bool first}) {
    _applied = offset;
    _previous = null;
    _misses = 0;
    _next = _played + _recheck;
    _onEvent(SpeechSyncFound(offset, first: first));
  }

  void _fail(SpeechFailure? reason) => _onEvent(SpeechSyncFailed(reason));
}
