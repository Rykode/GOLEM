import 'package:material_ui/material_ui.dart';

import '../api/git.dart';
import '../design/design.dart';
import '../modals/diff_viewer_modal.dart' show DiffSkeleton;
import '../src/rust/api/types.dart';
import '../ui/reusables/segmented.dart';
import '../ui/feedback/modal_shell.dart';
import 'git_actions.dart' show gitTr;

/// Revision sentinels understood by `git_scene_diff`.
const String sceneRevIndex = ':0';
const String sceneRevWorktree = 'WORKTREE';

bool isSceneFile(String path) {
  final p = path.toLowerCase();
  return p.endsWith('.tscn') || p.endsWith('.tres');
}

/// Which view of a scene file the diff pane shows. Remembered for the session, so opening the next scene file keeps
/// the choice.
class SceneDiffMode {
  const SceneDiffMode._();

  static bool scene = true;
}

FaIconData sceneNodeIcon(String? type) {
  final t = (type ?? '').toLowerCase();
  if (t.isEmpty) return GhIcons.node;
  if (t.contains('sprite') || t.contains('texture') || t.contains('image')) return GhIcons.image;
  if (t.contains('camera')) return GhIcons.camera;
  if (t.contains('audio')) return GhIcons.music;
  if (t.contains('animation') || t.contains('video')) return GhIcons.film;
  if (t.contains('light')) return GhIcons.lightbulb;
  if (t.contains('collision') || t.contains('area') || t.contains('body')) return GhIcons.shield;
  if (t.contains('timer')) return GhIcons.clock;
  if (t.contains('tilemap') || t.contains('gridmap') || t.contains('container')) return GhIcons.layoutGrid;
  if (t.contains('mesh') || t.contains('3d') || t.contains('shape')) return GhIcons.cube;
  if (t.contains('script') || t.contains('shader')) return GhIcons.code;
  if (t.contains('particle')) return GhIcons.flame;
  return GhIcons.node;
}

/// Node paths, values and signal names are code: they read left to right even in an RTL layout, aligned to the start.
Widget _code(BuildContext context, Widget Function(TextAlign align) build) {
  final align = Directionality.of(context) == TextDirection.rtl ? TextAlign.right : TextAlign.left;
  return Directionality(textDirection: TextDirection.ltr, child: build(align));
}

Color _kindColor(GhTheme theme, {bool? added, bool? removed, bool accent = false}) {
  if (accent) return theme.accentBright;
  if (added == true) return theme.mintText;
  if (removed == true) return theme.dangerText;
  return theme.amberText;
}

String _nodeKindLabel(NodeChangeKind kind) => gitTr(switch (kind) {
  NodeChangeKind.added => 'scene_added',
  NodeChangeKind.removed => 'scene_removed',
  NodeChangeKind.renamed => 'scene_renamed',
  NodeChangeKind.moved => 'scene_moved',
  NodeChangeKind.changed => 'scene_changed',
});

String _changeKindLabel(ChangeKind kind) => gitTr(switch (kind) {
  ChangeKind.added => 'scene_added',
  ChangeKind.removed => 'scene_removed',
  ChangeKind.changed => 'scene_changed',
});

Color _nodeKindColor(GhTheme theme, NodeChangeKind kind) => switch (kind) {
  NodeChangeKind.added => theme.mintText,
  NodeChangeKind.removed => theme.dangerText,
  NodeChangeKind.renamed || NodeChangeKind.moved => theme.accentBright,
  NodeChangeKind.changed => theme.amberText,
};

Color _changeKindColor(GhTheme theme, ChangeKind kind) =>
    _kindColor(theme, added: kind == ChangeKind.added, removed: kind == ChangeKind.removed);

/// The scene-level diff of one file: nodes, resources and signal connections, grouped.
class SceneDiffView extends StatelessWidget {
  const SceneDiffView({super.key, required this.diff, this.embedded = false});

  final SceneDiff diff;

  /// Lays the cards out in a plain column, for a view inside another scrollable.
  final bool embedded;

  @override
  Widget build(BuildContext context) {
    final theme = GhTheme.of(context);
    final items = <Widget>[];
    void section(String key, int count) {
      items.add(_SectionTitle(title: gitTr(key), count: count));
    }

    if (diff.nodes.isNotEmpty) {
      section('scene_nodes', diff.nodes.length);
      for (final n in diff.nodes) {
        items.add(_NodeCard(change: n));
      }
    }
    if (diff.resources.isNotEmpty) {
      section('scene_resources', diff.resources.length);
      for (var i = 0; i < diff.resources.length; i++) {
        items.add(_ResourceCard(change: diff.resources[i], index: i));
      }
    }
    if (diff.connections.isNotEmpty) {
      section('scene_connections', diff.connections.length);
      for (var i = 0; i < diff.connections.length; i++) {
        items.add(_ConnectionCard(change: diff.connections[i], index: i));
      }
    }
    if (embedded) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: items);
    return ListView.builder(
      key: const ValueKey('scene-diff-list'),
      padding: EdgeInsetsDirectional.fromSTEB(theme.space(3), theme.space(2), theme.space(3), theme.space(4)),
      itemCount: items.length,
      itemBuilder: (context, i) => items[i],
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.title, required this.count});

  final String title;
  final int count;

  @override
  Widget build(BuildContext context) {
    final theme = GhTheme.of(context);
    return Padding(
      padding: EdgeInsetsDirectional.only(top: theme.space(2), bottom: theme.space(1.5)),
      child: Text(
        '$title ($count)',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.text(size: GhTextSize.x2s, weight: GhWeight.bold, color: theme.mutedText(0.7)),
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({super.key, required this.color, required this.children});

  final Color color;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = GhTheme.of(context);
    final radius = BorderRadius.circular(theme.radiusBtn);
    return Padding(
      padding: EdgeInsetsDirectional.only(bottom: theme.space(1.5)),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: theme.overlay,
          borderRadius: radius,
          border: Border.all(color: theme.line.withValues(alpha: 0.5)),
        ),
        child: ClipRRect(
          borderRadius: radius,
          child: Stack(
            children: [
              Padding(
                padding: EdgeInsetsDirectional.only(
                  start: theme.space(3) + 3,
                  end: theme.space(2.5),
                  top: theme.space(2),
                  bottom: theme.space(2),
                ),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: theme.space(1), children: children),
              ),
              PositionedDirectional(start: 0, top: 0, bottom: 0, width: 3, child: ColoredBox(color: color)),
            ],
          ),
        ),
      ),
    );
  }
}

class _TitleRow extends StatelessWidget {
  const _TitleRow({required this.icon, required this.title, required this.label, required this.color, required this.keyName});

  final FaIconData icon;
  final String title;
  final String label;
  final Color color;
  final String keyName;

  @override
  Widget build(BuildContext context) {
    final theme = GhTheme.of(context);
    return Row(
      spacing: theme.space(2),
      children: [
        GhIcon(icon, size: theme.space(3.5), color: color),
        Expanded(
          child: _code(
            context,
            (align) => Text(
              title,
              key: ValueKey(keyName),
              textAlign: align,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.text(size: GhTextSize.xs, weight: GhWeight.medium, mono: true, color: theme.ink),
            ),
          ),
        ),
        // The label keeps its natural width (capped), the path takes the rest.
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: theme.space(28)),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.text(size: GhTextSize.x2s, weight: GhWeight.medium, color: color),
          ),
        ),
      ],
    );
  }
}

class _Meta extends StatelessWidget {
  const _Meta(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = GhTheme.of(context);
    return _code(
      context,
      (align) => Text(
        text,
        textAlign: align,
        style: theme.text(size: GhTextSize.x2s, mono: true, color: theme.mutedText(0.6)),
      ),
    );
  }
}

class _PropLine extends StatelessWidget {
  const _PropLine({required this.change, required this.keyName});

  final PropChange change;
  final String keyName;

  @override
  Widget build(BuildContext context) {
    final theme = GhTheme.of(context);
    final mono = theme.text(size: GhTextSize.x2s, mono: true, color: theme.muted);
    final old = change.old;
    final value = change.new_;
    return _code(
      context,
      (align) => Text.rich(
        key: ValueKey(keyName),
        textAlign: align,
        TextSpan(
          style: mono,
          children: [
            TextSpan(
              text: change.key,
              style: mono.copyWith(color: theme.mutedText(0.75), fontWeight: FontWeight.w600),
            ),
            const TextSpan(text: '  '),
            if (old != null)
              TextSpan(
                text: old,
                style: mono.copyWith(color: theme.dangerText),
              ),
            if (old != null)
              TextSpan(
                text: ' → ',
                style: mono.copyWith(color: theme.mutedText(0.5)),
              ),
            if (old == null)
              TextSpan(
                text: '+ ',
                style: mono.copyWith(color: theme.mintText),
              ),
            if (value != null)
              TextSpan(
                text: value,
                style: mono.copyWith(color: theme.mintText),
              ),
            if (value == null)
              TextSpan(
                text: '∅',
                style: mono.copyWith(color: theme.mutedText(0.5)),
              ),
          ],
        ),
      ),
    );
  }
}

class _NodeCard extends StatelessWidget {
  const _NodeCard({required this.change});

  final NodeChange change;

  @override
  Widget build(BuildContext context) {
    final theme = GhTheme.of(context);
    final color = _nodeKindColor(theme, change.kind);
    final title = change.path == '.' ? change.name : change.path;
    final key = change.path;
    final meta = <String>[
      if (change.type != null) change.type!,
      if (change.instance != null) change.instance!,
      if (change.oldPath != null && change.oldPath != change.path)
        gitTr('scene_was', args: {'path': change.oldPath == '.' ? (change.oldName ?? '.') : change.oldPath}),
    ];
    return _Card(
      key: ValueKey('scene-node:$key'),
      color: color,
      children: [
        _TitleRow(
          icon: sceneNodeIcon(change.type),
          title: title,
          label: _nodeKindLabel(change.kind),
          color: color,
          keyName: 'scene-node-title:$key',
        ),
        if (meta.isNotEmpty) _Meta(meta.join('  ·  ')),
        for (final p in change.props) _PropLine(change: p, keyName: 'scene-prop:$key:${p.key}'),
      ],
    );
  }
}

class _ResourceCard extends StatelessWidget {
  const _ResourceCard({required this.change, required this.index});

  final ResChange change;
  final int index;

  @override
  Widget build(BuildContext context) {
    final theme = GhTheme.of(context);
    final color = _changeKindColor(theme, change.kind);
    final kindName = gitTr(switch (change.resKind) {
      ResKind.ext => 'scene_res_ext',
      ResKind.sub => 'scene_res_sub',
      ResKind.main => 'scene_res_main',
    });
    final title = change.path ?? (change.type ?? kindName);
    final meta = <String>[
      kindName,
      if (change.path != null && change.type != null) change.type! else if (change.path == null && change.id.isNotEmpty) change.id,
    ];
    final key = 'res$index';
    return _Card(
      key: ValueKey('scene-res:$key'),
      color: color,
      children: [
        _TitleRow(icon: GhIcons.cube, title: title, label: _changeKindLabel(change.kind), color: color, keyName: 'scene-res-title:$key'),
        _Meta(meta.join('  ·  ')),
        for (final p in change.props) _PropLine(change: p, keyName: 'scene-res-prop:$key:${p.key}'),
      ],
    );
  }
}

class _ConnectionCard extends StatelessWidget {
  const _ConnectionCard({required this.change, required this.index});

  final ConnChange change;
  final int index;

  @override
  Widget build(BuildContext context) {
    final theme = GhTheme.of(context);
    final color = _changeKindColor(theme, change.kind);
    final key = 'conn$index';
    return _Card(
      key: ValueKey('scene-conn:$key'),
      color: color,
      children: [
        _TitleRow(
          icon: GhIcons.plug,
          title: change.signal,
          label: _changeKindLabel(change.kind),
          color: color,
          keyName: 'scene-conn-title:$key',
        ),
        _Meta('${change.from} → ${change.to}  ·  ${change.method}()'),
        for (final p in change.props) _PropLine(change: p, keyName: 'scene-conn-prop:$key:${p.key}'),
      ],
    );
  }
}

/// A note above a text diff that stands in for a scene view that could not be built.
class SceneFallbackNote extends StatelessWidget {
  const SceneFallbackNote({super.key, required this.reason});

  final String reason;

  @override
  Widget build(BuildContext context) {
    final theme = GhTheme.of(context);
    return Container(
      key: const ValueKey('scene-fallback'),
      padding: EdgeInsetsDirectional.symmetric(horizontal: theme.space(4), vertical: theme.space(2.5)),
      decoration: BoxDecoration(
        color: theme.amberText.withValues(alpha: 0.08),
        border: Border(bottom: BorderSide(color: theme.line)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: theme.space(0.5),
        children: [
          Text(
            gitTr('scene_fallback'),
            style: theme.text(size: GhTextSize.x2s, color: theme.amberText),
          ),
          if (reason.isNotEmpty)
            Text(
              reason,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: theme.text(size: GhTextSize.x3s, mono: true, color: theme.mutedText(0.6)),
            ),
        ],
      ),
    );
  }
}

/// The "Scene | Text" switch above a scene file's diff.
class SceneModeBar extends StatelessWidget {
  const SceneModeBar({super.key, required this.scene, required this.onChanged});

  final bool scene;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = GhTheme.of(context);
    return Container(
      alignment: AlignmentDirectional.centerStart,
      padding: EdgeInsetsDirectional.symmetric(horizontal: theme.space(3), vertical: theme.space(1.5)),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: theme.line.withValues(alpha: 0.6))),
      ),
      child: GhSegmented(
        key: const ValueKey('scene-mode'),
        value: scene ? 'scene' : 'text',
        options: [ghSegment('scene', gitTr('scene_tab_scene')), ghSegment('text', gitTr('scene_tab_text'))],
        onChanged: (v) => onChanged(v == 'scene'),
      ),
    );
  }
}

/// Loads and shows the scene diff of [file] between two revisions. When the file cannot be read as a scene (or is too
/// large) it says so and shows [textBuilder] instead.
class SceneDiffBody extends StatefulWidget {
  const SceneDiffBody({
    super.key,
    required this.projectPath,
    required this.file,
    required this.revA,
    required this.revB,
    required this.textBuilder,
    this.revision = 0,
  });

  final String projectPath;
  final String file;
  final String revA;
  final String revB;
  final WidgetBuilder textBuilder;

  /// A change reloads the diff in place, without a loading flash.
  final int revision;

  @override
  State<SceneDiffBody> createState() => _SceneDiffBodyState();
}

class _SceneDiffBodyState extends State<SceneDiffBody> {
  SceneDiff? _diff;
  String? _error;
  int _token = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(SceneDiffBody old) {
    super.didUpdateWidget(old);
    if (old.projectPath != widget.projectPath || old.file != widget.file || old.revA != widget.revA || old.revB != widget.revB) {
      _diff = null;
      _load();
    } else if (old.revision != widget.revision) {
      _load();
    }
  }

  @override
  void dispose() {
    _token++;
    super.dispose();
  }

  void _load() {
    final token = ++_token;
    _error = null;
    GitApi.sceneDiff(widget.projectPath, widget.file, widget.revA, widget.revB).then(
      (diff) {
        if (!mounted || token != _token) return;
        setState(() => _diff = diff);
      },
      onError: (Object e) {
        if (!mounted || token != _token) return;
        setState(() => _error = '$e');
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = GhTheme.of(context);
    final diff = _diff;
    if (_error != null) {
      // The bridge never throws for a file it cannot read; this is a failed call. Same fallback as an unreadable scene.
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SceneFallbackNote(reason: _error!),
          Expanded(child: widget.textBuilder(context)),
        ],
      );
    }
    if (diff == null) return const SingleChildScrollView(child: DiffSkeleton());
    final reason = diff.fallbackReason;
    if (reason != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SceneFallbackNote(reason: reason),
          Expanded(child: widget.textBuilder(context)),
        ],
      );
    }
    if (diff.nodes.isEmpty && diff.resources.isEmpty && diff.connections.isEmpty) {
      return Center(
        child: Padding(
          padding: EdgeInsets.all(theme.space(5)),
          child: Text(
            key: const ValueKey('scene-empty'),
            gitTr('scene_no_changes'),
            textAlign: TextAlign.center,
            style: theme.text(size: GhTextSize.xs, color: theme.mutedText(0.6)),
          ),
        ),
      );
    }
    return SceneDiffView(diff: diff);
  }
}

/// The scene diff of one file in a modal, for a commit's changed file.
class SceneDiffModal extends StatefulWidget {
  const SceneDiffModal({
    super.key,
    required this.projectPath,
    required this.file,
    required this.revA,
    required this.revB,
    required this.textBuilder,
    required this.onClose,
  });

  final String projectPath;
  final String file;
  final String revA;
  final String revB;
  final WidgetBuilder textBuilder;
  final VoidCallback onClose;

  @override
  State<SceneDiffModal> createState() => _SceneDiffModalState();
}

class _SceneDiffModalState extends State<SceneDiffModal> {
  @override
  Widget build(BuildContext context) {
    final theme = GhTheme.of(context);
    return GhModalShell(
      icon: GhIcon(GhIcons.node, size: theme.space(5), color: theme.accentBright),
      title: widget.file,
      maxWidth: GhModalWidth.x3l,
      onClose: widget.onClose,
      bodyHeight: diffModalBodyHeightFor(context),
      child: SceneDiffBody(
        projectPath: widget.projectPath,
        file: widget.file,
        revA: widget.revA,
        revB: widget.revB,
        textBuilder: widget.textBuilder,
      ),
    );
  }
}

double diffModalBodyHeightFor(BuildContext context) => (MediaQuery.sizeOf(context).height * 0.88 - 96).clamp(160.0, 560.0);
