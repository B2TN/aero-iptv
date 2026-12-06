import 'dart:convert';
import 'dart:io';

/// Sous-titre gardé pour un film ou un épisode, avec son recalage.
///
/// `manual` : le décalage a été réglé à la main. Sinon, il a été trouvé
/// automatiquement, ou gardé par une version antérieure qui ne le disait pas.
typedef SavedSubtitle = ({
  String path,
  Duration delay,
  double? fps,
  bool manual,
});

typedef _Timing = ({Duration delay, double? fps, bool manual});

/// Sous-titres téléchargés, gardés par contenu : la lecture suivante du même
/// film ou du même épisode les recharge, avec leur décalage.
///
/// Un fichier `.srt` et un `.json` par contenu, nommés d'après une empreinte
/// de sa clé : elle contient des caractères interdits dans un nom de fichier.
class SavedSubtitles {
  SavedSubtitles(this._directory);

  /// `null` dans les tests : rien n'est gardé.
  final Directory? _directory;

  File? _file(String contentKey, String extension) {
    final directory = _directory;
    if (directory == null) return null;
    return File('${directory.path}/${_hash(contentKey)}.$extension');
  }

  /// Sous-titre gardé pour [contentKey], s'il existe encore.
  Future<SavedSubtitle?> load(String contentKey) async {
    final text = _file(contentKey, 'srt');
    if (text == null || !await text.exists()) return null;
    final timing = await _timing(contentKey);
    return (
      path: text.path,
      delay: timing.delay,
      fps: timing.fps,
      manual: timing.manual,
    );
  }

  Future<_Timing> _timing(String contentKey) async {
    try {
      final json = jsonDecode(await _file(contentKey, 'json')!.readAsString());
      if (json is Map<String, dynamic>) {
        return (
          delay: Duration(milliseconds: (json['delayMs'] as int?) ?? 0),
          fps: (json['fps'] as num?)?.toDouble(),
          manual: json['manual'] == true,
        );
      }
    } on Object {
      // Sans réglage lisible, le sous-titre revient sans recalage.
    }
    return (delay: Duration.zero, fps: null, manual: false);
  }

  /// Garde [subtitle] pour [contentKey] et retourne le chemin du fichier.
  /// [fps] est la cadence pour laquelle il a été écrit, si elle diffère de
  /// celle de la vidéo.
  Future<String?> save(
    String contentKey,
    String subtitle, {
    double? fps,
  }) async {
    final file = _file(contentKey, 'srt');
    if (file == null) return null;
    await file.parent.create(recursive: true);
    await file.writeAsString(subtitle, flush: true);
    await _writeTiming(contentKey, Duration.zero, fps);
    return file.path;
  }

  /// [manual] : réglé à la main, ce décalage ne sera pas revérifié.
  Future<void> saveDelay(
    String contentKey,
    Duration delay, {
    bool manual = false,
  }) async => _writeTiming(
    contentKey,
    delay,
    (await _timing(contentKey)).fps,
    manual: manual,
  );

  Future<void> _writeTiming(
    String contentKey,
    Duration delay,
    double? fps, {
    bool manual = false,
  }) async {
    final file = _file(contentKey, 'json');
    if (file == null) return;
    await file.parent.create(recursive: true);
    await file.writeAsString(
      jsonEncode({
        'delayMs': delay.inMilliseconds,
        'fps': ?fps,
        if (manual) 'manual': true,
      }),
    );
  }

  /// Oublie le sous-titre de [contentKey] : l'utilisateur en a choisi un
  /// autre, ou les a désactivés.
  Future<void> forget(String contentKey) async {
    for (final extension in ['srt', 'json']) {
      final file = _file(contentKey, extension);
      if (file != null && await file.exists()) await file.delete();
    }
  }

  /// Empreinte FNV-1a de 64 bits, en hexadécimal.
  static String _hash(String text) {
    var hash = 0xcbf29ce484222325;
    for (final unit in utf8.encode(text)) {
      hash = (hash ^ unit) * 0x100000001b3;
    }
    return hash.toUnsigned(64).toRadixString(16).padLeft(16, '0');
  }
}
