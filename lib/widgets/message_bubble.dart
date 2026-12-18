import 'dart:convert';
import 'package:url_launcher/url_launcher.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
// import 'package:image_gallery_saver/image_gallery_saver.dart';
import 'package:image_gallery_saver_plus/image_gallery_saver_plus.dart';
import '../models/chat_message.dart';

class _SourceLink extends StatelessWidget {
  const _SourceLink(this.number, this.source);
  final int number;
  final String source;

  @override
  Widget build(BuildContext context) {
    final url = Uri.tryParse(source);
    if (url == null ||
        !['https', 'http'].contains(url.scheme) ||
        url.host.isEmpty ||
        url.userInfo.isNotEmpty) {
      return const SizedBox.shrink();
    }
    return Tooltip(
      message: source,
      child: ActionChip(
        avatar: const Icon(Icons.open_in_new, size: 14),
        label: Text('[$number] ${url.host}', overflow: TextOverflow.ellipsis),
        onPressed: () async {
          try {
            if (await launchUrl(url, mode: LaunchMode.externalApplication)) {
              return;
            }
          } catch (_) {}
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: const Text('Could not open source.'),
                action: SnackBarAction(
                  label: 'Copy link',
                  onPressed: () =>
                      Clipboard.setData(ClipboardData(text: source)),
                ),
              ),
            );
          }
        },
      ),
    );
  }
}

class MessageBubble extends StatelessWidget {
  final ChatMessage message;

  /// True while this reply is still being streamed in; shows a trailing
  /// cursor. The text is laid out incrementally by [SelectableText] and each
  /// list item sits behind its own repaint boundary, so a growing reply does
  /// not repaint other bubbles.
  final bool isStreaming;

  const MessageBubble({
    super.key,
    required this.message,
    this.isStreaming = false,
  });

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
        ? theme.colorScheme.error.withValues(alpha: 0.12)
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
        mainAxisAlignment: isUser
            ? MainAxisAlignment.end
            : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (!isUser) ...[_AiAvatar(theme: theme), const SizedBox(width: 8)],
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
                  maxWidth: MediaQuery.sizeOf(context).width * 0.78,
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
                              ? theme.colorScheme.error.withValues(alpha: 0.3)
                              : theme.colorScheme.outline.withValues(
                                  alpha: 0.5,
                                ),
                        ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(
                        alpha: isDark ? 0.2 : 0.06,
                      ),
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
                            message.content.isEmpty ? (isUser ? 17 : 4) : 0,
                          ),
                          bottomRight: Radius.circular(
                            message.content.isEmpty ? (isUser ? 4 : 17) : 0,
                          ),
                        ),
                        child: _Base64Image(
                          base64: message.imageBase64!,
                          errorHeight: 80,
                        ),
                      ),
                    // Text
                    if (message.content.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                        child: SelectableText.rich(
                          TextSpan(
                            text: message.content,
                            children: [
                              if (isStreaming)
                                TextSpan(
                                  text: ' ▍',
                                  style: TextStyle(
                                    color: theme.colorScheme.primary.withValues(
                                      alpha: 0.7,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          style: TextStyle(
                            fontSize: 15,
                            height: 1.5,
                            color: textColor,
                          ),
                        ),
                      )
                    else if (!message.hasImage)
                      const SizedBox(height: 4),
                    if (message.sources.isNotEmpty &&
                        message.content.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                        child: Wrap(
                          spacing: 6,
                          children: [
                            for (final (index, source)
                                in message.sources.indexed)
                              _SourceLink(index + 1, source),
                          ],
                        ),
                      ),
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
              success ? '✅ Image saved to gallery' : '❌ Could not save image',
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
              color: Colors.purple.withValues(alpha: 0.15),
              shape: BoxShape.circle,
              border: Border.all(
                color: Colors.purple.withValues(alpha: 0.4),
                width: 1,
              ),
            ),
            child: const Icon(
              Icons.palette_rounded,
              size: 14,
              color: Colors.purple,
            ),
          ),
          const SizedBox(width: 8),

          Flexible(
            child: Container(
              constraints: BoxConstraints(
                maxWidth: MediaQuery.sizeOf(context).width * 0.82,
              ),
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF1C1C28) : Colors.white,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color: Colors.purple.withValues(alpha: 0.35),
                  width: 1.5,
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.purple.withValues(
                      alpha: isDark ? 0.15 : 0.08,
                    ),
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
                      top: Radius.circular(17),
                    ),
                    child: _Base64Image(
                      base64: widget.message.imageBase64!,
                      errorHeight: 120,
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
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.purple.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(
                              color: Colors.purple.withValues(alpha: 0.3),
                            ),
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
                              color: theme.colorScheme.onSurface.withValues(
                                alpha: 0.55,
                              ),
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

// ── Cached base64 image ───────────────────────────────────────────────────────

/// Decodes [base64] once and reuses the same [MemoryImage] across rebuilds,
/// so frequent parent rebuilds (e.g. while a reply streams in) neither
/// re-decode the data nor make the image flicker.
class _Base64Image extends StatefulWidget {
  final String base64;
  final double errorHeight;

  const _Base64Image({required this.base64, this.errorHeight = 80});

  @override
  State<_Base64Image> createState() => _Base64ImageState();
}

class _Base64ImageState extends State<_Base64Image> {
  ImageProvider? _provider;

  @override
  void initState() {
    super.initState();
    _decode();
  }

  @override
  void didUpdateWidget(_Base64Image oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.base64 != widget.base64) _decode();
  }

  void _decode() {
    try {
      _provider = MemoryImage(base64Decode(widget.base64));
    } catch (_) {
      _provider = null;
    }
  }

  Widget _error() => Container(
    height: widget.errorHeight,
    color: Colors.grey.withValues(alpha: 0.2),
    alignment: Alignment.center,
    child: const Icon(Icons.broken_image_outlined, color: Colors.grey),
  );

  @override
  Widget build(BuildContext context) {
    final provider = _provider;
    if (provider == null) return _error();
    return Image(
      image: provider,
      fit: BoxFit.cover,
      width: double.infinity,
      gaplessPlayback: true,
      errorBuilder: (_, _, _) => _error(),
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
        ? Colors.green.withValues(alpha: 0.12)
        : theme.colorScheme.outline.withValues(alpha: 0.08);

    final Color borderColor = isSuccess
        ? Colors.green.withValues(alpha: 0.4)
        : theme.colorScheme.outline.withValues(alpha: 0.3);

    final Color iconColor = isSuccess
        ? Colors.green
        : theme.colorScheme.onSurface.withValues(alpha: 0.6);

    return GestureDetector(
      onTap: isLoading ? null : onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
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
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
                ),
              )
            else if (icon != null)
              Icon(icon, size: 12, color: iconColor),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: isSuccess ? FontWeight.w600 : FontWeight.normal,
                color: isSuccess
                    ? Colors.green
                    : theme.colorScheme.onSurface.withValues(alpha: 0.6),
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
        color: theme.colorScheme.primary.withValues(alpha: 0.15),
        shape: BoxShape.circle,
        border: Border.all(
          color: theme.colorScheme.primary.withValues(alpha: 0.3),
          width: 1,
        ),
      ),
      child: Icon(
        Icons.auto_awesome_rounded,
        size: 14,
        color: theme.colorScheme.primary,
      ),
    );
  }
}
