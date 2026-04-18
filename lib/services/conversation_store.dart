import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/conversation.dart';
import '../models/chat_message.dart';
import 'nvidia_api_service.dart';

class ConversationStore extends ChangeNotifier {
  static const _storageKey = 'conversations_v2';

  final SharedPreferences prefs;
  List<Conversation> _conversations = [];
  String? _activeId;

  ConversationStore(this.prefs) {
    _load();
  }

  List<Conversation> get conversations => List.unmodifiable(_conversations);

  Conversation? get active => _activeId == null
      ? null
      : _conversations.firstWhere(
          (c) => c.id == _activeId,
          orElse: () =>
              _conversations.isEmpty ? Conversation.create() : _conversations.first,
        );

  String? get activeId => _activeId;

  // ── Persistence ───────────────────────────────────────────────────────────

  void _load() {
    final raw = prefs.getString(_storageKey);
    if (raw != null) {
      try {
        final list = jsonDecode(raw) as List<dynamic>;
        _conversations = list
            .map((e) => Conversation.fromJson(e as Map<String, dynamic>))
            .toList();
        _conversations.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      } catch (_) {
        _conversations = [];
      }
    }

    // Migrate legacy single-chat history (from the old single-conversation version)
    final legacy = prefs.getString('chat_history');
    if (legacy != null && _conversations.isEmpty) {
      try {
        final msgs = (jsonDecode(legacy) as List<dynamic>)
            .map((e) => ChatMessage.fromJson(e as Map<String, dynamic>))
            .toList();
        if (msgs.isNotEmpty) {
          final migrated = Conversation.create();
          migrated.messages.addAll(msgs);
          migrated.updatedAt = msgs.last.timestamp;
          _conversations = [migrated];
          _save();
          prefs.remove('chat_history');
        }
      } catch (_) {}
    }

    if (_conversations.isNotEmpty) _activeId = _conversations.first.id;
  }

  Future<void> _save() async {
    final data = jsonEncode(_conversations.map((c) => c.toJson()).toList());
    await prefs.setString(_storageKey, data);
  }

  // ── Actions ───────────────────────────────────────────────────────────────

  /// Creates a new conversation, inheriting current global defaults from prefs.
  Conversation newConversation() {
    final conv = Conversation.create(
      defaultModel:
          prefs.getString('selected_model') ?? NvidiaApiService.defaultModel,
      defaultSystemPrompt: prefs.getString('system_prompt') ?? '',
      defaultTemperature: prefs.getDouble('temperature') ?? 0.7,
      defaultMaxTokens: prefs.getInt('max_tokens') ?? 1024,
    );
    _conversations.insert(0, conv);
    _activeId = conv.id;
    _save();
    notifyListeners();
    return conv;
  }

  void setActive(String id) {
    _activeId = id;
    notifyListeners();
  }

  Future<void> addMessage(String convId, ChatMessage msg) async {
    final conv = _conversations.firstWhere((c) => c.id == convId);
    conv.messages.add(msg);
    conv.updatedAt = msg.timestamp;
    // Auto-title from first user message (skip image-only messages)
    if (conv.title.isEmpty && msg.role == MessageRole.user && msg.content.isNotEmpty) {
      final t = msg.content.trim();
      conv.title = t.length > 40 ? '${t.substring(0, 40)}…' : t;
    }
    _sortByRecent();
    await _save();
    notifyListeners();
  }

  /// Updates per-conversation AI config (model, system prompt, temperature, maxTokens).
  Future<void> updateConfig(
    String convId, {
    String? model,
    String? systemPrompt,
    double? temperature,
    int? maxTokens,
  }) async {
    final conv = _conversations.firstWhere((c) => c.id == convId);
    if (model != null) conv.model = model;
    if (systemPrompt != null) conv.systemPrompt = systemPrompt;
    if (temperature != null) conv.temperature = temperature;
    if (maxTokens != null) conv.maxTokens = maxTokens;
    await _save();
    notifyListeners();
  }

  Future<void> deleteConversation(String id) async {
    _conversations.removeWhere((c) => c.id == id);
    if (_activeId == id) {
      _activeId =
          _conversations.isNotEmpty ? _conversations.first.id : null;
    }
    await _save();
    notifyListeners();
  }

  Future<void> renameConversation(String id, String newTitle) async {
    final conv = _conversations.firstWhere((c) => c.id == id);
    conv.title = newTitle;
    await _save();
    notifyListeners();
  }

  Future<void> clearMessages(String id) async {
    final conv = _conversations.firstWhere((c) => c.id == id);
    conv.messages.clear();
    conv.title = '';
    await _save();
    notifyListeners();
  }

  void _sortByRecent() {
    _conversations.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
  }
}