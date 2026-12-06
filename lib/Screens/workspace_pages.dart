import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config.dart';
import '../models/chat_models.dart';
import '../services/auth_service.dart';
import '../services/chat_api.dart';
import '../services/chat_controller.dart';

class UserAvatar extends StatelessWidget {
  const UserAvatar({super.key, required this.user, this.radius = 19});
  final User user;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final parts = AuthService.displayName(user)
        .trim()
        .split(RegExp(r'\s+'))
        .where((part) => part.isNotEmpty);
    final initials = parts
        .take(2)
        .map((part) => part.characters.first.toUpperCase())
        .join();
    final colors = Theme.of(context).colorScheme;
    return CircleAvatar(
      radius: radius,
      backgroundColor: colors.primaryContainer,
      foregroundColor: colors.onPrimaryContainer,
      child: Text(initials.isEmpty ? '?' : initials),
    );
  }
}

Future<bool> confirmAction(
  BuildContext context,
  String title,
  String description,
  String confirm,
) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(description),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(confirm),
          ),
        ],
      ),
    ) ??
    false;

void showNotice(BuildContext context, String text) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

class WorkspaceScroll extends StatelessWidget {
  const WorkspaceScroll({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 18),
    child: Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    ),
  );
}

class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key, required this.auth, required this.user});
  final AuthService auth;
  final User user;

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  late final _name = TextEditingController(
    text: AuthService.displayName(widget.user),
  );
  bool _busy = false;

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty || name.length > 80) {
      showNotice(context, 'Enter a display name between 1 and 80 characters.');
      return;
    }
    setState(() => _busy = true);
    try {
      await widget.auth.updateName(name);
      if (mounted) showNotice(context, 'Profile saved.');
    } catch (problem) {
      if (mounted) showNotice(context, AuthService.message(problem));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => WorkspaceScroll(
    children: [
      Text('Your account', style: Theme.of(context).textTheme.headlineMedium),
      const SizedBox(height: 20),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  UserAvatar(user: widget.user, radius: 28),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          AuthService.displayName(widget.user),
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        Text(widget.user.email ?? 'Email unavailable'),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 24),
              TextField(
                controller: _name,
                enabled: !_busy,
                maxLength: 80,
                decoration: const InputDecoration(labelText: 'Display name'),
                onSubmitted: (_) {
                  if (!_busy) _save();
                },
              ),
              const SizedBox(height: 8),
              FilledButton(
                onPressed: _busy ? null : _save,
                child: Text(_busy ? 'Saving…' : 'Save changes'),
              ),
            ],
          ),
        ),
      ),
    ],
  );
}

class SettingsPage extends StatefulWidget {
  const SettingsPage({
    super.key,
    required this.controller,
    required this.theme,
    required this.onThemeChanged,
  });
  final ChatController controller;
  final ThemeMode theme;
  final Future<void> Function(ThemeMode) onThemeChanged;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  bool _saving = false;

  Future<void> _save(Future<void> Function() action) async {
    setState(() => _saving = true);
    try {
      await action();
    } catch (problem) {
      if (mounted) showNotice(context, requestError(problem));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final theme = Theme.of(context);
    return WorkspaceScroll(
      children: [
        Text('Preferences', style: theme.textTheme.headlineMedium),
        const SizedBox(height: 20),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Appearance', style: theme.textTheme.titleMedium),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final item in ThemeMode.values)
                      ChoiceChip(
                        label: Text(
                          item.name[0].toUpperCase() + item.name.substring(1),
                        ),
                        selected: widget.theme == item,
                        onSelected: _saving
                            ? null
                            : (yes) {
                                if (yes) {
                                  _save(() => widget.onThemeChanged(item));
                                }
                              },
                      ),
                  ],
                ),
                const SizedBox(height: 22),
                DropdownButtonFormField<String>(
                  key: ValueKey(controller.defaultKey),
                  initialValue:
                      controller.models.any(
                        (item) => item.key == controller.defaultKey,
                      )
                      ? controller.defaultKey
                      : '',
                  decoration: const InputDecoration(
                    labelText: 'Default model for new conversations',
                  ),
                  isExpanded: true,
                  items: [
                    const DropdownMenuItem(
                      value: '',
                      child: Text('Use last selected model'),
                    ),
                    for (final item in controller.models)
                      DropdownMenuItem(
                        value: item.key,
                        enabled: item.available,
                        child: Text('${item.name} · ${item.location}'),
                      ),
                  ],
                  onChanged: _saving || controller.initializing
                      ? null
                      : (value) => _save(
                          () => controller.setDefault(
                            controller.models
                                .where((item) => item.key == value)
                                .firstOrNull,
                          ),
                        ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 24),
        Row(
          children: [
            Expanded(
              child: Text('Provider status', style: theme.textTheme.titleLarge),
            ),
            IconButton(
              tooltip: 'Refresh provider status',
              onPressed: controller.loadingModels
                  ? null
                  : controller.refreshModels,
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
        ),
        if (controller.loadingModels) const LinearProgressIndicator(),
        if (controller.modelError case final error?)
          Text(error, style: TextStyle(color: theme.colorScheme.error)),
        for (final model in controller.models)
          ListTile(
            leading: Icon(
              model.cloud ? Icons.cloud_outlined : Icons.computer_outlined,
            ),
            title: Text('${model.name} · ${model.location}'),
            subtitle: Text('${model.providerName} · ${model.status}'),
            trailing: Icon(
              model.available
                  ? Icons.check_circle_outline
                  : Icons.remove_circle_outline,
            ),
          ),
        if (controller.health.isNotEmpty)
          for (final (key, label) in [
            ('embedding', 'Document embeddings'),
            ('chromadb', 'Document index'),
            ('gemini', 'Gemini visual analysis'),
          ])
            ListTile(
              title: Text(label),
              subtitle: Text(
                (controller.health[key] as Map?)?[key == 'gemini'
                            ? 'vision_available'
                            : 'available'] ==
                        true
                    ? 'Available'
                    : 'Unavailable',
              ),
            ),
        const SizedBox(height: 18),
        Card(
          child: ListTile(
            leading: const Icon(Icons.info_outline_rounded),
            title: const Text('EMSI Assistant · 1.0'),
            subtitle: Text('FastAPI endpoint\n${AppConfig.backendUrl}'),
          ),
        ),
      ],
    );
  }
}

class HistoryPage extends StatefulWidget {
  const HistoryPage({super.key, required this.controller, this.onOpen});
  final ChatController controller;
  final ValueChanged<Conversation>? onOpen;

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  late Future<List<Conversation>> _query = widget.controller.store.history();
  bool _editing = false;

  void _reload() => setState(() => _query = widget.controller.store.history());

  Future<void> _rename(Conversation conversation) async {
    var value = conversation.title;
    final title = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Rename conversation'),
        content: TextFormField(
          initialValue: conversation.title,
          maxLength: 150,
          autofocus: true,
          onChanged: (text) => value = text,
          onFieldSubmitted: (_) => Navigator.pop(context, value.trim()),
          decoration: const InputDecoration(labelText: 'Title'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, value.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (title == null || !mounted) return;
    if (title.isEmpty) {
      showNotice(context, 'Enter a conversation title.');
      return;
    }
    await _mutate(() => widget.controller.store.rename(conversation.id, title));
  }

  Future<void> _delete(Conversation conversation) async {
    final approved = await confirmAction(
      context,
      'Delete conversation?',
      '“${conversation.title}” and its documents and messages will be permanently deleted.',
      'Delete',
    );
    if (approved && mounted) {
      await _mutate(
        () => widget.controller.deleteConversation(conversation.id),
      );
    }
  }

  Future<void> _mutate(Future<void> Function() action) async {
    if (_editing) return;
    setState(() => _editing = true);
    try {
      await action();
      if (mounted) _reload();
    } catch (error) {
      if (mounted) showNotice(context, requestError(error));
    } finally {
      if (mounted) setState(() => _editing = false);
    }
  }

  @override
  Widget build(BuildContext context) => WorkspaceScroll(
    children: [
      Row(
        children: [
          Expanded(
            child: Text(
              'Recent conversations',
              style: Theme.of(context).textTheme.headlineMedium,
            ),
          ),
          IconButton(
            tooltip: 'Refresh history',
            onPressed: _reload,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      const SizedBox(height: 18),
      FutureBuilder<List<Conversation>>(
        future: _query,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const LinearProgressIndicator();
          }
          if (snapshot.hasError) return Text(requestError(snapshot.error!));
          final records = snapshot.data ?? [];
          if (records.isEmpty) {
            return const Text('Your saved conversations will appear here.');
          }
          return Column(
            children: [
              for (final record in records)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Card(
                    child: ListTile(
                      leading: Icon(
                        record.mode == 'rag'
                            ? Icons.description_outlined
                            : Icons.chat_bubble_outline,
                      ),
                      title: Text(
                        record.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        '${MaterialLocalizations.of(context).formatMediumDate(record.updatedAt)} · ${record.model}',
                      ),
                      onTap: widget.onOpen == null || _editing
                          ? null
                          : () => widget.onOpen!(record),
                      trailing: PopupMenuButton<String>(
                        enabled: widget.onOpen != null && !_editing,
                        tooltip: 'Conversation actions',
                        onSelected: (action) => action == 'rename'
                            ? _rename(record)
                            : _delete(record),
                        itemBuilder: (context) => const [
                          PopupMenuItem(value: 'rename', child: Text('Rename')),
                          PopupMenuItem(value: 'delete', child: Text('Delete')),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    ],
  );
}

class HelpPage extends StatelessWidget {
  const HelpPage({super.key});

  @override
  Widget build(BuildContext context) => const WorkspaceScroll(
    children: [
      _HelpItem(
        'Start a chat',
        'Select a model, type a message and select Send. Your messages are saved in Chat History. You can stop or regenerate the latest answer.',
      ),
      _HelpItem(
        'Change models',
        'Open the model picker in AI Chat. The next response uses the new model and recent conversation context. Settings lets you choose a default model.',
      ),
      _HelpItem(
        'Ollama and Gemini',
        'Ollama generates answers on the backend host. Gemini generates answers on Google’s servers. If you choose Gemini, the app asks permission to send your prompt and relevant context.',
      ),
      _HelpItem(
        'Import a document',
        'Use the paperclip to upload a PDF or UTF-8 TXT up to 20 MB. For PDFs, choose local text and table extraction or allow Gemini to analyze selected visual pages. Wait until indexing finishes.',
      ),
      _HelpItem(
        'Chat with your documents',
        'Document Chat searches the indexed text, tables and visual descriptions for relevant excerpts. Both chat providers can use the same index. Normal Chat skips the index.',
      ),
      _HelpItem(
        'Open a source',
        'Select a source under an answer to read its excerpt and open the original PDF page. You can request Gemini analysis for that specific page.',
      ),
    ],
  );
}

class _HelpItem extends StatelessWidget {
  const _HelpItem(this.title, this.description);
  final String title;
  final String description;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 6),
            Text(description),
          ],
        ),
      ),
    ),
  );
}
