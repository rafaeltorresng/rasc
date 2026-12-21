# Notch Surface (W8)

Shared transient surface for **Dictate**, **Voice to Scratchpad**, and **Meeting Notes**, growing out of the MacBook notch (Dynamic-Island style) with an automatic floating-capsule fallback.

## Design invariants

- **Nothing in the notch at rest.** When `.idle`, the panel fades out, calls `orderOut(nil)`, zeroes its frame, disables shadow, and releases its hosting view. Zero pixels, zero shadow, zero hit-testing.
- **Neutral black and graphite only.** Pure black fill (`Color.black`) matching the MacBook notch bezel, monochrome white/graphite inks. No copper (reserved for Keep/Kept), no orb, no decorative looping animations.
- **Never steals focus.** Borderless non-activating `NSPanel` with `canBecomeKey = false` and `canBecomeMain = false`.
- **Hardware safe.** Left and right wings never overlap the physical notch gap (`auxiliaryTopLeftArea` / `auxiliaryTopRightArea`).
- **Secure Input.** Live text is strictly redacted whenever `IsSecureEventInputEnabled()` is `true` (enforced both in the mapper and in `NotchSurfaceDisplayState.visibleLiveText`).
- **Accessibility.** Explicit VoiceOver labels/values/hints on every state and interactive control. `Reduce Motion` swaps geometry morphing for a fast opacity cross-fade (`0.12s`). `Reduce Transparency` uses solid opaque black. `Increase Contrast` adds a crisp `1.5pt` neutral border around the active surface.
- **Motion budget.** All animated transitions are `<= 0.25s` (`0.22s` morph, `0.12s` cross-fade).

## Geometry formula (`NotchSurfaceGeometry.swift`)

Given a `NotchScreenDescriptor` (`frame`, `visibleFrame`, `safeAreaInsetsTop`, `auxiliaryTopLeftArea`, `auxiliaryTopRightArea`, `isMenuBarHidden`):

1. **Physical notch rect**
   - Preferred (when both auxiliary top areas are valid and `right.minX > left.maxX`):
     - `x = auxLeft.maxX`
     - `width = auxRight.minX - auxLeft.maxX`
     - `height = max(safeAreaInsetsTop, min(auxLeft.height, auxRight.height))`
     - `y = frame.maxY - height`
   - Fallback (when `safeAreaInsetsTop > 0` without aux rects): centered `188pt` notch of height `max(safeAreaInsetsTop, 32)`.
2. **Presentation mode (one code path, no user setting)**
   - `.notch` when `hasUsableNotch && !isMenuBarHidden`.
   - `.floatingCapsule` otherwise (non-notched Macs, external monitors, auto-hidden menu bar, full-screen apps hiding the menu bar).
   - `isMenuBarHidden` heuristic (from `NSScreen`): on a display with `safeAreaInsets.top > 0`, menu bar is treated as hidden when `(frame.maxY - visibleFrame.maxY) < safeAreaInsets.top * 0.5` or when `topGap < 1 && !hasValidAuxAreas`.
3. **Wing clamping (`.notch` mode)**
   - Panel width includes `topEarRadius` (`10pt`) on each side for the concave top ears blending into the bezel.
   - Each wing is capped by both screen bounds (`screenEdgeMargin + topEarRadius`) and the corresponding auxiliary top area minus `minimumAuxClearance` (`12pt`).
   - Top edge stays flush at `screen.frame.maxY`.
4. **Floating capsule fallback (`.floatingCapsule` mode)**
   - Centered horizontally at bottom of `screen.visibleFrame` (`y = visibleFrame.minY + 18`), clamped inside `visibleFrame` with `12pt` horizontal margin.

## Window level decision: `.statusBar` vs `.screenSaver`

`NotchSurfacePanel` uses `level = .statusBar` with `collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]`:

- **Why `.statusBar`:** Sits cleanly in the menu-bar/notch layer across Spaces and full-screen auxiliary windows while staying below critical system overlays (screen lock, Screen Saver, Mission Control alerts).
- **Trade-off vs `.screenSaver`:** Today's `VoiceStatusPanel` uses `.screenSaver` so it guarantees visibility above apps that raise unusual floating windows. On macOS, `.statusBar` may sit beneath a few aggressive full-screen video/call overlays. Verify in a real full-screen call during manual testing; if any call app hides `.statusBar`, revisit raising only after reproducing.

## Shared state contract (`NotchSurfaceState.swift`)

| State | Notch mode | Floating capsule fallback |
|---|---|---|
| `idle` | Hidden (`orderOut`, zero footprint) | Hidden (`orderOut`, zero footprint) |
| `listening` | Level bars left, tabular elapsed right | Level bars + mode label + elapsed |
| `listeningWithLiveText` | Same wings + 1–2 line head-truncated text below notch (hidden during Secure Input) | Expanded capsule with 1–2 line text below |
| `transcribing` | Quiet 3-dot indicator left, `Transcribing` right | Quiet indicator + label |
| `confirmation` | Neutral checkmark left, label (`Inserted`, `Copied`) right | Checkmark + label |
| `error` | Warning icon left + drop-down message + single optional action button | Message + single optional action button |
| `meetingCompact` | Neutral recording dot left, elapsed right; click opens note | Dot + `Meeting` + elapsed |
| `meetingExpanded` | Same top band + last speaker/line (or warning) + `Stop` button | Expanded capsule with last line/warning + `Stop` |

`NotchSurfacePresentation` holds the public API with closures; `NotchSurfacePresentation.extract()` splits it into the Equatable `NotchSurfaceDisplayState` and `NotchSurfaceActions`.

### Integration for W4 (Meeting Notes)

```swift
NotchSurfaceController.shared.update(
    presentation: .meetingCompact(
        elapsed: session.elapsed,
        isMutedOrSilentWarning: session.hasSystemAudioWarning,
        onOpenNote: { session.openNote() },
        onStop: { session.stop() }
    )
)
```

When expanded on hover (using `model.isHovered` or `onHoverChanged`):

```swift
NotchSurfaceController.shared.update(
    presentation: .meetingExpanded(
        elapsed: session.elapsed,
        lastSpeaker: last.speakerLabel,
        lastLine: last.text,
        warningText: session.warningText,
        onOpenNote: { session.openNote() },
        onStop: { session.stop() }
    )
)
```

## Debug flag (no Release change, no Settings toggle)

The surface is gated behind `#if DEBUG` and `UserDefaults.standard` key `debug.notchSurfaceEnabled` (defaults to `false`).

Enable for manual testing in a Debug build:

```sh
defaults write com.rafaeltorres.rasc debug.notchSurfaceEnabled -bool true
```

Disable and restore the existing capsule:

```sh
defaults delete com.rafaeltorres.rasc debug.notchSurfaceEnabled
```

## Manual checks still required (not yet verified on hardware/OS)

- Built-in notched MacBook Pro display (alignment flush with physical camera housing, top ear curves, wing clearance with menu bar icons).
- External non-notched display (floating capsule fallback positioning).
- Both displays connected at once (cursor / focused window display selection, hot-plugging/unplugging).
- Full-screen call (Meet, Zoom, Teams) — verify `.statusBar` visibility above full-screen video and menu-bar hiding fallback.
- Spaces switching (`canJoinAllSpaces`, `stationary`).
- Menu bar auto-hide enabled and disabled.
- Light and dark macOS appearances.
- Reduce Motion enabled (cross-fade, no frame morphing).
- Reduce Transparency enabled (solid opaque black).
- Increase Contrast enabled (crisp neutral border).
- VoiceOver announcements and interactive control labels/hints.
- Secure Input active (e.g., password field focused) — verify live text stays strictly hidden.
