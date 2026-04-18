enum MessageRole { user, assistant, system }

class ChatMessage {
  final String id;
  final String content;
  final MessageRole role;
  final DateTime timestamp;
  final bool isError;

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
    this.imageBase64,
    this.imageMimeType,
    this.isGeneratedImage = false,
  });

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
            'image_url': {
              'url': 'data:$imageMimeType;base64,$imageBase64',
            },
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
      'isError': isError,
      if (imageBase64 != null) 'imageBase64': imageBase64,
      if (imageMimeType != null) 'imageMimeType': imageMimeType,
      if (isGeneratedImage) 'isGeneratedImage': true,
    };
  }
}