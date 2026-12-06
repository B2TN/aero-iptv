import 'dart:async';

import 'package:flutter/material.dart' show Icons;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:iptv_domain/iptv_domain.dart';

import '../../../app/app_state.dart';
import '../../../design_system/components/aero_button.dart';
import '../../../design_system/components/aero_menu.dart';
import '../../../design_system/glass/glass_panel.dart';
import '../../../design_system/tokens/aero_tokens.dart';

/// Temps moyen entre le début de la voix et l'appui sur OK : reconnaître la
/// réplique, puis appuyer, télécommande comprise.
const Duration earReaction = Duration(milliseconds: 350);

/// Avance laissée pour lire la réplique avant qu'elle ne soit dite.
const Duration _lead = Duration(seconds: 3);

/// Une réplique attendue depuis plus longtemps est remplacée par la suivante,
/// tant que l'utilisateur n'en a pas choisi une lui-même.
const Duration _missed = Duration(seconds: 8);

const Duration _refresh = Duration(seconds: 1);

/// Synchronisation à l'oreille : une réplique à venir s'affiche, l'utilisateur
/// appuie sur OK quand il l'entend, et le décalage en découle.
///
/// [delay] est le décalage actuel, et [scale] la remise à l'échelle des
/// horaires. Retourne le nouveau décalage, ou `null` si l'utilisateur fait
/// retour.
Future<Duration?> showEarSync(
  BuildContext context, {
  required List<SubtitleCue> cues,
  required double scale,
  required Duration delay,
  required Duration position,
  required Future<Duration> Function() currentPosition,
}) => showAeroOverlay<Duration>(
  context,
  label: context.l10n.subtitleSyncByEar,
  builder: (context) => EarSyncPanel(
    cues: [
      for (final cue in cues)
        if (cue.text.trim().isNotEmpty) cue,
    ],
    scale: scale,
    delay: delay,
    position: position,
    currentPosition: currentPosition,
    onDone: (delay) => Navigator.of(context).pop(delay),
  ),
);

/// Contenu de [showEarSync], exposé pour les tests.
class EarSyncPanel extends StatefulWidget {
  const EarSyncPanel({
    required this.cues,
    required this.scale,
    required this.delay,
    required this.position,
    required this.currentPosition,
    required this.onDone,
    super.key,
  });

  final List<SubtitleCue> cues;
  final double scale;
  final Duration delay;
  final Duration position;
  final Future<Duration> Function() currentPosition;
  final ValueChanged<Duration> onDone;

  @override
  State<EarSyncPanel> createState() => _EarSyncPanelState();
}

class _EarSyncPanelState extends State<EarSyncPanel> {
  late int? _index = _upcoming(widget.position);

  /// L'utilisateur a choisi la réplique : elle ne change plus d'elle-même.
  bool _chosen = false;
  bool _applying = false;
  Timer? _refreshTimer;

  @override
  void initState() {
    super.initState();
    _refreshTimer = Timer.periodic(
      _refresh,
      (_) => unawaited(_followPlayback()),
    );
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    super.dispose();
  }

  /// Moment où la réplique s'affiche avec le décalage actuel.
  Duration _shownAt(SubtitleCue cue) => cue.start * widget.scale + widget.delay;

  /// Première réplique qui laisse le temps d'être lue avant d'être dite.
  int? _upcoming(Duration position) {
    for (final (index, cue) in widget.cues.indexed) {
      if (_shownAt(cue) >= position + _lead) return index;
    }
    return null;
  }

  Future<void> _followPlayback() async {
    final index = _index;
    if (_chosen || _applying || index == null) return;
    final position = await widget.currentPosition();
    if (!mounted || _chosen) return;
    if (_shownAt(widget.cues[index]) < position - _missed) {
      setState(() => _index = _upcoming(position));
    }
  }

  void _move(int step) {
    final count = widget.cues.length;
    if (count == 0) return;
    setState(() {
      _chosen = true;
      _index = ((_index ?? (step > 0 ? -1 : count)) + step).clamp(0, count - 1);
    });
  }

  Future<void> _heard() async {
    final index = _index;
    if (index == null || _applying) return;
    _applying = true;
    final heardAt = await widget.currentPosition() - earReaction;
    final start = widget.cues[index].start * widget.scale;
    final delay = Duration(
      milliseconds: ((heardAt - start).inMilliseconds / 10).round() * 10,
    );
    if (mounted) widget.onDone(delay);
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    // Même en arabe, → mène à la réplique suivante, comme la flèche dessinée.
    if (key == LogicalKeyboardKey.arrowLeft) {
      _move(-1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      _move(1);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final index = _index;
    final cues = widget.cues;
    String? textAt(int at) => at >= 0 && at < cues.length
        ? cues[at].text.replaceAll('\n', ' ')
        : null;
    return Center(
      child: SizedBox(
        width: 700,
        child: Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onKeyEvent: _onKey,
          child: GlassPanel(
            padding: const EdgeInsets.fromLTRB(28, 24, 28, 22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(l10n.subtitleSyncByEar, style: AeroText.heading),
                const SizedBox(height: 6),
                Text(
                  index == null ? l10n.subtitleEarNoCue : l10n.subtitleEarHint,
                  style: AeroText.caption,
                  textAlign: TextAlign.center,
                ),
                if (index != null) ...[
                  const SizedBox(height: 18),
                  _Neighbour(text: textAt(index - 1)),
                  const SizedBox(height: 10),
                  // ← à gauche et → à droite, comme les touches, même en
                  // arabe.
                  Row(
                    textDirection: TextDirection.ltr,
                    children: [
                      _Arrow(
                        icon: Icons.chevron_left_rounded,
                        enabled: index > 0,
                        onTap: () => _move(-1),
                      ),
                      Expanded(
                        child: Text(
                          cues[index].text,
                          key: const ValueKey('earLine'),
                          style: AeroText.title,
                          textAlign: TextAlign.center,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      _Arrow(
                        icon: Icons.chevron_right_rounded,
                        enabled: index < cues.length - 1,
                        onTap: () => _move(1),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  _Neighbour(text: textAt(index + 1)),
                  const SizedBox(height: 20),
                  AeroButton(
                    label: l10n.subtitleEarHeard,
                    icon: Icons.hearing_rounded,
                    autofocus: true,
                    onSelect: () => unawaited(_heard()),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    l10n.subtitleEarArrows,
                    style: AeroText.caption,
                    textAlign: TextAlign.center,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Réplique voisine, en retrait, pour se repérer dans le dialogue.
class _Neighbour extends StatelessWidget {
  const _Neighbour({required this.text});

  final String? text;

  @override
  // Une ligne vide garde sa hauteur : la réplique du milieu ne bouge pas.
  Widget build(BuildContext context) => Text(
    text ?? ' ',
    style: AeroText.body.copyWith(color: AeroColors.mist),
    textAlign: TextAlign.center,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
  );
}

/// Flèche cliquable à la souris ; au D-pad, ← et → font la même chose.
class _Arrow extends StatelessWidget {
  const _Arrow({
    required this.icon,
    required this.enabled,
    required this.onTap,
  });

  final IconData icon;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: enabled ? onTap : null,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Icon(
        icon,
        textDirection: TextDirection.ltr,
        size: 36,
        color: enabled
            ? AeroColors.aqua
            : AeroColors.mist.withValues(alpha: 0.3),
      ),
    ),
  );
}
