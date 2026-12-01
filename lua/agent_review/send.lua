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
local files = require('agent_review.files')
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

-- Whether the lists of ids `a` and `b` hold the same ids, each once.
local function same_ids(a, b)
  if #a ~= #b then return false end
  local left = {}
  for _, id in ipairs(a) do left[id] = true end
  for _, id in ipairs(b) do
    if not left[id] then return false end
    left[id] = nil
  end
  return true
end

-- Puts right a Send of the session in `dir` that was cut short. Comments
-- marked sent in a batch that has no event are finished when they are all of
-- the next batch, the one after the last event, and its .json names exactly
-- them: its event is appended. Otherwise they go back to draft. Batch files
-- with no marks are left: nothing reads them, and the next Send replaces
-- them. Returns what it did: `finished`, the batch's number, or `unsent`, the
-- ids put back to draft; an empty table when there was nothing to do. Or nil
-- and the reason.
function M.repair(dir, check)
  check = check or always
  local sent, err = batch.sent_in(dir)
  if not sent then return nil, err end
  local data
  data, err = store.load(dir)
  if not data then return nil, err end
  local next_n = 1
  for _, number in ipairs(sent) do
    if number >= next_n then next_n = number + 1 end
  end
  local ids, all_next = {}, true
  for _, comment in ipairs(data.comments) do
    if comment.state == 'sent' and not vim.list_contains(sent, comment.batch) then
      table.insert(ids, comment.id)
      if comment.batch ~= next_n then all_next = false end
    end
  end
  if #ids == 0 then return {} end
  local listed = all_next and batch.comments_in(dir, next_n)
  local ok
  if listed and same_ids(ids, vim.tbl_map(function(comment) return comment.id end, listed)) then
    ok, err = check()
    if not ok then return nil, err end
    ok, err = append(dir, { type = 'batch', n = next_n }, function()
      local now = batch.sent_in(dir)
      return now ~= nil and vim.list_contains(now, next_n)
    end)
    if not ok then return nil, err end
    return { finished = next_n }
  end
  ok, err = check()
  if not ok then return nil, err end
  ok, err = store.unsend(dir, ids)
  if not ok then return nil, err end
  return { unsent = ids }
end

-- Sends the drafts of the session in `dir` as its next batch; `repaired` is
-- what the repair before it did, or nil. Returns as send does, without
-- `repaired`.
local function send_drafts(dir, session, check, repaired)
  local drafts, err = drafts_in(dir)
  if not drafts then return nil, err end
  if #drafts == 0 then
    if repaired then return {} end
    return nil, 'no drafts to send'
  end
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

-- Repairs a Send cut short in the session in `dir`, as repair does. Returns
-- what it did, or nil when that was nothing; or false and the reason.
local function repair_first(dir, check)
  local repaired, err = M.repair(dir, check)
  if not repaired then return false, err end
  return next(repaired) and repaired or nil
end

-- Sends the drafts of the session in `dir` as its next batch, after
-- repairing a Send cut short; a repair that fails stops it. `session` is its
-- session.json. Returns the batch's number `n` and the `ids` sent, and what
-- the repair did as `repaired` when it did something; with no drafts, only
-- `repaired`. Or nil and the reason, and what the repair did, which a later
-- failure does not undo.
function M.send(dir, session, check)
  check = check or always
  local repaired, err = repair_first(dir, check)
  if repaired == false then return nil, err end
  local result
  result, err = send_drafts(dir, session, check, repaired)
  if not result then return nil, err, repaired end
  result.repaired = repaired
  return result
end

-- Whether the log of the session in `dir` holds the finish event.
local function finished(dir)
  local list = events.read(dir)
  for _, event in ipairs(list or {}) do
    if event.type == 'finish' then return true end
  end
  return false
end

-- Finishes the review in `dir`, after repairing a Send cut short; a repair
-- that fails stops it. Drafts left, those repair put back among them, are
-- sent first when `what` is 'send', removed when it is 'drop', and refused
-- otherwise. A `final` text, the reviewer's final comment, is written to
-- final.md before that, so that a write that fails leaves the drafts as they
-- were; the finish line then says it is there, so a final.md left by a
-- finish cut short is never handed to the agent. Returns a table with what
-- was `sent`, as send returns it, if anything, and what the repair did as
-- `repaired`, when it did something; or nil and the reason, and what the
-- repair did.
function M.finish(dir, session, what, check, final)
  check = check or always
  local repaired, err = repair_first(dir, check)
  if repaired == false then return nil, err end
  local drafts
  drafts, err = drafts_in(dir)
  if not drafts then return nil, err, repaired end
  local sent, ok
  if final then
    ok, err = check()
    if not ok then return nil, err, repaired end
    local mark
    mark, err = files.random_hex(8)
    if not mark then return nil, err, repaired end
    ok, err = files.write_atomic(dir .. '/final.md', batch.final(final, mark))
    if not ok then return nil, err, repaired end
  end
  if #drafts > 0 then
    if what == 'send' then
      sent, err = send_drafts(dir, session, check, nil)
      if not sent then return nil, err, repaired end
    elseif what == 'drop' then
      for _, comment in ipairs(drafts) do
        ok, err = check()
        if not ok then return nil, err, repaired end
        ok, err = store.remove(dir, comment.id)
        if not ok then return nil, err, repaired end
      end
    else
      return nil, ('%d %s not sent'):format(#drafts, #drafts == 1 and 'draft is' or 'drafts are'), repaired
    end
  end
  ok, err = check()
  if not ok then return nil, err, repaired end
  ok, err = append(dir, { type = 'finish', final = final and true or nil },
    function() return finished(dir) end)
  if not ok then return nil, err, repaired end
  return { sent = sent, repaired = repaired }
end

return M
