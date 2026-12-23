## reverse-ponytail

If your session-start text already holds the reverse-ponytail core (Claude Code imports it, and Codex's plugin hook hands it), skip this block.

Otherwise, before any task, and again after a compaction, read these whole, in this order:

1. `.reverse-ponytail/core/WORKFLOW.md`: the core's rules. The cases each rule was learned from are in `.reverse-ponytail/core/WORKFLOW-BACKGROUND.md`: read a rule's background there when its edge is unclear, not at the start.
2. Each file in `.reverse-ponytail/core/adapters/`: the procedures this project chose.
3. `.reverse-ponytail/WORKFLOW.md`: this project's local workflow.
4. `.reverse-ponytail/settings.json`, and `.reverse-ponytail/settings.local.json` if it exists: the values the adapters use.

# Working on agent-review.nvim

A Neovim plugin, with a small command-line companion and per-agent adapters,
for reviewing what a CLI coding agent (Claude Code, Codex, OpenCode)
changed: the working tree, the staged changes, or a branch, shown side by
side in Neovim.
The reviewer comments on a line or a range of lines, and the agent answers
the question or changes the code.

**Every change goes through reverse-ponytail's loop, as the block above
names it: its core in `.reverse-ponytail/core/` and this repository's local
workflow, `.reverse-ponytail/WORKFLOW.md`. Read them before any task.** They
hold the steps from taking an issue to committing, each with its rules and
where they come from. This file holds the rest: what spans the whole
repository, and the facts about the code and its tests that were learned
the hard way.

Codex reads this file directly. `CLAUDE.md` only imports this file and the
loop's files (`@AGENTS.md`, then its reverse-ponytail block) and holds
nothing of its own, so they can never drift apart.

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
- **An error message of the tool is read by the agent, which may do what it
  says.** It is written to be safe when followed to the letter. One said to
  delete a folder that also held the user's own comments.
- **A `vim.system` call with `clear_env` takes its `env` from
  `process_env.exact()`.** A plain table works only from Neovim 0.11.3.
- **`vim.uv.walk` ends Neovim 0.10.0 with a core dump,** even with an empty
  callback; 0.11.2 and 0.12.5 are not affected (measured 2026-11-26). A test
  that needs a timer finds it by wrapping `vim.uv.new_timer` before the code
  makes one, as `tests/test_lock.lua` and `tests/test_watch.lua` do.
- **In a headless test Neovim, `:checktime` on a changed file under
  `noautoread` shows nothing:** no W11 question, no message, no reload, and
  `child.is_blocked()` stays false. It does fire `FileChangedShell`, so a
  test that must tell whether Neovim checked a file counts that event.
- **`:checktime` misses a change whose file time is the same, or exactly one
  second apart, and a bare one skips a file shown in no window.** Two writes
  a test makes back to back mostly share one time (1,961 of 2,000 pairs), so
  a case that writes a file twice passes or fails by the clock. Such a test
  sets each write's time two seconds after the last (`vim.uv.fs_utime`), as
  `commented` in `tests/test_watch.lua` does. A hidden file is checked only
  by `:checktime <buffer>` (0.10.0, 0.11.3, 0.12.5 and 0.12.7, #53,
  2026-12-15).
- **From Neovim 0.13, Neovim watches each file it has loaded and checks it
  by itself when it changes on disk** (`runtime/plugin/autoread.lua`,
  augroup `nvim.autoread`), with no `:checktime`: a test Neovim gave E211
  for a loaded file a case deleted, and its `W12` question comes about two
  seconds after the agent changes a file with unsaved text (Known limits in
  the README). A case that must see only the review's own checks deletes
  that augroup in the child on 0.13, as the E211 case in
  `tests/test_watch.lua` does (#61, 2026-12-22).
- **A `vim.system` call that may wait on another process is ended with
  `SystemObj:wait(ms)`, not the `timeout` option.** The option sends TERM,
  which a Neovim that never answers ignores; `wait(ms)` sends KILL
  (`lua/vim/_system.lua`, 0.10 and 0.11).
- **A window-local option set in a review window follows its buffer** into
  the user's next window, also after the review closes: Neovim gives a buffer
  the options it last had. They are taken off (`diffoff`, an empty bar)
  before a buffer leaves a review window. `'wrap'` cannot simply be left to
  `:diffoff`: it turns `'wrap'` back on from the value saved at `:diffthis`
  only when `'wrap'` is off at that moment, and when one side closes,
  Neovim's `closeoff` runs `:diffoff!` in the other side before that side's
  own close. So the review puts diff mode's `nowrap` back in every diff
  window of its tab before diff mode goes off (`unwrap` in `ui/layout.lua`;
  `ex_diffoff` in `src/nvim/diff.c`, `win_close` in `src/nvim/window.c`; 47
  cases on all five Neovims, 2026-12-01).
- **`nvim_win_text_height().all` counts the diff filler rows above a line,
  and other plugins' virtual lines.** One line's own rows are `all` less its
  `diff_filler()`: taking `all` alone put #10's padding a row off below every
  added or deleted line (0.10.0 and 0.12.5, 2026-12-01).
- **A namespace kept to windows with `marks.scope` holds one set of
  windows.** On 0.11 and later `nvim__ns_set` replaces the windows, so each
  review needs a namespace of its own; on 0.10 a mark shows in other windows
  unless it carries `scoped = true` (seen on 0.10.0, 0.11.2 and 0.12.5,
  2026-12-01). `nvim__ns_set` refuses the whole list when one window in it
  is closed (`Invalid window id`), and `marks.scope` calls it under `pcall`,
  so the old windows stay with no error: only windows that are there are
  passed (#38, 0.11 and later).
- **A sign column with `'signcolumn'` set to `auto` takes its width at the
  next redraw.** A height measured right after a sign is placed uses the old
  width: #10's padding was a row off after a draft was saved, and measuring
  from `vim.schedule` fixed it (0.10.0, 0.11.2, 0.12.5, 2026-12-01).
- **In a mini.test `pre_case` hook, `H.tmpdir()` and `H.repo()` are removed
  when the hook ends** (`MiniTest.finally` runs then). They are made in the
  case; `tests/test_keys.lua` and `tests/test_lock.lua` wrap each case for
  it. `MiniTest.finally` runs its callbacks first in, first out
  (`deps/mini.test/lua/mini/test.lua`, 387 and 1779): a cleanup that must run
  before a folder is removed, such as giving it back its permissions, is
  registered before the `H.repo()` or `H.tmpdir()` that made it. Registered
  after, the removal fails and Neovim prints `E484` in the run's line of
  results, with no case failing (`tests/test_sides.lua`, until #20).
- **In Lua, `ok, err = a and f()` keeps one value and drops the error.** Call
  `f()` by itself. And `a and f() or c` gives `c` when `f()` returns nil:
  #10's closed-fold skip never ran.
- **A suite run is judged by the exit code of `tests/run`.** A file's cases
  are split over eight Neovims, and each with a failure or a note prints its
  own `Fails (N)` line, so those are not the run's result; a file that does
  not load prints none. The output keeps its ANSI colour codes, also in a
  file: a grep for `FAIL` runs after `sed 's/\x1b\[[0-9;]*m//g'` (#4's first
  break run counted no failing case for any of its 11 breaks, 2026-12-02).
- **The suite runs on a copy of the working tree in the temporary folder,
  without `.git`, `work/`, `deps/`, `.agent-review/` and `.claude/`** (#46):
  `H.root` is the copy, not a git repository, and an error trace names files
  there.
- **A test file makes its cases in the same order in every process: from a
  table with names as keys, with `vim.spairs`, never `pairs`.** `tests/run`
  splits a file's cases by their place among eight Neovims, and the order of
  `pairs` differs from one process to the next: one case was skipped and
  another run twice, with the right total (#46, 2026-12-16). `tests/run` now
  names such cases and fails. Nor can a case count on another case of its file
  having run before it.
- **The suite is run with the session's `PATH` as it is.** In #51 the
  installed plugin's `bin/` was taken off it by hand, and that hid two new
  cases that failed with the plugin there (2026-12-16).
- **`tests/test_adapters.lua` runs the installed `claude plugin validate`,**
  so a Claude Code update can fail it with no change here, as 2.1.336 did
  with a new warning about the plugin's `bin/` folder (#30). The validator's
  time grows with each folder under the one it is given, git-ignored ones
  and nested repositories too, at about 4 ms a folder on the Windows drive:
  with 2,872 folders, most under `work/`, the repository took 10.6 s and ran
  past `H.run`'s 10 seconds, against 0.6 s for its 85 tracked files alone on
  the same drive (2.1.337, 2026-12-06). So the case validates
  `tests/run`'s copy, which leaves those folders out; its limit is not the fix.
- **A child Neovim answers requests while it waits in a plain `vim.wait`,**
  so a test can read its state halfway through a command that waits. Such a
  test waits for the command's effect, such as a message, not for a fixed
  time. Messages shown before the command are taken off first, or the wait
  ends on one of them: a case of #43 passed that way with its protection
  taken out. `vim.system():wait()` also calls `vim.wait`, so a test that wraps
  `vim.wait` filters for its own call; but it waits fast only
  (`vim.wait(ms, fn, nil, true)` in `lua/vim/_system.lua`): no request is
  answered, no `vim.schedule` callback runs and nothing is redrawn until the
  job ends, and Ctrl-C kills the job (signal 9). During a plain wait, keys
  typed run after the command ends, and a request answered in the middle of
  a typed command reads mode `n` (#14; 0.10.0, 0.11.3, 0.12.5; 2026-12-01).
- **What stops on Ctrl-C asks whether the wait was stopped, not whether the
  command was killed.** A git command that ends at the same moment keeps its
  normal result, so `:AgentReview open` went on in 36 of 800 runs under load
  (0.10.0 and 0.12.7). A git command added to the listing takes `wait`, waits
  through `result` (`git.lua`), and passes its stop on (#31, 2026-12-16).
- **A killed stand-in script can keep `vim.system` waiting: its `sleep` child
  holds the output pipe.** Killed after 0.2 s, `sh -c 'sleep 2; exit'` ended
  after 2.0 s on 0.12.7 and 0.2 s on 0.10.0. With the child's output sent to
  `/dev/null`, it ended after 0.2 s on both (#31, 2026-12-16).
- **In a message the plugin shows, what changes goes first.** Under noice,
  at 80 columns, a message shows in a box at the top right cut to about 31
  characters with "…": #14's mark at the end of
  `agent-review: opening review <id> /` never showed; drawn first, it turned
  (seen in tmux under noice, 2026-12-02). At 120 columns the box holds 47
  characters (#57, 2026-12-19). A `confirm()` dialog under noice is
  a box as wide as the screen, 76 columns inside at 80, and each line is cut
  at its edge where plain Neovim wraps it: the refusal lost its versions
  until `fit` (`ui/question.lua`) broke its text into lines (#37, seen in tmux
  under noice, 2026-12-17). The buttons are centred under the longest line and
  cut with it, and with noice's `long_message_to_split`, a question of 20
  lines or more goes to a split that shows no buttons. So `question.confirm`
  breaks each text into lines and stops at 10 (#58, seen in tmux under noice,
  2026-12-19).
- **With `'clipboard'` set to `unnamed` or `unnamedplus`, a plain `p` pastes
  the clipboard, not text that a message says is in the unnamed register;
  `""p` always pastes that text.** A message that offers text there names
  those keys, and early, as noice cuts its end (above). After a quit the text
  is there only if `'shada'` keeps it, by default up to 50 lines (#43, seen in
  tmux on 0.10.0 and 0.12.5, 2026-12-21).
- **`vim.fn.strdisplaywidth()` measures a text as the current window draws
  it:** `'showbreak'`, the number and fold columns and the window's width
  count when `'wrap'` is on. Text for a dialog or a message is measured with
  `vim.api.nvim_strwidth()`. A loop that cut a word until it fitted never
  ended in a window 4 columns wide (0.10.0 and 0.12.5, #58, 2026-12-19).
- **A message longer than `v:echospace` puts Neovim at the hit-enter
  prompt; one as long does not** (68 cells showed none at 80 columns, 69
  did; 0.10.0 and 0.12.5). Under the default `ruler`, `showcmd` and
  `laststatus=2` it is the width less 12; without a status line it is less
  (51 at 80 columns), with `noshowcmd noruler` more (79). A message that
  must not prompt is measured against `v:echospace`, never the width (#18,
  2026-12-06).
- **After an error message, any message puts Neovim at the hit-enter
  prompt.** `vim.notify` at error level writes with `nvim_err_writeln`, and
  the next message goes on a line of its own: an error followed by info or
  another error prompted at 80 columns, also from two scheduled callbacks;
  info followed by an error prompted on 0.10.0 only (0.10.0, 0.12.5).
  Messages that go together after an error are joined into one, as
  `command.remote` does (#18, 2026-12-06).
- **In Terminal mode with `'showmode'` on, Neovim draws `-- TERMINAL --`
  over a message on the last line at its next redraw.** On 0.12.5 every
  message went; on 0.10.0 an info message went once the terminal printed,
  and an error stayed. The message stays in `:messages`, and under noice it
  shows. `command.remote` shows its message again once Terminal mode ends.
  A test reads the last line from the last row of `child.get_screenshot()`,
  with a screen attached (`screen` in `tests/test_remote.lua`) (#36, seen
  in tmux, 2026-12-07).
- **A request from another process waits while Neovim waits at a prompt.**
  `--remote-expr` goes through `nvim_eval`, which Neovim does not run at a
  hit-enter or "more" prompt, or (on 0.10) in `confirm()`; and a message
  shown inside a request that causes a prompt holds that request's own
  answer, so `command.remote` shows its messages from `vim.schedule`. Only
  api-fast calls such as `nvim_get_mode` are answered there. Its `blocking`
  is also true while a key sequence is pending (`g`, `"`, `<C-w>`, a
  mapping's first key until `timeoutlen`), so a prompt is told by a mode
  starting with `r`. Inside `system()` Neovim answers nothing, not even
  `nvim_get_mode` (#18, 0.10.0 and 0.12.5, 2026-12-06).
- **A headless test Neovim shows no prompt; a test that needs one attaches
  a screen over a raw socket** (`screen` in `tests/test_remote.lua`): an RPC
  channel is closed by the redraw messages ("Invalid channel"). While the
  child waits at a prompt, mini.test refuses `child.v` and `child.fn`;
  `child.api.nvim_get_mode` still works, so the server name is read before
  the keys are typed. With a screen, `confirm()` is mode `r?`, blocking only
  on 0.10, and mode `c` on 0.11.2 (#18, 2026-12-06).
- **A key that starts a longer key in the same mode waits for `timeoutlen`,
  and a mini.test child is blocked until it runs.** The diff keys are
  buffer-local mappings without `nowait` (`M.attach` in `ui/keys.lua`). Once
  `<localleader>fc` existed, a test that typed `,f` and then called
  `child.lua` failed with "Can not use `child.lua` because child process is
  blocked" (7 cases in `tests/test_loop.lua`, #52). `,f` followed by more
  keys in the same `type_keys` passes, as the next key ends the wait. Such a
  test presses a key that runs at once, or sets `timeoutlen` low and waits in
  the test's own process (`vim.uv.sleep`). `child.api.nvim_get_mode()` is
  answered while the child is blocked: a test that asserts
  `{ mode = 'n', blocking = false }` right after the keys tells a key that
  ran as two. On the code before #52, `,f` then `c` left mode `no`, and `,f`
  then `f` left `blocking` true (0.12.5, 2026-12-13).
- **To run keys with nothing scheduled running between them, a test uses a
  macro (`@q`).** `nvim_input` hands the keys over in turn, and callbacks put
  off with `vim.schedule` run between them, so a bug that needs them to wait
  does not show. The other way round, the diff keys reach a newly shown
  file's buffer through such a callback (`sync_keys` from `BufEnter`): a test
  that presses next file several times presses once per `child.type_keys`
  call. Several presses inside one `child.lua` call step once, on the old
  code and the new alike, and the test passes without stepping (#3 plan
  review, 2026-12-05).
- **Two reviews of different repositories opened in one test case can
  clash.** A review's buffer names hold its session id
  (`agent-review://<id>/files`), which is its start time to the second, and
  two repositories number their sessions apart. A second review started in
  the same second is refused ("there is a buffer ... already", `scratch` in
  `ui/layout.lua`). The test then passes or fails by the clock: such cases go
  in separate test cases, not behind a sleep.
- **A test that closes a review answers its question, or sets
  `ask_on_close = false`:** unanswered, the stub cancels and the tab stays. A
  case that then opens another review compares `review().dir` too, or it reads
  the old one: the last step of a case of #43 could not fail (2026-12-21).
- **A review opens in a new tab right after the current one, and the tabs
  after it move right:** a second review opened from tab 1 is tab 2, and
  the first moves to tab 3. A test that checks a tab number in a message
  counts from the current tab (#36, 2026-12-07).
- **A test that opens a help page puts its folder first on the child's
  runtime path, never in its place.** On 0.12.5, Neovim's own
  `ftplugin/help.lua` starts treesitter with the vimdoc parser, which it
  finds on the default runtime path; with the path replaced, `:help` fails
  there. `tests/test_help.lua` prepends its copy and asserts that only the
  copy's page is found.
- **`:checkhealth <name>` finds a page at `lua/**/<name>/health.lua` and
  names it by that folder.** The page is `lua/agent-review/health.lua`,
  beside `lua/agent-review.lua`: in `lua/agent_review/` it would answer only
  `:checkhealth agent_review`, and `:checkhealth agent-review` would say
  `No healthcheck found` (`runtime/lua/vim/health.lua`; run on 0.10.0 and
  0.12.5, #40). A plain `:checkhealth`, which runs every page, ends a
  headless 0.10.0 with signal 11 also without this plugin, so a test always
  names the page (2026-12-07).
- **In diff mode, moving one side's cursor moves the other side's to the
  matching line.** A test that checks each side's own cursor move needs
  lines added or deleted between the sides: with 3 lines deleted, the old
  side lands on 103 instead of its own 100.
- **A Neovim started with `--listen` on a socket path over about 108 bytes
  has no server.** A headless one under the scratchpad (a 110-byte path)
  exited with status 1 and opened nothing (0.12.5, 2026-12-01). A live check
  there gives the Neovim no socket, and has it quit by itself
  (`vim.defer_fn`, then `qa!`).
- **Inside an autocommand, Neovim runs no nested autocommands unless it is
  made `nested`:** inside a `BufWriteCmd` one, a file written skips its own
  `BufWritePost`. So Finish asks its questions before it opens the final
  comment window, not in the window's save (run on 0.10.0, 0.11.3 and 0.12.5,
  2026-11-30). The same holds for `OptionSet`: a `:diffoff!` run by
  `check_sides` from `BufEnter` fires none, so a reset that depends on
  `OptionSet` misses it; only a case that leaves a side by `:edit` showed this
  (2026-12-01). And in `ExitPre`: closing a review's tab there fired no
  `WinClosed`, so the quit's answer was lost, and closing the comment window
  fired no `WinLeave`, so its draft went unsaved; the `ExitPre` autocommand is
  made `nested = true` (#12 commit 3, 2026-12-02).
- **Under `pcall`, an error ends the read of a file; under `silent!` it does
  not, but an autocommand's own `pcall` no longer sees errors.** Neovim runs
  `pcall(vim.cmd, …)` and `pcall(vim.fn.bufload, …)` as inside a `:try`. When
  a `BufReadPre` autocommand fails, or a swap file's `E325` meets any
  `BufReadPre` autocommand, the file opens empty. A failed reload keeps the
  old text with lines added and `changedtick` unchanged, which is how
  `checktime` in `ui/layout.lua` tells it (384 combinations on each of the
  six Neovims, none missed). Under `silent!` the file is read, but
  `pcall(vim.cmd, 'nosuchcommand')` in an autocommand returns true (0.10.0
  and 0.12.5). So a command that runs the user's autocommands is first run
  without `silent!`, and so is the command in a test or probe of one that
  fails: #54's first probe for lost text ran `silent! AgentReview refresh`,
  and missed that the prototype threw away unsaved text (0.12.5,
  2026-12-16).
- **A message at error level from inside an autocommand shows Neovim's
  `Error in <event> Autocommands for ...` line above it;** one at warning or
  info level shows alone. The final comment window's save runs in
  `BufWriteCmd`, so its refusals show that way (#4, 2026-12-02). From a
  `ModeChanged` one, the two lines put Neovim at the hit-enter prompt, so
  #36's repeat is shown from `vim.schedule` (seen in tmux on 0.10.0 and
  0.12.5).
- **Called from Lua, `confirm()` throws `Keyboard interrupt` on Ctrl-C, where
  Esc returns 0** (the bare string, no prefix; in a key's callback, a user
  command, a scheduled callback and an autocommand; 0.10.0 and 0.12.5,
  2026-12-02). Every question goes through `question.confirm`
  (`ui/question.lua`), which reads it as Esc; a new `vim.fn.confirm` call
  brings #17's traceback back. A test stub that stands in for Ctrl-C throws
  `error('Keyboard interrupt', 0)`: without level 0, Lua puts the file and
  line first, and the error reads as another.
- **A `confirm()` asked while Neovim starts (`nvim -c`) is drawn and waits
  for its key, like any other:** it needs no wait for `VimEnter`. Its text is
  not kept in `:messages`, so what it says is lost once it is answered. In a
  one-button dialog, Enter, Esc and the button's letter answer it, and other
  keys, such as `x` and `j`, do nothing; Enter or the letter typed for
  something else answers it unread (#37, 0.10.0 and 0.12.5, 2026-12-17).
- **On Neovim 0.11 and later, `confirm()` runs scheduled callbacks and timers
  while it waits for a key; 0.10 runs them after.** After `:tabclose`, each of
  a review's three `WinClosed` callbacks asked its own close question, nested
  in the first (depth 3, 0.12.5; 0.10.0 asked once). So a question needs a
  guard of its own (`review.asking`), and what runs on a timer holds off while
  it is set. A test stub shows it by waiting in a plain `vim.wait` before it
  answers; a flag it sets meanwhile is a count, as questions nest.
- **`ExitPre` fires for `:qa`, `:qa!`, `:wqa` and `:xa`;** with a review's tab
  open, no quit of one window reaches it. Closing the window the quit was
  typed in stops the quit, with no message: a plain window is split first, so
  a copy stays; a floating window typed in is closed (0.10.0 and 0.12.5,
  2026-12-01 and 02). `:wqa` and `:xa` write after `ExitPre`, so a stopped one
  has written nothing; `:wq` and `:x` write before it. `:cq` fires only
  `VimLeavePre`.
- **A mini.test child stops with `0cquit`, which fires no `ExitPre`.** Once a
  child has quit by itself, `child.is_running()` still says true and
  `child.type_keys` raises: a test tells by `vim.fn.jobwait({ child.job.id },
  ms)[1] == -1`, and types a quit through `pcall`. `type_keys` also raises
  when the keys set `v:errmsg`, so a stub's error reached by a key fails the
  test (`deps/mini.test/lua/mini/test.lua`).
- **`BufModifiedSet` does not fire during `:s`,** so a buffer's modified
  flag cannot be reset between the change and an `:x` on the same command
  line: `:s/a/b/ | x` writes the buffer (measured on 0.10.0 and 0.12.5,
  2026-12-01). The final comment window's `:x` is left saving in that case.
- **Replacing every line of a buffer with `nvim_buf_set_lines` keeps each
  window's cursor line and top line, and a manual fold stays on its line
  numbers. `nvim_win_set_cursor` on a window that is not current scrolls it
  at once** (measured on 0.10.0 and 0.12.5, #3, 2026-12-05).
- **A tmux capture shows tmux's own cells, not how the terminal's font draws
  a character.** tmux 3.4 gives a Nerd Fonts 3 icon from U+F0000 up
  (U+F00BA, nvim-web-devicons' icon of `README.md`) two cells where Neovim
  counts one. How icons look is a step for the owner in their own terminal
  (#3, 2026-12-05).
- **A key mapped in Normal mode also answers Insert mode's `<C-o>`, and one
  in Visual mode a selection made with `<C-o>v`.** A mapping that opens a
  window from either leaves Neovim to go back to Insert mode inside it
  (`mode(1)` is `i`), where a typed key gives `E21`. A check of `mode(1)`
  for `ni` catches the first and misses the second, which reads `v`; #32's
  help key runs `stopinsert` before every window it opens (0.10.0 and
  0.12.5, 2026-12-05). Opening a float from a Visual-mode mapping ends
  Visual mode by itself: `'<` and `'>` keep the selection, and closing the
  float returns to the window it was opened from. Terminal mode's
  `<C-\><C-o>` does the same. It goes from `t` to `ntT`; when the command
  leaves the terminal's window, Neovim goes to Insert mode in the window it
  moved to (`ntT` to `i`), which a `ModeChanged` pattern `t:*` never sees.
  While such a command runs, `mode(1)` reads `niI`, `niR` or `niV` (from
  Insert, Replace or Virtual Replace mode) or `ntT`; after it, Neovim goes
  back to `i`, `R`, `Rv` or `t`. `:AgentReview open` runs `stopinsert` only
  then, and only when the cursor moved to another window: with the review
  already open in the current tab the cursor stays, and the user's own
  Insert or Terminal mode is kept (#39, 0.10.0 and 0.12.5).
  `nvim_set_current_tabpage` from Terminal mode ends Terminal
  mode at Neovim's next look at it, not at once: a test waits for the mode
  (#36, 0.12.5).
- **`:stopinsert` clears the last line, also in Normal mode:** a message
  shown before it is gone. Run after every `:AgentReview open`, it removed a
  message another plugin gave during the open, and two guards in
  `tests/test_loading.lua` failed. Run through `<C-o>`, `-- INSERT --` draws
  over such a message anyway (0.10.0 and 0.12.5, #39, 2026-12-07).
- **A float that would run past the screen's right edge is drawn further
  left, but `nvim_win_get_position` reports the column off the screen:**
  115 at 80 columns, for the help window over the new side (0.10.0 and
  0.12.5, 2026-12-05). A test that checks a float is on screen reads
  `child.get_screenshot()`. A Lua pattern on its box characters matches
  bytes, so `'─+'` repeats only the last byte of `─`: use `find(s, 1,
  true)` and `vim.endswith`.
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
  The `--allowedTools` of such a run also names what the agent uses to check
  its own work: #59's left out `python3`, so each of its six runs had a refusal
  that was not the one looked for. A refusal also comes as an event whose
  `message` is a string, not an object, which ended that script's reader; the
  session's own transcript, under `~/.claude/projects/`, held the whole run
  (2.1.353, 2026-12-20).
  OpenCode's copy comes from GitHub too, into its cache
  (`~/.cache/opencode/npm/<folder>/<time>/node_modules/agent-review`), a new
  `<time>` folder at each `opencode plugin update`, the old ones kept; only
  the paths in `package.json`'s `files` are copied, with `package.json` and
  `README.md` (#48, OpenCode 2.5.0).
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
- **Claude Code highlights a command between backticks, or in a fence with no
  language, but not an indented one; in an `sh` fence only its quoted part had
  a color.** Agents copy the form of the skill's example: 49 of 484 messages
  that gave a review to open had the command indented, as the example was from
  #33 to #6. How a message is drawn is seen with no model called: a session
  file with a made-up answer, opened with `claude --resume <id>` in tmux, with
  `CLAUDE_CONFIG_DIR` a folder of its own and `ANTHROPIC_BASE_URL` a port
  where nothing listens (2.1.353, #6, 2026-12-20).
- **What the agent does when a review is finished is written in three texts it
  reads: step 5 of the skill, the batch file and `final.md` (`INSTRUCTIONS`
  and `FINAL` in `batch.lua`).** A change to one is read against the other
  two, as an agent that follows them word for word would: both plan reviews of
  #56 found `final.md` saying to act and stop where the others said to wait
  (2026-12-19).
- **Claude Code tells a working agent that a background command ended between
  two of its steps, not during one:** a review finished 3 seconds into a
  25-second command was heard of when that command ended (2.1.353, #56,
  2026-12-19). OpenCode was not tried.
- **What happened in a past review is read from its folder,
  `.agent-review/<id>/`, before it is reproduced:** `events.jsonl` has the
  time of each batch and of the finish, a reply's file time is when it was
  written, and the file time of an `nvim.lock` marked `released` is when
  Neovim gave the review up. #57's text had the tab open; these showed it was
  closed 67 seconds before the reply (2026-12-19).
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
- **The final comment window and the comment window open in Insert mode**
  (`startinsert` in `ui/comments.lua`): keys a live check sends go in as
  text until `<Esc>`. #19's first live check typed `:w` into Neovim B's
  final comment window, so B never finished the review, and its "before and
  after" compared two runs in which nothing happened (2026-12-07).
- **`look` (`ui/layout.lua`) says `taken over by another Neovim (process N)`
  once this Neovim's lock token is gone, whether or not that Neovim still
  holds the lock:** that branch reads neither `released` nor `alive`. A
  reason from the session's state (`over`) keeps the token, so a later look
  can make the review writable again. A look outside `M.check` renders when
  it changes the reason, and rereads when it makes the review writable:
  `M.check` acts only on a change it finds itself, so a reason stored
  elsewhere was never drawn (#19's plan and build reviews, 2026-12-07).
- **When a window of the review's tab closes, Neovim gives its columns,
  and the cursor if it was there, to the neighbour without `winfixwidth`:**
  the other side, as the panel has it. Without `winfixwidth` on the panel,
  closing the new side with the panel on the right gave the panel both
  (0.10.0 and 0.12.5, #38).
- **In a test Neovim under 194 columns a review's sides are stacked, and
  under 73 its file panel is hidden** (the defaults, since #7). A case that
  looks at the sides beside each other sets 200 columns or more, or
  `stack_sides_when_columns_below = 0`; one that needs the panel in a
  narrower one sets `hide_files_panel = { enabled = false }`.
- **Since #38 a side can be hidden, and since #7 the file panel.**
  `review.panel_win` is then a closed window, and `review.panel_hidden` is
  set. `wins()` finds the windows through the review in
  `tests/test_layout.lua`, with nil for a hidden one, and the sides so in
  `test_comments.lua` and `test_watch.lua`, but by their place in the tab in
  `test_closing.lua`, `test_drafts.lua`, `test_keys.lua`, `test_loop.lua`,
  `test_marks.lua`, `test_saving.lua`, `test_thread.lua` and
  `tests/e2e/test_e2e.lua`: there, a case that shows an added or a deleted
  file, or hides the panel, reads the wrong windows.
- **A window is moved with `nvim_win_set_config(win, { split = …, win = … })`,
  not `win_splitmove()`,** which ends a Visual selection and parts text being
  typed into two undos (0.10.0 to 0.12.7). Until 0.12, a split or a move that
  Neovim refuses for want of room leaves an empty row behind, so one that
  cannot fit is not tried (`move_side` in `ui/layout.lua`), and a float over
  the window stays where that was until its configuration is set again after
  the resize (`replace_floats`) (#7, 2026-12-17).
- **What opens, closes or moves a window in the review's tab runs in
  `keeping_sizes` (`ui/layout.lua`).** With `'equalalways'` Neovim evens out
  the tab's other windows otherwise: a user's window 10 rows high had 18
  after a side was hidden. The side a window is split off must have its
  columns first, or a window of the user's gives them (0.10.0, #7).
- **Neovim gives a tab its new size once the tab is entered, and fires no
  `VimResized` then:** what follows the size also watches `TabEnter`. Within
  `VimResized`, as in any autocommand that is not nested,
  `nvim_set_current_win` fires no `WinEnter`, so the code calls `sync_keys`
  itself, or the side has no review keys (#7).
- **mini.test's `child.wo[win]` and `child.bo[buf]` read an option named by
  the number, so `child.wo[win].wrap` is always nil** and a case that
  compares two of them cannot fail. Use `child.lua`, or
  `child.api.nvim_get_option_value` (#7).
- **`child.lua_get` gives `vim.NIL` for a nil, not nil:** a case that joins it
  to a string throws, and fails other than on an assertion, which a
  failing-first case must not
  ([localrule.11.guardsfirst](.reverse-ponytail/WORKFLOW.md#localrule.11.guardsfirst)).
  Such a case reads `child.lua('return x or ""')` (#37; 0.12.5, 2026-12-17).
- **A probe run with `nvim -l` that sets `'columns'` and redraws several
  windows ends 0.11.2 and later with a core dump, whatever it tests.** It
  drives a child started with `--headless --embed` over RPC instead, with
  `VIMRUNTIME` and `NVIM` taken off the child's environment: the parent's
  `VIMRUNTIME` gives an older Neovim the newer one's files, and the review
  does not open (#7, 2026-12-17).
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
