import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/chat_models.dart';
import '../services/auth_service.dart';
import '../services/chat_api.dart';
import '../services/chat_controller.dart';
import '../services/conversation_service.dart';
import '../theme.dart';
import 'ai_chat.page.dart';
import 'workspace_pages.dart';

enum WorkspacePage {
  chat('AI Chat', Icons.chat_bubble_outline_rounded),
  history('Chat History', Icons.history_rounded),
  profile('Profile', Icons.person_outline_rounded),
  settings('Settings', Icons.tune_rounded),
  help('Help', Icons.help_outline_rounded);

  const WorkspacePage(this.label, this.icon);
  final String label;
  final IconData icon;
}

class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    required this.auth,
    required this.user,
    required this.theme,
    required this.onThemeChanged,
    this.chatApi,
  });

  final AuthService auth;
  final User user;
  final ThemeMode theme;
  final Future<void> Function(ThemeMode) onThemeChanged;
  final ChatApi? chatApi;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  late final ChatController _chat;
  final _scaffold = GlobalKey<ScaffoldState>();
  var _page = WorkspacePage.chat;
  var _newChatCount = 0;
  var _loggingOut = false;

  @override
  void initState() {
    super.initState();
    _chat = ChatController(
      widget.chatApi ?? ChatApi(widget.auth),
      ConversationService(widget.auth.client, widget.user.id),
    );
    unawaited(_chat.initialize());
  }

  @override
  void dispose() {
    _chat.dispose();
    super.dispose();
  }

  void _navigate(WorkspacePage page) {
    _scaffold.currentState?.closeDrawer();
    setState(() => _page = page);
  }

  void _newChat() {
    _chat.newConversation();
    setState(() => _newChatCount++);
    _navigate(WorkspacePage.chat);
  }

  void _open(Conversation conversation) {
    unawaited(_chat.open(conversation));
    _navigate(WorkspacePage.chat);
  }

  Future<void> _logout() async {
    if (_loggingOut) return;
    _scaffold.currentState?.closeDrawer();
    _chat.stop();
    setState(() => _loggingOut = true);
    try {
      await widget.auth.signOut();
    } catch (problem) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(AuthService.message(problem))));
      }
    } finally {
      if (mounted) setState(() => _loggingOut = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _chat,
    builder: (context, _) => LayoutBuilder(
      builder: (context, bounds) {
        final wide = bounds.maxWidth >= 950;
        final locked = _chat.busy || _chat.loading || _chat.uploading != null;
        final sidebar = _Sidebar(
          user: widget.user,
          page: _page,
          navigate: _navigate,
          newChat: locked ? null : _newChat,
          logout: _loggingOut ? null : _logout,
        );
        return Scaffold(
          key: _scaffold,
          drawer: wide ? null : Drawer(width: 284, child: sidebar),
          body: Row(
            children: [
              if (wide) ...[
                SizedBox(width: 264, child: sidebar),
                const VerticalDivider(width: 1, thickness: 1),
              ],
              Expanded(
                child: SafeArea(
                  child: Column(
                    children: [
                      _TopBar(
                        page: _page,
                        menu: wide
                            ? null
                            : () => _scaffold.currentState?.openDrawer(),
                        trailing: _page == WorkspacePage.chat
                            ? ModelPicker(controller: _chat, enabled: !locked)
                            : null,
                      ),
                      const Divider(height: 1),
                      Expanded(
                        child: IndexedStack(
                          index: _page.index,
                          children: [
                            AIChatPage(
                              key: ValueKey(_newChatCount),
                              controller: _chat,
                            ),
                            _page == WorkspacePage.history
                                ? HistoryPage(
                                    controller: _chat,
                                    onOpen: locked ? null : _open,
                                  )
                                : const SizedBox.shrink(),
                            _page == WorkspacePage.profile
                                ? ProfilePage(
                                    auth: widget.auth,
                                    user: widget.user,
                                  )
                                : const SizedBox.shrink(),
                            _page == WorkspacePage.settings
                                ? SettingsPage(
                                    controller: _chat,
                                    theme: widget.theme,
                                    onThemeChanged: widget.onThemeChanged,
                                  )
                                : const SizedBox.shrink(),
                            _page == WorkspacePage.help
                                ? const HelpPage()
                                : const SizedBox.shrink(),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
}

class _TopBar extends StatelessWidget {
  const _TopBar({required this.page, this.menu, this.trailing});
  final WorkspacePage page;
  final VoidCallback? menu;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 64,
    child: Padding(
      padding: EdgeInsets.only(left: menu == null ? 24 : 8, right: 12),
      child: Row(
        children: [
          if (menu != null)
            IconButton(
              tooltip: 'Open navigation',
              onPressed: menu,
              icon: const Icon(Icons.menu_rounded),
            ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              page.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleLarge,
            ),
          ),
          ?trailing,
        ],
      ),
    ),
  );
}

class _Sidebar extends StatelessWidget {
  const _Sidebar({
    required this.user,
    required this.page,
    required this.navigate,
    this.newChat,
    this.logout,
  });

  final User user;
  final WorkspacePage page;
  final ValueChanged<WorkspacePage> navigate;
  final VoidCallback? newChat;
  final VoidCallback? logout;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Material(
      color: colors.surfaceContainerLow,
      child: SafeArea(
        child: LayoutBuilder(
          builder: (context, limits) => SingleChildScrollView(
            padding: const EdgeInsets.all(14),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: (limits.maxHeight - 28).clamp(0, double.infinity),
              ),
              child: IntrinsicHeight(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(
                        left: 8,
                        top: 8,
                        bottom: 22,
                      ),
                      child: Row(
                        children: [
                          const AssistantMark(size: 38),
                          const SizedBox(width: 10),
                          Flexible(
                            child: Text(
                              'EMSI Assistant',
                              style: theme.textTheme.titleMedium,
                            ),
                          ),
                        ],
                      ),
                    ),
                    ListTile(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      selected: page == WorkspacePage.profile,
                      selectedTileColor: colors.secondaryContainer,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 10,
                      ),
                      leading: UserAvatar(user: user),
                      title: Text(
                        AuthService.displayName(user),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        user.email ?? 'Profile',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onTap: () => navigate(WorkspacePage.profile),
                    ),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      onPressed: newChat,
                      icon: const Icon(Icons.add_rounded),
                      label: const Text('New Conversation'),
                    ),
                    const SizedBox(height: 16),
                    for (final item in [
                      WorkspacePage.chat,
                      WorkspacePage.history,
                      WorkspacePage.settings,
                      WorkspacePage.help,
                    ])
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: ListTile(
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          selectedTileColor: colors.secondaryContainer,
                          selectedColor: colors.onSecondaryContainer,
                          leading: Icon(item.icon),
                          title: Text(item.label),
                          selected: page == item,
                          onTap: () => navigate(item),
                        ),
                      ),
                    const Spacer(),
                    const SizedBox(height: 18),
                    const Divider(),
                    ListTile(
                      leading: const Icon(Icons.logout_rounded),
                      title: const Text('Logout'),
                      onTap: logout,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
