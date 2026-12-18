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

String chunk(dynamic content) => 'data: ${jsonEncode({
      'choices': [
        {
          'delta': {'content': content}
        }
      ]
    })}\n\n';

/// Serves [parts] (strings or raw byte lists) as the streamed response body.
MockClient sse(List<Object> parts,
    {int status = 200, void Function(http.BaseRequest, String)? onRequest}) {
  return MockClient.streaming((req, body) async {
    final b = await body.bytesToString();
    onRequest?.call(req, b);
    return http.StreamedResponse(
      Stream.fromIterable(
          parts.map((p) => p is String ? utf8.encode(p) : p as List<int>)),
      status,
    );
  });
}

NvidiaApiService svc(http.Client c,
        {String systemPrompt = '',
        Duration idle = const Duration(seconds: 60)}) =>
    NvidiaApiService(
        apiKey: 'k',
        client: c,
        systemPrompt: systemPrompt,
        streamIdleTimeout: idle);

Matcher throwsMsg(Pattern p) => throwsA(
    isA<Exception>().having((e) => e.toString(), 'message', contains(p)));

void main() {
  test('multi-chunk deltas are yielded in order and [DONE] ends the stream',
      () async {
    final s = svc(sse([
      chunk('Hel'),
      chunk('lo'),
      chunk(' world'),
      'data: [DONE]\n\n',
      chunk('ignored after done'),
    ]));
    expect(await s.sendMessageStream([msg('hi')]).toList(),
        ['Hel', 'lo', ' world']);
  });

  test('lines and multi-byte characters split across chunks', () async {
    final full = '${chunk('héllo ')}${chunk('🙂!')}data: [DONE]\n\n';
    final bytes = utf8.encode(full);
    // Split into 3-byte pieces: breaks JSON, "data:" prefixes, line endings
    // and UTF-8 sequences.
    final parts = <Object>[
      for (var i = 0; i < bytes.length; i += 3)
        bytes.sublist(i, i + 3 > bytes.length ? bytes.length : i + 3),
    ];
    final out = await svc(sse(parts)).sendMessageStream([msg('hi')]).toList();
    expect(out.join(), 'héllo 🙂!');
  });

  test('CRLF, keep-alives, comments, event lines and null deltas are skipped',
      () async {
    final s = svc(sse([
      ': keep-alive\r\n\r\n',
      '\n',
      'event: message\n',
      'data: ${jsonEncode({
            'choices': [
              {
                'delta': {'role': 'assistant', 'content': null}
              }
            ]
          })}\r\n\r\n',
      'data: ${jsonEncode({
            'choices': [
              {'delta': {}, 'finish_reason': null}
            ]
          })}\n\n',
      'data: {"choices":[]}\n\n',
      'data:${jsonEncode({
            'choices': [
              {
                'delta': {'content': 'ok'}
              }
            ]
          })}\n\n',
      'data: ${jsonEncode({
            'choices': [
              {'delta': {}, 'finish_reason': 'stop'}
            ]
          })}\n\n',
      'data: [DONE]\n\n',
    ]));
    expect(await s.sendMessageStream([msg('hi')]).toList(), ['ok']);
  });

  test('stream ending without [DONE] completes normally', () async {
    final out =
        await svc(sse([chunk('a'), chunk('b')])).sendMessageStream([msg('hi')]).toList();
    expect(out, ['a', 'b']);
  });

  test('multi-line data field is joined', () async {
    final s = svc(sse([
      'data: {"choices":[{"delta":\n',
      'data: {"content":"x"}}]}\n\n',
      'data: [DONE]\n\n',
    ]));
    expect(await s.sendMessageStream([msg('hi')]).toList(), ['x']);
  });

  test('no content at all is an error', () async {
    expect(svc(sse(['data: [DONE]\n\n'])).sendMessageStream([msg('hi')]).toList(),
        throwsMsg('empty response'));
  });

  test('error status codes produce the same friendly errors', () async {
    expect(svc(sse([''], status: 401)).sendMessageStream([msg('hi')]).toList(),
        throwsMsg('Invalid API key'));
    expect(svc(sse([''], status: 429)).sendMessageStream([msg('hi')]).toList(),
        throwsMsg('Rate limit'));
    expect(
        svc(sse([
          jsonEncode({
            'error': {'message': 'boom'}
          })
        ], status: 500))
            .sendMessageStream([msg('hi')])
            .toList(),
        throwsMsg('boom'));
    expect(svc(sse(['<html>'], status: 502)).sendMessageStream([msg('hi')]).toList(),
        throwsMsg('API error (502)'));
  });

  test('mid-stream error event and malformed event', () async {
    final s = svc(sse([
      chunk('partial'),
      'data: {"error":{"message":"overloaded"}}\n\n',
    ]));
    final got = <String>[];
    await expectLater(
        s.sendMessageStream([msg('hi')]).map((d) {
          got.add(d);
          return d;
        }).toList(),
        throwsMsg('overloaded'));
    expect(got, ['partial']);

    expect(
        svc(sse(['data: {not json\n\n'])).sendMessageStream([msg('hi')]).toList(),
        throwsMsg('invalid response'));
  });

  test('network errors are friendly, before and during the stream', () async {
    expect(
        svc(MockClient.streaming((_, _) async => throw http.ClientException('x')))
            .sendMessageStream([msg('hi')])
            .toList(),
        throwsMsg('Network error'));

    Stream<List<int>> broken() async* {
      yield utf8.encode(chunk('a'));
      throw http.ClientException('reset');
    }

    final mid = MockClient.streaming(
        (_, _) async => http.StreamedResponse(broken(), 200));
    expect(svc(mid).sendMessageStream([msg('hi')]).toList(),
        throwsMsg('Network error'));
  });

  test('idle timeout between chunks', () async {
    final ctrl = StreamController<List<int>>();
    final c = MockClient.streaming(
        (_, _) async => http.StreamedResponse(ctrl.stream, 200));
    final s = svc(c, idle: const Duration(milliseconds: 50));
    final f = s.sendMessageStream([msg('hi')]).toList();
    ctrl.add(utf8.encode(chunk('a')));
    await expectLater(f, throwsMsg('timed out'));
    expect(ctrl.hasListener, isFalse, reason: 'response stream released');
    await ctrl.close();
  });

  test('missing API key errors without a request', () async {
    var called = false;
    final s = NvidiaApiService(
        apiKey: '',
        client: MockClient((_) async {
          called = true;
          return http.Response('', 200);
        }));
    expect(s.sendMessageStream([msg('hi')]).toList(), throwsMsg('API key'));
    await Future<void>.delayed(Duration.zero);
    expect(called, isFalse);
  });

  test('payload: stream=true, filtering and system prompt shared', () async {
    late Map<String, dynamic> sent;
    late http.BaseRequest request;
    final s = svc(
        sse([chunk('ok')], onRequest: (r, b) {
          request = r;
          sent = jsonDecode(b) as Map<String, dynamic>;
        }),
        systemPrompt: '  Be brief  ');
    await s.sendMessageStream([
      msg('keep'),
      msg('bad', role: MessageRole.assistant, isError: true),
      msg('img', role: MessageRole.assistant, isGeneratedImage: true),
      msg('sys', role: MessageRole.system),
    ]).toList();
    expect(sent['stream'], isTrue);
    expect((sent['messages'] as List).map((m) => m['content']).toList(),
        ['Be brief', 'keep']);
    expect(request.headers['Authorization'], 'Bearer k');
    expect(request.headers['Accept'], 'text/event-stream');
    expect(request, isA<http.Abortable>());
  });

  test('JSON (non-SSE) response is accepted as a single chunk', () async {
    final c = MockClient((_) async => http.Response(
        jsonEncode({
          'choices': [
            {
              'message': {'content': 'whole'}
            }
          ]
        }),
        200,
        headers: {'content-type': 'application/json'}));
    expect(await svc(c).sendMessageStream([msg('hi')]).toList(), ['whole']);
  });

  test('cancelling the subscription aborts the request and stops the body',
      () async {
    late http.Abortable request;
    var abortFired = false;
    var bodyCancelled = false;
    final body = StreamController<List<int>>(
        onCancel: () => bodyCancelled = true);
    final c = MockClient.streaming((req, _) async {
      request = req as http.Abortable;
      unawaited(request.abortTrigger!.then((_) => abortFired = true));
      return http.StreamedResponse(body.stream, 200);
    });

    final got = <String>[];
    final first = Completer<void>();
    final sub = svc(c).sendMessageStream([msg('hi')]).listen((d) {
      got.add(d);
      if (!first.isCompleted) first.complete();
    }, onError: (Object e) => fail('unexpected error $e'));

    body.add(utf8.encode(chunk('one')));
    await first.future;
    await sub.cancel();
    await Future<void>.delayed(Duration.zero);

    expect(got, ['one']);
    expect(abortFired, isTrue);
    expect(bodyCancelled, isTrue);
    // Data arriving after cancel is ignored without errors.
    body.add(utf8.encode(chunk('two')));
    await Future<void>.delayed(Duration.zero);
    expect(got, ['one']);
    await body.close();
  });

  test('cancelling while connecting aborts and releases the response',
      () async {
    final gate = Completer<void>();
    var abortFired = false;
    var released = false;
    final body = StreamController<List<int>>(onCancel: () => released = true);
    final c = MockClient.streaming((req, _) async {
      unawaited((req as http.Abortable)
          .abortTrigger!
          .then((_) => abortFired = true));
      await gate.future;
      return http.StreamedResponse(body.stream, 200);
    });
    final sub = svc(c)
        .sendMessageStream([msg('hi')])
        .listen((_) => fail('no data expected'));
    await Future<void>.delayed(Duration.zero);
    await sub.cancel();
    expect(abortFired, isTrue);
    gate.complete();
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(released, isTrue);
    await body.close();
  });

  test('sendMessage still works after the refactor', () async {
    final c = MockClient((req) async {
      expect((jsonDecode(req.body) as Map)['stream'], isFalse);
      return http.Response(
          jsonEncode({
            'choices': [
              {
                'message': {'content': 'hi back'}
              }
            ]
          }),
          200);
    });
    expect(await svc(c).sendMessage([msg('hi')]), 'hi back');
  });
}
