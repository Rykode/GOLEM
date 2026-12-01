import 'package:material_ui/material_ui.dart';

import '../design/design.dart';
import '../ui/core/button.dart';
import '../ui/reusables/card_kit.dart';
import '../ui/reusables/modal_kit.dart';
import '../ui/shell/smooth_scroll.dart';
import 'git_actions.dart';
import 'git_controller.dart';

class GitMergeBanner extends StatelessWidget {
  const GitMergeBanner({super.key, required this.controller});

  final GitRepoController controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      if (!controller.merging) return const SizedBox.shrink();
      final theme = GhTheme.of(context);
      final locked = controller.busy != null;
      Widget resolve(String kind, String file, String label) => GhButton(
        onPressed: locked ? null : () => gitAct(() => controller.resolve(kind, file), gitTr('resolved_$kind')),
        label: label,
        variant: GhButtonVariant.outline,
        size: GhTextSize.x3s,
        paddingX: 2,
        paddingY: 1,
      );
      return GhAlertBox(
        tone: GhAlertTone.amber,
        padding: 2.5,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: theme.space(2),
          children: [
            Row(
              spacing: theme.space(2),
              children: [
                GhIcon(GhIcons.alertTriangle, size: theme.space(3.5), color: theme.amberText),
                Expanded(
                  child: Text(
                    gitTr('merge_in_progress'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.text(size: GhTextSize.xs, weight: GhWeight.semibold, color: theme.amberText),
                  ),
                ),
                if (controller.conflicts.isNotEmpty) GhBadge(label: '${controller.conflicts.length}', tone: GhTone.amber, mono: true),
              ],
            ),
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: theme.space(28)),
              child: GhScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: theme.space(2),
                  children: [
                    for (final file in controller.conflicts)
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: theme.space(1),
                        children: [
                          Text(
                            file,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.text(size: GhTextSize.x2s, mono: true, color: theme.ink),
                          ),
                          Wrap(
                            spacing: theme.space(1),
                            runSpacing: theme.space(1),
                            children: [
                              resolve('ours', file, gitTr('use_ours')),
                              resolve('theirs', file, gitTr('use_theirs')),
                              resolve('manual', file, gitTr('i_resolved')),
                            ],
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: GhButton(
                onPressed: locked ? null : () => gitAct(controller.abortMerge, gitTr('merge_aborted')),
                label: gitTr('abort_merge'),
                variant: GhButtonVariant.danger,
                size: GhTextSize.x3s,
                paddingX: 2.5,
                paddingY: 1.5,
              ),
            ),
          ],
        ),
      );
    },
  );
}
