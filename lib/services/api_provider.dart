enum ApiProvider {
  inferway(
    'Inferway',
    'INFERWAY_API_KEY',
    'qwen/qwen4-35b-a3b-uncensored',
    'https://api.inferway.ai/v1',
    'https://api.inferway.ai/v1/images/generations',
  ),
  nvidiaNim(
    'NVIDIA NIM',
    'NVIDIA_API_KEY',
    'meta/llama-3.1-8b-instruct',
    'https://integrate.api.nvidia.com/v1',
    'https://ai.api.nvidia.com/v1/genai/stabilityai/stable-diffusion-xl',
  ),
  malibu(
    'Malibu',
    'MALIBU_API_KEY',
    'glm-5.3-flash-uncensored',
    'https://api.malibu.tech/v1',
    null,
  );

  const ApiProvider(
    this.label,
    this.environmentVariable,
    this.defaultModel,
    this._baseUrl,
    this._imageUrl,
  );

  final String label;
  final String environmentVariable;
  final String defaultModel;
  final String _baseUrl;
  final String? _imageUrl;

  static ApiProvider parse(String? value) =>
      values.firstWhere((p) => p.name == value, orElse: () => inferway);

  String get storageKey => environmentVariable.toLowerCase();
  String get modelsUrl => '$_baseUrl/models';
  String get chatUrl => '$_baseUrl/chat/completions';
  String get imageUrl =>
      _imageUrl ??
      (throw UnsupportedError('$label image generation is unavailable.'));
}
