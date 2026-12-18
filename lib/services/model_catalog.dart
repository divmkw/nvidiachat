import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'api_provider.dart';

/// Where a [ModelCatalogResult] came from.
enum ModelSource { live, cache, fallback }

/// A model offered by a chat provider.
class ModelInfo {
  final String id;
  final String name;
  final String shortName;
  final String ownedBy;
  final bool supportsVision;
  final bool isImageGen;
  final int? contextLength;
  final int? maxOutputTokens;
  final num? inputPrice;
  final num? outputPrice;

  const ModelInfo({
    required this.id,
    required this.name,
    required this.shortName,
    required this.ownedBy,
    this.supportsVision = false,
    this.isImageGen = false,
    this.contextLength,
    this.maxOutputTokens,
    this.inputPrice,
    this.outputPrice,
  });

  /// Publisher portion of the id ('meta' for 'meta/llama-3.1-8b-instruct').
  String get publisher => ModelInfo.publisherOf(id);

  static String publisherOf(String id) {
    final i = id.indexOf('/');
    return i > 0 ? id.substring(0, i) : '';
  }

  /// Builds a [ModelInfo] from an entry of the `/v1/models` `data` array,
  /// deriving name/flags from the id. Throws [FormatException] without an id.
  factory ModelInfo.fromApi(Map<String, dynamic> json) {
    final id = json['id'];
    if (id is! String || id.trim().isEmpty) {
      throw const FormatException('Model entry without id');
    }
    final owner = json['owned_by'];
    final rates = json['pricing'];
    return ModelInfo(
      id: id,
      name: ModelCatalog.prettyName(id),
      shortName: ModelCatalog.prettyShortName(id),
      ownedBy: owner is String && owner.isNotEmpty ? owner : publisherOf(id),
      supportsVision: ModelCatalog.isVisionModel(id),
      isImageGen: ModelCatalog.isImageGenModel(id),
      contextLength: (json['context_length'] as num?)?.toInt(),
      maxOutputTokens: (json['max_output_tokens'] as num?)?.toInt(),
      inputPrice: rates is Map ? num.tryParse('${rates['input']}') : null,
      outputPrice: rates is Map ? num.tryParse('${rates['output']}') : null,
    );
  }

  /// Restores a model previously written by [toJson].
  factory ModelInfo.fromJson(Map<String, dynamic> json) {
    final id = json['id'];
    if (id is! String || id.isEmpty) {
      throw const FormatException('Model entry without id');
    }
    return ModelInfo(
      id: id,
      name: (json['name'] as String?) ?? ModelCatalog.prettyName(id),
      shortName:
          (json['shortName'] as String?) ?? ModelCatalog.prettyShortName(id),
      ownedBy: (json['ownedBy'] as String?) ?? publisherOf(id),
      supportsVision: json['supportsVision'] == true,
      isImageGen: json['isImageGen'] == true,
      contextLength: (json['contextLength'] as num?)?.toInt(),
      maxOutputTokens: json['maxOutputTokens'] as int?,
      inputPrice: json['inputPrice'] as num?,
      outputPrice: json['outputPrice'] as num?,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'shortName': shortName,
    'ownedBy': ownedBy,
    'supportsVision': supportsVision,
    'isImageGen': isImageGen,
    'contextLength': contextLength,
    'maxOutputTokens': maxOutputTokens,
    'inputPrice': inputPrice,
    'outputPrice': outputPrice,
  };

  @override
  bool operator ==(Object other) =>
      other is ModelInfo &&
      other.id == id &&
      other.name == name &&
      other.shortName == shortName &&
      other.ownedBy == ownedBy &&
      other.supportsVision == supportsVision &&
      other.isImageGen == isImageGen &&
      other.contextLength == contextLength &&
      other.maxOutputTokens == maxOutputTokens &&
      other.inputPrice == inputPrice &&
      other.outputPrice == outputPrice;

  @override
  int get hashCode => Object.hash(
    id,
    name,
    shortName,
    ownedBy,
    supportsVision,
    isImageGen,
    contextLength,
    maxOutputTokens,
    inputPrice,
    outputPrice,
  );

  @override
  String toString() => 'ModelInfo($id)';
}

/// Outcome of [ModelCatalog.refresh]; never throws for UI use.
class ModelCatalogResult {
  final List<ModelInfo> models;
  final ModelSource source;

  /// Friendly message when live fetching failed (null when [source] is live,
  /// or when cached data was fresh / no key was supplied).
  final String? error;

  const ModelCatalogResult(this.models, this.source, {this.error});
}

/// Fetches, filters, caches and falls back for the Inferway model list.
class ModelCatalog {
  static const String modelsUrl = 'https://api.inferway.ai/v1/models';
  static const String cacheKey = 'model_catalog_inferway_v1';
  static const Duration cacheTtl = Duration(hours: 24);
  static const Duration requestTimeout = Duration(seconds: 15);
  static const String sdxlId = 'stabilityai/stable-diffusion-xl';
  static const String inferwayImageId = 'inferway/image-2.1-uncensored';

  final ApiProvider provider;
  final http.Client _client;
  final DateTime Function() _now;

  ModelCatalog({
    this.provider = ApiProvider.inferway,
    http.Client? client,
    DateTime Function()? now,
  }) : _client = client ?? http.Client(),
       _now = now ?? DateTime.now;

  String scope = 'none';
  String get _cacheKey => 'model_catalog_${provider.name}_v2_$scope';

  /// Minimal offline list. Context limits always come from the live API.
  static const List<ModelInfo> fallback = [
    ModelInfo(
      id: 'qwen/qwen4-35b-a3b-uncensored',
      name: 'Qwen 4 35B A3B Uncensored',
      shortName: 'Qwen 4 35B A3B Uncensored',
      ownedBy: 'qwen',
    ),
    inferwayImage,
  ];

  // Malibu publishes pool eligibility on its model pages, outside /v1/models.
  static const malibuCommunity = {
    'glm-5.3-flash-uncensored',
    'qwen3-8b',
    'llama-3.2-3b-instruct',
    'deepseek-v4-flash-abliterated',
    'qwen3.8-27b-uncensored',
  };

  static List<ModelInfo> fallbackFor(ApiProvider provider) {
    if (provider == ApiProvider.inferway) return fallback;
    if (provider == ApiProvider.malibu) {
      return [
        for (final id in malibuCommunity) ModelInfo.fromApi({'id': id}),
      ];
    }
    return [
      const ModelInfo(
        id: 'meta/llama-3.1-8b-instruct',
        name: 'Llama 3.1 8B Instruct',
        shortName: 'Llama 3.1 8B',
        ownedBy: 'meta',
      ),
      sdxl,
    ];
  }

  /// Always present in the catalog: image generation has a separate model ID.
  static const ModelInfo sdxl = ModelInfo(
    id: sdxlId,
    name: 'Stable Diffusion XL',
    shortName: 'SDXL',
    ownedBy: 'stabilityai',
    isImageGen: true,
  );

  static const ModelInfo inferwayImage = ModelInfo(
    id: inferwayImageId,
    name: 'Image 2.1 Uncensored',
    shortName: 'Image 2.1',
    ownedBy: 'inferway',
    isImageGen: true,
  );

  // ── Heuristics ────────────────────────────────────────────────────────────

  static List<String> _tokens(String id) => id
      .toLowerCase()
      .split(RegExp(r'[^a-z0-9.]+'))
      .where((t) => t.isNotEmpty)
      .toList();

  static const _nonChatSubstrings = [
    'embed',
    'rerank',
    'reward',
    'guard',
    'safety',
    'retriev',
    'parakeet',
    'whisper',
    'nvclip',
  ];
  static const _nonChatTokens = {
    'asr',
    'tts',
    'clip',
    'bge',
    'e5',
    'canary',
    'riva',
    'topic',
    'jailbreak',
  };

  /// True for models that are usable in the app: chat/vision LLMs and image
  /// generators. False for embedding, rerank, reward, guard/safety, speech,
  /// clip and retriever models.
  static bool isChatCapable(String id) {
    final lower = id.toLowerCase();
    if (_nonChatSubstrings.any(lower.contains)) return false;
    final tokens = _tokens(id);
    return !tokens.any(_nonChatTokens.contains);
  }

  static const _visionSubstrings = [
    'vision',
    'llava',
    'neva',
    'pixtral',
    'paligemma',
    'kosmos',
    'vila',
  ];
  static const _visionTokens = {'vl', 'vlm'};

  static bool isVisionModel(String id) {
    final lower = id.toLowerCase();
    if (_visionSubstrings.any(lower.contains)) return true;
    return _tokens(id).any(_visionTokens.contains);
  }

  static bool isImageGenModel(String id) {
    final lower = id.toLowerCase();
    if (lower.contains('image-2.1') ||
        lower.contains('stable-diffusion') ||
        lower.contains('sdxl') ||
        lower.contains('flux')) {
      return true;
    }
    return _tokens(id).contains('sd3');
  }

  // ── Name prettifier ───────────────────────────────────────────────────────

  static const _acronyms = {
    'vl': 'VL',
    'vlm': 'VLM',
    'gpt': 'GPT',
    'it': 'IT',
    'oss': 'OSS',
    'sdxl': 'SDXL',
    'sd3': 'SD3',
    'llm': 'LLM',
    'nv': 'NV',
    'ai': 'AI',
    'hf': 'HF',
  };
  static final _sizeRe = RegExp(r'^\d+(\.\d+)?[bmkt]$', caseSensitive: false);
  static final _moeRe = RegExp(r'^\d+x\d+[bm]$', caseSensitive: false);
  static final _activeRe = RegExp(r'^a\d+(\.\d+)?b$', caseSensitive: false);
  static final _versionRe = RegExp(r'^v\d');
  static final _ctxRe = RegExp(r'^\d+k$', caseSensitive: false);

  static String _prettyToken(String t) {
    final lower = t.toLowerCase();
    if (_acronyms.containsKey(lower)) return _acronyms[lower]!;
    if (_moeRe.hasMatch(t)) {
      return t.substring(0, t.length - 1).toLowerCase() +
          t.substring(t.length - 1).toUpperCase();
    }
    if (_sizeRe.hasMatch(t) || _activeRe.hasMatch(t) || _ctxRe.hasMatch(t)) {
      return t.toUpperCase();
    }
    if (_versionRe.hasMatch(lower)) return lower;
    if (RegExp(r'^[\d.]+$').hasMatch(t)) return t;
    return t[0].toUpperCase() + t.substring(1);
  }

  static List<String> _nameTokens(String id) {
    final slash = id.indexOf('/');
    final base = slash >= 0 ? id.substring(slash + 1) : id;
    return base.split(RegExp(r'[-_\s]+')).where((t) => t.isNotEmpty).toList();
  }

  /// 'meta/llama-3.1-8b-instruct' -> 'Llama 3.1 8B Instruct'.
  static String prettyName(String id) {
    final tokens = _nameTokens(id);
    if (tokens.isEmpty) return id;
    return tokens.map(_prettyToken).join(' ');
  }

  static const _genericSuffixes = {
    'instruct',
    'chat',
    'it',
    'hf',
    'preview',
    'base',
  };

  /// 'meta/llama-3.1-8b-instruct' -> 'Llama 3.1 8B' (generic and version
  /// suffixes dropped).
  static String prettyShortName(String id) {
    var tokens = _nameTokens(id);
    if (tokens.isEmpty) return id;
    final kept = tokens
        .where(
          (t) =>
              !_genericSuffixes.contains(t.toLowerCase()) &&
              !_versionRe.hasMatch(t.toLowerCase()),
        )
        .toList();
    if (kept.isNotEmpty) tokens = kept;
    return tokens.map(_prettyToken).join(' ');
  }

  // ── Parsing ───────────────────────────────────────────────────────────────

  /// Parses a `/v1/models` response body into a filtered, deduplicated, sorted
  /// list that includes the provider's image model. Throws on a bad response.
  static List<ModelInfo> parseResponse(
    String body, {
    ApiProvider provider = ApiProvider.inferway,
  }) {
    final decoded = jsonDecode(body);
    if (decoded is! Map || decoded['data'] is! List) {
      throw const FormatException('Missing data array');
    }
    final byId = <String, ModelInfo>{};
    for (final entry in decoded['data'] as List) {
      if (entry is! Map) continue;
      if (provider == ApiProvider.malibu && entry['available'] == false) {
        continue;
      }
      final ModelInfo info;
      try {
        info = ModelInfo.fromApi(Map<String, dynamic>.from(entry));
      } on FormatException {
        continue;
      }
      if (!isChatCapable(info.id)) continue;
      if (provider == ApiProvider.malibu &&
          (info.isImageGen || _tokens(info.id).contains('image'))) {
        continue;
      }
      byId.putIfAbsent(info.id, () => info);
    }
    if (provider == ApiProvider.malibu) return sorted(byId.values);
    final imageModel = provider == ApiProvider.inferway ? inferwayImage : sdxl;
    byId.putIfAbsent(imageModel.id, () => imageModel);
    return sorted(byId.values);
  }

  /// Sorted by publisher then display name (case-insensitive).
  static List<ModelInfo> sorted(Iterable<ModelInfo> models) {
    final list = models.toList();
    list.sort((a, b) {
      final p = a.publisher.toLowerCase().compareTo(b.publisher.toLowerCase());
      if (p != 0) return p;
      final n = a.name.toLowerCase().compareTo(b.name.toLowerCase());
      return n != 0 ? n : a.id.compareTo(b.id);
    });
    return list;
  }

  // ── Network ───────────────────────────────────────────────────────────────

  /// Fetches the live list. Throws [Exception] with a friendly message.
  Future<List<ModelInfo>> fetch(String apiKey) async {
    final http.Response res;
    try {
      res = await _client
          .get(
            Uri.parse(provider.modelsUrl),
            headers: {
              'Authorization': 'Bearer $apiKey',
              'Accept': 'application/json',
            },
          )
          .timeout(requestTimeout);
    } on TimeoutException {
      throw Exception('The request timed out. Please try again.');
    } on http.ClientException {
      throw Exception('Network error. Please check your internet connection.');
    } catch (_) {
      throw Exception('Network error. Please check your internet connection.');
    }

    if (res.statusCode != 200) {
      String? code;
      String? message;
      try {
        final body = jsonDecode(utf8.decode(res.bodyBytes));
        final error = body is Map ? body['error'] : null;
        if (error is Map) {
          code = error['code']?.toString();
          message = error['message']?.toString();
        }
      } catch (_) {}
      throw Exception(
        'HTTP status: ${res.statusCode}; error code: ${code ?? 'unknown'}; ${message ?? 'Unable to load ${provider.label} models.'}',
      );
    }
    try {
      return parseResponse(utf8.decode(res.bodyBytes), provider: provider);
    } on FormatException {
      throw Exception('Received an invalid response from the server.');
    }
  }

  // ── Cache ─────────────────────────────────────────────────────────────────

  Future<void> _saveCache(List<ModelInfo> models) async {
    final destination = _cacheKey;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        destination,
        jsonEncode({
          'fetchedAt': _now().millisecondsSinceEpoch,
          'models': models.map((m) => m.toJson()).toList(),
        }),
      );
    } catch (_) {
      // Caching is best-effort.
    }
  }

  Future<({List<ModelInfo> models, DateTime fetchedAt})?> _readCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_cacheKey);
      if (raw == null) return null;
      final map = jsonDecode(raw);
      if (map is! Map || map['models'] is! List || map['fetchedAt'] is! int) {
        return null;
      }
      final models = [
        for (final e in map['models'] as List)
          ModelInfo.fromJson(Map<String, dynamic>.from(e as Map)),
      ];
      if (models.isEmpty) return null;
      return (
        models: models,
        fetchedAt: DateTime.fromMillisecondsSinceEpoch(map['fetchedAt'] as int),
      );
    } catch (_) {
      return null;
    }
  }

  /// Cached models regardless of age, or null if none/corrupt.
  Future<List<ModelInfo>?> loadCached() async => (await _readCache())?.models;

  /// True if a cache exists and is younger than [cacheTtl].
  Future<bool> isCacheFresh() async {
    final c = await _readCache();
    return c != null && _now().difference(c.fetchedAt) < cacheTtl;
  }

  /// UI-friendly entry point; never throws. Returns fresh cache when allowed,
  /// otherwise live data, otherwise (stale) cache, otherwise [fallback].
  Future<ModelCatalogResult> refresh(
    String apiKey, {
    bool force = false,
  }) async {
    final startScope = scope;
    final cached = await _readCache();
    final fresh =
        cached != null && _now().difference(cached.fetchedAt) < cacheTtl;
    if (!force && fresh && provider != ApiProvider.malibu) {
      return ModelCatalogResult(cached.models, ModelSource.cache);
    }
    if (apiKey.trim().isEmpty) {
      return cached != null
          ? ModelCatalogResult(cached.models, ModelSource.cache)
          : ModelCatalogResult(fallbackFor(provider), ModelSource.fallback);
    }
    try {
      final models = await fetch(apiKey);
      if (scope == startScope) await _saveCache(models);
      return ModelCatalogResult(models, ModelSource.live);
    } catch (e) {
      final msg = e.toString().replaceFirst('Exception: ', '');
      return cached != null
          ? ModelCatalogResult(cached.models, ModelSource.cache, error: msg)
          : ModelCatalogResult(
              fallbackFor(provider),
              ModelSource.fallback,
              error: msg,
            );
    }
  }

  void dispose() => _client.close();
}
