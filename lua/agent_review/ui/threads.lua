-- The comments of a review as threads: a comment that starts one and the
-- follow-ups under it, where each thread is now, and how many there are of
-- each state. Nothing here opens a window or reads a file.
local anchor = require('agent_review.anchor')

local M = {}

-- The verdicts a reply can have; a thread whose newest comment has one is in
-- that state.
local VERDICTS = { fixed = true, answered = true, refused = true, ['anchor-lost'] = true }

local function number_of(id) return tonumber(id:sub(2)) end

local function by_number(a, b) return number_of(a.id) < number_of(b.id) end

-- The threads of `comments`, as store.load gives them, oldest first. `replies`
-- holds the reply to a comment by its id. Each thread has:
--   id          the id of its first comment
--   first       that comment
--   comments    all of its comments, oldest first
--   state       'draft', 'waiting', or the verdict of the newest one's reply
--   reply       the newest reply in the thread, which may say where the code is
function M.build(comments, replies)
  local list, by_id = {}, {}
  for _, comment in ipairs(comments) do
    if not comment.in_reply_to then
      local thread = { id = comment.id, first = comment, comments = {} }
      by_id[comment.id] = thread
      table.insert(list, thread)
    end
  end
  for _, comment in ipairs(comments) do
    local thread = by_id[comment.in_reply_to or comment.id]
    if thread then table.insert(thread.comments, comment) end
  end
  table.sort(list, function(a, b) return by_number(a.first, b.first) end)
  for _, thread in ipairs(list) do
    table.sort(thread.comments, by_number)
    for _, comment in ipairs(thread.comments) do
      thread.reply = replies[comment.id] or thread.reply
    end
    local last = thread.comments[#thread.comments]
    local reply = replies[last.id]
    if last.state == 'draft' then
      thread.state = 'draft'
    elseif not reply then
      thread.state = 'waiting'
    else
      -- Whatever a reply holds, it is a reply; one with a verdict of no known
      -- kind is shown as refused.
      thread.state = VERDICTS[reply.verdict] and reply.verdict or 'refused'
    end
  end
  return list
end

-- The place of `comment`: its side, path and lines.
local function place_of(comment)
  return { side = comment.side, path = comment.path, line = comment.line, line_end = comment.line_end }
end

-- Where each of the threads `list` is now. `read(path)` gives the lines of
-- the new side of a file, or nil when it has none. Returns:
--   places   by thread id, its place, or false when it is lost
--   moves    by comment id, the fields store.move takes, for every comment
--            of each thread that moved
function M.place(list, read)
  local places, moves = {}, {}
  for _, thread in ipairs(list) do
    local fields = anchor.place(thread.first, thread.reply, read)
    if not fields then
      places[thread.id] = false
    elseif next(fields) == nil then
      places[thread.id] = place_of(thread.first)
    else
      places[thread.id] = place_of(fields)
      for _, comment in ipairs(thread.comments) do moves[comment.id] = fields end
    end
  end
  return places, moves
end

-- The key under which a thread is counted: its side and path.
function M.key(side, path) return side .. '\0' .. path end

-- What a thread counts as: 'draft', 'waiting', 'replied' or 'lost'.
local function kind_of(thread, place)
  if place == false then return 'lost' end
  if thread.state == 'draft' or thread.state == 'waiting' then return thread.state end
  return 'replied'
end

-- How many threads there are of each kind: `all`, and by key (side and path)
-- of the place each one has, or had when it was lost.
function M.counts(list, places)
  local counts = { all = {}, by = {} }
  for _, thread in ipairs(list) do
    local place = places[thread.id]
    local kind = kind_of(thread, place)
    local where = place or thread.first
    local key = M.key(where.side, where.path)
    counts.by[key] = counts.by[key] or {}
    counts.by[key][kind] = (counts.by[key][kind] or 0) + 1
    counts.all[kind] = (counts.all[kind] or 0) + 1
  end
  return counts
end

return M
