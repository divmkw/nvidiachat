import 'dart:convert';
import 'package:http/http.dart' as http;
import '../models/chat_message.dart';

class NvidiaApiService {
  static const String _chatUrl =
      'https://integrate.api.nvidia.com/v1/chat/completions';

  // Stable Diffusion XL uses a separate image-generation endpoint
  static const String _imageGenUrl =
      'https://ai.api.nvidia.com/v1/genai/stabilityai/stable-diffusion-xl';

  static const String defaultModel = 'meta/llama-3.1-8b-instruct';

  // Each entry: id, name, shortName
  //   supportsVision : 'true'  → can receive images as input (vision)
  //   isImageGen     : 'true'  → text-to-image generation (different API)
  static const List<Map<String, String>> availableModels = [
    {
      'id': 'meta/llama-3.1-8b-instruct',
      'name': 'Llama 3.1 8B Instruct',
      'shortName': 'Llama 3.1 8B',
    },
    {
      'id': 'meta/llama-3.1-70b-instruct',
      'name': 'Llama 3.1 70B Instruct',
      'shortName': 'Llama 3.1 70B',
    },
    {
      'id': 'meta/llama-3.2-90b-vision-instruct',
      'name': 'Llama 3.2 90B Vision',
      'shortName': 'Llama 3.2 90B',
      'supportsVision': 'true',
    },
    {
      'id': 'mistralai/mistral-7b-instruct-v0.3',
      'name': 'Mistral 7B Instruct',
      'shortName': 'Mistral 7B',
    },
    {
      'id': 'mistralai/mixtral-8x7b-instruct-v0.1',
      'name': 'Mixtral 8x7B',
      'shortName': 'Mixtral 8x7B',
    },
    {
      'id': 'microsoft/phi-3-mini-128k-instruct',
      'name': 'Phi-3 Mini 128K',
      'shortName': 'Phi-3 Mini',
    },
    {
      'id': 'google/gemma-7b',
      'name': 'Gemma 7B',
      'shortName': 'Gemma 7B',
    },
    {
      'id': 'nvidia/nemotron-4-340b-instruct',
      'name': 'Nemotron 4 340B',
      'shortName': 'Nemotron 340B',
    },
    {
      'id': 'stabilityai/stable-diffusion-xl',
      'name': 'Stable Diffusion XL',
      'shortName': 'SDXL',
      'isImageGen': 'true',
    },
  ];

  // ── Static helpers ────────────────────────────────────────────────────────

  static String shortNameFor(String modelId) {
    final entry = availableModels.firstWhere(
      (m) => m['id'] == modelId,
      orElse: () => {'shortName': modelId},
    );
    return entry['shortName'] ?? modelId;
  }

  static String fullNameFor(String modelId) {
    final entry = availableModels.firstWhere(
      (m) => m['id'] == modelId,
      orElse: () => {'name': modelId},
    );
    return entry['name'] ?? modelId;
  }

  /// True if this model accepts images as INPUT (vision/multimodal).
  static bool modelSupportsVision(String modelId) {
    final entry = availableModels.firstWhere(
      (m) => m['id'] == modelId,
      orElse: () => {},
    );
    return entry['supportsVision'] == 'true';
  }

  /// True if this model GENERATES images from a text prompt.
  static bool modelIsImageGen(String modelId) {
    final entry = availableModels.firstWhere(
      (m) => m['id'] == modelId,
      orElse: () => {},
    );
    return entry['isImageGen'] == 'true';
  }

  // ── Instance ──────────────────────────────────────────────────────────────

  final String apiKey;
  final String model;
  final double temperature;
  final int maxTokens;
  final String systemPrompt;

  NvidiaApiService({
    required this.apiKey,
    this.model = defaultModel,
    this.temperature = 0.7,
    this.maxTokens = 1024,
    this.systemPrompt = '',
  });

  // ── Chat completion ───────────────────────────────────────────────────────

  Future<String> sendMessage(List<ChatMessage> messages) async {
    if (apiKey.isEmpty) {
      throw Exception(
          'API key is not set. Please add your NVIDIA API key in Settings.');
    }

    final List<Map<String, dynamic>> apiMessages = [];
    if (systemPrompt.trim().isNotEmpty) {
      apiMessages.add({'role': 'system', 'content': systemPrompt.trim()});
    }
    apiMessages.addAll(
      messages
          .where((m) => m.role != MessageRole.system)
          .map((m) => m.toApiMap()),
    );

    final body = jsonEncode({
      'model': model,
      'messages': apiMessages,
      'temperature': temperature,
      'max_tokens': maxTokens,
      'stream': false,
    });

    final response = await http
        .post(
          Uri.parse(_chatUrl),
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer $apiKey',
          },
          body: body,
        )
        .timeout(const Duration(seconds: 60));

    if (response.statusCode == 200) {
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final choices = data['choices'] as List<dynamic>;
      if (choices.isEmpty) throw Exception('No response from API');
      final message = choices[0]['message'] as Map<String, dynamic>;
      return message['content'] as String;
    } else if (response.statusCode == 401) {
      throw Exception(
          'Invalid API key. Please check your NVIDIA API key in Settings.');
    } else if (response.statusCode == 429) {
      throw Exception(
          'Rate limit exceeded. Please wait a moment and try again.');
    } else {
      String errorMsg = 'API error (${response.statusCode})';
      try {
        final err = jsonDecode(response.body);
        errorMsg = err['message'] ?? err['error']?['message'] ?? errorMsg;
      } catch (_) {}
      throw Exception(errorMsg);
    }
  }

  // ── Image generation (Stable Diffusion XL) ───────────────────────────────

  /// Sends a text prompt to SDXL and returns the generated image as a
  /// base64-encoded string (PNG).
  Future<String> generateImage({
    required String prompt,
    String negativePrompt = '',
    int width = 1024,
    int height = 1024,
    int steps = 25,
    double cfgScale = 7.0,
    int seed = 0,
    int samples = 1,
  }) async {
    if (apiKey.isEmpty) {
      throw Exception(
          'API key is not set. Please add your NVIDIA API key in Settings.');
    }

    final body = jsonEncode({
      'text_prompts': [
        {'text': prompt, 'weight': 1.0},
        if (negativePrompt.isNotEmpty)
          {'text': negativePrompt, 'weight': -1.0},
      ],
      'cfg_scale': cfgScale,
      'sampler': 'K_DPM_2_ANCESTRAL',
      'seed': seed,
      'steps': steps,
      'width': width,
      'height': height,
      'samples': samples,
    });

    final response = await http
        .post(
          Uri.parse(_imageGenUrl),
          headers: {
            'Content-Type': 'application/json',
            'Accept': 'application/json',
            'Authorization': 'Bearer $apiKey',
          },
          body: body,
        )
        .timeout(const Duration(seconds: 120));

    if (response.statusCode == 200) {
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final artifacts = data['artifacts'] as List<dynamic>;
      if (artifacts.isEmpty) throw Exception('No image returned from API');
      // Each artifact has a base64 'base64' field
      final base64Str = artifacts[0]['base64'] as String;
      return base64Str;
    } else if (response.statusCode == 401) {
      throw Exception('Invalid API key.');
    } else if (response.statusCode == 429) {
      throw Exception('Rate limit exceeded. Please wait a moment.');
    } else {
      String errorMsg = 'Image generation error (${response.statusCode})';
      try {
        final err = jsonDecode(response.body);
        errorMsg = err['message'] ?? err['detail'] ?? errorMsg;
      } catch (_) {}
      throw Exception(errorMsg);
    }
  }
}