-- Comments as threads, where they are, and their counts
-- (lua/agent_review/ui/threads.lua).
local eq = MiniTest.expect.equality

local function T_() return require('agent_review.ui.threads') end
local anchor = require('agent_review.anchor')

local T = MiniTest.new_set()

local FILE = { 'local a = 1', 'local b = 2', 'local c = 3', 'local d = 4', 'local e = 5', 'local f = 6' }

-- A comment as store.load gives it, on lines `first` to `last` of `lines`.
local function comment(id, fields, lines, first, last)
  local place = anchor.capture(lines or FILE, first or 3, last or 3)
  return vim.tbl_extend('force', {
    id = id, kind = 'change', side = 'new', path = 'a.lua', body = 'Why?', state = 'sent', batch = 1,
    line = place.line, line_end = place.line_end, anchor = place.anchor, fingerprint = place.fingerprint,
  }, fields or {})
end

local function reply(verdict, fields) return vim.tbl_extend('force', { verdict = verdict, body = 'Done.' }, fields or {}) end

local function states(list)
  return vim.tbl_map(function(thread) return { thread.id, thread.state } end, list)
end

T['build: the state of each thread is that of its newest comment'] = function()
  local comments = {
    comment('C1', { state = 'draft', batch = nil }),
    comment('C2'),
    comment('C3'), comment('C4'), comment('C5'), comment('C6'),
    comment('C7'), comment('C8', { in_reply_to = 'C7', state = 'draft', batch = nil }),
    comment('C9'), comment('C10', { in_reply_to = 'C9', batch = 2 }),
  }
  local replies = {
    C3 = reply('fixed'), C4 = reply('answered'), C5 = reply('refused'), C6 = reply('anchor-lost'),
    C7 = reply('fixed'), C9 = reply('fixed'),
  }
  eq(states(T_().build(comments, replies)), {
    { 'C1', 'draft' }, { 'C2', 'waiting' }, { 'C3', 'fixed' }, { 'C4', 'answered' }, { 'C5', 'refused' },
    { 'C6', 'anchor-lost' }, { 'C7', 'draft' }, { 'C9', 'waiting' },
  })
end

T['build: a thread holds its follow-ups in order, and its newest reply'] = function()
  local comments = { comment('C2', { in_reply_to = 'C1' }), comment('C10', { in_reply_to = 'C1' }), comment('C1') }
  local replies = { C1 = reply('fixed', { at = '1' }), C2 = reply('fixed', { at = '2' }) }
  local list = T_().build(comments, replies)
  eq(#list, 1)
  eq(vim.tbl_map(function(c) return c.id end, list[1].comments), { 'C1', 'C2', 'C10' })
  eq({ list[1].first.id, list[1].reply.at }, { 'C1', '2' })
end

T['build: a reply with a verdict of no known kind counts as refused'] = function()
  eq(states(T_().build({ comment('C1') }, { C1 = reply('maybe') })), { { 'C1', 'refused' } })
end

-- The lines of the new side of the files in `files`, as place reads them.
local function reader(files) return function(path) return files[path] end end

T['place: unchanged, moved, lost'] = function()
  local list = T_().build({ comment('C1'), comment('C2', {}, FILE, 2, 3), comment('C3', {}, FILE, 5, 5) }, {})
  local now = vim.list_extend({ '-- one', '-- two' }, FILE)
  -- C3's line is rewritten, and found no more.
  now[7] = 'local e = 50'
  local places, moves = T_().place(list, reader({ ['a.lua'] = now }))
  eq(places.C1, { side = 'new', path = 'a.lua', line = 5, line_end = 5 })
  eq(places.C2, { side = 'new', path = 'a.lua', line = 4, line_end = 5 })
  eq(places.C3, false)
  eq({ moves.C1.line, moves.C2.line, moves.C2.line_end, moves.C3 }, { 5, 4, 5, nil })
  eq(moves.C1.fingerprint, anchor.fingerprint(now))
end

T['place: a thread that stays has no move'] = function()
  local places, moves = T_().place(T_().build({ comment('C1') }, {}), reader({ ['a.lua'] = FILE }))
  eq({ places.C1, moves }, { { side = 'new', path = 'a.lua', line = 3, line_end = 3 }, {} })
end

T['place: a follow-up moves with its thread'] = function()
  local list = T_().build({ comment('C1'), comment('C2', { in_reply_to = 'C1' }) }, {})
  local now = vim.list_extend({ '-- one' }, FILE)
  local _, moves = T_().place(list, reader({ ['a.lua'] = now }))
  eq({ moves.C1.line, moves.C2.line }, { 4, 4 })
end

T['place: the old side stays, unless a reply says where the code is now'] = function()
  local old = comment('C1', { side = 'old' })
  local places, moves = T_().place(T_().build({ old }, {}), reader({}))
  eq({ places.C1, moves }, { { side = 'old', path = 'a.lua', line = 3, line_end = 3 }, {} })

  local now = { 'x', 'local c = 3', 'y' }
  local location = { path = 'b.lua', line = 2, line_end = 2, fingerprint = anchor.fingerprint(now) }
  places, moves = T_().place(T_().build({ old }, { C1 = reply('fixed', { location = location }) }),
    reader({ ['b.lua'] = now }))
  eq(places.C1, { side = 'new', path = 'b.lua', line = 2, line_end = 2 })
  eq({ moves.C1.side, moves.C1.path }, { 'new', 'b.lua' })
end

T['place: a file with no new side loses its threads'] = function()
  local places = T_().place(T_().build({ comment('C1') }, {}), reader({}))
  eq(places.C1, false)
end

T['counts: by kind, in all and by side and path'] = function()
  local list = T_().build({
    comment('C1', { state = 'draft' }), comment('C2'), comment('C3'), comment('C4', { side = 'old', path = 'o.lua' }),
    comment('C5'),
  }, { C3 = reply('fixed'), C4 = reply('refused') })
  local places = {
    C1 = { side = 'new', path = 'a.lua' }, C2 = { side = 'new', path = 'a.lua' }, C3 = { side = 'new', path = 'b.lua' },
    C4 = { side = 'old', path = 'o.lua' }, C5 = false,
  }
  local counts = T_().counts(list, places)
  eq(counts.all, { draft = 1, waiting = 1, replied = 2, lost = 1 })
  eq(counts.by[T_().key('new', 'a.lua')], { draft = 1, waiting = 1, lost = 1 })
  eq(counts.by[T_().key('new', 'b.lua')], { replied = 1 })
  eq(counts.by[T_().key('old', 'o.lua')], { replied = 1 })
end

return T
