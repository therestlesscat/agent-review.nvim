-- The comment window: a floating window under the lines of a diff window, in
-- which a change request or a question is written. One is open at a time.
local config = require('agent_review.config')
local sides = require('agent_review.ui.sides')

local M = {}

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
  if vim.api.nvim_win_is_valid(state.win) then pcall(vim.api.nvim_win_close, state.win, true) end
  -- Deleted, not cleared: the next window makes the group again, with another
  -- id, so a close put off from this one cannot take its autocommands.
  pcall(vim.api.nvim_del_augroup_by_id, state.group)
end

-- What the keys of the window do.
local ACTIONS = {
  save = function(state)
    if state.opts.save then return state.opts.save(state) end
    say('saving a comment is not built yet')
  end,
  toggle_kind = function(state)
    state.kind = OTHER[state.kind]
    vim.api.nvim_win_set_config(state.win, {
      title = sides.printable(title(state.opts, state.kind)), title_pos = 'left',
      footer = footer(state.kind), footer_pos = 'right',
    })
  end,
  cancel = function(state)
    if typed(state) and vim.fn.confirm('Throw away this comment?', '&Yes\n&No', 2) ~= 1 then return end
    close(state)
  end,
}

-- Opens the comment window in `buf`, the review's buffer for it, under lines
-- `first` to `last` of the diff window `win`, which shows the `side` ('old'
-- or 'new'). `kind` is 'change' or 'question'; `text`, a list of lines, is
-- there to edit; `edit` names the draft edited, `reply_to` the comment a
-- follow-up answers. `save(state)` is called by :w and the save key. Returns
-- the state of the window: its `win`, `buf` and `kind`.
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
  local state = {
    buf = buf, opts = opts, kind = opts.kind, max = config.get('float_max_height'),
    start = vim.api.nvim_buf_get_lines(buf, 0, -1, false),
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
    vim.bo[buf].modified = false
    ACTIONS.save(state)
  end })
  -- Leaving closes it; later than the event, as Neovim is still switching.
  vim.api.nvim_create_autocmd('WinLeave', { group = state.group, buffer = buf, callback = function()
    if not state.done then vim.schedule(function() close(state) end) end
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
  vim.cmd('startinsert')
  return state
end

-- The window open now, or nil.
function M.current() return open end

return M
