import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nvidiachat/models/chat_message.dart';
import 'package:nvidiachat/services/conversation_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _key = 'conversations_v2';

ChatMessage userMsg(String text) => ChatMessage(
    id: generateUniqueId(),
    content: text,
    role: MessageRole.user,
    timestamp: DateTime.now());

Future<(ConversationStore, SharedPreferences)> make() async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  return (ConversationStore(prefs), prefs);
}

List<dynamic> storedMessages(SharedPreferences prefs) =>
    ((jsonDecode(prefs.getString(_key)!) as List).single
        as Map<String, dynamic>)['messages'] as List<dynamic>;

Future<void> pause([int ms = 0]) =>
    Future<void>.delayed(Duration(milliseconds: ms));

void main() {
  test('updates are in-memory, throttled, and persisted once at the end',
      () async {
    final (s, prefs) = await make();
    final c = s.newConversation();
    await s.addMessage(c.id, userMsg('hi'));
    final before = prefs.getString(_key);

    final p = s.startStreamingMessage(c.id);
    expect(s.isStreaming(p.id), isTrue);
    expect(s.active!.messages.last.id, p.id);
    expect(s.active!.messages.last.role, MessageRole.assistant);

    var notifications = 0;
    s.addListener(() => notifications++);
    final buf = StringBuffer();
    for (var i = 0; i < 100; i++) {
      buf.write('t$i ');
      s.updateStreamingMessage(p.id, buf.toString());
    }
    // In-memory content is always current.
    expect(s.active!.messages.last.content, buf.toString());
    // Throttled: far fewer notifications than updates.
    expect(notifications, lessThanOrEqualTo(2));
    // Nothing written to SharedPreferences while streaming.
    await pause();
    expect(prefs.getString(_key), before);

    // Trailing notification delivers the final state.
    final n = notifications;
    await pause(ConversationStore.streamNotifyInterval.inMilliseconds + 30);
    expect(notifications, n + 1);
    expect(prefs.getString(_key), before);

    await s.finishStreamingMessage(p.id);
    expect(s.isStreaming(p.id), isFalse);
    final stored = storedMessages(prefs);
    expect(stored.length, 2);
    expect(stored.last['content'], buf.toString());
    expect(stored.last['isError'], isFalse);

    // Updates after finishing are ignored.
    s.updateStreamingMessage(p.id, 'late');
    expect(s.active!.messages.last.content, buf.toString());
  });

  test('error after partial text keeps the text and appends an error',
      () async {
    final (s, prefs) = await make();
    final c = s.newConversation();
    await s.addMessage(c.id, userMsg('hi'));
    final p = s.startStreamingMessage(c.id);
    s.updateStreamingMessage(p.id, 'partial answer');
    await s.finishStreamingMessage(p.id, error: 'Network error.');

    final msgs = s.active!.messages;
    expect(msgs.length, 3);
    expect(msgs[1].content, 'partial answer');
    expect(msgs[1].isError, isFalse);
    expect(msgs[2].isError, isTrue);
    expect(msgs[2].content, contains('Network error.'));
    expect(msgs[2].content, contains('interrupted'));
    expect(storedMessages(prefs).length, 3);
  });

  test('error before any text replaces the placeholder with an error',
      () async {
    final (s, prefs) = await make();
    final c = s.newConversation();
    await s.addMessage(c.id, userMsg('hi'));
    final p = s.startStreamingMessage(c.id);
    await s.finishStreamingMessage(p.id, error: 'Invalid API key.');
    final msgs = s.active!.messages;
    expect(msgs.length, 2);
    expect(msgs.last.isError, isTrue);
    expect(msgs.last.content, 'Invalid API key.');
    expect(storedMessages(prefs).last['isError'], isTrue);
  });

  test('cancel keeps partial text; cancel before first token removes it',
      () async {
    final (s, prefs) = await make();
    final c = s.newConversation();
    await s.addMessage(c.id, userMsg('hi'));

    final p1 = s.startStreamingMessage(c.id);
    s.updateStreamingMessage(p1.id, 'half');
    await s.finishStreamingMessage(p1.id);
    expect(s.active!.messages.last.content, 'half');

    final p2 = s.startStreamingMessage(c.id);
    await s.finishStreamingMessage(p2.id);
    expect(s.active!.messages.map((m) => m.content), ['hi', 'half']);
    expect(storedMessages(prefs).length, 2);
  });

  test('unrelated saves during streaming never persist an empty placeholder',
      () async {
    final (s, prefs) = await make();
    final c = s.newConversation();
    await s.addMessage(c.id, userMsg('hi'));
    final p = s.startStreamingMessage(c.id);
    await s.renameConversation(c.id, 'Renamed');
    expect(storedMessages(prefs).length, 1);
    s.updateStreamingMessage(p.id, 'some');
    await s.renameConversation(c.id, 'Again');
    expect(storedMessages(prefs).last['content'], 'some');
    await s.finishStreamingMessage(p.id);
    expect(storedMessages(prefs).length, 2);
  });

  test('clearing the conversation mid-stream drops the stream', () async {
    final (s, _) = await make();
    final c = s.newConversation();
    await s.addMessage(c.id, userMsg('hi'));
    final p = s.startStreamingMessage(c.id);
    await s.clearMessages(c.id);
    expect(s.isStreaming(p.id), isFalse);
    s.updateStreamingMessage(p.id, 'x');
    await s.finishStreamingMessage(p.id, error: 'e');
    expect(s.active!.messages, isEmpty);
  });

  test('dispose cancels a pending throttled notification', () async {
    final (s, _) = await make();
    final c = s.newConversation();
    final p = s.startStreamingMessage(c.id);
    s.updateStreamingMessage(p.id, 'a'); // within interval -> scheduled
    s.dispose();
    await pause(ConversationStore.streamNotifyInterval.inMilliseconds + 20);
    // No exception from notifying a disposed ChangeNotifier.
  });
}
