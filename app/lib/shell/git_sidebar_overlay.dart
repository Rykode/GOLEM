import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../design/design.dart';
import '../motion/presence.dart';
import '../src/rust/api/types.dart';
import '../ui/feedback/toast_host.dart';
import '../ui/shell/resize_knob.dart';

@immutable
class GitSidebarTarget {
  const GitSidebarTarget({required this.project, this.gitStatus});

  final Project project;
  final GitStatus? gitStatus;
}

abstract final class GitSidebarWidth {
  static const prefKey = 'new_ui_git_sidebar_width';
  static const double min = 280;
  static const double max = 560;
  static const double fallback = 320;

  static double clamp(double value) => value.clamp(min, max).toDouble();

  static double parse(String? stored) {
    final value = num.tryParse(stored ?? '');
    return clamp(value == null || value == 0 || value.isNaN ? fallback : value.toDouble());
  }

  static const double expandedDefault = 760;
  static const double expandedMin = 560;
  static const double expandedMaxFraction = 0.6;
  static const double expandMinWindow = 1100;
  static const expandedPrefKey = 'new_ui_git_sidebar_expanded_width';
  static const expandedFlagPrefKey = 'new_ui_git_sidebar_expanded';
  static const double minDiffPane = 280;

  static bool canExpand(double windowWidth) => windowWidth >= expandMinWindow;

  static double clampExpanded(double value, double windowWidth) {
    final upper = math.max(expandedMin, windowWidth * expandedMaxFraction);
    return value.clamp(expandedMin, upper).toDouble();
  }

  /// The saved expanded width. Without a [windowWidth] only the minimum applies, so the overlay's live clamp decides
  /// and a wide saved width survives a start in a small window.
  static double parseExpanded(String? stored, [double? windowWidth]) {
    final value = num.tryParse(stored ?? '');
    final parsed = value == null || value == 0 || value.isNaN ? expandedDefault : value.toDouble();
    return windowWidth == null ? math.max(parsed, expandedMin) : clampExpanded(parsed, windowWidth);
  }
}

/// What the overlay tells the sidebar about its current layout.
@immutable
class GitSidebarLayout {
  const GitSidebarLayout({
    this.expanded = false,
    this.canExpand = false,
    this.toggleExpand = _noop,
    this.listWidth = GitSidebarWidth.fallback,
  });

  static void _noop() {}

  /// True while the diff pane is shown beside the list.
  final bool expanded;

  /// False when the window is too narrow to expand.
  final bool canExpand;
  final VoidCallback toggleExpand;

  /// The width of the list column while expanded: the saved narrow width, kept clear of the diff pane.
  final double listWidth;
}

class GitSidebarOverlay extends StatefulWidget {
  const GitSidebarOverlay({
    super.key,
    required this.target,
    required this.initialWidth,
    required this.fixedKnob,
    required this.onClose,
    required this.onWidthCommitted,
    required this.builder,
    this.expanded = false,
    this.initialExpandedWidth = GitSidebarWidth.expandedDefault,
    this.onExpandedWidthCommitted,
    this.onExpandedChanged,
  });

  final GitSidebarTarget? target;
  final double initialWidth;
  final bool fixedKnob;
  final VoidCallback onClose;
  final ValueChanged<double> onWidthCommitted;
  final bool expanded;
  final double initialExpandedWidth;
  final ValueChanged<double>? onExpandedWidthCommitted;
  final ValueChanged<bool>? onExpandedChanged;
  final Widget Function(BuildContext context, GitSidebarTarget target, GitSidebarLayout layout) builder;

  @override
  State<GitSidebarOverlay> createState() => _GitSidebarOverlayState();
}

class _GitSidebarOverlayState extends State<GitSidebarOverlay> {
  late double _width = GitSidebarWidth.clamp(widget.initialWidth);
  late double _expandedWidth = widget.initialExpandedWidth;
  double _windowWidth = double.infinity;
  GitSidebarTarget? _shown;
  bool _dragging = false;
  bool _revealed = false;
  bool _edgeHovered = false;
  double? _knobY;
  Duration? _lastDown;
  double _startX = 0;
  double _startWidth = 0;

  @override
  void initState() {
    super.initState();
    _shown = widget.target;
  }

  @override
  void didUpdateWidget(GitSidebarOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.target != null) _shown = widget.target;
  }

  bool get _isExpanded => widget.expanded && GitSidebarWidth.canExpand(_windowWidth);

  /// The expanded width against the live window, so a window resize shrinks it.
  double get _liveExpanded => GitSidebarWidth.clampExpanded(_expandedWidth, _windowWidth);

  double get _currentWidth => _isExpanded ? _liveExpanded : _width;

  void _commit() {
    if (_isExpanded) {
      widget.onExpandedWidthCommitted?.call(_liveExpanded);
    } else {
      widget.onWidthCommitted(_width);
    }
  }

  void _reset() {
    setState(() {
      if (_isExpanded) {
        _expandedWidth = GitSidebarWidth.expandedDefault;
      } else {
        _width = GitSidebarWidth.fallback;
      }
      _knobY = null;
    });
    _commit();
  }

  void _toggleExpand() => widget.onExpandedChanged?.call(!widget.expanded);

  void _onDown(PointerDownEvent event) {
    final last = _lastDown;
    _lastDown = event.timeStamp;
    if (last != null && event.timeStamp - last < GhResizeKnob.doubleClickWindow) {
      _reset();
      return;
    }
    _startX = event.position.dx;
    _startWidth = _currentWidth;
    setState(() => _dragging = true);
  }

  void _finish() {
    setState(() => _dragging = false);
    _commit();
  }

  void _onStripMove(PointerMoveEvent event, double height, bool rtl) {
    if (_dragging) {
      if (event.buttons == 0) {
        _finish();
        return;
      }
      final delta = _startX - event.position.dx;
      final next = _startWidth + (rtl ? -delta : delta);
      setState(() {
        if (_isExpanded) {
          _expandedWidth = GitSidebarWidth.clampExpanded(next.roundToDouble(), _windowWidth);
        } else {
          _width = GitSidebarWidth.clamp(next.roundToDouble());
        }
      });
    }
  }

  void _onStripHover(PointerHoverEvent event, double height) {
    if (_dragging || widget.fixedKnob) return;
    setState(() => _knobY = GhResizeKnob.offsetFor(event.localPosition.dy, height));
  }

  void _onEnd() {
    if (_dragging) _finish();
  }

  void _onWrapperHover(PointerHoverEvent event, double width, double height, bool rtl) {
    if (_dragging || widget.fixedKnob) return;
    final x = event.localPosition.dx;
    final dist = rtl ? width - x : x;
    if (dist > GhResizeKnob.resetDistance) {
      if (_knobY != null) setState(() => _knobY = null);
      return;
    }
    if (dist <= GhResizeKnob.trackDistance) {
      setState(() => _knobY = GhResizeKnob.offsetFor(event.localPosition.dy, height));
    }
  }

  void _leave() => setState(() {
    _revealed = false;
    _knobY = null;
  });

  @override
  void dispose() {
    GhToastHost.endInset.value = 0;
    super.dispose();
  }

  /// Toasts sit beside the sidebar instead of over its commit bar, as far as the window leaves room for them.
  void _keepToastsClear(bool open, double sidebarWidth, double window, double inset) {
    final target = open ? math.max(0.0, math.min(sidebarWidth + inset, window - _toastRoom)) : 0.0;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) GhToastHost.endInset.value = target;
    });
  }

  static const double _toastRoom = 400;

  @override
  Widget build(BuildContext context) {
    final theme = GhTheme.of(context);
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final open = widget.target != null;
    final shown = _shown;
    final inset = theme.space(2);
    return LayoutBuilder(
      builder: (context, window) {
        _windowWidth = window.maxWidth;
        final expanded = _isExpanded;
        final width = _currentWidth;
        _keepToastsClear(open, width, window.maxWidth, inset);
        final layout = GitSidebarLayout(
          expanded: expanded,
          canExpand: GitSidebarWidth.canExpand(_windowWidth),
          toggleExpand: _toggleExpand,
          listWidth: math.min(_width, math.max(GitSidebarWidth.min, width - GitSidebarWidth.minDiffPane)),
        );
        return Stack(
          children: [
            Positioned.fill(
              child: IgnorePointer(
                ignoring: !open,
                child: GhPresence(
                  visible: open,
                  kind: GhPresenceKind.backdrop,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: widget.onClose,
                    child: const ColoredBox(color: GhScrims.panel),
                  ),
                ),
              ),
            ),
            if (shown != null)
              PositionedDirectional(
                top: inset,
                end: inset,
                bottom: inset,
                child: IgnorePointer(
                  ignoring: !open,
                  child: GhPresence(
                    visible: open,
                    kind: GhPresenceKind.panel,
                    onExited: () {
                      if (mounted && widget.target == null) setState(() => _shown = null);
                    },
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final height = constraints.maxHeight;
                        final overhang = theme.space(3.5);
                        return SizedBox(
                          width: width + overhang,
                          height: height,
                          child: Stack(
                            clipBehavior: Clip.none,
                            children: [
                              PositionedDirectional(
                                top: 0,
                                bottom: 0,
                                end: 0,
                                width: width,
                                child: MouseRegion(
                                  hitTestBehavior: HitTestBehavior.deferToChild,
                                  onEnter: (_) => setState(() => _revealed = true),
                                  onHover: (event) => _onWrapperHover(event, width, height, rtl),
                                  onExit: (_) => _leave(),
                                  child: Container(
                                    clipBehavior: Clip.antiAlias,
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(theme.radiusXl),
                                      boxShadow: GhShadows.xl2(Colors.black.withValues(alpha: 0.4)),
                                    ),
                                    child: widget.builder(context, shown, layout),
                                  ),
                                ),
                              ),
                              PositionedDirectional(
                                top: 0,
                                bottom: 0,
                                start: 0,
                                width: overhang * 2,
                                child: MouseRegion(
                                  cursor: SystemMouseCursors.resizeColumn,
                                  onEnter: (_) => setState(() {
                                    _revealed = true;
                                    _edgeHovered = true;
                                  }),
                                  onHover: (event) => _onStripHover(event, height),
                                  onExit: (_) => setState(() {
                                    _edgeHovered = false;
                                    _revealed = false;
                                    _knobY = null;
                                  }),
                                  child: Listener(
                                    behavior: HitTestBehavior.opaque,
                                    onPointerDown: _onDown,
                                    onPointerMove: (event) => _onStripMove(event, height, rtl),
                                    onPointerUp: (_) => _onEnd(),
                                    onPointerCancel: (_) => _onEnd(),
                                    child: Semantics(
                                      container: true,
                                      child: GhResizeKnob(
                                        visible: _dragging || _revealed,
                                        dragging: _dragging,
                                        hovered: _edgeHovered,
                                        offsetY: _knobY != null && !widget.fixedKnob ? _knobY! : 0,
                                        width: width,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
