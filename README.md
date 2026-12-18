# AI Chat

A Flutter chat client with separate NVIDIA NIM and Inferway providers. Select a provider in Settings or for each conversation; each provider has its own API key, model list, and endpoint.

## Features

- Streaming chat responses from either provider
- Provider-specific model catalogs and API keys
- Inferway context limits loaded from `/v1/models`
- Vision input for models that support images
- NVIDIA SDXL and Inferway image generation
- Multiple conversations, persisted locally
- Markdown rendering, system prompts, and light/dark themes

## API key

Open **Settings → Provider → API keys & usage** or **⋮ → API keys & usage** in a chat. Give each key a nickname. Adding one selects it immediately for future requests to that provider. Tap another nickname to switch. Pending image downloads keep their original key. Restoring a removed key also restores access to that key's recorded usage.

Saved credentials use platform secure storage. An inherited `INFERWAY_API_KEY` or `NVIDIA_API_KEY` is also selectable. Changing keys never automatically retries a failed request.

Daily and monthly UTC totals cover replies and delivered images recorded on this device since tracking began. Token counts come from response usage fields. Missing counts are marked. Prices are list rates, not invoices. See [Inferway pricing](https://inferway.ai/models) and [image allowances](https://inferway.ai/docs/image) for current terms.

The project `.gitignore` excludes `.env` files. Never commit API keys.

## Run

```sh
flutter pub get
flutter run
```

## Streaming smoke test

The smoke test reads `INFERWAY_API_KEY`, fetches the selected Inferway model's `context_length` from `/v1/models`, and caps `max_tokens` to that returned limit.

PowerShell:

```powershell
$env:INFERWAY_API_KEY = [Environment]::GetEnvironmentVariable('INFERWAY_API_KEY', 'User')
python tools/inferway_smoke.py
```

The test streams a short chat completion and prints tokens as they arrive. HTTP failures print the status and response error code, with no more than two retries.
