# NVIDIA AI Chat — Flutter App

A clean, beautiful Flutter chat app powered by NVIDIA NIM (NVIDIA Inference Microservices) API.

---

## ✨ Features

- 💬 Real-time chat with NVIDIA-hosted AI models
- 🤖 Multiple models supported (Llama 3.1, Mistral, Mixtral, Phi-3, Gemma, Nemotron)
- 🌙 Dark / Light theme toggle
- ⚙️ Configurable temperature and max tokens
- 💾 Chat history persisted locally
- 📋 Long-press to copy any message
- ⌨️ Animated typing indicator

---

## 🚀 Quick Start

### 1. Get a Free NVIDIA API Key

1. Go to → **https://build.nvidia.com/explore/discover**
2. Sign in / create a free account
3. Click **"Get API Key"** on any model page
4. Copy your key (starts with `nvapi-`)

### 2. Run the App

```bash
# Install dependencies
flutter pub get

# Run on device or emulator
flutter run
```

### 3. Add Your API Key

- Open the app → tap the **⚙️** icon (top right)
- Paste your `nvapi-...` key
- Tap **Save**
- Start chatting!

---

## 📁 Project Structure

```
lib/
├── main.dart                   # App entry point & theme switcher
├── theme/
│   └── app_theme.dart          # Dark & light theme definitions
├── models/
│   └── chat_message.dart       # ChatMessage model
├── services/
│   └── nvidia_api_service.dart # NVIDIA NIM API integration
├── screens/
│   ├── chat_screen.dart        # Main chat UI
│   └── settings_screen.dart    # API key + model settings
└── widgets/
    ├── message_bubble.dart     # Chat bubble widget
    └── typing_indicator.dart   # Animated dots indicator
```

---

## 🤖 Supported Models

| Model | ID |
|---|---|
| Llama 3.1 8B Instruct | `meta/llama-3.1-8b-instruct` |
| Llama 3.1 70B Instruct | `meta/llama-3.1-70b-instruct` |
| Mistral 7B Instruct | `mistralai/mistral-7b-instruct-v0.3` |
| Mixtral 8x7B | `mistralai/mixtral-8x7b-instruct-v0.1` |
| Phi-3 Mini 128K | `microsoft/phi-3-mini-128k-instruct` |
| Gemma 7B | `google/gemma-7b` |
| Nemotron 4 340B | `nvidia/nemotron-4-340b-instruct` |

---

## 🔧 Requirements

- Flutter SDK 3.10+
- Dart SDK 3.0+
- Android 5.0+ / iOS 12+
- NVIDIA NIM API key (free tier available)

---

## 📦 Dependencies

```yaml
http: ^1.2.0              # HTTP requests to NVIDIA API
shared_preferences: ^2.2.2 # Persist API key & chat history
flutter_markdown: ^0.6.18  # Render markdown in responses
intl: ^0.19.0             # Timestamp formatting
```