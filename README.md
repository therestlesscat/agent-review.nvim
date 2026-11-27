# agent-review.nvim

Review what a CLI coding agent (Claude Code, Codex) changed - the working
tree, the staged changes, or a branch - side by side in Neovim. Comment on a
line or a range to ask the agent a question or to ask it to change the code.

Status: being built. The v1 plan is
[issue #1](https://github.com/therestlesscat/agent-review.nvim/issues/1);
nothing is usable yet.

## Requirements

- Neovim 0.10 or later. The test suite passes on Neovim 0.10.0, 0.10.4,
  0.11.2, 0.11.3 and 0.12.5, each on Linux with git 2.43.
- git 2.22 or later. On Neovim 0.12.5 the test suite passes on git 2.22,
  2.23, 2.24, 2.25 and 2.43; its SHA-256 repository case runs only on git
  2.29 or later, the first that can make one. Older git (2.17 to 2.21
  tested) works with one difference: a nested repository that has no
  commits yet shows its files one by one, instead of as one "nested
  repository" row.

## Development

`tests/run` runs the whole suite, and `tests/run tests/test_cli.lua` runs
one file. The first run fetches
[mini.test](https://github.com/nvim-mini/mini.test) into `deps/`, which git
ignores; the suite never touches the user's own Neovim or git
configuration. To run it on another Neovim, put that one first on PATH:
`PATH=<folder holding its nvim executable>:$PATH tests/run`.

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
  (license not looked up). Which folders their sandboxes let a command
  write to, the reason `.agent-review` stays inside the project. The part on
  Codex was read in a summary.
