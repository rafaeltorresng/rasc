# Dictate insertion investigation

Historical evidence from the sandboxed and helper experiments, followed by the
direct-distribution consolidation that replaced them. The historical observations
below are preserved as provenance; the [consolidated validation](#direct-distribution-consolidation-2026-11-30)
records what was verified in the real app.

## Evidence

- Two isolated diagnostic app bundles used the same compiled AX probe, hardened runtime and distinct identities. With Accessibility reported as trusted and the same focused target, the sandboxed process received `AXErrorCannotComplete` (`-25204`) from both application and system-wide `AXFocusedUIElement`; the unsandboxed process received `0` and found a settable selected-text attribute. These were probes, not equivalent full Rasc release builds. The command-line launcher can affect TCC attribution; the measured restriction remains specific to this setup.
- In the real isolated unsandboxed app, an onboarding practice field disappeared when setup transitioned from `installed` to `preparing`. Keeping the field mounted preserves it through that transition; a physical test confirmed dictation into the field.
- Real TextEdit insertion produced one transcript, and Undo removed it. Before target tracking, opening a second TextEdit window while recording inserted into the new window. A later experimental build compared the captured AX element, value and selection, reported `Focus changed`, and left the new window empty.
- A Zen local-page test visibly inserted in two text areas. Browser Undo was not conclusively verified. In Cursor, `AXSelectedText` was settable and returned success but its immediate readback did not change; an `AXValue` write also returned success without an immediate matching readback. The text appeared but the app reported failure. Undo did not visibly revert that AX path.
- A separate unsandboxed prototype sent a single Unicode keyboard event to Cursor after checking the app, element and selection. A short dictation replaced a selection, and a 139-character dictation appeared without visible truncation. The tester confirmed that a single Undo removed each tested insertion. AX readback initially reported an unconfirmed delivery. A blank Cursor field was separately observed to expose a lone newline as `AXValue`, which explains an extra character in the expected value for that particular empty-field case. These samples do not establish safety for all applications, focus races, Unicode, multiline content or transcript lengths.
- A sandboxed diagnostic host with a separately signed unsandboxed XPC service returned `-25204` in the host and `0` in the service when launched from a terminal. In a normal macOS launch of an untrusted host, the service returned `AXErrorAPIDisabled` (`-25211`) and `AXIsProcessTrusted() == false`. After the user authorized a uniquely named diagnostic host, a normal macOS launch reported the host trusted with AX error `-25204`, and its service trusted with AX success (`0`) and no sandbox entitlement. This confirms the prototype's permission attribution, but does not establish the behavior of a signed Rasc distribution or validate the integrated delivery path.
- The integrated sandboxed Debug app builds and its nested service passes ad-hoc inside-out signature verification with Hardened Runtime. Its isolated model was prepared and the practice field was visible after microphone authorization. However, the app continued to show Accessibility as absent after the reported grant; macOS logged an Accessibility preflight for its bundle identity with `authValue=1`. No successful integrated insertion or focus-preservation result has been established. A test-host run stalled in the dynamic loader before executing the test suite; it is not a passing test run. No Developer ID signing identity was available in the local keychain.
- A later real run showed the service receiving Accessibility authorization (`authValue=2`), but logging “Attempting to use the main runloop, but the main thread has exited.” A process sample confirmed that the original main thread was in XPC dispatch rather than running an AppKit run loop. The attempted timer fix did not run: Apple's documented service-listener `resume()` never returns. A simple XPC callback succeeded in an isolated host but did not exercise AppKit delivery and therefore did not establish a fix. A subsequent user test still failed in TextEdit and T3 Code. The cause of those delivery failures remains unconfirmed. [Apple: NSXPCListener resume](https://developer.apple.com/documentation/foundation/nsxpclistener/resume%28%29)
- After a clean reauthorization, macOS recorded `authValue=2` for both the real experimental host and its XPC service. A metadata-only AX probe found that the focused T3 Code and TextEdit fields advertised `AXSelectedText` and `AXValue` as settable; no field contents were logged. That is not evidence that a write is applied or supports Undo. An isolated delivery experiment was guarded to require an empty, frontmost TextEdit field; the guard declined because the target was not frontmost, and nothing was inserted.
- In a subsequent guarded experiment, the user brought an empty TextEdit document to the foreground. A sandboxed diagnostic host called the same XPC delivery implementation with the fixed string `Rasc test`; capture returned `ready`, insertion returned `inserted`, the text appeared once, and one Undo cleared it. The host was launched from the T3 Code terminal and macOS attributed its service to T3 Code, so this does not establish that the full Rasc voice flow or its own permission attribution works. A subsequent attempt targeting T3 Code was stopped by the empty-field guard; no text was inserted. No user field text was logged.
- With T3 Code itself frontmost, a guarded XPC diagnostic reproduced its delivery failure: the selected-text attribute was settable, its write returned AX success (`0`), and the value remained unchanged. Routing this known bundle directly through the existing single Unicode-event path produced the test string in an empty composer and replaced a selected test word; one Undo removed the first insertion and restored the selection in the second. A longer accented test sentence also appeared intact and was removed with one Undo. The diagnostic host was attributed to T3 Code, not the full Rasc app; the real voice workflow and other editors remain unverified. The computer-control tool rejected a modifier-only Option press, so it did not complete an end-to-end voice test.
- A signal 5 matching the CI symptom was reproduced locally by provoking an XPC connection error from a main-actor-isolated callback. The local crash report identified `_dispatch_assert_queue_fail` in that callback. A callback created outside the main actor returned the error normally in the same standalone probe. The CI crash backtrace was unavailable, so this is a plausible cause rather than a confirmed match. The full XCTest run and actual insertion remain to be verified.

## Architecture and safety

Open-source references illustrate why delivery cannot be assumed from an API return alone. [FluidVoice's CGEvent research](https://github.com/jonathanglasmeyer/FluidVoice/blob/master/docs/cgevent-paste-research.md) compares paste and keystroke strategies across targets. A [VoiceInk Chromium report](https://github.com/Beingpax/VoiceInk/issues/1000) describes intermittent synthetic paste and proposes checking focus and delivery. A [Handy direct-insertion report](https://github.com/cjpais/Handy/issues/692) describes duplicated or broken terminal text. These are project documentation and user reports, not independent validation of Rasc's implementation.

An embedded command-line child inherits its sandbox; Apple documents XPC services and separately launched helpers as options for different capabilities. A narrowly scoped unsandboxed XPC service could preserve the main application's container and its existing database, but it adds an independently privileged component, IPC lifecycle, cancellation and target authentication. The isolated diagnostic's permission behavior is established above; the integrated app and signed distribution still need validation. [Apple: diagnosing sandbox violations](https://developer.apple.com/documentation/security/discovering-and-diagnosing-app-sandbox-violations)

An unsandboxed main application would broaden its filesystem and network exposure if compromised. Hardened Runtime and TCC continue to apply, but do not replace sandbox confinement. Its default Application Support location differs from the sandbox container; a release would require an explicit, tested, non-destructive migration of the database, attachments, preferences and voice model, including failure and rollback behavior. Mac App Store distribution requires App Sandbox. [Apple: App Sandbox](https://developer.apple.com/documentation/security/app-sandbox)

No decision should be consolidated before the actual delivery path is tested with properly attributed Accessibility permission. Delivery must fail safely for secure input, changed app or field, changed selection and unverified writes; never retry a possibly accepted write in a way that can duplicate text. Preserve local processing, no telemetry, and the original transcript on a genuine fallback. Verify normal and selected-text insertion, Undo, cursor, focus changes and permission transitions in real AppKit, browser and Electron targets. Treat the one-event prototype as an experiment, not a general-purpose guarantee.

The former XPC implementation remained experimental: asynchronous capture did not prove that the field remained unchanged between the shortcut and the service's snapshot, and in-app selection and value changes needed protection. These findings informed the direct-process consolidation.

## Direct-distribution consolidation (2026-11-30)

Rasc now inserts in the main process. The XPC insertion helper is gone from the
active path; the sandboxed `VoiceModelDownloader.xpc` remains only for the
explicit model download. Direct-distribution and Debug builds run without App
Sandbox, keep Hardened Runtime, and still ask for Accessibility and microphone
access contextually. Local-only processing and the absence of telemetry or
remote inference are behavioral properties of the app, not sandbox network
rules. Network access remains explicit for Sparkle updates and the model
downloader.

Storage is separated before the first launch so no existing store is imported or
rewritten:

- Release: `~/Library/Application Support/Rasc/Direct/Rasc.sqlite`
- Debug: `~/Library/Application Support/Rasc/Development/Rasc.sqlite`
- Older sandbox and development stores remain untouched.

### Delivery rules

1. Capture the destination app, window, focused element, value and selection
   when recording begins. Capture the in-app field editor when Rasc itself is
   the target.
2. Refuse to deliver if Secure Input or an `AXSecureTextField` is active, if the
   app or field changed, or if the captured snapshot no longer matches.
3. Insert with a verified `AXSelectedText` replacement. If the target does not
   implement it, use a verified `AXValue` range replacement with caret
   restoration.
4. Electron/CEF bundles and Chromium/Firefox-family browsers are detected from
   their bundled framework (`Electron Framework.framework`,
   `Chromium Embedded Framework.framework`, `Google Chrome Framework.framework`,
   `Chromium Framework.framework`) or the Firefox `Contents/MacOS/XUL`
   executable, never from a bundle-ID allowlist. They receive one Unicode
   keyboard event whose resulting field value is verified.
5. Never synthesize Return or Tab. Text containing line breaks or control
   characters stays on the clipboard with **Multiline text — copied**.
6. If delivery cannot be verified, copy the transcript and name the reason in
   the HUD. If the clipboard changed during capture, keep the transcript pending
   instead of overwriting it.
7. A capture started in Rasc never falls through to an app focused later.

### Real-app evidence

A real unsandboxed app (`com.rafaeltorres.rasc.consolidation`, 0.1.16 build 30,
ad-hoc signed, Hardened Runtime, unnotarized) was run from a shell so its
Accessibility request inherited the terminal's existing TCC grant. That launcher
detail is a test convenience, not a distribution claim. The Debug build used the
same source plus a DEBUG-only fixed-transcript notification
(`app.rasc.debugDeliverTranscript`) to exercise the production capture and
delivery path deterministically; it is not compiled into Release. Synthetic text
was used throughout and no test text was sent to a third party. The retained
Release candidate is build 31 from the same source commit (`521a740`); its
signature, entitlements, checksum, read-only DMG mount and absence of the DEBUG
harness were verified, but Dictate was not re-injected into that exact artifact
because a new ad-hoc bundle would need a fresh TCC grant.

| Target | Result |
|---|---|
| Onboarding **Try Dictate here** (real voice) | Focused without a click; transcript inserted once; caret stayed; one `⌘Z` removed it; transcript remained on the clipboard |
| TextEdit | Empty field, mid-text caret, select-all replacement; one Undo restored each prior state |
| TextEdit, long Unicode | 280 UTF-16 units / 272 characters (`Olá`, `café`, `日本語`, `👋`) exact; one `⌘Z` cleared it |
| Safari textarea | Inserted exactly once; one `⌘Z` cleared it |
| Chrome textarea | Inserted exactly once; one `⌘Z` cleared it |
| Chrome contenteditable | Inserted exactly once; one `⌘Z` cleared it |
| Chrome, long Unicode | Same 280-unit sample exact; one `⌘Z` cleared it |
| Zen textarea | Inserted exactly once; one `⌘Z` cleared it |
| Cursor (Electron) | One Unicode event; text appeared; one `⌘Z` cleared it |
| Chrome, multiline `"Line one\nLine two"` | HUD **Multiline text — copied**; field unchanged; clipboard exact; no Return was posted |
| TextEdit → Chrome during capture | HUD **Focus changed — copied**; Chrome field unchanged; clipboard exact |
| Rasc → Chrome during capture | Same focus-change fallback; nothing leaked into Chrome |
| iTerm Secure Keyboard Entry | HUD **Secure field active**; nothing inserted; clipboard unchanged |

An earlier build wrote Chromium/Firefox targets through `AXValue`, which
inserted correctly but was not undoable in Chrome or Zen. Routing those bundles
through the verified Unicode-event path fixed the observed Undo failure; the
current build passed the one-step Undo checks above.

### Not covered

- Slack, WhatsApp and VS Code are not installed on the validation Mac; they were
  not tested. Cursor covers the Electron path, and the bundled-framework test
  covers detection.
- ChatGPT and the T3 Code composer were not injected during validation; both are
  Electron and share the Cursor path, but no app-specific claim is made.
- Window-specific switching within one app, Stage Manager and multi-monitor
  movement still require the manual checklist in
  [NATIVE-UI-VALIDATION.md](../NATIVE-UI-VALIDATION.md).
- Developer ID signing and notarization are out of scope for this candidate and
  were not claimed.

The validation uses ad-hoc signatures. A future signed distribution must repeat
the Accessibility and insertion checks for that exact signed artifact; TCC and
Hardened Runtime behavior cannot be assumed from an ad-hoc build.
