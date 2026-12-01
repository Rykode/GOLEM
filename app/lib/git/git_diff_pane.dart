import 'package:material_ui/material_ui.dart';

import '../api/git.dart';
import '../design/design.dart';
import '../modals/diff_viewer_modal.dart' show DiffEmpty, DiffSkeleton;
import '../src/rust/api/types.dart';
import '../ui/core/i18n.dart';
import '../ui/core/tooltip.dart';
import '../ui/reusables/state_panel.dart';
import 'diff_body.dart';

/// The expanded sidebar's read-only inline diff of one changed file.
class GitDiffPane extends StatefulWidget {
  const GitDiffPane({super.key, required this.projectPath, required this.file, this.revision = 0});

  final String projectPath;
  final GitChangedFile? file;

  /// A change reloads the diff of the same file in place, without a loading flash.
  final int revision;

  @override
  State<GitDiffPane> createState() => _GitDiffPaneState();
}

class _GitDiffPaneState extends State<GitDiffPane> {
  List<DiffRow> _rows = const [];
  ({int adds, int dels}) _counts = (adds: 0, dels: 0);
  bool _loading = false;
  String? _error;
  int _token = 0;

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
        oldWidget.file?.status != widget.file?.status) {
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
      return;
    }
    _error = null;
    if (!silent) _loading = true;
    GitApi.fileDiff(widget.projectPath, file.path).then(
      (diff) {
        if (!mounted || token != _token) return;
        setState(() {
          _rows = buildDiffRows(diff);
          _counts = diffCounts(diff);
          _error = null;
          _loading = false;
        });
      },
      onError: (Object e) {
        if (!mounted || token != _token) return;
        setState(() {
          _error = '$e';
          _loading = false;
        });
      },
    );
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _header(theme, file),
        Expanded(
          child: _error != null
              ? Center(
                  child: SingleChildScrollView(
                    padding: EdgeInsets.all(theme.space(5)),
                    child: GhStatePanel.error(
                      compact: true,
                      title: ghTr('view_error_title'),
                      message: _error,
                      onRetry: () => setState(_load),
                    ),
                  ),
                )
              : _loading
              ? const SingleChildScrollView(child: DiffSkeleton())
              : _rows.isEmpty
              ? const SingleChildScrollView(child: DiffEmpty())
              : CustomScrollView(slivers: [DiffBodySliver(rows: _rows)]),
        ),
      ],
    );
  }

  Widget _header(GhTheme theme, GitChangedFile file) {
    final status = file.status.trim();
    final raw = status.isEmpty ? ' ' : status[status.length - 1];
    final ch = raw == '?' ? 'U' : raw;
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
