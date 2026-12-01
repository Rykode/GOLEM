import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/opener.dart';
import '../design/design.dart';
import '../src/rust/api/types.dart';
import '../ui/controls/text_input.dart';
import '../ui/core/i18n.dart';
import '../ui/core/interaction.dart';
import '../ui/core/tooltip.dart';
import '../ui/core/ui_settings.dart' show GhSide;
import '../ui/feedback/toast.dart';
import '../ui/reusables/modal_kit.dart';
import 'git_actions.dart';
import 'git_controller.dart';

/// The commit composer pinned under the Changes list: the primary remote, the message and the Commit button.
class GitCommitBar extends StatefulWidget {
  const GitCommitBar({super.key, required this.controller, required this.message, required this.onCommit});

  final GitRepoController controller;
  final TextEditingController message;

  /// Commits [message], or offers a pull request on a protected branch.
  final VoidCallback onCommit;

  @override
  State<GitCommitBar> createState() => _GitCommitBarState();
}

class _GitCommitBarState extends State<GitCommitBar> {
  late bool _hasMessage = widget.message.text.trim().isNotEmpty;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_changed);
    widget.message.addListener(_messageChanged);
  }

  @override
  void didUpdateWidget(GitCommitBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_changed);
      widget.controller.addListener(_changed);
    }
    if (oldWidget.message != widget.message) {
      oldWidget.message.removeListener(_messageChanged);
      widget.message.addListener(_messageChanged);
      _messageChanged();
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_changed);
    widget.message.removeListener(_messageChanged);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  /// Only the empty / not empty switch changes what is drawn, so typing does not rebuild the bar per keystroke.
  void _messageChanged() {
    final has = widget.message.text.trim().isNotEmpty;
    if (has == _hasMessage) return;
    _hasMessage = has;
    _changed();
  }

  bool get _canCommit => _hasMessage && widget.controller.busy == null;

  @override
  Widget build(BuildContext context) {
    final theme = GhTheme.of(context);
    final git = widget.controller;
    final committing = git.busy == 'commit' || git.busy == 'commit-pr';
    final protected = git.branchProtected;
    final remote = git.remotesLoading ? null : git.remotes.firstOrNull;
    final branch = gitBusyArg(git.busy, 'switch:') ?? git.currentBranchName;
    final tooltip = protected
        ? gitTr('protected_branch_tooltip', args: {'branch': branch})
        : _hasMessage
        ? gitTr('commit')
        : ghTr('git_commit_placeholder');
    return Container(
      padding: EdgeInsetsDirectional.fromSTEB(theme.space(3), theme.space(2.5), theme.space(3), theme.space(3)),
      decoration: BoxDecoration(
        color: theme.raised,
        border: Border(top: BorderSide(color: theme.line)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: theme.space(2),
        children: [
          if (remote != null)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: GitRemoteLink(remote: remote),
            ),
          GhTextInput(
            key: const ValueKey('git-commit-message'),
            controller: widget.message,
            maxLines: 3,
            minLines: 3,
            size: GhTextSize.xs,
            placeholder: ghTr('git_commit_placeholder'),
            semanticLabel: ghTr('git_commit_placeholder'),
            background: theme.base.withValues(alpha: 0.5),
            borderColor: theme.outline.withValues(alpha: 0.5),
            focusBorderColor: theme.accentDim,
            borderRadius: BorderRadius.circular(theme.radiusItem),
            padding: EdgeInsets.symmetric(horizontal: theme.space(2.5), vertical: theme.space(2)),
            onKeyEvent: (node, event) {
              final keyboard = HardwareKeyboard.instance;
              if (event is KeyDownEvent &&
                  event.logicalKey == LogicalKeyboardKey.enter &&
                  (keyboard.isControlPressed || keyboard.isMetaPressed)) {
                if (_canCommit) widget.onCommit();
                return KeyEventResult.handled;
              }
              return KeyEventResult.ignored;
            },
          ),
          GhTooltip(
            key: const ValueKey('git-commit-button'),
            message: tooltip,
            side: GhSide.top,
            child: GhBusyButton(
              onPressed: _canCommit ? widget.onCommit : null,
              busy: committing,
              expand: true,
              icon: protected ? GhIcons.lock : GhIcons.check,
              label: committing ? gitTr('committing') : gitTr('commit'),
            ),
          ),
        ],
      ),
    );
  }
}

/// Opens a remote's web page. [showName] is off where the repository name is already on screen.
class GitRemoteLink extends StatelessWidget {
  const GitRemoteLink({super.key, required this.remote, this.showName = false});

  final GitRemoteInfo remote;
  final bool showName;

  @override
  Widget build(BuildContext context) {
    final theme = GhTheme.of(context);
    void open() => OpenerApi.openUrl(remote.webUrl).catchError((Object e) => ghToasts.pushToast(GhToastType.error, '$e'));
    return GhTooltip(
      message: remote.webUrl,
      child: GhPressable(
        onPressed: open,
        semanticLabel: remote.repoName,
        borderRadius: BorderRadius.circular(theme.radiusItem),
        builder: (context, states) => GhAnimatedBox(
          color: states.highlighted ? theme.base.withValues(alpha: 0.6) : theme.base.withValues(alpha: 0),
          borderRadius: BorderRadius.circular(theme.radiusItem),
          padding: EdgeInsets.symmetric(horizontal: theme.space(1.5), vertical: theme.space(1)),
          child: Row(
            mainAxisSize: showName ? MainAxisSize.max : MainAxisSize.min,
            spacing: theme.space(1.5),
            children: [
              ProviderBadge(webUrl: remote.webUrl),
              if (showName)
                Expanded(
                  child: Text(
                    remote.repoName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.text(size: GhTextSize.x2s, weight: GhWeight.medium, color: theme.ink),
                  ),
                ),
              GhIcon(GhIcons.externalLink, size: theme.space(3), color: states.highlighted ? theme.ink : theme.mutedText(0.6)),
            ],
          ),
        ),
      ),
    );
  }
}

class ProviderBadge extends StatelessWidget {
  const ProviderBadge({super.key, required this.webUrl});

  final String webUrl;

  @override
  Widget build(BuildContext context) {
    final theme = GhTheme.of(context);
    final (label, color) = webUrl.contains('gitlab.com')
        ? ('GitLab', theme.amberText)
        : webUrl.contains('github.com')
        ? ('GitHub', theme.ink)
        : ('', theme.muted);
    if (label.isEmpty) return GhIcon(GhIcons.gitBranch, size: theme.space(3), color: theme.mutedText(0.6));
    return Container(
      padding: EdgeInsets.symmetric(horizontal: theme.space(1.5), vertical: theme.space(0.5)),
      decoration: BoxDecoration(
        color: color.withValues(alpha: label == 'GitHub' ? 0.1 : 0.15),
        borderRadius: BorderRadius.circular(theme.radiusMd),
      ),
      child: Text(
        label,
        style: theme.text(size: GhTextSize.x4s, weight: GhWeight.semibold, color: color),
      ),
    );
  }
}
