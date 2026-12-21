# Notch Surface (W8)

Shared transient surface for **Dictate** and **Voice to Scratchpad**, growing out of the MacBook notch (Dynamic-Island style) with an automatic floating-capsule fallback.

> Meeting Notes states (`meetingCompact` / `meetingExpanded`) are intentionally deferred to W4 when Meeting Notes consumes this surface.

## Design invariants

- **Nothing in the notch at rest.** When `.idle`, the panel fades out (retaining the last visible state and layout until the animation finishes), calls `orderOut(nil)`, zeroes its frame, disables shadow and mouse events, and releases its hosting view. Zero pixels, zero shadow, zero hit-testing.
- **Neutral black and graphite only.** Strictly opaque pure black (`Color.black`) fill in `.notch` mode matching the MacBook notch bezel, monochrome white/graphite inks. The `NSPanel` backing itself stays transparent only so the concave top-ear cutouts blend cleanly into the menu bar. No copper (reserved for Keep/Kept), no orb, no decorative looping animations.
- **Never steals focus.** Borderless non-activating `NSPanel` with `canBecomeKey = false` and `canBecomeMain = false`. Both notch and legacy capsule paths share the exact same `previousApp` / `previousKeyWindow` / `previousFirstResponder` capture and restore logic in `VoiceCaptureWindows`.
- **Menu bar click-through.** `panel.ignoresMouseEvents` is `true` whenever `onTapBody == nil && onPrimaryAction == nil` (and always during fade-out / idle). In interactive states, hit-testing is scoped strictly to actionable buttons/controls; dead bezel and camera-housing regions keep `allowsHitTesting(false)`.
- **Audio-level quantization.** Levels are quantized to `0.05` steps (`NotchSurfaceDisplayState.quantizeLevel`), and `NotchSurfaceController.update` skips `model.apply`, frame changes, and animations whenever state, layout, and frame are unchanged.
- **Hardware safe.** Left and right wings never overlap the physical notch gap (`auxiliaryTopLeftArea` / `auxiliaryTopRightArea`).
- **Secure Input.** Live text is strictly redacted whenever `IsSecureEventInputEnabled()` is `true` (enforced both in the mapper and in `NotchSurfaceDisplayState.visibleLiveText`).
- **Accessibility.** Explicit VoiceOver labels/values/hints on every state and interactive control. `Reduce Motion` swaps geometry morphing for a fast opacity cross-fade (`0.12s`). `Reduce Transparency` uses solid opaque black in floating capsule mode as well. `Increase Contrast` adds a crisp `1.5pt` neutral inner border around the active surface.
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
3. **Display tracking and relayout**
   - Tracks the active display by `CGDirectDisplayID` (`NSScreenNumber` in `deviceDescription`) rather than comparing screen `CGRect` frames.
   - Re-evaluates layout on `NSApplication.didChangeScreenParametersNotification`, `NSWorkspace.activeSpaceDidChangeNotification`, `NSWindow.didEnterFullScreenNotification`, and `NSWindow.didExitFullScreenNotification`. All observers are removed on `hide()` and `deinit`.
4. **Wing clamping (`.notch` mode)**
   - Panel width includes `topEarRadius` (`10pt`) on each side for the concave top ears blending into the bezel.
   - Each wing is capped by both screen bounds (`screenEdgeMargin + topEarRadius`) and the corresponding auxiliary top area minus `minimumAuxClearance` (`12pt`).
   - Top edge stays flush at `screen.frame.maxY`.
5. **Floating capsule fallback (`.floatingCapsule` mode)**
   - Centered horizontally at bottom of `screen.visibleFrame` (`y = visibleFrame.minY + 18`), clamped inside `visibleFrame` with `12pt` horizontal margin.

## Window level decision: `.statusBar` vs `.screenSaver`

`NotchSurfacePanel` uses `level = .statusBar` with `collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]`:

- **Why `.statusBar`:** Sits cleanly in the menu-bar/notch layer across Spaces and full-screen auxiliary windows while staying below critical system overlays (screen lock, Screen Saver, Mission Control alerts).
- **Trade-off vs `.screenSaver`:** Today's `VoiceStatusPanel` uses `.screenSaver` so it guarantees visibility above apps that raise unusual floating windows. On macOS, `.statusBar` may sit beneath a few aggressive full-screen video/call overlays. Verify in a real full-screen call during manual testing; if any call app hides `.statusBar`, revisit raising only after reproducing.

## Shared state contract (`NotchSurfaceState.swift`)

Labels and primary actions for Voice to Scratchpad and Dictate are shared with `VoiceStatusView` through `VoiceHUDPresentation` (`VoiceCaptureView.swift`).

| State | Notch mode | Floating capsule fallback |
|---|---|---|
| `idle` | Hidden (`orderOut`, zero footprint) | Hidden (`orderOut`, zero footprint) |
| `listening` | Level bars left, tabular elapsed right | Level bars + mode label + elapsed |
| `listeningWithLiveText` | Same wings + 1–2 line head-truncated text below notch (hidden during Secure Input) | Expanded capsule with 1–2 line text below |
| `transcribing` | Quiet 3-dot indicator left, status label right | Quiet indicator + label |
| `confirmation` | Neutral checkmark left, label (`Inserted`, `Copied`, `Thought saved`, …) right | Checkmark + label |
| `error` | Warning icon left + drop-down message + single optional action button | Message + single optional action button |

## Debug flag (no Release change, no Settings toggle)

Debug and Release builds share the same defaults domain (`com.rafaeltorres.rasc`). The surface is gated behind `#if DEBUG` and `UserDefaults.standard` key `debug.notchSurfaceEnabled` (defaults to `false`); **Release builds ignore this key completely**.

Enable for manual testing in a Debug build:

```sh
defaults write com.rafaeltorres.rasc debug.notchSurfaceEnabled -bool true
```

Disable and restore the existing capsule:

```sh
defaults delete com.rafaeltorres.rasc debug.notchSurfaceEnabled
```

## Manual checks still required (not yet verified on hardware/OS)

- Built-in notched MacBook Pro display (alignment flush with physical camera housing, top ear curves, wing clearance with menu bar icons, opaque black bezel match).
- External non-notched display (floating capsule fallback positioning).
- Both displays connected at once (cursor / focused window display selection, `CGDirectDisplayID` stability, hot-plugging/unplugging).
- Full-screen call (Meet, Zoom, Teams) — verify `.statusBar` visibility above full-screen video and menu-bar hiding fallback.
- Spaces switching (`canJoinAllSpaces`, `stationary`, `activeSpaceDidChangeNotification` relayout).
- Menu bar auto-hide enabled and disabled.
- Menu bar click-through during non-interactive states (clicks pass to menu bar icons and apps underneath).
- Focus preservation while typing inside Rasc (including onboarding Dictate practice field) with `debug.notchSurfaceEnabled` enabled.
- Smooth fade-out retention (last visible state stays visible through fade-out; rapid re-trigger cancels fade-out cleanly).
- Light and dark macOS appearances.
- Reduce Motion enabled (cross-fade, no frame morphing).
- Reduce Transparency enabled (solid opaque black).
- Increase Contrast enabled (crisp neutral inner border).
- VoiceOver announcements and interactive control labels/hints.
- Secure Input active (e.g., password field focused) — verify live text stays strictly hidden.
