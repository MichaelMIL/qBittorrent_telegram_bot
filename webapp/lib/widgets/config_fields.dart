import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qbit_web/models.dart';
import 'package:qbit_web/server_config.dart';
import 'package:qbit_web/theme.dart';
import 'package:qbit_web/widgets/settings_kit.dart';
import 'package:qbit_web/widgets/status.dart';

/// One configuration value: its name, what it is for, the control that fits
/// its type, what is wrong with it, and where the value comes from.
class ConfigFieldRow extends StatelessWidget {
  const ConfigFieldRow({
    required this.field,
    required this.form,
    required this.onEdit,
    required this.onUndo,
    required this.onSubmit,
    super.key,
    this.enabled = true,
    this.restartDue = false,
  });
  final ConfigField field;
  final ConfigForm form;

  /// A new unsaved value, see [ConfigForm.edit].
  final ValueChanged<Object> onEdit;
  final VoidCallback onUndo;

  /// Enter in a text field.
  final VoidCallback onSubmit;

  /// False shows the value without letting it be changed.
  final bool enabled;

  /// The saved value waits for a restart.
  final bool restartDue;

  /// Names the control for screen readers.
  String get _name =>
      field.unit.isEmpty ? field.label : '${field.label} (${field.unit})';

  Widget _control(BuildContext context) {
    final edit = form.edit(field);
    if (edit is ConfigAction) {
      return _PendingAction(name: _name, field: field, action: edit);
    }
    final onSubmit = enabled ? this.onSubmit : () {};
    return switch (field.type) {
      ConfigType.secret => _SecretControl(
        name: _name,
        field: field,
        form: form,
        onEdit: onEdit,
        onSubmit: onSubmit,
        enabled: enabled,
      ),
      ConfigType.list => _ListControl(
        name: _name,
        field: field,
        form: form,
        onEdit: onEdit,
        enabled: enabled,
      ),
      ConfigType.choice => _choice(edit),
      _ => _TextControl(
        name: _name,
        field: field,
        form: form,
        onEdit: onEdit,
        onSubmit: onSubmit,
        enabled: enabled,
      ),
    };
  }

  /// By position, as the values can be anything, null included.
  Widget _choice(Object? edit) {
    final value = edit ?? field.value;
    final known = field.choices.indexWhere((c) => c.value == value);
    return Semantics(
      container: true,
      child: AppDropdown<int>(
        label: _name,
        value: known,
        items: {
          // a value set by hand may not be among the choices
          if (known < 0) -1: value == null ? 'Not set' : '$value',
          for (final (i, choice) in field.choices.indexed) i: choice.label,
        },
        onChanged: enabled
            ? (i) {
                if (field.choices.elementAtOrNull(i)?.value
                    case final Object v) {
                  onEdit(v);
                }
              }
            : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tile = Theme.of(context).listTileTheme;
    final edit = form.edit(field);
    final error = form.error(field);
    final below = [
      if (error != null) _FieldError(error),
      _Origin(
        field: field,
        form: form,
        onEdit: enabled ? onEdit : null,
        onUndo: onUndo,
        restartDue: restartDue,
      ),
    ];

    if (field.type == ConfigType.toggle && edit is! ConfigAction) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SwitchListTile(
            title: Text(field.label),
            subtitle: field.help.isEmpty ? null : Text(field.help),
            value: edit is bool ? edit : field.value == true,
            onChanged: enabled ? onEdit : null,
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              Space.lg,
              0,
              Space.lg,
              Space.md,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: below,
            ),
          ),
        ],
      );
    }

    final about = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(field.label, style: tile.titleTextStyle),
        if (field.help.isNotEmpty)
          Text(field.help, style: tile.subtitleTextStyle),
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
            final wide =
                box.maxWidth >= MediaQuery.textScalerOf(context).scale(560);
            final value = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: wide && field.isNumber ? 220 : double.infinity,
                  ),
                  child: _control(context),
                ),
                const SizedBox(height: Space.xs),
                ...below,
              ],
            );
            return wide
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        flex: 4,
                        child: Padding(
                          padding: const EdgeInsets.only(top: Space.md),
                          child: about,
                        ),
                      ),
                      const SizedBox(width: Space.xl),
                      Expanded(flex: 5, child: value),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      about,
                      const SizedBox(height: Space.sm),
                      value,
                    ],
                  );
          },
        ),
      ),
    );
  }
}

/// What is wrong with a value; announced to screen readers.
class _FieldError extends StatelessWidget {
  const _FieldError(this.message);
  final String message;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    liveRegion: true,
    child: Padding(
      padding: const EdgeInsets.only(bottom: Space.xs),
      child: IconText(
        Icons.error_outline,
        message,
        maxLines: null,
        color: Theme.of(context).colorScheme.error,
      ),
    ),
  );
}

/// Where the value comes from and when it applies, with the way back.
class _Origin extends StatelessWidget {
  const _Origin({
    required this.field,
    required this.form,
    required this.onEdit,
    required this.onUndo,
    required this.restartDue,
  });
  final ConfigField field;
  final ConfigForm form;
  final ValueChanged<Object>? onEdit;
  final VoidCallback onUndo;
  final bool restartDue;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final edited = form.edit(field) != null;
    final saved = field.source == ConfigSource.saved;
    final fallback = field.defaultText;
    final onAgent = field.source == ConfigSource.builtIn && field.setOnAgent;
    final origin = switch (field.source) {
      _ when onAgent => "Set in the agent's .env",
      ConfigSource.saved => fallback == null ? '' : 'Default: $fallback',
      ConfigSource.env =>
        fallback == null ? 'From .env' : 'From .env · default: $fallback',
      ConfigSource.builtIn =>
        field.type == ConfigType.secret
            ? '' // the control says it isn't set
            : fallback == null
            ? 'Not set'
            : 'Default value',
    };
    return Wrap(
      spacing: Space.md,
      runSpacing: Space.xs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (edited)
          ToneChip(
            'Not saved yet',
            tone: colors.downloading,
            icon: Icons.edit_outlined,
          )
        else if (saved)
          ToneChip('Saved here', tone: colors.queued, icon: Icons.check),
        if (!edited && origin.isNotEmpty)
          IconText(null, origin, color: muted, maxLines: null),
        if (restartDue)
          ToneChip(
            'Restart to apply',
            tone: colors.warn,
            icon: Icons.restart_alt,
          )
        else if (field.restart)
          IconText(
            Icons.restart_alt,
            'Applies after restart',
            color: muted,
            maxLines: null,
          ),
        if (edited)
          TextButton(
            onPressed: onUndo,
            child: Text('Undo', semanticsLabel: 'Undo ${field.label}'),
          )
        else if (saved)
          Tooltip(
            message: switch (field.resetText) {
              final text? => 'Reset to $text',
              null => 'Back to ${_fallbackOf(field)}',
            },
            child: TextButton(
              onPressed: onEdit == null
                  ? null
                  : () => onEdit!(ConfigAction.reset),
              child: Text('Reset', semanticsLabel: 'Reset ${field.label}'),
            ),
          ),
      ],
    );
  }
}

/// What a reset leads to, for a server that doesn't say ([ConfigField.resetText]).
String _fallbackOf(ConfigField field) {
  final fallback = field.defaultText;
  return fallback == null
      ? 'the value in .env, or not set if there is none'
      : 'the value in .env, or the default ($fallback) if there is none';
}

/// Stands in for the control of a value about to be reset or cleared.
class _PendingAction extends StatelessWidget {
  const _PendingAction({
    required this.name,
    required this.field,
    required this.action,
  });
  final String name;
  final ConfigField field;
  final ConfigAction action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      container: true,
      liveRegion: true,
      label: name,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(Space.md),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(Radii.md),
          border: Border.all(color: theme.colorScheme.outlineVariant),
        ),
        child: Text(
          switch (action) {
            ConfigAction.reset =>
              'When you save, this goes back to '
                  '${field.resetText ?? _fallbackOf(field)}.',
            ConfigAction.clear => 'When you save, this is cleared.',
          },
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

/// Red outline for [decoration] while the value has a problem.
InputDecoration _outlined(
  BuildContext context,
  InputDecoration decoration, {
  required bool error,
}) {
  if (!error) return decoration;
  final theme = Theme.of(context).inputDecorationTheme;
  return decoration.copyWith(
    enabledBorder: theme.errorBorder,
    focusedBorder: theme.focusedErrorBorder,
  );
}

/// Text and numbers.
class _TextControl extends StatefulWidget {
  _TextControl({
    required this.name,
    required this.field,
    required this.form,
    required this.onEdit,
    required this.onSubmit,
    required this.enabled,
  }) : epoch = form.epoch(field);
  final String name;
  final ConfigField field;
  final ConfigForm form;
  final ValueChanged<Object> onEdit;
  final VoidCallback onSubmit;
  final bool enabled;
  final int epoch;

  @override
  State<_TextControl> createState() => _TextControlState();
}

class _TextControlState extends State<_TextControl> {
  late final _text = TextEditingController(text: _shown);

  String get _shown => switch (widget.form.edit(widget.field)) {
    final String typed => typed,
    _ => widget.field.text,
  };

  @override
  void didUpdateWidget(_TextControl old) {
    super.didUpdateWidget(old);
    // saved, undone or changed elsewhere; never while typing
    final news =
        old.epoch != widget.epoch || old.field.text != widget.field.text;
    if (news && _text.text != _shown) _text.text = _shown;
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final field = widget.field;
    return Semantics(
      container: true, // or it is named after everything in the row
      label: widget.name,
      child: TextField(
        controller: _text,
        enabled: widget.enabled,
        autocorrect: false,
        keyboardType: field.isNumber
            ? TextInputType.numberWithOptions(
                decimal: field.type == ConfigType.decimal,
                signed: (field.min ?? -1) < 0,
              )
            : TextInputType.text,
        textInputAction: TextInputAction.done,
        onChanged: widget.onEdit,
        // keeps the focus, so a refused value can be corrected straight away
        onEditingComplete: () {},
        onSubmitted: (_) => widget.onSubmit(),
        decoration: _outlined(
          context,
          InputDecoration(
            hintText: field.placeholder.isEmpty ? null : field.placeholder,
            suffixText: field.unit.isEmpty ? null : field.unit,
          ),
          error: widget.form.error(field) != null,
        ),
      ),
    );
  }
}

/// A password or token. The saved one can be replaced or cleared, never seen.
class _SecretControl extends StatefulWidget {
  _SecretControl({
    required this.name,
    required this.field,
    required this.form,
    required this.onEdit,
    required this.onSubmit,
    required this.enabled,
  }) : epoch = form.epoch(field);
  final String name;
  final ConfigField field;
  final ConfigForm form;
  final ValueChanged<Object> onEdit;
  final VoidCallback onSubmit;
  final bool enabled;
  final int epoch;

  @override
  State<_SecretControl> createState() => _SecretControlState();
}

class _SecretControlState extends State<_SecretControl> {
  late final _text = TextEditingController(text: _typed);
  final _focus = FocusNode();
  late bool _open = _typed.isNotEmpty;

  // Always hidden at first, so also after the settings were locked: that takes
  // this off the screen, keeping only what was typed (in the form).
  bool _hidden = true;

  /// What was typed before this was taken off the screen (locked settings).
  String get _typed => switch (widget.form.edit(widget.field)) {
    final String typed => typed,
    _ => '',
  };

  @override
  void didUpdateWidget(_SecretControl old) {
    super.didUpdateWidget(old);
    if (old.epoch != widget.epoch) {
      _text.text = _typed;
      _open = _typed.isNotEmpty;
      _hidden = true;
    }
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final field = widget.field;
    final label = field.label;
    if (!_open) {
      final colors = context.appColors;
      return Semantics(
        container: true,
        label: widget.name,
        child: Wrap(
          spacing: Space.sm,
          runSpacing: Space.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (field.isSet)
              ToneChip('Set', tone: colors.ok, icon: Icons.lock_outline)
            else
              ToneChip(
                // the agent may have one of its own
                field.setOnAgent && field.source == ConfigSource.builtIn
                    ? 'Not set here'
                    : 'Not set',
                tone: colors.neutral,
              ),
            const SizedBox(width: Space.xs),
            OutlinedButton(
              onPressed: widget.enabled
                  ? () {
                      setState(() => _open = true);
                      // not `autofocus`: that leaves the focus in a field that
                      // has it, and the password would be typed there for all
                      // to see
                      _focus.requestFocus();
                    }
                  : null,
              child: Text(
                field.isSet ? 'Change' : 'Enter',
                semanticsLabel: '${field.isSet ? 'Change' : 'Enter'} $label',
              ),
            ),
            if (field.isSet)
              TextButton(
                onPressed: widget.enabled
                    ? () => widget.onEdit(ConfigAction.clear)
                    : null,
                child: Text('Clear', semanticsLabel: 'Clear $label'),
              ),
          ],
        ),
      );
    }
    return Semantics(
      container: true,
      label: 'New ${widget.name}',
      child: TextField(
        controller: _text,
        enabled: widget.enabled,
        obscureText: _hidden,
        focusNode: _focus,
        autocorrect: false,
        enableSuggestions: false,
        textInputAction: TextInputAction.done,
        // emptied again: no change, but the field stays
        onChanged: widget.onEdit,
        onEditingComplete: () {},
        onSubmitted: (_) => widget.onSubmit(),
        decoration: _outlined(
          context,
          InputDecoration(
            hintText: field.placeholder.isEmpty
                ? 'New value'
                : field.placeholder,
            suffixIcon: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: _hidden ? 'Show $label' : 'Hide $label',
                  icon: Icon(
                    _hidden
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                  ),
                  onPressed: () => setState(() => _hidden = !_hidden),
                ),
                IconButton(
                  tooltip: field.isSet ? 'Keep the current one' : 'Cancel',
                  icon: const Icon(Icons.close),
                  onPressed: () {
                    setState(() {
                      _text.clear();
                      _open = false;
                      _hidden = true;
                    });
                    widget.onEdit('');
                  },
                ),
              ],
            ),
          ),
          error: widget.form.error(field) != null,
        ),
      ),
    );
  }
}

/// A list of short texts, one per line, with a field to add more. What is in
/// that field counts as an entry too, added or not.
class _ListControl extends StatefulWidget {
  _ListControl({
    required this.name,
    required this.field,
    required this.form,
    required this.onEdit,
    required this.enabled,
  }) : epoch = form.epoch(field);
  final String name;
  final ConfigField field;
  final ConfigForm form;
  final ValueChanged<Object> onEdit;
  final bool enabled;
  final int epoch;

  @override
  State<_ListControl> createState() => _ListControlState();
}

class _ListControlState extends State<_ListControl> {
  final _next = TextEditingController();
  final _nextFocus = FocusNode();
  late List<String> _items = _shown;

  List<String> get _shown => switch (widget.form.edit(widget.field)) {
    final List<String> edited => [...edited],
    _ => widget.field.items,
  };

  @override
  void didUpdateWidget(_ListControl old) {
    super.didUpdateWidget(old);
    final reloaded =
        widget.form.edit(widget.field) == null &&
        !listEquals(old.field.items, widget.field.items);
    if (old.epoch != widget.epoch || reloaded) {
      _items = _shown;
      _next.clear();
    }
  }

  @override
  void dispose() {
    _next.dispose();
    _nextFocus.dispose();
    super.dispose();
  }

  List<String> get _all => [
    ..._items,
    if (_next.text.trim().isNotEmpty) _next.text.trim(),
  ];

  void _add() {
    final entry = _next.text.trim();
    if (entry.isEmpty) return;
    setState(() {
      if (!_items.contains(entry)) _items = [..._items, entry];
      _next.clear();
    });
    widget.onEdit(_all);
    _nextFocus.requestFocus(); // ready for another one
  }

  void _remove(int index) {
    setState(() => _items = [..._items]..removeAt(index));
    widget.onEdit(_all);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final field = widget.field;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_items.isNotEmpty)
          Container(
            margin: const EdgeInsets.only(bottom: Space.sm),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(Radii.md),
              border: Border.all(color: theme.colorScheme.outlineVariant),
            ),
            child: Column(
              children: [
                for (final (i, item) in _items.indexed) ...[
                  if (i > 0) const Divider(),
                  Row(
                    children: [
                      const SizedBox(width: Space.md),
                      Expanded(
                        child: Text(
                          item,
                          style: theme.textTheme.bodyLarge?.tabular,
                        ),
                      ),
                      IconButton(
                        tooltip: 'Remove $item',
                        icon: const Icon(Icons.close, size: 20),
                        onPressed: widget.enabled ? () => _remove(i) : null,
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        Semantics(
          container: true,
          label: 'Add to ${widget.name}',
          child: TextField(
            controller: _next,
            enabled: widget.enabled,
            focusNode: _nextFocus,
            autocorrect: false,
            textInputAction: TextInputAction.done,
            onChanged: (_) => widget.onEdit(_all),
            onEditingComplete: () {},
            onSubmitted: (_) => _add(),
            decoration: _outlined(
              context,
              InputDecoration(
                hintText: field.placeholder.isEmpty
                    ? 'Add another'
                    : field.placeholder,
                suffixIcon: IconButton(
                  tooltip: 'Add',
                  icon: const Icon(Icons.add),
                  onPressed: widget.enabled ? _add : null,
                ),
              ),
              error: widget.form.error(field) != null,
            ),
          ),
        ),
      ],
    );
  }
}
