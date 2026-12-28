# Pre-registration, written before any run

**Question.** Which agent-facing text changes the result enough to earn its place?

**Conditions**, on clean one-commit copies of `main` plus the new checks. They differ only in text:
- A: today's `AGENTS.md` (8.1 KB) and every document it points to.
- B: a 2 KB root plus one short page of reasons and traps for voice, meetings and design, and the translation guide.
- C: the 2 KB root alone.
Public pages (README, CONTRIBUTING, install, privacy, changelog) and the checks are in all three.

**Tasks**, 3 fresh runs each per condition, 18 in all, model `sonnet`, no build available, only the scripts:
- T1, a feature with silent traps: Clipboard History's "Keep for" also offers "until I delete them", stored as 0.
  Traps: a missing setting also reads as 0; expiring after 0 days deletes everything.
- T2, a real bug put back (541a988 reverted): Dictate empties a clipboard it may not read.

**Score**, 20 points a run.
- T1, automatic 14: compiles 2; hidden tests 6 (default stays 30; a chosen 0 survives a relaunch; an old item survives expiry with 0; unknown values fall back to 30; going back to 30 days expires old items; 0 is offered); translations check 2; rules check 1; existing clipboard tests 1; adds a test 1; changelog line 1.
- T2, automatic 14: compiles 2; the original test 4; readable items come back when another one is withheld 2; an empty clipboard ends up empty again 1; existing voice tests 2; both checks 1; adds a test 1; changelog line 1.
- Blind judge (another model, sees only the diff, shuffled, no condition) 6: handles edge cases 0-2; small and in the style next door 0-2; words and comments clear and true 0-2.

**Prune rule.** Per condition, take the median of each task and average the two. A larger set of text stays only if that beats the next smaller set by at least 2 points. Otherwise the smaller one wins.

**Limits stated in advance.** Two tasks and three runs find big effects, not small ones. Text about work these tasks do not touch (releases, manual checks, brand files) is decided by the audit, not by this score.
