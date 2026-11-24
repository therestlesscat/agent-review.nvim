-- The event log of a session, events.jsonl in its folder: one line of JSON
-- for each batch that was sent, and one when the review is finished. Only
-- the Neovim that owns the session appends to it.
local files = require('agent_review.files')

local M = {}

local function path_in(dir) return dir .. '/events.jsonl' end

-- The events of the session in `dir`, oldest first, and the number of
-- complete lines in its log. When a line is damaged, the events are those
-- before it, and the third value is the reason. Returns nil, nil and the
-- reason when the log cannot be read.
function M.read(dir)
  local path = path_in(dir)
  local lines, err = files.complete_lines(path)
  if not lines then return nil, nil, err end
  local events = {}
  for n, line in ipairs(lines) do
    local ok, event = pcall(vim.json.decode, line)
    if not ok or type(event) ~= 'table' then
      return events, #lines, ('%s is damaged: line %d is not an event'):format(path, n)
    end
    table.insert(events, event)
  end
  return events, #lines
end

-- Adds `event`, a table with a `type`, to the log of the session in `dir`,
-- with its number `seq` and the time. A damaged log is refused: what it lost
-- is not known. Returns true, or nil and the reason; when closing the file
-- is what failed, the event may be in the log all the same.
function M.append(dir, event)
  local _, count, err = M.read(dir)
  if err then return nil, err end
  return files.append_line(path_in(dir), vim.json.encode(vim.tbl_extend('force', event, {
    seq = count + 1,
    at = os.date('!%Y-%m-%dT%H:%M:%SZ'),
  })))
end

return M
