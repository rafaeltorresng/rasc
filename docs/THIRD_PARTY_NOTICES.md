# Third-Party Notices

## GRDB and KeyboardShortcuts

Resolved Swift packages are GRDB **7.11.1** (commit `b83108d10f42680d78f23fe4d4d80fc88dab3212`) and KeyboardShortcuts **3.0.1** (commit `49c3fc04ea827f816df67843bfcc57286b47ff06`). Their MIT license texts are reproduced verbatim in `Rasc/Resources/ThirdPartyNotices.txt`, included in the app bundle.

- GRDB: https://github.com/groue/GRDB.swift — upstream `LICENSE`; copyright Gwendal Roué.
- KeyboardShortcuts: https://github.com/sindresorhus/KeyboardShortcuts — upstream `license`; copyright Sindre Sorhus.

When updating a dependency, review its license and update the bundled notice along with `Package.resolved`. SQLite's upstream source identifies its code as public domain; see GRDB's SQLite distribution license.

## Sparkle 2

Updater-enabled distributions embed **Sparkle** (`Vendor/Sparkle/Sparkle.xcframework`), which is licensed under permissive MIT terms alongside external notices (`bsdiff` and `SUSignatureVerifier` under 2-clause BSD, `sais-lite` under MIT, and `orlp/ed25519` under zlib). All Sparkle copyright and external license texts from `Vendor/Sparkle/LICENSE` are reproduced in `Rasc/Resources/ThirdPartyNotices.txt`.

## Voice Capture

Rasc uses the [FluidAudio maintainer fork](https://github.com/altic-dev/FluidAudio/tree/386f7195670b77f2954c7ee143ec63fcb50b6c3b) (Apache 2.0) for local inference. The Xcode lockfile pins the Swift dependency graph. Runtime and applicable dependency notices appear in the bundled `ThirdPartyNotices.txt`.

The optional `VoiceModel` folder contains the unchanged INT8 [Fluid Speech Pro Core ML components](https://huggingface.co/FluidVoice-Labs/fluid-speech-pro-coreml/tree/3b9d38a93d606f84011e5a0a669b7ea146375a22) by FluidVoice Labs, built on [NVIDIA Parakeet TDT 0.6B v3](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3) and [Moondream Parakeet Ultra](https://huggingface.co/moondream/parakeet-ultra). All three are licensed under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Rasc pins the converted assets by revision, size and SHA-256.

## Light model and added languages

`VoiceLanguageReader.xpc` links [TinyASR](https://github.com/dkaraush/tinyasr) (Apache 2.0, commit `c2e03f26442ab2e4b9e14c3919a85eede2f86d84`, unchanged source, built by `Vendor/TinyASR/build.sh`). When a person asks for the light model or adds a language, Rasc downloads its files from [TelegramMessenger/TinyASR](https://huggingface.co/TelegramMessenger/TinyASR/tree/0b8ad96c026b90e3d47e20fa2b3d7b0c87a68239) (Apache 2.0), pinned by revision, size and SHA-256. One of them is [Silero VAD](https://github.com/snakers4/silero-vad) (MIT).
