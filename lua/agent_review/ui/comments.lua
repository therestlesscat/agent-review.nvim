-- The comment window: a floating window under the lines of a diff window, in
-- which a change request or a question is written. One is open at a time.
local anchor = require('agent_review.anchor')
local config = require('agent_review.config')
local marks = require('agent_review.ui.marks')
local question = require('agent_review.ui.question')
local sides = require('agent_review.ui.sides')

local M = {}

-- What was put in the unnamed register last, to tell whether it is still there.
local kept

-- Puts `text` in the unnamed register.
function M.keep(text)
  vim.fn.setreg('"', text)
  kept = vim.fn.getreg('"')
end

-- The same, but under what was put there before, when that is still there: text
-- just typed may be waiting there to be pasted. Text that is there already is not
-- added again.
function M.keep_too(text)
  local there = vim.fn.getreg('"')
  if there ~= kept then return M.keep(text) end
  if not there:find(text, 1, true) then M.keep(there:gsub('\n*$', '') .. '\n\n' .. text) end
end

-- The lines a comment is written on are marked in this namespace, which no
-- draw of the threads clears, so that the comment is saved where they are.
local NS = vim.api.nvim_create_namespace('agent_review_comment')

local KINDS = { change = 'change request', question = 'question' }
local OTHER = { change = 'question', question = 'change' }

-- The window open now: its `win`, `buf`, and the `opts` it was opened with.
local open

-- By buffer, the keys the last window mapped there, as { mode, lhs }: the
-- buffer is used again, and the keys may have been set otherwise since.
local mapped = {}

-- The keys that could not be mapped and were told of.
local told = {}

local function say(message) vim.notify('agent-review: ' .. message, vim.log.levels.ERROR) end

-- The title of the window for `opts`, with the kind `kind`.
local function title(opts, kind)
  local lines = opts.first == opts.last and ('line %d'):format(opts.first)
    or ('lines %d–%d'):format(opts.first, opts.last)
  local what
  if opts.edit then
    what = ('Edit %s · %s'):format(opts.edit, KINDS[kind])
  elseif opts.reply_to then
    return (' Follow-up to %s · %s '):format(opts.reply_to, KINDS[kind])
  else
    what = 'New ' .. KINDS[kind]
  end
  return (' %s · %s side · %s '):format(what, opts.side, lines)
end

-- The footer: the keys mapped in the window, and what each does now.
local function footer(kind)
  local parts = { ':w save' }
  local first = {}
  for _, key in ipairs(config.keys('input')) do
    if not first[key.action] and vim.tbl_contains(key.modes, 'n') then first[key.action] = key.lhs end
  end
  if first.toggle_kind then table.insert(parts, first.toggle_kind .. ' ' .. OTHER[kind]) end
  if first.cancel then table.insert(parts, first.cancel .. ' cancel') end
  return ' ' .. table.concat(parts, ' · ') .. ' '
end

-- Whether the window holds text that would be lost.
local function typed(state)
  local lines = vim.api.nvim_buf_get_lines(state.buf, 0, -1, false)
  return not vim.deep_equal(lines, state.start) and table.concat(lines, ''):find('%S') ~= nil
end

-- The height for the text of `state`, from 3 up to the setting.
local function fit(state)
  if not vim.api.nvim_win_is_valid(state.win) then return end
  local height = vim.api.nvim_win_text_height(state.win, {}).all
  height = math.max(3, math.min(height, state.max))
  if vim.api.nvim_win_get_height(state.win) ~= height then vim.api.nvim_win_set_height(state.win, height) end
end

-- Closes the window of `state`, if it is still open.
local function close(state)
  state.done = true
  if open == state then open = nil end
  -- Saved by <C-s> in insert mode: the diff window is not typed in.
  if vim.api.nvim_get_current_win() == state.win then vim.cmd('stopinsert') end
  if vim.api.nvim_win_is_valid(state.win) then pcall(vim.api.nvim_win_close, state.win, true) end
  pcall(vim.api.nvim_buf_del_extmark, state.target, NS, state.mark)
  -- Deleted, not cleared: the next window makes the group again, with another
  -- id, so a close put off from this one cannot take its autocommands.
  pcall(vim.api.nvim_del_augroup_by_id, state.group)
  -- Every way out of the final comment window ends here.
  if state.final and not state.reported then
    state.reported = true
    if state.opts.closed then state.opts.closed(state.finished == true, state.kept == true) end
  end
end

-- Where the lines of the comment of `state` are now, in the side's buffer:
-- `line`, `line_end`, `anchor` and `fingerprint`; nil when they are gone. A
-- buffer read again from disk keeps the mark on old line numbers, so then the
-- lines are found by the text they had when the window opened.
local function where(state)
  if not vim.api.nvim_buf_is_valid(state.target) then return nil end
  local lines = vim.api.nvim_buf_get_lines(state.target, 0, -1, false)
  local first, last
  if not state.reloaded then first, last = marks.lines(state.target, NS, { at = state.mark }) end
  if not first then
    local found = anchor.place(state.opened, nil, function() return lines end)
    if not found then return nil end
    first, last = found.line or state.opened.line, found.line_end or state.opened.line_end
  end
  return anchor.capture(lines, first, last)
end

-- Saves the comment of `state` as a draft, through `opts.save`, and closes
-- the window, later: :wq still has its :q to run, which would close the diff
-- window under it otherwise. An empty text saves nothing. When the save
-- cannot be made the window stays, and when it was `leaving`, its text is
-- put in the unnamed register. Returns true when nothing is left to do.
local function save(state, leaving)
  if state.done then return true end
  local lines = vim.api.nvim_buf_get_lines(state.buf, 0, -1, false)
  while #lines > 0 and not lines[#lines]:find('%S') do table.remove(lines) end
  local body = table.concat(lines, '\n')
  local ok
  if not body:find('%S') then
    ok = true
  elseif leaving and state.failed == body then
    -- The :q of :wq, after its :w failed: told once is enough. A leave
    -- later tries again, as the cause may be gone.
  else
    -- An edit changes the kind and the text only: its place is the thread's.
    local place = where(state) or (state.opts.edit and {})
    if not place then
      say('the lines of this comment are gone; it was not saved')
    else
      ok = state.opts.save(state, vim.tbl_extend('force', place, { kind = state.kind, body = body }))
    end
    if not ok then
      state.failed = body
      vim.schedule(function() state.failed = nil end)
    end
  end
  if ok then
    state.done = true
    vim.schedule(function() close(state) end)
    return true
  end
  if leaving then
    M.keep(body)
    say('the text of the comment is in the unnamed register')
  end
end

-- What the keys of the window do.
local ACTIONS = {
  save = function(state) save(state, false) end,
  toggle_kind = function(state)
    state.kind = OTHER[state.kind]
    vim.api.nvim_win_set_config(state.win, {
      title = sides.printable(title(state.opts, state.kind)), title_pos = 'left',
      footer = footer(state.kind), footer_pos = 'right',
    })
  end,
  cancel = function(state)
    if typed(state) then
      if not config.get('ask_on_discard') then
        local lines = vim.api.nvim_buf_get_lines(state.buf, 0, -1, false)
        while #lines > 0 and not lines[#lines]:find('%S') do table.remove(lines) end
        M.keep(table.concat(lines, '\n'))
        vim.notify('agent-review: the text of the comment is in the unnamed register', vim.log.levels.INFO)
      elseif question.confirm('Throw away this comment?', '&Yes\n&No', 2) ~= 1 then
        return
      end
    end
    close(state)
  end,
}

-- Opens the comment window in `buf`, the review's buffer for it, under lines
-- `first` to `last` of the diff window `win`, which shows the `side` ('old'
-- or 'new') of `path`. `kind` is 'change' or 'question'; `text`, a list of
-- lines, is there to edit; `edit` names the draft edited, `reply_to` the
-- comment a follow-up answers. `save(state, comment)` writes the comment, its
-- kind, body and place, and returns true, or nil after saying why not.
-- Returns the state of the window: its `win`, `buf` and `kind`.
function M.input(opts)
  if open then close(open) end
  local buf = opts.buf
  vim.bo[buf].buftype = 'acwrite'
  vim.bo[buf].bufhidden = 'hide'
  vim.bo[buf].swapfile = false
  -- Not in its undo history: u would bring back the last comment's text.
  local undo = vim.bo[buf].undolevels
  vim.bo[buf].undolevels = -1
  local set, err = pcall(vim.api.nvim_buf_set_lines, buf, 0, -1, false, opts.text or {})
  vim.bo[buf].undolevels = undo
  if not set then error(err, 0) end
  vim.bo[buf].modified = false
  if vim.bo[buf].filetype ~= 'markdown' then vim.bo[buf].filetype = 'markdown' end
  local target = vim.api.nvim_win_get_buf(opts.win)
  local state = {
    buf = buf, opts = opts, kind = opts.kind, max = config.get('float_max_height'),
    start = vim.api.nvim_buf_get_lines(buf, 0, -1, false), target = target,
    -- From the start of the first line to the start of the line after the
    -- last, as the marks of threads are.
    mark = vim.api.nvim_buf_set_extmark(target, NS, opts.first - 1, 0, { end_row = opts.last, end_col = 0 }),
    opened = vim.tbl_extend('force', anchor.capture(vim.api.nvim_buf_get_lines(target, 0, -1, false), opts.first, opts.last),
      { path = opts.path, side = opts.side }),
  }
  state.win = vim.api.nvim_open_win(buf, true, {
    relative = 'win', win = opts.win, bufpos = { opts.last - 1, 0 }, row = 1, col = 0,
    width = math.max(10, vim.api.nvim_win_get_width(opts.win) - 4), height = 3,
    style = 'minimal', border = 'rounded',
    title = sides.printable(title(opts, state.kind)), title_pos = 'left',
    footer = footer(state.kind), footer_pos = 'right',
  })
  vim.wo[state.win][0].wrap = true
  vim.wo[state.win][0].linebreak = true
  open = state
  state.group = vim.api.nvim_create_augroup('agent_review_comment', {})
  -- With the flag on, :q and :qa are refused while the window is open.
  vim.api.nvim_create_autocmd({ 'TextChanged', 'TextChangedI' }, { group = state.group, buffer = buf, callback = function()
    vim.bo[buf].modified = false
    fit(state)
  end })
  vim.api.nvim_create_autocmd('BufWriteCmd', { group = state.group, buffer = buf, callback = function()
    save(state, false)
  end })
  -- Leaving saves, and closes it: later than the event, as Neovim is still
  -- switching. A save or a cancel marks the window done first, as closing it
  -- leaves it too.
  vim.api.nvim_create_autocmd('WinLeave', { group = state.group, buffer = buf, callback = function()
    save(state, true)
    state.done = true
    vim.schedule(function() close(state) end)
  end })
  vim.api.nvim_create_autocmd('BufReadPost', { group = state.group, buffer = target, callback = function()
    state.reloaded = true
  end })
  for _, map in ipairs(mapped[buf] or {}) do pcall(vim.api.nvim_buf_del_keymap, buf, map[1], map[2]) end
  mapped[buf] = {}
  for _, key in ipairs(config.keys('input')) do
    local ok, err = pcall(vim.keymap.set, key.modes, key.lhs, function() ACTIONS[key.action](state) end,
      { buffer = buf, nowait = true, desc = key.desc })
    if ok then
      for _, mode in ipairs(key.modes) do table.insert(mapped[buf], { mode, key.lhs }) end
    elseif not told[key.lhs] then
      told[key.lhs] = true
      say(('keys.input.%s: %s'):format(key.action, sides.printable(tostring(err))))
    end
  end
  fit(state)
  if opts.text and #opts.text > 0 then
    -- An edit goes on after its text.
    vim.api.nvim_win_set_cursor(state.win, { #opts.text, 0 })
    vim.cmd('startinsert!')
  else
    vim.cmd('startinsert')
  end
  return state
end

-- The text of the final comment window `state`, or nil when it holds nothing
-- but blanks.
local function final_text(state)
  local lines = vim.api.nvim_buf_get_lines(state.buf, 0, -1, false)
  while #lines > 0 and not lines[#lines]:find('%S') do table.remove(lines) end
  local text = table.concat(lines, '\n')
  return text:find('%S') and text or nil
end

-- Finishes the review from the final comment window `state`: closes it when
-- the finish is done, and leaves it open with its text when it is refused.
local function final_save(state)
  if state.done or state.saving then return end
  state.saving = true
  -- A save that throws leaves the window to be left or cancelled.
  local called, ok = pcall(state.opts.save, final_text(state))
  state.saving = false
  if not called then error(ok, 0) end
  if ok then
    state.done = true
    state.finished = true
    vim.schedule(function() close(state) end)
  end
end

-- Closes the final comment window `state` without finishing: saving it
-- finishes the review, which cannot be undone, so leaving it does not. Its
-- text goes to the unnamed register.
local function final_leave(state)
  if state.done or state.saving or state.moving then return end
  state.done = true
  local text = final_text(state)
  if text then
    M.keep(text)
    state.kept = true
    if not state.opts.quiet then
      vim.notify('agent-review: nothing was finished; the final comment is in the unnamed register',
        vim.log.levels.WARN)
    end
  end
  vim.schedule(function() close(state) end)
end

-- Opens the window of the final comment window `state`, in the middle of the
-- editor, and goes to it.
local function show_final(state)
  local cancel
  for _, key in ipairs(config.keys('input')) do
    if key.action == 'cancel' and vim.tbl_contains(key.modes, 'n') then cancel = cancel or key.lhs end
  end
  local width = math.max(1, math.min(math.max(40, math.floor(vim.o.columns * 2 / 3)), 100, vim.o.columns - 2))
  state.win = vim.api.nvim_open_win(state.buf, true, {
    relative = 'editor', width = width, height = 3,
    row = math.max(0, math.floor((vim.o.lines - 3) / 2) - 1), col = math.floor((vim.o.columns - width) / 2),
    style = 'minimal', border = 'rounded',
    title = ' Finish the review · final comment, optional ', title_pos = 'left',
    footer = ' :w finish' .. (cancel and (' · %s cancel'):format(cancel) or '') .. ' ', footer_pos = 'right',
  })
  vim.wo[state.win][0].wrap = true
  vim.wo[state.win][0].linebreak = true
  fit(state)
end

-- Opens the final comment window in `buf`, the review's buffer for it, in the
-- middle of the editor. Saving it calls `save(text)`, `text` nil when the
-- window holds nothing but blanks, which finishes the review and returns
-- true, or returns nil after saying why not. `closed(finished, kept)`, when
-- given, is called once the window has closed, with whether the review was
-- finished, and whether the text typed went to the unnamed register. With
-- `quiet`, leaving the window says nothing: `closed` says it. Returns the
-- state of the window.
function M.final(opts)
  if open then close(open) end
  local buf = opts.buf
  vim.bo[buf].buftype = 'acwrite'
  vim.bo[buf].bufhidden = 'hide'
  vim.bo[buf].swapfile = false
  local undo = vim.bo[buf].undolevels
  vim.bo[buf].undolevels = -1
  local set, err = pcall(vim.api.nvim_buf_set_lines, buf, 0, -1, false, {})
  vim.bo[buf].undolevels = undo
  if not set then error(err, 0) end
  vim.bo[buf].modified = false
  if vim.bo[buf].filetype ~= 'markdown' then vim.bo[buf].filetype = 'markdown' end
  local state = {
    buf = buf, opts = opts, final = true, max = config.get('float_max_height'),
    start = vim.api.nvim_buf_get_lines(buf, 0, -1, false),
  }
  show_final(state)
  open = state
  state.group = vim.api.nvim_create_augroup('agent_review_comment', {})
  -- With the flag on, :q and :qa are refused while the window is open; so
  -- :x and ZZ write nothing, and leave it.
  vim.api.nvim_create_autocmd({ 'TextChanged', 'TextChangedI' }, { group = state.group, buffer = buf, callback = function()
    vim.bo[buf].modified = false
    fit(state)
  end })
  vim.api.nvim_create_autocmd('BufWriteCmd', { group = state.group, buffer = buf, callback = function()
    final_save(state)
  end })
  vim.api.nvim_create_autocmd('WinLeave', { group = state.group, buffer = buf, callback = function()
    final_leave(state)
  end })
  -- Closed without being left, as with its tab after a move that fired no
  -- WinLeave: it was left all the same.
  vim.api.nvim_create_autocmd('WinClosed', { group = state.group, callback = function(event)
    if tonumber(event.match) == state.win and not state.moving then final_leave(state) end
  end })
  local actions = {
    save = function() final_save(state) end,
    cancel = function()
      -- Unasked, it is left: its text goes to the unnamed register.
      if typed(state) and not config.get('ask_on_discard') then return final_leave(state) end
      if typed(state) and question.confirm('Throw away this comment?', '&Yes\n&No', 2) ~= 1 then return end
      state.done = true
      close(state)
    end,
  }
  for _, map in ipairs(mapped[buf] or {}) do pcall(vim.api.nvim_buf_del_keymap, buf, map[1], map[2]) end
  mapped[buf] = {}
  for _, key in ipairs(config.keys('input')) do
    if actions[key.action] then
      local ok, map_err = pcall(vim.keymap.set, key.modes, key.lhs, actions[key.action],
        { buffer = buf, nowait = true, desc = key.desc })
      if ok then
        for _, mode in ipairs(key.modes) do table.insert(mapped[buf], { mode, key.lhs }) end
      elseif not told[key.lhs] then
        told[key.lhs] = true
        say(('keys.input.%s: %s'):format(key.action, sides.printable(tostring(map_err))))
      end
    end
  end
  vim.cmd('startinsert')
  return state
end

-- Closes the final comment window `state`, which stays open as far as the
-- review knows, and opens it again at once with its text: Neovim refuses a
-- quit typed in a window that its autocommands closed.
function M.reshow(state)
  state.moving = true
  pcall(vim.api.nvim_win_close, state.win, true)
  state.moving = false
  vim.schedule(function()
    if open == state and not state.done then show_final(state) end
  end)
end

-- The window open now, or nil.
function M.current() return open end

-- Saves the text of the window open, as Neovim leaves: :qa closes it without
-- leaving it. The final comment window is not saved: that would finish the
-- review.
function M.leave()
  if open and not open.done and not open.final then
    save(open, true)
    open.done = true
  end
end

return M
