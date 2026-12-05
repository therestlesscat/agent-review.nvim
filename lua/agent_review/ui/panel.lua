-- The lines of the file panel. Nothing here opens a window or a buffer.
local sides = require('agent_review.ui.sides')
local threads = require('agent_review.ui.threads')

local M = {}

local LETTERS = { added = 'A', modified = 'M', deleted = 'D', renamed = 'R' }

-- The icons of an open and a closed folder: Nerd Font characters U+F07C
-- (nf-fa-folder_open) and U+F07B (nf-fa-folder), written as their UTF-8 bytes.
local FOLDER_OPEN, FOLDER_CLOSED = '\239\129\188', '\239\129\187'

local function title(review)
  local session, count = review.session, #review.rows
  local what = session.mode == 'staged' and 'Staged' or 'Working tree'
  if session.mode == 'branch' then
    what = 'Branch vs ' .. (session.base_ref or (session.base_commit or 'nothing'):sub(1, 7))
  end
  return ('%s · %d %s'):format(what, count, count == 1 and 'file' or 'files')
end

-- The folder part of `path`, with its closing slash; '' at the top.
local function folder_of(path) return path:match('^(.*/)') or '' end

-- The name of `row` on its line in its folder: the file's name. A renamed
-- file shows its old name before the new one, the old path in full when it
-- was in another folder.
local function name(row)
  local text = row.path:sub(#folder_of(row.path) + 1)
  if row.old_path then
    local old = row.old_path
    if folder_of(old) == folder_of(row.path) then old = old:sub(#folder_of(old) + 1) end
    text = old .. ' → ' .. text
  end
  return text
end

-- `rows` as a tree of folders. A folder has its `name` as its line shows it,
-- its `path` from the top, both with a closing slash, its `folders` and its
-- `files`, each in the order of `rows`, so a folder takes the place of its
-- first row. A folder that holds one folder and no file is joined with it
-- into one line, whose `chain` holds the path of each folder on it; `path`
-- is the last. A file and a folder of one name are both kept.
local function tree(rows)
  local top = { folders = {}, files = {}, by = {}, path = '' }
  for _, row in ipairs(rows) do
    local node = top
    for part in folder_of(row.path):gmatch('([^/]*)/') do
      local child = node.by[part]
      if not child then
        child = { name = part .. '/', path = node.path .. part .. '/', folders = {}, files = {}, by = {} }
        node.by[part] = child
        table.insert(node.folders, child)
      end
      node = child
    end
    table.insert(node.files, row)
  end
  local function join(node)
    for n, folder in ipairs(node.folders) do
      local chain = { folder.path }
      while #folder.files == 0 and #folder.folders == 1 do
        local only = folder.folders[1]
        folder = { name = folder.name .. only.name, path = only.path, folders = only.folders, files = only.files }
        table.insert(chain, folder.path)
      end
      folder.chain = chain
      node.folders[n] = folder
      join(folder)
    end
  end
  join(top)
  return top
end

-- The rows of `node` and of every folder in it, in the order the panel
-- draws them: a folder's folders first, then its files.
local function walk(node, out)
  for _, folder in ipairs(node.folders) do walk(folder, out) end
  for _, row in ipairs(node.files) do table.insert(out, row) end
  return out
end

-- The rows of `rows` that can be shown, in the order the panel draws them.
function M.order(rows)
  return walk(tree(vim.tbl_filter(function(row) return (sides.shown(row)) end, rows)), {})
end

-- The key under which a folder is kept closed: its section, 'shown' for
-- the files or 'hidden' for those under "Not shown", and its path. A folder
-- stays closed when the lines around it change: a line of joined folders is
-- closed when any folder on it is.
function M.folder_key(section, path) return section .. '\0' .. path end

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
-- `row`, the folders that are `closed` (by M.folder_key), the `keys` mapped
-- in the panel (rows of config.keys), its threads counted (`counts`, as
-- threads.counts gives them), when it is read-only, why (`read_only`), and,
-- to show icons, `icon`: a function that gives a file's icon and highlight
-- group from its path, or nothing. Returns the lines, the item of each line
-- that has one, the line of the open row, or of the closed folder that holds
-- it, and each icon as { line, first byte, end byte, group }. An item is a
-- row, or a folder line as { section = 'shown' or 'hidden', folder = its
-- path, name = its name on the line, chain = the path of each folder joined
-- on it }.
function M.lines(review)
  local lines, items, open, icons = {}, {}, nil, {}
  local closed = review.closed or {}
  -- A path or a branch may hold a line break.
  local function add(line) table.insert(lines, sides.printable(line)) end
  -- Adds `head`, then the icon `icon` in `group` if there is one, then `tail`.
  local function add_with(head, icon, group, tail)
    head = sides.printable(head)
    if icon then
      table.insert(icons, { #lines + 1, #head, #head + #icon, group })
      head = head .. icon .. ' '
    end
    table.insert(lines, head .. sides.printable(tail))
  end
  local function add_tree(node, depth, section)
    local indent = (' '):rep(2 * depth)
    for _, folder in ipairs(node.folders) do
      local item = { section = section, folder = folder.path, name = folder.name, chain = folder.chain }
      local shut = false
      for _, path in ipairs(folder.chain) do
        if closed[M.folder_key(section, path)] then shut = true end
      end
      local marks
      if shut then
        local sum = {}
        for _, row in ipairs(walk(folder, {})) do
          for kind, n in pairs(row_counts(review, row)) do sum[kind] = (sum[kind] or 0) + n end
        end
        marks = counted(sum)
      end
      add_with(indent .. (shut and '▸ ' or '▾ '), review.icon and (shut and FOLDER_CLOSED or FOLDER_OPEN),
        'AgentReviewFolder', folder.name .. (marks and '  ' .. marks or ''))
      items[#lines] = item
      if shut then
        if section == 'shown' and review.row and vim.startswith(review.row.path, folder.path) then open = #lines end
      else
        add_tree(folder, depth + 1, section)
      end
    end
    for _, row in ipairs(node.files) do
      local _, note = sides.shown(row)
      local marks = counted(row_counts(review, row))
      -- A submodule or a nested repository is a folder on disk.
      local icon, group
      if review.icon and (row.note == 'submodule' or row.note == 'nested repository') then
        icon, group = FOLDER_CLOSED, 'AgentReviewFolder'
      elseif review.icon then
        icon, group = review.icon(row.path)
      end
      add_with(indent .. LETTERS[row.status] .. ' ', icon, group,
        name(row) .. (note and '  ' .. note or '') .. (marks and '  ' .. marks or ''))
      items[#lines] = row
      if review.row and review.row.path == row.path then open = #lines end
    end
  end

  add(title(review))
  add(counted(review.counts and review.counts.all, true) or '')
  add(review.read_only and 'Read-only: ' .. review.read_only or '')
  local shown, hidden = {}, {}
  for _, row in ipairs(review.rows) do table.insert(sides.shown(row) and shown or hidden, row) end
  add_tree(tree(shown), 0, 'shown')
  if #review.rows == 0 then add('No changes') end
  if #hidden > 0 then
    -- Below the rows that are shown, if there are any.
    if #lines > 3 then add('') end
    add('Not shown')
    add_tree(tree(hidden), 0, 'hidden')
  end
  for _, key in ipairs(review.keys) do
    if key.action == 'help' then
      add('')
      add(key.lhs .. ' help')
      break
    end
  end
  return lines, items, open, icons
end

return M
