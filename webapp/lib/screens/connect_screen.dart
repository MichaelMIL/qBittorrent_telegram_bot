import 'package:material_ui/material_ui.dart';

import 'package:qbit_web/api/client.dart';
import 'package:qbit_web/state.dart';
import 'package:qbit_web/theme.dart';
import 'package:qbit_web/widgets/password_form.dart';

/// Server URL + password. Normally the app is served by the backend itself, so
/// a server that asked for a password needs nothing else and its address is
/// tucked away; `flutter run` builds and unreachable servers show it.
class ConnectScreen extends StatefulWidget {
  const ConnectScreen({super.key});

  @override
  State<ConnectScreen> createState() => _ConnectScreenState();
}

class _ConnectScreenState extends State<ConnectScreen> {
  final _url = TextEditingController();
  final _password = TextEditingController();
  bool _editServer = false;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final state = AppScope.read(context);
    _url.text = state.api.baseUrl;
    _editServer = !state.authRequired;
  }

  @override
  void dispose() {
    _url.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final state = AppScope.read(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    String? error;
    try {
      final ok = await state.connect(baseUrl: _url.text);
      if (!ok && state.authRequired) {
        if (_password.text.isEmpty) {
          error = 'This server needs a password.';
        } else {
          await state.login(_password.text);
        }
      } else if (!ok) {
        error = state.connectError;
      }
    } on ApiException catch (e) {
      error = e.message;
    }
    if (!mounted) return; // connected: the shell has taken over
    setState(() {
      _busy = false;
      _error = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final needsPassword = state.authRequired;
    return Scaffold(
      body: FormCard(
        children: [
          const Image(
            image: AssetImage('assets/logo.png'),
            width: 80,
            height: 80,
            excludeFromSemantics: true,
          ),
          const SizedBox(height: Space.md),
          Text(
            'Torrent butler',
            style: theme.textTheme.headlineSmall,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: Space.xs),
          Text(
            'qBittorrent, HeBits and Plex in one place',
            style: theme.textTheme.bodyMedium?.copyWith(color: muted),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: Space.xl),
          if (_editServer) ...[
            TextField(
              controller: _url,
              keyboardType: TextInputType.url,
              textInputAction: TextInputAction.next,
              autocorrect: false,
              decoration: const InputDecoration(
                labelText: 'Server address',
                hintText: 'http://192.168.1.50:8765',
                prefixIcon: Icon(Icons.dns_outlined),
              ),
            ),
            const SizedBox(height: Space.md),
          ],
          PasswordField(
            controller: _password,
            label: 'Password',
            autofocus: needsPassword,
            helper: needsPassword
                ? null
                : 'Leave empty if the server has no password',
            onSubmitted: _submit,
          ),
          if (_error ?? state.connectError case final String message) ...[
            const SizedBox(height: Space.md),
            FormError(message),
          ],
          const SizedBox(height: Space.lg),
          BusyButton(
            icon: Icons.login,
            label: 'Connect',
            busy: _busy,
            onPressed: _submit,
          ),
          if (!_editServer) ...[
            const SizedBox(height: Space.sm),
            TextButton(
              onPressed: () => setState(() => _editServer = true),
              child: const Text('Use another server'),
            ),
          ],
        ],
      ),
    );
  }
}
