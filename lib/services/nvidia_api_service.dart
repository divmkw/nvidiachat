import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import '../models/chat_message.dart';

import 'model_registry.dart';
import 'api_provider.dart';
import 'usage.dart';

class ImageOrderEnded implements Exception {
  final String reason;
  const ImageOrderEnded(this.reason);
  @override
  String toString() => reason;
}

class NvidiaApiService {
  static const String defaultModel = 'qwen/qwen4-35b-a3b-uncensored';
  static String defaultModelFor(ApiProvider provider) => provider.defaultModel;

  // ── Static helpers (delegate to the dynamic model registry) ───────────────

  static String shortNameFor(
    String modelId, {
    ApiProvider provider = ApiProvider.inferway,
  }) => ModelRegistry.forProvider(provider).shortNameFor(modelId);

  static String fullNameFor(
    String modelId, {
    ApiProvider provider = ApiProvider.inferway,
  }) => ModelRegistry.forProvider(provider).fullNameFor(modelId);

  /// True if this model accepts images as INPUT (vision/multimodal).
  static bool modelSupportsVision(
    String modelId, {
    ApiProvider provider = ApiProvider.inferway,
  }) => ModelRegistry.forProvider(provider).supportsVision(modelId);

  /// True if this model GENERATES images from a text prompt.
  static bool modelIsImageGen(
    String modelId, {
    ApiProvider provider = ApiProvider.inferway,
  }) => ModelRegistry.forProvider(provider).isImageGen(modelId);

  // ── Instance ──────────────────────────────────────────────────────────────

  final Usage? meter;
  int? reportedTokens;
  void _captureUsage(Map chunk) {
    final usage = chunk['usage'];
    if (usage is! Map) return;
    final input = usage['prompt_tokens'], output = usage['completion_tokens'];
    final total =
        usage['total_tokens'] ??
        (input is int && output is int ? input + output : null);
    if (total is int && total >= 0) reportedTokens = total;
  }

  final String apiKey;
  final String model;
  final ApiProvider provider;
  final double temperature;
  final int maxTokens;
  final String systemPrompt;
  final http.Client _client;
  final bool _ownsClient;
  final void Function(String?)? onRetry;
  final _closed = Completer<void>();

  /// Streaming: max wait for the response headers to arrive.
  final Duration streamConnectTimeout;

  /// Streaming: max silence between two received lines (including the wait
  /// for the first token after the headers arrived).
  final Duration streamIdleTimeout;

  NvidiaApiService({
    required this.apiKey,
    this.meter,
    this.onRetry,
    String? model,
    this.provider = ApiProvider.inferway,
    this.temperature = 0.7,
    this.maxTokens = 1024,
    this.systemPrompt = '',
    http.Client? client,
    this.streamConnectTimeout = const Duration(seconds: 60),
    this.streamIdleTimeout = const Duration(seconds: 60),
  }) : model = model ?? provider.defaultModel,
       _client = client ?? http.Client(),
       _ownsClient = client == null;

  String get _chatUrl => provider.chatUrl;
  String get _imageGenUrl => provider.imageUrl;

  /// Releases the internally created HTTP client (no-op for injected
  /// clients, which belong to the caller).
  void close() {
    if (_closed.isCompleted) return;
    _closed.complete();
    if (_ownsClient) _client.close();
  }

  // ── Helpers ───────────────────────────────────────────────────────────────

  /// Performs the POST, converting transport-level failures into friendly
  /// exceptions. Only the network call is wrapped, so exceptions thrown by
  /// our own parsing logic are never re-wrapped.
  Future<http.Response> _post(
    String url,
    Map<String, String> headers,
    String body,
    Duration timeout,
  ) async {
    try {
      return await _client
          .post(Uri.parse(url), headers: headers, body: body)
          .timeout(timeout);
    } on TimeoutException {
      throw Exception('The request timed out. Please try again.');
    } on http.ClientException {
      throw Exception(
        'Network error. Please check your internet connection and try again.',
      );
    } on FormatException {
      throw Exception('Received an invalid response from the server.');
    } catch (_) {
      // e.g. SocketException / HandshakeException on io platforms.
      throw Exception(
        'Network error. Please check your internet connection and try again.',
      );
    }
  }

  Map<String, dynamic> _decodeObject(String body) {
    final dynamic data;
    try {
      data = jsonDecode(body);
    } on FormatException {
      throw Exception('Received an invalid response from the server.');
    }
    if (data is! Map<String, dynamic>) {
      throw Exception('Received an unexpected response from the server.');
    }
    return data;
  }

  /// Extracts text from a chat `content` value (String or list of parts).
  static String? _contentToText(dynamic content) {
    if (content is String) return content;
    if (content is List) {
      final buf = StringBuffer();
      for (final part in content) {
        if (part is String) {
          buf.write(part);
        } else if (part is Map && part['text'] is String) {
          buf.write(part['text']);
        }
      }
      final s = buf.toString();
      return s.isEmpty ? null : s;
    }
    return null;
  }

  String _errorMessage(String body, String fallback, List<String> keys) {
    try {
      final err = jsonDecode(body);
      if (err is Map) {
        for (final k in keys) {
          final v = err[k];
          if (v is String && v.isNotEmpty) return v;
        }
        final e = err['error'];
        if (e is String && e.isNotEmpty) return e;
        if (e is Map && e['message'] is String && e['message'].isNotEmpty) {
          return e['message'] as String;
        }
      }
    } catch (_) {}
    return fallback;
  }

  String _httpError(int statusCode, String body, String fallback) {
    String? code;
    String? message;
    try {
      final decoded = jsonDecode(body);
      final error = decoded is Map ? decoded['error'] : null;
      if (decoded is Map) {
        final details = error is Map ? error : decoded;
        code = (details['code'] ?? decoded['code'])?.toString();
        message = (details['message'] ?? (error is String ? error : null))
            ?.toString();
      }
    } catch (_) {}
    final detail =
        'HTTP status: $statusCode; error code: ${code ?? 'unknown'}; ${message ?? fallback}';
    return apiKey.isEmpty ? detail : detail.replaceAll(apiKey, '[redacted]');
  }

  // ── Chat completion ───────────────────────────────────────────────────────

  Exception _missingKeyError() => Exception(
    'API key is not set. Set ${provider.environmentVariable} or add your ${provider.label} key in Settings.',
  );

  /// Builds the JSON body shared by [sendMessage] and [sendMessageStream].
  /// Error bubbles, generated images and stored system messages are never
  /// sent; the conversation's system prompt is prepended instead.
  String _chatBody(List<ChatMessage> messages, {required bool stream}) {
    final info = ModelRegistry.forProvider(provider).byId(model);
    final contextLength = info?.contextLength;
    final outputLimit = info?.maxOutputTokens;
    if (provider != ApiProvider.nvidiaNim &&
        (contextLength == null || contextLength <= 0)) {
      throw Exception(
        '${provider.label} has not returned a context_length for $model yet. Refresh the model list and try again.',
      );
    }
    final List<Map<String, dynamic>> apiMessages = [];
    if (systemPrompt.trim().isNotEmpty) {
      apiMessages.add({'role': 'system', 'content': systemPrompt.trim()});
    }
    apiMessages.addAll(
      messages
          .where(
            (m) =>
                m.role != MessageRole.system &&
                !m.isError &&
                !m.isGeneratedImage,
          )
          .map((m) => m.toApiMap()),
    );

    var budget = maxTokens;
    if (contextLength != null) budget = budget.clamp(1, contextLength);
    if (outputLimit != null && outputLimit > 0) {
      budget = budget.clamp(1, outputLimit);
    }
    return jsonEncode({
      'model': model,
      'messages': apiMessages,
      'temperature': temperature,
      'max_tokens': budget,
      'stream': stream,
      if (stream) 'stream_options': {'include_usage': true},
    });
  }

  Map<String, String> get _chatHeaders => {
    'Content-Type': 'application/json',
    'Authorization': 'Bearer $apiKey',
  };

  String? _inferwayCode(String body) {
    if (provider != ApiProvider.inferway) return null;
    try {
      final data = jsonDecode(body);
      if (data is! Map) return null;
      final error = data['error'];
      return ((error is Map ? error['code'] : null) ?? data['code'])
          ?.toString();
    } on FormatException {
      return null;
    }
  }

  /// Maps a non-200 chat completion response to a friendly exception.
  Exception _chatStatusError(
    int statusCode,
    String body, {
    bool planning = false,
  }) {
    if (statusCode == 503) {
      final stage = planning ? 'Web decision' : 'Chat reply';
      final advice = switch (_inferwayCode(body)) {
        'upstream_unavailable' =>
          'The upstream service is temporarily unavailable. Try again later.',
        'model_unavailable' =>
          'This model is offline. Try another model in Chat configuration.',
        'free_tier_unavailable' =>
          'The free tier is temporarily unavailable. Try again later.',
        'service_unavailable' =>
          'Inferway reports a service outage. Wait for service to recover.',
        'admission_paused' =>
          'Inferway has paused paid requests. Try again later.',
        _ => 'Try again later or choose another model in Chat configuration.',
      };
      return Exception(
        '$stage failed. ${provider.label} could not serve $model. $advice\n'
        '${_httpError(statusCode, body, "Service unavailable.")}',
      );
    }
    final fallback = statusCode == 401
        ? 'Check ${provider.environmentVariable} or Settings.'
        : statusCode == 429
        ? 'Rate limit exceeded.'
        : '${provider.label} request failed.';
    return Exception(_httpError(statusCode, body, fallback));
  }

  // Only retry explicit HTTP 503 responses, before consuming any reply text.
  Future<bool> _retry503(
    int attempt,
    Map<String, String> headers,
    String body, {
    Future<void>? cancelled,
  }) async {
    if (attempt >= 2 || _closed.isCompleted) return false;
    if (const {
      'service_unavailable',
      'create_outcome_unknown',
    }.contains(_inferwayCode(body))) {
      return false;
    }
    final after = headers['retry-after'];
    final seconds = after == null
        ? (attempt == 0 ? 2 : 5)
        : int.tryParse(after.trim());
    // Leave long or date-based Retry-After values to a later manual retry.
    if (seconds == null || seconds < 0 || seconds > 30) return false;
    final wait = seconds.clamp(1, 30);
    onRetry?.call(
      'Retry ${attempt + 1}/2 in ${wait}s. ${provider.label} ($model) '
      '${_httpError(503, body, "Unavailable")}',
    );
    final retry = await Future.any<bool>([
      Future.delayed(Duration(seconds: wait), () => true),
      _closed.future.then((_) => false),
      if (cancelled != null) cancelled.then((_) => false),
    ]);
    if (retry && !_closed.isCompleted) onRetry?.call(null);
    return retry && !_closed.isCompleted;
  }

  /// Parses a complete (non-streamed) chat completion body.
  String _parseCompletion(String body, {bool webTool = false}) {
    final data = _decodeObject(body);
    _captureUsage(data);
    final choices = data['choices'];
    if (choices is! List || choices.isEmpty) {
      throw Exception('No response from API');
    }
    final first = choices[0];
    final message = first is Map ? first['message'] : null;
    if (webTool && message is Map) {
      final calls = message['tool_calls'];
      if (calls is List && calls.isNotEmpty && calls.first is Map) {
        final fn = calls.first['function'];
        if (fn is Map && fn['name'] == 'web_search') {
          final args = fn['arguments'];
          return args is String ? args : jsonEncode(args);
        }
      }
    }
    final text = message is Map ? _contentToText(message['content']) : null;
    if (text == null) {
      throw Exception('The API returned an empty response.');
    }
    return text;
  }

  Future<String> sendMessage(
    List<ChatMessage> messages, {
    bool webTool = false,
  }) async {
    if (apiKey.isEmpty) throw _missingKeyError();

    var body = _chatBody(messages, stream: false);
    if (webTool) {
      final payload = _decodeObject(body);
      payload['tools'] = [
        {
          'type': 'function',
          'function': {
            'name': 'web_search',
            'description':
                'Search DuckDuckGo for public facts and current information. Use for explicit web requests.',
            'parameters': {
              'type': 'object',
              'properties': {
                'query': {'type': 'string'},
              },
              'required': ['query'],
            },
          },
        },
      ];
      payload['tool_choice'] = 'auto';
      body = jsonEncode(payload);
    }
    for (var attempt = 0; ; attempt++) {
      final response = await _post(
        _chatUrl,
        _chatHeaders,
        body,
        const Duration(seconds: 60),
      );
      if (response.statusCode == 200) {
        return _parseCompletion(response.body, webTool: webTool);
      }
      if (response.statusCode == 503 &&
          await _retry503(attempt, response.headers, response.body)) {
        continue;
      }
      throw _chatStatusError(
        response.statusCode,
        response.body,
        planning: true,
      );
    }
  }

  /// Converts transport-level failures (from `send` or the response stream)
  /// into the same friendly messages used by [sendMessage].
  static Exception _transportError(Object e) {
    if (e is TimeoutException) {
      return Exception('The request timed out. Please try again.');
    }
    return Exception(
      'Network error. Please check your internet connection and try again.',
    );
  }

  /// Streams a chat completion (Server-Sent Events), yielding content deltas
  /// as they arrive.
  ///
  /// Cancelling the subscription aborts the underlying HTTP request so the
  /// connection stops. Errors are delivered as friendly [Exception]s, exactly
  /// like [sendMessage]; the stream closes after the first error.
  Stream<String> sendMessageStream(List<ChatMessage> messages) {
    final abort = Completer<void>();
    late final StreamController<String> controller;
    StreamSubscription<String>? lineSub;
    Timer? idleTimer;
    var finished = false;
    var paused = false;
    var gotContent = false;
    // Data lines of the current SSE event that did not parse on their own.
    final pending = StringBuffer();

    void abortRequest() {
      if (!abort.isCompleted) abort.complete();
    }

    void finish([Object? error]) {
      if (finished) return;
      finished = true;
      idleTimer?.cancel();
      lineSub?.cancel();
      abortRequest();
      if (error != null) controller.addError(error);
      controller.close();
    }

    void armIdleTimer() {
      idleTimer?.cancel();
      if (finished || paused) return;
      idleTimer = Timer(
        streamIdleTimeout,
        () => finish(_transportError(TimeoutException('idle'))),
      );
    }

    /// Handles one complete SSE `data` payload. Returns false if [data] is
    /// not (yet) valid JSON.
    bool handleData(String data) {
      final trimmed = data.trim();
      if (trimmed.isEmpty) return true;
      if (trimmed == '[DONE]') {
        finish(
          gotContent ? null : Exception('The API returned an empty response.'),
        );
        return true;
      }
      final dynamic json;
      try {
        json = jsonDecode(trimmed);
      } on FormatException {
        return false;
      }
      if (json is! Map) return true;
      _captureUsage(json);
      final err = json['error'];
      if (err != null) {
        finish(Exception(_errorMessage(trimmed, 'API error', ['message'])));
        return true;
      }
      final choices = json['choices'];
      if (choices is! List || choices.isEmpty) return true;
      final first = choices[0];
      if (first is! Map) return true;
      final delta = first['delta'] ?? first['message'];
      final text = delta is Map ? _contentToText(delta['content']) : null;
      if (text != null && text.isNotEmpty) {
        gotContent = true;
        controller.add(text);
      }
      return true;
    }

    void flushPending({required bool strict}) {
      if (pending.isEmpty) return;
      final data = pending.toString();
      pending.clear();
      if (!handleData(data) && strict) {
        finish(Exception('Received an invalid response from the server.'));
      }
    }

    void onLine(String line) {
      if (finished) return;
      armIdleTimer();
      if (line.isEmpty) {
        // Blank line = end of an SSE event.
        flushPending(strict: true);
        return;
      }
      if (line.startsWith(':')) return; // comment / keep-alive
      if (!line.startsWith('data:')) return; // event:, id:, retry:, ...
      var value = line.substring(5);
      if (value.startsWith(' ')) value = value.substring(1);
      if (pending.isEmpty) {
        // Common case: one self-contained JSON object per data line.
        if (!handleData(value)) pending.write(value);
      } else {
        // Multi-line data field: join with '\n' per the SSE spec.
        pending
          ..write('\n')
          ..write(value);
        if (handleData(pending.toString())) pending.clear();
      }
    }

    Future<void> run([int attempt = 0]) async {
      if (finished) return;
      if (_closed.isCompleted) {
        finish(Exception('Chat request cancelled.'));
        return;
      }
      if (apiKey.isEmpty) {
        finish(_missingKeyError());
        return;
      }

      final String body;
      try {
        body = _chatBody(messages, stream: true);
      } catch (e) {
        finish(e);
        return;
      }

      final request =
          http.AbortableRequest(
              'POST',
              Uri.parse(_chatUrl),
              abortTrigger: abort.future,
            )
            ..headers.addAll(_chatHeaders)
            ..headers['Accept'] = 'text/event-stream'
            ..body = body;

      final http.StreamedResponse response;
      try {
        response = await _client.send(request).timeout(streamConnectTimeout);
        unawaited(meter?.observe(model, response.headers, response.statusCode));
      } catch (e) {
        finish(_transportError(e));
        return;
      }

      if (finished) {
        // Cancelled while connecting; release the response.
        unawaited(response.stream.listen(null).cancel());
        return;
      }

      if (response.statusCode != 200) {
        String body = '';
        try {
          body = await response.stream.bytesToString().timeout(
            streamConnectTimeout,
          );
        } catch (_) {}
        if (finished) return;
        if (response.statusCode == 503 &&
            await _retry503(
              attempt,
              response.headers,
              body,
              cancelled: abort.future,
            )) {
          return run(attempt + 1);
        }
        finish(_chatStatusError(response.statusCode, body));
        return;
      }

      final contentType = response.headers['content-type'] ?? '';
      if (contentType.contains('application/json')) {
        // Server ignored `stream: true` and sent a regular completion.
        try {
          final body = await response.stream.bytesToString().timeout(
            streamIdleTimeout,
          );
          if (finished) return;
          final text = _parseCompletion(body);
          gotContent = true;
          controller.add(text);
          finish();
        } on TimeoutException catch (e) {
          finish(_transportError(e));
        } on http.ClientException catch (e) {
          finish(_transportError(e));
        } catch (e) {
          finish(e);
        }
        return;
      }

      armIdleTimer();
      lineSub = response.stream
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter())
          .listen(
            onLine,
            onError: (Object e) => finish(_transportError(e)),
            onDone: () {
              if (finished) return;
              flushPending(strict: true);
              finish(
                gotContent
                    ? null
                    : Exception('The API returned an empty response.'),
              );
            },
            cancelOnError: true,
          );
      if (paused) lineSub!.pause();
    }

    controller = StreamController<String>(
      onListen: () => unawaited(run()),
      onPause: () {
        paused = true;
        idleTimer?.cancel();
        lineSub?.pause();
      },
      onResume: () {
        paused = false;
        lineSub?.resume();
        if (lineSub != null) armIdleTimer();
      },
      onCancel: () {
        if (finished) return null;
        finished = true;
        idleTimer?.cancel();
        abortRequest();
        return lineSub?.cancel();
      },
    );
    return controller.stream;
  }

  // ── Image generation (Stable Diffusion XL) ───────────────────────────────

  Future<String> recoverableImage({
    required String prompt,
    required String requestId,
    required Future<void> Function(String) remember,
    required bool Function() stillWanted,
    String? job,
  }) async {
    if (provider != ApiProvider.inferway) return generateImage(prompt: prompt);
    if (apiKey.isEmpty) throw _missingKeyError();
    Future<Map<String, dynamic>> interaction(Map<String, dynamic> body) async {
      final response = await _post(
        'https://api.inferway.ai/v1/interactions',
        {
          ..._chatHeaders,
          if (body['op'] == 'create') 'Idempotency-Key': requestId,
        },
        jsonEncode(body),
        const Duration(seconds: 60),
      );
      if (body['op'] == 'create') {
        unawaited(meter?.observe(model, response.headers, response.statusCode));
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        if (body['op'] == 'get' &&
            const {404, 410}.contains(response.statusCode)) {
          throw ImageOrderEnded(
            _httpError(
              response.statusCode,
              response.body,
              'The saved image order is no longer available.',
            ),
          );
        }
        throw Exception(
          _httpError(
            response.statusCode,
            response.body,
            'Image request failed.',
          ),
        );
      }
      return _decodeObject(response.body);
    }

    if (job == null) {
      final order = await interaction({
        'op': 'create',
        'mode': 'background',
        'model': model,
        'prompt': prompt,
        'width': 1024,
        'height': 1024,
      });
      if (!stillWanted()) throw Exception('Chat cleared.');
      job = order['id'] as String?;
      if (job == null || job.isEmpty) {
        throw Exception('Missing image order ID.');
      }
      await remember(job);
    }
    final elapsed = Stopwatch()..start();
    while (stillWanted() && elapsed.elapsed < const Duration(minutes: 10)) {
      final order = await interaction({'op': 'get', 'interaction_id': job});
      final result = order['result'];
      final url = result is Map ? result['download_url'] : null;
      if (url is String && stillWanted()) {
        final uri = Uri.parse(url);
        if (uri.scheme != 'https') throw Exception('Invalid download link.');
        // The signed download URL never receives the provider credential.
        final file = await _client
            .get(uri)
            .timeout(const Duration(seconds: 90));
        if (file.statusCode != 200) {
          throw Exception(
            _httpError(file.statusCode, file.body, 'Image download failed.'),
          );
        }
        if (file.bodyBytes.isEmpty) throw Exception('Empty image received.');
        return base64Encode(file.bodyBytes);
      }
      if (const {
        'failed',
        'cancelled',
        'canceled',
        'expired',
      }.contains(order['status'])) {
        throw ImageOrderEnded(
          _httpError(
            200,
            jsonEncode(order),
            'Image generation ${order['status']}.',
          ),
        );
      }
      await Future<void>.delayed(const Duration(seconds: 3));
    }
    throw Exception('Image generation interrupted.');
  }

  /// Sends a text prompt to the selected image model and returns the generated image as a
  /// base64-encoded string (PNG).
  Future<String> generateImage({
    required String prompt,
    int width = 1024,
    int height = 1024,
  }) async {
    if (apiKey.isEmpty) {
      throw Exception(
        'API key is not set. Set ${provider.environmentVariable} or add your ${provider.label} key in Settings.',
      );
    }

    final body = provider == ApiProvider.inferway
        ? jsonEncode({
            'model': model,
            'prompt': prompt,
            'size': '${width}x$height',
            'n': 1,
            'response_format': 'b64_json',
          })
        : jsonEncode({
            'text_prompts': [
              {'text': prompt, 'weight': 1.0},
            ],
            'cfg_scale': 7.0,
            'sampler': 'K_DPM_2_ANCESTRAL',
            'seed': 0,
            'steps': 25,
            'width': width,
            'height': height,
            'samples': 1,
          });

    final response = await _post(
      _imageGenUrl,
      {
        'Content-Type': 'application/json',
        'Accept': 'application/json',
        'Authorization': 'Bearer $apiKey',
        if (provider == ApiProvider.inferway)
          'Idempotency-Key': DateTime.now().microsecondsSinceEpoch.toString(),
      },
      body,
      const Duration(seconds: 120),
    );

    unawaited(meter?.observe(model, response.headers, response.statusCode));
    if (response.statusCode == 200) {
      final data = _decodeObject(response.body);
      final images = provider == ApiProvider.inferway
          ? data['data']
          : data['artifacts'];
      if (images is! List || images.isEmpty) {
        throw Exception('No image returned from API');
      }
      final first = images[0];
      final b64 = first is Map
          ? first[provider == ApiProvider.inferway ? 'b64_json' : 'base64']
          : null;
      if (b64 is! String || b64.isEmpty) {
        throw Exception('No image returned from API');
      }
      return b64;
    } else if (response.statusCode == 401) {
      throw Exception(
        _httpError(response.statusCode, response.body, 'Invalid API key.'),
      );
    } else if (response.statusCode == 429) {
      throw Exception('Rate limit exceeded. Please wait a moment.');
    } else {
      throw Exception(
        _httpError(
          response.statusCode,
          response.body,
          'Image generation failed.',
        ),
      );
    }
  }
}
