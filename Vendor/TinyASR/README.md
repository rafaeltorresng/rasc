# TinyASR

Rasc's light speech model, also used for the languages the accurate one does not read, and the detector that notices them.
Source: <https://github.com/dkaraush/tinyasr>, commit `c2e03f26442ab2e4b9e14c3919a85eede2f86d84`, Apache-2.0 ([LICENSE](LICENSE)).

`libtinyasr.a` is the unchanged source for Apple silicon, made by [build.sh](build.sh). Only `VoiceLanguageReader.xpc`
links it: a failure inside it ends that helper, never Rasc. The language packs are downloaded when a person asks for
them; their sizes and hashes are in `VoiceLanguage.swift`.
