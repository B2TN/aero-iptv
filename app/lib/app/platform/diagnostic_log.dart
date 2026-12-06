import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app_state.dart';

/// Vrai pour une préversion : seules celles-ci proposent le journal de
/// diagnostic. Donné à la compilation par `tool/build_*.ps1 -Beta`.
const bool betaBuild = bool.fromEnvironment('AERO_BETA');

/// Taille d'un fichier de journal avant qu'il ne passe au suivant.
const int _maxBytes = 256 << 10;

/// Une adresse, quelle qu'elle soit : celles des flux contiennent les
/// identifiants du compte.
final RegExp _address = RegExp(r'[a-zA-Z][a-zA-Z0-9+.\-]*://\S+');

/// Journal de diagnostic, activé dans les Paramètres d'une préversion : une
/// ligne par étape de la synchro des sous-titres, jamais d'adresse.
///
/// Sur Android, il part dans le journal du système (`adb logcat`, étiquette
/// `flutter`) ; ailleurs, dans [file], qui garde 256 Kio au plus, plus le
/// fichier précédent.
final class DiagnosticLog {
  const DiagnosticLog({required this.enabled, this.file});

  /// Journal éteint, pour les tests et les versions officielles.
  static const DiagnosticLog off = DiagnosticLog(enabled: false);

  final bool enabled;
  final File? file;

  void write(String area, String message) {
    if (!enabled) return;
    final clean = message.replaceAll(_address, '<adresse>');
    final file = this.file;
    if (file == null) {
      debugPrint('AeroDiag $area : $clean');
      return;
    }
    final now = DateTime.now().toIso8601String().substring(11, 23);
    try {
      file.parent.createSync(recursive: true);
      if (file.existsSync() && file.lengthSync() > _maxBytes) {
        file.renameSync('${file.path}.1');
      }
      file.writeAsStringSync('$now $area : $clean\n', mode: FileMode.append);
    } on FileSystemException {
      // Un journal qui ne s'écrit pas ne doit rien gêner.
    }
  }
}

/// Fichier du journal ; `null` sur Android, où il part dans logcat.
final diagnosticLogFileProvider = Provider<File?>((ref) => null);

final diagnosticLogProvider = Provider<DiagnosticLog>((ref) {
  final wanted = ref.watch(
    settingsProvider.select((settings) => settings.diagnosticLog),
  );
  return DiagnosticLog(
    enabled: betaBuild && wanted,
    file: ref.watch(diagnosticLogFileProvider),
  );
});
