import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/conversation.dart';
import '../models/chat_message.dart';
import 'api_provider.dart';

class ConversationStore extends ChangeNotifier {
  static const _storageKey = 'conversations_v2';

  final SharedPreferences prefs;
  List<Conversation> _conversations = [];
  String? _activeId;
  Timer? _checkpoint;
  final Map<String, String> _imageJobs = {};
  final _jobKeys = <String, String>{};
  String? jobKey(String id) => _jobKeys[id];
  String? imageJob(String id) => _imageJobs[id];

  Future<void> rememberImageJob(String id, String job, String keyId) async {
    if (_find(id) == null) return;
    _jobKeys[id] = keyId;
    _imageJobs[id] = job;
    await _save();
  }

  Future<void> checkpoint() {
    _checkpoint?.cancel();
    _checkpoint = null;
    // Avoid re-encoding every chat and its base64 images on each tick.
    for (final entry in _streaming.entries) {
      final conv = _find(entry.value);
      if (conv == null || conv.messages.length < 2) continue;
      final reply = conv.messages.last;
      if (reply.id != entry.key || reply.content.isEmpty) continue;
      final prompt = conv.messages[conv.messages.length - 2];
      return prefs
          .setString('reply_${prompt.id}', jsonEncode(reply.toJson()))
          .then<void>((_) {});
    }
    return Future<void>.value();
  }

  void _restorePartial(Conversation conv) {
    final messages = conv.messages;
    if (messages.isEmpty) return;
    final index = messages.lastIndexWhere((m) => m.role == MessageRole.user);
    if (index < 0) return;
    final raw = prefs.getString('reply_${messages[index].id}');
    if (raw == null) return;
    try {
      final saved = ChatMessage.fromJson(
        jsonDecode(raw) as Map<String, dynamic>,
      );
      if (index == messages.length - 1) {
        messages.add(saved);
      } else if (messages.last.id == saved.id &&
          saved.content.length > messages.last.content.length) {
        messages.last = saved;
      }
    } on Object {
      // A bad checkpoint must not hide the saved conversation.
    }
  }

  ConversationStore(this.prefs) {
    _load();
  }

  List<Conversation> get conversations => List.unmodifiable(_conversations);

  Conversation? get active {
    final id = _activeId;
    if (id == null) return null;
    for (final c in _conversations) {
      if (c.id == id) return c;
    }
    return null;
  }

  String? get activeId => _activeId;

  // ── Persistence ───────────────────────────────────────────────────────────

  void _load() {
    final raw = prefs.getString(_storageKey);
    if (raw != null) {
      try {
        final list = jsonDecode(raw) as List<dynamic>;
        final loaded = <Conversation>[];
        for (final e in list) {
          try {
            final conv = Conversation.fromJson(e as Map<String, dynamic>);
            loaded.add(conv);
            final job = e['imageJob'];
            if (job is String &&
                job.isNotEmpty &&
                conv.messages.isNotEmpty &&
                conv.messages.last.role == MessageRole.user &&
                conv.provider == ApiProvider.inferway) {
              _imageJobs[conv.id] = job;
              if (e['jobKey'] is String) _jobKeys[conv.id] = e['jobKey'];
            } else if (e['pendingReply'] == true) {
              _restorePartial(conv);
              conv.messages.add(
                ChatMessage(
                  id: generateUniqueId(),
                  role: MessageRole.assistant,
                  timestamp: DateTime.now(),
                  isError: true,
                  content:
                      'Generation was interrupted. Any partial reply is shown above.',
                ),
              );
            }
          } catch (_) {
            // Skip individual corrupt entries.
          }
        }
        _conversations = loaded;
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
          final migrated = Conversation.create(
            defaultProvider: ApiProvider.nvidiaNim,
          );
          migrated.messages.addAll(msgs);
          migrated.updatedAt = msgs.last.timestamp;
          _conversations = [migrated];
          _save().then((saved) {
            if (saved) unawaited(prefs.remove('chat_history'));
          });
        }
      } catch (_) {}
    }

    final last = prefs.getString('active_chat');
    if (_conversations.isNotEmpty) {
      _activeId = _conversations.any((c) => c.id == last)
          ? last
          : _conversations.first.id;
    }
  }

  Future<void> _saveQueue = Future<void>.value();
  bool _disposed = false;

  /// Serializes saves so writes never overlap; each save snapshots the state
  /// at the time it actually runs.
  Future<bool> _save() {
    final next = _saveQueue
        .then((_) async {
          final data = jsonEncode(_conversations.map(_convToJson).toList());
          return prefs.setString(_storageKey, data);
        })
        .catchError((Object _) => false);
    _saveQueue = next.then<void>((_) {});
    return next;
  }

  /// Like [Conversation.toJson], but never persists an empty streaming
  /// placeholder (an unrelated save may run while a reply is streaming).
  Map<String, dynamic> _convToJson(Conversation c) {
    final json = c.toJson();
    if (_jobKeys.containsKey(c.id)) json['jobKey'] = _jobKeys[c.id];
    if (_imageJobs.containsKey(c.id)) json['imageJob'] = _imageJobs[c.id];
    if (_streaming.containsValue(c.id) || _pending.contains(c.id)) {
      json['pendingReply'] = true;
    }
    if (_streaming.isNotEmpty) {
      json['messages'] = [
        for (final m in c.messages)
          if (!(_streaming.containsKey(m.id) && m.content.isEmpty)) m.toJson(),
      ];
    }
    return json;
  }

  // Throttled notifications (streaming updates).
  static const streamNotifyInterval = Duration(milliseconds: 40);
  final Stopwatch _sinceNotify = Stopwatch()..start();
  Timer? _notifyTimer;

  @override
  void notifyListeners() {
    _notifyTimer?.cancel();
    _notifyTimer = null;
    if (_disposed) return;
    _sinceNotify.reset();
    super.notifyListeners();
  }

  /// Notifies at most once per [streamNotifyInterval]; the latest state is
  /// always delivered by a trailing notification.
  void _notifyThrottled() {
    if (_disposed || _notifyTimer != null) return;
    final elapsed = _sinceNotify.elapsed;
    if (elapsed >= streamNotifyInterval) {
      notifyListeners();
    } else {
      _notifyTimer = Timer(streamNotifyInterval - elapsed, notifyListeners);
    }
  }

  @override
  void dispose() {
    _checkpoint?.cancel();
    _disposed = true;
    _notifyTimer?.cancel();
    _notifyTimer = null;
    super.dispose();
  }

  // ── Actions ───────────────────────────────────────────────────────────────

  /// Creates a new conversation, inheriting current global defaults from prefs.
  Conversation newConversation() {
    final provider = ApiProvider.parse(prefs.getString('api_provider'));
    final conv = Conversation.create(
      defaultProvider: provider,
      defaultModel:
          prefs.getString('${provider.name}_selected_model') ??
          provider.defaultModel,
      defaultSystemPrompt: prefs.getString('system_prompt') ?? '',
      defaultTemperature: prefs.getDouble('temperature') ?? 0.7,
      defaultMaxTokens: prefs.getInt('max_tokens') ?? 1024,
    );
    _conversations.insert(0, conv);
    _activeId = conv.id;
    unawaited(prefs.setString('active_chat', conv.id));
    _save();
    notifyListeners();
    return conv;
  }

  void setActive(String id) {
    _activeId = id;
    unawaited(prefs.setString('active_chat', id));
    notifyListeners();
  }

  final Set<String> _pending = {};

  Future<void> addMessage(
    String convId,
    ChatMessage msg, {
    bool awaitingReply = false,
  }) async {
    final conv = _conversations.firstWhere((c) => c.id == convId);
    if (awaitingReply) _pending.add(convId);
    if (msg.role == MessageRole.assistant) {
      _pending.remove(convId);
      _jobKeys.remove(convId);
      _imageJobs.remove(convId);
    }
    conv.messages.add(msg);
    conv.updatedAt = msg.timestamp;
    // Auto-title from first user message (skip image-only messages)
    if (conv.title.isEmpty &&
        msg.role == MessageRole.user &&
        msg.content.isNotEmpty) {
      final t = msg.content.trim();
      conv.title = t.length > 40 ? '${t.substring(0, 40)}…' : t;
    }
    _sortByRecent();
    await _save();
    notifyListeners();
  }

  // ── Streaming replies ─────────────────────────────────────────────────────

  /// Streaming message id → conversation id.
  final Map<String, String> _streaming = {};

  /// True while [messageId] is an in-progress streaming reply that still
  /// exists (false once finished, or if its conversation was cleared/deleted).
  bool isStreaming(String messageId) => _streaming.containsKey(messageId);

  Conversation? _find(String convId) {
    for (final c in _conversations) {
      if (c.id == convId) return c;
    }
    return null;
  }

  /// Appends an empty assistant placeholder that [updateStreamingMessage]
  /// fills in. Partial replies are checkpointed during generation.
  ChatMessage startStreamingMessage(String convId) {
    final conv = _conversations.firstWhere((c) => c.id == convId);
    final msg = ChatMessage(
      id: generateUniqueId(),
      content: '',
      role: MessageRole.assistant,
      timestamp: DateTime.now(),
    );
    conv.messages.add(msg);
    conv.updatedAt = msg.timestamp;
    _streaming[msg.id] = convId;
    _sortByRecent();
    notifyListeners();
    return msg;
  }

  /// Replaces the streaming message's text in memory. Listeners are notified
  /// at most every [streamNotifyInterval].
  void updateStreamingMessage(
    String messageId,
    String content, {
    List<String>? sources,
  }) {
    final convId = _streaming[messageId];
    if (convId == null) return;
    final conv = _find(convId);
    final i = conv?.messages.lastIndexWhere((m) => m.id == messageId) ?? -1;
    if (conv == null || i < 0) {
      _streaming.remove(messageId);
      return;
    }
    if (sources == null && conv.messages[i].content == content) return;
    conv.messages[i] = conv.messages[i].copyWith(
      content: content,
      sources: sources,
    );
    _checkpoint ??= Timer(const Duration(seconds: 1), checkpoint);
    _notifyThrottled();
  }

  /// Ends a streaming reply and persists it once.
  ///
  /// * Text received → kept (also on cancel or error). If [error] is given
  ///   an error message is appended after the partial reply.
  /// * No text → the placeholder is removed; if [error] is given it is
  ///   replaced by an error message.
  Future<void> finishStreamingMessage(String messageId, {String? error}) async {
    final convId = _streaming.remove(messageId);
    if (convId == null) return;
    _pending.remove(convId);
    _checkpoint?.cancel();
    _checkpoint = null;
    final conv = _find(convId);
    final i = conv?.messages.lastIndexWhere((m) => m.id == messageId) ?? -1;
    if (conv == null || i < 0) return;

    final hasText = conv.messages[i].content.trim().isNotEmpty;
    final promptId = i > 0 ? conv.messages[i - 1].id : null;
    if (!hasText) conv.messages.removeAt(i);
    if (error != null) {
      final errMsg = ChatMessage(
        id: generateUniqueId(),
        content: hasText ? 'Response interrupted: $error' : error,
        role: MessageRole.assistant,
        timestamp: DateTime.now(),
        isError: true,
      );
      conv.messages.insert(hasText ? i + 1 : i, errMsg);
    }
    conv.updatedAt = DateTime.now();
    _sortByRecent();
    final saved = _save();
    notifyListeners();
    if (await saved && promptId != null) await prefs.remove('reply_$promptId');
  }

  void _dropStreamingFor(String convId) {
    _pending.remove(convId);
    _jobKeys.remove(convId);
    _imageJobs.remove(convId);
    _streaming.removeWhere((_, c) => c == convId);
  }

  /// Updates per-conversation AI config (model, system prompt, temperature, maxTokens).
  Future<void> updateConfig(
    String convId, {
    String? model,
    ApiProvider? provider,
    String? systemPrompt,
    double? temperature,
    int? maxTokens,
    bool? webSearch,
    bool? alwaysSearch,
  }) async {
    final conv = _conversations.firstWhere((c) => c.id == convId);
    if (model != null) conv.model = model;
    if (provider != null) conv.provider = provider;
    if (systemPrompt != null) conv.systemPrompt = systemPrompt;
    if (temperature != null) conv.temperature = temperature;
    if (alwaysSearch != null) conv.alwaysSearch = alwaysSearch;
    if (webSearch != null) conv.webSearch = webSearch;
    if (maxTokens != null) conv.maxTokens = maxTokens;
    await _save();
    notifyListeners();
  }

  Future<void> deleteConversation(String id) async {
    _forgetPartial(id);
    _conversations.removeWhere((c) => c.id == id);
    _dropStreamingFor(id);
    if (_activeId == id) {
      _activeId = _conversations.isNotEmpty ? _conversations.first.id : null;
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
    _forgetPartial(id);
    final conv = _conversations.firstWhere((c) => c.id == id);
    conv.messages.clear();
    _dropStreamingFor(id);
    conv.title = '';
    await _save();
    notifyListeners();
  }

  void _forgetPartial(String id) {
    final conv = _find(id);
    if (conv == null) return;
    for (final msg in conv.messages) {
      if (msg.role == MessageRole.user &&
          prefs.containsKey('reply_${msg.id}')) {
        unawaited(prefs.remove('reply_${msg.id}'));
      }
    }
  }

  void _sortByRecent() {
    _conversations.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
  }
}
