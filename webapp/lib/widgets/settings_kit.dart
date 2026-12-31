import 'package:material_ui/material_ui.dart';
import 'package:qbit_web/api/client.dart';
import 'package:qbit_web/state.dart';
import 'package:qbit_web/theme.dart';
import 'package:qbit_web/widgets/layout.dart';
import 'package:qbit_web/widgets/password_form.dart';

/// A card of rows with hairlines between them.
class SettingsGroup extends StatelessWidget {
  const SettingsGroup({required this.children, super.key});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    clipBehavior: Clip.antiAlias,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, child) in children.indexed) ...[
          if (i > 0) const Divider(),
          child,
        ],
      ],
    ),
  );
}

/// Like a `ListTile` with a control at its end, which moves below the text
/// when the row is too narrow (phones, large text).
class ControlRow extends StatelessWidget {
  const ControlRow({
    required this.icon,
    required this.title,
    required this.control,
    super.key,
    this.subtitle,
  });
  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget control;

  @override
  Widget build(BuildContext context) {
    final tile = Theme.of(context).listTileTheme;
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: tile.titleTextStyle),
        if (subtitle != null) Text(subtitle!, style: tile.subtitleTextStyle),
      ],
    );
    return Semantics(
      container: true, // or the whole card is read as one paragraph
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: Space.lg,
          vertical: Space.md,
        ),
        child: LayoutBuilder(
          builder: (context, box) {
            final stacked =
                box.maxWidth < MediaQuery.textScalerOf(context).scale(300);
            return Row(
              crossAxisAlignment: stacked
                  ? CrossAxisAlignment.start
                  : CrossAxisAlignment.center,
              children: [
                Icon(icon, color: tile.iconColor),
                const SizedBox(width: Space.md), // where ListTile puts its text
                Expanded(
                  child: stacked
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            text,
                            const SizedBox(height: Space.sm),
                            control,
                          ],
                        )
                      : text,
                ),
                if (!stacked) ...[const SizedBox(width: Space.lg), control],
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Drop-down that looks like the app's other controls.
class AppDropdown<T extends Object> extends StatelessWidget {
  const AppDropdown({
    required this.label,
    required this.value,
    required this.items,
    required this.onChanged,
    super.key,
  });

  /// For screen readers.
  final String label;
  final T value;
  final Map<T, String> items;

  /// Null shows the choice without letting it be changed.
  final ValueChanged<T>? onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      label: label,
      child: Container(
        // short choices line up in a column of equal boxes
        constraints: const BoxConstraints(minWidth: 128),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(Radii.md),
          border: Border.all(color: theme.colorScheme.outline),
        ),
        child: DropdownButtonHideUnderline(
          // as wide as its longest choice, or as the row allows
          child: IntrinsicWidth(
            child: DropdownButton<T>(
              isExpanded: true,
              value: value,
              itemHeight: null, // room for enlarged text
              borderRadius: BorderRadius.circular(Radii.md),
              padding: const EdgeInsets.only(left: Space.md, right: Space.sm),
              style: theme.textTheme.bodyLarge,
              items: [
                for (final MapEntry(:key, value: text) in items.entries)
                  DropdownMenuItem(
                    value: key,
                    child: Text(
                      text,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: onChanged == null
                  ? null
                  : (v) {
                      if (v != null && v != value) onChanged!(v);
                    },
            ),
          ),
        ),
      ),
    );
  }
}

/// Small turning circle at the end of a row whose action is running.
class BusySpinner extends StatelessWidget {
  const BusySpinner({super.key});

  @override
  Widget build(BuildContext context) => const SizedBox(
    width: 20,
    height: 20,
    child: CircularProgressIndicator(strokeWidth: 2, semanticsLabel: 'Working'),
  );
}

/// Reminder that saved values are not in use yet. Shown wherever the server is
/// configured, for as long as that is true.
class RestartBanner extends StatelessWidget {
  const RestartBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final tone = context.appColors.warn;
    final text = Theme.of(context).textTheme;
    return Semantics(
      container: true,
      liveRegion: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: tone.container,
          borderRadius: BorderRadius.circular(Radii.md),
        ),
        child: Padding(
          padding: const EdgeInsets.all(Space.lg),
          child: Row(
            children: [
              Icon(Icons.restart_alt, color: tone.onContainer),
              const SizedBox(width: Space.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Restart the bot to apply saved changes',
                      style: text.titleSmall?.copyWith(color: tone.onContainer),
                    ),
                    Text(
                      'Until then it keeps running with the old values.',
                      style: text.bodySmall?.copyWith(color: tone.onContainer),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Says that the server has no password, and so takes no other changes. Shown
/// wherever it is configured. [onSetPassword] leads to the passwords; none
/// where they already are.
class AdminPasswordBanner extends StatelessWidget {
  const AdminPasswordBanner({super.key, this.onSetPassword});
  final VoidCallback? onSetPassword;

  static const message =
      'No admin password is set — anyone on your network can open this app. '
      'Set one to unlock the rest of the configuration.';

  @override
  Widget build(BuildContext context) {
    final tone = context.appColors.warn;
    return Semantics(
      container: true,
      liveRegion: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: tone.container,
          borderRadius: BorderRadius.circular(Radii.md),
        ),
        child: Padding(
          padding: const EdgeInsets.all(Space.lg),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.gpp_maybe_outlined, color: tone.onContainer),
              const SizedBox(width: Space.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      message,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: tone.onContainer,
                      ),
                    ),
                    if (onSetPassword != null) ...[
                      const SizedBox(height: Space.sm),
                      OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: tone.onContainer,
                          side: BorderSide(color: tone.onContainer),
                        ),
                        onPressed: onSetPassword,
                        child: const Text('Set admin password'),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Shown instead of the settings while SETTINGS_PASSWORD hasn't been entered
/// in this session.
class SettingsLockedView extends StatefulWidget {
  const SettingsLockedView({super.key, this.title = 'Settings', this.note});

  /// Of the page it stands in for.
  final String title;

  /// Anything to add to the explanation.
  final String? note;

  @override
  State<SettingsLockedView> createState() => _SettingsLockedViewState();
}

class _SettingsLockedViewState extends State<SettingsLockedView> {
  final _password = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _unlock() async {
    if (_busy) return;
    final state = AppScope.read(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await state.unlockSettings(_password.text);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: ContentAppBar(maxWidth: 760, title: Text(widget.title)),
      body: FormCard(
        children: [
          Icon(
            Icons.lock_outline,
            size: 40,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          const SizedBox(height: Space.md),
          Text(
            'Settings are locked',
            style: theme.textTheme.titleLarge,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: Space.xs),
          Text(
            [
              'Enter the settings password. It is asked once per session.',
              ?widget.note,
            ].join(' '),
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: Space.xl),
          PasswordField(
            controller: _password,
            label: 'Settings password',
            autofocus: true,
            onSubmitted: _unlock,
          ),
          if (_error != null) ...[
            const SizedBox(height: Space.md),
            FormError(_error!),
          ],
          const SizedBox(height: Space.lg),
          BusyButton(
            icon: Icons.lock_open,
            label: 'Unlock',
            busy: _busy,
            onPressed: _unlock,
          ),
        ],
      ),
    );
  }
}
