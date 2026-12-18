import 'package:flutter_test/flutter_test.dart';
import 'package:nvidiachat/models/chat_message.dart';
import 'package:nvidiachat/models/conversation.dart';

void main() {
  test('ChatMessage JSON round-trip', () {
    final m = ChatMessage(
      id: 'a',
      content: 'hi',
      role: MessageRole.assistant,
      timestamp: DateTime.utc(2024, 1, 2),
      isError: true,
      imageBase64: 'abc',
      imageMimeType: 'image/png',
      isGeneratedImage: true,
    );
    final r = ChatMessage.fromJson(m.toJson());
    expect(r.id, 'a');
    expect(r.content, 'hi');
    expect(r.role, MessageRole.assistant);
    expect(r.timestamp, m.timestamp);
    expect(r.isError, isTrue);
    expect(r.imageBase64, 'abc');
    expect(r.imageMimeType, 'image/png');
    expect(r.isGeneratedImage, isTrue);
  });

  test('Conversation JSON round-trip', () {
    final c = Conversation.create(
      defaultModel: 'm',
      defaultSystemPrompt: 'sp',
      defaultTemperature: 0.3,
      defaultMaxTokens: 77,
    )..title = 'T';
    c.messages.add(ChatMessage(
        id: '1',
        content: 'x',
        role: MessageRole.user,
        timestamp: DateTime.utc(2024)));
    final r = Conversation.fromJson(c.toJson());
    expect(r.id, c.id);
    expect(r.title, 'T');
    expect(r.model, 'm');
    expect(r.systemPrompt, 'sp');
    expect(r.temperature, 0.3);
    expect(r.maxTokens, 77);
    expect(r.messages.single.content, 'x');
  });

  test('generated ids are unique', () {
    final ids = {for (var i = 0; i < 1000; i++) Conversation.create().id};
    expect(ids.length, 1000);
    expect({for (var i = 0; i < 1000; i++) generateUniqueId()}.length, 1000);
  });
}
