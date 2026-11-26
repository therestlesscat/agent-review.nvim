-- The lines of the file panel. Nothing here opens a window or a buffer.
local sides = require('agent_review.ui.sides')
local threads = require('agent_review.ui.threads')

local M = {}

local LETTERS = { added = 'A', modified = 'M', deleted = 'D', renamed = 'R' }

local function title(review)
  local session, count = review.session, #review.rows
  local what = session.mode == 'staged' and 'Staged' or 'Working tree'
  if session.mode == 'branch' then
    what = 'Branch vs ' .. (session.base_ref or (session.base_commit or 'nothing'):sub(1, 7))
  end
  return ('%s · %d %s'):format(what, count, count == 1 and 'file' or 'files')
end

local function name(row)
  local path = row.old_path and row.old_path .. ' → ' .. row.path or row.path
  return LETTERS[row.status] .. ' ' .. path
end

-- The kinds of thread that are counted, how each is written on a row, and in
-- the line of the whole review.
local KINDS = {
  { 'draft', '✎', function(n) return n == 1 and '1 draft' or n .. ' drafts' end },
  { 'waiting', '↑', function(n) return n .. ' waiting' end },
  { 'replied', '✓', function(n) return n .. ' replied' end },
  { 'lost', '!', function(n) return n .. ' lost' end },
}

-- `counts`, threads by kind, as the row's marks, or as words; nil for none.
local function counted(counts, as_words)
  local parts = {}
  for _, kind in ipairs(KINDS) do
    local n = counts and counts[kind[1]]
    if n and n > 0 then table.insert(parts, as_words and kind[3](n) or kind[2] .. n) end
  end
  if #parts > 0 then return table.concat(parts, as_words and ' · ' or ' ') end
end

-- The threads of `row` by kind: those on its new side, and those on its old
-- side, which has the old path of a renamed file. An added file has no old
-- side: a thread on the old side of its path is on the row of the file
-- renamed from it.
local function row_counts(review, row)
  local by = review.counts and review.counts.by or {}
  local out = {}
  local keys = { threads.key('new', row.path) }
  if row.status ~= 'added' then table.insert(keys, threads.key('old', row.old_path or row.path)) end
  for _, key in ipairs(keys) do
    for kind, n in pairs(by[key] or {}) do out[kind] = (out[kind] or 0) + n end
  end
  return out
end

-- The lines of the panel of `review`: its `session`, its `rows`, the open
-- `row`, the `keys` mapped in the panel (rows of config.keys), its threads
-- counted (`counts`, as threads.counts gives them) and, when it is
-- read-only, why (`read_only`). Returns the lines, the row of each line that
-- has one, and the line of the open row.
function M.lines(review)
  local lines, items, open = {}, {}, nil
  -- A path or a branch may hold a line break.
  local function add(line) table.insert(lines, sides.printable(line)) end
  local function add_row(row, note)
    local marks = counted(row_counts(review, row))
    add(name(row) .. (note and '  ' .. note or '') .. (marks and '  ' .. marks or ''))
    items[#lines] = row
    if review.row and review.row.path == row.path then open = #lines end
  end

  add(title(review))
  add(counted(review.counts and review.counts.all, true) or '')
  add(review.read_only and 'Read-only: ' .. review.read_only or '')
  local hidden = {}
  for _, row in ipairs(review.rows) do
    local shown, note = sides.shown(row)
    if shown then add_row(row) else table.insert(hidden, { row, note }) end
  end
  if #review.rows == 0 then add('No changes') end
  if #hidden > 0 then
    -- Below the rows that are shown, if there are any.
    if #lines > 3 then add('') end
    add('Not shown')
    for _, entry in ipairs(hidden) do add_row(unpack(entry)) end
  end
  for _, key in ipairs(review.keys) do
    if key.action == 'help' then
      add('')
      add(key.lhs .. ' help')
      break
    end
  end
  return lines, items, open
end

return M
