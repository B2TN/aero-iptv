import 'package:iptv_domain/iptv_domain.dart';

import '../database/app_database.dart' hide AppSettings;

const String _groupSeriesKey = 'group_series';
const String _groupChannelsKey = 'group_channels';
const String _groupMoviesKey = 'group_movies';
const String _performanceKey = 'performance_mode';
const String _liveDelayKey = 'live_delay_seconds';
const String _languageKey = 'language';
const String _activeSourceKey = 'active_source_id';
const String _catalogRulesKey = 'catalog_rules';
const String _dailySyncKey = 'daily_sync';
const String _betaUpdatesKey = 'beta_updates';
const String _diagnosticLogKey = 'diagnostic_log';
const String _dismissedUpdateKey = 'dismissed_update';
const String _trendCountryKey = 'trend_country';
const String _detectedCountryKey = 'detected_country';
const String _tutorialDoneKey = 'tutorial_done';
const String _subtitleSizeKey = 'subtitle_size';
const String _subtitleFontKey = 'subtitle_font';
const String _subtitleColorKey = 'subtitle_color';
const String _subtitleEdgeKey = 'subtitle_edge';
const String _subtitleBackgroundKey = 'subtitle_background';
const String _subtitleOpacityKey = 'subtitle_background_opacity';
const String _subtitlePositionKey = 'subtitle_position';

/// Réglages stockés sous forme de paires clé-valeur.
final class SettingsRepositoryImpl implements SettingsRepository {
  const SettingsRepositoryImpl(this._db);

  final AppDatabase _db;

  @override
  Stream<AppSettings> watch() =>
      _db.select(_db.appSettings).watch().map(_fromRows);

  @override
  Future<void> save(AppSettings settings) => _db.batch((batch) {
    batch.insertAllOnConflictUpdate(_db.appSettings, [
      _row(_groupSeriesKey, '${settings.groupSeries}'),
      _row(_groupChannelsKey, '${settings.groupChannels}'),
      _row(_groupMoviesKey, '${settings.groupMovies}'),
      if (settings.performanceMode case final performance?)
        _row(_performanceKey, '$performance'),
      _row(_liveDelayKey, '${settings.liveDelaySeconds}'),
      _row(_languageKey, settings.languageCode),
      _row(_catalogRulesKey, '${settings.catalogRules}'),
      _row(_dailySyncKey, '${settings.dailySync}'),
      _row(_betaUpdatesKey, '${settings.betaUpdates}'),
      _row(_diagnosticLogKey, '${settings.diagnosticLog}'),
      if (settings.dismissedUpdate case final tag?)
        _row(_dismissedUpdateKey, tag),
      ..._subtitleRows(settings.subtitleStyle),
      if (settings.activeSourceId != null)
        _row(_activeSourceKey, '${settings.activeSourceId}'),
      // Toujours écrits : vides, ils effacent une valeur précédente.
      _row(_trendCountryKey, settings.trendCountry ?? ''),
      _row(_detectedCountryKey, settings.detectedCountry ?? ''),
      _row(_tutorialDoneKey, '${settings.tutorialDone}'),
    ]);
  });

  List<AppSettingsCompanion> _subtitleRows(SubtitleStyle style) => [
    _row(_subtitleSizeKey, style.size.name),
    _row(_subtitleFontKey, style.font.name),
    _row(_subtitleColorKey, style.color.name),
    _row(_subtitleEdgeKey, style.edge.name),
    _row(_subtitleBackgroundKey, style.background.name),
    _row(_subtitleOpacityKey, '${style.backgroundOpacity}'),
    _row(_subtitlePositionKey, style.position.name),
  ];

  AppSettingsCompanion _row(String key, String value) =>
      AppSettingsCompanion.insert(settingKey: key, settingValue: value);

  /// Une clé absente garde sa valeur par défaut.
  AppSettings _fromRows(List<AppSettingRow> rows) {
    final values = {for (final row in rows) row.settingKey: row.settingValue};
    const defaults = AppSettings();
    return AppSettings(
      groupSeries: _readBool(values[_groupSeriesKey], defaults.groupSeries),
      groupChannels: _readBool(
        values[_groupChannelsKey],
        defaults.groupChannels,
      ),
      groupMovies: _readBool(values[_groupMoviesKey], defaults.groupMovies),
      performanceMode: switch (values[_performanceKey]) {
        'true' => true,
        'false' => false,
        _ => null,
      },
      liveDelaySeconds:
          int.tryParse(values[_liveDelayKey] ?? '') ??
          defaults.liveDelaySeconds,
      languageCode: values[_languageKey] ?? defaults.languageCode,
      activeSourceId: int.tryParse(values[_activeSourceKey] ?? ''),
      catalogRules:
          int.tryParse(values[_catalogRulesKey] ?? '') ?? defaults.catalogRules,
      subtitleStyle: _readSubtitleStyle(values),
      dailySync: _readBool(values[_dailySyncKey], defaults.dailySync),
      betaUpdates: _readBool(values[_betaUpdatesKey], defaults.betaUpdates),
      diagnosticLog: _readBool(
        values[_diagnosticLogKey],
        defaults.diagnosticLog,
      ),
      dismissedUpdate: values[_dismissedUpdateKey],
      trendCountry: _readCountry(values[_trendCountryKey]),
      detectedCountry: _readCountry(values[_detectedCountryKey]),
      tutorialDone: _readBool(values[_tutorialDoneKey], defaults.tutorialDone),
    );
  }

  /// Un code de pays, ou `null` pour une valeur vide.
  String? _readCountry(String? value) =>
      value != null && value.length == 2 ? value : null;

  /// Une valeur inconnue, par exemple d'une version plus récente, garde la
  /// valeur par défaut.
  SubtitleStyle _readSubtitleStyle(Map<String, String> values) {
    const defaults = SubtitleStyle();
    T read<T extends Enum>(List<T> all, String key, T fallback) =>
        all.where((value) => value.name == values[key]).firstOrNull ?? fallback;
    final opacity = int.tryParse(values[_subtitleOpacityKey] ?? '');
    return SubtitleStyle(
      size: read(SubtitleSize.values, _subtitleSizeKey, defaults.size),
      font: read(SubtitleFont.values, _subtitleFontKey, defaults.font),
      color: read(SubtitleColor.values, _subtitleColorKey, defaults.color),
      edge: read(SubtitleEdge.values, _subtitleEdgeKey, defaults.edge),
      background: read(
        SubtitleBackground.values,
        _subtitleBackgroundKey,
        defaults.background,
      ),
      backgroundOpacity: SubtitleStyle.opacities.contains(opacity)
          ? opacity!
          : defaults.backgroundOpacity,
      position: read(
        SubtitlePosition.values,
        _subtitlePositionKey,
        defaults.position,
      ),
    );
  }

  bool _readBool(String? value, bool fallback) =>
      value == null ? fallback : value == 'true';
}
