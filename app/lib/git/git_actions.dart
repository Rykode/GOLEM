import 'package:material_ui/material_ui.dart';

import '../design/design.dart';
import '../motion/motion.dart';
import '../ui/controls/spin.dart';
import '../ui/core/i18n.dart';
import '../ui/core/interaction.dart';
import '../ui/core/tooltip.dart';
import '../ui/feedback/toast.dart';

String gitTr(String key, {num? count, Map<String, Object?> args = const {}}) => ghTr('git:$key', count: count, args: args);

bool isBusyError(Object error) => error is StateError && error.message == 'busy';

/// The argument of a busy key such as `switch:<name>`, or null when [busy] has another prefix.
String? gitBusyArg(String? busy, String prefix) => busy != null && busy.startsWith(prefix) ? busy.substring(prefix.length) : null;

/// Runs a controller operation and toasts [success] or the git error. Returns whether it succeeded;
/// a call refused because another operation is running is dropped silently.
Future<bool> gitAct(Future<void> Function() action, [String? success]) async {
  try {
    await action();
  } catch (e) {
    if (!isBusyError(e)) ghToasts.pushToast(GhToastType.error, '$e');
    return false;
  }
  if (success != null) ghToasts.pushToast(GhToastType.success, success);
  return true;
}

/// A small icon button for row actions; [hover] tints the glyph on hover or keyboard focus.
class GitIconAction extends StatelessWidget {
  const GitIconAction({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    required this.hover,
    this.spin = false,
    this.size = 3,
    this.pad = 1,
  });

  final String tooltip;
  final FaIconData icon;
  final VoidCallback? onPressed;
  final Color hover;
  final bool spin;
  final double size;
  final double pad;

  @override
  Widget build(BuildContext context) {
    final theme = GhTheme.of(context);
    return GhTooltip(
      message: tooltip,
      child: GhPressable(
        onPressed: onPressed,
        semanticLabel: tooltip,
        disabledOpacity: 0.4,
        borderRadius: BorderRadius.circular(theme.radiusSm),
        builder: (context, states) {
          Widget glyph = GhIcon(icon, size: theme.space(size), color: states.highlighted ? hover : theme.muted.withValues(alpha: 0.6));
          if (spin) glyph = GhSpinning(child: glyph);
          return GhAnimatedBox(
            padding: EdgeInsets.all(theme.space(pad)),
            color: states.highlighted ? theme.raised : theme.raised.withValues(alpha: 0),
            borderRadius: BorderRadius.circular(theme.radiusSm),
            child: glyph,
          );
        },
      ),
    );
  }
}

/// A pressable row whose [actions] appear on hover or when anything in the row has keyboard focus.
class GitHoverRow extends StatefulWidget {
  const GitHoverRow({
    super.key,
    required this.child,
    required this.actions,
    required this.onPressed,
    this.bordered = false,
    this.selected = false,
  });

  final Widget child;
  final List<Widget> actions;
  final VoidCallback onPressed;
  final bool bordered;
  final bool selected;

  @override
  State<GitHoverRow> createState() => _GitHoverRowState();
}

class _GitHoverRowState extends State<GitHoverRow> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final theme = GhTheme.of(context);
    final reveal = _hovered || _focused;
    final radius = widget.bordered ? BorderRadius.circular(theme.radiusItem) : BorderRadius.circular(theme.radiusSm);
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onFocusChange: (value) => setState(() => _focused = value),
        child: Stack(
          alignment: AlignmentDirectional.centerEnd,
          children: [
            GhPressable(
              onPressed: widget.onPressed,
              borderRadius: radius,
              builder: (context, states) => GhAnimatedBox(
                color: widget.selected
                    ? theme.accent.withValues(alpha: 0.14)
                    : reveal || states.highlighted
                    ? theme.raised.withValues(alpha: 0.6)
                    : (widget.bordered ? theme.base.withValues(alpha: 0.4) : theme.raised.withValues(alpha: 0)),
                borderRadius: radius,
                border: widget.bordered ? Border.all(color: theme.line.withValues(alpha: 0.6)) : null,
                padding: EdgeInsets.symmetric(horizontal: theme.space(2.5), vertical: theme.space(1.5)),
                child: widget.child,
              ),
            ),
            PositionedDirectional(
              end: theme.space(1.5),
              child: IgnorePointer(
                ignoring: !reveal,
                child: AnimatedOpacity(
                  opacity: reveal ? 1 : 0,
                  duration: GhMotion.of(context).css(GhDurations.color),
                  alwaysIncludeSemantics: true,
                  child: Container(
                    padding: EdgeInsets.all(theme.space(0.5)),
                    decoration: BoxDecoration(
                      color: theme.base.withValues(alpha: 0.8),
                      borderRadius: BorderRadius.circular(theme.radiusMd),
                    ),
                    child: Row(mainAxisSize: MainAxisSize.min, spacing: theme.space(0.5), children: widget.actions),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
