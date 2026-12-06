import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'Screens/home.page.dart';
import 'Screens/login.page.dart';
import 'Screens/register.page.dart';
import 'config.dart';
import 'services/auth_service.dart';
import 'services/conversation_service.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!AppConfig.configured) {
    runApp(const MyApp());
    return;
  }
  try {
    await Supabase.initialize(
      url: AppConfig.supabaseUrl,
      publishableKey: AppConfig.supabaseKey,
    );
    runApp(MyApp(auth: AuthService(Supabase.instance.client)));
  } catch (_) {
    runApp(const MyApp(initializationFailed: true));
  }
}

class MyApp extends StatefulWidget {
  const MyApp({super.key, this.auth, this.initializationFailed = false});

  final AuthService? auth;
  final bool initializationFailed;

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  late final _local = SharedPreferencesAsync();
  final _navigator = GlobalKey<NavigatorState>();
  StreamSubscription<AuthState>? _session;
  User? _user;
  bool _register = false;
  ThemeMode _theme = ThemeMode.system;
  int _themeRevision = 0;

  @override
  void initState() {
    super.initState();
    _user = widget.auth?.user;
    if (_user case final user?) unawaited(_restoreTheme(user.id));
    _session = widget.auth?.changes.listen((state) {
      if (!mounted) return;
      final previous = _user?.id;
      setState(() {
        _user = state.session?.user;
        if (previous != _user?.id) {
          _theme = ThemeMode.system;
          _themeRevision++;
          _register = false;
        }
      });
      if (_user case final user? when user.id != previous) {
        unawaited(_restoreTheme(user.id));
      }
      if (previous != _user?.id) {
        _navigator.currentState?.popUntil((route) => route.isFirst);
      }
    }, onError: (Object _) {});
  }

  ThemeMode _parseTheme(String? name) =>
      ThemeMode.values.where((mode) => mode.name == name).firstOrNull ??
      ThemeMode.system;

  Future<void> _restoreTheme(String userId) async {
    final revision = _themeRevision;
    void set(String? value) {
      if (mounted && _user?.id == userId && _themeRevision == revision) {
        setState(() => _theme = _parseTheme(value));
      }
    }

    try {
      final local = await _local.getString('assistant.theme.$userId');
      if (local != null) set(local);
      final prefs = await ConversationService(
        widget.auth!.client,
        userId,
      ).preferences();
      if (prefs['theme'] case final String theme) {
        set(theme);
        if (mounted && _user?.id == userId && _themeRevision == revision) {
          await _local.setString('assistant.theme.$userId', theme);
        }
      }
    } catch (_) {
      // The device preference remains available when Supabase cannot be reached.
    }
  }

  Future<void> _changeTheme(ThemeMode choice) async {
    final userId = _user!.id;
    setState(() {
      _themeRevision++;
      _theme = choice;
    });
    await _local.setString('assistant.theme.$userId', choice.name);
    await ConversationService(
      widget.auth!.client,
      userId,
    ).setPreferences({'theme': choice.name});
  }

  @override
  void dispose() {
    unawaited(_session?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final auth = widget.auth;
    final user = _user;
    final Widget page;
    if (auth == null) {
      page = ConfigurationPage(
        initializationFailed: widget.initializationFailed,
      );
    } else if (user != null) {
      page = HomePage(
        key: ValueKey(user.id),
        auth: auth,
        user: user,
        theme: _theme,
        onThemeChanged: _changeTheme,
      );
    } else if (_register) {
      page = RegisterPage(
        auth: auth,
        showLogin: () => setState(() => _register = false),
      );
    } else {
      page = LoginPage(
        auth: auth,
        showRegister: () => setState(() => _register = true),
      );
    }
    return MaterialApp(
      navigatorKey: _navigator,
      title: 'EMSI Assistant',
      debugShowCheckedModeBanner: false,
      theme: assistantTheme(Brightness.light),
      darkTheme: assistantTheme(Brightness.dark),
      themeMode: _theme,
      home: page,
    );
  }
}

class ConfigurationPage extends StatelessWidget {
  const ConfigurationPage({super.key, required this.initializationFailed});
  final bool initializationFailed;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const AssistantMark(),
              const SizedBox(height: 24),
              Text(
                'Configure EMSI Assistant',
                style: Theme.of(context).textTheme.headlineMedium,
              ),
              const SizedBox(height: 12),
              Text(
                initializationFailed
                    ? 'Supabase could not initialize. Check the project URL and publishable key.'
                    : 'Start Flutter with SUPABASE_URL and SUPABASE_PUBLISHABLE_KEY. The project README has the setup steps.',
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
