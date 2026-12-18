import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'api_provider.dart';
import 'model_catalog.dart';

String priceLabel(ApiProvider provider, ModelInfo m) {
  if (provider == ApiProvider.malibu) {
    return ModelCatalog.malibuCommunity.contains(m.id)
        ? 'Daily free allowance if eligible, then paid'
        : 'May be paid - check Malibu pricing';
  }
  if (provider == ApiProvider.inferway &&
      m.id == ModelCatalog.inferwayImageId) {
    return r'Paid · $0.012/image · conditional daily allowance';
  }
  final input = m.inputPrice, output = m.outputPrice;
  if (provider != ApiProvider.inferway || input == null || output == null) {
    return 'Pricing unavailable';
  }
  if (input == 0 && output == 0) return 'Zero listed rate';
  return 'Paid rate · \$$input in / \$$output out per 1M tokens';
}

String usageDay(DateTime date) =>
    date.toUtc().toIso8601String().substring(0, 10);

class Totals {
  int replies = 0, tools = 0, images = 0, tokens = 0, missing = 0;
  void merge(Map data) {
    replies += data['replies'] as int;
    tools += data['tools'] as int? ?? 0;
    images += data['images'] as int;
    tokens += data['tokens'] as int;
    missing += data['missing'] as int;
  }

  Map<String, int> json() => {
    'replies': replies,
    'tools': tools,
    'images': images,
    'tokens': tokens,
    'missing': missing,
  };
  String get description => [
    if (images > 0) '$images images',
    if (replies > 0) '$replies replies',
    if (tools > 0) '$tools web decisions',
    if (replies + tools > missing) '$tokens reported tokens',
    if (missing > 0) '$missing without token data',
  ].join(' · ');
}

class Usage {
  static final updates = ValueNotifier<int>(0);
  final SharedPreferences prefs;
  final ApiProvider provider;
  final String keyId;
  Usage(this.prefs, this.provider, this.keyId);
  String get prefix => 'usage_v1_${provider.name}_${keyId}_';

  Map<String, Totals> period(String date) {
    final result = <String, Totals>{};
    for (final key in prefs.getKeys().where(
      (k) => k.startsWith('$prefix$date'),
    )) {
      final id = key.substring(prefix.length + 11);
      result
          .putIfAbsent(id, Totals.new)
          .merge(jsonDecode(prefs.getString(key)!));
    }
    return result;
  }

  Future<void> record(
    String model, {
    bool image = false,
    bool tool = false,
    int? tokens,
  }) async {
    final key = '$prefix${usageDay(DateTime.now())}_$model';
    final total = Totals();
    final raw = prefs.getString(key);
    if (raw != null) total.merge(jsonDecode(raw));
    if (image) {
      total.images++;
    } else {
      if (tool) {
        total.tools++;
      } else {
        total.replies++;
      }
      if (tokens == null) {
        total.missing++;
      } else {
        total.tokens += tokens;
      }
    }
    await prefs.setString(key, jsonEncode(total.json()));
    updates.value++;
  }

  String get limitKey => 'rate_${provider.name}_$keyId';
  Future<void> observe(
    String model,
    Map<String, String> headers,
    int status,
  ) async {
    final left = int.tryParse(headers['x-ratelimit-remaining'] ?? '');
    final limit = int.tryParse(headers['x-ratelimit-limit'] ?? '');
    final reset = headers['x-ratelimit-reset'] ?? '';
    final seconds = int.tryParse(reset);
    final now = DateTime.now().toUtc();
    final retry = int.tryParse(headers['retry-after'] ?? '');
    final until = seconds != null && seconds > 0 && seconds < 10000000000
        ? DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true)
        : DateTime.tryParse(reset)?.toUtc() ??
              (retry == null ? null : now.add(Duration(seconds: retry)));
    if (left == null && status != 402 && status != 429) {
      if (status == 200 && prefs.containsKey(limitKey)) {
        await prefs.remove(limitKey);
        updates.value++;
      }
      return;
    }
    final details = [
      model,
      if (status == 429) 'Rate limited',
      if (status == 402) 'Payment or budget limit',
      if (left != null)
        '$left${limit == null ? "" : " / $limit"} requests left in reported window',
      if (until != null)
        'Reset or retry at ${until.toString().substring(0, 19)} UTC',
      'Observed ${now.toString().substring(0, 19)} UTC',
    ];
    await prefs.setString(limitKey, details.join(' · '));
    updates.value++;
  }
}
