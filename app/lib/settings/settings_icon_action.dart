import 'package:material_ui/material_ui.dart';

import '../design/design.dart';
import '../ui/core/interaction.dart';
import '../ui/core/tooltip.dart';
import '../ui/core/ui_settings.dart';

class SettingsIconAction extends StatelessWidget {
  const SettingsIconAction({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    required this.radius,
    required this.box,
    required this.padding,
    required this.idle,
    this.tooltipSide,
  });

  final FaIconData icon;
  final String label;
  final VoidCallback? onPressed;
  final double radius;
  final double? box;
  final double padding;
  final Color idle;
  final GhSide? tooltipSide;

  @override
  Widget build(BuildContext context) {
    final theme = GhTheme.of(context);
    final shape = BorderRadius.circular(radius);
    return GhTooltip(
      message: label,
      side: tooltipSide,
      child: GhPressable(
        onPressed: onPressed,
        semanticLabel: label,
        borderRadius: shape,
        builder: (context, states) => GhAnimatedBox(
          width: box,
          height: box,
          alignment: Alignment.center,
          padding: box == null ? EdgeInsets.all(padding) : null,
          color: states.active ? theme.danger.withValues(alpha: 0.1) : theme.danger.withValues(alpha: 0),
          borderRadius: shape,
          child: GhIcon(icon, size: theme.space(3.5), color: states.active ? theme.danger : idle),
        ),
      ),
    );
  }
}
