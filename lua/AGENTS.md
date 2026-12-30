# The plugin's code

Facts about the Lua code learned the hard way: the tool, the commands, the
messages and questions. Those about the review's windows are in
`lua/agent_review/ui/AGENTS.md`, those about testing in `tests/AGENTS.md`,
and what spans the repository in the top folder's `AGENTS.md`.

- **An error message of the tool is read by the agent, which may do what it
  says.** It is written to be safe when followed to the letter. One said to
  delete a folder that also held the user's own comments.
- **A `vim.system` call with `clear_env` takes its `env` from
  `process_env.exact()`.** A plain table works only from Neovim 0.11.3.
- **`vim.uv.walk` ends Neovim 0.10.0 with a core dump,** even with an empty
  callback; 0.11.2 and 0.12.5 are not affected (measured 2026-11-26). A test
  that needs a timer finds it by wrapping `vim.uv.new_timer` before the code
  makes one, as `tests/test_lock.lua` and `tests/test_watch.lua` do.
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
- **In Lua, `ok, err = a and f()` keeps one value and drops the error.** Call
  `f()` by itself. And `a and f() or c` gives `c` when `f()` returns nil:
  #10's closed-fold skip never ran.
- **What stops on Ctrl-C asks whether the wait was stopped, not whether the
  command was killed.** A git command that ends at the same moment keeps its
  normal result, so `:AgentReview open` went on in 36 of 800 runs under load
  (0.10.0 and 0.12.7). A git command added to the listing takes `wait`, waits
  through `result` (`git.lua`), and passes its stop on (#31, 2026-12-16).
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
- **`:checkhealth <name>` finds a page at `lua/**/<name>/health.lua` and
  names it by that folder.** The page is `lua/agent-review/health.lua`,
  beside `lua/agent-review.lua`: in `lua/agent_review/` it would answer only
  `:checkhealth agent_review`, and `:checkhealth agent-review` would say
  `No healthcheck found` (`runtime/lua/vim/health.lua`; run on 0.10.0 and
  0.12.5, #40). A plain `:checkhealth`, which runs every page, ends a
  headless 0.10.0 with signal 11 also without this plugin, so a test always
  names the page (2026-12-07).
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
- **`:stopinsert` clears the last line, also in Normal mode:** a message
  shown before it is gone. Run after every `:AgentReview open`, it removed a
  message another plugin gave during the open, and two guards in
  `tests/test_loading.lua` failed. Run through `<C-o>`, `-- INSERT --` draws
  over such a message anyway (0.10.0 and 0.12.5, #39, 2026-12-07).
- **Under a request from another process, an option set with `vim.bo` keeps an
  autocommand's error for a later call.** The agent's `start` opens a review
  that way. With a failing `FileType` autocommand, `pcall` round
  `vim.bo[buf].filetype = …` returned true, and the next `vim.cmd`, or the
  request itself, failed. `pcall(vim.fn.setbufvar, buf, '&filetype', …)` gives
  the error at once. It also ends the event's other autocommands, such as the
  one that sets the syntax, so `text_buf` (`ui/layout.lua`) then sets the type
  once more under `silent!` (0.10.0 and 0.13.0, #63, 2026-12-25).
- **`vim.fs.dir` reads a `$NAME` in a path as a variable:** in a folder named
  `lrn$HOME` it listed nothing, and gave no error. A folder of the user's is
  listed with `vim.uv.fs_scandir` (0.10.0, 0.12.5 and 0.13.0; #62's first
  version missed every such repository, 2026-12-24).
- **With the repository on a Windows drive under WSL 2, one file operation
  takes about 1 ms, a `realpath` 2 ms and a `git cat-file` 18 ms, and Neovim
  takes no key meanwhile.** On a Linux disk the same work takes a tenth of
  that or less. What runs at each reply or save is counted for each comment
  and file, and timed there: with 30 comments, a save took 0.3 s and a reply
  0.7 s (#77 to #79, Neovim 0.13.0, 2026-12-29).
