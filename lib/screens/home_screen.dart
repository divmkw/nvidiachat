import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:intl/intl.dart';
import 'package:image_picker/image_picker.dart';
import '../models/chat_message.dart';
import '../models/conversation.dart';
import '../services/conversation_store.dart';
import '../services/nvidia_api_service.dart';
import '../widgets/message_bubble.dart';
import '../widgets/typing_indicator.dart';
import 'settings_screen.dart' show kSystemPresets;

class HomeScreen extends StatefulWidget {
  final SharedPreferences prefs;
  final VoidCallback onToggleTheme;
  final bool isDarkMode;

  const HomeScreen({
    super.key,
    required this.prefs,
    required this.onToggleTheme,
    required this.isDarkMode,
  });

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  late ConversationStore _store;
  final TextEditingController _textController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey();
  bool _isLoading = false;
  String _apiKey = '';

  // Image attachment state (cleared after each send)
  String? _pendingImageBase64;
  String? _pendingImageMime;

  @override
  void initState() {
    super.initState();
    _store = ConversationStore(widget.prefs);
    _store.addListener(_onStoreChange);
    _apiKey = widget.prefs.getString('nvidia_api_key') ?? '';
    if (_store.conversations.isEmpty) _store.newConversation();
  }

  @override
  void dispose() {
    _store.removeListener(_onStoreChange);
    _store.dispose();
    _textController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _onStoreChange() => setState(() {});

  Conversation? get _active => _store.active;

  // ── Messaging ─────────────────────────────────────────────────────────────

  Future<void> _sendMessage() async {
    final text = _textController.text.trim();
    if ((text.isEmpty && _pendingImageBase64 == null) || _isLoading || _active == null) return;

    _apiKey = widget.prefs.getString('nvidia_api_key') ?? '';
    if (_apiKey.isEmpty) {
      _showApiKeyDialog();
      return;
    }

    final conv = _active!;

    // Route to the correct handler based on model type
    if (NvidiaApiService.modelIsImageGen(conv.model)) {
      await _sendImageGenMessage(text, conv);
    } else {
      await _sendChatMessage(text, conv);
    }
  }

  /// Handles text-to-image generation (Stable Diffusion XL).
  Future<void> _sendImageGenMessage(String prompt, conversation) async {
    final conv = conversation as dynamic;
    final convId = conv.id as String;

    // Add the user prompt message
    final userMsg = ChatMessage(
      id: '${DateTime.now().millisecondsSinceEpoch}_u',
      content: prompt,
      role: MessageRole.user,
      timestamp: DateTime.now(),
    );

    _textController.clear();
    setState(() => _isLoading = true);
    await _store.addMessage(convId, userMsg);
    _scrollToBottom();

    try {
      final service = NvidiaApiService(apiKey: _apiKey, model: conv.model);
      final imageBase64 = await service.generateImage(prompt: prompt);

      // Store the generated image as an assistant message with isGeneratedImage=true
      final imgMsg = ChatMessage(
        id: '${DateTime.now().millisecondsSinceEpoch}_a',
        content: prompt, // Store prompt so bubble can show it
        role: MessageRole.assistant,
        timestamp: DateTime.now(),
        imageBase64: imageBase64,
        imageMimeType: 'image/png',
        isGeneratedImage: true,
      );
      await _store.addMessage(convId, imgMsg);
      _scrollToBottom();
    } catch (e) {
      await _store.addMessage(
        convId,
        ChatMessage(
          id: '${DateTime.now().millisecondsSinceEpoch}_e',
          content: e.toString().replaceFirst('Exception: ', ''),
          role: MessageRole.assistant,
          timestamp: DateTime.now(),
          isError: true,
        ),
      );
    } finally {
      setState(() => _isLoading = false);
    }
  }

  /// Handles standard chat completion (all non-image-gen models).
  Future<void> _sendChatMessage(String text, conversation) async {
    final conv = conversation as dynamic;
    final convId = conv.id as String;

    final userMsg = ChatMessage(
      id: '${DateTime.now().millisecondsSinceEpoch}_u',
      content: text,
      role: MessageRole.user,
      timestamp: DateTime.now(),
      imageBase64: _pendingImageBase64,
      imageMimeType: _pendingImageMime,
    );

    _textController.clear();
    setState(() {
      _isLoading = true;
      _pendingImageBase64 = null;
      _pendingImageMime = null;
    });
    await _store.addMessage(convId, userMsg);
    _scrollToBottom();

    try {
      final service = NvidiaApiService(
        apiKey: _apiKey,
        model: conv.model,
        temperature: conv.temperature,
        maxTokens: conv.maxTokens,
        systemPrompt: conv.systemPrompt,
      );

      final currentConv =
          _store.conversations.firstWhere((c) => c.id == convId);
      final reply = await service.sendMessage(currentConv.messages);

      final aiMsg = ChatMessage(
        id: '${DateTime.now().millisecondsSinceEpoch}_a',
        content: reply,
        role: MessageRole.assistant,
        timestamp: DateTime.now(),
      );
      await _store.addMessage(convId, aiMsg);
      _scrollToBottom();
    } catch (e) {
      await _store.addMessage(
        convId,
        ChatMessage(
          id: '${DateTime.now().millisecondsSinceEpoch}_e',
          content: e.toString().replaceFirst('Exception: ', ''),
          role: MessageRole.assistant,
          timestamp: DateTime.now(),
          isError: true,
        ),
      );
    } finally {
      setState(() => _isLoading = false);
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  // ── Conversation actions ──────────────────────────────────────────────────

  void _newConversation() {
    _store.newConversation();
    _scaffoldKey.currentState?.closeDrawer();
    _textController.clear();
  }

  void _switchConversation(String id) {
    _store.setActive(id);
    _scaffoldKey.currentState?.closeDrawer();
    _textController.clear();
    WidgetsBinding.instance
        .addPostFrameCallback((_) => _scrollToBottom());
  }

  void _deleteConversation(String id) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Chat'),
        content:
            const Text('This conversation will be permanently deleted.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel')),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              _store.deleteConversation(id);
              if (_store.conversations.isEmpty) _store.newConversation();
            },
            child: Text('Delete',
                style: TextStyle(
                    color: Theme.of(context).colorScheme.error)),
          ),
        ],
      ),
    );
  }

  void _renameConversation(Conversation conv) {
    final ctrl = TextEditingController(text: conv.title);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Rename Chat'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Chat name…'),
          onSubmitted: (_) {
            _store.renameConversation(conv.id, ctrl.text.trim());
            Navigator.pop(ctx);
          },
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () {
              _store.renameConversation(conv.id, ctrl.text.trim());
              Navigator.pop(ctx);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  void _clearMessages() {
    if (_active == null) return;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Clear Messages'),
        content: const Text('All messages in this chat will be deleted.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel')),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              _store.clearMessages(_active!.id);
            },
            child: Text('Clear',
                style: TextStyle(
                    color: Theme.of(context).colorScheme.error)),
          ),
        ],
      ),
    );
  }

  void _showApiKeyDialog() {
    final keyCtrl = TextEditingController(text: _apiKey);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('NVIDIA API Key Required'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Enter your NVIDIA NIM API key to start chatting.',
                style: TextStyle(fontSize: 13)),
            const SizedBox(height: 4),
            GestureDetector(
              onTap: () async {
                await Clipboard.setData(const ClipboardData(
                    text: 'https://build.nvidia.com/explore/discover'));
                if (ctx.mounted) {
                  ScaffoldMessenger.of(ctx).showSnackBar(
                      const SnackBar(
                          content: Text('URL copied to clipboard')));
                }
              },
              child: Text('Get free API key → build.nvidia.com',
                  style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(context).colorScheme.primary,
                      decoration: TextDecoration.underline)),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: keyCtrl,
              obscureText: true,
              decoration: const InputDecoration(
                  hintText: 'nvapi-...', labelText: 'API Key'),
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () {
              final key = keyCtrl.text.trim();
              if (key.isNotEmpty) {
                widget.prefs.setString('nvidia_api_key', key);
                setState(() => _apiKey = key);
                Navigator.pop(ctx);
              }
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  // ── Per-conversation config bottom sheet ──────────────────────────────────

  void _showConvConfig(Conversation conv) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _ConvConfigSheet(
        conv: conv,
        onSave: (model, systemPrompt, temperature, maxTokens) async {
          await _store.updateConfig(
            conv.id,
            model: model,
            systemPrompt: systemPrompt,
            temperature: temperature,
            maxTokens: maxTokens,
          );
        },
      ),
    );
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final conv = _active;

    return Scaffold(
      key: _scaffoldKey,
      drawer: _buildDrawer(theme, isDark),
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.menu_rounded),
          tooltip: 'Conversations',
          onPressed: () => _scaffoldKey.currentState?.openDrawer(),
        ),
        title: conv == null
            ? const Text('NVIDIA AI Chat')
            : GestureDetector(
                onTap: () =>
                    conv.messages.isNotEmpty ? _renameConversation(conv) : null,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      conv.displayTitle.isEmpty ? 'New Chat' : conv.displayTitle,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 16),
                    ),
                    // Model badge row
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 1),
                          decoration: BoxDecoration(
                            color: NvidiaApiService.modelIsImageGen(conv.model)
                                ? Colors.purple.withOpacity(0.15)
                                : theme.colorScheme.primary.withOpacity(0.15),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            NvidiaApiService.shortNameFor(conv.model),
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w600,
                              color: NvidiaApiService.modelIsImageGen(conv.model)
                                  ? Colors.purple
                                  : theme.colorScheme.primary,
                            ),
                          ),
                        ),
                        if (NvidiaApiService.modelIsImageGen(conv.model)) ...[
                          const SizedBox(width: 4),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 6, vertical: 1),
                            decoration: BoxDecoration(
                              color: Colors.purple.withOpacity(0.12),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: const Text(
                              '🎨 Image Gen',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w600,
                                color: Colors.purple,
                              ),
                            ),
                          ),
                        ],
                        if (conv.systemPrompt.isNotEmpty &&
                            !NvidiaApiService.modelIsImageGen(conv.model)) ...[
                          const SizedBox(width: 4),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 6, vertical: 1),
                            decoration: BoxDecoration(
                              color: theme.colorScheme.secondary
                                  .withOpacity(0.15),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              '⚙ Role',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w600,
                                color: theme.colorScheme.secondary,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
        actions: [
          // Per-conversation config button
          if (conv != null)
            IconButton(
              tooltip: 'Chat config',
              icon: const Icon(Icons.tune_rounded),
              onPressed: () => _showConvConfig(conv),
            ),
          IconButton(
            tooltip: widget.isDarkMode ? 'Light Mode' : 'Dark Mode',
            icon: Icon(widget.isDarkMode
                ? Icons.light_mode_outlined
                : Icons.dark_mode_outlined),
            onPressed: widget.onToggleTheme,
          ),
          IconButton(
            tooltip: 'App settings',
            icon: const Icon(Icons.settings_outlined),
            onPressed: () async {
              await Navigator.pushNamed(context, '/settings');
              setState(() {
                _apiKey = widget.prefs.getString('nvidia_api_key') ?? '';
              });
            },
          ),
          if (conv != null && conv.messages.isNotEmpty)
            IconButton(
              tooltip: 'Clear messages',
              icon: const Icon(Icons.delete_outline_rounded),
              onPressed: _clearMessages,
            ),
        ],
      ),
      body: Column(
        children: [
          Container(
              height: 1,
              color: theme.colorScheme.outline.withOpacity(0.5)),
          Expanded(
            child: conv == null || conv.messages.isEmpty
                ? _buildEmptyState(theme, conv)
                : ListView.builder(
                    controller: _scrollController,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 12),
                    itemCount:
                        conv.messages.length + (_isLoading ? 1 : 0),
                    itemBuilder: (context, i) {
                      if (i == conv.messages.length) {
                        return const TypingIndicator();
                      }
                      final msg = conv.messages[i];
                      final showTime = i == 0 ||
                          conv.messages[i - 1].timestamp
                                  .difference(msg.timestamp)
                                  .abs()
                                  .inMinutes >
                              5;
                      return Column(children: [
                        if (showTime)
                          Padding(
                            padding:
                                const EdgeInsets.symmetric(vertical: 8),
                            child: Text(
                              DateFormat('h:mm a').format(msg.timestamp),
                              style: TextStyle(
                                  fontSize: 11,
                                  color: isDark
                                      ? Colors.white38
                                      : Colors.black38),
                            ),
                          ),
                        MessageBubble(message: msg),
                      ]);
                    },
                  ),
          ),
          _buildInputArea(theme),
        ],
      ),
    );
  }

  // ── Drawer ────────────────────────────────────────────────────────────────

  Widget _buildDrawer(ThemeData theme, bool isDark) {
    final conversations = _store.conversations;
    final drawerBg =
        isDark ? const Color(0xFF0F0F18) : const Color(0xFFF8F8FC);

    return Drawer(
      backgroundColor: drawerBg,
      child: Column(
        children: [
          SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                  horizontal: 16, vertical: 14),
              child: Row(
                children: [
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color:
                          theme.colorScheme.primary.withOpacity(0.15),
                      shape: BoxShape.circle,
                      border: Border.all(
                          color: theme.colorScheme.primary
                              .withOpacity(0.4)),
                    ),
                    child: Icon(Icons.auto_awesome_rounded,
                        size: 16, color: theme.colorScheme.primary),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text('Conversations',
                        style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 15,
                            color: theme.colorScheme.onSurface)),
                  ),
                  GestureDetector(
                    onTap: _newConversation,
                    child: Container(
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(
                          color: theme.colorScheme.primary,
                          shape: BoxShape.circle),
                      child: const Icon(Icons.add_rounded,
                          size: 18, color: Colors.black),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Divider(
              height: 1,
              color: theme.colorScheme.outline.withOpacity(0.3)),
          Expanded(
            child: conversations.isEmpty
                ? Center(
                    child: Text('No conversations yet',
                        style: TextStyle(
                            color: theme.colorScheme.onSurface
                                .withOpacity(0.4),
                            fontSize: 13)))
                : ListView.builder(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    itemCount: conversations.length,
                    itemBuilder: (ctx, i) {
                      final c = conversations[i];
                      return _ConversationTile(
                        conv: c,
                        isActive: c.id == _store.activeId,
                        onTap: () => _switchConversation(c.id),
                        onRename: () => _renameConversation(c),
                        onDelete: () => _deleteConversation(c.id),
                        onConfig: () {
                          _scaffoldKey.currentState?.closeDrawer();
                          Future.delayed(
                              const Duration(milliseconds: 250),
                              () => _showConvConfig(c));
                        },
                        theme: theme,
                      );
                    },
                  ),
          ),
          Divider(
              height: 1,
              color: theme.colorScheme.outline.withOpacity(0.3)),
          SafeArea(
            top: false,
            child: ListTile(
              leading: Icon(Icons.settings_outlined,
                  size: 20,
                  color: theme.colorScheme.onSurface.withOpacity(0.6)),
              title: Text('App Settings',
                  style: TextStyle(
                      fontSize: 14,
                      color:
                          theme.colorScheme.onSurface.withOpacity(0.7))),
              onTap: () async {
                _scaffoldKey.currentState?.closeDrawer();
                await Navigator.pushNamed(context, '/settings');
                setState(() {
                  _apiKey =
                      widget.prefs.getString('nvidia_api_key') ?? '';
                });
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState(ThemeData theme, Conversation? conv) {
    final isImageGen = conv != null && NvidiaApiService.modelIsImageGen(conv.model);

    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              color: isImageGen
                  ? Colors.purple.withOpacity(0.1)
                  : theme.colorScheme.primary.withOpacity(0.1),
              shape: BoxShape.circle,
              border: Border.all(
                  color: isImageGen
                      ? Colors.purple.withOpacity(0.3)
                      : theme.colorScheme.primary.withOpacity(0.3),
                  width: 1.5),
            ),
            child: Icon(
              isImageGen ? Icons.palette_rounded : Icons.auto_awesome_rounded,
              size: 32,
              color: isImageGen ? Colors.purple : theme.colorScheme.primary,
            ),
          ),
          const SizedBox(height: 20),
          Text(
            isImageGen ? 'Generate an image' : 'Start a conversation',
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          Text(
            isImageGen
                ? 'Powered by Stable Diffusion XL'
                : 'Powered by NVIDIA NIM',
            style: TextStyle(
                fontSize: 13,
                color: theme.colorScheme.onSurface.withOpacity(0.5)),
          ),
          if (conv != null) ...[
            const SizedBox(height: 16),
            GestureDetector(
              onTap: () => _showConvConfig(conv),
              child: Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  border: Border.all(
                      color: isImageGen
                          ? Colors.purple.withOpacity(0.4)
                          : theme.colorScheme.primary.withOpacity(0.4)),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.tune_rounded,
                        size: 14,
                        color: isImageGen
                            ? Colors.purple
                            : theme.colorScheme.primary),
                    const SizedBox(width: 6),
                    Text(
                      NvidiaApiService.shortNameFor(conv.model),
                      style: TextStyle(
                          fontSize: 13,
                          color: isImageGen
                              ? Colors.purple
                              : theme.colorScheme.primary,
                          fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(width: 4),
                    Icon(Icons.arrow_drop_down_rounded,
                        size: 16,
                        color: isImageGen
                            ? Colors.purple
                            : theme.colorScheme.primary),
                  ],
                ),
              ),
            ),
          ],
          if (_apiKey.isEmpty) ...[
            const SizedBox(height: 20),
            OutlinedButton.icon(
              onPressed: _showApiKeyDialog,
              icon: const Icon(Icons.key_rounded, size: 16),
              label: const Text('Add API Key'),
              style: OutlinedButton.styleFrom(
                foregroundColor: theme.colorScheme.primary,
                side: BorderSide(color: theme.colorScheme.primary),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(20)),
              ),
            ),
          ],
        ],
      ),
    );
  }

  // ── Image picking ─────────────────────────────────────────────────────────

  Future<void> _pickImage() async {
    final source = await _showImageSourceDialog();
    if (source == null) return;

    final picker = ImagePicker();
    final picked = await picker.pickImage(
      source: source,
      imageQuality: 85,
      maxWidth: 1280,
      maxHeight: 1280,
    );
    if (picked == null) return;

    final bytes = await picked.readAsBytes();
    final mime = picked.mimeType ??
        (picked.path.toLowerCase().endsWith('.png')
            ? 'image/png'
            : 'image/jpeg');

    setState(() {
      _pendingImageBase64 = base64Encode(bytes);
      _pendingImageMime = mime;
    });
  }

  Future<ImageSource?> _showImageSourceDialog() {
    return showModalBottomSheet<ImageSource>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        final isDark = theme.brightness == Brightness.dark;
        return Container(
          margin: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF1C1C28) : Colors.white,
            borderRadius: BorderRadius.circular(16),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(height: 10),
                Container(
                  width: 36, height: 4,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.outline.withOpacity(0.4),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(height: 4),
                ListTile(
                  leading: Icon(Icons.photo_library_rounded,
                      color: theme.colorScheme.primary),
                  title: const Text('Choose from Gallery'),
                  onTap: () => Navigator.pop(ctx, ImageSource.gallery),
                ),
                ListTile(
                  leading: Icon(Icons.camera_alt_rounded,
                      color: theme.colorScheme.primary),
                  title: const Text('Take a Photo'),
                  onTap: () => Navigator.pop(ctx, ImageSource.camera),
                ),
                const SizedBox(height: 8),
              ],
            ),
          ),
        );
      },
    );
  }

  void _clearPendingImage() => setState(() {
        _pendingImageBase64 = null;
        _pendingImageMime = null;
      });

  // ── Input area ────────────────────────────────────────────────────────────

  Widget _buildInputArea(ThemeData theme) {
    final conv = _active;
    final isImageGen = conv != null && NvidiaApiService.modelIsImageGen(conv.model);
    final supportsVision = conv != null && NvidiaApiService.modelSupportsVision(conv.model);
    final hasPendingImage = _pendingImageBase64 != null;

    // Choose hint text based on model type
    final hintText = isImageGen
        ? 'Describe the image you want to generate…'
        : supportsVision
            ? 'Message or attach an image…'
            : 'Message NVIDIA AI...';

    return Container(
      decoration: BoxDecoration(
        color: theme.appBarTheme.backgroundColor,
        border: Border(
            top: BorderSide(
                color: theme.colorScheme.outline.withOpacity(0.5))),
      ),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // ── Pending image preview strip ─────────────────────────────
          if (hasPendingImage)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  Stack(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: Image.memory(
                          base64Decode(_pendingImageBase64!),
                          width: 64,
                          height: 64,
                          fit: BoxFit.cover,
                        ),
                      ),
                      Positioned(
                        top: 2,
                        right: 2,
                        child: GestureDetector(
                          onTap: _clearPendingImage,
                          child: Container(
                            width: 18,
                            height: 18,
                            decoration: const BoxDecoration(
                              color: Colors.black54,
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(Icons.close_rounded,
                                size: 12, color: Colors.white),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Image attached — add a message or send as-is.',
                      style: TextStyle(
                        fontSize: 12,
                        color: theme.colorScheme.onSurface.withOpacity(0.5),
                      ),
                    ),
                  ),
                ],
              ),
            ),

          // ── Text field + buttons row ────────────────────────────────
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              // Attach image button — only for vision models (not image-gen)
              if (supportsVision && !isImageGen) ...[
                GestureDetector(
                  onTap: _isLoading ? null : _pickImage,
                  child: Container(
                    width: 40,
                    height: 40,
                    margin: const EdgeInsets.only(right: 8, bottom: 3),
                    decoration: BoxDecoration(
                      color: hasPendingImage
                          ? theme.colorScheme.primary.withOpacity(0.15)
                          : theme.colorScheme.outline.withOpacity(0.1),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: hasPendingImage
                            ? theme.colorScheme.primary
                            : theme.colorScheme.outline.withOpacity(0.4),
                        width: hasPendingImage ? 1.5 : 1,
                      ),
                    ),
                    child: Icon(
                      Icons.attach_file_rounded,
                      size: 18,
                      color: hasPendingImage
                          ? theme.colorScheme.primary
                          : theme.colorScheme.onSurface.withOpacity(0.5),
                    ),
                  ),
                ),
              ],

              // Text field
              Expanded(
                child: TextField(
                  controller: _textController,
                  maxLines: 5,
                  minLines: 1,
                  textCapitalization: TextCapitalization.sentences,
                  keyboardType: TextInputType.multiline,
                  textInputAction: TextInputAction.newline,
                  style: TextStyle(
                      fontSize: 15, color: theme.colorScheme.onSurface),
                  decoration: InputDecoration(hintText: hintText),
                  onSubmitted: (_) => _sendMessage(),
                ),
              ),

              const SizedBox(width: 8),

              // Send button
              GestureDetector(
                onTap: _isLoading ? null : _sendMessage,
                child: Container(
                  width: 46,
                  height: 46,
                  decoration: BoxDecoration(
                    color: _isLoading
                        ? theme.colorScheme.primary.withOpacity(0.4)
                        : theme.colorScheme.primary,
                    shape: BoxShape.circle,
                    boxShadow: _isLoading
                        ? null
                        : [
                            BoxShadow(
                              color: theme.colorScheme.primary
                                  .withOpacity(0.35),
                              blurRadius: 12,
                              offset: const Offset(0, 4),
                            ),
                          ],
                  ),
                  child: _isLoading
                      ? Padding(
                          padding: const EdgeInsets.all(12),
                          child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.black.withOpacity(0.5)),
                        )
                      : const Icon(Icons.arrow_upward_rounded,
                          color: Colors.black, size: 22),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Per-conversation config bottom sheet
// ─────────────────────────────────────────────────────────────────────────────

class _ConvConfigSheet extends StatefulWidget {
  final Conversation conv;
  final Future<void> Function(
      String model, String systemPrompt, double temperature, int maxTokens)
      onSave;

  const _ConvConfigSheet({required this.conv, required this.onSave});

  @override
  State<_ConvConfigSheet> createState() => _ConvConfigSheetState();
}

class _ConvConfigSheetState extends State<_ConvConfigSheet> {
  late String _model;
  late TextEditingController _promptCtrl;
  late double _temperature;
  late int _maxTokens;
  int _selectedPreset = -1; // -1 = custom / no match

  @override
  void initState() {
    super.initState();
    _model = widget.conv.model;
    _promptCtrl =
        TextEditingController(text: widget.conv.systemPrompt);
    _temperature = widget.conv.temperature;
    _maxTokens = widget.conv.maxTokens;
    _selectedPreset = _findPreset(widget.conv.systemPrompt);
  }

  @override
  void dispose() {
    _promptCtrl.dispose();
    super.dispose();
  }

  int _findPreset(String prompt) {
    for (int i = 0; i < kSystemPresets.length - 1; i++) {
      if (kSystemPresets[i].prompt == prompt) return i;
    }
    return prompt.isEmpty ? 0 : kSystemPresets.length - 1;
  }

  void _applyPreset(int i) {
    final preset = kSystemPresets[i];
    setState(() {
      _selectedPreset = i;
      if (preset.label != 'Custom') _promptCtrl.text = preset.prompt;
    });
  }

  Future<void> _save() async {
    await widget.onSave(
        _model, _promptCtrl.text.trim(), _temperature, _maxTokens);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final sheetBg =
        isDark ? const Color(0xFF13131A) : Colors.white;

    return Container(
      decoration: BoxDecoration(
        color: sheetBg,
        borderRadius:
            const BorderRadius.vertical(top: Radius.circular(20)),
      ),
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.75,
        minChildSize: 0.4,
        maxChildSize: 0.95,
        builder: (ctx, scrollCtrl) => Column(
          children: [
            // Handle
            Padding(
              padding: const EdgeInsets.only(top: 10, bottom: 4),
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: theme.colorScheme.outline.withOpacity(0.4),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),

            // Header
            Padding(
              padding: const EdgeInsets.symmetric(
                  horizontal: 20, vertical: 12),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Chat Configuration',
                            style: TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w700)),
                        Text(
                          'Settings apply only to this conversation',
                          style: TextStyle(
                              fontSize: 12,
                              color: theme.colorScheme.onSurface
                                  .withOpacity(0.5)),
                        ),
                      ],
                    ),
                  ),
                  ElevatedButton(
                    onPressed: _save,
                    style: ElevatedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 20, vertical: 10),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12)),
                    ),
                    child: const Text('Apply',
                        style: TextStyle(fontWeight: FontWeight.w700)),
                  ),
                ],
              ),
            ),

            Divider(
                height: 1,
                color: theme.colorScheme.outline.withOpacity(0.3)),

            // Scrollable content
            Expanded(
              child: ListView(
                controller: scrollCtrl,
                padding: const EdgeInsets.all(20),
                children: [

                  // ── Model picker ──────────────────────────────────────
                  _SheetSection(
                    label: 'MODEL',
                    child: Column(
                      children: NvidiaApiService.availableModels
                          .map((m) {
                        final isSelected = _model == m['id'];
                        final hasVision = m['supportsVision'] == 'true';
                        return GestureDetector(
                          onTap: () =>
                              setState(() => _model = m['id']!),
                          child: AnimatedContainer(
                            duration:
                                const Duration(milliseconds: 150),
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 14, vertical: 12),
                            decoration: BoxDecoration(
                              color: isSelected
                                  ? theme.colorScheme.primary
                                      .withOpacity(0.12)
                                  : Colors.transparent,
                              borderRadius:
                                  BorderRadius.circular(12),
                              border: Border.all(
                                color: isSelected
                                    ? theme.colorScheme.primary
                                    : theme.colorScheme.outline
                                        .withOpacity(0.35),
                                width: isSelected ? 1.5 : 1,
                              ),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(children: [
                                        Text(
                                          m['name']!,
                                          style: TextStyle(
                                            fontSize: 13,
                                            fontWeight: isSelected
                                                ? FontWeight.w700
                                                : FontWeight.w400,
                                            color: isSelected
                                                ? theme.colorScheme
                                                    .primary
                                                : theme.colorScheme
                                                    .onSurface,
                                          ),
                                        ),
                                        if (hasVision) ...[
                                          const SizedBox(width: 6),
                                          Container(
                                            padding: const EdgeInsets
                                                .symmetric(
                                                horizontal: 6,
                                                vertical: 1),
                                            decoration: BoxDecoration(
                                              color: Colors.purple
                                                  .withOpacity(0.15),
                                              borderRadius:
                                                  BorderRadius
                                                      .circular(4),
                                            ),
                                            child: const Text(
                                              '👁 Vision',
                                              style: TextStyle(
                                                  fontSize: 10,
                                                  color: Colors.purple,
                                                  fontWeight:
                                                      FontWeight.w600),
                                            ),
                                          ),
                                        ],
                                      ]),
                                      Text(
                                        m['id']!,
                                        style: TextStyle(
                                          fontSize: 10,
                                          color: theme
                                              .colorScheme.onSurface
                                              .withOpacity(0.4),
                                          fontFamily: 'monospace',
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                if (isSelected)
                                  Icon(
                                    Icons.check_circle_rounded,
                                    color: theme.colorScheme.primary,
                                    size: 20,
                                  ),
                              ],
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  ),

                  const SizedBox(height: 20),

                  // ── System prompt ─────────────────────────────────────
                  _SheetSection(
                    label: 'ROLE & SYSTEM PROMPT',
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Preset chips
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: List.generate(
                              kSystemPresets.length, (i) {
                            final preset = kSystemPresets[i];
                            final isSel = _selectedPreset == i;
                            return GestureDetector(
                              onTap: () => _applyPreset(i),
                              child: AnimatedContainer(
                                duration:
                                    const Duration(milliseconds: 140),
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 11, vertical: 6),
                                decoration: BoxDecoration(
                                  color: isSel
                                      ? theme.colorScheme.primary
                                          .withOpacity(0.12)
                                      : Colors.transparent,
                                  borderRadius:
                                      BorderRadius.circular(18),
                                  border: Border.all(
                                    color: isSel
                                        ? theme.colorScheme.primary
                                        : theme.colorScheme.outline
                                            .withOpacity(0.4),
                                    width: isSel ? 1.5 : 1,
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(preset.icon,
                                        style: const TextStyle(
                                            fontSize: 13)),
                                    const SizedBox(width: 5),
                                    Text(
                                      preset.label,
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: isSel
                                            ? FontWeight.w700
                                            : FontWeight.w400,
                                        color: isSel
                                            ? theme
                                                .colorScheme.primary
                                            : theme
                                                .colorScheme.onSurface,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          }),
                        ),

                        const SizedBox(height: 14),

                        // Text area
                        TextField(
                          controller: _promptCtrl,
                          maxLines: 5,
                          minLines: 3,
                          textCapitalization:
                              TextCapitalization.sentences,
                          onChanged: (v) {
                            final matched = _findPreset(v);
                            if (matched != _selectedPreset) {
                              setState(() => _selectedPreset =
                                  kSystemPresets.length - 1);
                            }
                          },
                          decoration: InputDecoration(
                            hintText:
                                'Describe how this AI should behave…',
                            hintMaxLines: 2,
                            contentPadding: const EdgeInsets.all(14),
                            border: OutlineInputBorder(
                                borderRadius:
                                    BorderRadius.circular(12)),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide(
                                  color: theme.colorScheme.outline
                                      .withOpacity(0.5)),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide(
                                  color: theme.colorScheme.primary,
                                  width: 1.5),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 20),

                  // ── Generation params ─────────────────────────────────
                  _SheetSection(
                    label: 'GENERATION',
                    child: Column(
                      children: [
                        _SheetSlider(
                          label: 'Temperature',
                          subtitle:
                              'Higher = creative · Lower = focused',
                          value: _temperature,
                          min: 0.0,
                          max: 2.0,
                          divisions: 40,
                          display: _temperature.toStringAsFixed(2),
                          onChanged: (v) =>
                              setState(() => _temperature = v),
                          theme: theme,
                        ),
                        const Divider(height: 24),
                        _SheetSlider(
                          label: 'Max Tokens',
                          subtitle: 'Maximum response length',
                          value: _maxTokens.toDouble(),
                          min: 128,
                          max: 4096,
                          divisions: 30,
                          display: _maxTokens.toString(),
                          onChanged: (v) =>
                              setState(() => _maxTokens = v.round()),
                          theme: theme,
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 32),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─── Reusable sheet widgets ───────────────────────────────────────────────────

class _SheetSection extends StatelessWidget {
  final String label;
  final Widget child;
  const _SheetSection({required this.label, required this.child});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.2,
              color: theme.colorScheme.primary,
            ),
          ),
        ),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: isDark
                ? const Color(0xFF1C1C28)
                : const Color(0xFFF5F5FA),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
                color: theme.colorScheme.outline.withOpacity(0.3)),
          ),
          child: child,
        ),
      ],
    );
  }
}

class _SheetSlider extends StatelessWidget {
  final String label;
  final String subtitle;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final String display;
  final ValueChanged<double> onChanged;
  final ThemeData theme;

  const _SheetSlider({
    required this.label,
    required this.subtitle,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.display,
    required this.onChanged,
    required this.theme,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label,
                      style: const TextStyle(
                          fontWeight: FontWeight.w600, fontSize: 14)),
                  Text(subtitle,
                      style: TextStyle(
                          fontSize: 11,
                          color: theme.colorScheme.onSurface
                              .withOpacity(0.5))),
                ],
              ),
            ),
            Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: theme.colorScheme.primary.withOpacity(0.15),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                display,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: theme.colorScheme.primary,
                  fontFamily: 'monospace',
                ),
              ),
            ),
          ],
        ),
        Slider(
          value: value,
          min: min,
          max: max,
          divisions: divisions,
          onChanged: onChanged,
          activeColor: theme.colorScheme.primary,
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Conversation tile
// ─────────────────────────────────────────────────────────────────────────────

class _ConversationTile extends StatelessWidget {
  final Conversation conv;
  final bool isActive;
  final VoidCallback onTap;
  final VoidCallback onRename;
  final VoidCallback onDelete;
  final VoidCallback onConfig;
  final ThemeData theme;

  const _ConversationTile({
    required this.conv,
    required this.isActive,
    required this.onTap,
    required this.onRename,
    required this.onDelete,
    required this.onConfig,
    required this.theme,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = theme.brightness == Brightness.dark;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      child: Material(
        color: isActive
            ? theme.colorScheme.primary.withOpacity(0.12)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Container(
            padding: const EdgeInsets.symmetric(
                horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: isActive
                  ? Border.all(
                      color: theme.colorScheme.primary.withOpacity(0.3))
                  : null,
            ),
            child: Row(
              children: [
                // Avatar
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: isActive
                        ? theme.colorScheme.primary.withOpacity(0.2)
                        : (isDark
                            ? Colors.white.withOpacity(0.06)
                            : Colors.black.withOpacity(0.05)),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    conv.messages.isEmpty
                        ? Icons.chat_bubble_outline_rounded
                        : Icons.chat_bubble_rounded,
                    size: 14,
                    color: isActive
                        ? theme.colorScheme.primary
                        : theme.colorScheme.onSurface.withOpacity(0.4),
                  ),
                ),
                const SizedBox(width: 10),
                // Title + model badge
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        conv.displayTitle.isEmpty
                            ? 'New Chat'
                            : conv.displayTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: isActive
                              ? FontWeight.w600
                              : FontWeight.w400,
                          color: isActive
                              ? theme.colorScheme.primary
                              : theme.colorScheme.onSurface,
                        ),
                      ),
                      Row(
                        children: [
                          // Model chip
                          Container(
                            margin: const EdgeInsets.only(top: 2),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 5, vertical: 1),
                            decoration: BoxDecoration(
                              color: theme.colorScheme.primary
                                  .withOpacity(0.1),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              NvidiaApiService.shortNameFor(conv.model),
                              style: TextStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.w600,
                                color: theme.colorScheme.primary
                                    .withOpacity(0.8),
                              ),
                            ),
                          ),
                          if (conv.systemPrompt.isNotEmpty) ...[
                            const SizedBox(width: 4),
                            Container(
                              margin: const EdgeInsets.only(top: 2),
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 5, vertical: 1),
                              decoration: BoxDecoration(
                                color: theme.colorScheme.secondary
                                    .withOpacity(0.1),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                '⚙ Role',
                                style: TextStyle(
                                  fontSize: 9,
                                  fontWeight: FontWeight.w600,
                                  color: theme.colorScheme.secondary
                                      .withOpacity(0.8),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
                // Actions menu
                PopupMenuButton<String>(
                  icon: Icon(Icons.more_vert_rounded,
                      size: 16,
                      color:
                          theme.colorScheme.onSurface.withOpacity(0.4)),
                  padding: EdgeInsets.zero,
                  onSelected: (v) {
                    if (v == 'rename') onRename();
                    if (v == 'delete') onDelete();
                    if (v == 'config') onConfig();
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem(
                      value: 'config',
                      child: Row(children: [
                        Icon(Icons.tune_rounded, size: 16),
                        SizedBox(width: 8),
                        Text('Configure'),
                      ]),
                    ),
                    const PopupMenuItem(
                      value: 'rename',
                      child: Row(children: [
                        Icon(Icons.edit_outlined, size: 16),
                        SizedBox(width: 8),
                        Text('Rename'),
                      ]),
                    ),
                    const PopupMenuItem(
                      value: 'delete',
                      child: Row(children: [
                        Icon(Icons.delete_outline_rounded,
                            size: 16, color: Colors.red),
                        SizedBox(width: 8),
                        Text('Delete',
                            style: TextStyle(color: Colors.red)),
                      ]),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}