import 'subtitle_style.dart';

/// Réglages de l'application.
final class AppSettings {
  const AppSettings({
    this.groupSeries = true,
    this.groupChannels = true,
    this.groupMovies = true,
    this.performanceMode,
    this.liveDelaySeconds = 0,
    this.languageCode = 'fr',
    this.activeSourceId,
    this.catalogRules = 0,
    this.subtitleStyle = const SubtitleStyle(),
    this.dailySync = true,
    this.betaUpdates = false,
    this.diagnosticLog = false,
    this.dismissedUpdate,
    this.trendCountry,
    this.detectedCountry,
    this.tutorialDone = false,
  });

  /// Fusion des versions d'une série. Désactivée : vue brute de la playlist.
  final bool groupSeries;

  /// Fusion des qualités d'une chaîne. Désactivée : vue brute de la playlist.
  final bool groupChannels;

  /// Fusion des versions d'un film. Désactivée : chaque version est un titre à
  /// part, lu sans passer par le choix de la version.
  final bool groupMovies;

  /// Interface allégée, sans flou ni reflet. `null` tant que l'utilisateur n'a
  /// pas choisi : l'appareil décide alors selon sa mémoire.
  final bool? performanceMode;

  /// Retard ajouté aux chaînes en direct pour stabiliser la lecture.
  final int liveDelaySeconds;

  /// `fr`, `en`, `de`, `es` ou `ar`.
  final String languageCode;

  /// Playlist affichée. `null` désigne la première playlist disponible.
  final int? activeSourceId;

  /// Version des règles de nettoyage appliquées au dernier import.
  final int catalogRules;

  /// Apparence des sous-titres dans le lecteur.
  final SubtitleStyle subtitleStyle;

  /// Synchronisation automatique de la playlist, une fois par jour.
  final bool dailySync;

  /// Propose aussi les préversions de l'application, pas seulement les
  /// versions officielles.
  final bool betaUpdates;

  /// Journal détaillé de la synchro des sous-titres, sans adresse ni
  /// identifiant. Proposé dans les préversions seulement.
  final bool diagnosticLog;

  /// Étiquette de la release dont l'utilisateur a fermé le bandeau : il ne
  /// revient que pour une version plus récente.
  final String? dismissedUpdate;

  /// Pays des tendances de l'accueil, choisi dans les Paramètres. `null` :
  /// automatique.
  final String? trendCountry;

  /// Pays de l'adresse IP, demandé une fois puis gardé. `null` tant qu'il
  /// n'est pas connu.
  final String? detectedCountry;

  /// Le tutoriel a été vu, ou passé : il ne s'ouvre plus de lui-même.
  final bool tutorialDone;

  /// [trendCountry] et [detectedCountry] peuvent redevenir `null` : ils se
  /// passent par une fonction, `() => null` pour les effacer.
  AppSettings copyWith({
    bool? groupSeries,
    bool? groupChannels,
    bool? groupMovies,
    bool? performanceMode,
    int? liveDelaySeconds,
    String? languageCode,
    int? activeSourceId,
    int? catalogRules,
    SubtitleStyle? subtitleStyle,
    bool? dailySync,
    bool? betaUpdates,
    bool? diagnosticLog,
    String? dismissedUpdate,
    String? Function()? trendCountry,
    String? Function()? detectedCountry,
    bool? tutorialDone,
  }) => AppSettings(
    groupSeries: groupSeries ?? this.groupSeries,
    groupChannels: groupChannels ?? this.groupChannels,
    groupMovies: groupMovies ?? this.groupMovies,
    performanceMode: performanceMode ?? this.performanceMode,
    liveDelaySeconds: liveDelaySeconds ?? this.liveDelaySeconds,
    languageCode: languageCode ?? this.languageCode,
    activeSourceId: activeSourceId ?? this.activeSourceId,
    catalogRules: catalogRules ?? this.catalogRules,
    subtitleStyle: subtitleStyle ?? this.subtitleStyle,
    dailySync: dailySync ?? this.dailySync,
    betaUpdates: betaUpdates ?? this.betaUpdates,
    diagnosticLog: diagnosticLog ?? this.diagnosticLog,
    dismissedUpdate: dismissedUpdate ?? this.dismissedUpdate,
    trendCountry: trendCountry == null ? this.trendCountry : trendCountry(),
    detectedCountry: detectedCountry == null
        ? this.detectedCountry
        : detectedCountry(),
    tutorialDone: tutorialDone ?? this.tutorialDone,
  );
}
