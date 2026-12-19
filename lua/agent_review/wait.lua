-- The command `wait`: it blocks until there is something for the agent to do
-- in a session, says what, and ends. It keeps no record of what it printed:
-- a batch is due until each of its comments has a reply.
local batch = require('agent_review.batch')
local events = require('agent_review.events')
local files = require('agent_review.files')

local M = {}

-- The lines that tell the agent of the finish `event` of the session in
-- `dir`, the first `word`: final.md is the agent's only when the event says
-- so.
function M.finish_lines(word, event, dir)
  return event.final == true and { word, ('FILE %s/final.md'):format(dir) } or { word }
end

local function exists(path)
  local stat, err, name = vim.uv.fs_lstat(path)
  if stat then return true end
  if name == 'ENOENT' then return false end
  return nil, err
end

-- Who holds the lock at `path` when it is not the wait with `token`: the
-- lines to print. Otherwise nil, and the reason when that cannot be told. A
-- lock that is missing says nothing: on some disks it looks so for a moment
-- while a newer wait takes it.
local function superseded(path, token)
  local owner, err = files.lock_owner(path)
  if err then return nil, err end
  if owner and owner.token ~= token then return { 'EVENT superseded' } end
end

-- What is due in the session in `dir`, as the lines to print; nil when
-- nothing is, and nil and the reason when that cannot be told. `wait` holds
-- the `token` of this wait, the path of its `lock`, and the number of `lines`
-- in the log when nothing was due: only a new one can change that, as replies
-- only make less due. While the batch `during` has comments without a reply,
-- no batch is due, and a finish is told as FINISHED: the agent still has work,
-- so it is not the end that EVENT finish tells.
local function look(dir, wait)
  local there, closed, lines, err
  there, err = exists(dir)
  if err then return nil, err end
  if not there then return nil, dir .. ' is gone' end
  lines, err = superseded(wait.lock, wait.token)
  if lines or err then return lines, err end
  closed, err = exists(dir .. '/closed')
  if err then return nil, err end
  if closed then return { 'EVENT closed' } end

  local list, count
  list, count, err = events.read(dir)
  if err then return nil, err end
  if count == wait.lines then return nil end
  local pending
  pending, err = batch.pending(dir)
  if not pending then return nil, err end
  local first = pending[1]
  if vim.iter(pending):any(function(left) return left.n == wait.during end) then
    for _, event in ipairs(list) do
      if event.type == 'finish' then return M.finish_lines('FINISHED', event, dir) end
    end
    -- Another batch is due once the replies to this one are there, which no
    -- new line in the log says.
    if #pending == 1 then wait.lines = count end
    return nil
  end
  if first then
    -- Working that out took time, in which a newer wait may have come.
    lines, err = superseded(wait.lock, wait.token)
    if lines or err then return lines, err end
    lines = {
      'EVENT batch ' .. first.n,
      ('FILE %s/batches/%d.md'):format(dir, first.n),
      'COMMENTS ' .. table.concat(first.ids, ' '),
    }
    if first.again then table.insert(lines, 'AGAIN') end
    return lines
  end
  for _, event in ipairs(list) do
    if event.type == 'finish' then return M.finish_lines('EVENT finish', event, dir) end
  end
  wait.lines = count
end

-- Looks once a second, for `timeout` seconds, until something is due or
-- `stopped` says to stop. Returns as run does.
local function watch(dir, timeout, stopped, during)
  local ends = vim.uv.hrtime() + timeout * 1e9
  local wait, err = { lock = dir .. '/wait.lock', during = during }, nil
  wait.token, err = files.take_lock(wait.lock)
  if not wait.token then return nil, err end
  while true do
    local lines
    lines, err = look(dir, wait)
    -- Once more: the log may have been met while an append cut a half line
    -- off.
    if err then lines, err = look(dir, wait) end
    if lines or err then return lines, err end
    local left = math.ceil((ends - vim.uv.hrtime()) / 1e6)
    if left <= 0 then return { 'EVENT none' } end
    -- Its time tells how long ago a wait was there.
    files.renew_lock(wait.lock)
    -- Not a sleep: that would hold a signal back until it is over.
    vim.wait(math.min(left, 1000), stopped, 1000)
    if stopped() then return nil, nil, 130 end
  end
end

-- Waits in the session in `dir`, at most `timeout` seconds; with `during`,
-- while the agent handles the batch of that number. Returns the lines to
-- print; nil and the reason; or, when Ctrl-C ended it, nil, nil and the exit
-- code.
function M.run(dir, timeout, during)
  -- Left to Neovim before 0.12, SIGINT ends it without removing its socket.
  local stop = false
  local signal = vim.uv.new_signal()
  signal:start('sigint', function() stop = true end)
  local lines, err, code = watch(dir, timeout, function() return stop end, during)
  signal:close()
  return lines, err, code
end

return M
