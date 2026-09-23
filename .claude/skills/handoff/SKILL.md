---
name: handoff
description: Write a self-contained hand-off note so a fresh agent can continue in-progress (usually uncommitted) work. Use when the user asks to create a hand-off / handoff, to "hand this off to the next agent", or to write down where we are so another session can pick it up. Captures the uncommitted changes (what to keep vs. what is temporary), what the user has verified, open questions, and the concrete next step, into test/<topic>-handoff.md.
---

# Write a hand-off for the next agent

The reader is a fresh agent with **no memory of this conversation**. It will have the repo,
`CLAUDE.md`, and the memory index — nothing else. Everything it needs to continue must be in
the note or reachable from it by path.

## Where it goes

`test/<topic>-handoff.md` (kebab-case topic, e.g. `test/media-wake-handoff.md`). `test/` is
untracked working space, so the note never lands in a commit. Overwrite an existing note for
the same topic rather than creating a second one.

## Gather first (don't write from memory alone)

1. `git status --short` and `git diff --stat` — the exact set of uncommitted files. Note
   files that were already dirty **before** this session (the session-start git status in
   context) as "unrelated, leave alone" — e.g. `version`, `.claude/`.
2. For each changed file, decide its role:
   - **keep** — the real change; one or two lines on *what* and *why*;
   - **temporary** — diagnostics/instrumentation (`sessionLog` traces, debug fields, `TEMP`
     markers) the next agent must remove once the user confirms the issue is resolved. List
     the exact lines/identifiers so removal is mechanical.
3. What the user has **verified** in the running app (and in which build/scenario), vs. what is
   only built. Quote the decisive evidence briefly (a log excerpt, a `pmset` line) — the next
   agent can't re-derive it from the conversation.
4. Recent related commits from this session (`git log --oneline -5`), so the note can say what
   is already done and committed.

## Structure

Keep it short — one screen if possible. Sections:

```markdown
# Hand-off: <topic>

Self-contained context for the next agent. Read `CLAUDE.md` first (build command, logging,
"never launch/quit the app — ask the user", "never commit until the user has tested").

## Where things stand
- <file> — **keep.** <what + why>
- <file> — **temporary diagnostics — remove once the user confirms:** <exact lines>
- Unrelated dirty files to leave alone: <…>
- Verified by the user: <scenario → result, with the key evidence>
- Already committed this session: <sha — subject>

## Open question            (omit if none)
<the hypothesis or decision still pending, with the evidence for it>

## Next step
1. <concrete, ordered actions — files to create, scenarios for the user to run, commands to
   read results (log tail, pmset, …)>
2. <how to decide between outcomes; what to offer the user>
3. <wrap-up: remove temp diagnostics, rebuild, user tests, commit only when asked; a
   suggested commit subject>
```

## Rules

- Paths, symbols and commands exactly as they exist — verify names before citing them.
- State facts and decisions, not the conversation's history ("X is a claim verified by Y",
  not "we first tried Z, then…"). Mention a dead end only if the next agent might retry it.
- Carry forward standing constraints the user gave in this session that aren't in
  `CLAUDE.md` or memory (e.g. "offer, don't force", scope limits).
- Don't commit, and don't change any code while writing the note.
- End by telling the user the path and a two-line summary of what the note covers.
