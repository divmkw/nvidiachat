import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'model_catalog.dart';
import 'key_ring.dart';
import 'api_provider.dart';

/// App-wide, listenable model catalog for one API provider.
///
/// Starts with [ModelCatalog.fallback], swaps in the cached list as soon as
/// [init] has read it, then refreshes from the network in the background.
class ModelRegistry extends ChangeNotifier {
  static final Map<ApiProvider, ModelRegistry> _instances = {};
  static ModelRegistry get instance => forProvider(ApiProvider.inferway);
  static ModelRegistry forProvider(ApiProvider provider) =>
      _instances.putIfAbsent(provider, () => ModelRegistry(provider: provider));

  ModelRegistry({
    this.provider = ApiProvider.inferway,
    ModelCatalog? catalog,
    SharedPreferences? prefs,
  }) : _catalog = catalog ?? ModelCatalog(provider: provider),
       _prefs = prefs {
    _index(_models);
  }

  final ApiProvider provider;
  final ModelCatalog _catalog;
  SharedPreferences? _prefs;

  List<ModelInfo> get _fallback => ModelCatalog.fallbackFor(provider);
  late List<ModelInfo> _models = _fallback;
  Map<String, ModelInfo> _byId = {};
  ModelSource _source = ModelSource.fallback;
  bool _isLoading = false;
  String? _error;
  int _refreshToken = 0;

  List<ModelInfo> get models => _models;
  ModelSource get source => _source;
  bool get isLoading => _isLoading;
  String? get error => _error;

  void _index(List<ModelInfo> list) {
    _byId = {for (final m in list) m.id: m};
  }

  /// Shows the cached list right away (if any) and starts a background
  /// refresh. The returned future completes after the cache was applied, not
  /// after the network call.
  Future<void> init(SharedPreferences prefs) async {
    _prefs = prefs;
    _catalog.scope = KeyRing.of(provider).current?.id ?? 'none';
    final cached = await _catalog.loadCached();
    if (cached != null && cached.isNotEmpty) {
      _models = cached;
      _index(cached);
      _source = ModelSource.cache;
      notifyListeners();
    }
    refresh();
  }

  /// Re-reads the API key from prefs and refreshes. Never throws.
  Future<void> refresh({bool force = false}) async {
    final token = ++_refreshToken;
    _isLoading = true;
    notifyListeners();
    try {
      _prefs ??= await SharedPreferences.getInstance();
      final account = KeyRing.of(provider).current;
      final scope = account?.id ?? 'none';
      if (scope != _catalog.scope) {
        _catalog.scope = scope;
        _models = _fallback;
        _index(_models);
        _source = ModelSource.fallback;
        notifyListeners();
      }
      final result = await _catalog.refresh(
        account?.secret ?? '',
        force: force,
      );
      if (token != _refreshToken) return; // superseded by a newer refresh
      _models = result.models;
      _index(result.models);
      _source = result.source;
      _error = result.error;
    } catch (e) {
      if (token != _refreshToken) return;
      _error = e.toString().replaceFirst('Exception: ', '');
    } finally {
      if (token == _refreshToken) {
        _isLoading = false;
        notifyListeners();
      }
    }
  }

  // ── Lookups ─────────────────────────────────────────────────────────────

  ModelInfo? byId(String id) => _byId[id];

  /// Known model, or a best-effort description of an unknown id.
  ModelInfo resolve(String id) => _byId[id] ?? _unknown(id);

  static ModelInfo _unknown(String id) {
    if (id.trim().isEmpty) {
      return ModelInfo(id: id, name: id, shortName: id, ownedBy: '');
    }
    return ModelInfo(
      id: id,
      name: ModelCatalog.prettyName(id),
      shortName: ModelCatalog.prettyShortName(id),
      ownedBy: ModelInfo.publisherOf(id),
      supportsVision: ModelCatalog.isVisionModel(id),
      isImageGen: ModelCatalog.isImageGenModel(id),
    );
  }

  String shortNameFor(String id) => resolve(id).shortName;
  String fullNameFor(String id) => resolve(id).name;
  bool supportsVision(String id) => resolve(id).supportsVision;
  bool isImageGen(String id) => resolve(id).isImageGen;

  /// Text models (chat and vision).
  List<ModelInfo> get chatModels =>
      _models.where((m) => !m.isImageGen).toList();

  /// Image generators exposed by this provider.
  List<ModelInfo> get imageModels =>
      _models.where((m) => m.isImageGen).toList();

  /// Everything selectable in a picker. [includeId] (the model a conversation
  /// already uses) is always included, even if it vanished from the list or is
  /// an unsupported image generator.
  List<ModelInfo> pickerModels({String? includeId}) {
    final list = [...chatModels, ...imageModels];
    if (provider != ApiProvider.malibu &&
        includeId != null &&
        includeId.isNotEmpty &&
        !list.any((m) => m.id == includeId)) {
      list.add(resolve(includeId));
    }
    return ModelCatalog.sorted(list);
  }

  /// One-line status for the picker UI.
  String get statusText {
    switch (_source) {
      case ModelSource.live:
        return 'Live · ${_models.length} models';
      case ModelSource.cache:
        return 'Cached · ${_models.length} models';
      case ModelSource.fallback:
        return 'Offline list — add your API key or check your connection';
    }
  }
}
