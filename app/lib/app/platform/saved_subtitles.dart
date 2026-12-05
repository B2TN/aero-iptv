import 'dart:convert';
import 'dart:io';

/// Sous-titre gardé pour un film ou un épisode.
typedef SavedSubtitle = ({String path, Duration delay});

/// Sous-titres téléchargés, gardés par contenu : la lecture suivante du même
/// film ou du même épisode les recharge, avec leur décalage.
///
/// Un fichier `.srt` et un `.json` par contenu, nommés d'après une empreinte
/// de sa clé : elle contient des caractères interdits dans un nom de fichier.
final class SavedSubtitles {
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
    var delay = Duration.zero;
    try {
      final json = jsonDecode(await _file(contentKey, 'json')!.readAsString());
      if (json is Map<String, dynamic> && json['delayMs'] is int) {
        delay = Duration(milliseconds: json['delayMs'] as int);
      }
    } on Object {
      // Sans réglage lisible, le sous-titre revient sans décalage.
    }
    return (path: text.path, delay: delay);
  }

  /// Garde [subtitle] pour [contentKey] et retourne le chemin du fichier.
  Future<String?> save(String contentKey, String subtitle) async {
    final file = _file(contentKey, 'srt');
    if (file == null) return null;
    await file.parent.create(recursive: true);
    await file.writeAsString(subtitle, flush: true);
    await saveDelay(contentKey, Duration.zero);
    return file.path;
  }

  Future<void> saveDelay(String contentKey, Duration delay) async {
    final file = _file(contentKey, 'json');
    if (file == null) return;
    await file.parent.create(recursive: true);
    await file.writeAsString(jsonEncode({'delayMs': delay.inMilliseconds}));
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
