import '../entities/media_segments.dart';
import '../entities/media_track.dart';
import '../entities/playback_request.dart';
import '../entities/playback_state.dart';
import '../usecases/speech_alignment.dart';

/// Contrat du moteur vidéo.
///
/// L'interface ne connaît que ce contrat : le moteur peut donc être remplacé
/// sans toucher aux écrans.
abstract interface class PlaybackEngine {
  /// État courant.
  PlaybackState get state;

  /// Émet chaque changement d'état. La position est émise une fois par seconde.
  Stream<PlaybackState> get states;

  /// Texte du sous-titre affiché, vide entre deux répliques.
  Stream<String> get subtitleCues;

  /// Ouvre un flux. Peut être rappelé pour changer de chaîne.
  Future<void> open(PlaybackRequest request);

  Future<void> play();

  Future<void> pause();

  Future<void> seek(Duration position);

  /// Position exacte de la lecture, au centième de seconde près : l'état ne
  /// la donne qu'une fois par seconde.
  Future<Duration> currentPosition();

  /// Règle le volume, de 0 à 100.
  Future<void> setVolume(double percent);

  Future<void> selectAudio(MediaTrack track);

  /// Active une piste de sous-titres, ou les désactive si [track] est `null`.
  Future<void> selectSubtitle(MediaTrack? track);

  /// Affiche le fichier de sous-titres [path], au format SubRip, à la place
  /// des pistes du flux.
  Future<void> loadSubtitleFile(String path);

  /// Décale les sous-titres affichés : un décalage positif les fait
  /// apparaître plus tard.
  Future<void> setSubtitleDelay(Duration delay);

  /// Cadence pour laquelle le fichier de sous-titres a été écrit : ses
  /// horaires sont remis à l'échelle de la vidéo. `null` pour aucune.
  Future<void> setSubtitleFrameRate(double? framesPerSecond);

  /// Débuts des répliques de [track], une piste de texte du flux suivie sans
  /// être affichée, à mesure que la lecture avance. Annuler l'abonnement
  /// cesse de la suivre.
  Stream<Duration> referenceCueStarts(MediaTrack track);

  /// Écoute le son du film autour de la position de lecture, et en retourne
  /// les passages parlés, dans le temps du lecteur.
  Future<SpeechListening> listenToSpeech();

  /// Chapitres déclarés par le fichier en cours, vides s'il n'en a pas. Ils ne
  /// sont connus qu'une fois sa durée connue.
  Future<List<MediaChapter>> chapters();

  /// Libère le moteur. Il ne peut plus être utilisé ensuite.
  Future<void> dispose();
}
