import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:nvidiachat/models/chat_message.dart';
import 'package:nvidiachat/models/conversation.dart';
import 'package:nvidiachat/services/conversation_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

ChatMessage msg(String text, {MessageRole role = MessageRole.user}) =>
    ChatMessage(
        id: generateUniqueId(),
        content: text,
        role: role,
        timestamp: DateTime.now());

Future<ConversationStore> make([Map<String, Object> init = const {}]) async {
  SharedPreferences.setMockInitialValues(init);
  return ConversationStore(await SharedPreferences.getInstance());
}

void main() {
  test('active is null when empty', () async {
    final s = await make();
    expect(s.active, isNull);
    expect(s.conversations, isEmpty);
  });

  test('add, auto-title, rename, clear, delete', () async {
    final s = await make();
    final c = s.newConversation();
    expect(s.active?.id, c.id);
    await s.addMessage(c.id, msg('a' * 50));
    expect(s.active!.title, '${'a' * 40}…');
    await s.renameConversation(c.id, 'Renamed');
    expect(s.active!.title, 'Renamed');
    await s.clearMessages(c.id);
    expect(s.active!.messages, isEmpty);
    expect(s.active!.title, '');
    await s.deleteConversation(c.id);
    expect(s.conversations, isEmpty);
    expect(s.active, isNull);
  });

  test('active returns null for unknown id and never creates', () async {
    final s = await make();
    s.newConversation();
    s.setActive('nope');
    expect(s.active, isNull);
    expect(s.conversations.length, 1);
  });

  test('persists and reloads; concurrent saves are consistent', () async {
    final s = await make();
    final c = s.newConversation();
    await Future.wait([
      for (var i = 0; i < 10; i++) s.addMessage(c.id, msg('m$i')),
    ]);
    final prefs = await SharedPreferences.getInstance();
    final s2 = ConversationStore(prefs);
    expect(s2.conversations.single.messages.length, 10);
  });

  test('legacy migration', () async {
    final legacy = jsonEncode([msg('old').toJson()]);
    final s = await make({'chat_history': legacy});
    expect(s.conversations.length, 1);
    expect(s.conversations.first.messages.single.content, 'old');
    await Future<void>.delayed(Duration.zero);
    await s.addMessage(s.conversations.first.id, msg('x'));
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('chat_history'), isNull);
  });

  test('corrupt entries are skipped', () async {
    final good = Conversation.create()..title = 'good';
    final raw = jsonEncode([
      good.toJson(),
      {'id': 5},
      'junk',
    ]);
    final s = await make({'conversations_v2': raw});
    expect(s.conversations.length, 1);
    expect(s.conversations.first.title, 'good');
  });

  test('totally corrupt storage yields empty', () async {
    final s = await make({'conversations_v2': '{not json'});
    expect(s.conversations, isEmpty);
  });
}
