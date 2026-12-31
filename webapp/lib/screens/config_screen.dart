import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:qbit_web/api/client.dart';
import 'package:qbit_web/models.dart';
import 'package:qbit_web/server_config.dart';
import 'package:qbit_web/state.dart';
import 'package:qbit_web/theme.dart';
import 'package:qbit_web/widgets/common.dart';
import 'package:qbit_web/widgets/config_fields.dart';
import 'package:qbit_web/widgets/page_title.dart';
import 'package:qbit_web/widgets/password_form.dart';
import 'package:qbit_web/widgets/settings_kit.dart';

const double _maxWidth = 760; // as Settings

/// Editor for one group of the server's configuration, built from the
/// description the server gives of it. Nothing is sent before Save.
class ConfigScreen extends StatefulWidget {
  const ConfigScreen({required this.groupId, super.key});
  final String groupId;

  /// Opens the editor of the group [groupId]. It has toasts of its own, or
  /// beside the rail they would lie on the Save button.
  static Route<void> route(String groupId) => MaterialPageRoute<void>(
    builder: (_) => ScaffoldMessenger(child: ConfigScreen(groupId: groupId)),
  );

  @override
  State<ConfigScreen> createState() => _ConfigScreenState();
}

class _ConfigScreenState extends State<ConfigScreen> {
  final ConfigForm _form = ConfigForm();
  final Map<String, GlobalKey> _rows = {};
  late final AppState _state = AppScope.read(context);
  bool _saving = false;
  bool _testing = false;
  bool _asking = false; // the "Discard changes?" dialog is open
  ConfigTestResult? _result;

  ConfigGroup? get _group => _state.config.value?.group(widget.groupId);

  @override
  void initState() {
    super.initState();
    _state.leaveGuard = _mayLeave;
    unawaited(_load());
  }

  @override
  void dispose() {
    if (_state.leaveGuard == _mayLeave) _state.leaveGuard = null;
    super.dispose();
  }

  Future<void> _load({bool retry = false}) async {
    final error = await _state.config.load(retry: retry);
    if (error != null && mounted) _state.onLoadError(error);
  }

  Future<bool> _mayLeave() async {
    if (!_form.dirty) return true;
    if (_asking) return false;
    _asking = true;
    final leave = await confirm(
      context,
      title: 'Discard changes?',
      body: 'What you changed here has not been saved.',
      yes: 'Discard',
      no: 'Keep editing',
      destructive: true,
    );
    _asking = false;
    return leave;
  }

  Future<void> _back() async {
    if (await _mayLeave() && mounted) Navigator.of(context).pop();
  }

  /// Without any password the server only takes changes to the passwords.
  bool _readOnly(ConfigGroup group) =>
      _state.config.lockedOpen && group.id != 'access';

  Future<void> _openPasswords() async {
    await Navigator.of(context).push(ConfigScreen.route('access'));
    // that editor's guard replaced this one's, and left none behind
    if (mounted) _state.leaveGuard = _mayLeave;
  }

  bool _canSave(ConfigGroup group) =>
      !_saving &&
      !_readOnly(group) &&
      _form.values(group.fields).isNotEmpty &&
      group.fields.every((f) => _form.invalid(f) == null);

  Future<void> _save() async {
    final group = _group;
    if (group == null || !_canSave(group)) return;
    var values = _form.values(group.fields);
    final changes = _form.snapshot();
    final warning = configWarning(group.id, values, group.fields);
    if (warning != null) {
      final go = await confirm(
        context,
        title: warning.title,
        body: warning.body,
        yes: 'Save',
        destructive: warning.severe,
      );
      if (!go || !mounted) return;
    }
    setState(() => _saving = true);
    var wanted = true; // false once the user has logged out
    bool? saved; // null: refused, false: the NAS password is needed first
    while (true) {
      saved = await guard(context, () async {
        try {
          wanted = await _state.saveConfig(values);
          return true;
        } on ApiException catch (e) {
          if (mounted && _needsNasPassword(e, values)) return false;
          _form.refuse(e.errors);
          _onRefusal(e);
          rethrow;
        }
      });
      if (saved != false || !mounted) break;
      final password = await _askNasPassword();
      if (password == null || !mounted) break;
      values = {...values, 'QNAP_PASSWORD': password};
    }
    if (mounted) {
      setState(() {
        _saving = false;
        if (saved ?? false) {
          _form.saved(changes);
          _result = null; // it was about the old values
        }
      });
      if (saved == null) _showFirstError(group);
      if (saved ?? false) {
        showSnack(
          context,
          // the cookie has been tried out by the server on the way in
          group.test && group.id != 'hebits'
              ? 'Saved. You can test the connection now.'
              : 'Saved.',
        );
      }
    }
    // also when this page is gone: the session is the app's, not the page's
    if (!(saved ?? false) || !wanted) return;
    if (group.id == 'access') {
      // who may do what has changed, maybe for this very session
      await _state.connect();
      // and what may be configured
      if (_state.connected) await _state.config.load();
    } else {
      await _state.refreshStatus();
    }
  }

  /// The server won't move the agent token while it holds a NAS password,
  /// unless that password comes along. Told by the refused key, not the words.
  bool _needsNasPassword(ApiException e, Map<String, Object?> sent) =>
      e.errors.length == 1 &&
      e.errors.containsKey('AGENT_TOKEN') &&
      !sent.containsKey('QNAP_PASSWORD') &&
      (_state.config.value?.groups.any(
            (g) => g.fields.any((f) => f.key == 'QNAP_PASSWORD' && f.isSet),
          ) ??
          false);

  Future<String?> _askNasPassword() => showDialog<String>(
    context: context,
    builder: (_) => const _NasPasswordDialog(),
  );

  /// A refusal that means this page is out of date.
  void _onRefusal(ApiException e) {
    if (e.needsAdminPassword) unawaited(_state.config.load());
  }

  void _showFirstError(ConfigGroup group) {
    final field = group.fields.where((f) => _form.error(f) != null).firstOrNull;
    if (field == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final row = _rows[field.key]?.currentContext;
      if (row == null || !row.mounted) return;
      Scrollable.ensureVisible(
        row,
        alignment: 0.1,
        duration: MediaQuery.disableAnimationsOf(row)
            ? Duration.zero
            : Motion.medium,
      );
    });
  }

  Future<void> _test() async {
    setState(() {
      _testing = true;
      _result = null;
    });
    final result = await guard(context, () async {
      try {
        return await _state.config.test(widget.groupId);
      } on ApiException catch (e) {
        _onRefusal(e);
        // the session's problems are guard's; the rest is a result as well
        if (e.unauthorized || e.status == 403) rethrow;
        return ConfigTestResult(ok: false, message: e.message);
      }
    });
    if (!mounted) return;
    setState(() {
      _testing = false;
      _result = result;
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final group = _group;
    final title = group?.title ?? 'Configuration';
    return PageTitle(
      title: title,
      child: PopScope(
        canPop: !_form.dirty,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) unawaited(_back());
        },
        child: state.settingsUnlocked
            ? _page(state, group, title)
            : SettingsLockedView(
                title: title,
                note: _form.dirty ? 'Your unsaved changes are kept.' : null,
              ),
      ),
    );
  }

  Widget _page(AppState state, ConfigGroup? group, String title) => Scaffold(
    appBar: ContentAppBar(
      maxWidth: _maxWidth,
      title: Text(title),
      actions: [
        IconButton(
          tooltip: 'Reload',
          icon: const Icon(Icons.refresh),
          onPressed: _load,
        ),
        const SizedBox(width: Space.xs),
      ],
    ),
    bottomNavigationBar: group == null
        ? null
        : _SaveBar(
            count: _form.count,
            invalid: [for (final f in group.fields) ?_form.error(f)].length,
            saving: _saving,
            readOnly: _readOnly(group),
            onSave: _canSave(group) ? _save : null,
            onDiscard: _form.dirty && !_saving
                ? () => setState(_form.discard)
                : null,
          ),
    body: group == null
        ? _placeholder(state.config)
        : Column(
            children: [
              if (state.config.error != null) StaleBanner(onRetry: _load),
              Expanded(
                child: ContentWidth(
                  maxWidth: _maxWidth,
                  padding: const EdgeInsets.fromLTRB(
                    Space.lg,
                    Space.sm,
                    Space.lg,
                    Space.xl,
                  ),
                  // not a ListView: it would drop the fields scrolled away
                  builder: (context, padding) => SingleChildScrollView(
                    padding: padding,
                    child: _content(state, group),
                  ),
                ),
              ),
            ],
          ),
  );

  Widget _placeholder(ServerConfigStore config) {
    final error = config.error;
    if (config.unsupported) return const ConfigUnsupported();
    if (error != null) {
      return ErrorState(
        title: error.title,
        message: error.message,
        onRetry: () => _load(retry: true),
      );
    }
    if (config.value == null) return const SkeletonList(maxWidth: _maxWidth);
    return const EmptyState(
      icon: Icons.tune,
      title: 'Nothing to configure here',
      message: 'The server no longer has these settings.',
    );
  }

  Widget _content(AppState state, ConfigGroup group) {
    final stray = _form.strayErrors(group.fields);
    final readOnly = _readOnly(group);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.lg,
      children: [
        if (state.config.lockedOpen)
          AdminPasswordBanner(
            onSetPassword:
                group.id != 'access' &&
                    state.config.value?.group('access') != null
                ? _openPasswords
                : null,
          ),
        if (group.description.isNotEmpty)
          Text(
            group.description,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        if (state.config.restartPending) const RestartBanner(),
        if (stray.isNotEmpty) FormError(stray.join('\n')),
        SettingsGroup(
          children: [
            for (final field in group.fields)
              KeyedSubtree(
                key: _rows.putIfAbsent(field.key, GlobalKey.new),
                child: ConfigFieldRow(
                  field: field,
                  form: _form,
                  onEdit: (raw) => setState(() => _form.set(field, raw)),
                  onUndo: () => setState(() => _form.undo(field)),
                  onSubmit: _save,
                  enabled: !readOnly,
                  restartDue: state.config.restartDue(field),
                ),
              ),
          ],
        ),
        if (group.test) _testCard(readOnly: readOnly),
      ],
    );
  }

  Widget _testCard({required bool readOnly}) {
    final result = _result;
    return Card(
      margin: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ControlRow(
            icon: Icons.network_check,
            title: 'Connection',
            subtitle: readOnly
                ? 'Set an admin password first to run the test.'
                : _form.dirty
                ? 'Save or discard your changes first: the test uses the '
                      'saved values.'
                : 'See whether the saved values work.',
            control: OutlinedButton(
              onPressed: readOnly || _form.dirty || _testing || _saving
                  ? null
                  : _test,
              child: _testing
                  ? const BusySpinner()
                  : const Text('Test connection'),
            ),
          ),
          if (result != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                Space.lg,
                0,
                Space.lg,
                Space.lg,
              ),
              child: _TestOutcome(result),
            ),
        ],
      ),
    );
  }
}

/// How the connection test went; announced to screen readers.
class _TestOutcome extends StatelessWidget {
  const _TestOutcome(this.result);
  final ConfigTestResult result;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final tone = result.ok ? colors.ok : colors.bad;
    return Semantics(
      container: true,
      liveRegion: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: tone.container,
          borderRadius: BorderRadius.circular(Radii.md),
        ),
        child: Padding(
          padding: const EdgeInsets.all(Space.md),
          child: Row(
            children: [
              Icon(
                result.ok ? Icons.check_circle_outline : Icons.error_outline,
                size: 20,
                color: tone.onContainer,
                semanticLabel: result.ok ? 'It works' : 'It failed',
              ),
              const SizedBox(width: Space.sm),
              Expanded(
                child: Text(
                  result.message.isNotEmpty
                      ? result.message
                      : result.ok
                      ? 'The connection works.'
                      : 'The connection failed.',
                  style: Theme.of(
                    context,
                  ).textTheme.bodyMedium?.copyWith(color: tone.onContainer),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Strip below the form: what is unsaved, and what to do about it.
class _SaveBar extends StatelessWidget {
  const _SaveBar({
    required this.count,
    required this.invalid,
    required this.saving,
    required this.readOnly,
    required this.onSave,
    required this.onDiscard,
  });
  final int count;
  final int invalid;
  final bool saving;
  final bool readOnly;
  final VoidCallback? onSave;
  final VoidCallback? onDiscard;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = Semantics(
      container: true,
      liveRegion: true,
      child: Text(
        readOnly
            ? 'Read-only until an admin password is set'
            : invalid > 0
            ? (invalid == 1 ? '1 value to fix' : '$invalid values to fix')
            : switch (count) {
                0 => 'No unsaved changes',
                1 => '1 unsaved change',
                _ => '$count unsaved changes',
              },
        style: theme.textTheme.bodyMedium?.copyWith(
          color: invalid > 0
              ? theme.colorScheme.error
              : theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
    final buttons = Wrap(
      alignment: WrapAlignment.end,
      spacing: Space.sm,
      children: [
        TextButton(onPressed: onDiscard, child: const Text('Discard')),
        FilledButton(
          onPressed: onSave,
          child: saving ? const BusySpinner() : const Text('Save'),
        ),
      ],
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainer,
        border: Border(
          top: BorderSide(color: theme.colorScheme.outlineVariant),
        ),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: ContentWidth(
          maxWidth: _maxWidth,
          padding: EdgeInsets.fromLTRB(
            Space.lg,
            Space.sm,
            Space.lg,
            // stays above the on-screen keyboard
            Space.sm + MediaQuery.viewInsetsOf(context).bottom,
          ),
          builder: (context, padding) => SafeArea(
            top: false,
            minimum: padding,
            child: LayoutBuilder(
              builder: (context, box) =>
                  box.maxWidth < MediaQuery.textScalerOf(context).scale(340)
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Align(alignment: Alignment.centerLeft, child: status),
                        buttons,
                      ],
                    )
                  : Row(
                      children: [
                        Expanded(child: status),
                        const SizedBox(width: Space.sm),
                        buttons,
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Asks for the NAS password, to go along with a new agent token. Pops it, or
/// null when cancelled.
class _NasPasswordDialog extends StatefulWidget {
  const _NasPasswordDialog();

  @override
  State<_NasPasswordDialog> createState() => _NasPasswordDialogState();
}

class _NasPasswordDialogState extends State<_NasPasswordDialog> {
  final _password = TextEditingController();

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  void _done() {
    // an empty one would clear the saved password
    if (_password.text.isNotEmpty) Navigator.pop(context, _password.text);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('NAS password needed'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: Space.lg,
      children: [
        const Text(
          'To change the agent token, enter the NAS password again. It is '
          'saved along with the token.',
        ),
        PasswordField(
          controller: _password,
          label: 'NAS password',
          autofocus: true,
          autofill: false,
          onSubmitted: _done,
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      ValueListenableBuilder(
        valueListenable: _password,
        builder: (context, value, _) => FilledButton(
          onPressed: value.text.isEmpty ? null : _done,
          child: const Text('Save'),
        ),
      ),
    ],
  );
}

/// For servers from before the configuration could be edited in the app.
class ConfigUnsupported extends StatelessWidget {
  const ConfigUnsupported({super.key});

  static const title = 'Update the server to edit configuration here';
  static const message =
      'This version still reads all of it from the .env file next to the bot.';

  @override
  Widget build(BuildContext context) => const EmptyState(
    icon: Icons.system_update_alt,
    title: title,
    message: message,
  );
}
