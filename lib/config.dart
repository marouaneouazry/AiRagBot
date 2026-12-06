import 'package:flutter/foundation.dart';

class AppConfig {
  static const supabaseUrl = String.fromEnvironment('SUPABASE_URL');
  static const supabaseKey = String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY');
  static const _backend = String.fromEnvironment('BACKEND_URL');

  static bool get configured =>
      supabaseUrl.isNotEmpty && supabaseKey.isNotEmpty;

  static String get backendUrl {
    if (_backend.isNotEmpty) return _backend.replaceFirst(RegExp(r'/+$'), '');
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      return 'http://10.0.2.2:8080';
    }
    return 'http://localhost:8080';
  }
}
