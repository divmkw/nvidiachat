import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nvidiachat/models/chat_message.dart';
import 'package:nvidiachat/services/nvidia_api_service.dart';

ChatMessage msg(String content,
        {MessageRole role = MessageRole.user,
        bool isError = false,
        bool isGeneratedImage = false}) =>
    ChatMessage(
      id: content,
      content: content,
      role: role,
      timestamp: DateTime(2024),
      isError: isError,
      isGeneratedImage: isGeneratedImage,
    );

NvidiaApiService svc(MockClient c) => NvidiaApiService(apiKey: 'k', client: c);

Matcher throwsMsg(Pattern p) => throwsA(
    isA<Exception>().having((e) => e.toString(), 'message', contains(p)));

http.Response chatOk(dynamic content) => http.Response(
    jsonEncode({
      'choices': [
        {
          'message': {'content': content}
        }
      ]
    }),
    200);

void main() {
  test('success returns content', () async {
    final s = svc(MockClient((_) async => chatOk('hello')));
    expect(await s.sendMessage([msg('hi')]), 'hello');
  });

  test('list content parts are joined', () async {
    final s = svc(MockClient((_) async => chatOk([
          {'type': 'text', 'text': 'a'},
          {'type': 'text', 'text': 'b'},
        ])));
    expect(await s.sendMessage([msg('hi')]), 'ab');
  });

  test('null content throws clear error', () async {
    final s = svc(MockClient((_) async => chatOk(null)));
    expect(s.sendMessage([msg('hi')]), throwsMsg('empty response'));
  });

  test('missing choices and malformed JSON', () async {
    expect(
        svc(MockClient((_) async => http.Response('{}', 200)))
            .sendMessage([msg('hi')]),
        throwsMsg('No response'));
    expect(
        svc(MockClient((_) async => http.Response('not json', 200)))
            .sendMessage([msg('hi')]),
        throwsMsg('invalid response'));
  });

  test('401, 429 and other error bodies', () async {
    expect(
        svc(MockClient((_) async => http.Response('', 401)))
            .sendMessage([msg('hi')]),
        throwsMsg('Invalid API key'));
    expect(
        svc(MockClient((_) async => http.Response('', 429)))
            .sendMessage([msg('hi')]),
        throwsMsg('Rate limit'));
    expect(
        svc(MockClient((_) async => http.Response(
                jsonEncode({
                  'error': {'message': 'boom'}
                }),
                500)))
            .sendMessage([msg('hi')]),
        throwsMsg('boom'));
    expect(
        svc(MockClient((_) async => http.Response('<html>', 502)))
            .sendMessage([msg('hi')]),
        throwsMsg('API error (502)'));
  });

  test('error and generated-image messages are excluded', () async {
    late Map<String, dynamic> sent;
    final s = svc(MockClient((req) async {
      sent = jsonDecode(req.body) as Map<String, dynamic>;
      return chatOk('ok');
    }));
    await s.sendMessage([
      msg('keep'),
      msg('bad', role: MessageRole.assistant, isError: true),
      msg('img', role: MessageRole.assistant, isGeneratedImage: true),
    ]);
    final contents =
        (sent['messages'] as List).map((m) => m['content']).toList();
    expect(contents, ['keep']);
  });

  test('timeout and network errors are friendly', () async {
    expect(
        svc(MockClient((_) async => throw TimeoutException('t')))
            .sendMessage([msg('hi')]),
        throwsMsg('timed out'));
    expect(
        svc(MockClient((_) async => throw http.ClientException('x')))
            .sendMessage([msg('hi')]),
        throwsMsg('Network error'));
    expect(
        svc(MockClient((_) async => throw StateError('x')))
            .sendMessage([msg('hi')]),
        throwsMsg('Network error'));
  });

  test('generateImage success and failures', () async {
    final ok = svc(MockClient((_) async => http.Response(
        jsonEncode({
          'artifacts': [
            {'base64': 'abc'}
          ]
        }),
        200)));
    expect(await ok.generateImage(prompt: 'p'), 'abc');
    expect(
        svc(MockClient((_) async => http.Response('{"artifacts":[]}', 200)))
            .generateImage(prompt: 'p'),
        throwsMsg('No image'));
    expect(
        svc(MockClient((_) async => throw http.ClientException('x')))
            .generateImage(prompt: 'p'),
        throwsMsg('Network error'));
  });
}
