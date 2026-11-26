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
    'M lua/a.lua',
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
    [4] = rows[1], [5] = rows[3], [6] = rows[4], [7] = rows[6], [10] = rows[2], [11] = rows[5], [12] = rows[7],
  })
  eq(open, 5)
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

return T
