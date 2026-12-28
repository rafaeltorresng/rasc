# Integrations

Other apps can hand Rasc text or open it; nothing leaves the Mac and no integration can
Keep, Discard, edit an existing thought, or run anything else.

- **Shortcuts and Spotlight** (App Intents, running in the Rasc process):
  - **New Thought** (optional Text). With text, saves it as a new unfinished thought
    (`origin = .scratch`) in **Thoughts** without opening a window or touching the current
    scratch, and confirms "Saved to Thoughts in Rasc." Without text, opens Scratchpad on a new
    blank thought, like **New Scratch**.
  - **Open Scratchpad** opens the panel with the current scratch, as the global shortcut does.
  - **Search Thoughts** (optional Query) opens Quick Search with the query filled in.
  - **Start Voice to Scratchpad** starts a recording only when Voice is on and the speech model
    is set up; otherwise it explains why (unsupported Mac, Voice off, model not ready, or a
    capture already in progress).
- **Links:** `rasc://new?text=…` (same as New Thought; `rasc://new` alone opens a blank
  thought), `rasc://open`, and `rasc://search?q=…`. Other actions, extra path segments,
  credentials, ports and fragments are ignored. Saving text from a link does not bring a Rasc
  window forward and hands focus back to the app you were in.
- **Services:** select text in any app and choose **Services → New Rasc Thought from
  Selection** to save it as a new unfinished thought without opening a window.

Incoming text has line endings normalized, control characters (except newline and tab)
removed and surrounding whitespace trimmed; it is otherwise saved verbatim. Text is limited
to 100,000 characters and search queries to 500. Over-long input is refused
(Shortcuts shows why; Services and links save nothing). If saving fails, Rasc shows an alert
rather than dropping the text silently.
