import 'chat_message.dart';
import '../services/api_provider.dart';

class Conversation {
  final String id;
  String title;
  final DateTime createdAt;
  DateTime updatedAt;
  List<ChatMessage> messages;

  // ── Per-conversation AI config ────────────────────────────────────────────
  String model;
  ApiProvider provider;
  String systemPrompt;
  double temperature;
  int maxTokens;
  bool webSearch;
  bool alwaysSearch;

  Conversation({
    required this.id,
    required this.title,
    required this.createdAt,
    required this.updatedAt,
    List<ChatMessage>? messages,
    String? model,
    this.provider = ApiProvider.inferway,
    this.systemPrompt = '',
    this.temperature = 0.7,
    this.maxTokens = 1024,
    this.webSearch = false,
    this.alwaysSearch = false,
  }) : messages = messages ?? [],
       model = model ?? provider.defaultModel;

  // ── Derived getters ───────────────────────────────────────────────────────

  /// Title shown in the UI. Falls back to the first user message if untitled.
  String get displayTitle {
    if (title.isNotEmpty) return title;
    final first = messages.firstWhere(
      (m) => m.role == MessageRole.user,
      orElse: () => ChatMessage(
        id: '',
        content: '',
        role: MessageRole.user,
        timestamp: createdAt,
      ),
    );
    final text = first.content.trim();
    if (text.isEmpty) return '';
    return text.length > 40 ? '${text.substring(0, 40)}…' : text;
  }

  /// One-line preview of the last message for the sidebar.
  String get preview {
    if (messages.isEmpty) return 'No messages yet';
    final last = messages.last;
    final text = last.content.trim().replaceAll('\n', ' ');
    return text.length > 60 ? '${text.substring(0, 60)}…' : text;
  }

  // ── Factory constructors ──────────────────────────────────────────────────

  /// Creates a blank conversation, optionally inheriting global defaults.
  factory Conversation.create({
    String? defaultModel,
    ApiProvider defaultProvider = ApiProvider.inferway,
    String? defaultSystemPrompt,
    double defaultTemperature = 0.7,
    int defaultMaxTokens = 1024,
  }) {
    final now = DateTime.now();
    return Conversation(
      id: generateUniqueId(),
      title: '',
      createdAt: now,
      updatedAt: now,
      messages: [],
      provider: defaultProvider,
      model: defaultModel ?? defaultProvider.defaultModel,
      systemPrompt: defaultSystemPrompt ?? '',
      temperature: defaultTemperature,
      maxTokens: defaultMaxTokens,
    );
  }

  factory Conversation.fromJson(Map<String, dynamic> json) {
    final provider = json['provider'] is String
        ? ApiProvider.parse(json['provider'] as String)
        : ApiProvider.nvidiaNim;
    return Conversation(
      id: json['id'] as String,
      title: json['title'] as String? ?? '',
      createdAt: DateTime.parse(json['createdAt'] as String),
      updatedAt: DateTime.parse(json['updatedAt'] as String),
      messages: (json['messages'] as List<dynamic>? ?? [])
          .map((e) => ChatMessage.fromJson(e as Map<String, dynamic>))
          .toList(),
      provider: provider,
      model: json['model'] as String? ?? provider.defaultModel,
      systemPrompt: json['systemPrompt'] as String? ?? '',
      temperature: (json['temperature'] as num?)?.toDouble() ?? 0.7,
      alwaysSearch: json['alwaysSearch'] == true,
      webSearch: json['webSearch'] == true,
      maxTokens: json['maxTokens'] as int? ?? 1024,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'createdAt': createdAt.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
    'messages': messages.map((m) => m.toJson()).toList(),
    'model': model,
    'provider': provider.name,
    'systemPrompt': systemPrompt,
    'temperature': temperature,
    'webSearch': webSearch,
    'alwaysSearch': alwaysSearch,
    'maxTokens': maxTokens,
  };
}
