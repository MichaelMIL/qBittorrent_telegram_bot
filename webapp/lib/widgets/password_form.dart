import 'package:material_ui/material_ui.dart';
import 'package:qbit_web/theme.dart';

/// Centred card for a short form (log in, unlock). Scrolls when the window or
/// the on-screen keyboard leaves too little room.
class FormCard extends StatelessWidget {
  const FormCard({required this.children, super.key});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(Space.lg),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(Space.xl),
              child: AutofillGroup(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: children,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// Password input with a show/hide button; Enter calls [onSubmitted].
class PasswordField extends StatefulWidget {
  const PasswordField({
    required this.controller,
    required this.label,
    required this.onSubmitted,
    super.key,
    this.helper,
    this.autofocus = false,
    this.autofill = true,
  });
  final TextEditingController controller;
  final String label;
  final String? helper;
  final bool autofocus;
  final VoidCallback onSubmitted;

  /// Whether the browser may offer a saved password, which only makes sense
  /// for this app's own.
  final bool autofill;

  @override
  State<PasswordField> createState() => _PasswordFieldState();
}

class _PasswordFieldState extends State<PasswordField> {
  bool _hidden = true;

  @override
  Widget build(BuildContext context) => TextField(
    controller: widget.controller,
    obscureText: _hidden,
    autofocus: widget.autofocus,
    autofillHints: widget.autofill ? const [AutofillHints.password] : null,
    autocorrect: false,
    enableSuggestions: false,
    textInputAction: TextInputAction.done,
    // keeps the focus, so a wrong password can be retyped straight away
    onEditingComplete: () {},
    onSubmitted: (_) => widget.onSubmitted(),
    decoration: InputDecoration(
      labelText: widget.label,
      helperText: widget.helper,
      helperMaxLines: 3,
      prefixIcon: const Icon(Icons.lock_outline),
      suffixIcon: IconButton(
        tooltip: _hidden ? 'Show password' : 'Hide password',
        icon: Icon(
          _hidden ? Icons.visibility_outlined : Icons.visibility_off_outlined,
        ),
        onPressed: () => setState(() => _hidden = !_hidden),
      ),
    ),
  );
}

/// Why the form was refused; announced to screen readers.
class FormError extends StatelessWidget {
  const FormError(this.message, {super.key});
  final String message;

  @override
  Widget build(BuildContext context) {
    final tone = context.appColors.error;
    return Semantics(
      liveRegion: true,
      container: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: tone.container,
          borderRadius: BorderRadius.circular(Radii.md),
        ),
        child: Padding(
          padding: const EdgeInsets.all(Space.md),
          child: Row(
            children: [
              Icon(Icons.error_outline, size: 20, color: tone.onContainer),
              const SizedBox(width: Space.sm),
              Expanded(
                child: Text(
                  message,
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

/// Full-width submit button whose icon turns into a spinner while [busy].
class BusyButton extends StatelessWidget {
  const BusyButton({
    required this.icon,
    required this.label,
    required this.busy,
    required this.onPressed,
    super.key,
  });
  final IconData icon;
  final String label;
  final bool busy;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => FilledButton.icon(
    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
    onPressed: busy ? null : onPressed,
    icon: busy
        ? const SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : Icon(icon),
    label: Text(label),
  );
}
