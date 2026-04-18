import 'chat_message.dart';
import '../services/nvidia_api_service.dart';

class Conversation {
  final String id;
  String title;
  final DateTime createdAt;
  DateTime updatedAt;
  List<ChatMessage> messages;

  // ── Per-conversation AI config ────────────────────────────────────────────
  String model;
  String systemPrompt;
  double temperature;
  int maxTokens;

  Conversation({
    required this.id,
    required this.title,
    required this.createdAt,
    required this.updatedAt,
    List<ChatMessage>? messages,
    String? model,
    this.systemPrompt = '',
    this.temperature = 0.7,
    this.maxTokens = 1024,
  })  : messages = messages ?? [],
        model = model ?? NvidiaApiService.defaultModel;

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
    String? defaultSystemPrompt,
    double defaultTemperature = 0.7,
    int defaultMaxTokens = 1024,
  }) {
    final now = DateTime.now();
    return Conversation(
      id: now.millisecondsSinceEpoch.toString(),
      title: '',
      createdAt: now,
      updatedAt: now,
      messages: [],
      model: defaultModel ?? NvidiaApiService.defaultModel,
      systemPrompt: defaultSystemPrompt ?? '',
      temperature: defaultTemperature,
      maxTokens: defaultMaxTokens,
    );
  }

  factory Conversation.fromJson(Map<String, dynamic> json) {
    return Conversation(
      id: json['id'] as String,
      title: json['title'] as String? ?? '',
      createdAt: DateTime.parse(json['createdAt'] as String),
      updatedAt: DateTime.parse(json['updatedAt'] as String),
      messages: (json['messages'] as List<dynamic>? ?? [])
          .map((e) => ChatMessage.fromJson(e as Map<String, dynamic>))
          .toList(),
      model: json['model'] as String? ?? NvidiaApiService.defaultModel,
      systemPrompt: json['systemPrompt'] as String? ?? '',
      temperature: (json['temperature'] as num?)?.toDouble() ?? 0.7,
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
        'systemPrompt': systemPrompt,
        'temperature': temperature,
        'maxTokens': maxTokens,
      };
}