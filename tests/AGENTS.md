# Tests, probes and live checks

Facts about the suite, mini.test, probes and live checks learned the hard
way.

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
- **In a mini.test `pre_case` hook, `H.tmpdir()` and `H.repo()` are removed
  when the hook ends** (`MiniTest.finally` runs then). They are made in the
  case; `tests/test_keys.lua` and `tests/test_lock.lua` wrap each case for
  it. `MiniTest.finally` runs its callbacks first in, first out
  (`deps/mini.test/lua/mini/test.lua`, 387 and 1779): a cleanup that must run
  before a folder is removed, such as giving it back its permissions, is
  registered before the `H.repo()` or `H.tmpdir()` that made it. Registered
  after, the removal fails and Neovim prints `E484` in the run's line of
  results, with no case failing (`tests/test_sides.lua`, until #20).
- **A suite run is judged by the exit code of `tests/run`.** A file's cases
  are split over eight Neovims, and each with a failure or a note prints its
  own `Fails (N)` line, so those are not the run's result; a file that does
  not load prints none. The output keeps its ANSI colour codes, also in a
  file: a grep for `FAIL` runs after `sed 's/\x1b\[[0-9;]*m//g'` (#4's first
  break run counted no failing case for any of its 11 breaks, 2026-12-02). A
  run killed at its time limit prints no `FAIL` line either: two of #63's
  breaks made the review read a file without end, and were first counted as
  noticed by no case (2026-12-25). What failed is told by the line the trace
  stops at, not by the case's name: a case about folds that failed was still
  waiting for a reply, and was first reported as a fault of folds (#67,
  2026-12-29).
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
- **A killed stand-in script can keep `vim.system` waiting: its `sleep` child
  holds the output pipe.** Killed after 0.2 s, `sh -c 'sleep 2; exit'` ended
  after 2.0 s on 0.12.7 and 0.2 s on 0.10.0. With the child's output sent to
  `/dev/null`, it ended after 0.2 s on both (#31, 2026-12-16).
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
- **In diff mode, moving one side's cursor moves the other side's to the
  matching line.** A test that checks each side's own cursor move needs
  lines added or deleted between the sides: with 3 lines deleted, the old
  side lands on 103 instead of its own 100.
- **A Neovim started with `--listen` on a socket path over about 108 bytes
  has no server.** A headless one under the scratchpad (a 110-byte path)
  exited with status 1 and opened nothing (0.12.5, 2026-12-01). A live check
  there gives the Neovim no socket, and has it quit by itself
  (`vim.defer_fn`, then `qa!`).
- **A mini.test child stops with `0cquit`, which fires no `ExitPre`.** Once a
  child has quit by itself, `child.is_running()` still says true and
  `child.type_keys` raises: a test tells by `vim.fn.jobwait({ child.job.id },
  ms)[1] == -1`, and types a quit through `pcall`. `type_keys` also raises
  when the keys set `v:errmsg`, so a stub's error reached by a key fails the
  test (`deps/mini.test/lua/mini/test.lua`).
- **A tmux capture shows tmux's own cells, not how the terminal's font draws
  a character.** tmux 3.4 gives a Nerd Fonts 3 icon from U+F0000 up
  (U+F00BA, nvim-web-devicons' icon of `README.md`) two cells where Neovim
  counts one. How icons look is a step for the owner in their own terminal
  (#3, 2026-12-05).
- **The final comment window and the comment window open in Insert mode**
  (`startinsert` in `ui/comments.lua`): keys a live check sends go in as
  text until `<Esc>`. #19's first live check typed `:w` into Neovim B's
  final comment window, so B never finished the review, and its "before and
  after" compared two runs in which nothing happened (2026-12-07).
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
- **mini.test's `child.wo[win]` and `child.bo[buf]` read an option named by
  the number, so `child.wo[win].wrap` is always nil** and a case that
  compares two of them cannot fail. Use `child.lua`, or
  `child.api.nvim_get_option_value` (#7).
- **`child.lua_get` gives `vim.NIL` for a nil, not nil:** a case that joins it
  to a string throws, and fails other than on an assertion, which a
  failing-first case must not
  ([rule.checkcanrun](../.assent/core/WORKFLOW.md#rule.checkcanrun)).
  Such a case reads `child.lua('return x or ""')` (#37; 0.12.5, 2026-12-17).
- **A probe run with `nvim -l` that sets `'columns'` and redraws several
  windows ends 0.11.2 and later with a core dump, whatever it tests.** It
  drives a child started with `--headless --embed` over RPC instead, with
  `VIMRUNTIME` and `NVIM` taken off the child's environment: the parent's
  `VIMRUNTIME` gives an older Neovim the newer one's files, and the review
  does not open (#7, 2026-12-17).
- **`child.cmd` and `child.lua` run as a request from another process, under
  which an autocommand's error becomes an exception; what a user types does
  not.** With a failing `BufReadPost` autocommand, a file opened by a request
  has its `:w` refused with E13, and one opened by typing is written. #63's
  plan said that a review shows no file on 0.10.0 when a `FileType`
  autocommand fails: typed, it always did. A case for what the user types uses
  `child.api.nvim_input`, and waits for its effect (0.10.0 and 0.13.0,
  2026-12-25).
- **A case sets an autocommand of the user's configuration before it opens the
  review.** Autocommands run in the order they were made, and one that fails
  keeps the later ones from running. Set after the review opened, it ran
  behind the review's own, and with the code that repairs a file at once taken
  out, no case failed (#63, 2026-12-25).
- **A live check ends its Neovim with `:qa!`, and reads a saved file only once
  the screen says `written`.** One ended by `tmux kill-server` leaves a swap
  file, which changes what the next run on that file shows. And a file read
  0.4 s after `:w` still had its old bytes in 1 of 6 runs (2026-12-25).
- **A git repository copied to the Windows drive shows its files as
  changed:** the drive gives each file mode 755 where git has 644, and the
  copy keeps `core.fileMode` true. A probe's review of 31 files listed 103
  there. The copy gets `git config core.fileMode false` before a review is
  started in it (2026-12-25).
- **Under WSL the clock can step back again and again, and a case that needs
  the second of two reviews to be the newest then fails.** A review is named
  by its start time. On one evening the clock stepped back by 10.7 s about
  every 6 s, and "open with no id says why when the newest review cannot be
  looked into" failed once in a full run on 0.11.3. The old code fails the
  same way with `os.time` set 2 s back between the two reviews.
  `journalctl | grep 'Time jumped backwards'` shows it. A probe measures time
  with `vim.uv.hrtime()`, which does not step (2026-12-25).
- **A Neovim that ends with exit code 139 or 134 now and then may be the
  processor's fault, not the code's.** On an Intel Core i9-14900KF, every
  Neovim from 0.10.0 to 0.13.0 that was tried crashed while it only parsed
  text, with no plugin. Before such a crash is looked into, the file it
  showed is parsed alone, in a loop, with `nvim --clean -l`: if that crashes
  too, the plugin is not the cause (#55, 2026-12-26).
