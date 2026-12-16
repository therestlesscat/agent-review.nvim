-- Where a comment is after its file changed. Nothing here reads or writes a
-- file: the caller gives the lines, and saves the answer.
--
-- A wrong place is worse than none: a comment whose text is found twice, or
-- was not the only one of its kind when it was placed, is not guessed at.
local M = {}

-- `line` without the white space at its ends. vim.trim alone takes seconds
-- for a line of many thousand blanks before Neovim 0.12.
local function trim(line) return line:find('%S') and vim.trim(line) or '' end

-- The ways to compare lines, from the tightest to the loosest. Lines that are
-- equal in one are equal in all that follow it.
local FORMS = {
  function(line) return line end,
  function(line) return line:match('^(.*%S)') or '' end,
  trim,
  function(line) return (trim(line):gsub('%s+', ' ')) end,
}

-- How many lines before and after the commented ones are kept.
local CONTEXT = 2

-- `lines` without what may differ between a file and the buffer that shows
-- it: a byte-order mark and the carriage returns at line ends. A NUL byte is
-- a newline, as in a buffer; vim.fn.sha256 refuses it before Neovim 0.12.
-- Doing it twice would take a second carriage return, so it is done once, on
-- what comes from outside.
local function normalised(lines)
  -- An empty file has one line in a buffer, and none on disk.
  if not lines[1] then lines = { '' } end
  local out = {}
  for n, line in ipairs(lines) do
    if n == 1 and line:sub(1, 3) == '\239\187\191' then line = line:sub(4) end
    if line:byte(-1) == 13 then line = line:sub(1, -2) end
    out[n] = line:gsub('%z', '\n')
  end
  return out
end

-- The fingerprint of lines that are normalised.
local function hash(lines)
  return 'sha256:' .. vim.fn.sha256(table.concat(lines, '\n'))
end

-- The fingerprint of the lines of a file. It is the same for two files that
-- differ only in their line ends, a byte-order mark or the final newline.
function M.fingerprint(lines) return hash(normalised(lines)) end

-- Where in `lines` the lines `text` stand, compared in form `n`, for each
-- form from 1 to `loosest`: a list of the first lines.
local function find(lines, text, loosest)
  local found = {}
  local form = FORMS[loosest]
  local wanted = vim.tbl_map(form, text)
  local all = vim.tbl_map(form, lines)
  found[loosest] = {}
  for at = 1, #all - #wanted + 1 do
    local k = 1
    while k <= #wanted and all[at + k - 1] == wanted[k] do k = k + 1 end
    if k > #wanted then table.insert(found[loosest], at) end
  end
  -- What a tighter form finds is among what the next looser one found.
  for n = loosest - 1, 1, -1 do
    form = FORMS[n]
    found[n] = vim.tbl_filter(function(at)
      for k, line in ipairs(text) do
        if form(lines[at + k - 1]) ~= form(line) then return false end
      end
      return true
    end, found[n + 1])
  end
  return found
end

-- The loosest form in which `text`, which stands in `lines`, stands there only
-- once; 0 when it has an exact twin, or is too ordinary to be found by: no
-- letter or digit, as in a blank line or a lone brace.
local function unique(lines, text)
  if not table.concat(text):find('[%w\128-\255]') then return 0 end
  local found = find(lines, text, #FORMS)
  for n = #FORMS, 1, -1 do
    if #found[n] == 1 then return n end
  end
  return 0
end

-- The only place of `text` in `lines`, in the tightest form up to `loosest`
-- that finds it; nil when there are more. What one form finds twice, no
-- looser one finds once.
local function search(lines, text, loosest)
  -- The number was read from a file.
  if not FORMS[loosest] then return nil end
  local found = find(lines, text, loosest)
  for n = 1, loosest do
    if #found[n] == 1 then return found[n][1] end
  end
end

-- The commented lines with those around them.
local function block_of(anchor)
  return vim.iter({ anchor.before, anchor.lines, anchor.after }):flatten():totable()
end

-- capture, for lines that are normalised.
local function captured(lines, first, last)
  local anchor = {
    before = vim.list_slice(lines, math.max(1, first - CONTEXT), first - 1),
    lines = vim.list_slice(lines, first, last),
    after = vim.list_slice(lines, last + 1, math.min(#lines, last + CONTEXT)),
  }
  -- How loosely the text may be compared and still be the only one: text
  -- that had a twin, and is found once later, may be the twin.
  anchor.block = unique(lines, block_of(anchor))
  anchor.alone = unique(lines, anchor.lines)
  return { line = first, line_end = last, anchor = anchor, fingerprint = hash(lines) }
end

-- What is kept of the lines `first` to `last` of a file with `lines`, to find
-- them again: `line`, `line_end`, `anchor` and `fingerprint` of a comment.
function M.capture(lines, first, last) return captured(normalised(lines), first, last) end

local function whole(n) return type(n) == 'number' and n >= 1 and n == math.floor(n) end

-- Whether `location` can be followed: it comes from a file that anyone may
-- have written, and its path must not lead out of the repository.
local function sound(location)
  if type(location) ~= 'table' then return false end
  local path = location.path
  return type(path) == 'string' and path:sub(1, 1) ~= '/'
    and not ('/' .. path .. '/'):find('/../', 1, true)
    and whole(location.line) and whole(location.line_end) and location.line <= location.line_end
    and type(location.fingerprint) == 'string'
end

-- The fields of `comment` that change when it is put on the lines `first` to
-- `last` of the new side of `path`; none when it is there already.
local function moved(comment, path, lines, first, last)
  if comment.side == 'new' and comment.path == path and comment.line == first
    and comment.line_end == last and comment.fingerprint == hash(lines) then
    return {}
  end
  local fields = captured(lines, first, last)
  fields.path, fields.side = path, 'new'
  return fields
end

-- Where `comment` is now: its fields that change, for store.update, none when
-- it stays, or nil when its lines are lost. `reply` is the agent's reply to
-- it, or nil. `read(path)` gives the lines of the new side of a file, or nil
-- when there are none.
function M.place(comment, reply, read)
  local function lines_of(path)
    local lines = read(path)
    return lines and normalised(lines) or {}
  end

  -- Where the agent says it is, as long as the file is the one it counted.
  local location = reply and reply.location
  if sound(location) then
    local lines = lines_of(location.path)
    if location.line_end <= #lines and hash(lines) == location.fingerprint then
      return moved(comment, location.path, lines, location.line, location.line_end)
    end
  end

  -- The old side is a commit.
  if comment.side == 'old' then return {} end

  local lines = lines_of(comment.path)
  if hash(lines) == comment.fingerprint and comment.line_end <= #lines then return {} end

  local anchor = comment.anchor
  local count = #anchor.lines
  if count == 0 then return nil end
  local first = search(lines, block_of(anchor), anchor.block)
  if first then
    first = first + #anchor.before
  else
    first = search(lines, anchor.lines, anchor.alone)
  end
  return first and moved(comment, comment.path, lines, first, first + count - 1)
end

-- What tells where lines of a file are once it changed from the lines `was` to
-- `now`, by a diff of the two: a function of the first and last line, which
-- returns both as they are now. An edited line is the one that took its place,
-- a deleted one the line after it. The function returns nil when the file is
-- empty now. For comments whose text is gone, which M.place calls lost.
function M.follow(was, now)
  if not now[1] then return function() end end
  -- A NUL byte is written as \1: vim.diff can crash Neovim 0.10.0 on one.
  local function text(lines)
    return table.concat(vim.tbl_map(function(line) return (line:gsub('\n', '\1')) end, normalised(lines)), '\n') .. '\n'
  end
  -- linematch pairs the lines of a small change by how alike they are.
  local hunks = vim.diff(text(was), text(now), { result_type = 'indices', linematch = 60 })
  local function to(line)
    local by = 0
    for _, hunk in ipairs(hunks) do
      local from, count, new_from, new_count = unpack(hunk)
      -- Lines only added, or only deleted, are given by the line before them.
      if count == 0 then from = from + 1 end
      if line < from then break end
      if line < from + count then
        return new_count == 0 and new_from + 1 or new_from + math.min(line - from, new_count - 1)
      end
      by = by + new_count - count
    end
    return line + by
  end
  -- The line after the last is not there.
  return function(first, last) return math.min(to(first), #now), math.min(to(last), #now) end
end

return M
