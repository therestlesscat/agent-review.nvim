# agent-review.nvim

Review what a CLI coding agent (Claude Code, Codex) changed - the working
tree, the staged changes, or a branch - side by side in Neovim. Comment on a
line or a range to ask the agent a question or to ask it to change the code.

Status: being built. The v1 plan is
[issue #1](https://github.com/therestlesscat/agent-review.nvim/issues/1);
nothing is usable yet.

## Development

Needs Neovim 0.10 or later and git. `tests/run` runs the whole suite, and
`tests/run tests/test_cli.lua` runs one file. The first run fetches
[mini.test](https://github.com/nvim-mini/mini.test) into `deps/`, which git
ignores; the suite never touches the user's own Neovim or git
configuration.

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
  it, and a file-based handback between the review UI and the agent.
- **mini.test** - <https://github.com/nvim-mini/mini.test> (MIT), part of
  mini.nvim. The test framework of this project; it is fetched by
  `tests/run` and is not part of the plugin. Learned from its documentation:
  test sets and their hooks, expectations, and driving a child Neovim
  process over RPC from a test.
