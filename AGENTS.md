## assent

If your session-start text already holds the assent core's `LOOP.md` (Claude Code imports it, and Codex's plugin hook hands it), skip this block.

Otherwise, before any task, and again after a compaction, read these whole, in this order:

1. `.assent/core/LOOP.md`: the loop's steps, which says when each step's rules, in `.assent/core/WORKFLOW.md`, are read. The cases each rule was learned from are in `.assent/core/WORKFLOW-BACKGROUND.md`: read a rule's background there when its edge is unclear, not at the start.
2. Each file in `.assent/core/adapters/`: the procedures this project chose.
3. `.assent/WORKFLOW.md`: this project's local workflow.
4. `.assent/settings.json`, and `.assent/settings.local.json` if it exists: the values the adapters use.

# Working on agent-review.nvim

A Neovim plugin, with a small command-line companion and per-agent adapters,
for reviewing what a CLI coding agent (Claude Code, Codex, OpenCode)
changed: the working tree, the staged changes, or a branch, shown side by
side in Neovim.
The reviewer comments on a line or a range of lines, and the agent answers
the question or changes the code.

**Every change goes through assent's loop, as the block above
names it: its core in `.assent/core/` and this repository's local
workflow, `.assent/WORKFLOW.md`. Before any task, read the core's
`LOOP.md`, which says when each step's rules are read, and the local
workflow.** They
hold the steps from taking an issue to committing, each with its rules and
where they come from. This file holds the rest: what spans the whole
repository. The facts about the code and its tests that were learned the
hard way are in the folder they are about:

| File | What it holds |
|---|---|
| `lua/AGENTS.md` | the code: the tool, commands, messages, questions |
| `lua/agent_review/ui/AGENTS.md` | the review's windows, buffers and keys |
| `tests/AGENTS.md` | the suite, mini.test, probes and live checks |
| `skills/AGENTS.md` | the skill, and how each agent installs and runs it |

**Before working on files in one of these folders, read its `AGENTS.md`
whole, and those of the folders above it, unless your session already holds
them.** Claude Code loads them when it opens a single file there, but not
after a search over the folder or a `cat` of several files (2.1.356). Codex
loads only those from the top folder down to the folder it was started in,
and cuts them at 32 KiB (0.178.0). This file held all the facts until
2026-12-22, and Codex did not get its last 21 entries.

**A new fact goes into the file of the folder it is about.** One that spans
folders goes here.

Codex reads these files directly. The `CLAUDE.md` beside each only imports
it (`@AGENTS.md`; the top folder's then the loop's files) and holds nothing
of its own, so they can never drift apart. Claude Code does not load a
folder's `AGENTS.md` without it (2.1.356).

**Every item added to this file or the local workflow is checked first, on
four counts.**

- **Verified:** its facts and numbers are read from the source (the diff, a
  run, a file), not remembered.
- **Required:** an agent working here would get something wrong without it.
- **Adding value:** the code, its comments and git history do not already
  say it.
- **Not a duplicate:** searched for in every AGENTS.md, the local workflow,
  the core and the README. An entry that covers it is updated instead.

A proposed item says how it passed each.

## Getting it right

- **Verify before asserting, especially about your own effects.** If
  something has not been checked, say so. A turn's summary is written from
  its tool results, read before the summary. It never calls a step "still to
  come" when a call in the same turn already did it.
- **Never guess at a function, module, option or API name.** Read the
  source or the documentation first.
- **Stop guessing after the second try.** Ask for a screenshot, a log line
  or a number. Long detours end with one observation that reasoning had not
  produced.
- **A test run takes two minutes at most. One that needs longer is asked
  for first.** Start every run under a time limit (`timeout -k 1 120`). A busy
  `nvim -l` ignores the first signal, so without `-k` it keeps running. After
  a run is stopped, find what it left running and stop only that. A
  `pgrep -f` for what it left matches the shell running the `pgrep`, whose
  command line holds the same words: the pattern names the process too, as
  `nvim.*<folder>`.
- **Text that tells the agent or a user what the agent may do states the
  principle and who acts, with no examples and no steps for each case.** In
  #16's review the owner dropped "such as a commit or deleting a file" and
  the steps for a permission prompt and a refusal: examples narrow the scope
  and lead to assumptions, and what the agent's settings do not allow is
  left to the agent. A sentence with no one acting in it, "your yes is given
  in the agent's terminal", read as the agent giving the yes.
- **"A review, step by step" is written three times: in full in the README
  and in the help page (`agent-review-usage`), and in short at the top of the
  README's Usage (#47).** A change to a step, a key or a command is made in
  all three. Tests check only the two full copies: that step 1 names
  OpenCode's command, and that step 2 names `:AgentReview open`, the whole
  command, and pressing `:` before pasting it. None checks that the three
  agree (#20's plan missed the help page's copy until its plan review,
  2026-12-05).
- **The lines `start` prints to open a review, `OPEN` and `COMMAND`, are named
  in six places besides `cli.lua`:** the skill, the help page twice (what
  `start` prints, and the setting `agent_terminal.open`), the README's
  configuration block, and a comment each in `config.lua` and `command.lua`.
  #6's plan left out the last three, which its build review found
  (2026-12-20).
- **What the agent does when a review is finished is written in three texts it
  reads: step 5 of the skill, the batch file and `final.md` (`INSTRUCTIONS`
  and `FINAL` in `batch.lua`).** A change to one is read against the other
  two, as an agent that follows them word for word would: both plan reviews of
  #56 found `final.md` saying to act and stop where the others said to wait
  (2026-12-19).
- **What happened in a past review is read from its folder,
  `.agent-review/<id>/`, before it is reproduced:** `events.jsonl` has the
  time of each batch and of the finish, a reply's file time is when it was
  written, and the file time of an `nvim.lock` marked `released` is when
  Neovim gave the review up. #57's text had the tab open; these showed it was
  closed 67 seconds before the reply (2026-12-19).
  `session.json` has the kind of review, its files and its repository. #66's
  first times were taken in a review of the working tree on a Linux disk, and
  showed no lag; the last review before the report was of 16 staged files, and
  rebuilt under a full configuration it showed the lag in its first run on
  0.13.0 (2026-12-25).
  What the agent did after a finish is in Claude Code's transcripts,
  `~/.claude/projects/<project>/*.jsonl`. #34 rested on one refused commit;
  59 finished reviews, matched to them by time, showed no second one
  (2026-12-28).
- **Leave nothing running.** Kill any server, watcher, headless Neovim or
  background job you start, in the turn you use it.

## Learning from other projects

- **Every project, document or piece of code something is learned from is
  listed under "References" at the bottom of the README.** The entry says
  what the source is, what was learned from it, its link and its license.
  It is added in the same change that uses what was learned.
- **A References entry's license is read from the project's own LICENSE
  file** (`gh.exe api repos/<owner>/<repo>/license`; its text when `spdx_id`
  is `NOASSERTION`), never from memory. #3's entries for diffview.nvim and
  nvim-tree.lua said MIT; both are GPL-3.0-or-later. Nerd Fonts' fonts are
  OFL-1.1, and only its scripts are MIT (2026-12-05).
- **Code is never copied from another project.** This includes small
  snippets. Ideas and behaviour are studied, and the code is written fresh.
