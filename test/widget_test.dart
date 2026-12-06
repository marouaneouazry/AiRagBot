import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:flutter_app_3/main.dart';
import 'package:flutter_app_3/models/chat_models.dart';
import 'package:flutter_app_3/Screens/ai_chat.page.dart';
import 'package:flutter_app_3/Screens/home.page.dart';
import 'package:flutter_app_3/Screens/login.page.dart';
import 'package:flutter_app_3/Screens/register.page.dart';
import 'package:flutter_app_3/services/auth_service.dart';
import 'package:flutter_app_3/services/chat_api.dart';
import 'package:flutter_app_3/services/chat_controller.dart';
import 'package:flutter_app_3/services/conversation_service.dart';
import 'package:flutter_app_3/theme.dart';

void main() {
  const user = User(
    id: 'fixture-user',
    appMetadata: {},
    userMetadata: {'display_name': 'Test User'},
    aud: 'authenticated',
    email: 'person@example.com',
    createdAt: '2026-12-06',
  );

  http.Response jsonResponse(Object body) => http.Response(
    jsonEncode(body),
    200,
    headers: {'Content-Type': 'application/json; charset=utf-8'},
  );

  SupabaseClient testSupabase() => SupabaseClient(
    'https://example.com',
    'test-key',
    httpClient: MockClient((_) async => jsonResponse([])),
    authOptions: const AuthClientOptions(autoRefreshToken: false),
  );

  testWidgets('shows configuration when Supabase is absent', (tester) async {
    await tester.pumpWidget(const MyApp());
    expect(find.text('Configure EMSI Assistant'), findsOneWidget);
  });

  testWidgets('validates an invalid email before trying to sign in', (
    tester,
  ) async {
    final client = testSupabase();
    await tester.pumpWidget(
      MaterialApp(
        home: LoginPage(auth: AuthService(client), showRegister: () {}),
      ),
    );
    await tester.enterText(find.byType(TextFormField).first, 'invalid');
    await tester.tap(find.text('Sign in'));
    await tester.pump();
    expect(find.text('Enter a valid email address.'), findsOneWidget);
    expect(find.text('Enter your password.'), findsOneWidget);
  });

  testWidgets('checks password confirmation before registration', (
    tester,
  ) async {
    final client = testSupabase();
    await tester.pumpWidget(
      MaterialApp(
        home: RegisterPage(auth: AuthService(client), showLogin: () {}),
      ),
    );
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), 'Test User');
    await tester.enterText(fields.at(1), 'person@example.com');
    await tester.enterText(fields.at(2), 'valid-password');
    await tester.enterText(fields.at(3), 'different-password');
    await tester.ensureVisible(find.text('Create account'));
    await tester.tap(find.text('Create account'));
    await tester.pump();
    expect(find.text('The passwords do not match.'), findsOneWidget);
  });

  test('decodes NDJSON and UTF-8 split across network chunks', () async {
    final bytes = utf8.encode(
      '{"type":"delta","text":"été"}\n{"type":"done","status":"complete"}\n',
    );
    final fragments = Stream<List<int>>.fromIterable([
      for (final byte in bytes) [byte],
    ]);
    final events = await ChatApi.decodeEvents(fragments).toList();
    expect(events.first['text'], 'été');
    expect(events.last['status'], 'complete');
  });

  testWidgets('opens help and settings from the mobile drawer', (tester) async {
    tester.view.physicalSize = const Size(390, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final auth = AuthService(testSupabase());
    await tester.pumpWidget(
      MaterialApp(
        home: HomePage(
          auth: auth,
          chatApi: ChatApi(
            auth,
            client: MockClient(
              (request) async =>
                  jsonResponse(request.url.path == '/models' ? [] : {}),
            ),
          ),
          user: user,
          theme: ThemeMode.system,
          onThemeChanged: (_) async {},
        ),
      ),
    );
    await tester.tap(find.byTooltip('Open navigation'));
    await tester.pumpAndSettle();
    expect(find.text('New Conversation'), findsOneWidget);
    expect(find.text(user.email!), findsOneWidget);
    expect(find.text('Covid Tracker'), findsNothing);
    await tester.tap(find.text('Help'));
    await tester.pumpAndSettle();
    expect(find.text('Start a chat'), findsOneWidget);
    await tester.tap(find.byTooltip('Open navigation'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('Appearance'), findsOneWidget);
    expect(find.text('Dark'), findsOneWidget);
  });

  testWidgets('selects a provider from the model catalog', (tester) async {
    final client = testSupabase();
    final auth = AuthService(client);
    final api = ChatApi(
      auth,
      client: MockClient((request) async {
        if (request.url.path == '/health') return jsonResponse({});
        return jsonResponse([
          {
            'provider': 'ollama',
            'model': 'llama3.2',
            'name': 'Llama 3.2',
            'description': 'Local provider',
            'available': true,
            'status': 'Available',
          },
          {
            'provider': 'gemini',
            'model': 'flash',
            'name': 'Gemini Flash',
            'description': 'Cloud provider',
            'available': true,
            'status': 'Available',
          },
        ]);
      }),
    );
    final controller = ChatController(
      api,
      ConversationService(client, user.id),
    );
    addTearDown(controller.dispose);
    await controller.refreshModels();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ModelPicker(controller: controller, enabled: true),
        ),
      ),
    );
    await tester.tap(find.text('Llama 3.2'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Gemini Flash'));
    await tester.pumpAndSettle();
    expect(controller.selected?.provider, 'gemini');
  });

  testWidgets('renders assistant Markdown on the Material 3 screen', (
    tester,
  ) async {
    final client = testSupabase();
    final controller = ChatController(
      ChatApi(AuthService(client)),
      ConversationService(client, user.id),
    );
    addTearDown(controller.dispose);
    controller.messages = const [
      Message(turn: 'turn', user: true, content: 'Show a table.'),
      Message(
        turn: 'turn',
        user: false,
        provider: 'ollama',
        model: 'llama3.2',
        content:
            '| Method | Purpose |\n| --- | --- |\n| GET | Read |\n\n'
            '```dart\nprint(1);\n```',
      ),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: AIChatPage(controller: controller)),
      ),
    );
    expect(find.text('Show a table.'), findsOneWidget);
    expect(find.byType(Table), findsOneWidget);
    expect(find.byTooltip('Copy response'), findsOneWidget);
  });

  test('uses Material 3 in both color modes', () {
    final light = assistantTheme(Brightness.light);
    final dark = assistantTheme(Brightness.dark);
    expect(light.useMaterial3 && dark.useMaterial3, isTrue);
    expect(light.brightness, Brightness.light);
    expect(dark.brightness, Brightness.dark);
  });
}
