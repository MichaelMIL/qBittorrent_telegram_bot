import 'dart:async';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import 'package:qbit_web/api/client.dart';
import 'package:qbit_web/models.dart';
import 'package:qbit_web/state.dart';
import 'package:qbit_web/theme.dart';
import 'package:qbit_web/widgets/common.dart';
import 'package:qbit_web/widgets/release_row.dart';
import 'package:qbit_web/widgets/sheets.dart';

/// What is being added: a HeBits release, a magnet link, or a .torrent file.
class AddSource {
  AddSource.hebits({
    required this.tid,
    required this.title,
    this.gid,
    this.series,
    this.seriesDefault,
  }) : magnet = null,
       fileBytes = null;

  AddSource.magnet(this.magnet)
    : tid = null,
      title = 'magnet link',
      gid = null,
      series = null,
      seriesDefault = null,
      fileBytes = null;

  AddSource.file(this.fileBytes, this.title)
    : tid = null,
      magnet = null,
      gid = null,
      series = null,
      seriesDefault = null;

  final int? tid;
  final String title;
  final String? gid;
  final String? series;
  final SeriesDefault? seriesDefault;
  final String? magnet;
  final Uint8List? fileBytes;
}

/// Result of a label picker: null = cancelled, '' = "none", otherwise a name.
typedef Choice = String?;

const _newSentinel = '\u0000new';

/// List of qBittorrent tags or categories with "new" and "none".
Future<Choice> pickLabel(
  BuildContext context, {
  required String title,
  required List<String> options,
  required String noneLabel,
  required String newLabel,
  required IconData icon,
  String? subtitle,
  String? current,
  bool allowNone = true,
}) async {
  final choice = await showPicker<String>(
    context,
    title: title,
    subtitle: subtitle,
    children: (ctx, _) => [
      if (allowNone)
        ListTile(
          leading: const Icon(Icons.block),
          title: Text(noneLabel),
          onTap: () => Navigator.pop(ctx, ''),
        ),
      for (final o in options)
        ListTile(
          leading: Icon(icon),
          title: Text(o),
          selected: o == current,
          trailing: o == current ? const Icon(Icons.check) : null,
          onTap: () => Navigator.pop(ctx, o),
        ),
      const Divider(height: Space.lg),
      ListTile(
        leading: const Icon(Icons.add),
        title: Text(newLabel),
        onTap: () => Navigator.pop(ctx, _newSentinel),
      ),
    ],
  );
  if (choice != _newSentinel) return choice;
  if (!context.mounted) return null;
  final name = await promptText(
    context,
    title: newLabel.replaceAll('…', ''),
    hint: 'Name',
  );
  return name?.replaceAll(',', ' ').trim();
}

Future<Choice> pickTag(
  BuildContext context, {
  String? current,
  String title = 'Choose a tag',
  String? subtitle,
}) async {
  final api = AppScope.read(context).api;
  final tags = await guard(
    context,
    () async => stringList((await api.get('/api/tags'))['tags']),
  );
  if (tags == null || !context.mounted) return null;
  return pickLabel(
    context,
    title: title,
    subtitle: subtitle,
    options: tags,
    noneLabel: 'No tag',
    newLabel: 'New tag…',
    icon: Icons.label_outline,
    current: current,
  );
}

Future<Choice> pickCategory(
  BuildContext context, {
  String? current,
  String title = 'Choose a category',
  String? subtitle,
  bool allowNone = true,
}) async {
  final api = AppScope.read(context).api;
  final cats = await guard(
    context,
    () async => stringList((await api.get('/api/categories'))['categories']),
  );
  if (cats == null || !context.mounted) return null;
  return pickLabel(
    context,
    title: title,
    subtitle: subtitle,
    options: cats,
    noneLabel: 'No category',
    newLabel: 'New category…',
    icon: Icons.folder_outlined,
    current: current,
    allowNone: allowNone,
  );
}

const resolutions = ['2160p', '1080p', '720p', '480p'];

/// Resolution dialog: returns null when cancelled, '' for "any".
Future<String?> pickResolution(
  BuildContext context, {
  String? title,
  String? body,
  String cancel = 'Cancel',
}) {
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title ?? 'Preferred resolution'),
      scrollable: true,
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (body != null) ...[
              Text(body),
              const SizedBox(height: Space.lg),
            ],
            Wrap(
              spacing: Space.sm,
              runSpacing: Space.sm,
              children: [
                for (final r in resolutions)
                  ActionChip(
                    label: Text(r),
                    onPressed: () => Navigator.pop(ctx, r),
                  ),
                ActionChip(
                  avatar: const Icon(Icons.all_inclusive, size: 18),
                  label: const Text('Any resolution'),
                  onPressed: () => Navigator.pop(ctx, ''),
                ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: Text(cancel),
        ),
      ],
    ),
  );
}

enum _DefaultChoice { use, manual, forget }

/// The bot's add flow: offer the series default, else tag → category, then
/// add, then offer to remember the choice for the series. Returns true on add.
Future<bool> startAdd(BuildContext context, AddSource source) async {
  final state = AppScope.read(context);
  String? tag;
  String? category;
  var useDefault = false;
  final def = source.seriesDefault;

  if (def != null) {
    final choice = await showDialog<_DefaultChoice>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add with the series default?'),
        scrollable: true,
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TitleText(source.title, maxLines: 3),
              const SizedBox(height: Space.md),
              DefaultSummary(
                def,
                style: Theme.of(ctx).textTheme.titleSmall,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, _DefaultChoice.forget),
            child: const Text('Forget default'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, _DefaultChoice.manual),
            child: const Text('Choose manually'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, _DefaultChoice.use),
            child: const Text('Use default'),
          ),
        ],
      ),
    );
    if (choice == null) return false;
    if (choice == _DefaultChoice.forget) {
      if (!context.mounted) return false;
      final forgotten = await guard(
        context,
        () => state.api.delete('/api/defaults/${source.gid}'),
      );
      if (forgotten != null) {
        state.bumpFavorites();
        if (context.mounted) showSnack(context, 'Series default forgotten.');
      }
    }
    if (choice == _DefaultChoice.use) {
      useDefault = true;
      tag = def.tag;
      category = def.category;
    }
  }

  if (!useDefault) {
    if (!context.mounted) return false;
    final t = await pickTag(context, subtitle: source.title);
    if (t == null) return false;
    tag = t.isEmpty ? null : t;
    if (!context.mounted) return false;
    final c = await pickCategory(context, subtitle: source.title);
    if (c == null) return false;
    category = c.isEmpty ? null : c;
  }
  if (!context.mounted) return false;

  showSnack(context, 'Adding ${source.title}…');
  Json? result;
  try {
    if (source.tid != null) {
      result = await state.api.post('/api/add/hebits', {
        'tid': source.tid,
        'title': source.title,
        'gid': source.gid,
        'series': source.series,
        'tag': tag,
        'category': category,
      });
    } else if (source.magnet != null) {
      result = await state.api.post('/api/add/magnet', {
        'magnet': source.magnet,
        'tag': tag,
        'category': category,
      });
    } else {
      result = await state.api.upload(
        '/api/add/file',
        bytes: source.fileBytes!,
        filename: source.title,
        fields: {'tag': ?tag, 'category': ?category},
      );
    }
  } on ApiException catch (e) {
    if (context.mounted) showSnack(context, e.message, error: true);
    return false;
  }
  if (!context.mounted) return true;

  final parts = [
    if (tag != null) 'tag “$tag”',
    if (category != null) 'category “$category”',
  ];
  final suffix = parts.isEmpty ? '' : ' with ${parts.join(' and ')}';
  final watched = result['watched'] == true
      ? " You'll be notified when it's done."
      : '';
  showSnack(context, 'Added ${source.title}$suffix.$watched');
  unawaited(state.refreshStatus());

  if (result['offer_default'] == true &&
      source.gid != null &&
      category != null) {
    final series = source.series ?? source.title;
    final res = await pickResolution(
      context,
      title: 'Make “$category” the default for this series?',
      body:
          'New episodes of $series can then be added in one tap. Auto-add only '
          'grabs episodes in the resolution you choose here; anything else is '
          'offered as a notification instead.',
      cancel: 'Not now',
    );
    if (res == null || !context.mounted) return true;
    final saved = await guard(
      context,
      () => state.api.put('/api/defaults/${source.gid}', {
        'name': series,
        'tag': tag,
        'category': category,
        'resolution': res.isEmpty ? null : res,
      }),
    );
    if (saved != null) {
      state.bumpFavorites();
      if (context.mounted) showSnack(context, 'Default saved for $series.');
    }
  }
  return true;
}

/// Tag → category → resolution wizard used from the favorites screen to set
/// (or edit) a series default; optionally flips auto-add on afterwards.
Future<bool> runDefaultWizard(
  BuildContext context, {
  required String gid,
  required String name,
  SeriesDefault? current,
  bool enableAuto = false,
}) async {
  final state = AppScope.read(context);
  final t = await pickTag(
    context,
    title: 'Tag for new episodes',
    subtitle: name,
    current: current?.tag,
  );
  if (t == null || !context.mounted) return false;
  final c = await pickCategory(
    context,
    title: 'Category for new episodes',
    subtitle: name,
    current: current?.category,
    allowNone: false,
  );
  if (c == null || c.isEmpty || !context.mounted) return false;
  final r = await pickResolution(
    context,
    body: 'For $name. Auto-add only grabs episodes in this resolution.',
  );
  if (r == null || !context.mounted) return false;
  final saved = await guard(
    context,
    () => state.api.put('/api/defaults/$gid', {
      'name': name,
      'tag': t.isEmpty ? null : t,
      'category': c,
      'resolution': r.isEmpty ? null : r,
    }),
  );
  if (saved == null) return false;
  if (enableAuto && context.mounted) {
    final ok = await guard(
      context,
      () => state.api.patch('/api/favorites/$gid', {'auto': true}),
    );
    // on failure the error is already on screen; the default was saved
    if (ok != null && context.mounted) {
      showSnack(context, 'Default saved, auto-add is on.');
    }
  } else if (context.mounted) {
    showSnack(context, 'Default saved for $name.');
  }
  state.bumpFavorites();
  return true;
}

/// The series default stored for a HeBits group, if any (used when adding
/// from a notification, where the event doesn't carry it).
Future<SeriesDefault?> fetchDefault(BuildContext context, String gid) async {
  final data = await guard(
    context,
    () => AppScope.read(context).api.get('/api/defaults'),
  );
  if (data == null) return null;
  return SeriesDefault.maybe(jsonMap(data['defaults'])[gid]);
}

/// "Add something" entry point: magnet link or .torrent file.
Future<void> addManually(BuildContext context) async {
  final which = await showPicker<String>(
    context,
    title: 'Add torrent',
    children: (ctx, _) => [
      ListTile(
        leading: const Icon(Icons.link),
        title: const Text('Magnet link'),
        subtitle: const Text('Paste a magnet: address'),
        onTap: () => Navigator.pop(ctx, 'magnet'),
      ),
      ListTile(
        leading: const Icon(Icons.upload_file),
        title: const Text('.torrent file'),
        subtitle: const Text('Pick a file from this device'),
        onTap: () => Navigator.pop(ctx, 'file'),
      ),
    ],
  );
  if (which == null || !context.mounted) return;
  if (which == 'magnet') {
    final magnet = await showDialog<String>(
      context: context,
      builder: (_) => const _MagnetDialog(),
    );
    if (magnet == null || !context.mounted) return;
    await startAdd(context, AddSource.magnet(magnet));
  } else {
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['torrent'],
      withData: true,
    );
    final file = picked?.files.firstOrNull;
    if (file == null || file.bytes == null || !context.mounted) return;
    await startAdd(context, AddSource.file(file.bytes, file.name));
  }
}

/// Asks for a magnet link and only closes with something that looks like one.
class _MagnetDialog extends StatefulWidget {
  const _MagnetDialog();

  @override
  State<_MagnetDialog> createState() => _MagnetDialogState();
}

class _MagnetDialogState extends State<_MagnetDialog> {
  final _link = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _link.dispose();
    super.dispose();
  }

  void _submit() {
    final link = _link.text.trim();
    const scheme = 'magnet:';
    if (link.toLowerCase().startsWith(scheme)) {
      // the server only knows the scheme in lower case
      return Navigator.pop(context, scheme + link.substring(scheme.length));
    }
    setState(() => _error = 'A magnet link starts with “magnet:”');
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Magnet link'),
    scrollable: true,
    content: SizedBox(
      width: 480,
      child: TextField(
        controller: _link,
        autofocus: true,
        minLines: 3,
        maxLines: 6,
        keyboardType: TextInputType.multiline,
        decoration: InputDecoration(
          hintText: 'magnet:?xt=urn:btih:…',
          errorText: _error,
        ),
        onChanged: (_) {
          if (_error != null) setState(() => _error = null);
        },
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _submit, child: const Text('Continue')),
    ],
  );
}
