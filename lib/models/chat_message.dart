enum MessageRole { user, assistant, system }

int _idCounter = 0;

/// Generates a unique id: microseconds since epoch plus a monotonic counter,
/// so two ids created within the same microsecond still differ.
String generateUniqueId() =>
    '${DateTime.now().microsecondsSinceEpoch}-${_idCounter++}';

class ChatMessage {
  final String id;
  final String content;
  final MessageRole role;
  final DateTime timestamp;
  final bool isError;
  final List<String> sources;

  /// Base64-encoded image attached by the USER (for vision models).
  final String? imageBase64;
  final String? imageMimeType;

  /// Base64-encoded image that was AI-GENERATED (Stable Diffusion response).
  /// The bubble renders this differently — full-width with a save button.
  final bool isGeneratedImage;

  ChatMessage({
    required this.id,
    required this.content,
    required this.role,
    required this.timestamp,
    this.isError = false,
    this.sources = const [],
    this.imageBase64,
    this.imageMimeType,
    this.isGeneratedImage = false,
  });

  /// Returns a copy with the given fields replaced (used while streaming).
  ChatMessage copyWith({
    String? content,
    bool? isError,
    List<String>? sources,
  }) => ChatMessage(
    id: id,
    content: content ?? this.content,
    role: role,
    timestamp: timestamp,
    isError: isError ?? this.isError,
    sources: sources ?? this.sources,
    imageBase64: imageBase64,
    imageMimeType: imageMimeType,
    isGeneratedImage: isGeneratedImage,
  );

  /// True if there is a user-attached input image.
  bool get hasImage => imageBase64 != null && imageBase64!.isNotEmpty;

  /// Builds the API message payload for chat completions.
  /// Vision messages (user role + image) send a content array.
  Map<String, dynamic> toApiMap() {
    final roleStr = role == MessageRole.user ? 'user' : 'assistant';

    if (role == MessageRole.user && hasImage) {
      return {
        'role': roleStr,
        'content': [
          {
            'type': 'image_url',
            'image_url': {'url': 'data:$imageMimeType;base64,$imageBase64'},
          },
          {
            'type': 'text',
            'text': content.isEmpty ? 'What is in this image?' : content,
          },
        ],
      };
    }

    return {'role': roleStr, 'content': content};
  }

  factory ChatMessage.fromJson(Map<String, dynamic> json) {
    return ChatMessage(
      id: json['id'] as String,
      content: json['content'] as String,
      role: MessageRole.values.firstWhere(
        (r) => r.name == json['role'],
        orElse: () => MessageRole.user,
      ),
      timestamp: DateTime.parse(json['timestamp'] as String),
      sources:
          (json['sources'] as List?)?.whereType<String>().toList() ?? const [],
      isError: json['isError'] as bool? ?? false,
      imageBase64: json['imageBase64'] as String?,
      imageMimeType: json['imageMimeType'] as String?,
      isGeneratedImage: json['isGeneratedImage'] as bool? ?? false,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'content': content,
      'role': role.name,
      'timestamp': timestamp.toIso8601String(),
      if (sources.isNotEmpty) 'sources': sources,
      'isError': isError,
      if (imageBase64 != null) 'imageBase64': imageBase64,
      if (imageMimeType != null) 'imageMimeType': imageMimeType,
      if (isGeneratedImage) 'isGeneratedImage': true,
    };
  }
}
