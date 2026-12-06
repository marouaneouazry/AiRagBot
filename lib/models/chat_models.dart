typedef Json = Map<String, dynamic>;

class AIModel {
  const AIModel({
    required this.provider,
    required this.id,
    required this.name,
    required this.description,
    required this.available,
    required this.status,
  });

  factory AIModel.fromJson(Json data) => AIModel(
    provider: data['provider'] as String,
    id: data['model'] as String,
    name: data['name'] as String,
    description: data['description'] as String,
    available: data['available'] as bool,
    status: data['status'] as String,
  );

  final String provider;
  final String id;
  final String name;
  final String description;
  final bool available;
  final String status;

  bool get cloud => provider == 'gemini';
  String get key => '$provider/$id';
  String get providerName => cloud ? 'Google Gemini' : 'Ollama';
  String get location => cloud ? 'Cloud' : 'Local';
}

class Conversation {
  Conversation.fromJson(Json json)
    : id = json['id'] as String,
      title = json['title'] as String,
      provider = json['selected_provider'] as String,
      model = json['selected_model'] as String,
      mode = json['mode'] as String,
      updatedAt = DateTime.parse(json['updated_at'] as String).toLocal();

  final String id;
  final String title;
  final String provider;
  final String model;
  final String mode;
  final DateTime updatedAt;
}

class DocumentSource {
  DocumentSource.fromJson(Json json)
    : documentId = json['document_id'] as String,
      filename = json['filename'] as String,
      page = json['page_number'] as int,
      type = json['content_type'] as String,
      excerpt = json['excerpt'] as String,
      analysisModel = json['analysis_model'] as String? ?? '';

  final String documentId;
  final String filename;
  final int page;
  final String type;
  final String excerpt;
  final String analysisModel;
  String get label =>
      '$filename · Page $page · ${type[0].toUpperCase()}${type.substring(1)}';
}

class Message {
  const Message({
    required this.turn,
    required this.user,
    required this.content,
    this.status = 'complete',
    this.provider,
    this.model,
    this.sources = const [],
  });

  factory Message.fromJson(Json data) => Message(
    turn: data['turn_id'] as String,
    user: data['role'] == 'user',
    content: data['content'] as String,
    status: data['status'] as String,
    provider: data['provider'] as String?,
    model: data['model'] as String?,
    sources: sourceList(data['sources']),
  );

  final String turn;
  final bool user;
  final String content;
  final String status;
  final String? provider;
  final String? model;
  final List<DocumentSource> sources;

  static List<DocumentSource> sourceList(Object? values) =>
      (values as List? ?? const [])
          .cast<Json>()
          .map(DocumentSource.fromJson)
          .toList();
}

class Document {
  Document.fromJson(Json data)
    : id = data['id'] as String,
      name = data['filename'] as String,
      type = data['file_type'] as String,
      size = data['file_size'] as int,
      status = data['status'] as String,
      multimodal = data['multimodal'] as bool,
      pageCount = data['page_count'] as int,
      warnings = (data['warnings'] as List).cast<String>(),
      error = data['error'] as String?;

  final String id;
  final String name;
  final String type;
  final int size;
  final String status;
  final bool multimodal;
  final int pageCount;
  final List<String> warnings;
  final String? error;

  bool get ready => status == 'ready' || status == 'ready_partial';
  bool get processing => !ready && status != 'failed';

  String get statusLabel => switch (status) {
    'queued' => 'Queued for indexing',
    'extracting_text' => 'Extracting text',
    'analyzing_tables' => 'Analyzing tables',
    'analyzing_visual' => 'Analyzing visual content',
    'embedding' => 'Generating embeddings',
    'indexing' => 'Indexing',
    'ready' => 'Ready',
    'ready_partial' => 'Ready with limitations',
    _ => 'Failed',
  };

  static String formatSize(int bytes) => bytes >= 1024 * 1024
      ? '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB'
      : '${(bytes / 1024).toStringAsFixed(1)} KB';
}
