-- The thread window: a floating window under the lines of a diff window that
-- shows the threads there, each comment with the agent's reply to it.
local config = require('agent_review.config')
local sides = require('agent_review.ui.sides')

local M = {}

local KINDS = { change = 'change request', question = 'question' }

local function say(message) vim.notify('agent-review: ' .. message, vim.log.levels.ERROR) end

-- What `comment` is now: a draft, or the batch it was sent in.
local function sent(comment)
  if comment.state ~= 'sent' then return 'draft' end
  return comment.batch and ('sent in batch %d'):format(comment.batch) or 'sent'
end

-- The lines of the threads `list`, oldest first, as threads.build gives them,
-- and which comment each line belongs to, by its number. `replies` holds the
-- reply to a comment by its id, and `unread` the ids of those whose reply
-- cannot be read. Control characters, the agent's too, are written out.
function M.lines(list, replies, unread)
  local lines, owners = {}, {}
  local function add(text, id)
    table.insert(lines, sides.printable(text))
    owners[#lines] = id
  end
  for _, thread in ipairs(list) do
    for _, comment in ipairs(thread.comments) do
      if #lines > 0 then add('') end
      if comment.in_reply_to then
        add(('%s follow-up · %s · %s'):format(comment.id, KINDS[comment.kind], sent(comment)), comment.id)
      else
        add(('%s %s · %s'):format(comment.id, KINDS[comment.kind], sent(comment)), comment.id)
      end
      for _, line in ipairs(vim.split(comment.body, '\n')) do add(line, comment.id) end
      local reply = replies[comment.id]
      if reply then
        add('', comment.id)
        local head = '↳ agent · ' .. reply.verdict
        -- A reply written by hand may name none.
        local named = reply.files or {}
        if #named > 0 then head = head .. ' · ' .. table.concat(named, ', ') end
        add(head, comment.id)
        for _, line in ipairs(vim.split(reply.body, '\n')) do add(line, comment.id) end
      elseif unread[comment.id] then
        add('', comment.id)
        add('↳ agent · the reply cannot be read', comment.id)
      end
    end
  end
  return lines, owners
end

-- The footer: the keys mapped in the window, and what each does; in a
-- review that is `read_only`, only the key that closes it.
local WHAT = { reply = 'follow-up', edit = 'edit', delete = 'delete', close = 'close' }
local function footer(read_only)
  local parts, seen = {}, {}
  for _, key in ipairs(config.keys('thread')) do
    if not seen[key.action] and (key.action == 'close' or not read_only) then
      seen[key.action] = true
      table.insert(parts, key.lhs .. ' ' .. WHAT[key.action])
    end
  end
  return ' ' .. table.concat(parts, ' · ') .. ' '
end

-- The window open now: its `win`, `buf`, `opts`, and `owners`.
local open

-- By buffer, the keys the last window mapped there, as { mode, lhs }: the
-- buffer is used again, and the keys may have been set otherwise since.
local mapped = {}

-- The keys that could not be mapped and were told of.
local told = {}

local function close(state)
  if open == state then open = nil end
  if vim.api.nvim_win_is_valid(state.win) then pcall(vim.api.nvim_win_close, state.win, true) end
  -- Deleted, not cleared: the next window makes the group again, with another
  -- id, so a close put off from this one cannot take its autocommands.
  pcall(vim.api.nvim_del_augroup_by_id, state.group)
end

-- Makes the window of `state` as high as its text takes, wrapped, up to the
-- setting, and gives it the title of its threads.
local function fit(state)
  if not vim.api.nvim_win_is_valid(state.win) then return end
  local height = vim.api.nvim_win_text_height(state.win, {}).all
  vim.api.nvim_win_set_config(state.win, {
    height = math.max(1, math.min(height, config.get('float_max_height'))),
    title = sides.printable(state.opts.title(state.list)), title_pos = 'left',
  })
end

-- Writes the lines of `state` again, from `list`; closes the window when it
-- is empty.
local function fill(state, list)
  if #list == 0 then return close(state) end
  state.list = list
  local lines
  lines, state.owners = M.lines(list, state.opts.replies, state.opts.unread)
  vim.bo[state.buf].modifiable = true
  vim.api.nvim_buf_set_lines(state.buf, 0, -1, false, lines)
  vim.bo[state.buf].modifiable = false
  fit(state)
end

-- Opens the thread window in `buf`, the review's buffer for it, under line
-- `line` of the diff window `win`, with the threads `list` there.
-- `title(list)` gives its title; `replies` and `unread` as for M.lines;
-- `read_only` leaves the keys that write out of the footer. `actions` has `reply`,
-- `edit` and `delete`, each called with the state and the id of the comment
-- the cursor is in, or nil. Returns the state: its `win`, `buf` and `list`.
function M.open(opts)
  if open then close(open) end
  local buf = opts.buf
  vim.bo[buf].buftype = 'nofile'
  vim.bo[buf].bufhidden = 'hide'
  vim.bo[buf].swapfile = false
  local state = { buf = buf, opts = opts }
  local lines
  lines, state.owners = M.lines(opts.list, opts.replies, opts.unread)
  state.list = opts.list
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  state.win = vim.api.nvim_open_win(buf, true, {
    relative = 'win', win = opts.win, bufpos = { opts.line - 1, 0 }, row = 1, col = 0,
    width = math.max(10, vim.api.nvim_win_get_width(opts.win) - 4),
    height = 1, style = 'minimal', border = 'rounded', title = sides.printable(opts.title(opts.list)),
    title_pos = 'left', footer = footer(opts.read_only), footer_pos = 'right',
  })
  vim.wo[state.win][0].wrap = true
  vim.wo[state.win][0].linebreak = true
  fit(state)
  -- On the newest draft of the first thread, if it has one, which e and d
  -- then act on; a thread after it keeps the cursor where r answers the first.
  local draft
  for _, c in ipairs(opts.list[1].comments) do
    if c.state == 'draft' then draft = c.id end
  end
  for n = 1, #lines do
    if draft and state.owners[n] == draft then
      vim.api.nvim_win_set_cursor(state.win, { n, 0 })
      break
    end
  end
  open = state
  state.group = vim.api.nvim_create_augroup('agent_review_thread', {})
  vim.api.nvim_create_autocmd('WinLeave', { group = state.group, buffer = buf, callback = function()
    vim.schedule(function() close(state) end)
  end })
  local actions = vim.tbl_extend('force', opts.actions, { close = function(s) close(s) end })
  for _, map in ipairs(mapped[buf] or {}) do pcall(vim.api.nvim_buf_del_keymap, buf, map[1], map[2]) end
  mapped[buf] = {}
  for _, key in ipairs(config.keys('thread')) do
    local ok, err = pcall(vim.keymap.set, key.modes, key.lhs, function()
      actions[key.action](state, state.owners[vim.api.nvim_win_get_cursor(0)[1]])
    end, { buffer = buf, nowait = true, desc = key.desc })
    if ok then
      for _, mode in ipairs(key.modes) do table.insert(mapped[buf], { mode, key.lhs }) end
    elseif not told[key.lhs] then
      told[key.lhs] = true
      say(('keys.thread.%s: %s'):format(key.action, sides.printable(tostring(err))))
    end
  end
  return state
end

M.fill = fill
M.close = close

-- The window open now, or nil.
function M.current() return open end

return M
