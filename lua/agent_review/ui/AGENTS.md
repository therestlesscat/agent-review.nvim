# The review's windows

Facts about the review's windows, buffers and keys learned the hard way.
Those about the rest of the code, messages and questions among them, are in
`lua/AGENTS.md`.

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
  `BufReadPre` autocommand, the file opens empty. A failed reload puts the old
  text back with two empty lines after it and leaves `changedtick` as it was,
  which is how `mend` in `ui/layout.lua` tells it (384 combinations on each of
  the six Neovims, none missed). It fires no event after the error, and no
  later `:checktime` finds the change. Any Lua code that runs `:checktime`
  does this, `pcall` or not, as Neovim 0.13's file watcher does, except under
  `silent!`. A typed `:checktime` does it after an uncaught `:throw`, or an
  error inside the autocommand's own `:try` (#63; reported as
  neovim/neovim#43484). Under `silent!` the file is read, but `pcall(vim.cmd,
  'nosuchcommand')` in an autocommand returns true (0.10.0 and 0.12.5). So a
  command that runs the user's autocommands is first run without `silent!`,
  and so is the command in a test or probe of one that fails: #54's first
  probe for lost text ran `silent! AgentReview refresh`, and missed that the
  prototype threw away unsaved text (0.12.5, 2026-12-16).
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
- **After a signal (HUP or TERM, as when the terminal closes), Neovim has
  already unloaded the buffers when `VimLeavePre` runs:** `nvim_buf_get_lines`
  gives no lines and no error. After `:qa!` the text is still there. What must
  be saved as Neovim ends is kept in Lua as it changes, not read from a buffer
  then: `comments.leave` takes a comment being typed for an empty one (all six
  Neovims, #72, 2026-12-30).
- **`BufModifiedSet` does not fire during `:s`,** so a buffer's modified flag
  cannot be reset between the change and an `:x` on the same command line:
  `:s/a/b/ | x` writes the buffer (measured on 0.10.0 and 0.12.5, 2026-12-01).
  The final comment window's `:x` is left saving in that case. Neovim 0.13.0
  has no such event: an autocommand on it is refused.
- **Replacing every line of a buffer with `nvim_buf_set_lines` keeps each
  window's cursor line and top line, and a manual fold stays on its line
  numbers. `nvim_win_set_cursor` on a window that is not current scrolls it
  at once** (measured on 0.10.0 and 0.12.5, #3, 2026-12-05).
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
- **A float that would run past the screen's right edge is drawn further
  left, but `nvim_win_get_position` reports the column off the screen:**
  115 at 80 columns, for the help window over the new side (0.10.0 and
  0.12.5, 2026-12-05). A test that checks a float is on screen reads
  `child.get_screenshot()`. A Lua pattern on its box characters matches
  bytes, so `'─+'` repeats only the last byte of `─`: use `find(s, 1,
  true)` and `vim.endswith`.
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
- **`ui/layout.lua` has two local functions named `release`.** The first lets
  go of the file whose options are held over a reload; from the second on, the
  name means the one that gives up the review's lock. `forget`, which runs
  when a review closes, calls the second: a cleanup put in the first does not
  run then (#66, 2026-12-25).
- **Showing a file in the review closes the folds opened by hand in it, also
  when it is the file already open.** `M.show` takes diff mode off both sides
  and puts it back. A step that leads back to the open file returns before
  that (`step`), and `R` does not: it closes them (0.10.0 and 0.13.0, #68,
  2026-12-29).
