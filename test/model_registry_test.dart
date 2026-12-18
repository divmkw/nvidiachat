import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nvidiachat/services/model_catalog.dart';
import 'package:nvidiachat/services/model_registry.dart';
import 'package:nvidiachat/widgets/model_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

String _body(List<String> ids) => jsonEncode({
  'data': [
    for (final id in ids) {'id': id, 'owned_by': id.split('/').first},
  ],
});

Future<(ModelRegistry, SharedPreferences, List<int>)> _make({
  Map<String, Object> initial = const {},
  required http.Response Function(http.Request) handler,
}) async {
  SharedPreferences.setMockInitialValues(initial);
  final prefs = await SharedPreferences.getInstance();
  final calls = <int>[];
  final client = MockClient((r) async {
    calls.add(1);
    return handler(r);
  });
  return (ModelRegistry(catalog: ModelCatalog(client: client)), prefs, calls);
}

void main() {
  test('starts with fallback', () async {
    final (reg, _, _) = await _make(handler: (_) => http.Response('', 500));
    expect(reg.models, ModelCatalog.fallback);
    expect(reg.source, ModelSource.fallback);
  });

  test('init shows cache first, refresh failure keeps it with error', () async {
    final cache = jsonEncode({
      'fetchedAt': DateTime.now().millisecondsSinceEpoch,
      'models': [
        const ModelInfo(
          id: 'foo/bar-7b',
          name: 'Bar 7B',
          shortName: 'Bar 7B',
          ownedBy: 'foo',
        ).toJson(),
      ],
    });
    final (reg, prefs, _) = await _make(
      initial: {ModelCatalog.cacheKey: cache, 'nvidia_api_key': 'k'},
      handler: (_) => http.Response('', 500),
    );
    await reg.init(prefs);
    expect(reg.models.single.id, 'foo/bar-7b');
    expect(reg.source, ModelSource.cache);
    await reg.refresh(force: true);
    expect(reg.isLoading, false);
    expect(reg.models.single.id, 'foo/bar-7b');
    expect(reg.error, isNotNull);
  });

  test('refresh success goes live', () async {
    final (reg, prefs, calls) = await _make(
      initial: {'nvidia_api_key': 'k'},
      handler: (_) => http.Response(
        _body(['meta/llama-3.1-8b-instruct', 'nvidia/nv-embed-v1']),
        200,
      ),
    );
    await reg.init(prefs);
    await reg.refresh(force: true);
    expect(calls, isNotEmpty);
    expect(reg.source, ModelSource.live);
    expect(reg.error, isNull);
    expect(reg.byId('meta/llama-3.1-8b-instruct'), isNotNull);
    expect(reg.byId('nvidia/nv-embed-v1'), isNull);
    expect(reg.byId(ModelCatalog.sdxlId), isNotNull);
    expect(reg.statusText, 'Live · 2 models');
  });

  test('no api key and no cache stays on fallback', () async {
    final (reg, prefs, calls) = await _make(
      handler: (_) => http.Response('', 500),
    );
    await reg.init(prefs);
    await reg.refresh(force: true);
    expect(calls, isEmpty);
    expect(reg.source, ModelSource.fallback);
  });

  test('unknown ids resolve gracefully and stay in picker', () async {
    final (reg, _, _) = await _make(handler: (_) => http.Response('', 500));
    const id = 'acme/cool-vl-9b-instruct';
    expect(reg.shortNameFor(id), 'Cool VL 9B');
    expect(reg.fullNameFor(id), 'Cool VL 9B Instruct');
    expect(reg.supportsVision(id), true);
    expect(reg.isImageGen('black-forest-labs/flux.1-dev'), true);
    expect(reg.isImageGen('meta/llama-3.1-8b-instruct'), false);
    expect(reg.shortNameFor(''), '');
    expect(reg.pickerModels().any((m) => m.id == id), false);
    expect(reg.pickerModels(includeId: id).any((m) => m.id == id), true);
  });

  test('image models limited to SDXL', () async {
    final (reg, prefs, _) = await _make(
      initial: {'nvidia_api_key': 'k'},
      handler: (_) => http.Response(
        _body([
          'black-forest-labs/flux.1-dev',
          'stabilityai/stable-diffusion-3-medium',
          'meta/llama-3.1-8b-instruct',
        ]),
        200,
      ),
    );
    await reg.init(prefs);
    await reg.refresh(force: true);
    expect(reg.imageModels.map((m) => m.id), [ModelCatalog.sdxlId]);
    expect(reg.chatModels.map((m) => m.id), ['meta/llama-3.1-8b-instruct']);
    expect(reg.pickerModels().any((m) => m.id.contains('flux')), false);
  });

  testWidgets('picker search filters and selects', (tester) async {
    final (reg, _, _) = await _make(handler: (_) => http.Response('', 500));
    String? picked;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 700,
            child: ModelPicker(
              registry: reg,
              selectedId: 'meta/llama-3.1-8b-instruct',
              onSelected: (id) => picked = id,
            ),
          ),
        ),
      ),
    );
    expect(
      find.text('Offline list — add your API key or check your connection'),
      findsOneWidget,
    );
    expect(find.text('Gemma 7B'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('model_picker_search')), 'phi');
    await tester.pump();
    expect(find.text('Gemma 7B'), findsNothing);
    expect(find.text('Phi-3 Mini 128K'), findsOneWidget);
    await tester.tap(find.text('Phi-3 Mini 128K'));
    expect(picked, 'microsoft/phi-3-mini-128k-instruct');
    await tester.enterText(
      find.byKey(const Key('model_picker_search')),
      'zzzz',
    );
    await tester.pump();
    expect(find.textContaining('No models match'), findsOneWidget);
  });
}
