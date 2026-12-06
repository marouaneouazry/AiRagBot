import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

class AuthService {
  AuthService(this.client);

  final SupabaseClient client;
  GoTrueClient get _auth => client.auth;
  User? get user => _auth.currentUser;
  Session? get session => _auth.currentSession;
  Stream<AuthState> get changes => _auth.onAuthStateChange;

  Future<void> signIn(String email, String password) async {
    await _auth
        .signInWithPassword(email: email, password: password)
        .timeout(const Duration(seconds: 20));
  }

  Future<bool> register(String email, String password, String name) async {
    final response = await _auth
        .signUp(email: email, password: password, data: {'display_name': name})
        .timeout(const Duration(seconds: 20));
    return response.session != null;
  }

  Future<void> updateName(String name) async {
    await _auth
        .updateUser(UserAttributes(data: {'display_name': name}))
        .timeout(const Duration(seconds: 20));
  }

  Future<void> signOut() =>
      _auth.signOut().timeout(const Duration(seconds: 20));

  static String displayName(User? user) {
    final name = (user?.userMetadata?['display_name'] as String? ?? '').trim();
    return name.isNotEmpty
        ? name
        : (user?.email?.split('@').first ?? 'Account');
  }

  static String message(Object error) {
    if (error is TimeoutException) {
      return 'The request timed out. Check your connection and try again.';
    }
    if (error is AuthException) {
      return switch (error.code) {
        'invalid_credentials' => 'The email or password is incorrect.',
        'email_not_confirmed' => 'Confirm your email before signing in.',
        'user_already_exists' ||
        'email_exists' => 'An account already uses this email.',
        'over_email_send_rate_limit' || 'over_request_rate_limit' =>
          'Too many requests. Wait a moment and try again.',
        'weak_password' => 'Choose a stronger password.',
        'signup_disabled' => 'Account registration is currently disabled.',
        _ =>
          error.statusCode == '400'
              ? 'Check your email and password.'
              : 'Authentication could not finish. Try again.',
      };
    }
    return 'Authentication is unavailable. Check your connection and try again.';
  }
}
