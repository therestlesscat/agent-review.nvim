# agent-review.nvim

Review what a CLI coding agent (Claude Code, Codex, OpenCode) changed - the
working tree, the staged changes, or a branch - side by side in Neovim.
Comment on a line or a range to ask the agent a question or to ask it to
change the code.

Status: 0.1.42, the first release. What changed in each version is in
[CHANGELOG.md](CHANGELOG.md).

## Requirements

- Neovim 0.10 or later. The test suite passes on Neovim 0.10.0, 0.10.4,
  0.11.2, 0.11.3, 0.12.5 and 0.13.0, the newest release on 21 December
  2026, each on Linux with git 2.56.1.
- git 2.22 or later. On Neovim 0.12.5 the test suite passes on git 2.22,
  2.23, 2.24, 2.25 and 2.43; its SHA-256 repository case runs only on git
  2.29 or later, the first that can make one, and its case of a repository
  git refuses to read runs only on git 2.35.2 or later, the first with that
  check. Older git (2.17 to 2.21 tested) works with one difference: a nested repository that has no
  commits yet shows its files one by one, instead of as one "nested
  repository" row.

## Usage

Once the Neovim plugin and your agent's plugin are installed (Install,
below):

1. Ask the agent for a review: `/agent-review:review` in Claude Code or
   OpenCode, or `$agent-review:review` in Codex. Add `--staged` for the
   staged changes only, or `--base main` for a whole branch.
2. Open it in Neovim: `:AgentReview open` in a Neovim open in the
   repository, or a line the agent gives you: `nvim -c '…'` in a terminal,
   or `:AgentReview open …` in a Neovim open in another folder (press `:`
   before you paste it).
3. Comment on a line or a selection: `<localleader>c` asks for a change,
   `<localleader>q` asks a question, and `<C-s>` saves it as a draft.
4. Send the drafts with `<localleader>s`. The agent changes the code or
   answers, and its reply shows with each comment.
5. Finish the review with `<localleader>f`, or at once with
   `<localleader>fc` (the final comment `commit`) or `<localleader>ff`
   (no final comment).

Each step in full is in "A review, step by step" below, and all of it is
in `:help agent-review`.

### Install

agent-review has two parts, and a review needs both:

- **the Neovim plugin**, which shows the review and takes your comments;
- **a plugin for your agent**, Claude Code, Codex or OpenCode, which gives
  the agent the review skill and the `agent-review` tool it runs.

Install the Neovim plugin once, and the agent's plugin for each agent you
use. Each keeps its own copy and is updated on its own (Updating, below).

**1. The Neovim plugin.** With lazy.nvim:

```lua
{
  'therestlesscat/agent-review.nvim',
  -- Optional: icons in the file panel (Configuration, Icons).
  dependencies = { 'nvim-tree/nvim-web-devicons' },
}
```

With Neovim 0.12's own plugin manager:

```lua
vim.pack.add({ 'https://github.com/therestlesscat/agent-review.nvim' })
```

or with any other plugin manager, as any plugin. The defaults work without
`setup()`; Configuration, below, changes the keys and the settings.

**2. Your agent's plugin**, for each agent you use.

**Claude Code** (the plugin passes the plugin validator of Claude Code
2.1.339, with three warnings that do not apply to it; they are listed in
`tests/test_adapters.lua`). In Claude Code:

    /plugin marketplace add therestlesscat/agent-review.nvim
    /plugin install agent-review@agent-review

or from a shell, `claude plugin marketplace add therestlesscat/agent-review.nvim`
and `claude plugin install agent-review@agent-review`. The plugin adds the
skill `/agent-review:review`, and puts the `agent-review` command on the
PATH of the commands Claude runs. The rule `Bash(agent-review:*)` in Claude
Code's permission settings lets Claude run that command without asking you.
It allows all of the tool, also `agent-review start --replace`, which closes
every open review, whose drafts can then no longer be sent: the skill has
the agent ask you before that, but Claude Code no longer does.

**Codex** (these commands installed it in Codex 0.174.0). From a shell:

    codex plugin marketplace add therestlesscat/agent-review.nvim
    codex plugin add agent-review@agent-review

then start a new session. The skill is `$agent-review:review`. Codex is kept
from starting it on its own (`skills/review/agents/openai.yaml`); it starts
when you name it.

**OpenCode** (installed with these commands, from `#rc`, in OpenCode
2.5.0). From a shell:

    opencode plugin add 'github:therestlesscat/agent-review.nvim#main'
    opencode service restart

The restart loads the plugin into OpenCode's background service; a TUI
started with `--standalone` loads it by itself. The plugin adds the command
`/agent-review:review`, which has the agent load the review skill, and puts
the `agent-review` command on the PATH of the commands the agent runs.
OpenCode does not start the skill on its own; it starts when you type the
command.

**3. Check it.** In Neovim, `:checkhealth agent-review` shows what Neovim
has that a review needs: the versions of Neovim, agent-review and git, the
icons and the settings; then the reviews of the repository Neovim's folder
is in, and whether a copy at another version started the newest.

**Releases and development builds.** `main`, the default branch, holds
releases; `rc` holds development builds, each change as it is made. The
commands above follow `main`.

To follow tags instead:

- lazy.nvim: `version = "*"`.
- `vim.pack`: `version = vim.version.range('*')` in the plugin's spec.
- OpenCode: `#v<version>` in place of `#main` installs that release;
  `opencode plugin update` leaves it there.

To follow `rc`:

- lazy.nvim: `branch = "rc"`.
- `vim.pack`: `version = 'rc'` in the plugin's spec.
- Claude Code: `claude plugin marketplace add 'therestlesscat/agent-review.nvim#rc'`.
- Codex: `codex plugin marketplace add therestlesscat/agent-review.nvim@rc`.
- OpenCode: `opencode plugin add 'github:therestlesscat/agent-review.nvim#rc'`.

### Configuration

With lazy.nvim, settings go in `opts`:

```lua
{
  'therestlesscat/agent-review.nvim',
  -- Optional: icons in the file panel.
  dependencies = { 'nvim-tree/nvim-web-devicons' },
  opts = { panel_width = 40 },
}
```

With any other plugin manager, call `setup()`:

```lua
require('agent-review').setup({ panel_width = 40 })
```

**Icons.** With nvim-web-devicons
(<https://github.com/nvim-tree/nvim-web-devicons>) installed, the file panel
shows an icon before each file's name, the icon nvim-web-devicons gives for
it, and an open or closed folder icon on each folder's row. The icons are Nerd
Font characters: the terminal's font has to be a Nerd Font, version 3, or they
show as boxes; `panel_icons = false` turns them off. With lazy.nvim, list
nvim-web-devicons in this plugin's `dependencies`, as above: listed only as
another plugin's dependency, it goes when that plugin goes. If you give
nvim-web-devicons options of your own, call its `setup()` before the first
review opens: the first icon the panel asks for sets it up with none, and it
takes no later `setup()`.

Each call to `setup()` replaces the settings of the call before; a setting
it leaves out has its default. A value that cannot be used keeps its
default, and Neovim warns about it. The whole configuration, every setting
and key with what it does, is below the tables of keys.

**Keys.** Each action's key is set under `keys`, by the window it works
in, as the tables below list them. For example:

```lua
require('agent-review').setup({
  keys = {
    diff = { send = '<localleader>S' },
    panel = { help = false },
  },
})
```

A value is a key, a list of keys (`{ 'q', '<Esc>' }`), or `false` for none.
Two actions of one window given one key: the one you set keeps it (of two
you set, the one lower in its table below), and Neovim warns. A key
written at its default counts as set too: in a copy of the whole
configuration, to give an action a key another action of its window has,
change that other one as well. The diff
keys, and the local leader they use, are read each time the cursor goes
into a side; the keys of the comment and thread windows each time one
opens; the file panel's when a review opens, so a review already open keeps
its own until its tab is closed and it is opened again.

The old and the new side, the review's editor windows (`diff`): two, or one
for a file that is on one side only. These keys work only there: in the file
panel, move to a file and press its open key, or press its own keys for the
next or previous file.

| Setting | Default | What it does |
|---|---|---|
| `keys.diff.change` | `<localleader>c` | New change request (Normal and Visual mode) |
| `keys.diff.question` | `<localleader>q` | New question (Normal and Visual mode) |
| `keys.diff.thread` | `<localleader>t` | Open the thread under the cursor |
| `keys.diff.next_comment` | `<localleader>n` | Next comment in this file |
| `keys.diff.prev_comment` | `<localleader>p` | Previous comment in this file |
| `keys.diff.next_file` | `<localleader>]`, `<Tab>` | Next file |
| `keys.diff.prev_file` | `<localleader>[`, `<S-Tab>` | Previous file |
| `keys.diff.send` | `<localleader>s` | Send all drafts |
| `keys.diff.finish` | `<localleader>f`, `<localleader>fd` | Finish the review |
| `keys.diff.finish_commit` | `<localleader>fc` | Finish at once, with the final comment "commit" |
| `keys.diff.finish_now` | `<localleader>ff` | Finish at once, with no final comment |
| `keys.diff.wrap` | `<localleader>w` | Turn line wrapping on or off in both sides |
| `keys.diff.layout` | `<localleader>=` | Lay the windows out again |
| `keys.diff.toggle_panel` | `<localleader>e` | Show or hide the file panel |
| `keys.diff.help` | `?` | Show these keys (Normal and Visual mode) |

A count before next or previous file moves that many files, in the sides
and in the file panel (`3<Tab>`), and stops at the last or the first. In
most terminals `<Tab>` is the same key as `<C-i>`, so in the sides `<C-i>`,
forward in the jump list, shows the next file instead; to keep `<C-i>`, set
`keys.diff.next_file = '<localleader>]'`. In the same way, `?` in a side
shows the keys instead of searching backward; to keep the search, give
the help another key (`keys.diff.help = '<localleader>?'`) or none
(`false`).

When Neovim's width changes, the review's windows are laid out again: the file
panel at `panel_width`, and the two sides equal. With fewer than 80 columns
for either (`stack_sides_when_columns_below`), the old side stands above the
new one; with more, they stand beside each other. The layout key does the same
after widths were changed by hand, or another window was opened or closed in
the review's tab.

The file panel is hidden while it would leave either side fewer than 40
columns, and comes back when there is room;
`hide_files_panel = { enabled = false }` keeps it at any width. The next and
previous file keys work without it, as do those of the sides;
`:AgentReview refresh` and `:AgentReview close` do what `R` and `q` do in the
panel.

`<localleader>e` shows or hides the file panel at any width. Hidden with the
key, it stays hidden until the key is pressed again. Shown with it, it can be
hidden again for want of room when Neovim's width changes, or by the layout
key.

The file panel (`panel`):

| Setting | Default | What it does |
|---|---|---|
| `keys.panel.open` | `<CR>` | Open a file, or toggle a folder |
| `keys.panel.refresh` | `R` | Refresh the file list |
| `keys.panel.next_file` | `<Tab>` | Next file |
| `keys.panel.prev_file` | `<S-Tab>` | Previous file |
| `keys.panel.send` | `S` | Send all drafts |
| `keys.panel.finish` | `F` | Finish the review |
| `keys.panel.layout` | `=` | Lay the windows out again |
| `keys.panel.toggle_panel` | `<localleader>e` | Show or hide the file panel |
| `keys.panel.close` | `q` | Close the review tab |
| `keys.panel.help` | `?` | Show these keys |

The comment window (`input`). The window of the final comment, opened by
Finish, takes its save and cancel keys.

| Setting | Default | What it does |
|---|---|---|
| `keys.input.save` | `<C-s>` | Save the comment as a draft (Normal and Insert mode); in the final comment window, finish the review, with the final comment if one is written |
| `keys.input.toggle_kind` | `<Tab>` | Switch between change request and question |
| `keys.input.cancel` | `q` | Cancel |

The thread window (`thread`):

| Setting | Default | What it does |
|---|---|---|
| `keys.thread.reply` | `r` | Write a follow-up |
| `keys.thread.edit` | `e` | Edit a draft |
| `keys.thread.delete` | `d` | Delete a draft |
| `keys.thread.close` | `q` | Close the window |

**The whole configuration.** Every setting and key at its default, with
what it does, to copy and edit:

```lua
require('agent-review').setup({
  -- The width of the file panel, in columns: a whole number of 10 or more.
  -- Read each time the windows are laid out: when a review's tab is made,
  -- when Neovim's width changes, and by the layout key.
  panel_width = 32,
  -- Which side of the review's tab the file panel is on: 'left' or 'right'.
  -- Read when a review's tab is made: a tab already open keeps its layout.
  panel_side = 'left',
  -- The columns each side needs to stand beside the other, its line numbers
  -- and signs included: with fewer, the old side stands above the new one. A
  -- whole number; 0 never stacks them. With a file panel 32 wide, 80 asks for
  -- a Neovim 194 columns wide. Read each time the windows are laid out.
  stack_sides_when_columns_below = 80,
  -- The file panel in a narrow Neovim.
  hide_files_panel = {
    -- Whether it is hidden while it would leave either side fewer columns
    -- than when_sides_columns_below: true or false. Read each time the
    -- windows are laid out, as when_sides_columns_below is.
    enabled = true,
    -- A whole number of 1 or more. With the other defaults the sides are
    -- stacked by then, and the panel is hidden in a Neovim under 73 columns
    -- wide.
    when_sides_columns_below = 40,
  },
  -- Whether the file panel shows an icon for each file and folder, when
  -- nvim-web-devicons is installed: true or false. Without nvim-web-devicons
  -- there are none either way, so it need not be set to false. Read each time
  -- the panel is drawn.
  panel_icons = true,
  -- The most lines the comment and thread windows grow to: a whole number
  -- of 3 or more. Read each time one of them opens.
  float_max_height = 12,
  -- Whether a review starts with long lines wrapped in both sides, as
  -- <localleader>w does. Read when a review opens.
  wrap = false,
  -- How often a review looks for the agent's replies, and for files that an
  -- error of an autocommand kept from being read again, in milliseconds: a
  -- whole number of 100 or more. Read when a review opens.
  poll_interval_ms = 1000,
  -- Whether closing a review's tab, or quitting Neovim, asks whether to
  -- finish a review that is not finished. false does what Leave open does:
  -- the tab closes and the agent keeps waiting. Read at each close and
  -- each quit.
  ask_on_close = true,
  -- Whether cancelling a comment with text typed, or deleting a draft,
  -- asks first. false does it at once, and puts the text in the unnamed
  -- register. Read at each press.
  ask_on_discard = true,
  -- Whether Send asks before it saves the files that hold drafts and have
  -- unsaved changes. false saves them unasked, then sends. Read at each Send.
  ask_on_send = true,
  -- Whether Finish opens the final comment window. false finishes at once,
  -- with no final comment, once the drafts question is answered. Read at
  -- each Finish.
  final_comment = true,
  -- For an agent that runs in a terminal inside this Neovim.
  agent_terminal = {
    -- Whether agent-review start opens the review here by itself, in a tab
    -- of its own. false: start prints the OPEN and COMMAND lines instead,
    -- and nothing opens here. Read at each start.
    open = true,
  },
  -- The keys, by the window they work in: a key, a list of keys, or false
  -- for none. The diff keys are read each time the cursor goes into a side,
  -- the comment and thread windows' each time one opens, and the file
  -- panel's when a review opens.
  keys = {
    -- The old and the new side, the review's two editor windows.
    diff = {
      change = '<localleader>c', -- New change request (Normal and Visual mode)
      question = '<localleader>q', -- New question (Normal and Visual mode)
      thread = '<localleader>t', -- Open the thread under the cursor
      next_comment = '<localleader>n', -- Next comment in this file
      prev_comment = '<localleader>p', -- Previous comment in this file
      next_file = { '<localleader>]', '<Tab>' }, -- Next file
      prev_file = { '<localleader>[', '<S-Tab>' }, -- Previous file
      send = '<localleader>s', -- Send all drafts
      finish = { '<localleader>f', '<localleader>fd' }, -- Finish the review
      finish_commit = '<localleader>fc', -- Finish at once, with the final comment "commit"
      finish_now = '<localleader>ff', -- Finish at once, with no final comment
      wrap = '<localleader>w', -- Turn line wrapping on or off in both sides
      layout = '<localleader>=', -- Lay the windows out again
      toggle_panel = '<localleader>e', -- Show or hide the file panel
      help = '?', -- Show these keys (Normal and Visual mode)
    },
    -- The file panel.
    panel = {
      open = '<CR>', -- Open a file, or toggle a folder
      refresh = 'R', -- Refresh the file list
      next_file = '<Tab>', -- Next file
      prev_file = '<S-Tab>', -- Previous file
      send = 'S', -- Send all drafts
      finish = 'F', -- Finish the review
      layout = '=', -- Lay the windows out again
      toggle_panel = '<localleader>e', -- Show or hide the file panel
      close = 'q', -- Close the review tab
      help = '?', -- Show these keys
    },
    -- The comment window, and the window of the final comment that Finish
    -- opens, which takes its save and cancel keys.
    input = {
      -- Save the comment as a draft (Normal and Insert mode); in the final
      -- comment window, finish the review.
      save = '<C-s>',
      toggle_kind = '<Tab>', -- Switch between change request and question
      cancel = 'q', -- Cancel
    },
    -- The thread window.
    thread = {
      reply = 'r', -- Write a follow-up
      edit = 'e', -- Edit a draft
      delete = 'd', -- Delete a draft
      close = 'q', -- Close the window
    },
  },
})
```

**Highlights.** Each group is linked to one of Neovim's own when a review
opens, unless it is set already: set your own with `:highlight` or
`nvim_set_hl()`.

| Group | Linked to | What it colours |
|---|---|---|
| `AgentReviewDraft` | `DiagnosticHint` | A draft |
| `AgentReviewWaiting` | `DiagnosticWarn` | A comment sent and waiting for a reply |
| `AgentReviewDone` | `DiagnosticOk` | A comment fixed or answered |
| `AgentReviewRefused` | `DiagnosticError` | A comment refused, or whose lines the agent could not find |
| `AgentReviewOpenFile` | `Visual` | The file panel's row of the file shown in the sides |
| `AgentReviewFolder` | `Directory` | A folder's icon in the file panel |

`:help agent-review-settings` has the same in full.

### A review, step by step

1. Ask your agent for a review: `/agent-review:review` in Claude Code or
   OpenCode, or `$agent-review:review` in Codex, for the working tree; add
   `--staged` for the staged changes only, or `--base main` for a whole
   branch.
2. The agent gives you a line to run, such as
   `nvim -c 'AgentReview open 20261127-101530 /path/to/project'`, or, in a
   Neovim already open in a folder of the repository, `:AgentReview open`. In
   a Neovim open in another folder, the whole command opens it, which the
   agent gives too:
   `:AgentReview open 20261127-101530 /path/to/project`. Press `:` before you
   paste it: pasted in Normal mode, it goes into your file as text.
   When the agent runs in a terminal of your Neovim, the review opens there
   instead, unless `agent_terminal.open` is off, or Codex runs under its
   default sandbox (Known limits).
3. Neovim shows a tab with the changed files, as a tree of folders, on the
   left (or the right, with `panel_side`) and the old and new side of the
   selected file, in Neovim's diff mode. A file opens at its first change; one
   you come back to is where you left it. An added or a deleted file shows its
   one side alone, the whole width, and its bar says why. `<localleader>w`
   wraps long lines in both sides, or stops. In a Neovim too narrow for both
   sides beside each other, the old one stands above the new one.
   `<localleader>=` makes them equal again, as a change of Neovim's width
   does by itself. `<localleader>e` shows or hides the file panel, which is
   hidden by itself when Neovim is too narrow for it.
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
   finishes, with the comment if one is written, and `q` cancels. With
   `final_comment = false`, it finishes at once instead. The review turns
   read-only, and the agent stops waiting.
   `<localleader>fd` does the same as `<localleader>f` with no wait. After
   `<localleader>f`, with `'timeout'` on (Neovim's default), Neovim waits
   `'timeoutlen'` (1 second by default) for a longer key, and a `c`, `f` or
   `d` typed in that time runs `<localleader>fc`, `<localleader>ff` or
   `<localleader>fd` instead.
   `<localleader>fc` finishes at once with the final comment `commit`, and
   `<localleader>ff` with none: no question, no window. With drafts left,
   both finish nothing and name the drafts: send them first, or finish with
   `<localleader>fd`.
   Closing the review's tab or quitting Neovim before that asks whether to
   finish it, leave it open, or cancel.
   After the finish, the agent decides whether to do what the final comment
   asks. The final comment overrides none of the agent's permission
   settings: the agent handles it as any request of yours, within them. In
   Claude Code, a `commit` there is not your go-ahead for a commit its
   settings ask about, so it may ask for it in its terminal.

`?` in the file list or in a side shows the keys of the file list and of
the two sides.

### Updating

The Neovim plugin, Claude Code, Codex and OpenCode each keep their own copy
of this repository, and each is updated on its own: the Neovim plugin
through your plugin manager; in Claude Code with
`claude plugin marketplace update agent-review` and then
`claude plugin update agent-review@agent-review`, then a restart; in Codex
with `codex plugin marketplace upgrade agent-review` and then
`codex plugin add agent-review@agent-review`, then a new session; in
OpenCode with `opencode plugin update`, which the running service loads at
once. OpenCode's service also fetches new commits when it starts and, by
its documentation, every 24 hours. Each update leaves the previous
version's folder in OpenCode's cache, which keeps a review in progress
working. When a
review was started by a copy at another version than your Neovim's, Neovim
says so when the review opens, and which side to update. When the two
copies do not work together, Neovim does not open the review: a dialog says
which side to update, and to start a new review, and an agent running in a
terminal of that Neovim gets `REFUSED` with the same words. A review that is over still opens
read-only. A release is
tagged on `main` (`v0.1.42`). On `rc`, each change to the Neovim plugin,
the tool or the skill raises the last number of its version (`0.1.43`,
`0.1.44`, ...), so a copy that follows `rc` fetches each one; a release
takes the version `rc` has then. What changed in each version is in [CHANGELOG.md](CHANGELOG.md).

### Known limits

- A Neovim older than 0.9 stops with its own "unknown option" error before
  the tool can say that it needs 0.10 or later.
- Other windows on a file with comments show an empty sign column, two
  cells wide, under the default `signcolumn=auto`: a sign kept to the
  review's windows still counts for the others.
- `agent-review start` run from inside Neovim through `:!` or `system()`
  waits 5 seconds and then prints the line to open the review: that Neovim
  is busy waiting for the command and cannot open it itself.
- The newest review is told by its folder's name, which is the time it
  started. A folder named with a later time, made while the clock was
  ahead or copied in, is taken as the newest by `:AgentReview open` with no
  id, and by `status` and `wait` without `--session`. The agent's own
  commands name their review, and are not affected.
- Two Neovims that take the same review within a few milliseconds of each
  other can both write to it for that moment: taking it over is not an
  exclusive step.
- Under Codex's default sandbox, the review does not open by itself in the
  Neovim Codex runs in: the sandbox refuses the connection to that Neovim.
  Codex gives the line to open it instead, and `:AgentReview open` in that
  Neovim opens it. Setting `sandbox_workspace_write.network_access = true`
  in Codex's configuration lets the connection through, and also lets every
  command Codex runs reach the network.
- Claude Code and OpenCode put the plugin's `agent-review` on the PATH after
  the folders already there. Another `agent-review` earlier on your PATH,
  such as one linked from a clone of this repository, is the one the agent
  runs.
- From Neovim 0.13, Neovim watches the files it has loaded. When the agent
  changes a file whose new side holds unsaved changes, Neovim asks about it
  by itself with its `W12` question, about two seconds later, with no key
  pressed. Enter or `O` keeps your text; `L` loads the agent's version, and
  `u` then brings your text back.

## Development

`tests/run` runs the whole suite, and `tests/run tests/test_cli.lua` runs
one file; several can be named. It runs on a copy of the working tree in the
temporary folder, each file's cases split over eight Neovims. As many Neovims
run at once as half the machine's processors, at least four. It prints the
output of those with a case that failed or has a note, then how many cases
ran. The first run fetches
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
  its changes go through from an issue to a commit, was the source of this
  repository's own `WORKFLOW.md`: its steps, numbered rules and most of
  their wording, adapted to a Neovim plugin. That loop is now kept in
  `.reverse-ponytail/` (reverse-ponytail, below). The model manager's
  `CHANGELOG.md` is the source of this repository's changelog format: a
  heading per minor version with its dates and a paragraph, and a line per
  version under it.
- **reverse-ponytail** - <https://github.com/therestlesscat/reverse-ponytail>
  (MIT). The same owner's development loop for Claude Code and
  Codex, combined from model-manager's loop and this repository's own. Its
  core, copied into `.reverse-ponytail/core/`, holds the loop this
  repository follows from an issue to a commit; `.reverse-ponytail/WORKFLOW.md`
  holds this repository's own rules and settings on top of it.
- **diffview.nvim** - <https://github.com/sindrets/diffview.nvim>
  (GPL-3.0-or-later). A Neovim plugin that shows a git diff in a tab of its
  own, with a file panel. Learned from its documentation: the file panel as
  a tree of folders, with a folder that holds only one folder joined into
  one line, folders that close and open, the counts of a closed folder
  shown on its line, and `<Tab>` and `<S-Tab>` for the next and previous
  file.
- **nvim-tree.lua** - <https://github.com/nvim-tree/nvim-tree.lua>
  (GPL-3.0-or-later). A file explorer for Neovim. Learned from its
  documentation: a tree that follows the file shown, opening the folders
  above it.
- **nvim-web-devicons** - <https://github.com/nvim-tree/nvim-web-devicons>
  (MIT). The icon of a file, and its colour, by its name; the file panel
  calls its `get_icon()` when it is installed. Learned from its source: how
  `get_icon()` finds a file's icon and that it sets itself up on its first
  call.
- **Nerd Fonts** - <https://www.nerdfonts.com> (fonts OFL-1.1, scripts MIT).
  Fonts that add icons at fixed code points; the file panel's folder icons
  are U+F07C and U+F07B, Font Awesome's folder icons in Nerd Fonts, written
  as their UTF-8 bytes.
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
  And from its source of `vim.health` (`runtime/lua/vim/health.lua`): a
  page is found as `lua/**/<name>/health.lua` and named by its folder,
  which `lua/agent-review/health.lua` goes by.
  And from its documentation of `vim.pack.Spec` (0.12.7): with no `version`
  it follows the default branch, a string names a branch, tag or commit,
  and `vim.version.range()` takes the highest tag inside the range; the
  forms the README's Install gives, each run against a copy with `main`,
  `rc` and two tags.
  And from its source of `file_fsync` (`src/nvim/os/fileio.c`, 0.11.3): the
  errors by which a storage says that it cannot wait for the disk, which
  `to_disk` in `lua/agent_review/files.lua` counts as done, as Neovim does.
- **The Linux kernel's documentation of ext4** -
  <https://www.kernel.org/doc/html/latest/admin-guide/ext4.html> (GPL-2.0),
  and a message by ext4's maintainer -
  <https://lists.openwall.net/linux-ext4/2022/09/01/26> (no license stated).
  A program that replaces a file by a rename has to call `fsync()` on the new
  one first; ext4's own cover for programs that do not is no guarantee. The
  reason `write_atomic` in `lua/agent_review/files.lua` waits for the disk.
- **The Old New Thing** -
  <https://devblogs.microsoft.com/oldnewthing/20190517-00/?p=102500> (no
  license stated). A blog on Windows by an engineer at Microsoft: the same
  order there, a temporary name, a flush and then the rename, and its cost.
- **noice.nvim** - <https://github.com/folke/noice.nvim> (Apache-2.0). A
  Neovim plugin that replaces the message area. Learned from running it:
  it shows a message in a narrow box and cuts its end, the reason the
  loading line of `:AgentReview open` draws its mark first.
- **lazy.nvim** - <https://github.com/folke/lazy.nvim> (Apache-2.0). A
  plugin manager for Neovim. Learned from its source (its docs task,
  `lua/lazy/manage/task/plugin.lua`): it runs `:helptags` on the `doc/`
  folder of a plugin loaded from a local folder, or one just installed or
  updated, and so writes `doc/tags` into it; the reason `.gitignore`
  ignores `doc/tags`. And from its source of `get_main`
  (`lua/lazy/core/loader.lua`) and `normname` (`lua/lazy/core/util.lua`);
  `get_main` lists a plugin's modules with Neovim's `vim.loader`, which
  lazy.nvim puts in place of its own cache (`lua/lazy/init.lua`): without
  `main`, a spec's `opts` go to the first top-level module, a folder under
  `lua/` counted as one, whose name matches the plugin's once both are
  lowercased and cut to their letters, in the order of a hash table; the
  reason `lua/agent_review/init.lua` returns the entry module,
  `agent-review`.
  And from its source under `lua/lazy`: it does nothing of its own for
  health pages, so a plugin loaded only on its command has no page until
  it loads, as `agent-review-health` in the help page says.
  And from its source of version ranges (`lua/lazy/manage/semver.lua`):
  `Range:matches` refuses a version whose pre-release label differs from
  the range's, so `version = "*"` never matches a tag such as
  `v0.1.0-rel.41`, and labels are compared as text; the reason a release's
  build count is the third number (`0.1.42`).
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
- **OpenCode** - <https://opencode.ai/docs> and
  <https://github.com/anomalyco/opencode> (MIT; no license stated on the
  documentation pages read). Learned from its documentation and from the
  code bundled with OpenCode 2.5.0: how a plugin is installed from a git
  repository (`opencode plugin add`) and updated, the plugin API that adds a
  skill, a command and a hook on the environment of the agent's commands, a
  skill kept from the agent's own initiative (`autoinvoke`), and that a
  command run in the background wakes the agent when it ends.
- **ponytail** - <https://github.com/DietrichGebert/ponytail> (MIT). A
  plugin for several coding agents. Learned from its README: how a
  repository installs into Codex as a plugin (`codex plugin marketplace add`
  and `codex plugin add`), and that a plugin's skill is started there as
  `$plugin:skill`.
