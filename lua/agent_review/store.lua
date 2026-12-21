-- The comments of a session, comments.json in its folder. Only the Neovim
-- that owns the session writes it. What is written passes the same check as
-- what is read, so nothing is written that could not be read back.
local files = require('agent_review.files')

local M = {}

local VERSION = 1

local MAX_CHARACTERS = 8000

local KINDS = { change = true, question = true }
local SIDES = { old = true, new = true }
local STATES = { draft = true, sent = true }

-- The fields a caller gives: those that say what the comment is, which are
-- fixed once it is sent, and those that say where it is, which are not,
-- because the code moves.
local CONTENT = { kind = true, body = true }
local PLACE = {
  path = true, side = true, line = true, line_end = true, anchor = true,
  fingerprint = true,
}

-- Written as null when they have no value.
local NULLABLE = { 'batch', 'in_reply_to', 'sent' }

local function path_in(dir) return dir .. '/comments.json' end

local function now() return os.date('!%Y-%m-%dT%H:%M:%SZ') end

-- Whether `n` is a whole number from 1 to 2^31 - 1.
local function whole(n)
  return type(n) == 'number' and n >= 1 and n < 2 ^ 31 and n == math.floor(n)
end

-- The number in a comment id, such as 3 in C3; nil for anything else.
local function number_of(id)
  return type(id) == 'string' and tonumber(id:match('^C([1-9]%d*)$')) or nil
end

local function is_texts(list)
  if not vim.islist(list) then return false end
  for _, text in ipairs(list) do
    if type(text) ~= 'string' then return false end
  end
  return true
end

-- What is wrong with `comment`; nil when nothing is.
local function wrong(comment)
  if type(comment) ~= 'table' then return 'not a comment' end
  if not number_of(comment.id) then return 'the comment has no valid id' end
  if not KINDS[comment.kind] then return 'the comment has no valid kind' end
  if not SIDES[comment.side] then return 'the comment has no valid side' end
  if not STATES[comment.state] then return 'the comment has no valid state' end
  if type(comment.path) ~= 'string' or comment.path == '' then return 'the comment has no valid path' end
  if type(comment.body) ~= 'string' then return 'the comment has no valid text' end
  local line, line_end = comment.line, comment.line_end
  if not (whole(line) and whole(line_end) and line <= line_end) then
    return 'the lines of the comment are not 1 <= line <= line_end'
  end
  local anchor = comment.anchor
  if type(anchor) ~= 'table'
    or not (is_texts(anchor.before) and is_texts(anchor.lines) and is_texts(anchor.after)) then
    return 'the comment has no valid anchor'
  end
end

-- What is wrong with the text of a comment; nil when nothing is.
local function wrong_text(body)
  if not body:find('%S') then return 'the comment is empty' end
  -- Characters are counted as the bytes that start one in UTF-8.
  local _, characters = body:gsub('[^\128-\191]', '')
  if characters > MAX_CHARACTERS then return 'the comment is over 8,000 characters' end
end

-- What is wrong with `data`, the contents of the file; nil when nothing is.
local function wrong_in(data)
  if not vim.islist(data.comments) then return 'no list of comments' end
  if not whole(data.next_id) then return 'no next id' end
  local seen = {}
  for n, comment in ipairs(data.comments) do
    local reason = wrong(comment)
    if reason then return ('%s (comment %d)'):format(reason, n) end
    local id = comment.id
    if seen[id] then return id .. ' is there twice' end
    seen[id] = true
    if number_of(id) >= data.next_id then
      return ('the next id, %d, is not above %s'):format(data.next_id, id)
    end
  end
end

-- Takes out of the comments of `data` what a file written by hand may hold in
-- the fields that may be null, so that whatever reads a comment finds a value it
-- can use, or none. A follow-up to a comment that does not start a thread would
-- be sent without being shown: it becomes a comment of its own.
local function clean(data)
  local starts = {}
  for _, comment in ipairs(data.comments) do starts[comment.id] = comment.in_reply_to == nil end
  for _, comment in ipairs(data.comments) do
    if not whole(comment.batch) then comment.batch = nil end
    if type(comment.sent) ~= 'string' then comment.sent = nil end
    if not starts[comment.in_reply_to] then comment.in_reply_to = nil end
  end
  return data
end

-- The comments of the session in `dir`, as `comments`, and the number of the
-- next one, as `next_id`. Returns nil and the reason when they cannot be
-- read.
function M.load(dir)
  local path = path_in(dir)
  local data, err = files.read_json(path, VERSION)
  if err then return nil, err end
  if not data then
    -- The first Send makes batches/, from drafts this file held. With it
    -- there, the file was lost: numbering again from C1 would give new
    -- comments the ids of sent ones, and their replies.
    local stat, stat_err, name = vim.uv.fs_lstat(dir .. '/batches')
    if not stat and name ~= 'ENOENT' then return nil, stat_err end
    if stat then
      return nil, ('%s is missing, though this review sent comments: new ones would take their ids, so no comment is read or written'):format(path)
    end
    return { next_id = 1, comments = {} }
  end
  local reason = wrong_in(data)
  if reason then return nil, ('%s is damaged: %s'):format(path, reason) end
  return clean(data)
end

-- Writes `data`, as load returns it, if it can be read back. Returns true, or
-- nil and the reason.
local function save(dir, data)
  local reason = wrong_in(data)
  if reason then return nil, reason end
  local comments = {}
  for n, comment in ipairs(data.comments) do
    comments[n] = vim.tbl_extend('force', {}, comment)
    for _, field in ipairs(NULLABLE) do
      if comment[field] == nil then comments[n][field] = vim.NIL end
    end
  end
  return files.write_atomic(path_in(dir), vim.json.encode(vim.tbl_extend('force', data, {
    version = VERSION,
    comments = comments,
  })) .. '\n')
end

-- For the review that finds the file gone, and still has what load returned.
M.restore = save

-- The comment `id` in `data`, and its place in the list; nil and the reason
-- when there is none.
local function find(data, id)
  for n, comment in ipairs(data.comments) do
    if comment.id == id then return comment, n end
  end
  return nil, 'no comment ' .. tostring(id)
end

-- The same for a draft; nil and the reason when it was sent.
local function find_draft(data, id)
  local comment, n = find(data, id)
  if not comment then return nil, n end
  if comment.state ~= 'draft' then return nil, id .. ' was sent already' end
  return comment, n
end

-- Adds a draft and returns its id, or nil and the reason. `fields` are its
-- kind, text and place, and, for a follow-up, `in_reply_to`: the sent
-- comment that starts the thread.
function M.add(dir, fields)
  local data, err = M.load(dir)
  if not data then return nil, err end
  for field in pairs(fields) do
    if not (CONTENT[field] or PLACE[field] or field == 'in_reply_to') then
      return nil, 'a comment cannot be given ' .. field
    end
  end
  if fields.in_reply_to ~= nil then
    local first
    first, err = find(data, fields.in_reply_to)
    if not first then return nil, err end
    if first.state ~= 'sent' then return nil, first.id .. ' is a draft' end
    if first.in_reply_to then return nil, first.id .. ' does not start a thread' end
  end
  local comment = vim.tbl_extend('force', fields, {
    id = 'C' .. data.next_id,
    state = 'draft',
    created = now(),
  })
  local reason = wrong(comment) or wrong_text(comment.body)
  if reason then return nil, reason end
  table.insert(data.comments, comment)
  data.next_id = data.next_id + 1
  local ok
  ok, err = save(dir, data)
  if not ok then return nil, err end
  return comment.id
end

-- Changes `fields` of the comment `id`: its kind and text while it is a
-- draft, its place at any time. Returns true, or nil and the reason.
function M.update(dir, id, fields)
  local data, err = M.load(dir)
  if not data then return nil, err end
  local comment, n = find(data, id)
  if not comment then return nil, n end
  for field in pairs(fields) do
    if not (CONTENT[field] or PLACE[field]) then return nil, 'a comment cannot be given ' .. field end
    if CONTENT[field] and comment.state ~= 'draft' then return nil, id .. ' was sent already' end
  end
  local changed = vim.tbl_extend('force', comment, fields)
  local reason = wrong(changed) or (fields.body and wrong_text(changed.body))
  if reason then return nil, reason end
  data.comments[n] = changed
  return save(dir, data)
end

-- Moves many comments in one write: `moves` holds, by comment id, the fields
-- that say where it is. All of them are written, or none. Returns true, or
-- nil and the reason.
function M.move(dir, moves)
  local data, err = M.load(dir)
  if not data then return nil, err end
  for id, fields in pairs(moves) do
    local comment, n = find(data, id)
    if not comment then return nil, n end
    for field in pairs(fields) do
      if not PLACE[field] then return nil, 'a comment cannot be moved by ' .. field end
    end
    local changed = vim.tbl_extend('force', comment, fields)
    local reason = wrong(changed)
    if reason then return nil, reason end
    data.comments[n] = changed
  end
  return save(dir, data)
end

-- Removes the draft `id`; its id is not used again. Returns true, or nil and
-- the reason.
function M.remove(dir, id)
  local data, err = M.load(dir)
  if not data then return nil, err end
  local comment, n = find_draft(data, id)
  if not comment then return nil, n end
  table.remove(data.comments, n)
  return save(dir, data)
end

-- Marks the drafts `ids` as sent with batch `n`: all of them, or none.
-- Returns true, or nil and the reason.
function M.mark_sent(dir, ids, n)
  if not whole(n) then return nil, 'not a batch number: ' .. tostring(n) end
  local data, err = M.load(dir)
  if not data then return nil, err end
  local drafts = {}
  for _, id in ipairs(ids) do
    local comment
    comment, err = find_draft(data, id)
    if not comment then return nil, err end
    table.insert(drafts, comment)
  end
  local at = now()
  for _, comment in ipairs(drafts) do
    comment.state, comment.batch, comment.sent = 'sent', n, at
  end
  return save(dir, data)
end

-- Puts the sent comments `ids` back to draft: all of them, or none. Only the
-- repair of a Send cut short calls it, for comments marked sent in a batch
-- that never reached the agent. Returns true, or nil and the reason.
function M.unsend(dir, ids)
  local data, err = M.load(dir)
  if not data then return nil, err end
  local sent = {}
  for _, id in ipairs(ids) do
    local comment
    comment, err = find(data, id)
    if not comment then return nil, err end
    if comment.state ~= 'sent' then return nil, id .. ' is a draft' end
    table.insert(sent, comment)
  end
  for _, comment in ipairs(sent) do
    comment.state, comment.batch, comment.sent = 'draft', nil, nil
  end
  return save(dir, data)
end

return M
