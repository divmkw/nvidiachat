import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nvidiachat/services/model_catalog.dart';
import 'package:shared_preferences/shared_preferences.dart';

String body(List<String> ids) => jsonEncode({
  'data': [
    for (final id in ids) {'id': id, 'object': 'model', 'owned_by': 'x'},
  ],
});

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('heuristics', () {
    test('prettyName / shortName', () {
      expect(
        ModelCatalog.prettyName('meta/llama-3.1-8b-instruct'),
        'Llama 3.1 8B Instruct',
      );
      expect(
        ModelCatalog.prettyShortName('meta/llama-3.1-8b-instruct'),
        'Llama 3.1 8B',
      );
      expect(
        ModelCatalog.prettyName('mistralai/mixtral-8x7b-instruct-v0.1'),
        'Mixtral 8x7B Instruct v0.1',
      );
      expect(
        ModelCatalog.prettyName('qwen/qwen2.5-vl-7b-instruct'),
        'Qwen2.5 VL 7B Instruct',
      );
    });

    test('vision', () {
      for (final id in [
        'meta/llama-3.2-90b-vision-instruct',
        'microsoft/phi-3.5-vision-instruct',
        'liuhaotian/llava-v1.6-34b',
        'nvidia/neva-22b',
        'mistralai/pixtral-12b',
        'google/paligemma',
        'microsoft/kosmos-2',
        'qwen/qwen2.5-vl-7b-instruct',
      ]) {
        expect(ModelCatalog.isVisionModel(id), isTrue, reason: id);
      }
      for (final id in ['meta/llama-3.1-8b-instruct', 'google/gemma-7b']) {
        expect(ModelCatalog.isVisionModel(id), isFalse, reason: id);
      }
    });

    test('image gen', () {
      for (final id in [
        'stabilityai/stable-diffusion-xl',
        'stabilityai/sdxl-turbo',
        'black-forest-labs/flux.1-dev',
        'stabilityai/stable-diffusion-3-medium',
        'stabilityai/sd3-medium',
      ]) {
        expect(ModelCatalog.isImageGenModel(id), isTrue, reason: id);
      }
      expect(
        ModelCatalog.isImageGenModel('meta/llama-3.1-8b-instruct'),
        isFalse,
      );
    });

    test('isChatCapable filter', () {
      for (final id in [
        'nvidia/nv-embed-v1',
        'nvidia/llama-3.2-nv-embedqa-1b-v2',
        'nvidia/rerank-qa-mistral-4b',
        'nvidia/nemotron-4-340b-reward',
        'meta/llama-guard-4-12b',
        'nvidia/llama-3.1-nemoguard-8b-content-safety',
        'nvidia/parakeet-ctc-1.1b-asr',
        'openai/whisper-large-v3',
        'nvidia/fastpitch-tts',
        'nvidia/nvclip',
        'baai/bge-m3',
        'nvidia/nv-retriever-foo',
      ]) {
        expect(ModelCatalog.isChatCapable(id), isFalse, reason: id);
      }
      for (final id in [
        'meta/llama-3.1-8b-instruct',
        'stabilityai/sdxl-turbo',
        'nvidia/neva-22b',
      ]) {
        expect(ModelCatalog.isChatCapable(id), isTrue, reason: id);
      }
    });
  });

  group('parseResponse', () {
    test('filters, dedupes, sorts, adds SDXL', () {
      final models = ModelCatalog.parseResponse(
        body([
          'nvidia/nv-embed-v1',
          'meta/llama-3.1-8b-instruct',
          'google/gemma-7b',
          'meta/llama-3.1-8b-instruct',
          'meta/llama-3.2-90b-vision-instruct',
        ]),
      );
      expect(models.map((m) => m.id).toList(), [
        'google/gemma-7b',
        'meta/llama-3.1-8b-instruct',
        'meta/llama-3.2-90b-vision-instruct',
        'stabilityai/stable-diffusion-xl',
      ]);
      expect(models[2].supportsVision, isTrue);
      expect(models.last.isImageGen, isTrue);
    });

    test('does not duplicate SDXL if returned', () {
      final models = ModelCatalog.parseResponse(
        body(['stabilityai/stable-diffusion-xl', 'meta/llama-3.1-8b-instruct']),
      );
      expect(models.where((m) => m.id == ModelCatalog.sdxlId).length, 1);
    });

    test('skips malformed entries, rejects bad shape', () {
      final models = ModelCatalog.parseResponse(
        jsonEncode({
          'data': [
            {'nope': 1},
            'str',
            {'id': 'meta/llama-3.1-8b-instruct'},
          ],
        }),
      );
      expect(models.map((m) => m.id), contains('meta/llama-3.1-8b-instruct'));
      expect(
        () => ModelCatalog.parseResponse('{"x":1}'),
        throwsFormatException,
      );
      expect(
        () => ModelCatalog.parseResponse('not json'),
        throwsFormatException,
      );
    });

    test('ModelInfo json round trip', () {
      const m = ModelCatalog.sdxl;
      expect(ModelInfo.fromJson(m.toJson()), m);
    });
  });

  group('fetch', () {
    test('sends bearer header and returns models', () async {
      late http.Request seen;
      final c = ModelCatalog(
        client: MockClient((r) async {
          seen = r;
          return http.Response(body(['meta/llama-3.1-8b-instruct']), 200);
        }),
      );
      final models = await c.fetch('k');
      expect(seen.headers['Authorization'], 'Bearer k');
      expect(seen.url.toString(), ModelCatalog.modelsUrl);
      expect(models.length, 2);
    });

    test('401', () async {
      final c = ModelCatalog(
        client: MockClient((_) async => http.Response('no', 401)),
      );
      expect(
        c.fetch('k'),
        throwsA(predicate((e) => e.toString().contains('Invalid API key'))),
      );
    });

    test('network failure', () async {
      final c = ModelCatalog(
        client: MockClient((_) async => throw http.ClientException('down')),
      );
      expect(
        c.fetch('k'),
        throwsA(predicate((e) => e.toString().contains('Network error'))),
      );
    });

    test('malformed json and server error', () async {
      final bad = ModelCatalog(
        client: MockClient((_) async => http.Response('<html>', 200)),
      );
      expect(
        bad.fetch('k'),
        throwsA(predicate((e) => e.toString().contains('invalid response'))),
      );
      final err = ModelCatalog(
        client: MockClient((_) async => http.Response('x', 500)),
      );
      expect(
        err.fetch('k'),
        throwsA(predicate((e) => e.toString().contains('HTTP 500'))),
      );
    });
  });

  group('refresh / cache', () {
    var now = DateTime(2026, 1, 1, 12);
    var calls = 0;
    ModelCatalog make(http.Response Function() resp) {
      calls = 0;
      return ModelCatalog(
        now: () => now,
        client: MockClient((_) async {
          calls++;
          return resp();
        }),
      );
    }

    setUp(() => now = DateTime(2026, 1, 1, 12));

    test('live then fresh cache then refetch after TTL', () async {
      final c = make(
        () => http.Response(body(['meta/llama-3.1-8b-instruct']), 200),
      );
      var r = await c.refresh('k');
      expect(r.source, ModelSource.live);
      expect(calls, 1);

      now = now.add(const Duration(hours: 23));
      r = await c.refresh('k');
      expect(r.source, ModelSource.cache);
      expect(calls, 1);

      r = await c.refresh('k', force: true);
      expect(r.source, ModelSource.live);
      expect(calls, 2);

      now = now.add(const Duration(hours: 25));
      expect(await c.isCacheFresh(), isFalse);
      r = await c.refresh('k');
      expect(r.source, ModelSource.live);
      expect(calls, 3);
      expect(
        (await c.loadCached())!.map((m) => m.id),
        contains('meta/llama-3.1-8b-instruct'),
      );
    });

    test('failure falls back to stale cache with error', () async {
      var ok = true;
      final c = make(
        () => ok
            ? http.Response(body(['meta/llama-3.1-8b-instruct']), 200)
            : http.Response('x', 401),
      );
      await c.refresh('k');
      ok = false;
      now = now.add(const Duration(days: 2));
      final r = await c.refresh('k');
      expect(r.source, ModelSource.cache);
      expect(r.error, 'Invalid API key.');
      expect(r.models, isNotEmpty);
    });

    test('failure without cache uses fallback', () async {
      final c = ModelCatalog(
        client: MockClient((_) async => throw http.ClientException('down')),
      );
      final r = await c.refresh('k');
      expect(r.source, ModelSource.fallback);
      expect(r.models, ModelCatalog.fallback);
      expect(r.error, isNotNull);
    });

    test('empty key does not hit network', () async {
      final c = make(() => http.Response('', 500));
      final r = await c.refresh('  ');
      expect(r.source, ModelSource.fallback);
      expect(r.error, isNull);
      expect(calls, 0);
    });

    test('corrupt cache ignored', () async {
      SharedPreferences.setMockInitialValues({ModelCatalog.cacheKey: '{oops'});
      final c = make(
        () => http.Response(body(['meta/llama-3.1-8b-instruct']), 200),
      );
      expect(await c.loadCached(), isNull);
      expect((await c.refresh('k')).source, ModelSource.live);
    });
  });

  group('fallback', () {
    test('contains SDXL image-gen, a vision model, unique ids', () {
      final ids = ModelCatalog.fallback.map((m) => m.id).toSet();
      expect(ids.length, ModelCatalog.fallback.length);
      expect(ModelCatalog.fallback.any((m) => m.isImageGen), isTrue);
      expect(ModelCatalog.fallback.where((m) => m.supportsVision).length, 1);
      expect(ModelCatalog.fallback.length, 9);
    });
  });

  test('timeout is friendly', () async {
    final c = ModelCatalog(
      client: MockClient((_) async => throw TimeoutException('t')),
    );
    expect(
      c.fetch('k'),
      throwsA(predicate((e) => e.toString().contains('timed out'))),
    );
  });
}
