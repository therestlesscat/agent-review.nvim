# The skill and the agents that run it

Facts about how Claude Code, Codex and OpenCode install, load and run the
skill and the tool, learned the hard way. They hold for `opencode/` and
`.claude-plugin/` too.

- **Claude Code's copy of the plugin, the skill with it, comes from GitHub,
  not from the working copy:** from `main` for an install that follows
  releases, from `rc` for one added with `#rc`. A change to the skill
  reaches an agent only once it is pushed to the branch its install follows
  and the plugin updated, and a session follows the installed skill
  (`~/.claude/plugins/cache/agent-review/agent-review/<version>`). A skill
  commit's ask says so: on 2026-12-05 an update after #20's two commits, both
  unpushed, installed 0.1.0-dev.25, and the agent gave the old message. A
  session can load the working copy instead, for a live check before a push:
  `claude -p '/agent-review:review' --plugin-dir <copy>`, with the installed
  plugin turned off for that session
  (`--settings '{"enabledPlugins":{"agent-review@agent-review":false}}'`), the
  `/plugins/cache/` entries taken off PATH, and `NVIM` unset: `start` opens
  its review in the Neovim that variable names, the owner's own when the
  session runs in a Neovim terminal. The session's init message
  (`--output-format stream-json --verbose`) lists each plugin with its path,
  which shows the copy is the one used. With `--permission-mode dontAsk`, a
  command that would ask is denied instead and listed in the result's
  `permission_denials` (Claude Code 2.1.341; #45's six runs, about $0.20 each,
  2026-12-10). A check of a whole review was run with `--input-format
  stream-json` and standard input kept open, so that the end of a background
  wait starts the next turn (`work/trees/live-i56.py`; $0.33, 2026-12-19).
  A list of programs in `--allowedTools` does not cover the commands an agent
  builds from them: #59's left out `python3`, so each of its six runs had a
  refusal that was not the one looked for. In #70's first runs, each of six had
  one command refused, which joined several and held a program the list did
  not name (`mkdir`, `true`), a subshell, `$(...)` or `xargs`: none staged
  anything. A run that is to show what the agent does allows plain `Bash`, in
  a throwaway repository, and its log is read for refusals first
  ([localrule.54.refusedcommands](../.assent/WORKFLOW.md#localrule.54.refusedcommands)):
  16 such runs had none. Its agent can then write outside the repository: even
  with `TMPDIR` set to a folder of their own, #70's agents left ten files in
  Claude Code's temporary folder, which the probe lists and removes (2.1.358,
  2026-12-30). A refusal also comes as an event whose
  `message` is a string, not an object, which ended that script's reader; the
  session's own transcript, under `~/.claude/projects/`, held the whole run
  (2.1.353, 2026-12-20).
  OpenCode's copy comes from GitHub too, into its cache
  (`~/.cache/opencode/npm/<folder>/<time>/node_modules/agent-review`), a new
  `<time>` folder at each `opencode plugin update`, the old ones kept; only
  the paths in `package.json`'s `files` are copied, with `package.json` and
  `README.md` (#48, OpenCode 2.5.0).
- **What an agent does with the batch file's text is tried without a review
  in Neovim.** A script starts a review in a throwaway repository, adds and
  sends the comments in a headless Neovim (`store.add`, `send.send`), and
  gives `claude -p` the path of the batch file, to handle it and then stop
  with no wait. It ran #64's old text and its new one three times each, at 23
  to 27 seconds and $0.20 to $0.24 a run (Opus 5.6), with the same outcome in
  each three. Under the old text a change request that only asked something
  could not be `answered`: the agent added a code comment nobody asked for,
  and replied `fixed`. The suite cannot show that: it compares the text with
  its expected copy (`work/trees/live-i64.py`; Claude Code 2.1.358,
  2026-12-27). Haiku 5.5 can show a difference between two texts that Opus 5.6
  hides: on #70's files staged in part, Opus's one run with the old text staged
  its own line alone, against what the text said, while Haiku with the same
  text staged the files whole in one run of six, and in three changed the
  staged copy alone, not the file on disk. A Haiku run cost $0.003 to $0.010,
  an Opus run $0.15 to $0.22 (`work/trees/i70/live.py`, which also reads the
  file on disk; 2026-12-30).
- **To run an agent with none of this repository's or the user's
  instructions:** Claude Code with `claude -p --safe-mode --strict-mcp-config
  --no-session-persistence`, which keeps the login (`--bare` needs an API key)
  and turns the skill off too. Codex with `codex exec --ignore-user-config
  --ignore-rules --ephemeral --skip-git-repo-check --disable apps --disable
  plugins`, its model and effort named, as the defaults hold otherwise.
  Without the two `--disable`, Codex still has the ChatGPT account's apps.
  Both run on a copy outside the repository, with no `AGENTS.md` or
  `CLAUDE.md`, and are first asked what they were given (Claude Code 2.1.358,
  Codex 0.180.0, 2026-12-29).
- **Claude Code's rule `Bash(agent-review:*)` does not cover a command that
  holds a shell variable or `$(...)` outside the text of a here-document, nor
  one joined with a program that needs a rule of its own.** Refused under
  `--permission-mode dontAsk`: a variable that is set and never used,
  `--repo "$PWD"`, a reply followed by `echo "exit $?"`,
  `--base "$(git rev-parse HEAD)"`, and `git add` joined with a reply. Let
  through: several `agent-review` commands joined, and one joined with `cd`,
  `grep` or `echo done`; the text of a reply held backticks, `$HOME` and
  `$(date)`. #59's issue had blamed the joining. Step 1 of the skill and
  `INSTRUCTIONS` in `batch.lua` both ask the agent for the form that passes: a
  change to one is read against the other. What a rule covers is tried with a
  stand-in `agent-review` script on PATH and a Haiku session for each command,
  told to run it word for word, at about $0.002 each (`work/trees/i59-probe/`;
  Claude Code 2.1.353, #59, 2026-12-20).
- **In Claude Code's auto mode, a commit or a push that the final comment asks
  for is done; an amend with a force-push is refused.** In a throwaway
  repository, `commit`, `commit and push` and a push to `main` went through in
  9 of 9 runs from `final.md`. The force-push was refused in 6 of 6 from
  `final.md`, and done in 3 of 3 when the user typed the same words, and in 3
  of 3 when the user answered `yes` after the refusal. By Claude Code's
  documentation the check also reads `CLAUDE.md`, so what it refuses is tried
  in a repository without one, not in this one (`work/trees/i34/live.py`,
  $0.16 to $0.21 a run; 2.1.358, Opus 5.6, #34, 2026-12-29).
- **A probe that types into an interactive Claude Code reads the screen before
  each text, and stops when a dialog is open.** Claude Code opens dialogs of
  its own: one run's text was lost in its offer "Teach auto mode about your
  environment?", which the Enter most likely accepted, and which goes on to
  change the user's settings. `work/trees/i34/tui.py` stops there, and compares
  `~/.claude/settings.json` before and after. Text that Neovim sends to the
  agent's terminal counts as typed by the user, also in the middle of a
  command; sent without Enter, it waits in the input. An interactive session
  also asks whether to trust its folder, and keeps the answer in the user's
  settings; `claude -p` does not ask (2.1.358, #34, 2026-12-29).
- **A hook of `opencode/plugin.js` is tried in OpenCode's own code, with no
  model and nothing changed in the user's OpenCode.** In a clone of OpenCode at
  a release's tag, with its packages installed by the bun its `package.json`
  names (`bun install --frozen-lockfile --ignore-scripts --filter
  '@opencode/core'`), a test loads the plugin and runs a command on the
  stand-in remote machine of `packages/core/test/machine-path.test.ts`
  (`work/trees/i49/remote.py`). The stand-in in `tests/test_opencode.lua`
  only knows what this repository believes of OpenCode: its case expected the
  fault of #49 (2.5.0 and 2.7.0, 2026-12-29).
- **A repository on a remote machine of OpenCode (`opencode machine`) cannot be
  reviewed through the plugin:** its `agent-review` is on the computer
  OpenCode's server runs on. The README and the help page do not say so while
  OpenCode's releases keep its flag `machines` off, as the owner decided; once
  one turns it on, both get a line in Known limits (read in the code of 2.7.0,
  not run; #49, 2026-12-29).
- **Claude Code highlights a command between backticks, or in a fence with no
  language, but not an indented one; in an `sh` fence only its quoted part had
  a color.** Agents copy the form of the skill's example: 49 of 484 messages
  that gave a review to open had the command indented, as the example was from
  #33 to #6. How a message is drawn is seen with no model called: a session
  file with a made-up answer, opened with `claude --resume <id>` in tmux, with
  `CLAUDE_CONFIG_DIR` a folder of its own and `ANTHROPIC_BASE_URL` a port
  where nothing listens (2.1.353, #6, 2026-12-20).
- **Claude Code tells a working agent that a background command ended between
  two of its steps, not during one:** a review finished 3 seconds into a
  25-second command was heard of when that command ended (2.1.353, #56,
  2026-12-19). OpenCode was not tried.
- **An install check runs each agent in an empty folder of its own:**
  `CLAUDE_CONFIG_DIR=<folder> claude plugin marketplace add ...` and
  `claude plugin install`, `CODEX_HOME=<folder> codex plugin marketplace add
  ...` and `codex plugin add`. Neither needs a login for the plugin
  commands, and the owner's own setup is untouched (Claude Code 2.1.339,
  Codex 0.174.0, 2026-12-09). OpenCode's plugins load in its background
  service, so its check sets `XDG_CONFIG_HOME`, `XDG_CACHE_HOME` and
  `XDG_STATE_HOME` to folders of its own, with a `service.json` there on
  another port than the owner's; the data folder stays the owner's, for the
  model's login, and keeps the check's sessions. The scratch service is
  stopped by the process id whose environment names that configuration.
  The first `opencode plugin list` after a `plugin add` starts the service
  and says `No plugins found`; the next lists the plugin (OpenCode 2.5.0,
  #48, 2026-12-09). An agent started from inside a Claude Code
  session inherits that session's PATH, which holds the session's own
  plugin `bin/`, an older `agent-review`, before the new one: a live run
  strips the `/plugins/cache/` entries from PATH first (a live run used
  0.1.0-dev.37 until it did, 2026-12-08).
