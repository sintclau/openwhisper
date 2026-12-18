<div align="center">
  <br/>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/openwhisper_logo_darkmode.svg">
    <source media="(prefers-color-scheme: light)" srcset="assets/openwhisper_logo_lightmode.svg">
    <img alt="OpenWhisper logo" src="assets/openwhisper_logo_lightmode.svg" width="450">
  </picture>
  <h1>OpenWhisper</h1>
  <p><b><i>Local speech-to-text for macOS. No cloud, no license.</i></b></p>
  <p>
    Dictate anywhere, transcribe meetings and files, and let it learn who is speaking. <br/>
    Native SwiftUI app with Whisper, speaker diarization and a local LLM, all on Apple Silicon.
  </p>
  <br/>
  <p>
    <img src="https://img.shields.io/badge/language-Swift-F05138?logo=swift&logoColor=white"/>
    <img src="https://img.shields.io/badge/platform-macOS%2026%2B-000000?logo=apple&logoColor=white"/>
    <img src="https://img.shields.io/badge/STT-Whisper%20%2F%20Parakeet-412991?logo=openai&logoColor=white"/>
    <img src="https://img.shields.io/badge/LLM-MLX%20local-FFB000"/>
    <img src="https://img.shields.io/badge/runs-100%25%20offline-34C759"/>
    <img src="https://img.shields.io/badge/license-MIT-blue"/>
  </p>
</div>

# Features 🚀

| Feature | Description |
| :--- | :--- |
| 🎙 System-wide dictation | Push-to-talk (**Right Option**) or toggle (**⌃⌥Space**) in any app, with a live preview and automatic paste |
| ✨ Local LLM cleanup | Removes filler words, fixes punctuation and spells names right with Qwen 2.5 on MLX; per-app prompt styles (e.g. prompts for Claude) |
| 📂 File transcription | Audio and video files, including ogg/opus/webm, plus batch import and watched folders |
| 🔗 URL and YouTube import | Paste a link and it is downloaded with `yt-dlp` and transcribed |
| 🗣 Speaker diarization | Splits a recording by speaker with pyannote + WeSpeaker on Core ML |
| 🧠 Voice recognition | Name a speaker on a few paragraphs and OpenWhisper recognizes that voice in future transcripts |
| 🎧 App and system audio | Records any app or the whole system with ScreenCaptureKit; meeting mode mixes microphone and system audio |
| 💬 Live captions | Floating, always-on-top captions (**⌃⌥C**), saved as a transcript when you stop |
| 🔦 Word highlighting | The spoken word is highlighted while the audio plays |
| 🤖 Local AI | Summaries, chat with a transcript, custom prompts and translation |
| ✏️ Editing | Text editor, segment table with split/merge, favorites, search, find & replace and ignored segments |
| 📤 Export | TXT, Markdown, SRT, VTT, HTML, PDF, DOCX and JSON (with word timings), plus text or audio per speaker |
| 🌍 100 languages | Mixed Romanian + English handled per speaker turn, with language forcing against hallucinations |
| 📊 Resource monitor | Shows which models are loaded and the app's CPU, RAM and GPU use |
| ⌨️ Command line | `openwhisper transcribe meeting.m4a --format srt` |
| 🪟 Native UI | SwiftUI with Liquid Glass, a menu bar extra and a Dock app |

# Stack 🧩

| Role | Component |
| :--- | :--- |
| Speech-to-text | [WhisperKit](https://github.com/argmaxinc/WhisperKit) (Core ML), `large-v3-turbo` by default, or Parakeet TDT 0.6B v3 |
| Diarization and voice prints | [FluidAudio](https://github.com/FluidInference/FluidAudio) (pyannote + WeSpeaker on Core ML) |
| Text cleanup and AI | `mlx_lm.server` with `mlx-community/Qwen2.5-7B-Instruct-4bit` (Ollama also supported) |
| Capture | AVAudioEngine, ScreenCaptureKit |

# Getting started 🛠

Requires an Apple Silicon Mac with **macOS 26** or later and the Xcode command line tools.

```bash
brew install mlx-lm yt-dlp ffmpeg   # LLM server, URL import, extra audio formats
scripts/build-app.sh --install      # builds OpenWhisper.app and copies it to /Applications
```

The models are downloaded the first time they are needed: about 1.6 GB for Whisper, about 4 GB for Qwen and a few tens of MB for diarization.

**Permissions**

| Permission | Needed for |
| :--- | :--- |
| Microphone | Dictation, voice recordings, meetings |
| Accessibility | Automatic paste and the Right Option hotkey |
| Screen & System Audio Recording | App audio, meetings, live captions from system audio |

The build script signs with your Apple Development certificate when one is installed, so permissions survive rebuilds. Without one it signs ad hoc, and macOS asks for the permissions again after every rebuild.

# Command line ⌨️

Install the command from **Settings › General**, then:

```bash
openwhisper transcribe meeting.m4a --format srt --output ~/Desktop
openwhisper dictate-file voice.wav
openwhisper models
openwhisper --help
```

# Data 💾

Everything stays in `~/Library/Application Support/OpenWhisper/`: models, `speakers.json` (voice prints), `transcripts/`, `dictation-history.json` and `mlx-server.log`.

# Known limitations ⚠️

- Vocabulary is not passed to Whisper, because with WhisperKit 0.18 any prompt gives an empty transcript on large-v3/turbo. Use **Find & Replace** for proper names.
- `--translate` (Whisper → English) needs the full Large v3 model; turbo does not translate.
- No third-party integrations (Zoom/Teams auto-detection, Notion, webhooks) and no cloud models.

# License 📄

[MIT](LICENSE). Models are downloaded at first run and keep their own licenses (Whisper: MIT, Parakeet: CC-BY-4.0, Qwen 2.5: Apache 2.0).
