import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../api/git_auth.dart';
import '../../api/opener.dart';
import '../../api/settings.dart';
import '../../design/design.dart';
import '../../logic/locale.dart';
import '../../logic/settings_copy.dart';
import '../../modals/restore_progress_modal.dart';
import '../../src/rust/api/types.dart';
import '../../state/projects.dart';
import '../../state/settings.dart';
import '../../ui/controls/text_input.dart';
import '../../ui/controls/toggle.dart';
import '../../ui/core/i18n.dart';
import '../../ui/core/interaction.dart';
import '../../ui/feedback/modal_shell.dart';
import '../../ui/feedback/toast.dart';
import '../../ui/overlays/dropdown.dart';
import '../../ui/overlays/menu.dart';
import '../../versions/version_settings.dart';
import '../settings_icon_action.dart';
import '../settings_parts.dart';
import 'cli_tool_section.dart';
import 'onyx_setting.dart';
import 'settings_buttons.dart';

String _ts(String key, {Map<String, Object?> args = const {}}) => ghTr('settings:$key', args: args);

void _toastError(Object error) => ghToasts.reportError(error);

class IntegrationsSettings extends ConsumerStatefulWidget {
  const IntegrationsSettings({super.key});

  @override
  ConsumerState<IntegrationsSettings> createState() => _IntegrationsSettingsState();
}

class _IntegrationsSettingsState extends ConsumerState<IntegrationsSettings> {
  GitAuthState? _gitAuth;
  String? _syncBusy;
  String? _syncMessage;
  bool _syncFailed = false;
  String? _syncUrl;
  String? _lastPushedAt;
  final _manualGistUrl = TextEditingController();
  bool _manualPullBusy = false;

  @override
  void initState() {
    super.initState();
    _refreshGitAuth();
    SettingsApi.gistSyncGetInfo().then((info) {
      if (!mounted || info == null) return;
      setState(() {
        _syncUrl = info.gistUrl;
        _lastPushedAt = _formatPushed(info.pushedAt) ?? _lastPushedAt;
      });
    }, onError: (Object _) {});
    for (final controller in [_manualGistUrl]) {
      controller.addListener(_rebuild);
    }
  }

  void _rebuild() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    for (final controller in [_manualGistUrl]) {
      controller.dispose();
    }
    super.dispose();
  }

  String? _formatPushed(String iso) {
    if (iso.isEmpty) return null;
    final date = DateTime.tryParse(iso);
    return date == null ? null : formatLocaleDateTime(date.toLocal());
  }

  Future<void> _refreshGitAuth() async {
    try {
      final state = await GitAuthApi.getState();
      if (mounted) setState(() => _gitAuth = state);
    } catch (_) {}
  }

  void _save(AppSettings Function(AppSettings current) change) {
    final current = ref.read(settingsProvider).value;
    if (current == null) return;
    ref.read(settingsProvider.notifier).save(change(current)).ignore();
  }

  Future<void> _syncPush() async {
    setState(() {
      _syncBusy = 'push';
      _syncMessage = null;
      _syncFailed = false;
    });
    try {
      final result = await SettingsApi.gistSyncPush();
      if (!mounted) return;
      setState(() {
        _syncUrl = result.gistUrl;
        _lastPushedAt = _formatPushed(result.pushedAt);
        _syncMessage = _ts('sync_push_done');
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _syncMessage = settingsErrorText(e);
          _syncFailed = true;
        });
      }
    } finally {
      if (mounted) setState(() => _syncBusy = null);
    }
  }

  void _openRestore() {
    showGhModal<void>(context, (modal) => RestoreProgressModal(onClose: () => Navigator.of(modal).pop())).ignore();
  }

  Future<void> _manualPull() async {
    final url = _manualGistUrl.text.trim();
    if (url.isEmpty || _manualPullBusy) return;
    setState(() {
      _manualPullBusy = true;
      _syncMessage = null;
      _syncFailed = false;
    });
    try {
      await SettingsApi.gistSyncSaveGistUrl(url);
      final info = await SettingsApi.gistSyncGetInfo();
      if (!mounted) return;
      if (info != null) setState(() => _syncUrl = info.gistUrl);
      _openRestore();
    } catch (e) {
      if (mounted) {
        setState(() {
          _syncMessage = settingsErrorText(e);
          _syncFailed = true;
        });
      }
    } finally {
      if (mounted) setState(() => _manualPullBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = GhTheme.of(context);
    final settings = ref.watch(settingsProvider).value;
    if (settings == null) return const SizedBox.shrink();
    final github = _gitAuth?.github;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: theme.space(3),
      children: [
        if (github != null)
          SettingsSubsection(
            id: 'integrations-sync',
            titleWidget: _iconTitle(theme, GhIcons.cloudArrowDown, _ts('sync_title')),
            searchText: '${_ts('sync_title')} ${_ts('sync_push_btn')} ${_ts('sync_pull_btn')}',
            child: _sync(theme),
          ),
        SettingsSubsection(
          id: 'integrations-discord',
          title: _ts('onboarding_discord_rpc'),
          searchText: [
            'onboarding_discord_rpc',
            'discord_app_id_label',
            'discord_app_id_desc',
            'discord_developer_portal',
            'discord_show_projects_label',
            'discord_excluded_label',
            'discord_custom_label',
          ].map(_ts).join(' '),
          child: _DiscordSettings(settings: settings, onSave: _save),
        ),
        SettingsSubsection(
          id: 'integrations-mise',
          title: _ts('mise_label'),
          searchText: '${_ts('mise_label')} mise',
          child: const MiseSetting(),
        ),
        SettingsSubsection(
          id: 'integrations-onyx',
          title: _ts('onyx_title'),
          searchText: '${_ts('onyx_title')} ${_ts('onyx_label')} ${_ts('onyx_desc')} Onyx Steam Steamworks',
          child: const OnyxSetting(),
        ),
        const CliToolSection(),
      ],
    );
  }

  Widget _iconTitle(GhTheme theme, FaIconData icon, String label) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: theme.space(2),
    children: [
      GhIcon(icon, size: theme.space(3.5), color: theme.muted),
      Text(
        label,
        style: theme.text(size: GhTextSize.sm, weight: GhWeight.medium, color: theme.ink),
      ),
    ],
  );

  Widget _input(
    GhTheme theme,
    TextEditingController controller,
    String placeholder, {
    bool obscure = false,
    bool mono = true,
    Color? background,
    GhTextSize size = GhTextSize.xs,
    double padX = 3.5,
    double padY = 2.5,
    ValueChanged<String>? onSubmitted,
  }) => GhTextInput(
    controller: controller,
    placeholder: placeholder,
    semanticLabel: placeholder,
    obscureText: obscure,
    mono: mono,
    size: size,
    onSubmitted: onSubmitted,
    background: background ?? theme.overlay,
    borderColor: theme.outline.withValues(alpha: 0.5),
    focusBorderColor: theme.accentDim,
    borderRadius: BorderRadius.circular(theme.radiusItem),
    padding: EdgeInsets.symmetric(horizontal: theme.space(padX), vertical: theme.space(padY)),
  );

  Widget _sync(GhTheme theme) {
    final busy = _syncBusy != null;
    final syncUrl = _syncUrl;
    final message = _syncMessage;
    final lastPushed = _lastPushedAt;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: theme.space(3),
      children: [
        Row(
          spacing: theme.space(4),
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (message != null)
                    Padding(
                      padding: EdgeInsets.only(top: theme.space(1.5)),
                      child: Text(
                        message,
                        style: theme.text(size: GhTextSize.xs, color: _syncFailed ? theme.dangerText : theme.muted),
                      ),
                    ),
                  if (syncUrl != null)
                    Padding(
                      padding: EdgeInsets.only(top: theme.space(1.5)),
                      child: GhPressable(
                        onPressed: () => OpenerApi.openUrl(syncUrl).catchError(_toastError),
                        borderRadius: BorderRadius.circular(theme.radiusMd),
                        builder: (context, states) => Row(
                          mainAxisSize: MainAxisSize.min,
                          spacing: theme.space(1.5),
                          children: [
                            GhIcon(GhIcons.externalLink, size: theme.space(3), color: theme.accentBright),
                            Text(
                              _ts('sync_open_gist'),
                              style: theme
                                  .text(size: GhTextSize.xs, color: theme.accentBright)
                                  .copyWith(decoration: states.active ? TextDecoration.underline : null),
                            ),
                          ],
                        ),
                      ),
                    ),
                  if (lastPushed != null)
                    Padding(
                      padding: EdgeInsets.only(top: theme.space(1)),
                      child: Text(
                        _ts('sync_last_pushed', args: {'time': lastPushed}),
                        style: theme.text(size: GhTextSize.x2s, color: theme.muted),
                      ),
                    ),
                ],
              ),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              spacing: theme.space(2),
              children: [
                SettingsButton(
                  onPressed: busy ? null : _syncPush,
                  icon: GhIcons.cloudArrowDown,
                  label: _syncBusy == 'push' ? _ts('saving') : _ts('sync_push_btn'),
                ),
                SettingsButton(
                  onPressed: busy ? null : _openRestore,
                  icon: GhIcons.cloudArrowDown,
                  tone: SettingsButtonTone.accent,
                  label: _syncBusy == 'pull' ? _ts('saving') : _ts('sync_pull_btn'),
                ),
              ],
            ),
          ],
        ),
        Container(
          padding: EdgeInsets.only(top: theme.space(3)),
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: theme.outline.withValues(alpha: 0.3))),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: theme.space(2),
            children: [
              Text(
                _ts('sync_manual_hint'),
                style: theme.text(size: GhTextSize.xs, color: theme.muted),
              ),
              Row(
                spacing: theme.space(2),
                children: [
                  Expanded(
                    child: _input(
                      theme,
                      _manualGistUrl,
                      _ts('sync_manual_placeholder'),
                      mono: false,
                      background: theme.base,
                      padX: 3,
                      padY: 2,
                      onSubmitted: (_) => _manualPull(),
                    ),
                  ),
                  SettingsButton(
                    onPressed: _manualPullBusy || _manualGistUrl.text.trim().isEmpty ? null : _manualPull,
                    label: _manualPullBusy ? _ts('saving') : _ts('sync_manual_pull_btn'),
                    compact: true,
                    radius: theme.radiusItem,
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _DiscordSettings extends ConsumerStatefulWidget {
  const _DiscordSettings({required this.settings, required this.onSave});

  final AppSettings settings;
  final void Function(AppSettings Function(AppSettings current) change) onSave;

  @override
  ConsumerState<_DiscordSettings> createState() => _DiscordSettingsState();
}

class _DiscordSettingsState extends ConsumerState<_DiscordSettings> {
  late final TextEditingController _appId = TextEditingController(text: widget.settings.discordAppId ?? '');

  @override
  void didUpdateWidget(_DiscordSettings oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = widget.settings.discordAppId ?? '';
    if (next != _appId.text) _appId.text = next;
  }

  @override
  void dispose() {
    _appId.dispose();
    super.dispose();
  }

  Widget _section(GhTheme theme, List<Widget> children) => Container(
    padding: EdgeInsets.only(top: theme.space(5)),
    decoration: BoxDecoration(
      border: Border(top: BorderSide(color: theme.line)),
    ),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: theme.space(2.5), children: children),
  );

  Text _label(GhTheme theme, String text) => Text(
    text,
    style: theme.text(size: GhTextSize.xs, weight: GhWeight.medium, color: theme.muted),
  );

  Widget _addMenu(GhTheme theme, String label, List<Project> options, void Function(Project project) onPick) => Align(
    alignment: AlignmentDirectional.centerStart,
    child: GhDropdown(
      align: GhSide.left,
      items: [for (final p in options) GhMenuItem(id: p.id, label: p.name, onSelected: () => onPick(p))],
      trigger: (context, open, toggle) => SettingsButton(
        onPressed: toggle,
        label: label,
        icon: GhIcons.plus,
        tone: SettingsButtonTone.quiet,
        compact: true,
        radius: theme.radiusItem,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final theme = GhTheme.of(context);
    final settings = widget.settings;
    final projects = ref.watch(projectsProvider.select((s) => s.data));
    String nameOf(String id) {
      for (final p in projects) {
        if (p.id == id) return p.name;
      }
      return id;
    }

    final excluded = settings.discordRpcExcludedProjects;
    final presences = settings.discordRpcProjectPresences;
    final help = theme.text(size: GhTextSize.x2s, color: theme.muted, lineHeight: 1.625);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: theme.space(5),
      children: [
        SettingRow(
          label: _ts('onboarding_discord_rpc'),
          child: GhToggle(
            checked: settings.discordRpcEnabled,
            label: _ts('onboarding_discord_rpc'),
            onChanged: (checked) => widget.onSave((s) => copySettings(s, discordRpcEnabled: checked)),
          ),
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: theme.space(2.5),
          children: [
            _label(theme, _ts('discord_app_id_label')),
            GhTextInput(
              controller: _appId,
              placeholder: _ts('discord_app_id_placeholder'),
              semanticLabel: _ts('discord_app_id_label'),
              mono: true,
              onChanged: (value) => widget.onSave((s) => copySettings(s, discordAppId: () => value.isEmpty ? null : value)),
              background: theme.base,
              borderColor: theme.outline.withValues(alpha: 0.5),
              focusBorderColor: theme.accentDim,
              borderRadius: BorderRadius.circular(theme.radiusItem),
              padding: EdgeInsets.symmetric(horizontal: theme.space(3.5), vertical: theme.space(2.5)),
            ),
            if ((settings.discordAppId ?? '').trim().isEmpty)
              Text(
                _ts('discord_builtin_hint'),
                style: theme.text(size: GhTextSize.x2s, weight: GhWeight.medium, color: theme.mintText),
              ),
            Text.rich(
              TextSpan(
                text: '${_ts('discord_app_id_desc')} ',
                children: [
                  WidgetSpan(
                    alignment: PlaceholderAlignment.baseline,
                    baseline: TextBaseline.alphabetic,
                    child: GhPressable(
                      onPressed: () => OpenerApi.openUrl('https://discord.com/developers/applications').catchError(_toastError),
                      builder: (context, states) => Text(
                        _ts('discord_developer_portal'),
                        style: help.copyWith(
                          color: states.active ? theme.accentBright : theme.accent,
                          decoration: TextDecoration.underline,
                        ),
                      ),
                    ),
                  ),
                  const TextSpan(text: '.'),
                ],
              ),
              style: help,
            ),
          ],
        ),
        _section(theme, [
          SettingRow(
            label: _ts('discord_show_projects_label'),
            child: GhToggle(
              checked: settings.discordRpcShowProjects,
              label: _ts('discord_show_projects_label'),
              onChanged: (checked) => widget.onSave((s) => copySettings(s, discordRpcShowProjects: checked)),
            ),
          ),
        ]),
        _section(theme, [
          _label(theme, _ts('discord_excluded_label')),
          _addMenu(theme, _ts('discord_exclude_project'), [
            for (final p in projects)
              if (!excluded.contains(p.id)) p,
          ], (p) => widget.onSave((s) => copySettings(s, discordRpcExcludedProjects: [...s.discordRpcExcludedProjects, p.id]))),
          if (excluded.isNotEmpty)
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: theme.space(1.5),
              children: [
                for (final id in excluded)
                  Container(
                    key: ValueKey('excluded:$id'),
                    padding: EdgeInsets.symmetric(horizontal: theme.space(3), vertical: theme.space(2)),
                    decoration: BoxDecoration(
                      color: theme.raised,
                      borderRadius: BorderRadius.circular(theme.radiusItem),
                      border: Border.all(color: theme.line),
                    ),
                    child: Row(
                      spacing: theme.space(3),
                      children: [
                        Expanded(
                          child: Text(
                            nameOf(id),
                            overflow: TextOverflow.ellipsis,
                            style: theme.text(size: GhTextSize.xs, color: theme.ink),
                          ),
                        ),
                        SettingsIconAction(
                          icon: GhIcons.x,
                          label: _ts('discord_excluded_remove'),
                          onPressed: () => widget.onSave(
                            (s) => copySettings(
                              s,
                              discordRpcExcludedProjects: [
                                for (final x in s.discordRpcExcludedProjects)
                                  if (x != id) x,
                              ],
                            ),
                          ),
                          radius: theme.radiusMd,
                          box: theme.space(6),
                          padding: 0,
                          idle: theme.muted,
                        ),
                      ],
                    ),
                  ),
              ],
            )
          else
            Text(
              _ts('discord_excluded_empty'),
              style: theme.text(size: GhTextSize.x2s, color: theme.mutedText(0.7)),
            ),
        ]),
        _section(theme, [
          _label(theme, _ts('discord_custom_label')),
          _addMenu(
            theme,
            _ts('discord_custom_add'),
            [
              for (final p in projects)
                if (!presences.any((pr) => pr.id == p.id) && !excluded.contains(p.id)) p,
            ],
            (p) => widget.onSave(
              (s) => copySettings(
                s,
                discordRpcProjectPresences: [
                  ...s.discordRpcProjectPresences,
                  DiscordProjectPresence(id: p.id),
                ],
              ),
            ),
          ),
          if (presences.isNotEmpty)
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: theme.space(2),
              children: [
                for (final pr in presences)
                  _PresenceCard(key: ValueKey('presence:${pr.id}'), presence: pr, name: nameOf(pr.id), onSave: widget.onSave),
              ],
            ),
        ]),
      ],
    );
  }
}

class _PresenceCard extends StatefulWidget {
  const _PresenceCard({super.key, required this.presence, required this.name, required this.onSave});

  final DiscordProjectPresence presence;
  final String name;
  final void Function(AppSettings Function(AppSettings current) change) onSave;

  @override
  State<_PresenceCard> createState() => _PresenceCardState();
}

class _PresenceCardState extends State<_PresenceCard> {
  late final TextEditingController _details = TextEditingController(text: widget.presence.details ?? '');
  late final TextEditingController _state = TextEditingController(text: widget.presence.state ?? '');

  @override
  void dispose() {
    _details.dispose();
    _state.dispose();
    super.dispose();
  }

  void _set({String? details, String? state}) {
    final id = widget.presence.id;
    widget.onSave(
      (s) => copySettings(
        s,
        discordRpcProjectPresences: [
          for (final x in s.discordRpcProjectPresences)
            if (x.id == id)
              DiscordProjectPresence(
                id: x.id,
                details: details == null ? x.details : (details.isEmpty ? null : details),
                state: state == null ? x.state : (state.isEmpty ? null : state),
              )
            else
              x,
        ],
      ),
    );
  }

  Widget _field(GhTheme theme, TextEditingController controller, String placeholder, ValueChanged<String> onChanged) => GhTextInput(
    controller: controller,
    placeholder: placeholder,
    semanticLabel: placeholder,
    size: GhTextSize.xs,
    onChanged: onChanged,
    background: theme.base,
    borderColor: theme.outline.withValues(alpha: 0.5),
    focusBorderColor: theme.accentDim,
    borderRadius: BorderRadius.circular(theme.radiusItem),
    padding: EdgeInsets.symmetric(horizontal: theme.space(3), vertical: theme.space(2)),
  );

  @override
  Widget build(BuildContext context) {
    final theme = GhTheme.of(context);
    final id = widget.presence.id;
    return Container(
      padding: EdgeInsets.all(theme.space(3)),
      decoration: BoxDecoration(
        color: theme.raised,
        borderRadius: BorderRadius.circular(theme.radiusItem),
        border: Border.all(color: theme.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: theme.space(2),
        children: [
          Row(
            spacing: theme.space(3),
            children: [
              Expanded(
                child: Text(
                  widget.name,
                  overflow: TextOverflow.ellipsis,
                  style: theme.text(size: GhTextSize.xs, weight: GhWeight.medium, color: theme.ink),
                ),
              ),
              SettingsIconAction(
                icon: GhIcons.x,
                label: _ts('discord_custom_remove'),
                onPressed: () => widget.onSave(
                  (s) => copySettings(
                    s,
                    discordRpcProjectPresences: [
                      for (final x in s.discordRpcProjectPresences)
                        if (x.id != id) x,
                    ],
                  ),
                ),
                radius: theme.radiusMd,
                box: theme.space(6),
                padding: 0,
                idle: theme.muted,
              ),
            ],
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: theme.space(1.5),
            children: [
              _field(theme, _details, _ts('discord_custom_details_placeholder'), (v) => _set(details: v)),
              _field(theme, _state, _ts('discord_custom_state_placeholder'), (v) => _set(state: v)),
            ],
          ),
        ],
      ),
    );
  }
}
