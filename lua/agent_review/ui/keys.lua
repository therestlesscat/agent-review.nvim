-- The keys in the diff windows. They are on a buffer, which may be the user's
-- own, only while the cursor is in a window of the review that shows it.
local config = require('agent_review.config')
local sides = require('agent_review.ui.sides')

local M = {}

-- The buffer that has the keys, as `buf`, and `maps`, what was mapped in it:
-- the `mode`, the `lhs`, the function as `action` and the mapping of the
-- buffer that was there `before`. The cursor is in one window, so one record
-- is enough.
local record

-- The keys that could not be mapped and were told of.
local told = {}

-- The mapping that buffer `buf` itself has for `lhs` in `mode`, or nil.
local function own_map(buf, mode, lhs)
  local map = vim.api.nvim_buf_call(buf, function() return vim.fn.maparg(lhs, mode, false, true) end)
  return map.buffer == 1 and map or nil
end

-- Takes the keys off the buffer that has them, and puts back what they hid.
-- The buffer, or a key, may be gone by now.
function M.detach()
  local last = record
  record = nil
  if not last or not vim.api.nvim_buf_is_valid(last.buf) then return end
  for _, map in ipairs(last.maps) do
    -- Something else may have mapped the key since.
    local now = own_map(last.buf, map.mode, map.lhs)
    if now and now.callback == map.action then vim.api.nvim_buf_del_keymap(last.buf, map.mode, map.lhs) end
    if map.before then
      vim.api.nvim_buf_call(last.buf, function() vim.fn.mapset(map.mode, false, map.before) end)
    end
  end
end

-- Maps the keys of the windows `where` in `buf`: those whose action is in
-- `actions`. A buffer that has them keeps them as they are.
function M.attach(buf, where, actions)
  if record and record.buf == buf then return end
  M.detach()
  record = { buf = buf, maps = {} }
  for _, key in ipairs(config.keys(where)) do
    for _, mode in ipairs(actions[key.action] and key.modes or {}) do
      local before = own_map(buf, mode, key.lhs)
      local action = actions[key.action]
      local ok, err = pcall(vim.keymap.set, mode, key.lhs, action, { buffer = buf, desc = key.desc })
      if ok then
        table.insert(record.maps, { mode = mode, lhs = key.lhs, action = action, before = before })
      elseif not told[key.lhs] then
        told[key.lhs] = true
        vim.notify(('agent-review: keys.%s.%s: %s'):format(where, key.action, sides.printable(tostring(err))),
          vim.log.levels.ERROR)
      end
    end
  end
end

-- The lines of help: for each title, its `keys`, rows of config.keys.
local function help_lines(groups)
  local width = 0
  for _, group in ipairs(groups) do
    for _, key in ipairs(group.keys) do width = math.max(width, vim.fn.strdisplaywidth(key.lhs)) end
  end
  local lines = {}
  for _, group in ipairs(groups) do
    if #lines > 0 then table.insert(lines, '') end
    table.insert(lines, group.title)
    for _, key in ipairs(group.keys) do
      local space = (' '):rep(width - vim.fn.strdisplaywidth(key.lhs))
      table.insert(lines, ('  %s%s  %s'):format(key.lhs, space, key.desc))
    end
  end
  return lines
end

-- Shows help in a floating window over the window `win`, which q, ?, <Esc>
-- and leaving it close.
function M.help(win, groups)
  local lines = help_lines(groups)
  local width = 0
  for _, line in ipairs(lines) do width = math.max(width, vim.fn.strdisplaywidth(line)) end
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  vim.bo[buf].bufhidden = 'wipe'
  local float = vim.api.nvim_open_win(buf, true, {
    relative = 'win', win = win, row = 1, col = 1, style = 'minimal', border = 'rounded',
    width = math.max(1, math.min(width, vim.o.columns - 4)), height = math.max(1, math.min(#lines, vim.o.lines - 5)),
  })
  local function close()
    -- Before Neovim 0.13, Neovim closes none from the command-line window.
    if vim.api.nvim_win_is_valid(float) then pcall(vim.api.nvim_win_close, float, true) end
  end
  for _, lhs in ipairs({ 'q', '?', '<Esc>' }) do
    vim.keymap.set('n', lhs, close, { buffer = buf, nowait = true, desc = 'Close this window' })
  end
  vim.api.nvim_create_autocmd('WinLeave', { buffer = buf, once = true, callback = function() vim.schedule(close) end })
end

return M
