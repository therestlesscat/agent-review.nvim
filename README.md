# agent-review.nvim

Review what a CLI coding agent (Claude Code, Codex) changed - the working
tree, the staged changes, or a branch - side by side in Neovim. Comment on a
line or a range to ask the agent a question or to ask it to change the code.

Status: being built; usable, not released. The v1 plan is
[issue #1](https://github.com/therestlesscat/agent-review.nvim/issues/1).

## Requirements

- Neovim 0.10 or later. The test suite passes on Neovim 0.10.0, 0.10.4,
  0.11.2, 0.11.3 and 0.12.5, each on Linux with git 2.43.
- git 2.22 or later. On Neovim 0.12.5 the test suite passes on git 2.22,
  2.23, 2.24, 2.25 and 2.43; its SHA-256 repository case runs only on git
  2.29 or later, the first that can make one. Older git (2.17 to 2.21
  tested) works with one difference: a nested repository that has no
  commits yet shows its files one by one, instead of as one "nested
  repository" row.

## Usage

The same, in full, is in `:help agent-review`.

### Install

**Neovim.** Install this repository with your plugin manager, as any
plugin. `require('agent-review').setup({...})` is optional: it changes the
keys and the settings, and the defaults work without it.

**Claude Code** (the plugin passes the plugin validator of Claude Code
2.1.332). In Claude Code:

    /plugin marketplace add therestlesscat/agent-review.nvim
    /plugin install agent-review@agent-review

or from a shell, `claude plugin marketplace add therestlesscat/agent-review.nvim`
and `claude plugin install agent-review@agent-review`. The plugin adds the
skill `/agent-review:review`; Claude Code's documentation says it also puts
the `agent-review` command on the PATH of the commands Claude runs.

**Codex** (these commands installed it in Codex 0.172.0). From a shell:

    codex plugin marketplace add therestlesscat/agent-review.nvim
    codex plugin add agent-review@agent-review

then start a new session. The skill is `$agent-review:review`. Codex is kept
from starting it on its own (`skills/review/agents/openai.yaml`); it is meant
to start when you name it, which has not been tried yet.

### A review, step by step

1. Ask your agent for a review: `/agent-review:review` in Claude Code or
   `$agent-review:review` in Codex, for the working tree; add `--staged` for
   the staged changes only, or `--base main` for a whole branch.
2. The agent gives you a line to run, such as
   `nvim -c 'AgentReview open 20261127-101530 /path/to/project'`. When the
   agent runs in a terminal of your Neovim, the review opens there instead.
3. Neovim shows a tab with the changed files on the left and the old and new
   side of the selected file, in Neovim's diff mode. A file opens at its first
   change; one you come back to is where you left it. `<localleader>w`
   wraps long lines in both sides, or stops.
4. Put the cursor on a line, or select several, and press
   `<localleader>c` for a change request or `<localleader>q` for a question.
   Write the comment and save it with `<C-s>`: it is a draft.
5. Press `<localleader>s`, or `S` in the file list, to send the drafts as
   one batch. You can go on reviewing while the agent works.
6. The agent changes the code or answers, and replies to each comment. The
   reply shows with the comment, and the files the agent changed are read
   again.
7. `<localleader>t` opens the thread under the cursor, where `r` writes a
   follow-up to the reply; it goes with the next batch.
8. Press `<localleader>f`, or `F` in the file list, to finish the review.
   A window opens for a final comment to the agent; `:w` or `<C-s>` there
   finishes, with the comment if one is written, and `q` cancels. The
   review turns read-only, and the agent stops waiting.
   Closing the review's tab or quitting Neovim before that asks whether to
   finish it, leave it open, or cancel.

`?` in the file list shows its keys and those of the two sides.

### Updating

The Neovim plugin, Claude Code and Codex each keep their own copy of this
repository, and each is updated on its own: the Neovim plugin through your
plugin manager; in Claude Code with
`claude plugin marketplace update agent-review` and then
`claude plugin update agent-review@agent-review`, then a restart; in Codex
with `codex plugin marketplace upgrade agent-review` and then
`codex plugin add agent-review@agent-review`, then a new session. When a
review was started by a copy at another version than your Neovim's, Neovim
says so when the review opens, and which side to update. Before the release,
each change to the tool or the skill raises the last number of its version
(`0.1.0-dev.1`, `0.1.0-dev.2`, ...), so these commands fetch it.

### Known limits

- A Neovim older than 0.9 stops with its own "unknown option" error before
  the tool can say that it needs 0.10 or later.
- Other windows on a file with comments show an empty sign column, two
  cells wide, under the default `signcolumn=auto`: a sign kept to the
  review's windows still counts for the others.
- `agent-review start` run from inside Neovim through `:!` or `system()`
  waits 5 seconds and then prints the line to open the review: that Neovim
  is busy waiting for the command and cannot open it itself.

## Development

`tests/run` runs the whole suite, and `tests/run tests/test_cli.lua` runs
one file. The first run fetches
[mini.test](https://github.com/nvim-mini/mini.test) into `deps/`, which git
ignores; the suite never touches the user's own Neovim or git
configuration. To run it on another Neovim, put that one first on PATH:
`PATH=<folder holding its nvim executable>:$PATH tests/run`.

## License

MIT; see [LICENSE](LICENSE).

## References

Projects, documents and code this project learned from. No code is copied
from any of them; ideas and behaviour are studied and implemented
independently.

- **localpr** - <https://github.com/gilles-g/localpr> (MIT). A Claude Code
  plugin that shows a local git diff as a pull-request-style page in the
  browser and hands line and range comments back to Claude. It is the
  original idea for this project. Learned from it: the review loop (comments
  sent in batches while the agent keeps working, and a reply with a verdict
  on each comment), comment kinds, re-anchoring a comment by the lines around
  it, a file-based handback between the review UI and the agent, and running
  git with options (no pager, no color, no external diff or textconv,
  unquoted paths) so that the user's git configuration cannot change the
  output the tool parses.
- **sd-webui-forge-model-manager** -
  <https://github.com/therestlesscat/sd-webui-forge-model-manager> (MIT). The
  same owner's model manager for SD WebUI Forge. Its `WORKFLOW.md`, the loop
  its changes go through from an issue to a commit, is the source of this
  repository's `WORKFLOW.md`: its steps, numbered rules and most of their
  wording, adapted to a Neovim plugin.
- **git** - <https://git-scm.com/docs> (GPL-2.0). Its documentation of the
  `diff --raw`, `diff --numstat` and `ls-files` output formats, which
  `lua/agent_review/git.lua` parses; its test for a binary file, a NUL byte
  in the first 8,000 bytes, which the same module applies to files git does
  not track and to files the repository's attributes mark as binary; and
  its `diff.autoRefreshIndex` setting, under which `git diff` rewrites the
  index when a file's time changes but its content does not.
- **Neovim** - <https://github.com/neovim/neovim> (Apache-2.0, parts under
  the Vim license). Learned from its source of `vim.system`: which releases
  turn the environment given with `clear_env` into the form a process needs,
  which `lua/agent_review/process_env.lua` goes by, and that the `timeout`
  option of `vim.system` sends TERM, while `SystemObj:wait(ms)` sends KILL.
  And from its source of `ex_diffoff` and `diff_win_options` (`diff.c`),
  `win_close` (`window.c`), and `find_wininfo` and `get_winopts`
  (`buffer.c`): how diff mode saves and restores `'wrap'`, `closeoff`, and
  which saved window options a file takes in a new window, which the
  `'wrap'` reset in `lua/agent_review/ui/layout.lua` goes by. And from its
  source of `vim.system`'s `wait` (`lua/vim/_system.lua`): it waits fast
  only, so no scheduled callback, redraw or request runs while git runs,
  which the `wait` argument in `lua/agent_review/git.lua` and
  `lua/agent_review/ui/spinner.lua` go around.
- **noice.nvim** - <https://github.com/folke/noice.nvim> (Apache-2.0). A
  Neovim plugin that replaces the message area. Learned from running it:
  it shows a message in a narrow box and cuts its end, the reason the
  loading line of `:AgentReview open` draws its mark first.
- **lazy.nvim** - <https://github.com/folke/lazy.nvim> (Apache-2.0). A
  plugin manager for Neovim. Learned from its source (its docs task,
  `lua/lazy/manage/task/plugin.lua`): it runs `:helptags` on the `doc/`
  folder of a plugin loaded from a local folder, or one just installed or
  updated, and so writes `doc/tags` into it; the reason `.gitignore`
  ignores `doc/tags`.
- **mini.test** - <https://github.com/nvim-mini/mini.test> (MIT), part of
  mini.nvim. The test framework of this project; it is fetched by
  `tests/run` and is not part of the plugin. Learned from its documentation:
  test sets and their hooks, expectations, and driving a child Neovim
  process over RPC from a test.
- **CommonMark** - <https://spec.commonmark.org> (CC BY-SA 4.0). Its rules for
  how quotes, fenced code and HTML blocks end, and for a lone carriage
  return, which the text of a batch in `lua/agent_review/batch.lua` relies
  on. Checked with **markdown-it-py** -
  <https://github.com/executablebooks/markdown-it-py> (MIT).
- **Claude Code** and **Codex** documentation -
  <https://code.claude.com/docs> and <https://developers.openai.com/codex>
  (no license stated on the pages read). Which folders their sandboxes let
  a command write to, the reason `.agent-review` stays inside the project.
  How a plugin is laid out and installed from a marketplace file, that a
  Claude Code plugin's `bin/` is on the PATH of its commands, the fields of
  a skill's header, the rules for a marketplace's name, Codex's plugin
  marketplace commands, and Codex's `agents/openai.yaml`, which keeps a
  skill from being started on Codex's own initiative. The part on Codex was
  read in a summary.
- **ponytail** - <https://github.com/DietrichGebert/ponytail> (MIT). A
  plugin for several coding agents. Learned from its README: how a
  repository installs into Codex as a plugin (`codex plugin marketplace add`
  and `codex plugin add`), and that a plugin's skill is started there as
  `$plugin:skill`.
