# Translations

The Mac app is written in English and can be translated into Brazilian Portuguese (`pt-BR`) and Spanish (`es`). Translations are String Catalogs in `Rasc/Resources`:

| Catalog | Holds |
| --- | --- |
| `Localizable.xcstrings` | Everything in the app, including `RascCore` and App Intents |
| `AppShortcuts.xcstrings` | Spoken Shortcuts phrases |
| `InfoPlist.xcstrings` | Microphone and call audio permission texts |
| `ServicesMenu.xcstrings` | The Services menu item |

`RascCore` is linked into the app, so its `String(localized:)` calls read the app's catalog; it has no resources of its own. `VoiceModelDownloader.xpc` shows no text: the app turns its errors into its own messages.

## Writing text

SwiftUI literals (`Text("…")`) are already localized. Elsewhere use `String(localized: "…", comment: "…")`. Pass a count as an `Int` inside one string (`"\(count) thoughts"`), never glue sentences, and format dates, numbers and lists with formatters. The headings and speaker labels in copied and exported meetings follow the interface language. Recognition, cleanup, Refine prompts, Custom Words, log text and file and folder names do not.

Then:

```bash
python3 Scripts/l10n/sync.py                       # builds and updates the catalogs
python3 Scripts/l10n/sync.py --plurals forms.json  # first English forms of a new count
python3 Scripts/l10n/check.py                      # also run by test-domain.py
```

`check.py` fails on a visible literal that is not in a catalog, and on placeholders that differ between languages. A literal that is never shown goes into `not-visible.txt` with `--write-allowlist`; review the diff. It does not scan the model prompts and word lists named in `SKIPPED`, and it cannot tell a plain `"Keep"` that was never localized from the key `Keep`.

Missing translations do not fail yet. Check them with `check.py --require-translations`; once both languages have landed, set `REQUIRE_TRANSLATIONS = True` in the script.

## Vocabulary

One name per thing, everywhere. Follow Apple's own wording for anything macOS already names.

| English | Português (pt-BR) | Español (es) |
| --- | --- | --- |
| Scratchpad | Rascunho | Borrador |
| Keep, Kept | Guardar, Guardado | Guardar, Guardado |
| Thought, Thoughts | Pensamento, Pensamentos | Pensamiento, Pensamientos |
| Home | Início | Inicio |
| Quick Search | Busca rápida | Búsqueda rápida |
| Command Palette | Paleta de comandos | Paleta de comandos |
| Refine | Refinar | Refinar |
| Dictate (command), dictation | Ditar, ditado | Dictar, dictado |
| Voice to Scratchpad | Voz para o Rascunho | Voz al Borrador |
| Dictation History | Histórico de ditados | Historial de dictados |
| Meeting, Meetings | Reunião, Reuniões | Reunión, Reuniones |
| call | chamada | llamada |
| Clipboard History | Histórico da área de transferência | Historial del portapapeles |
| Custom Words | Palavras personalizadas | Palabras personalizadas |
| Settings | Ajustes | Ajustes |
| System Settings | Ajustes do Sistema | Ajustes del Sistema |
| speech model | modelo de voz | modelo de voz |
| shortcut | atalho | atajo |
| Delete | Apagar | Eliminar |
| Discard | Descartar | Descartar |
| Pin, Unpin | Fixar, Desafixar | Fijar, Desfijar |
| You, Others | Você, Outros | Tú, Otros |

Address people as *você* and *tú*. Spanish is neutral: no *vosotros*, no words only one country uses.

## Translating

```bash
python3 Scripts/l10n/export.py [--missing es]      # .derivedData/l10n/<area>.json
python3 Scripts/l10n/apply.py es translations.json # {key: translation}
```

A translation is a string, `{"one": …, "other": …}` for an entry with `plural`, or a list for a Shortcuts phrase. Keep every placeholder; number them (`%1$@`, `%2$@`) to change their order. `Rasc` stays as it is.

## Looking at it

`pseudo.py` writes a fake translation, every value in brackets and 40% longer. Apply it, build with `RASC_APP_BUNDLE_IDENTIFIER=com.rafaeltorres.rasc.testhost`, run the offscreen gallery (`Rasc --ui-gallery <dir> [languages] -AppleLanguages "(pt-BR)"`), look at the images, then restore the catalogs.
