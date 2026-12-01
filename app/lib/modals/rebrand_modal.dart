import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../design/design.dart';
import '../motion/presence.dart';
import '../rebrand/rebrand.dart';
import '../ui/core/interaction.dart';
import '../ui/feedback/modal_events.dart';
import '../ui/feedback/modal_shell.dart';
import '../ui/shell/smooth_scroll.dart';

// Plain English on purpose (a temporary announcement, not translated). The panel follows the theme surface; the blue hero and
// the vote buttons use fixed brand colors that stay readable on both light and dark themes.

const _amber = Color(0xFFFFB347);
const _mint = Color(0xFF4ADE80);
const _heroColor = Color(0xFF3574F0);
const _logoAsset = 'assets/brand/godotden-logo.png';
const _likeColors = [Color(0xFF0EA371), Color(0xFF047857)];
const _dislikeColors = [Color(0xFFF43F5E), Color(0xFFBE123C)];

/// Heading accents are light on dark surfaces, so they switch to darker shades on light themes to stay readable.
bool _isLight(GhTheme theme) => theme.surface.computeLuminance() > 0.5;
Color _amberFor(GhTheme theme) => _isLight(theme) ? const Color(0xFFB45309) : _amber;
Color _mintFor(GhTheme theme) => _isLight(theme) ? const Color(0xFF15803D) : _mint;

class RebrandModal extends StatefulWidget {
  const RebrandModal({super.key, required this.onClose, required this.onVote});

  final VoidCallback onClose;

  /// Called once with [Rebrand.likeId] or [Rebrand.dislikeId]. The buttons lock after the first vote.
  final ValueChanged<String> onVote;

  @override
  State<RebrandModal> createState() => _RebrandModalState();
}

class _RebrandModalState extends State<RebrandModal> {
  final FocusScopeNode _scope = FocusScopeNode(debugLabel: 'RebrandModal');
  ModalRoute<Object?>? _route;
  bool _counted = false;
  bool _released = false;
  FocusNode? _returnFocus;
  String? _vote;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
    if (_counted) return;
    _counted = true;
    _returnFocus = GhModalReturnFocus.maybeOf(context) ?? FocusManager.instance.primaryFocus;
    scheduleMicrotask(() => GhModalEvents.openDialogs.value += 1);
    _route?.popped.then((_) => _release());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _scope.requestFocus();
    });
  }

  void _release() {
    if (_released) return;
    _released = true;
    scheduleMicrotask(() {
      final value = GhModalEvents.openDialogs.value;
      GhModalEvents.openDialogs.value = value > 0 ? value - 1 : 0;
    });
    final target = _returnFocus;
    if (target != null) {
      scheduleMicrotask(() {
        if (target.context?.mounted == true && target.canRequestFocus) target.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _release();
    _scope.dispose();
    super.dispose();
  }

  void _close() {
    final route = _route;
    if (route != null && !route.isCurrent) return;
    widget.onClose();
  }

  void _castVote(String vote) {
    if (_vote != null) return;
    setState(() => _vote = vote);
    widget.onVote(vote);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.escape) {
      _close();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final theme = GhTheme.of(context);
    final viewport = MediaQuery.sizeOf(context);
    final pad = theme.space(4);
    return DefaultTextStyle(
      style: theme.text(),
      child: Stack(
        fit: StackFit.expand,
        children: [
          GestureDetector(behavior: HitTestBehavior.opaque, onTap: _close, child: const ColoredBox(color: GhScrims.modal)),
          Padding(
            padding: EdgeInsets.all(pad),
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: 580, maxHeight: viewport.height * 0.9 - pad * 2),
                child: Semantics(
                  scopesRoute: true,
                  namesRoute: true,
                  explicitChildNodes: true,
                  label: Rebrand.headline,
                  child: FocusScope(
                    node: _scope,
                    onKeyEvent: _onKey,
                    child: FocusTraversalGroup(
                      policy: WidgetOrderTraversalPolicy(),
                      child: GhPresenceLayerView(layer: GhPresenceSpecs.modalPanel, child: _panel(theme)),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _panel(GhTheme theme) {
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: theme.surface,
        borderRadius: BorderRadius.circular(theme.radiusModal),
        boxShadow: GhShadows.xl2(),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(padding: EdgeInsets.all(theme.space(2)), child: _hero(theme)),
          Flexible(child: GhScrollView(child: _body(theme))),
          _footer(theme),
        ],
      ),
    );
  }

  Widget _hero(GhTheme theme) {
    return Container(
      height: 150,
      decoration: BoxDecoration(color: _heroColor, borderRadius: BorderRadius.circular(theme.radiusItem)),
      child: Center(
        child: Padding(padding: EdgeInsets.symmetric(horizontal: theme.space(8)), child: _names(theme)),
      ),
    );
  }

  Widget _names(GhTheme theme) {
    final rtl = Directionality.of(context) == TextDirection.rtl;
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: theme.space(7),
        children: [
          Text(Rebrand.oldName, style: theme.text(size: GhTextSize.x2l, weight: GhWeight.bold, color: Colors.white)),
          Transform.flip(
            flipX: rtl,
            child: const CustomPaint(size: Size(30, 24), painter: _ArrowPainter()),
          ),
          Image.asset(_logoAsset, height: 52, semanticLabel: Rebrand.newName, filterQuality: FilterQuality.high),
        ],
      ),
    );
  }

  Widget _body(GhTheme theme) {
    return Padding(
      padding: EdgeInsets.fromLTRB(theme.space(6), theme.space(4), theme.space(6), theme.space(4)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: theme.space(3.5),
        children: [
          Text(
            Rebrand.headline,
            style: theme.text(size: GhTextSize.lg, weight: GhWeight.semibold, color: theme.ink, lineHeight: 1.35),
          ),
          _Point(color: _amberFor(theme), title: Rebrand.whyTitle, body: Rebrand.why),
          _Point(color: _mintFor(theme), title: Rebrand.sameTitle, body: Rebrand.same),
          _voteBlock(theme),
        ],
      ),
    );
  }

  Widget _voteBlock(GhTheme theme) {
    final vote = _vote;
    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(theme.space(4)),
      decoration: BoxDecoration(
        color: theme.overlay,
        borderRadius: BorderRadius.circular(theme.radiusItem),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: theme.space(3),
        children: [
          Semantics(
            liveRegion: true,
            child: Text(
              vote == null ? Rebrand.voteQuestion : Rebrand.voteThanks,
              style: theme.text(size: GhTextSize.sm, weight: GhWeight.medium, color: vote == null ? theme.ink : _mintFor(theme)),
            ),
          ),
          Row(
            spacing: theme.space(3),
            children: [
              Expanded(
                child: _VoteButton(
                  id: Rebrand.likeId,
                  label: 'Like',
                  icon: GhIcons.heart,
                  colors: _likeColors,
                  vote: vote,
                  onPressed: () => _castVote(Rebrand.likeId),
                ),
              ),
              Expanded(
                child: _VoteButton(
                  id: Rebrand.dislikeId,
                  label: 'Dislike',
                  icon: GhIcons.circleX,
                  colors: _dislikeColors,
                  vote: vote,
                  onPressed: () => _castVote(Rebrand.dislikeId),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _footer(GhTheme theme) {
    final radius = BorderRadius.circular(theme.radiusBtn);
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: theme.line)),
      ),
      child: Padding(
        padding: EdgeInsets.all(theme.space(4)),
        child: Align(
          alignment: AlignmentDirectional.centerEnd,
          child: GhPressable(
            key: const ValueKey('rebrand-got-it'),
            onPressed: _close,
            borderRadius: radius,
            semanticLabel: 'Got it',
            builder: (context, states) => AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              padding: EdgeInsets.symmetric(horizontal: theme.space(6), vertical: theme.space(2.5)),
              decoration: BoxDecoration(
                borderRadius: radius,
                color: states.active ? theme.raised : theme.raised.withValues(alpha: 0.4),
                border: Border.all(color: theme.outline.withValues(alpha: 0.5)),
              ),
              child: Text(
                'Got it',
                style: theme.text(size: GhTextSize.sm, weight: GhWeight.semibold, color: theme.ink),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ArrowPainter extends CustomPainter {
  const _ArrowPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final y = size.height / 2;
    canvas.drawLine(Offset(1.5, y), Offset(size.width - 1.5, y), paint);
    canvas.drawPath(
      Path()
        ..moveTo(size.width * 0.56, 1.5)
        ..lineTo(size.width - 1.5, y)
        ..lineTo(size.width * 0.56, size.height - 1.5),
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _Point extends StatelessWidget {
  const _Point({required this.color, required this.title, required this.body});

  final Color color;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final theme = GhTheme.of(context);
    return Container(
      width: double.infinity,
      padding: EdgeInsetsDirectional.only(start: theme.space(3.5)),
      decoration: BoxDecoration(
        border: BorderDirectional(start: BorderSide(color: color, width: 3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: theme.space(1),
        children: [
          Text(
            title,
            style: theme.text(size: GhTextSize.sm, weight: GhWeight.semibold, color: color),
          ),
          Text(
            body,
            style: theme.text(size: GhTextSize.xs, color: theme.muted, lineHeight: 1.65),
          ),
        ],
      ),
    );
  }
}

class _VoteButton extends StatelessWidget {
  const _VoteButton({required this.id, required this.label, required this.icon, required this.colors, required this.vote, required this.onPressed});

  final String id;
  final String label;
  final FaIconData icon;
  final List<Color> colors;
  final String? vote;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = GhTheme.of(context);
    final radius = BorderRadius.circular(theme.radiusBtn);
    final selected = vote == id;
    final locked = vote != null;
    // Stays enabled after a vote (the handler ignores repeats) so GhPressable does not dim the chosen button.
    return GhPressable(
      key: ValueKey('rebrand-vote:$id'),
      onPressed: onPressed,
      cursor: locked ? SystemMouseCursors.basic : null,
      selected: selected,
      borderRadius: radius,
      semanticLabel: label,
      excludeChildSemantics: true,
      builder: (context, states) {
        final raised = !locked && states.active;
        return AnimatedOpacity(
          duration: const Duration(milliseconds: 200),
          opacity: locked && !selected ? 0.3 : 1,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            curve: Curves.easeOut,
            transform: Matrix4.translationValues(0, raised ? -2 : 0, 0),
            padding: EdgeInsets.symmetric(vertical: theme.space(3)),
            decoration: BoxDecoration(
              borderRadius: radius,
              gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: colors),
              border: Border.all(color: selected ? Colors.white : Colors.white.withValues(alpha: 0.0), width: 2),
              boxShadow: raised ? [BoxShadow(color: Colors.black.withValues(alpha: 0.28), blurRadius: 8, offset: const Offset(0, 5))] : const [],
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              spacing: theme.space(2),
              children: [
                GhIcon(icon, size: 16, color: Colors.white),
                Text(
                  label,
                  style: theme.text(size: GhTextSize.sm, weight: GhWeight.semibold, color: Colors.white),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

Future<void> showRebrandModal(BuildContext context, {required ValueChanged<String> onVote}) => showGhModal<void>(
  context,
  (modal) => RebrandModal(onClose: () => Navigator.of(modal).pop(), onVote: onVote),
);
