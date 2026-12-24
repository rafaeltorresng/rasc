# Notch Surface

The surface at the top of the screen for **Dictate**, **Voice to Scratchpad** and **Meeting**. On a MacBook with a notch it grows out of the camera housing. Everywhere else it is a small capsule under the menu bar.

Dictate and Voice to Scratchpad use it only when the user picks **Settings → Voice → Recorder → Position → Notch** (**Top** on a Mac without one). The default stays **Bottom**, the capsule above the Dock. Meetings always use it.

## Design invariants

- **Nothing at rest.** When there is nothing to show the surface retreats behind the camera housing, the window is ordered out and its content released.
- **Voice is ink.** A tapered ribbon with a faint echo moves with the voice, lies still in silence, and is drawn as two lines, You and Others, in a meeting. Confirmation, warning, cancel and stop are drawn glyphs from the same hand (`RascInk.swift`).
- **Black in the notch, paper elsewhere.** The notch form is opaque black with white ink. The capsule form uses the theme's paper and ink. No copper, which stays with Keep and Kept.
- **Centered on the camera.** Both wings always share one width.
- **No clock before the microphone.** While the microphone opens the surface shows a preparing mark; the elapsed time appears only when recording starts.
- **Never steals focus.** A non-activating `NSPanel` that cannot become key or main.
- **Click-through.** The window ignores the mouse when a state has nothing to click, and takes it whenever a button is drawn.
- **Secure Input.** Live words are never shown while `IsSecureEventInputEnabled()` is true.
- **Accessibility.** VoiceOver labels and values on every state and control. Reduce Motion replaces morphs with a 0.12 s fade and keeps the ink still, with its density following the voice. Increase Contrast adds a neutral border.
- **Quiet updates.** Levels are quantized to `0.05` and an unchanged state is skipped.

## States

| State | Collapsed | Below the notch |
|---|---|---|
| `preparing` | Preparing mark | Cancel on hover, with the status in the notch |
| `listening` | Ink line, elapsed time | Live words, newest four emphasized; Finish and Cancel on hover, beside the words |
| `transcribing` | Settling ink, status label | Cancel on hover |
| `confirmation` | Drawn check, label | Dismiss and Open on hover, when there is a thought to open |
| `error` | none | Message with up to two actions, such as Discard and Keep |
| `meetingCompact` | The Rasc mark and one ink line, or an alert mark when a source is missing. A click anywhere opens the live transcript | On hover: You and Others, elapsed time, last line or the active warning, Open, Stop |
| `callPrompt` | A question about a call, with two answers. It leaves after 20 s when a call starts, and stays until answered when a call ends | Same |

Minimal style leaves out the live words. Pointing at the surface still opens its controls.

## Who owns it

`NotchSurfaceController` keeps one state per owner: `voice`, `callPrompt`, `meeting` and `notice` (the speech model is ready), in that order. Voice outranks the others while it records. The meeting keeps updating underneath and returns when voice is done.

## Geometry (`NotchSurfaceGeometry.swift`)

1. **Notch rect.** From the auxiliary top areas when both are valid, otherwise a centered `188pt` notch when `safeAreaInsetsTop > 0`.
2. **Form.** Notch when the screen has one and the menu bar is visible. Otherwise a capsule, `8pt` under the menu bar, or under the camera housing when the menu bar is hidden.
3. **Wings.** As wide as the longer label needs, between `66pt` and `148pt`, kept `12pt` clear of the auxiliary areas' edges.
4. **Screen.** Tracked by `CGDirectDisplayID`.

## Motion

One spring (`0.25s`, no bounce) moves the silhouette, laid out again on every frame so it stays centered. What leaves fades in `0.06s` and what arrives follows it, so two labels never overlap. What stays (the mark, the clock, the words) does not move or wrap again: resting the pointer only adds room for the controls. In the capsule form they join the same row; in the notch they sit below the camera. The clock is measured with zeros, so a tick never changes the width. Under Reduce Motion the size changes at once and content fades. The window covers both shapes during a morph and shrinks to the new one after `0.42s`. Hover opens after `0.10s` and closes after `0.22s`.

## Window level

`.statusBar`, joining all Spaces and full-screen apps. The bottom capsule uses `.screenSaver`. Some full-screen call apps may cover `.statusBar`; raise it only after reproducing that.

## Looking at it

A Debug build renders every state of the notch, the recorder, its Settings card and the Meeting window, in light and dark, against a temporary database, and films the real window through a dictation:

```sh
Rasc.app/Contents/MacOS/Rasc --ui-gallery <folder>
```

## Manual checks still required (not yet verified on hardware/OS)

- Built-in notched MacBook Pro display (alignment flush with physical camera housing, top ear curves, wing clearance with menu bar icons, opaque black bezel match).
- External non-notched display (floating capsule under the menu bar).
- Both displays connected at once (cursor / focused window display selection, `CGDirectDisplayID` stability, hot-plugging/unplugging).
- Full-screen call (Meet, Zoom, Teams) — verify `.statusBar` visibility above full-screen video and menu-bar hiding fallback.
- Spaces switching (`canJoinAllSpaces`, `stationary`, `activeSpaceDidChangeNotification` relayout).
- Menu bar auto-hide enabled and disabled.
- Menu bar click-through during non-interactive states (clicks pass to menu bar icons and apps underneath).
- Focus preservation while typing inside Rasc (including onboarding Dictate practice field) with the recorder set to Notch.
- Hover: controls open after a short rest on the notch, not when the pointer only crosses the menu bar, and close after leaving.
- Dictate during a meeting: the meeting surface comes back when dictation ends.
- Smooth fade-out retention (last visible state stays visible through fade-out; rapid re-trigger cancels fade-out cleanly).
- Light and dark macOS appearances.
- Reduce Motion enabled (cross-fade, no frame morphing).
- Reduce Transparency enabled (solid opaque black).
- Increase Contrast enabled (crisp neutral inner border).
- VoiceOver announcements and interactive control labels/hints.
- Secure Input active (e.g., password field focused) — verify live text stays strictly hidden.
