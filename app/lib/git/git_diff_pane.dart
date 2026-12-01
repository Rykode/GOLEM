import 'package:material_ui/material_ui.dart';

import '../api/git.dart';
import '../design/design.dart';
import '../logic/git_patch.dart';
import '../modals/diff_viewer_modal.dart' show DiffEmpty, DiffSkeleton;
import '../src/rust/api/types.dart';
import '../ui/core/i18n.dart';
import '../ui/core/tooltip.dart';
import '../ui/reusables/state_panel.dart';
import 'diff_body.dart';
import 'git_actions.dart';
import 'git_partial_stage.dart';
import 'scene_diff_view.dart';

/// The expanded sidebar's inline diff of one changed file. It shows one side of the file: the changes not staged yet,
/// or (with [staged]) what is staged. Hunks and lines can be ticked and moved to the other side.
class GitDiffPane extends StatefulWidget {
  const GitDiffPane({
    super.key,
    required this.projectPath,
    required this.file,
    this.staged = false,
    this.revision = 0,
    this.onStagePatch,
    this.enabled = true,
    this.sceneDiff = false,
  });

  final String projectPath;
  final GitChangedFile? file;

  /// Which side of the file is shown. A file with both staged and unstaged changes has two diffs.
  final bool staged;

  /// A change reloads the diff of the same file in place, without a loading flash.
  final int revision;

  /// Applies a patch to the index: stages it, or with `reverse` unstages it. Null turns the checkboxes off.
  final Future<void> Function(String patch, {required bool reverse})? onStagePatch;

  /// False while another git operation runs.
  final bool enabled;

  /// Shows `.tscn` / `.tres` files as a scene diff (nodes, resources, connections) with a Scene | Text switch.
  final bool sceneDiff;

  @override
  State<GitDiffPane> createState() => _GitDiffPaneState();
}

class _GitDiffPaneState extends State<GitDiffPane> {
  List<DiffRow> _rows = const [];
  ({int adds, int dels}) _counts = (adds: 0, dels: 0);
  bool _loading = false;
  String? _error;
  int _token = 0;
  int _fingerprint = 0;
  Set<int> _selection = const {};
  bool _selectionDropped = false;

  /// The token of the last diff load that finished, and the load the rows have to wait for after a patch was applied:
  /// until it lands the rows are the old diff, so the checkboxes stay off.
  int _loadedToken = 0;
  int _staleUntil = 0;

  bool get _stale => _loadedToken < _staleUntil;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(GitDiffPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.projectPath != widget.projectPath ||
        oldWidget.file?.path != widget.file?.path ||
        oldWidget.file?.status != widget.file?.status ||
        oldWidget.staged != widget.staged) {
      _load();
    } else if (oldWidget.revision != widget.revision && widget.file != null) {
      _load(silent: true);
    }
  }

  @override
  void dispose() {
    _token++;
    super.dispose();
  }

  void _load({bool silent = false}) {
    final file = widget.file;
    final token = ++_token;
    if (file == null) {
      _rows = const [];
      _error = null;
      _loading = false;
      _selection = const {};
      _selectionDropped = false;
      return;
    }
    _error = null;
    if (!silent) {
      _loading = true;
      _selection = const {};
      _selectionDropped = false;
    }
    GitApi.fileDiffSide(widget.projectPath, file.path, staged: widget.staged).then(
      (diff) {
        if (!mounted || token != _token) return;
        _loadedToken = token;
        final rows = buildDiffRows(diff);
        final fingerprint = diffFingerprint(rows);
        setState(() {
          // The same diff again keeps the ticks. A different one means the file changed under them, so they would
          // point at other lines: drop them and say so.
          if (_selection.isNotEmpty && fingerprint != _fingerprint) {
            _selection = const {};
            _selectionDropped = true;
          } else if (_selection.isNotEmpty) {
            _selectionDropped = false;
          }
          _fingerprint = fingerprint;
          _rows = rows;
          _counts = diffCounts(diff);
          _error = null;
          _loading = false;
        });
      },
      onError: (Object e) {
        if (!mounted || token != _token) return;
        _loadedToken = token;
        setState(() {
          _error = '$e';
          _loading = false;
        });
      },
    );
  }

  Future<void> _apply(GitChangedFile file) async {
    final apply = widget.onStagePatch;
    if (apply == null || _stale) return;
    final built = buildPatch(file, _rows, _selection, staged: widget.staged);
    final patch = built.patch;
    if (patch == null) return;
    final reverse = widget.staged;
    final path = file.path;
    final project = widget.projectPath;
    final tokenBefore = _token;
    final ok = await gitAct(() => apply(patch, reverse: reverse), gitTr(reverse ? 'partial_unstaged_ok' : 'partial_staged_ok'));
    if (!mounted) return;
    // The user may have opened another file or side while git worked; that load already reset the pane for it.
    if (widget.file?.path != path || widget.staged != reverse || widget.projectPath != project) return;
    if (ok) {
      // The rows still show the diff from before the patch: switch the boxes off until the new one is in.
      setState(() {
        _selection = const {};
        _selectionDropped = false;
        if (_token == tokenBefore) _load(silent: true);
        _staleUntil = _token;
      });
    } else {
      // The index or the file moved on. Read the diff again so the next try is on what is really there.
      _load(silent: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = GhTheme.of(context);
    final file = widget.file;
    if (file == null) {
      return Center(
        child: GhStatePanel.empty(title: ghTr('git:diff_select_file'), icon: GhIcons.code),
      );
    }
    final scene = widget.sceneDiff && isSceneFile(file.path);
    final showScene = scene && SceneDiffMode.scene;
    final refusal = _loading || _error != null || showScene ? null : partialRefusal(file, _rows, staged: widget.staged);
    final canPick = refusal == null && widget.onStagePatch != null && !_loading && _error == null && _rows.isNotEmpty && !showScene;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _header(theme, file),
        if (scene) SceneModeBar(scene: showScene, onChanged: (v) => setState(() => SceneDiffMode.scene = v)),
        if (_selectionDropped && !showScene) GitPartialNote(text: gitTr('partial_stale')),
        if (refusal != null && _rows.isNotEmpty) GitPartialNote(text: partialRefusalText(refusal)),
        Expanded(
          child: showScene
              ? SceneDiffBody(
                  projectPath: widget.projectPath,
                  file: file.path,
                  // The staged side is the index against HEAD; the unstaged side is the working tree against the index.
                  revA: widget.staged ? 'HEAD' : sceneRevIndex,
                  revB: widget.staged ? sceneRevIndex : sceneRevWorktree,
                  revision: widget.revision,
                  // An unreadable scene falls back to the plain text diff, in whatever state that is in.
                  textBuilder: (context) => _textBody(theme, null, false),
                )
              : _textBody(theme, refusal, canPick),
        ),
        if (canPick)
          GitPartialBar(
            count: _selection.length,
            staged: widget.staged,
            enabled: widget.enabled && !_stale,
            onApply: () => _apply(file),
            onClear: () => setState(() => _selection = const {}),
          ),
      ],
    );
  }

  Widget _textBody(GhTheme theme, PatchRefusal? refusal, bool canPick) {
    return _error != null
        ? Center(
            child: SingleChildScrollView(
              padding: EdgeInsets.all(theme.space(5)),
              child: GhStatePanel.error(compact: true, title: ghTr('view_error_title'), message: _error, onRetry: () => setState(_load)),
            ),
          )
        : _loading
        ? const SingleChildScrollView(child: DiffSkeleton())
        : _rows.isEmpty
        ? SingleChildScrollView(child: refusal == null ? const DiffEmpty() : GitPartialNote(text: partialRefusalText(refusal)))
        : CustomScrollView(
            slivers: [
              canPick
                  ? GitPartialDiffSliver(
                      rows: _rows,
                      selection: _selection,
                      enabled: widget.enabled && !_stale,
                      onChanged: (next) => setState(() {
                        _selection = closeSelection(_rows, next, staged: widget.staged);
                        _selectionDropped = false;
                      }),
                    )
                  : DiffBodySliver(rows: _rows),
            ],
          );
  }

  Widget _header(GhTheme theme, GitChangedFile file) {
    final status = file.status.trim();
    final raw = status.isEmpty ? ' ' : status[status.length - 1];
    final shown = file.status.length > 1 ? file.status[widget.staged ? 0 : 1] : raw;
    final ch = shown == '?' ? 'U' : (shown == ' ' ? raw : shown);
    final color = switch (ch) {
      'A' => theme.mintText,
      'D' => theme.dangerText,
      'M' => theme.amberText,
      _ => theme.mutedText(0.6),
    };
    final showCounts = !_loading && _error == null && _rows.isNotEmpty;
    return Container(
      height: theme.space(12),
      padding: EdgeInsets.symmetric(horizontal: theme.space(4)),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: theme.line)),
      ),
      child: Row(
        spacing: theme.space(2),
        children: [
          Text(
            ch,
            style: theme.text(size: GhTextSize.x2s, weight: GhWeight.bold, mono: true, color: color),
          ),
          Expanded(
            child: GhTooltip(
              message: file.path,
              child: Text(
                file.path,
                key: const ValueKey('git-diff-path'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.text(size: GhTextSize.xs, weight: GhWeight.medium, mono: true, color: theme.ink),
              ),
            ),
          ),
          Text(
            gitTr(widget.staged ? 'partial_side_staged' : 'partial_side_unstaged'),
            key: const ValueKey('git-diff-side'),
            maxLines: 1,
            style: theme.text(size: GhTextSize.x2s, weight: GhWeight.medium, color: theme.mutedText(0.6)),
          ),
          if (showCounts) ...[
            Text(
              '+${_counts.adds}',
              key: const ValueKey('git-diff-adds'),
              style: theme.text(size: GhTextSize.x2s, weight: GhWeight.medium, mono: true, color: theme.mintText),
            ),
            Text(
              '−${_counts.dels}',
              key: const ValueKey('git-diff-dels'),
              style: theme.text(size: GhTextSize.x2s, weight: GhWeight.medium, mono: true, color: theme.dangerText),
            ),
          ],
        ],
      ),
    );
  }
}
