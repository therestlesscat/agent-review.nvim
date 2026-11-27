-- What Send and Finish write in a session's folder. Send writes the batch
-- files, then marks the drafts sent, then appends the event: the agent sees
-- a batch only once its event is there, so the batch it sees is whole.
--
-- Each function takes `check`, called before each write: true, or nil and
-- the reason not to write, as when another Neovim took the review over. The
-- first refusal stops it. The writes are called through their modules when
-- they run, so a test can replace one.
local batch = require('agent_review.batch')
local events = require('agent_review.events')
local store = require('agent_review.store')

local M = {}

local function always() return true end

-- The drafts of the session in `dir`, or nil and the reason.
local function drafts_in(dir)
  local data, err = store.load(dir)
  if not data then return nil, err end
  return vim.tbl_filter(function(comment) return comment.state == 'draft' end, data.comments)
end

-- Appends `event` to the log of the session in `dir`. A failed append may
-- have written its line all the same, when closing the file is what failed:
-- `there` says whether the log now holds it. Returns true, or nil and the
-- reason.
local function append(dir, event, there)
  local ok, err = events.append(dir, event)
  if ok or there() then return true end
  return nil, err
end

-- Sends the drafts of the session in `dir` as its next batch. `session` is
-- its session.json. Returns the batch's number `n` and the `ids` sent, or
-- nil and the reason.
function M.send(dir, session, check)
  check = check or always
  local drafts, err = drafts_in(dir)
  if not drafts then return nil, err end
  if #drafts == 0 then return nil, 'no drafts to send' end
  -- Read before anything is written: a damaged log leaves the drafts drafts.
  local sent
  sent, err = batch.sent_in(dir)
  if not sent then return nil, err end
  local n = 1
  for _, number in ipairs(sent) do
    if number >= n then n = number + 1 end
  end
  local ids = vim.tbl_map(function(comment) return comment.id end, drafts)
  local ok
  ok, err = check()
  if not ok then return nil, err end
  ok, err = batch.write(dir, n, drafts, session)
  if not ok then return nil, err end
  ok, err = check()
  if not ok then return nil, err end
  ok, err = store.mark_sent(dir, ids, n)
  if not ok then return nil, err end
  ok, err = check()
  if not ok then return nil, err end
  ok, err = append(dir, { type = 'batch', n = n }, function()
    local now = batch.sent_in(dir)
    return now ~= nil and vim.list_contains(now, n)
  end)
  if not ok then
    return nil, ('batch %d is written but may not have reached the agent: %s; press Send again'):format(n, err)
  end
  return { n = n, ids = ids }
end

-- Whether the log of the session in `dir` holds the finish event.
local function finished(dir)
  local list = events.read(dir)
  for _, event in ipairs(list or {}) do
    if event.type == 'finish' then return true end
  end
  return false
end

-- Finishes the review in `dir`. Drafts left are sent first when `what` is
-- 'send', removed when it is 'drop', and refused otherwise. Returns a table
-- with what was `sent`, as send returns it, if anything; or nil and the
-- reason.
function M.finish(dir, session, what, check)
  check = check or always
  local drafts, err = drafts_in(dir)
  if not drafts then return nil, err end
  local sent, ok
  if #drafts > 0 then
    if what == 'send' then
      sent, err = M.send(dir, session, check)
      if not sent then return nil, err end
    elseif what == 'drop' then
      for _, comment in ipairs(drafts) do
        ok, err = check()
        if not ok then return nil, err end
        ok, err = store.remove(dir, comment.id)
        if not ok then return nil, err end
      end
    else
      return nil, ('%d %s not sent'):format(#drafts, #drafts == 1 and 'draft is' or 'drafts are')
    end
  end
  ok, err = check()
  if not ok then return nil, err end
  ok, err = append(dir, { type = 'finish' }, function() return finished(dir) end)
  if not ok then return nil, err end
  return { sent = sent }
end

return M
