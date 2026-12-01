import 'package:material_ui/material_ui.dart';

import '../design/design.dart';
import '../src/rust/api/types.dart';
import '../ui/core/button.dart';
import '../ui/core/i18n.dart';
import '../ui/feedback/confirm_dialog.dart';
import '../ui/feedback/modal_shell.dart';
import '../ui/feedback/toast.dart';
import '../ui/shell/smooth_scroll.dart';
import 'git_actions.dart';
import 'git_controller.dart';
import 'git_tags_section.dart' show InputBox;

Future<void> showGitRemotesModal(BuildContext context, {required GitRepoController controller}) =>
    showGhModal<void>(context, (modal) => GitRemotesModal(controller: controller, onClose: () => Navigator.of(modal).pop()));

/// Lists the remotes with their URLs and lets the user add, rename, re-point and remove them. Validation lives in
/// the core; a refusal is shown under the form, never swallowed.
class GitRemotesModal extends StatefulWidget {
  const GitRemotesModal({super.key, required this.controller, required this.onClose});

  final GitRepoController controller;
  final VoidCallback onClose;

  @override
  State<GitRemotesModal> createState() => _GitRemotesModalState();
}

class _GitRemotesModalState extends State<GitRemotesModal> {
  final TextEditingController _newName = TextEditingController();
  final TextEditingController _newUrl = TextEditingController();
  List<RemoteDetail>? _remotes;
  String? _loadError;
  String? _error;
  late String _path;

  GitRepoController get _git => widget.controller;

  @override
  void initState() {
    super.initState();
    _path = widget.controller.path;
    _newName.addListener(_changed);
    _newUrl.addListener(_changed);
    _git.addListener(_onController);
    _load();
  }

  /// The controller is reused when the project changes, so the list, the half-typed form and any refusal belong to
  /// the old project and are dropped before the new one is read.
  void _onController() {
    if (_path == _git.path) return;
    _path = _git.path;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _newName.clear();
      _newUrl.clear();
      setState(() {
        _remotes = null;
        _loadError = null;
        _error = null;
      });
      _load();
    });
  }

  @override
  void dispose() {
    _git.removeListener(_onController);
    _newName.dispose();
    _newUrl.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    final path = _git.path;
    try {
      final value = await _git.remoteDetails();
      if (!mounted || path != _git.path) return;
      setState(() {
        _remotes = value;
        _loadError = null;
      });
    } catch (e) {
      if (mounted && path == _git.path) setState(() => _loadError = '$e');
    }
  }

  /// Runs one change. A refusal stays visible under the list; the list is read again either way.
  Future<bool> _run(Future<void> Function() action, String success) async {
    if (_git.busy != null) return false;
    setState(() => _error = null);
    try {
      await action();
    } catch (e) {
      if (!isBusyError(e) && mounted) setState(() => _error = '$e');
      await _load();
      return false;
    }
    if (mounted) setState(() => _error = null);
    ghToasts.pushToast(GhToastType.success, success);
    await _load();
    return true;
  }

  Future<void> _add() async {
    final name = _newName.text;
    final url = _newUrl.text;
    if (await _run(() => _git.addRemote(name.trim(), url.trim()), gitTr('remote_added')) && mounted) {
      _newName.clear();
      _newUrl.clear();
    }
  }

  Future<bool> _save(RemoteDetail remote, String name, String url) => _run(() async {
    var current = remote.name;
    if (name != remote.name) {
      await _git.renameRemote(current, name);
      current = name;
    }
    if (url != remote.url) {
      try {
        await _git.setRemoteUrl(current, url);
      } catch (_) {
        // The rename already happened; put the old name back so a refused URL does not leave a half-applied edit.
        if (current != remote.name) await _git.renameRemote(current, remote.name).catchError((Object _) {});
        rethrow;
      }
    }
  }, gitTr('remote_updated'));

  Future<void> _remove(RemoteDetail remote) async {
    if (_git.busy != null) return;
    final ok = await showGhConfirmDialog(
      context,
      title: gitTr('remote_remove_title', args: {'remote': remote.name}),
      description: gitTr('remote_remove_desc'),
      confirmLabel: gitTr('remote_remove'),
      variant: GhConfirmVariant.danger,
    );
    if (!ok || !mounted) return;
    await _run(() => _git.removeRemote(remote.name), gitTr('remote_removed'));
  }

  Widget _addForm(GhTheme theme, bool idle) {
    final canAdd = idle && _newName.text.trim().isNotEmpty && _newUrl.text.trim().isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: theme.space(1.5),
      children: [
        Text(
          gitTr('remote_add'),
          style: theme.text(size: GhTextSize.xs, weight: GhWeight.semibold, color: theme.ink),
        ),
        InputBox(controller: _newName, placeholder: gitTr('remote_name_placeholder'), enabled: idle),
        InputBox(controller: _newUrl, placeholder: gitTr('remote_url_placeholder'), mono: true, enabled: idle, onSubmitted: (_) => _add()),
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: GhButton(
            key: const ValueKey('git-remote-add'),
            onPressed: canAdd ? _add : null,
            label: gitTr('remote_add'),
            variant: GhButtonVariant.primary,
            size: GhTextSize.x3s,
            paddingX: 2.5,
            paddingY: 1,
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = GhTheme.of(context);
    final remotes = _remotes;
    return GhModalShell(
      icon: GhIcon(GhIcons.cloud, size: theme.space(5), color: theme.accent),
      title: gitTr('remotes_title'),
      maxWidth: GhModalWidth.md,
      onClose: widget.onClose,
      child: ListenableBuilder(
        listenable: _git,
        builder: (context, _) {
          final idle = _git.busy == null;
          return Padding(
            padding: EdgeInsets.fromLTRB(theme.space(6), 0, theme.space(6), theme.space(6)),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: theme.space(4),
              children: [
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: theme.space(80)),
                  child: GhScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: theme.space(3),
                      children: [
                        if (_loadError != null)
                          Text(
                            _loadError!,
                            style: theme.text(size: GhTextSize.xs, color: theme.dangerText),
                          )
                        else if (remotes == null)
                          Text(
                            ghTr('loading'),
                            style: theme.text(size: GhTextSize.xs, color: theme.mutedText(0.6)),
                          )
                        else if (remotes.isEmpty)
                          Text(
                            gitTr('remotes_empty'),
                            style: theme.text(size: GhTextSize.xs, color: theme.mutedText(0.6)),
                          )
                        else
                          for (final remote in remotes)
                            _RemoteRow(
                              key: ValueKey('git-remote-${remote.name}|${remote.url}'),
                              remote: remote,
                              idle: idle,
                              onSave: (name, url) => _save(remote, name, url),
                              onRemove: () => _remove(remote),
                            ),
                      ],
                    ),
                  ),
                ),
                if (_error != null)
                  Text(
                    _error!,
                    key: const ValueKey('git-remote-error'),
                    style: theme.text(size: GhTextSize.xs, color: theme.dangerText),
                  ),
                _addForm(theme, idle),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _RemoteRow extends StatefulWidget {
  const _RemoteRow({super.key, required this.remote, required this.idle, required this.onSave, required this.onRemove});

  final RemoteDetail remote;
  final bool idle;
  final Future<bool> Function(String name, String url) onSave;
  final VoidCallback onRemove;

  @override
  State<_RemoteRow> createState() => _RemoteRowState();
}

class _RemoteRowState extends State<_RemoteRow> {
  late final TextEditingController _name = TextEditingController(text: widget.remote.name);
  late final TextEditingController _url = TextEditingController(text: widget.remote.url);

  @override
  void initState() {
    super.initState();
    _name.addListener(_changed);
    _url.addListener(_changed);
  }

  @override
  void dispose() {
    _name.dispose();
    _url.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  bool get _dirty => _name.text.trim() != widget.remote.name || _url.text.trim() != widget.remote.url;

  @override
  Widget build(BuildContext context) {
    final theme = GhTheme.of(context);
    final name = widget.remote.name;
    final canSave = widget.idle && _dirty && _name.text.trim().isNotEmpty && _url.text.trim().isNotEmpty;
    return Container(
      padding: EdgeInsets.all(theme.space(2.5)),
      decoration: BoxDecoration(
        color: theme.base.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(theme.radiusItem),
        border: Border.all(color: theme.line.withValues(alpha: 0.6)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: theme.space(1.5),
        children: [
          InputBox(controller: _name, placeholder: gitTr('remote_name'), enabled: widget.idle),
          InputBox(controller: _url, placeholder: gitTr('remote_url'), mono: true, enabled: widget.idle),
          Row(
            spacing: theme.space(1.5),
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              GhButton(
                key: ValueKey('git-remote-remove-$name'),
                onPressed: widget.idle ? widget.onRemove : null,
                label: gitTr('remote_remove'),
                variant: GhButtonVariant.danger,
                size: GhTextSize.x3s,
                paddingX: 2.5,
                paddingY: 1,
              ),
              GhButton(
                key: ValueKey('git-remote-save-$name'),
                onPressed: canSave ? () => widget.onSave(_name.text.trim(), _url.text.trim()) : null,
                label: gitTr('remote_save'),
                variant: GhButtonVariant.primary,
                size: GhTextSize.x3s,
                paddingX: 2.5,
                paddingY: 1,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
