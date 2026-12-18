import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'api_provider.dart';
import 'environment_api_key.dart';

class ApiAccount {
  final String label;
  final String secret;
  final bool environment;
  ApiAccount(this.label, this.secret, {this.environment = false});
  late final String id = sha256.convert(utf8.encode(secret)).toString();
}

class KeyRing {
  static const _vault = FlutterSecureStorage();
  static final _rings = {for (final p in ApiProvider.values) p: KeyRing._(p)};
  static KeyRing of(ApiProvider p) => _rings[p]!;
  KeyRing._(this.provider);
  final ApiProvider provider;
  final _keys = <ApiAccount>[];
  List<ApiAccount> get keys => List.unmodifiable(_keys);
  late SharedPreferences _prefs;
  String get _selected => 'active_key_${provider.name}';
  String get _slot => 'keys_v1_${provider.name}';
  bool unavailable = false;
  ApiAccount? find(String? id) {
    for (final key in _keys) {
      if (key.id == id) return key;
    }
    return null;
  }

  ApiAccount? get current {
    final id = _prefs.getString(_selected);
    return id == null ? _keys.firstOrNull : find(id);
  }

  bool accepts(String value) =>
      value.isNotEmpty &&
      !RegExp(r'\s').hasMatch(value) &&
      (provider == ApiProvider.nvidiaNim || !value.startsWith('nvapi-')) &&
      (provider == ApiProvider.inferway || !value.startsWith('inferway_')) &&
      (provider == ApiProvider.malibu || !value.startsWith('mp_'));

  Future<void> init(SharedPreferences prefs) async {
    _prefs = prefs;
    _keys.clear();
    final env = environmentApiKey(provider.environmentVariable).trim();
    if (accepts(env)) {
      _keys.add(ApiAccount('Environment', env, environment: true));
    }
    try {
      final raw = await _vault.read(key: _slot);
      if (raw != null) {
        for (final entry in jsonDecode(raw) as List) {
          final key = ApiAccount(entry['label'], entry['value']);
          if (accepts(key.secret)) _keys.add(key);
        }
      }
      final old = prefs.getString(provider.storageKey)?.trim() ?? '';
      if (accepts(old)) {
        if (!_keys.any((k) => !k.environment && k.secret == old)) {
          final key = ApiAccount('Original key', old);
          await _write([..._keys, key]);
          _keys.add(key);
        }
        await prefs.remove(provider.storageKey);
      }
      if (_keys.any((k) => !k.environment && k.secret == env)) {
        _keys.removeWhere((k) => k.environment);
      }
      if (!_prefs.containsKey(_selected) && _keys.isNotEmpty) {
        await select(_keys.first);
      }
    } catch (_) {
      unavailable = true;
    }
  }

  Future<void> _write(List<ApiAccount> keys) => _vault.write(
    key: _slot,
    value: jsonEncode([
      for (final k in keys)
        if (!k.environment) {'label': k.label, 'value': k.secret},
    ]),
  );

  Future<void> select(ApiAccount key) async {
    if (!_keys.contains(key)) throw StateError('Unknown key');
    await _prefs.setString(_selected, key.id);
  }

  Future<void> add(String label, String secret) async {
    if (unavailable || !accepts(secret)) throw StateError('Invalid key');
    final key = ApiAccount(label, secret);
    if (find(key.id) != null) throw StateError('Duplicate key');
    await _write([..._keys, key]);
    _keys.add(key);
    await select(key);
  }

  Future<void> remove(ApiAccount key) async {
    if (unavailable || key.environment) return;
    await _write(_keys.where((k) => k != key).toList());
    _keys.remove(key);
    // A deleted active key requires an explicit new selection.
  }
}
