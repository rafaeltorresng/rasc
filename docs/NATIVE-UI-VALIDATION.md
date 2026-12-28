# What a person has to check

Tests cannot see focus, Spaces, other apps, VoiceOver or another Mac. Check what your change touches, on the exact build, and write down the version, the Mac, the macOS and the date. What is not checked is **not verified**: say so. Use invented notes and a test account.

`bash Scripts/test-native.sh` runs the window tests on an unlocked Mac. A Debug build draws every state in light and dark with `Rasc --ui-gallery <folder>`.

## Windows and focus

- [ ] The shortcut opens Scratchpad ready to type, also above a full-screen app. Esc gives the keyboard back to the app that was in front.
- [ ] Home, Quick Search, the palette and Settings return focus when closed.
- [ ] Spaces, Stage Manager, two displays, and unplugging one of them.
- [ ] macOS 15 and macOS 26.

## Notes

- [ ] Quit and reopen: the unfinished thought is there.
- [ ] Discard and Undo, from Scratchpad and Home, also while writing something else.
- [ ] A save that fails says so, keeps the text and can be tried again.
- [ ] Export with images opens in another folder. Cancel at each step.

## Dictate

- [ ] TextEdit, a browser, an Electron app and a code editor: the text goes in once, at the caret, and one ⌘Z takes it out.
- [ ] Change app while speaking. Copy something while speaking. A password field.
- [ ] Without Accessibility: the capsule says what to do, and the text is on the clipboard.
- [ ] A USB and a Bluetooth microphone, and one removed while recording.
- [ ] The last word, said while pressing Stop.

## Recorder and meetings

- [ ] The notch lines up with the camera, opens after a short rest of the pointer and closes behind it. Clicks around it reach the menu bar.
- [ ] A Mac or display without a notch. The menu bar set to hide.
- [ ] A call in Zoom, Meet, Teams, Slack and FaceTime: the question appears, muting for minutes does not ask to stop, leaving does.
- [ ] The surface over a full-screen call. Dictate during a meeting, and the meeting comes back.
- [ ] Another person on the call hears you as loud as before.

## Refine and Clipboard History

- [ ] Accept, use original, Esc and Undo. A late answer never replaces edited text.
- [ ] Without Apple Intelligence, and on macOS 15: it says why, and everything else works.
- [ ] Paste from the history into another app, with and without Accessibility.

## Accessibility and appearance

- [ ] VoiceOver from capture to Keep to finding it again. Full Keyboard Access.
- [ ] Light, dark, each theme. Increase Contrast, Reduce Motion, Reduce Transparency.
- [ ] The smallest window sizes, with large note text, in Portuguese and Spanish.
