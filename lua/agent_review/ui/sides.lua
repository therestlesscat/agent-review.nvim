-- What the two sides of a changed file show: the version before the changes
-- and the version after. Nothing here opens a window or a buffer.
--
-- A side is a table with the `label` for the bar over its window and a
-- `kind`:
--   'file'   the user's own buffer of the file at `path`
--   'text'   the `lines`, read-only; `crlf` when they came from a file whose
--            lines end in a carriage return and a line feed
--   'empty'  nothing, read-only; `why` is what the bar of the other side
--            adds, as that side is shown alone
local git = require('agent_review.git')

local M = {}

local BOM = '\239\187\191'

-- `text` on one line, with its control characters written out: the name of a
-- file or of a branch may hold them.
function M.printable(text)
  return (text:gsub('%c', function(c) return '^' .. string.char((c:byte() + 64) % 128) end))
end

local function empty(label, why) return { kind = 'empty', label = label, why = why } end

-- The side of the `lines` git gave, as Neovim reads the same bytes from disk:
-- the other side is read that way, and all lines would differ otherwise.
-- `unended` when the last line has no line end.
local function text(lines, unended, label)
  local ended = unended and #lines - 1 or #lines
  local crlf = ended > 0
  for n = 1, ended do
    if lines[n]:byte(-1) ~= 13 then crlf = false end
  end
  local out = {}
  for n, line in ipairs(lines) do
    out[n] = crlf and n <= ended and line:sub(1, -2) or line
  end
  if out[1] and vim.startswith(out[1], BOM) then out[1] = out[1]:sub(#BOM + 1) end
  return { kind = 'text', lines = out, crlf = crlf, label = label }
end

local function old_label(session, row)
  local commit = session.base_commit:sub(1, 7)
  local label = 'old · HEAD ' .. commit
  if session.mode == 'branch' then
    local ref = session.base_ref and M.printable(session.base_ref) .. ', ' or ''
    label = ('old · %smerge-base %s'):format(ref, commit)
  end
  return row.old_path and label .. ' · ' .. M.printable(row.old_path) or label
end

-- The old side of `row`, a row of git.changed_files, in the `session` of the
-- repository `top`. Returns nil and the reason when git cannot give it.
function M.old(top, session, row)
  if not session.base_commit then return empty('old · no commits yet', 'no commits yet') end
  if row.status == 'added' then return empty('old · no such file', 'added') end
  local lines, unended = git.old_lines(top, session.base_commit, row.old_path or row.path)
  if not lines then return nil, unended end
  return text(lines, unended, old_label(session, row))
end

-- The same for the new side. A link is not followed, as it may lead out of
-- the repository: like git, the side shows where it leads.
function M.new(top, session, row)
  if row.status == 'deleted' then return empty('new · deleted', 'deleted') end
  if session.mode == 'staged' then
    local lines, unended = git.staged_lines(top, row.path)
    if not lines then return nil, unended end
    return text(lines, unended, 'new · staged')
  end
  local label, path = 'new · working tree', top .. '/' .. row.path
  local stat, err, name = vim.uv.fs_lstat(path)
  if name == 'ENOENT' or name == 'ENOTDIR' then return empty('new · not on disk', 'not on disk') end
  if not stat then return nil, err end
  if stat.type == 'file' then return { kind = 'file', path = path, label = label } end
  if stat.type ~= 'link' then return nil, path .. ' is not a regular file' end
  local target
  target, err = vim.uv.fs_readlink(path)
  if not target then return nil, err end
  return text(vim.split(target, '\n', { plain = true }), true, label)
end

-- Whether `row` has a diff to show; false and why not for one that has none.
function M.shown(row)
  local note = row.note or row.binary and 'binary'
  if note then return false, note end
  return true
end

return M
