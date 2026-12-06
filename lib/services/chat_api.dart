import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:http/http.dart' as http;

import '../config.dart';
import '../models/chat_models.dart';
import 'auth_service.dart';

class ApiException implements Exception {
  const ApiException(this.message);
  final String message;
  @override
  String toString() => message;
}

String requestError(Object error) {
  if (error is ApiException) return error.message;
  if (error is TimeoutException) return 'The request timed out. Try again.';
  if (error is http.ClientException) {
    return 'The server connection was interrupted. Check the backend and try again.';
  }
  return 'The operation could not finish. Check the backend and your Supabase configuration.';
}

class ChatApi {
  ChatApi(this.auth, {http.Client? client, String? baseUrl})
    : _client = client ?? http.Client(),
      _baseUrl = baseUrl ?? AppConfig.backendUrl;

  final AuthService auth;
  final http.Client _client;
  final String _baseUrl;

  Uri _uri(String path) => Uri.parse('$_baseUrl$path');

  String get _token {
    final accessToken = auth.session?.accessToken;
    if (accessToken == null) throw const ApiException('Sign in to continue.');
    return 'Bearer $accessToken';
  }

  Future<http.Response> _response(
    http.BaseRequest request, {
    bool authorize = true,
  }) async {
    if (authorize) request.headers['Authorization'] = _token;
    final result = await _client
        .send(request)
        .timeout(const Duration(seconds: 90));
    return http.Response.fromStream(result)
        .timeout(const Duration(seconds: 45));
  }

  void _check(http.Response response) {
    if (response.statusCode >= 200 && response.statusCode < 300) return;
    try {
      final data = jsonDecode(utf8.decode(response.bodyBytes));
      if (data is Map && data['detail'] is String) {
        throw ApiException(data['detail'] as String);
      }
    } on FormatException {
      throw ApiException('The backend returned HTTP ${response.statusCode}.');
    }
    throw ApiException('The backend returned HTTP ${response.statusCode}.');
  }

  Future<dynamic> _json(
    String method,
    String path, {
    Json? body,
    bool authorize = true,
  }) async {
    final request = http.Request(method, _uri(path));
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    final result = await _response(request, authorize: authorize);
    _check(result);
    return result.bodyBytes.isEmpty
        ? null
        : jsonDecode(utf8.decode(result.bodyBytes));
  }

  Future<List<AIModel>> models() async =>
      (await _json('GET', '/models', authorize: false) as List)
          .cast<Json>()
          .map(AIModel.fromJson)
          .toList();

  Future<Json> health() async =>
      await _json('GET', '/health', authorize: false) as Json;

  Stream<Json> generate(Json body, Future<void> abort) async* {
    final request =
        http.AbortableRequest('POST', _uri('/chat/stream'), abortTrigger: abort)
          ..headers.addAll({
            'Authorization': _token,
            'Content-Type': 'application/json',
            'Accept': 'application/x-ndjson',
          })
          ..body = jsonEncode(body);
    final response = await _client
        .send(request)
        .timeout(const Duration(seconds: 35));
    if (response.statusCode != 200) {
      _check(await http.Response.fromStream(response));
    }
    await for (final line in decodeEvents(response.stream)) {
      yield line;
    }
  }

  static Stream<Json> decodeEvents(Stream<List<int>> data) => data
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .where((line) => line.trim().isNotEmpty)
      .map((line) => jsonDecode(line) as Json)
      .timeout(const Duration(seconds: 180));

  Future<Document> upload(
    String conversation,
    XFile file,
    int length,
    bool cloud,
  ) async {
    final request = http.MultipartRequest('POST', _uri('/documents/upload'))
      ..fields.addAll({
        'conversation_id': conversation,
        'cloud_consent': '$cloud',
      })
      ..files.add(
        http.MultipartFile(
          'file',
          file.openRead(),
          length,
          filename: file.name,
        ),
      );
    final response = await _response(request);
    _check(response);
    return Document.fromJson(
      jsonDecode(utf8.decode(response.bodyBytes)) as Json,
    );
  }

  Future<List<Document>> documents(String id) async =>
      (await _json('GET', '/conversations/$id/documents') as List)
          .cast<Json>()
          .map(Document.fromJson)
          .toList();

  Future<Document> status(String id) async =>
      Document.fromJson(await _json('GET', '/documents/$id/status') as Json);

  Future<Document> retry(String id, bool cloud, {int? page}) async =>
      Document.fromJson(
        await _json(
          'POST',
          '/documents/$id/retry',
          body: {'cloud_consent': cloud, 'page_number': ?page},
        ) as Json,
      );

  Future<void> removeDocument(String id) async =>
      _json('DELETE', '/documents/$id');
  Future<void> deleteConversation(String id) async =>
      _json('DELETE', '/conversations/$id');

  Future<Uint8List> page(String id, int number) async {
    final result = await _response(
      http.Request('GET', _uri('/documents/$id/pages/$number')),
    );
    _check(result);
    return result.bodyBytes;
  }

  void close() => _client.close();
}
