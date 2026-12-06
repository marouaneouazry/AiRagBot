import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../models/chat_models.dart';
import 'chat_api.dart';
import 'conversation_service.dart';

class ChatController extends ChangeNotifier {
  ChatController(this.api, this.store);

  final ChatApi api;
  final ConversationService store;
  final _uuid = const Uuid();
  bool _closed = false;
  Completer<void>? _abort;
  Timer? _poll;
  final _unconfirmedTurns = <String>{};
  String? _draftConversation;
  String _currentProvider = 'ollama';
  String? _currentModel;

  List<AIModel> models = [];
  Json health = {};
  List<Message> messages = [];
  List<Document> documents = [];
  String? conversationId;
  String? defaultProvider, defaultModel, lastProvider, lastModel;
  String mode = 'chat';
  String? error, modelError, documentError;
  bool loading = false;
  bool loadingModels = false;
  bool initializing = true;
  bool _closedOrLocked() => _closed || busy || loading || uploading != null;
  String? uploading;
  int uploadSize = 0;
  bool stopping = false;
  bool get busy => _abort != null;

  AIModel? get selected {
    final exact = models
        .where(
          (item) =>
              item.provider == _currentProvider && item.id == _currentModel,
        )
        .firstOrNull;
    if (exact != null) return exact;
    if (_currentModel == null) {
      return models
          .where((item) => item.provider == _currentProvider)
          .firstOrNull;
    }
    return null;
  }

  String get selectedLabel => selected?.name ?? _currentModel ?? 'Choose model';
  String? get defaultKey =>
      defaultProvider == null ? null : '$defaultProvider/$defaultModel';
  bool get visionAvailable =>
      (health['gemini'] as Map?)?['vision_available'] == true;

  Future<void> initialize() async {
    await Future.wait([refreshModels(), _preferences()]);
    initializing = false;
    _emit();
  }

  Future<void> _preferences() async {
    try {
      final value = await store.preferences();
      defaultProvider = value['default_provider'] as String?;
      defaultModel = value['default_model'] as String?;
      lastProvider = value['last_provider'] as String?;
      lastModel = value['last_model'] as String?;
      if (conversationId == null && _currentModel == null) {
        _currentProvider = lastProvider ?? defaultProvider ?? 'ollama';
        _currentModel = lastModel ?? defaultModel;
      }
    } catch (problem) {
      error = requestError(problem);
    }
  }

  Future<void> refreshModels() async {
    if (loadingModels || _closed) return;
    loadingModels = true;
    modelError = null;
    _emit();
    try {
      models = await api.models();
      health = await api.health();
    } catch (problem) {
      modelError = requestError(problem);
    } finally {
      loadingModels = false;
      _emit();
    }
  }

  Future<void> select(AIModel model) async {
    if (_closedOrLocked() || !model.available) return;
    _currentProvider = lastProvider = model.provider;
    _currentModel = lastModel = model.id;
    _emit();
    try {
      final id = conversationId;
      if (id != null) {
        await store.update(id, {
          'selected_provider': model.provider,
          'selected_model': model.id,
        });
      }
      await store.setPreferences({
        'last_provider': model.provider,
        'last_model': model.id,
      });
    } catch (problem) {
      error = requestError(problem);
      _emit();
    }
  }

  Future<void> setDefault(AIModel? model) async {
    await store.setPreferences({
      'default_provider': model?.provider,
      'default_model': model?.id,
    });
    defaultProvider = model?.provider;
    defaultModel = model?.id;
    _emit();
  }

  Future<void> changeMode(String value) async {
    if (_closedOrLocked()) return;
    mode = value;
    _emit();
    try {
      final id = conversationId;
      if (id != null) await store.update(id, {'mode': value});
    } catch (problem) {
      error = requestError(problem);
      _emit();
    }
  }

  void newConversation() {
    if (_closedOrLocked()) return;
    _poll?.cancel();
    conversationId = _draftConversation = null;
    _unconfirmedTurns.clear();
    messages = [];
    documents = [];
    error = documentError = null;
    mode = 'chat';
    _currentProvider = defaultProvider ?? lastProvider ?? 'ollama';
    _currentModel = defaultModel ?? lastModel;
    _emit();
  }

  Future<void> open(Conversation conversation) async {
    if (_closedOrLocked()) return;
    loading = true;
    _poll?.cancel();
    conversationId = conversation.id;
    _draftConversation = null;
    _unconfirmedTurns.clear();
    _currentProvider = conversation.provider;
    _currentModel = conversation.model;
    mode = conversation.mode;
    messages = [];
    documents = [];
    error = documentError = null;
    _emit();
    try {
      await Future.wait([
        store.messages(conversation.id).then((value) => messages = value),
        refreshDocuments(),
      ]);
    } catch (problem) {
      error = requestError(problem);
    } finally {
      loading = false;
      _emit();
    }
  }

  Future<String> _ensureConversation() async {
    if (conversationId case final id?) return id;
    final id = _draftConversation ??= _uuid.v4();
    await store.ensure(
      id,
      _currentProvider,
      _currentModel ?? selected?.id ?? 'llama3.2',
      mode,
    );
    if (_closed) throw const ApiException('The account session ended.');
    conversationId = id;
    _draftConversation = null;
    return id;
  }

  Future<void> send(
    String input, {
    bool cloudConsent = false,
    Message? retry,
  }) async {
    final model = selected;
    final text = input.trim();
    if (_closedOrLocked() ||
        text.isEmpty ||
        model == null ||
        !model.available) {
      return;
    }
    final retrying = retry != null;
    final turn = retry?.turn ?? _uuid.v4();
    final retryOnServer = retrying && !_unconfirmedTurns.contains(turn);
    final abort = Completer<void>();
    _abort = abort;
    stopping = false;
    error = null;
    if (!retrying) _unconfirmedTurns.add(turn);
    var content = '';
    var sources = <DocumentSource>[];
    var provider = model.provider;
    var modelId = model.id;
    var status = 'generating';

    void showMessage() {
      final position = messages.indexWhere((message) => message.turn == turn);
      final replacement = [
        Message(turn: turn, user: true, content: text),
        Message(
          turn: turn,
          user: false,
          content: content,
          status: status,
          provider: provider,
          model: modelId,
          sources: sources,
        ),
      ];
      if (position < 0) {
        messages = [...messages, ...replacement];
      } else {
        final next = [...messages];
        final hasReply =
            position + 1 < next.length && next[position + 1].turn == turn;
        next.replaceRange(position, position + (hasReply ? 2 : 1), replacement);
        messages = next;
      }
      _emit();
    }

    showMessage();
    try {
      final id = await _ensureConversation();
      if (abort.isCompleted) throw const ApiException('Generation stopped.');
      await for (final event in api.generate({
        'message': text,
        'provider': model.provider,
        'model': model.id,
        'conversation_id': id,
        'turn_id': turn,
        'mode': mode,
        'cloud_consent': cloudConsent,
        'regenerate': retryOnServer,
      }, abort.future)) {
        switch (event['type']) {
          case 'start':
            _unconfirmedTurns.remove(turn);
          case 'model':
            provider = event['provider'] as String;
            modelId = event['model'] as String;
          case 'delta':
            content += event['text'] as String;
          case 'replace':
            content = event['text'] as String;
          case 'sources':
            sources = Message.sourceList(event['sources']);
          case 'done':
            status = event['status'] as String;
          case 'error':
            error = event['message'] as String;
        }
        showMessage();
      }
      if (status == 'generating') {
        status = 'interrupted';
        error =
            'The response stream ended early. You can retry the last question.';
      } else if (status != 'complete' && error == null) {
        error =
            'The previous response did not finish. Regenerate it to try again.';
      }
    } catch (problem) {
      status = stopping || content.isNotEmpty ? 'interrupted' : 'failed';
      if (!stopping) error = requestError(problem);
    } finally {
      if (!abort.isCompleted) abort.complete();
      _abort = null;
      stopping = false;
      if (!_closed) showMessage();
    }
  }

  void stop() {
    final abort = _abort;
    if (abort != null && !abort.isCompleted) {
      stopping = true;
      abort.complete();
      _emit();
    }
  }

  Future<void> upload(XFile file, int length, bool cloud) async {
    if (_closedOrLocked()) return;
    uploading = file.name;
    uploadSize = length;
    documentError = null;
    _emit();
    try {
      final id = await _ensureConversation();
      final row = await api.upload(id, file, length, cloud);
      _replaceDocument(row);
      mode = 'rag';
      await store.update(id, {'mode': mode});
    } catch (problem) {
      documentError = requestError(problem);
    } finally {
      uploading = null;
      _schedulePoll();
      _emit();
    }
  }

  Future<void> refreshDocuments() async {
    final id = conversationId;
    if (id == null || _closed) return;
    documentError = null;
    try {
      final list = await api.documents(id);
      if (id == conversationId) documents = list;
    } catch (problem) {
      if (id == conversationId) documentError = requestError(problem);
    }
    _schedulePoll();
    _emit();
  }

  void _schedulePoll() {
    _poll?.cancel();
    if (!_closed && documents.any((doc) => doc.processing)) {
      _poll = Timer(const Duration(seconds: 2), refreshDocuments);
    }
  }

  Future<void> analyze(Document document, bool cloud, {int? page}) async {
    if (_closedOrLocked()) return;
    final id = conversationId;
    try {
      final updated = await api.retry(document.id, cloud, page: page);
      if (id == conversationId && !_closed) {
        _replaceDocument(updated);
        _schedulePoll();
        _emit();
      }
    } catch (problem) {
      if (id == conversationId) documentError = requestError(problem);
      _emit();
    }
  }

  void _replaceDocument(Document document) {
    final index = documents.indexWhere((item) => item.id == document.id);
    if (index == -1) {
      documents = [...documents, document];
    } else {
      documents = [...documents]..[index] = document;
    }
  }

  Future<void> remove(Document document) async {
    if (_closedOrLocked()) return;
    try {
      await api.removeDocument(document.id);
      documents = documents.where((item) => item.id != document.id).toList();
    } catch (problem) {
      documentError = requestError(problem);
    }
    _emit();
  }

  Future<void> deleteConversation(String id) async {
    await api.deleteConversation(id);
    if (id == conversationId) newConversation();
  }

  void clearError() {
    error = null;
    _emit();
  }

  void _emit() {
    if (!_closed) notifyListeners();
  }

  @override
  void dispose() {
    _closed = true;
    stop();
    _poll?.cancel();
    api.close();
    super.dispose();
  }
}
