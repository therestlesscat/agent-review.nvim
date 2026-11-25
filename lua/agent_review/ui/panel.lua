-- The lines of the file panel. Nothing here opens a window or a buffer.
local sides = require('agent_review.ui.sides')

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

-- The lines of the panel of `review`: its `session`, its `rows`, the open
-- `row`, the `keys` mapped in the panel (rows of config.keys) and, when it is
-- read-only, why (`read_only`). Returns the lines, the row of each line that
-- has one, and the line of the open row.
function M.lines(review)
  local lines, items, open = {}, {}, nil
  -- A path or a branch may hold a line break.
  local function add(line) table.insert(lines, sides.printable(line)) end
  local function add_row(row, note)
    add(name(row) .. (note and '  ' .. note or ''))
    items[#lines] = row
    if review.row and review.row.path == row.path then open = #lines end
  end

  add(title(review))
  add(review.read_only and 'Read-only: ' .. review.read_only or '')
  local hidden = {}
  for _, row in ipairs(review.rows) do
    local shown, note = sides.shown(row)
    if shown then add_row(row) else table.insert(hidden, { row, note }) end
  end
  if #review.rows == 0 then add('No changes') end
  if #hidden > 0 then
    if #lines > 2 then add('') end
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
