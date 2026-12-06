import 'dart:async';

import 'package:flutter/material.dart' show Icons;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iptv_domain/iptv_domain.dart';

import '../../../app/app_state.dart';
import '../../../app/di/infrastructure_providers.dart';
import '../../../app/di/repository_providers.dart';
import '../../../design_system/components/aero_button.dart';
import '../../../design_system/components/aero_menu.dart';
import '../../../design_system/components/aero_states.dart';
import '../../../design_system/components/focus_row.dart';
import '../../../design_system/components/text_entry.dart';
import '../../../design_system/glass/glass_panel.dart';
import '../../../design_system/tokens/aero_tokens.dart';
import '../../../focus/dpad_collection.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../../l10n/language_names.dart';

/// Langues proposées, celle de l'application d'abord.
const List<String> _languages = [
  'fr',
  'en',
  'es',
  'de',
  'ar',
  'it',
  'pt',
  'nl',
];

/// Applique le sous-titre choisi : le garde et l'affiche.
typedef SubtitleApplier =
    Future<void> Function(SubtitleResult result, String subtitle);

/// Page de recherche de sous-titres, par-dessus la lecture en pause. Retourne
/// le sous-titre appliqué, ou `null` si l'utilisateur fait retour.
///
/// [reason] explique pourquoi elle s'ouvre seule, par exemple après l'échec
/// de la traduction.
Future<SubtitleResult?> showSubtitleSearch(
  BuildContext context, {
  required SubtitleQuery query,
  required SubtitleApplier apply,
  double? videoFps,
  String? reason,
}) => showAeroOverlay<SubtitleResult>(
  context,
  label: context.l10n.playerSubtitlesSearch,
  builder: (context) => SubtitleSearchSheet(
    query: query,
    apply: apply,
    videoFps: videoFps,
    reason: reason,
  ),
);

/// Ce que la page montre sous la recherche.
sealed class _Shown {
  const _Shown();
}

final class _Searching extends _Shown {
  const _Searching();
}

final class _Found extends _Shown {
  const _Found(this.results);
  final List<SubtitleResult> results;
}

final class _Problem extends _Shown {
  const _Problem(this.message);
  final String message;
}

class SubtitleSearchSheet extends ConsumerStatefulWidget {
  const SubtitleSearchSheet({
    required this.query,
    required this.apply,
    this.videoFps,
    this.reason,
    super.key,
  });

  final SubtitleQuery query;
  final SubtitleApplier apply;
  final double? videoFps;
  final String? reason;

  @override
  ConsumerState<SubtitleSearchSheet> createState() =>
      _SubtitleSearchSheetState();
}

class _SubtitleSearchSheetState extends ConsumerState<SubtitleSearchSheet> {
  late SubtitleQuery _query = widget.query;
  _Shown _shown = const _Searching();
  final FocusNode _searchButton = FocusNode(debugLabel: 'SubtitleSearch');
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    // Les textes de la page ne sont lisibles qu'une fois celle-ci construite.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_search());
    });
  }

  @override
  void dispose() {
    _searchButton.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final generation = ++_generation;
    final l10n = context.l10n;
    setState(() => _shown = const _Searching());
    _Shown shown;
    try {
      final found = await ref
          .read(subtitleSearchRepositoryProvider)
          .search(_query);
      shown = found.isEmpty
          ? _Problem(l10n.subtitleSearchEmpty)
          : _Found(
              rankSubtitles(
                found,
                language: _query.language,
                videoFps: widget.videoFps,
              ),
            );
    } on RateLimitFailure {
      shown = _Problem(l10n.subtitleSearchLimit);
    } on Failure {
      shown = _Problem(l10n.subtitleSearchUnavailable);
    }
    if (!mounted || generation != _generation) return;
    setState(() => _shown = shown);
    if (shown is! _Found) _searchButton.requestFocus();
  }

  Future<void> _choose(SubtitleResult result) async {
    final l10n = context.l10n;
    final generation = ++_generation;
    setState(() => _shown = const _Searching());
    try {
      final text = await ref
          .read(subtitleSearchRepositoryProvider)
          .download(result);
      await widget.apply(result, text);
      if (mounted) Navigator.of(context).pop(result);
    } on RateLimitFailure {
      if (mounted && generation == _generation) {
        setState(() => _shown = _Problem(l10n.subtitleSearchLimit));
      }
    } on Failure {
      if (mounted && generation == _generation) {
        setState(() => _shown = _Problem(l10n.subtitleSearchDownloadFailed));
      }
    }
  }

  Future<void> _editTitle() async {
    final l10n = context.l10n;
    final title = await showTextEntry(
      context,
      title: l10n.subtitleSearchTitleField,
      initial: _query.title,
      physicalKeyboard: ref.read(physicalKeyboardProvider),
    );
    if (title == null || title.trim().isEmpty || !mounted) return;
    _query = _query.copyWith(title: title.trim());
    await _search();
  }

  Future<void> _pickNumber({required bool season}) async {
    final l10n = context.l10n;
    final current = (season ? _query.season : _query.episode) ?? 1;
    final count = current + 20;
    final choice = await showAeroMenu(
      context,
      title: season ? l10n.detailSeason(current) : l10n.detailEpisode(current),
      options: [
        for (var number = 1; number <= count; number++)
          season ? l10n.detailSeason(number) : l10n.detailEpisode(number),
      ],
    );
    if (choice == null || !mounted) return;
    _query = season
        ? _query.copyWith(season: () => choice + 1)
        : _query.copyWith(episode: () => choice + 1);
    await _search();
  }

  Future<void> _pickLanguage() async {
    final l10n = context.l10n;
    final appLanguage = ref.read(settingsProvider).languageCode;
    final languages = {appLanguage, ..._languages}.toList();
    final choice = await showAeroMenu(
      context,
      title: l10n.subtitleSearchLanguage,
      options: [
        for (final code in languages) languageName(code, appLanguage) ?? code,
      ],
    );
    if (choice == null || !mounted) return;
    _query = _query.copyWith(language: languages[choice]);
    await _search();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final appLanguage = ref.watch(settingsProvider).languageCode;
    final reason = widget.reason;
    final shown = _shown;
    return Center(
      child: SizedBox(
        width: 980,
        height: 600,
        child: GlassPanel(
          padding: const EdgeInsets.fromLTRB(28, 22, 28, 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l10n.playerSubtitlesSearch, style: AeroText.heading),
              if (reason != null) ...[
                const SizedBox(height: 6),
                Text(
                  reason,
                  style: AeroText.body.copyWith(color: AeroColors.foam),
                ),
              ],
              const SizedBox(height: 16),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  AeroButton(
                    label: _query.title,
                    icon: Icons.edit_rounded,
                    onSelect: _editTitle,
                  ),
                  if (_query.season != null)
                    AeroButton(
                      label: l10n.detailSeason(_query.season!),
                      onSelect: () => _pickNumber(season: true),
                    ),
                  if (_query.episode != null)
                    AeroButton(
                      label: l10n.detailEpisode(_query.episode!),
                      onSelect: () => _pickNumber(season: false),
                    ),
                  AeroButton(
                    label:
                        languageName(_query.language, appLanguage) ??
                        _query.language,
                    icon: Icons.translate_rounded,
                    onSelect: _pickLanguage,
                  ),
                  AeroButton(
                    label: l10n.subtitleSearchButton,
                    icon: Icons.search_rounded,
                    focusNode: _searchButton,
                    onSelect: _search,
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Expanded(
                child: switch (shown) {
                  _Searching() => AeroLoading(label: l10n.subtitleSearchBusy),
                  _Problem(:final message) => Center(
                    child: Text(
                      message,
                      style: AeroText.body,
                      textAlign: TextAlign.center,
                    ),
                  ),
                  _Found(:final results) => DpadCollection.vertical(
                    key: ValueKey(results),
                    autofocus: true,
                    itemCount: results.length,
                    itemExtent: 64,
                    onSelect: (index) => _choose(results[index]),
                    itemBuilder: (context, index, focused) => _ResultLine(
                      result: results[index],
                      focused: focused,
                      l10n: l10n,
                      appLanguage: appLanguage,
                    ),
                  ),
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Un sous-titre trouvé : sa version, et dessous sa langue, sa base et ce qui
/// le distingue.
class _ResultLine extends StatelessWidget {
  const _ResultLine({
    required this.result,
    required this.focused,
    required this.l10n,
    required this.appLanguage,
  });

  final SubtitleResult result;
  final bool focused;
  final AppLocalizations l10n;
  final String appLanguage;

  @override
  Widget build(BuildContext context) {
    final details = [
      languageName(result.language, appLanguage) ?? result.language,
      switch (result.source) {
        SubtitleSource.openSubtitles => 'OpenSubtitles',
        SubtitleSource.addic7ed => 'Addic7ed',
      },
      if (result.matchesVersion) l10n.subtitleSearchSameRate,
      if (result.hearingImpaired) l10n.subtitleSearchHearingImpaired,
    ].join(' · ');
    return FocusRow(
      focused: focused,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Row(
            children: [
              if (result.matchesVersion) ...[
                Icon(
                  Icons.check_circle_rounded,
                  size: 18,
                  color: rowInk(focused: focused, selected: true),
                ),
                const SizedBox(width: 6),
              ],
              Expanded(
                child: Text(
                  result.release.isEmpty ? '—' : result.release,
                  style: AeroText.body.copyWith(
                    color: rowInk(focused: focused, selected: false),
                    fontWeight: focused ? FontWeight.w600 : null,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            details,
            style: AeroText.caption.copyWith(
              color: rowSubtleInk(focused: focused),
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}

/// Réglage du décalage des sous-titres, par pas d'un dixième de seconde.
/// [onChanged] reçoit chaque nouvelle valeur, appliquée aussitôt.
/// [note] dit comment s'est passé le dernier recalage automatique.
Future<void> showSubtitleDelay(
  BuildContext context, {
  required Duration initial,
  required ValueChanged<Duration> onChanged,
  String? note,
}) => showAeroOverlay<void>(
  context,
  label: context.l10n.playerSubtitlesDelay,
  builder: (context) =>
      _SubtitleDelay(initial: initial, onChanged: onChanged, note: note),
);

const Duration _delayStep = Duration(milliseconds: 100);

class _SubtitleDelay extends StatefulWidget {
  const _SubtitleDelay({
    required this.initial,
    required this.onChanged,
    this.note,
  });

  final Duration initial;
  final ValueChanged<Duration> onChanged;
  final String? note;

  @override
  State<_SubtitleDelay> createState() => _SubtitleDelayState();
}

class _SubtitleDelayState extends State<_SubtitleDelay> {
  late Duration _delay = widget.initial;

  void _shift(Duration step) {
    setState(() => _delay += step);
    widget.onChanged(_delay);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final seconds = _delay.inMilliseconds / Duration.millisecondsPerSecond;
    // Virgule décimale, sauf en anglais.
    final number = seconds.toStringAsFixed(1);
    final value =
        '${seconds > 0 ? '+' : ''}'
        '${l10n.localeName == 'en' ? number : number.replaceAll('.', ',')} s';
    return Center(
      child: SizedBox(
        width: 620,
        child: GlassPanel(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(l10n.playerSubtitlesDelay, style: AeroText.heading),
              const SizedBox(height: 6),
              Text(
                l10n.subtitleDelayHint,
                style: AeroText.caption,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 18),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  AeroButton(
                    label: l10n.subtitleDelayEarlier,
                    icon: Icons.remove_rounded,
                    onSelect: () => _shift(-_delayStep),
                  ),
                  SizedBox(
                    width: 120,
                    child: Text(
                      value,
                      style: AeroText.title,
                      textAlign: TextAlign.center,
                    ),
                  ),
                  AeroButton(
                    label: l10n.subtitleDelayLater,
                    icon: Icons.add_rounded,
                    autofocus: true,
                    onSelect: () => _shift(_delayStep),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              AeroButton(
                label: l10n.subtitleDelayDone,
                onSelect: () => Navigator.of(context).pop(),
              ),
              if (widget.note case final note?) ...[
                const SizedBox(height: 14),
                Text(
                  note,
                  style: AeroText.caption,
                  textAlign: TextAlign.center,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
