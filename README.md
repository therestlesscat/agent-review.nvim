# agent-review.nvim

Review what a CLI coding agent (Claude Code, Codex) changed - the working
tree, the staged changes, or a branch - side by side in Neovim. Comment on a
line or a range to ask the agent a question or to ask it to change the code.

Status: in design. Nothing is built yet.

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
