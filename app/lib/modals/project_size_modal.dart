import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../api/projects.dart';
import '../design/design.dart';
import '../logic/project_sort.dart' show stableSorted;
import '../src/rust/api/types.dart';
import '../ui/core/i18n.dart';
import '../ui/core/interaction.dart';
import '../ui/feedback/modal_shell.dart';
import '../ui/reusables/modal_kit.dart';

const _folderGlyph = FaIconData(
  'hero',
  'folder-solid',
  20,
  20,
  'M2 4.5A2.5 2.5 0 0 1 4.5 2h2.879a1.5 1.5 0 0 1 1.06.44l1.122 1.12A1.5 1.5 0 0 0 10.62 4H15.5A2.5 2.5 0 0 1 18 6.5v.5H2v-2.5ZM2 8.5V15a2.5 2.5 0 0 0 2.5 2.5h11A2.5 2.5 0 0 0 18 15V8.5H2Z',
);

const _fileGlyph = FaIconData(
  'hero',
  'document-solid',
  20,
  20,
  'M4.5 2A1.5 1.5 0 0 0 3 3.5v13A1.5 1.5 0 0 0 4.5 18h11a1.5 1.5 0 0 0 1.5-1.5V6.621a1.5 1.5 0 0 0-.44-1.06l-3.12-3.122A1.5 1.5 0 0 0 12.378 2H4.5Z',
);

String formatTreeSize(int bytes) {
  if (bytes == 0) return '';
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024) return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
}

class SizeTreeNode {
  SizeTreeNode({required this.name, required this.path, required this.isDir, required this.size});

  final String name;
  final String path;
  final bool isDir;
  int size;
  List<SizeTreeNode> children = [];
}

List<SizeTreeNode> buildSizeTree(List<ProjectFileEntry> entries) {
  final root = <SizeTreeNode>[];
  final map = <String, SizeTreeNode>{};
  for (final e in entries) {
    final parts = e.path.split('/').where((p) => p.isNotEmpty).toList();
    var current = root;
    var accumulated = '';
    for (var i = 0; i < parts.length; i++) {
      accumulated = accumulated.isEmpty ? parts[i] : '$accumulated/${parts[i]}';
      final isLast = i == parts.length - 1;
      var node = map[accumulated];
      if (node == null) {
        node = SizeTreeNode(
          name: parts[i],
          path: accumulated + (e.isDir && isLast ? '/' : ''),
          isDir: isLast ? e.isDir : true,
          size: isLast ? e.size.toInt() : 0,
        );
        map[accumulated] = node;
        current.add(node);
      }
      current = node.children;
    }
  }
  int calc(SizeTreeNode node) {
    if (!node.isDir) return node.size;
    var total = 0;
    for (final child in node.children) {
      total += calc(child);
    }
    node.size = total;
    return total;
  }

  void sort(List<SizeTreeNode> nodes, void Function(List<SizeTreeNode>) assign) {
    final sorted = stableSorted(nodes, (a, b) {
      if (a.isDir != b.isDir) return a.isDir ? -1 : 1;
      return b.size - a.size;
    });
    assign(sorted);
    for (final n in sorted) {
      if (n.children.isNotEmpty) sort(n.children, (list) => n.children = list);
    }
  }

  for (final node in root) {
    calc(node);
  }
  var result = root;
  sort(root, (list) => result = list);
  return result;
}

class ProjectSizeModal extends StatefulWidget {
  const ProjectSizeModal({super.key, required this.projectPath, required this.onClose});

  final String projectPath;
  final VoidCallback onClose;

  @override
  State<ProjectSizeModal> createState() => _ProjectSizeModalState();
}

/// The category labels the core reports, as translation keys. Anything else is shown as reported.
const _categoryKeys = {
  'Scripts': 'project_size_cat_scripts',
  'C# Scripts': 'project_size_cat_csharp',
  'Scenes': 'project_size_cat_scenes',
  'Resources': 'project_size_cat_resources',
  'Themes': 'project_size_cat_themes',
  'Images': 'project_size_cat_images',
  'Audio': 'project_size_cat_audio',
  '3D Models': 'project_size_cat_models',
  'Shaders': 'project_size_cat_shaders',
  'Engine Files': 'project_size_cat_engine',
  'Imports': 'project_size_cat_imports',
  'Other': 'project_size_cat_other',
};

/// Categories shown as their own segment; the smaller ones are folded into "Other".
const _maxSegments = 6;

class _Segment {
  const _Segment(this.label, this.size, this.color);

  final String label;
  final int size;
  final Color color;
}

class _ProjectSizeModalState extends State<ProjectSizeModal> {
  List<SizeTreeNode> _tree = const [];
  ProjectSizeInfo? _info;
  bool _empty = true;
  bool _loading = true;
  String? _error;
  Set<String> _collapsed = {};

  static const _tabular = [FontFeature.tabularFigures()];

  @override
  void initState() {
    super.initState();
    // The breakdown by file type is a nice-to-have: the tree alone is enough to show the modal.
    Future<ProjectSizeInfo>.sync(() => ProjectsApi.getSize(widget.projectPath)).then((info) {
      if (mounted) setState(() => _info = info);
    }, onError: (Object _) {});
    ProjectsApi.getFileTree(widget.projectPath).then(
      (entries) {
        if (!mounted) return;
        setState(() {
          _tree = buildSizeTree(entries);
          _empty = entries.isEmpty;
          _collapsed = {
            for (final e in entries)
              if (e.isDir) e.path,
          };
          _loading = false;
        });
      },
      onError: (Object e) {
        if (mounted) {
          setState(() {
            _error = '$e';
            _loading = false;
          });
        }
      },
    );
  }

  void _toggle(String path) => setState(() {
    if (!_collapsed.remove(path)) _collapsed.add(path);
  });

  int get _treeTotal => _tree.fold<int>(0, (sum, node) => sum + node.size);

  int _countFiles(List<SizeTreeNode> nodes) => nodes.fold<int>(0, (sum, n) => sum + (n.isDir ? _countFiles(n.children) : 1));

  String _size(int bytes) => bytes == 0 ? '0 B' : formatTreeSize(bytes);

  String _percent(int part, int total) {
    if (total <= 0 || part <= 0) return '0%';
    final value = part / total * 100;
    return value < 1 ? '<1%' : '${value.round()}%';
  }

  String _categoryLabel(String label) {
    final key = _categoryKeys[label];
    return key == null ? label : ghTr(key);
  }

  List<_Segment> _segments(GhTheme theme) {
    final info = _info;
    if (info == null) return const [];
    final sorted = [...info.categories]..sort((a, b) => b.size.compareTo(a.size));
    final shown = <_Segment>[];
    var rest = 0;
    for (final c in sorted) {
      final size = c.size.toInt();
      if (size <= 0) continue;
      if (shown.length < _maxSegments && c.label != 'Other') {
        shown.add(_Segment(_categoryLabel(c.label), size, colorFromHex(categoryColors[shown.length % categoryColors.length])));
      } else {
        rest += size;
      }
    }
    if (rest > 0) shown.add(_Segment(ghTr('project_size_cat_other'), rest, theme.mutedText(0.7)));
    return shown;
  }

  // ---- summary ---------------------------------------------------------------------------------

  Widget _summary(GhTheme theme) {
    final tr = context.tr.common;
    final total = _info != null ? _info!.totalSize.toInt() : _treeTotal;
    final files = _info != null ? _info!.fileCount.toInt() : _countFiles(_tree);
    final segments = _segments(theme);
    final segmentTotal = segments.fold<int>(0, (sum, s) => sum + s.size);
    return Container(
      padding: EdgeInsets.all(theme.space(5)),
      decoration: BoxDecoration(
        color: theme.raised,
        borderRadius: BorderRadius.circular(theme.radiusCard),
        border: Border.all(color: theme.line.withValues(alpha: 0.7)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: theme.space(4),
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: theme.space(1.5),
                  children: [
                    Text(
                      tr.project_size_total,
                      style: theme.text(size: GhTextSize.xs, weight: GhWeight.semibold, color: theme.mutedText(0.85)),
                    ),
                    Text(
                      _size(total),
                      style: theme
                          .text(size: GhTextSize.x3l, weight: GhWeight.bold, color: theme.ink, letterSpacingEm: -0.02)
                          .copyWith(fontFeatures: _tabular),
                    ),
                  ],
                ),
              ),
              Text(
                ghTr('file_count', count: files),
                style: theme.text(size: GhTextSize.xs, color: theme.mutedText(0.8)).copyWith(fontFeatures: _tabular),
              ),
            ],
          ),
          if (segments.isNotEmpty) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: SizedBox(
                height: theme.space(2),
                child: Row(
                  spacing: 2,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final s in segments)
                      Expanded(
                        flex: math.max(1, (s.size / segmentTotal * 1000).round()),
                        child: ColoredBox(color: s.color),
                      ),
                  ],
                ),
              ),
            ),
            Wrap(
              spacing: theme.space(4),
              runSpacing: theme.space(2),
              children: [
                for (final s in segments)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: theme.space(1.5),
                    children: [
                      Container(
                        width: theme.space(2),
                        height: theme.space(2),
                        decoration: BoxDecoration(color: s.color, borderRadius: BorderRadius.circular(theme.space(0.5))),
                      ),
                      Text(
                        s.label,
                        style: theme.text(size: GhTextSize.xs, color: theme.mutedText(0.9)),
                      ),
                      Text(
                        '${_size(s.size)} · ${_percent(s.size, segmentTotal)}',
                        style: theme.text(size: GhTextSize.xs, color: theme.mutedText(0.65)).copyWith(fontFeatures: _tabular),
                      ),
                    ],
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  // ---- tree ------------------------------------------------------------------------------------

  List<Widget> _rows(GhTheme theme, List<SizeTreeNode> nodes, int depth, int parentSize) {
    final tr = context.tr.common;
    final rows = <Widget>[];
    for (final node in nodes) {
      final collapsed = _collapsed.contains(node.path);
      final hasChildren = node.children.isNotEmpty;
      final color = depth == 0 ? theme.ink : theme.muted;
      final share = parentSize <= 0 ? 0.0 : (node.size / parentSize).clamp(0.0, 1.0);
      rows.add(
        _HoverRow(
          key: ValueKey(node.path),
          padding: EdgeInsetsDirectional.only(
            start: depth * 16.0 + 8,
            end: theme.space(2),
            top: theme.space(1.25),
            bottom: theme.space(1.25),
          ),
          child: Row(
            spacing: theme.space(2),
            children: [
              if (hasChildren)
                GhPressable(
                  onPressed: () => _toggle(node.path),
                  semanticLabel: collapsed ? tr.expand : tr.collapse,
                  builder: (context, states) => Padding(
                    padding: EdgeInsets.all(theme.space(0.5)),
                    child: Transform.flip(
                      flipX: collapsed && Directionality.of(context) == TextDirection.rtl,
                      child: GhIcon(
                        collapsed ? GhIcons.chevronRight : GhIcons.chevronDown,
                        size: theme.space(3),
                        color: states.active ? theme.ink : theme.muted,
                      ),
                    ),
                  ),
                )
              else
                SizedBox(width: theme.space(4)),
              GhIcon(
                node.isDir ? _folderGlyph : _fileGlyph,
                size: theme.space(3),
                color: node.isDir ? theme.accentBright.withValues(alpha: 0.75) : theme.mutedText(0.6),
              ),
              Expanded(
                child: Text(
                  node.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.text(size: GhTextSize.xs, weight: depth == 0 ? GhWeight.medium : GhWeight.normal, color: color),
                ),
              ),
              if (node.size > 0) ...[
                // Share of the folder it sits in: a flat bar, so large entries stand out at a glance.
                SizedBox(
                  width: theme.space(14),
                  height: 3,
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: DecoratedBox(
                          decoration: BoxDecoration(color: theme.line.withValues(alpha: 0.7), borderRadius: BorderRadius.circular(999)),
                        ),
                      ),
                      FractionallySizedBox(
                        widthFactor: share,
                        heightFactor: 1,
                        child: DecoratedBox(
                          decoration: BoxDecoration(color: theme.accent.withValues(alpha: 0.7), borderRadius: BorderRadius.circular(999)),
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(
                  width: theme.space(16),
                  child: Text(
                    formatTreeSize(node.size),
                    textAlign: TextAlign.end,
                    style: theme.text(size: GhTextSize.x3s, mono: true, color: theme.mutedText(0.75)),
                  ),
                ),
              ],
            ],
          ),
        ),
      );
      if (hasChildren && !collapsed) rows.addAll(_rows(theme, node.children, depth + 1, node.size));
    }
    return rows;
  }

  @override
  Widget build(BuildContext context) {
    final theme = GhTheme.of(context);
    final tr = context.tr.common;
    Widget centered(Widget child) => Padding(
      padding: EdgeInsets.symmetric(vertical: theme.space(10)),
      child: Center(child: child),
    );
    final Widget body;
    if (_loading) {
      body = centered(
        Row(
          mainAxisSize: MainAxisSize.min,
          spacing: theme.space(2),
          children: [
            GhSpinnerIcon(size: 3, color: theme.muted),
            Text(
              tr.project_size_scanning,
              style: theme.text(size: GhTextSize.sm, color: theme.muted),
            ),
          ],
        ),
      );
    } else if (_error != null) {
      body = centered(
        Text(
          _error!,
          style: theme.text(size: GhTextSize.sm, color: theme.dangerText),
        ),
      );
    } else if (_empty) {
      body = centered(
        Text(
          tr.project_size_empty,
          style: theme.text(size: GhTextSize.sm, color: theme.muted),
        ),
      );
    } else {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: theme.space(4),
        children: [
          _summary(theme),
          Container(
            padding: EdgeInsets.all(theme.space(2)),
            decoration: BoxDecoration(
              color: theme.raised,
              borderRadius: BorderRadius.circular(theme.radiusCard),
              border: Border.all(color: theme.line.withValues(alpha: 0.7)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(theme.space(3), theme.space(2), theme.space(3), theme.space(2)),
                  child: Text(
                    tr.project_size_contents,
                    style: theme.text(size: GhTextSize.xs, weight: GhWeight.semibold, color: theme.mutedText(0.85)),
                  ),
                ),
                ..._rows(theme, _tree, 0, _treeTotal),
              ],
            ),
          ),
        ],
      );
    }
    return GhModalShell(
      icon: GhIcon(GhIcons.hardDrive, size: theme.space(5), color: theme.accentBright),
      title: tr.project_size,
      maxWidth: GhModalWidth.lg,
      onClose: widget.onClose,
      child: Padding(padding: EdgeInsets.all(theme.space(6)), child: body),
    );
  }
}

class _HoverRow extends StatefulWidget {
  const _HoverRow({super.key, required this.padding, required this.child});

  final EdgeInsetsGeometry padding;
  final Widget child;

  @override
  State<_HoverRow> createState() => _HoverRowState();
}

class _HoverRowState extends State<_HoverRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = GhTheme.of(context);
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GhAnimatedBox(
        color: _hovered ? theme.overlay.withValues(alpha: 0.7) : theme.overlay.withValues(alpha: 0),
        borderRadius: BorderRadius.circular(theme.radiusItem),
        padding: widget.padding,
        child: widget.child,
      ),
    );
  }
}
