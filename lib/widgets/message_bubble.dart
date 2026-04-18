import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
// import 'package:image_gallery_saver/image_gallery_saver.dart';
import 'package:image_gallery_saver_plus/image_gallery_saver_plus.dart';
import '../models/chat_message.dart';

class MessageBubble extends StatelessWidget {
  final ChatMessage message;
  const MessageBubble({super.key, required this.message});

  @override
  Widget build(BuildContext context) {
    // AI-generated images get their own full-width card renderer
    if (message.isGeneratedImage) {
      return _GeneratedImageBubble(message: message);
    }

    final theme = Theme.of(context);
    final isUser = message.role == MessageRole.user;
    final isDark = theme.brightness == Brightness.dark;

    final bubbleColor = isUser
        ? theme.colorScheme.primary
        : message.isError
            ? theme.colorScheme.error.withOpacity(0.12)
            : isDark
                ? const Color(0xFF1C1C28)
                : Colors.white;

    final textColor = isUser
        ? Colors.black
        : message.isError
            ? theme.colorScheme.error
            : theme.colorScheme.onSurface;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment:
            isUser ? MainAxisAlignment.end : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (!isUser) ...[
            _AiAvatar(theme: theme),
            const SizedBox(width: 8),
          ],
          Flexible(
            child: GestureDetector(
              onLongPress: () {
                Clipboard.setData(ClipboardData(text: message.content));
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Message copied'),
                    behavior: SnackBarBehavior.floating,
                    duration: Duration(seconds: 1),
                  ),
                );
              },
              child: Container(
                constraints: BoxConstraints(
                  maxWidth: MediaQuery.of(context).size.width * 0.78,
                ),
                decoration: BoxDecoration(
                  color: bubbleColor,
                  borderRadius: BorderRadius.only(
                    topLeft: const Radius.circular(18),
                    topRight: const Radius.circular(18),
                    bottomLeft: Radius.circular(isUser ? 18 : 4),
                    bottomRight: Radius.circular(isUser ? 4 : 18),
                  ),
                  border: isUser
                      ? null
                      : Border.all(
                          color: message.isError
                              ? theme.colorScheme.error.withOpacity(0.3)
                              : theme.colorScheme.outline.withOpacity(0.5),
                        ),
                  boxShadow: [
                    BoxShadow(
                      color:
                          Colors.black.withOpacity(isDark ? 0.2 : 0.06),
                      blurRadius: 8,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // User-attached input image (vision)
                    if (message.hasImage)
                      ClipRRect(
                        borderRadius: BorderRadius.only(
                          topLeft: const Radius.circular(17),
                          topRight: const Radius.circular(17),
                          bottomLeft: Radius.circular(
                              message.content.isEmpty
                                  ? (isUser ? 17 : 4)
                                  : 0),
                          bottomRight: Radius.circular(
                              message.content.isEmpty
                                  ? (isUser ? 4 : 17)
                                  : 0),
                        ),
                        child: Image.memory(
                          base64Decode(message.imageBase64!),
                          fit: BoxFit.cover,
                          width: double.infinity,
                          errorBuilder: (_, __, ___) => Container(
                            height: 80,
                            color: Colors.grey.withOpacity(0.2),
                            alignment: Alignment.center,
                            child: const Icon(Icons.broken_image_outlined,
                                color: Colors.grey),
                          ),
                        ),
                      ),
                    // Text
                    if (message.content.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 12),
                        child: SelectableText(
                          message.content,
                          style: TextStyle(
                              fontSize: 15,
                              height: 1.5,
                              color: textColor),
                        ),
                      )
                    else if (!message.hasImage)
                      const SizedBox(height: 4),
                  ],
                ),
              ),
            ),
          ),
          if (isUser) const SizedBox(width: 8),
        ],
      ),
    );
  }
}

// ── AI-generated image bubble ─────────────────────────────────────────────────

class _GeneratedImageBubble extends StatefulWidget {
  final ChatMessage message;
  const _GeneratedImageBubble({required this.message});

  @override
  State<_GeneratedImageBubble> createState() => _GeneratedImageBubbleState();
}

class _GeneratedImageBubbleState extends State<_GeneratedImageBubble> {
  bool _saving = false;
  bool _saved = false;

  Uint8List get _bytes => base64Decode(widget.message.imageBase64!);

  void _copyPrompt() {
    Clipboard.setData(ClipboardData(text: widget.message.content));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Prompt copied'),
        behavior: SnackBarBehavior.floating,
        duration: Duration(seconds: 1),
      ),
    );
  }

  Future<void> _saveImage() async {
    if (_saving || _saved) return;
    setState(() => _saving = true);

    try {
      // Build a timestamped filename
      final ts = DateTime.now().millisecondsSinceEpoch;
      final fileName = 'sdxl_$ts';

      final result = await ImageGallerySaverPlus.saveImage(
        _bytes,
        quality: 100,
        name: fileName,
      );

      // result is a Map — success when 'isSuccess' is true OR 'filePath' is non-null
      final success = (result is Map)
          ? (result['isSuccess'] == true || result['filePath'] != null)
          : result != null;

      if (mounted) {
        setState(() {
          _saving = false;
          _saved = success;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              success
                  ? '✅ Image saved to gallery'
                  : '❌ Could not save image',
            ),
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 2),
          ),
        );
        // Reset the saved tick after 3 seconds so user can save again
        if (success) {
          Future.delayed(const Duration(seconds: 3), () {
            if (mounted) setState(() => _saved = false);
          });
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('❌ Save failed: ${e.toString()}'),
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 3),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          // Palette avatar
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: Colors.purple.withOpacity(0.15),
              shape: BoxShape.circle,
              border: Border.all(
                  color: Colors.purple.withOpacity(0.4), width: 1),
            ),
            child: const Icon(Icons.palette_rounded,
                size: 14, color: Colors.purple),
          ),
          const SizedBox(width: 8),

          Flexible(
            child: Container(
              constraints: BoxConstraints(
                maxWidth: MediaQuery.of(context).size.width * 0.82,
              ),
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF1C1C28) : Colors.white,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                    color: Colors.purple.withOpacity(0.35), width: 1.5),
                boxShadow: [
                  BoxShadow(
                    color:
                        Colors.purple.withOpacity(isDark ? 0.15 : 0.08),
                    blurRadius: 16,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // ── Generated image ─────────────────────────────────
                  ClipRRect(
                    borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(17)),
                    child: Image.memory(
                      _bytes,
                      fit: BoxFit.cover,
                      width: double.infinity,
                      errorBuilder: (_, __, ___) => Container(
                        height: 120,
                        color: Colors.grey.withOpacity(0.2),
                        alignment: Alignment.center,
                        child: const Icon(Icons.broken_image_outlined,
                            color: Colors.grey),
                      ),
                    ),
                  ),

                  // ── Footer ──────────────────────────────────────────
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 10, 10, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Model badge
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            color: Colors.purple.withOpacity(0.12),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(
                                color: Colors.purple.withOpacity(0.3)),
                          ),
                          child: const Text(
                            '🎨  Stable Diffusion XL',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: Colors.purple,
                            ),
                          ),
                        ),

                        // Prompt
                        if (widget.message.content.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Text(
                            widget.message.content,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              height: 1.4,
                              color: theme.colorScheme.onSurface
                                  .withOpacity(0.55),
                            ),
                          ),
                        ],

                        const SizedBox(height: 8),

                        // ── Action chips ────────────────────────────
                        Row(
                          children: [
                            // Download / Save button
                            _ActionChip(
                              icon: _saving
                                  ? null // spinner shown instead
                                  : (_saved
                                      ? Icons.check_rounded
                                      : Icons.download_rounded),
                              label: _saving
                                  ? 'Saving…'
                                  : (_saved ? 'Saved!' : 'Save to gallery'),
                              isLoading: _saving,
                              isSuccess: _saved,
                              onTap: _saveImage,
                            ),

                            const SizedBox(width: 8),

                            // Copy prompt
                            _ActionChip(
                              icon: Icons.copy_rounded,
                              label: 'Copy prompt',
                              onTap: _copyPrompt,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ── Reusable action chip ──────────────────────────────────────────────────────

class _ActionChip extends StatelessWidget {
  final IconData? icon;
  final String label;
  final VoidCallback onTap;
  final bool isLoading;
  final bool isSuccess;

  const _ActionChip({
    required this.icon,
    required this.label,
    required this.onTap,
    this.isLoading = false,
    this.isSuccess = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    final Color chipColor = isSuccess
        ? Colors.green.withOpacity(0.12)
        : theme.colorScheme.outline.withOpacity(0.08);

    final Color borderColor = isSuccess
        ? Colors.green.withOpacity(0.4)
        : theme.colorScheme.outline.withOpacity(0.3);

    final Color iconColor = isSuccess
        ? Colors.green
        : theme.colorScheme.onSurface.withOpacity(0.6);

    return GestureDetector(
      onTap: isLoading ? null : onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding:
            const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: chipColor,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: borderColor),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isLoading)
              SizedBox(
                width: 11,
                height: 11,
                child: CircularProgressIndicator(
                  strokeWidth: 1.5,
                  color: theme.colorScheme.onSurface.withOpacity(0.5),
                ),
              )
            else if (icon != null)
              Icon(icon, size: 12, color: iconColor),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight:
                    isSuccess ? FontWeight.w600 : FontWeight.normal,
                color: isSuccess
                    ? Colors.green
                    : theme.colorScheme.onSurface.withOpacity(0.6),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── AI chat avatar ────────────────────────────────────────────────────────────

class _AiAvatar extends StatelessWidget {
  final ThemeData theme;
  const _AiAvatar({required this.theme});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 30,
      height: 30,
      decoration: BoxDecoration(
        color: theme.colorScheme.primary.withOpacity(0.15),
        shape: BoxShape.circle,
        border: Border.all(
            color: theme.colorScheme.primary.withOpacity(0.3), width: 1),
      ),
      child: Icon(Icons.auto_awesome_rounded,
          size: 14, color: theme.colorScheme.primary),
    );
  }
}