-- The lines of the file panel (lua/agent_review/ui/panel.lua).
local eq = MiniTest.expect.equality

local function P() return require('agent_review.ui.panel') end

local T = MiniTest.new_set()

local function row(status, path, fields)
  return vim.tbl_extend('force', { status = status, path = path, binary = false }, fields or {})
end

-- A review of `rows`, with what else `fields` hold.
local function review(rows, fields)
  return vim.tbl_extend('force', {
    session = { mode = 'worktree' }, rows = rows, keys = { { action = 'close', lhs = 'q' }, { action = 'help', lhs = '?' } },
  }, fields or {})
end

T['the rows, with a rename and those that are not shown'] = function()
  local rows = {
    row('modified', 'lua/a.lua'), row('modified', 'logo.png', { binary = true }), row('added', 'b.lua'),
    row('deleted', 'c.lua'), row('modified', 'sub', { note = 'submodule' }),
    row('renamed', 'new.lua', { old_path = 'old.lua' }),
    row('renamed', 'new.png', { old_path = 'old.png', binary = true }),
  }
  local lines, items, open = P().lines(review(rows, { row = rows[3] }))
  eq(lines, {
    'Working tree · 7 files',
    '',
    '',
    '▾ lua/',
    '  M a.lua',
    'A b.lua',
    'D c.lua',
    'R old.lua → new.lua',
    '',
    'Not shown',
    'M logo.png  binary',
    'M sub  submodule',
    'R old.png → new.png  binary',
    '',
    '? help',
  })
  eq(items, {
    [4] = { section = 'shown', folder = 'lua/', name = 'lua/', chain = { 'lua/' } }, [5] = rows[1], [6] = rows[3], [7] = rows[4], [8] = rows[6],
    [11] = rows[2], [12] = rows[5], [13] = rows[7],
  })
  eq(open, 6)
end

T['the open row is found in a list made again'] = function()
  local _, _, open = P().lines(review({ row('added', 'a'), row('modified', 'b') }, { row = row('added', 'b') }))
  eq(open, 5)
  _, _, open = P().lines(review({ row('added', 'a') }, { row = row('added', 'gone') }))
  eq(open, nil)
end

T['one file'] = function()
  eq(P().lines(review({ row('added', 'a') })), { 'Working tree · 1 file', '', '', 'A a', '', '? help' })
end

T['only files that are not shown'] = function()
  eq(P().lines(review({ row('added', 'a', { binary = true }) })),
    { 'Working tree · 1 file', '', '', 'Not shown', 'A a  binary', '', '? help' })
end

T['no files'] = function()
  local lines, items, open = P().lines(review({}))
  eq({ lines, items, open }, { { 'Working tree · 0 files', '', '', 'No changes', '', '? help' }, {}, nil })
end

T['the modes'] = function()
  local function first(session) return P().lines(review({}, { session = session }))[1] end
  eq(first({ mode = 'staged' }), 'Staged · 0 files')
  eq(first({ mode = 'branch', base_ref = 'main', base_commit = ('a'):rep(40) }), 'Branch vs main · 0 files')
  eq(first({ mode = 'branch', base_commit = ('a'):rep(40) }), 'Branch vs aaaaaaa · 0 files')
  eq(first({ mode = 'branch' }), 'Branch vs nothing · 0 files')
end

T['a read-only review says why'] = function()
  eq(P().lines(review({ row('added', 'a') }, { read_only = 'finished' }))[3], 'Read-only: finished')
end

T['each line is one line, whatever a name holds'] = function()
  local lines, items = P().lines(review(
    { row('renamed', 'n\new', { old_path = 'o\tld' }), row('modified', 'x\r', { binary = true, note = 'no\nte' }) },
    { session = { mode = 'branch', base_ref = 'ma\nin' }, read_only = 'a\nb' }
  ))
  eq(lines, {
    'Branch vs ma^Jin · 2 files', '', 'Read-only: a^Jb', 'R o^Ild → n^Jew', '', 'Not shown', 'M x^M  no^Jte', '', '? help',
  })
  local found = vim.tbl_keys(items)
  table.sort(found)
  eq(found, { 4, 7 })
end

T['threads are counted for the review and for each row'] = function()
  local threads = require('agent_review.ui.threads')
  local rows = {
    row('modified', 'a.lua'), row('renamed', 'new.lua', { old_path = 'old.lua' }), row('added', 'b.lua'),
    row('modified', 'logo.png', { binary = true }),
  }
  local counts = {
    all = { draft = 2, waiting = 1, replied = 3, lost = 1 },
    by = {
      [threads.key('new', 'a.lua')] = { draft = 1, waiting = 1 },
      [threads.key('old', 'a.lua')] = { draft = 1, lost = 1 },
      [threads.key('old', 'old.lua')] = { replied = 2 },
      [threads.key('new', 'new.lua')] = { replied = 1 },
      -- Not on a row: the file has no changes any more.
      [threads.key('new', 'gone.lua')] = { lost = 1 },
    },
  }
  eq(P().lines(review(rows, { counts = counts, read_only = 'finished' })), {
    'Working tree · 4 files',
    '2 drafts · 1 waiting · 3 replied · 1 lost',
    'Read-only: finished',
    'M a.lua  ✎2 ↑1 !1',
    'R old.lua → new.lua  ✓3',
    'A b.lua',
    '',
    'Not shown',
    'M logo.png  binary',
    '',
    '? help',
  })
  eq(P().lines(review({}, { counts = { all = { draft = 1, waiting = 0 }, by = {} } }))[2], '1 draft')
  eq(P().lines(review({}, { counts = { all = {}, by = {} } }))[2], '')
end

T['a thread on the old side of a renamed file is not counted on a file added at its old path'] = function()
  local threads = require('agent_review.ui.threads')
  local rows = { row('renamed', 'b.lua', { old_path = 'a.lua' }), row('added', 'a.lua') }
  local counts = { all = { draft = 1 }, by = { [threads.key('old', 'a.lua')] = { draft = 1 } } }
  eq(vim.list_slice(P().lines(review(rows, { counts = counts })), 4, 5), { 'R a.lua → b.lua  ✎1', 'A a.lua' })
end

T['the foot shows the key of help as it is mapped'] = function()
  local help = { { action = 'help', lhs = 'g?' }, { action = 'help', lhs = '<F1>' } }
  local lines = P().lines(review({}, { keys = help }))
  eq(lines[#lines], 'g? help')
  -- Not as it is set by now.
  require('agent_review.config').setup({ keys = { panel = { help = 'X' } } })
  MiniTest.finally(function() require('agent_review.config').setup() end)
  lines = P().lines(review({}, { keys = help }))
  eq(lines[#lines], 'g? help')
  for _, keys in ipairs({ {}, { { action = 'close', lhs = 'q' } } }) do
    lines = P().lines(review({}, { keys = keys }))
    eq(lines[#lines], 'No changes')
  end
end

-- The lines of the files, without the three lines above them and the foot.
local function body(rows, fields)
  local lines, items, open = P().lines(review(rows, fields))
  return vim.list_slice(lines, 4, #lines - 2), items, open
end

T['files in folders, a chain of single folders on one line'] = function()
  local rows = {
    row('modified', 'README.md'), row('modified', 'lua/agent_review/config.lua'),
    row('modified', 'lua/agent_review/ui/layout.lua'),
  }
  local lines, items = body(rows)
  eq(lines, { '▾ lua/agent_review/', '  ▾ ui/', '    M layout.lua', '  M config.lua', 'M README.md' })
  eq(items, {
    [4] = { section = 'shown', folder = 'lua/agent_review/', name = 'lua/agent_review/', chain = { 'lua/', 'lua/agent_review/' } }, [5] = { section = 'shown', folder = 'lua/agent_review/ui/', name = 'ui/', chain = { 'lua/agent_review/ui/' } },
    [6] = rows[3], [7] = rows[2], [8] = rows[1],
  })
end

T['a folder that also holds a file is not joined with the one below it'] = function()
  eq(body({ row('added', 'a/b/c/x.lua'), row('added', 'a/y.lua') }), { '▾ a/', '  ▾ b/c/', '    A x.lua', '  A y.lua' })
end

T['folders come before files in each folder, and order gives the files as drawn'] = function()
  local rows = {
    row('modified', 'a.lua'), row('modified', 'b/c.lua'), row('modified', 'd.lua', { binary = true }),
    row('modified', 'e.lua'), row('modified', 'f/g.lua'),
  }
  eq(body(rows), { '▾ b/', '  M c.lua', '▾ f/', '  M g.lua', 'M a.lua', 'M e.lua', '', 'Not shown', 'M d.lua  binary' })
  eq(vim.tbl_map(function(r) return r.path end, P().order(rows)), { 'b/c.lua', 'f/g.lua', 'a.lua', 'e.lua' })
end

T['a closed folder hides its files, counts their threads, and holds the open file\'s line'] = function()
  local threads = require('agent_review.ui.threads')
  local rows = { row('modified', 'a/x.lua'), row('modified', 'a/y/z.lua'), row('modified', 'b.lua') }
  local counts = { all = {}, by = {
    [threads.key('new', 'a/x.lua')] = { draft = 1 }, [threads.key('old', 'a/y/z.lua')] = { waiting = 2 },
  } }
  local lines, items, open = body(rows, { counts = counts, closed = { [P().folder_key('shown', 'a/')] = true }, row = rows[2] })
  eq(lines, { '▸ a/  ✎1 ↑2', 'M b.lua' })
  eq({ items[4], items[5], open }, { { section = 'shown', folder = 'a/', name = 'a/', chain = { 'a/' } }, rows[3], 4 })
  lines = body(rows, { counts = counts, closed = { [P().folder_key('shown', 'a/y/')] = true }, row = rows[3] })
  eq(lines, { '▾ a/', '  ▸ y/  ↑2', '  M x.lua  ✎1', 'M b.lua' })
end

T['a line of joined folders is closed when any folder on it is'] = function()
  local rows = { row('added', 'a/b/c/x.lua') }
  for _, path in ipairs({ 'a/', 'a/b/', 'a/b/c/' }) do
    eq({ path, (body(rows, { closed = { [P().folder_key('shown', path)] = true } })) }, { path, { '▸ a/b/c/' } })
  end
  eq(body(rows, { closed = { [P().folder_key('hidden', 'a/b/c/')] = true } }), { '▾ a/b/c/', '  A x.lua' })
end

T['a rename stands under its new folder, with its old path in full from another folder'] = function()
  eq(body({
    row('renamed', 'lib/new.lua', { old_path = 'lib/old.lua' }), row('renamed', 'src/b.lua', { old_path = 'lib/a.lua' }),
  }), { '▾ lib/', '  R old.lua → new.lua', '▾ src/', '  R lib/a.lua → b.lua' })
end

T['the files that are not shown are a tree of their own'] = function()
  local rows = { row('added', 'img/a.lua'), row('added', 'img/logo.png', { binary = true }) }
  local lines, items = body(rows, { closed = { [P().folder_key('shown', 'img/')] = true } })
  eq(lines, { '▸ img/', '', 'Not shown', '▾ img/', '  A logo.png  binary' })
  eq({ items[4], items[7], items[8] }, { { section = 'shown', folder = 'img/', name = 'img/', chain = { 'img/' } }, { section = 'hidden', folder = 'img/', name = 'img/', chain = { 'img/' } }, rows[2] })
end

T['a file and a folder of one name are both kept'] = function()
  eq(body({ row('deleted', 'a'), row('added', 'a/b.lua') }), { '▾ a/', '  A b.lua', 'D a' })
end

T['a folder is one line, whatever its name holds'] = function()
  eq(body({ row('added', 'a\nb/x.lua') }), { '▾ a^Jb/', '  A x.lua' })
end

local OPEN, CLOSED = '\239\129\188', '\239\129\187'

T['with icons, files have theirs after the letter and folders an open or closed one'] = function()
  local asked = {}
  local function icon(path) table.insert(asked, path) return 'I', 'DevIconTest' end
  local rows = {
    row('modified', 'img/logo.png', { binary = true }), row('modified', 'lua/a.lua'),
    row('renamed', 'lua/new.lua', { old_path = 'lua/old.lua' }), row('added', 'nest', { note = 'nested repository' }),
    row('modified', 'sub', { note = 'submodule' }),
  }
  local lines, items, open, icons = P().lines(review(rows, { icon = icon }))
  eq(vim.list_slice(lines, 4, #lines - 2), {
    '▾ ' .. OPEN .. ' lua/', '  M I a.lua', '  R I old.lua → new.lua', '', 'Not shown',
    '▾ ' .. OPEN .. ' img/', '  M I logo.png  binary', 'A ' .. CLOSED .. ' nest  nested repository',
    'M ' .. CLOSED .. ' sub  submodule',
  })
  eq(asked, { 'lua/a.lua', 'lua/new.lua', 'img/logo.png' })
  eq(icons, {
    { 4, 4, 7, 'AgentReviewFolder' }, { 5, 4, 5, 'DevIconTest' }, { 6, 4, 5, 'DevIconTest' },
    { 9, 4, 7, 'AgentReviewFolder' }, { 10, 4, 5, 'DevIconTest' }, { 11, 2, 5, 'AgentReviewFolder' },
    { 12, 2, 5, 'AgentReviewFolder' },
  })
  eq({ items[5], open }, { rows[2], nil })
  -- A closed folder has the closed icon; a file with no icon has none.
  lines = P().lines(review(rows, {
    icon = function(path) if path ~= 'lua/a.lua' then return 'I' end end, closed = { [P().folder_key('hidden', 'img/')] = true },
  }))
  eq(vim.list_slice(lines, 4, #lines - 2), {
    '▾ ' .. OPEN .. ' lua/', '  M a.lua', '  R I old.lua → new.lua', '', 'Not shown',
    '▸ ' .. CLOSED .. ' img/', 'A ' .. CLOSED .. ' nest  nested repository', 'M ' .. CLOSED .. ' sub  submodule',
  })
end

T['without icons, the lines are as before and there are none to colour'] = function()
  local rows = { row('modified', 'lua/a.lua'), row('modified', 'sub', { note = 'submodule' }) }
  local lines, _, _, icons = P().lines(review(rows))
  eq({ vim.list_slice(lines, 4, #lines - 2), icons }, { { '▾ lua/', '  M a.lua', '', 'Not shown', 'M sub  submodule' }, {} })
end

return T
