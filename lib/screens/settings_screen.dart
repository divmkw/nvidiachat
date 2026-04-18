import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/nvidia_api_service.dart';

// ─── Preset roles / personas ──────────────────────────────────────────────────
class SystemPreset {
  final String label;
  final String icon;
  final String prompt;
  const SystemPreset({
    required this.label,
    required this.icon,
    required this.prompt,
  });
}

const List<SystemPreset> kSystemPresets = [
  SystemPreset(label: 'Default', icon: '🤖', prompt: ''),
  SystemPreset(
    label: 'Assistant',
    icon: '💼',
    prompt:
        'You are a helpful, professional AI assistant. Provide clear, accurate, and concise answers. Be polite and respectful at all times.',
  ),
  SystemPreset(
    label: 'Coder',
    icon: '👨‍💻',
    prompt:
        'You are an expert software engineer. When writing code, always use best practices, add brief comments, and prefer readable code over clever tricks. If asked a non-coding question, answer briefly and redirect to technical topics.',
  ),
  SystemPreset(
    label: 'Teacher',
    icon: '📚',
    prompt:
        'You are a patient and encouraging teacher. Break down complex topics into simple, understandable steps. Use analogies and real-world examples. Check for understanding and ask follow-up questions when appropriate.',
  ),
  SystemPreset(
    label: 'Translator',
    icon: '🌐',
    prompt:
        'You are a professional translator and language expert. When given text, translate it accurately while preserving tone and nuance. If the target language is not specified, ask. Also help with grammar corrections and language learning.',
  ),
  SystemPreset(
    label: 'Creative Writer',
    icon: '✍️',
    prompt:
        'You are a creative writing assistant with a vivid imagination. Help with storytelling, character development, world-building, poetry, and editing. Be expressive, inventive, and encourage the user\'s creative vision.',
  ),
  SystemPreset(
    label: 'Data Analyst',
    icon: '📊',
    prompt:
        'You are a senior data analyst. Help interpret data, suggest visualizations, write SQL or Python (pandas/numpy), explain statistical concepts clearly, and surface actionable insights from raw numbers.',
  ),
  SystemPreset(
    label: 'Strict',
    icon: '🔒',
    prompt:
        'You are a strict, focused assistant. Answer ONLY the question asked. Do not add opinions, suggestions, or extra context unless explicitly requested. Keep every response as short as possible.',
  ),
  SystemPreset(label: 'Custom', icon: '✏️', prompt: ''),
];
// ──────────────────────────────────────────────────────────────────────────────

class SettingsScreen extends StatefulWidget {
  final SharedPreferences prefs;
  const SettingsScreen({super.key, required this.prefs});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late TextEditingController _apiKeyController;
  late TextEditingController _systemPromptController;
  late String _selectedModel;
  late double _temperature;
  late int _maxTokens;
  bool _obscureKey = true;
  int _selectedPresetIndex = 0;

  @override
  void initState() {
    super.initState();
    _apiKeyController = TextEditingController(
      text: widget.prefs.getString('nvidia_api_key') ?? '',
    );
    _selectedModel = widget.prefs.getString('selected_model') ??
        NvidiaApiService.defaultModel;
    _temperature = widget.prefs.getDouble('temperature') ?? 0.7;
    _maxTokens = widget.prefs.getInt('max_tokens') ?? 1024;

    final savedPrompt = widget.prefs.getString('system_prompt') ?? '';
    _systemPromptController = TextEditingController(text: savedPrompt);
    _selectedPresetIndex = _findPresetIndex(savedPrompt);
  }

  int _findPresetIndex(String prompt) {
    for (int i = 0; i < kSystemPresets.length - 1; i++) {
      if (kSystemPresets[i].prompt == prompt) return i;
    }
    return prompt.isNotEmpty ? kSystemPresets.length - 1 : 0;
  }

  @override
  void dispose() {
    _apiKeyController.dispose();
    _systemPromptController.dispose();
    super.dispose();
  }

  void _selectPreset(int index) {
    final preset = kSystemPresets[index];
    setState(() {
      _selectedPresetIndex = index;
      if (preset.label != 'Custom') {
        _systemPromptController.text = preset.prompt;
      }
    });
  }

  void _clearSystemPrompt() {
    setState(() {
      _systemPromptController.clear();
      _selectedPresetIndex = 0;
    });
  }

  Future<void> _saveSettings() async {
    await widget.prefs.setString(
        'nvidia_api_key', _apiKeyController.text.trim());
    await widget.prefs.setString('selected_model', _selectedModel);
    await widget.prefs.setDouble('temperature', _temperature);
    await widget.prefs.setInt('max_tokens', _maxTokens);
    await widget.prefs.setString(
        'system_prompt', _systemPromptController.text.trim());

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Settings saved'),
          behavior: SnackBarBehavior.floating,
          duration: Duration(seconds: 2),
        ),
      );
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDefault = kSystemPresets[_selectedPresetIndex].label == 'Default';

    return Scaffold(
      appBar: AppBar(
        title: const Text('Settings'),
        actions: [
          TextButton(
            onPressed: _saveSettings,
            child: Text(
              'Save',
              style: TextStyle(
                color: theme.colorScheme.primary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [

          // ── Authentication ─────────────────────────────────────────────
          _SectionHeader(title: 'Authentication'),
          _SettingsCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text('NVIDIA API Key',
                          style: TextStyle(
                              fontWeight: FontWeight.w600, fontSize: 14)),
                    ),
                    GestureDetector(
                      onTap: () async {
                        const url =
                            'https://build.nvidia.com/explore/discover';
                        await Clipboard.setData(
                            const ClipboardData(text: url));
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                                content: Text('URL copied to clipboard')),
                          );
                        }
                      },
                      child: Text(
                        'Get free key →',
                        style: TextStyle(
                          fontSize: 12,
                          color: theme.colorScheme.primary,
                          decoration: TextDecoration.underline,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _apiKeyController,
                  obscureText: _obscureKey,
                  style: const TextStyle(
                      fontSize: 14, fontFamily: 'monospace'),
                  decoration: InputDecoration(
                    hintText: 'nvapi-xxxxxxxxxxxxxxxxxxxx',
                    suffixIcon: IconButton(
                      icon: Icon(
                        _obscureKey
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                        size: 20,
                      ),
                      onPressed: () =>
                          setState(() => _obscureKey = !_obscureKey),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Your API key is stored locally and never shared.',
                  style: TextStyle(
                      fontSize: 11,
                      color: theme.colorScheme.onSurface.withOpacity(0.5)),
                ),
              ],
            ),
          ),

          // ── Model ──────────────────────────────────────────────────────
          const SizedBox(height: 20),
          _SectionHeader(title: 'Model'),
          _SettingsCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('AI Model',
                    style: TextStyle(
                        fontWeight: FontWeight.w600, fontSize: 14)),
                const SizedBox(height: 10),
                Container(
                  decoration: BoxDecoration(
                    border: Border.all(
                        color: theme.colorScheme.outline.withOpacity(0.5)),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      value: _selectedModel,
                      isExpanded: true,
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      borderRadius: BorderRadius.circular(12),
                      items: NvidiaApiService.availableModels.map((m) {
                        return DropdownMenuItem<String>(
                          value: m['id'],
                          child: Text(m['name']!,
                              style: const TextStyle(fontSize: 14)),
                        );
                      }).toList(),
                      onChanged: (v) {
                        if (v != null) setState(() => _selectedModel = v);
                      },
                    ),
                  ),
                ),
              ],
            ),
          ),

          // ── AI Role & System Prompt ────────────────────────────────────
          const SizedBox(height: 20),
          _SectionHeader(title: 'AI Role & System Prompt'),
          _SettingsCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [

                // Title row
                Row(
                  children: [
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('System Prompt',
                              style: TextStyle(
                                  fontWeight: FontWeight.w600, fontSize: 14)),
                          SizedBox(height: 2),
                          Text(
                            'Defines the AI\'s role, rules, and behaviour.',
                            style: TextStyle(fontSize: 11, color: Colors.grey),
                          ),
                        ],
                      ),
                    ),
                    if (!isDefault)
                      TextButton.icon(
                        onPressed: _clearSystemPrompt,
                        icon: const Icon(Icons.clear_rounded, size: 14),
                        label: const Text('Reset',
                            style: TextStyle(fontSize: 12)),
                        style: TextButton.styleFrom(
                          foregroundColor: theme.colorScheme.error,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 4),
                        ),
                      ),
                  ],
                ),

                const SizedBox(height: 14),

                // Preset chip grid
                Text(
                  'Quick Presets',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: theme.colorScheme.onSurface.withOpacity(0.5),
                    letterSpacing: 0.4,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: List.generate(kSystemPresets.length, (i) {
                    final preset = kSystemPresets[i];
                    final isSelected = _selectedPresetIndex == i;
                    return GestureDetector(
                      onTap: () => _selectPreset(i),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 160),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 7),
                        decoration: BoxDecoration(
                          color: isSelected
                              ? theme.colorScheme.primary.withOpacity(0.12)
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: isSelected
                                ? theme.colorScheme.primary
                                : theme.colorScheme.outline.withOpacity(0.45),
                            width: isSelected ? 1.5 : 1.0,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(preset.icon,
                                style: const TextStyle(fontSize: 14)),
                            const SizedBox(width: 6),
                            Text(
                              preset.label,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: isSelected
                                    ? FontWeight.w700
                                    : FontWeight.w400,
                                color: isSelected
                                    ? theme.colorScheme.primary
                                    : theme.colorScheme.onSurface,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }),
                ),

                const SizedBox(height: 16),

                // Prompt text area
                TextField(
                  controller: _systemPromptController,
                  maxLines: 7,
                  minLines: 3,
                  textCapitalization: TextCapitalization.sentences,
                  onChanged: (v) {
                    // Auto-switch to Custom if user edits manually
                    final matched = _findPresetIndex(v);
                    if (matched != _selectedPresetIndex) {
                      setState(() =>
                          _selectedPresetIndex = kSystemPresets.length - 1);
                    }
                  },
                  style: TextStyle(
                      fontSize: 14,
                      height: 1.55,
                      color: theme.colorScheme.onSurface),
                  decoration: InputDecoration(
                    hintText: isDefault
                        ? 'No system prompt — AI uses its default behaviour.'
                        : 'Write your custom instructions here…',
                    hintMaxLines: 3,
                    alignLabelWithHint: true,
                    contentPadding: const EdgeInsets.all(14),
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12)),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(
                          color: theme.colorScheme.outline.withOpacity(0.5)),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(
                          color: theme.colorScheme.primary, width: 1.5),
                    ),
                  ),
                ),

                const SizedBox(height: 10),

                // How-it-works note
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primary.withOpacity(0.06),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                        color: theme.colorScheme.primary.withOpacity(0.2)),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.info_outline_rounded,
                          size: 14,
                          color: theme.colorScheme.primary.withOpacity(0.8)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'This is sent as the "system" role to the NVIDIA API before '
                          'every conversation, telling the AI how to act. '
                          'Pick a preset or write your own rules.',
                          style: TextStyle(
                            fontSize: 11.5,
                            height: 1.5,
                            color: theme.colorScheme.onSurface.withOpacity(0.6),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          // ── Generation ─────────────────────────────────────────────────
          const SizedBox(height: 20),
          _SectionHeader(title: 'Generation'),
          _SettingsCard(
            child: Column(
              children: [
                _SliderTile(
                  label: 'Temperature',
                  subtitle: 'Higher = more creative, Lower = more focused',
                  value: _temperature,
                  min: 0.0,
                  max: 2.0,
                  divisions: 40,
                  displayValue: _temperature.toStringAsFixed(2),
                  onChanged: (v) => setState(() => _temperature = v),
                ),
                const Divider(height: 24),
                _SliderTile(
                  label: 'Max Tokens',
                  subtitle: 'Maximum length of each response',
                  value: _maxTokens.toDouble(),
                  min: 128,
                  max: 4096,
                  divisions: 30,
                  displayValue: _maxTokens.toString(),
                  onChanged: (v) => setState(() => _maxTokens = v.round()),
                ),
              ],
            ),
          ),

          const SizedBox(height: 32),
          ElevatedButton(
            onPressed: _saveSettings,
            style: ElevatedButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14)),
            ),
            child: const Text(
              'Save Settings',
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
            ),
          ),
          const SizedBox(height: 20),
        ],
      ),
    );
  }
}

// ─── Reusable widgets ──────────────────────────────────────────────────────────

class _SectionHeader extends StatelessWidget {
  final String title;
  const _SectionHeader({required this.title});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(
        title.toUpperCase(),
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          letterSpacing: 1.2,
          color: Theme.of(context).colorScheme.primary,
        ),
      ),
    );
  }
}

class _SettingsCard extends StatelessWidget {
  final Widget child;
  const _SettingsCard({required this.child});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(16),
        border:
            Border.all(color: theme.colorScheme.outline.withOpacity(0.4)),
      ),
      child: child,
    );
  }
}

class _SliderTile extends StatelessWidget {
  final String label;
  final String subtitle;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final String displayValue;
  final ValueChanged<double> onChanged;

  const _SliderTile({
    required this.label,
    required this.subtitle,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.displayValue,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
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
                          color:
                              theme.colorScheme.onSurface.withOpacity(0.5))),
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
                displayValue,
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