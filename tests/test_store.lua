-- The comments of a session (lua/agent_review/store.lua).
local H = dofile('tests/helpers.lua')
local eq = MiniTest.expect.equality

local function S() return require('agent_review.store') end

local T = MiniTest.new_set()

local function path_in(dir) return dir .. '/comments.json' end

local function read_json(dir) return vim.json.decode(H.read(path_in(dir))) end

-- A comment as `add` takes it; `fields` adds or replaces some.
local function new(fields)
  return vim.tbl_extend('force', {
    kind = 'change',
    side = 'new',
    path = 'a/b.lua',
    line = 3,
    line_end = 4,
    anchor = { before = { '1', '2' }, lines = { '3', '4' }, after = {} },
    fingerprint = 'sha256:00',
    body = 'Why?',
  }, fields or {})
end

-- A comment as the file holds it, sent unless `fields` says otherwise.
local function stored(fields)
  return vim.tbl_extend('force', new(), {
    id = 'C1', state = 'sent', batch = 1, in_reply_to = vim.NIL,
    created = '2026-11-24T10:00:00Z', sent = '2026-11-24T10:01:00Z',
  }, fields or {})
end

-- A session folder whose file holds `comments`.
local function dir_with(comments, next_id, version)
  local dir = H.tmpdir()
  H.write(path_in(dir), vim.json.encode({ version = version or 1, next_id = next_id, comments = comments }))
  return dir
end

-- Calls `store[name]` and expects it to refuse with `reason`, the file kept.
local function refused(reason, name, dir, ...)
  local before = vim.uv.fs_lstat(path_in(dir)) and H.read(path_in(dir))
  local ok, err = S()[name](dir, ...)
  eq({ ok, err }, { nil, reason })
  eq(vim.uv.fs_lstat(path_in(dir)) and H.read(path_in(dir)), before)
end

local function ids(dir)
  return vim.tbl_map(function(c) return c.id end, assert(S().load(dir)).comments)
end

T['load: no file is no comments'] = function()
  eq({ S().load(H.tmpdir()) }, { { next_id = 1, comments = {} } })
end

T['load: no file, though batches/ is there, is refused by every action that reads it, and none is made'] = function()
  local dir = H.tmpdir()
  vim.fn.mkdir(dir .. '/batches')
  local reason = path_in(dir) .. ' is missing, though this review sent comments: new ones would take their ids, so no comment is read or written'
  refused(reason, 'load', dir)
  refused(reason, 'add', dir, new())
  refused(reason, 'update', dir, 'C1', { line = 4 })
  refused(reason, 'remove', dir, 'C1')
  refused(reason, 'mark_sent', dir, { 'C1' }, 1)
  refused(reason, 'move', dir, { C1 = { line = 7, line_end = 7 } })
  refused(reason, 'unsend', dir, { 'C1' })
  eq(H.ls(dir), { 'batches' })
end

T['load: no file, and batches/ cannot be looked at: refused with the reason'] = function()
  local dir = H.tmpdir()
  local lstat = vim.uv.fs_lstat
  MiniTest.finally(function() vim.uv.fs_lstat = lstat end)
  vim.uv.fs_lstat = function(path)
    if path == dir .. '/batches' then return nil, 'EACCES: permission denied', 'EACCES' end
    return lstat(path)
  end
  refused('EACCES: permission denied', 'load', dir)
  refused('EACCES: permission denied', 'add', dir, new())
end

T['add: gives the next id, the state and the time'] = function()
  local dir = H.tmpdir()
  local comment = new()
  local before = os.time()
  eq({ S().add(dir, comment) }, { 'C1' })
  eq(comment, new()) -- the caller's own table is left alone
  eq({ S().add(dir, new({ kind = 'question', side = 'old', body = 'And?' })) }, { 'C2' })
  local data = read_json(dir)
  eq({ data.version, data.next_id, #data.comments }, { 1, 3, 2 })
  for _, c in ipairs(data.comments) do
    local allowed = {}
    for at = before, os.time() do allowed[os.date('!%Y-%m-%dT%H:%M:%SZ', at)] = true end
    eq({ c.created, allowed[c.created] }, { c.created, true })
    c.created = nil
  end
  local null = { state = 'draft', batch = vim.NIL, in_reply_to = vim.NIL, sent = vim.NIL }
  eq(data.comments, {
    vim.tbl_extend('force', new({ id = 'C1' }), null),
    vim.tbl_extend('force', new({ id = 'C2', kind = 'question', side = 'old', body = 'And?' }), null),
  })
end

T['add: an id is never used twice'] = function()
  local dir = H.tmpdir()
  for n = 1, 3 do eq(S().add(dir, new()), 'C' .. n) end
  eq({ S().remove(dir, 'C3') }, { true })
  eq({ S().remove(dir, 'C1') }, { true })
  eq(S().add(dir, new()), 'C4')
  eq(ids(dir), { 'C2', 'C4' })
  for _, id in ipairs({ 'C2', 'C4' }) do S().remove(dir, id) end
  eq({ ids(dir), read_json(dir).next_id }, { {}, 5 })
  eq(S().add(dir, new()), 'C5')
end

T['add: an empty or too long text is refused'] = function()
  local dir = H.tmpdir()
  for _, body in ipairs({ '', ' \t\n' }) do refused('the comment is empty', 'add', dir, new({ body = body })) end
  for _, body in ipairs({ ('x'):rep(8001), ('é'):rep(8001) }) do
    refused('the comment is over 8,000 characters', 'add', dir, new({ body = body }))
  end
  for n, body in ipairs({ ('x'):rep(8000), ('é'):rep(8000), 'a\0b' }) do
    eq(S().add(dir, new({ body = body })), 'C' .. n)
    eq(S().load(dir).comments[n].body == body, true)
  end
end

T['add: a follow-up belongs to a sent comment that starts a thread'] = function()
  local dir = dir_with({
    stored({ id = 'C1' }),
    stored({ id = 'C2', state = 'draft', batch = vim.NIL, sent = vim.NIL }),
    stored({ id = 'C3', in_reply_to = 'C1' }),
  }, 4)
  refused('C2 is a draft', 'add', dir, new({ in_reply_to = 'C2' }))
  refused('C3 does not start a thread', 'add', dir, new({ in_reply_to = 'C3' }))
  for _, id in ipairs({ 'C9', 'C4', '', 3, {} }) do
    refused('no comment ' .. tostring(id), 'add', dir, new({ in_reply_to = id }))
  end
  eq(S().add(dir, new({ in_reply_to = 'C1' })), 'C4')
  eq(read_json(dir).comments[4].in_reply_to, 'C1')
end

-- What is wrong with a comment, by the field that has it.
local WRONG = {
  kind = { 'x', '', 1, vim.NIL },
  side = { 'left', 1, vim.NIL },
  path = { '', 1, {}, vim.NIL },
  line = { 0, -1, 1.5, 5, '3', vim.NIL, 2 ^ 31 },
  line_end = { 2, 4.5, '4', vim.NIL, 2 ^ 31 },
  anchor = {
    'x', {}, vim.NIL,
    { before = {}, lines = { '3' } },
    { before = {}, lines = { '3' }, after = 'x' },
    { before = { 1 }, lines = { '3' }, after = {} },
    { before = {}, lines = { vim.NIL }, after = {} },
    { before = {}, lines = { a = '3' }, after = {} },
  },
}

T['add and update: what could not be read back is refused'] = function()
  local dir = H.tmpdir()
  S().add(dir, new())
  for field, values in pairs(WRONG) do
    for _, value in ipairs(values) do
      for name, ok_err in pairs({
        add = { S().add(dir, new({ [field] = value })) },
        update = { S().update(dir, 'C1', { [field] = value }) },
      }) do
        eq({ field, value, name, ok_err[1] == nil, type(ok_err[2]) }, { field, value, name, true, 'string' })
      end
    end
  end
  refused('the comment has no valid side', 'add', dir, new({ side = 'left' }))
  -- Infinity has no form in JSON.
  for _, n in ipairs({ math.huge, 0 / 0 }) do
    eq({ S().update(dir, 'C1', { line_end = n }) }, { nil, 'the lines of the comment are not 1 <= line <= line_end' })
  end
  eq(ids(dir), { 'C1' })
  eq(S().load(dir).comments[1].line_end, 4)
end

T['add: a missing field, and one of its own, are refused'] = function()
  local dir = H.tmpdir()
  for _, field in ipairs({ 'kind', 'side', 'path', 'line', 'line_end', 'anchor', 'body' }) do
    local comment = new()
    comment[field] = nil
    local ok, err = S().add(dir, comment)
    eq({ field, ok, type(err) }, { field, nil, 'string' })
  end
  for _, field in ipairs({ 'id', 'state', 'batch', 'created', 'sent', 'lines', 'anchored_at' }) do
    refused('a comment cannot be given ' .. field, 'add', dir, new({ [field] = 'C9' }))
  end
  eq(vim.uv.fs_lstat(path_in(dir)) == nil, true)
end

T['update: a draft changes'] = function()
  local dir = H.tmpdir()
  S().add(dir, new())
  S().add(dir, new())
  local change = {
    body = 'Because.', kind = 'question', path = 'c.lua', side = 'old', line = 9, line_end = 9,
    anchor = { before = {}, lines = { '9' }, after = { 'x' } }, fingerprint = 'sha256:11',
  }
  eq({ S().update(dir, 'C2', change) }, { true })
  local comments = S().load(dir).comments
  comments[1].created, comments[2].created = nil, nil
  eq(comments, { new({ id = 'C1', state = 'draft' }), vim.tbl_extend('force', change, { id = 'C2', state = 'draft' }) })
  for _, body in ipairs({ '', ' ', ('x'):rep(8001) }) do
    local ok = S().update(dir, 'C1', { body = body })
    eq(ok, nil)
  end
  for _, field in ipairs({ 'id', 'state', 'batch', 'in_reply_to', 'created', 'sent', 'lines', 'anchored_at' }) do
    refused('a comment cannot be given ' .. field, 'update', dir, 'C1', { [field] = 'C9' })
  end
  refused('no comment C9', 'update', dir, 'C9', { body = 'x' })
end

T['update: of a sent comment only the place changes'] = function()
  local dir = dir_with({ stored() }, 2)
  refused('C1 was sent already', 'update', dir, 'C1', { body = 'x' })
  refused('C1 was sent already', 'update', dir, 'C1', { kind = 'question' })
  refused('C1 was sent already', 'update', dir, 'C1', { line = 4, body = 'x' })
  local place = {
    path = 'c.lua', side = 'old', line = 9, line_end = 10, fingerprint = 'sha256:11',
    anchor = { before = {}, lines = { '9', '10' }, after = {} },
  }
  eq({ S().update(dir, 'C1', place) }, { true })
  eq(read_json(dir).comments, { stored(place) })
  -- Its text is as it was sent, whatever the limits are now.
  dir = dir_with({ stored({ body = ('x'):rep(8001) }) }, 2)
  eq({ S().update(dir, 'C1', place) }, { true })
end

T['move: the places of many comments, sent and draft, in one write'] = function()
  local dir = dir_with({ stored(), stored({ id = 'C2', state = 'draft', batch = vim.NIL, sent = vim.NIL }), stored({ id = 'C3' }) }, 4)
  local place = {
    path = 'c.lua', side = 'new', line = 9, line_end = 10, fingerprint = 'sha256:11',
    anchor = { before = {}, lines = { '9', '10' }, after = {}, block = 4, alone = 2 },
  }
  eq({ S().move(dir, { C1 = place, C2 = { line = 7, line_end = 7 } }) }, { true })
  eq(read_json(dir).comments, {
    stored(place), stored({ id = 'C2', state = 'draft', batch = vim.NIL, sent = vim.NIL, line = 7, line_end = 7 }),
    stored({ id = 'C3' }),
  })
  eq({ S().move(dir, {}) }, { true })
end

T['move: all or none'] = function()
  local dir = dir_with({ stored(), stored({ id = 'C2' }) }, 3)
  refused('no comment C9', 'move', dir, { C1 = { line = 7, line_end = 7 }, C9 = { line = 1, line_end = 1 } })
  for _, field in ipairs({ 'body', 'kind', 'state', 'id', 'batch', 'in_reply_to' }) do
    refused('a comment cannot be moved by ' .. field, 'move', dir, { C1 = { line = 7, line_end = 7 }, C2 = { [field] = 'x' } })
  end
  refused('the lines of the comment are not 1 <= line <= line_end', 'move', dir,
    { C1 = { line = 7, line_end = 7 }, C2 = { line = 5, line_end = 4 } })
end

T['remove: drafts only'] = function()
  local dir = dir_with({ stored() }, 2)
  refused('C1 was sent already', 'remove', dir, 'C1')
  refused('no comment C2', 'remove', dir, 'C2')
  S().add(dir, new())
  eq({ S().remove(dir, 'C2') }, { true })
  eq(ids(dir), { 'C1' })
end

T['mark_sent: all the drafts given, or none'] = function()
  local dir = H.tmpdir()
  for _ = 1, 4 do S().add(dir, new()) end
  local before = os.time()
  eq({ S().mark_sent(dir, { 'C1', 'C3' }, 2) }, { true })
  local data = read_json(dir)
  local allowed = {}
  for at = before, os.time() do allowed[os.date('!%Y-%m-%dT%H:%M:%SZ', at)] = true end
  local found = {}
  for n, c in ipairs(data.comments) do
    local sent = c.state == 'sent'
    found[n] = { c.id, c.state, c.batch, sent and allowed[c.sent] or c.sent }
  end
  eq(found, {
    { 'C1', 'sent', 2, true }, { 'C2', 'draft', vim.NIL, vim.NIL },
    { 'C3', 'sent', 2, true }, { 'C4', 'draft', vim.NIL, vim.NIL },
  })
  refused('C3 was sent already', 'mark_sent', dir, { 'C2', 'C3' }, 3)
  refused('no comment C9', 'mark_sent', dir, { 'C2', 'C9' }, 3)
  for _, n in ipairs({ 0, 1.5, -1, 2 ^ 31, 'x' }) do
    refused('not a batch number: ' .. tostring(n), 'mark_sent', dir, { 'C2' }, n)
  end
end

T['unsend: all the sent comments given go back to draft, or none'] = function()
  local dir = H.tmpdir()
  for _ = 1, 3 do S().add(dir, new()) end
  assert(S().mark_sent(dir, { 'C1', 'C2', 'C3' }, 2))
  eq({ S().unsend(dir, { 'C1', 'C3' }) }, { true })
  local found = {}
  for n, c in ipairs(read_json(dir).comments) do found[n] = { c.id, c.state, c.batch, c.sent } end
  eq({ found[1], found[3], found[2][2] }, { { 'C1', 'draft', vim.NIL, vim.NIL }, { 'C3', 'draft', vim.NIL, vim.NIL }, 'sent' })
  refused('C1 is a draft', 'unsend', dir, { 'C2', 'C1' })
  refused('no comment C9', 'unsend', dir, { 'C2', 'C9' })
  eq(read_json(dir).comments[2].state, 'sent')
end

T['null stays null, and an empty list stays a list'] = function()
  local dir = H.tmpdir()
  S().add(dir, new({ anchor = { before = {}, lines = {}, after = {} } }))
  S().add(dir, new())
  S().update(dir, 'C2', { body = 'x' })
  local text = H.read(path_in(dir))
  for _, part in ipairs({ '"batch":null', '"in_reply_to":null', '"sent":null' }) do
    eq({ part, select(2, text:gsub(vim.pesc(part), '')) }, { part, 2 })
  end
  for _, part in ipairs({ '"before":[]', '"lines":[]', '"after":[]' }) do
    eq({ part, text:find(part, 1, true) ~= nil }, { part, true })
  end
  for _, id in ipairs({ 'C1', 'C2' }) do S().remove(dir, id) end
  eq(H.read(path_in(dir)):find('"comments":[]', 1, true) ~= nil, true)
end

T['load: a damaged file is an error that names it'] = function()
  local cases = {
    { {}, nil }, { {}, 0 }, { {}, 1.5 }, { {}, '2' }, { {}, 2 ^ 31 + 1 },
    { { stored() }, 1 }, { { stored({ id = 'C10' }) }, 10 },
    { { stored(), stored() }, 2 },
    { 'x', 1 }, { 5, 1 }, { { a = stored() }, 2 }, { vim.NIL, 1 },
    { { vim.NIL }, 1 }, { { 'x' }, 1 }, { { {} }, 1 }, { { stored(), vim.NIL }, 2 },
    { { stored({ state = 'x' }) }, 2 }, { { stored({ state = vim.NIL }) }, 2 },
    { { stored({ body = 1 }) }, 2 }, { { stored({ body = vim.NIL }) }, 2 },
  }
  for _, id in ipairs({ 'C', 'C0', 'C01', 'c1', 'C1x', 'C-1', '../C1', 'C1\n', '', 1, vim.NIL, 'C2147483648' }) do
    table.insert(cases, { { stored({ id = id }) }, 2 ^ 31 - 1 })
  end
  for field, values in pairs(WRONG) do
    for _, value in ipairs(values) do table.insert(cases, { { stored({ [field] = value }) }, 2 }) end
  end
  for _, case in ipairs(cases) do
    local dir = dir_with(case[1], case[2])
    local data, err = S().load(dir)
    eq({ case, data, vim.startswith(err or '', path_in(dir) .. ' is damaged: ') }, { case, nil, true })
  end
end

T['load: the damage names the comment'] = function()
  local dir = dir_with({ stored(), stored({ id = 'C2', side = 'left' }) }, 3)
  eq({ S().load(dir) }, { nil, path_in(dir) .. ' is damaged: the comment has no valid side (comment 2)' })
end

T['load: an id the next ones would reach is damage'] = function()
  local dir = dir_with({ stored({ id = 'C20' }) }, 10)
  eq({ S().load(dir) }, { nil, path_in(dir) .. ' is damaged: the next id, 10, is not above C20' })
end

T['ids are compared as numbers: C9 comes before C10'] = function()
  local dir = dir_with({ stored({ id = 'C2' }) }, 9)
  eq({ S().add(dir, new()), S().add(dir, new()) }, { 'C9', 'C10' })
  eq({ ids(dir), S().load(dir).next_id }, { { 'C2', 'C9', 'C10' }, 11 })
end

T['the last id there is cannot make the file unreadable'] = function()
  local dir = dir_with({}, 2 ^ 31 - 1)
  refused('no next id', 'add', dir, new())
  eq(S().load(dir).next_id, 2 ^ 31 - 1)
end

T['load: a damaged or newer file is refused by every action, and stays'] = function()
  for _, dir in ipairs({ dir_with({ stored(), vim.NIL }, 2), dir_with({ stored() }, 2, 2) }) do
    local _, reason = S().load(dir)
    refused(reason, 'load', dir)
    refused(reason, 'add', dir, new())
    refused(reason, 'update', dir, 'C1', { line = 4 })
    refused(reason, 'remove', dir, 'C1')
    refused(reason, 'mark_sent', dir, { 'C1' }, 1)
  end
  local dir = dir_with({ stored() }, 2, 2)
  local _, err = S().load(dir)
  eq(err:find('update the copy of agent-review in ' .. H.root, 1, true) ~= nil, true)
end

T['a write that fails leaves the file as it was'] = function()
  local dir = dir_with({ stored(), stored({ id = 'C2', state = 'draft' }) }, 3)
  local rename = vim.uv.fs_rename
  MiniTest.finally(function() vim.uv.fs_rename = rename end)
  vim.uv.fs_rename = function() return nil, 'EIO: i/o error', 'EIO' end
  refused('EIO: i/o error', 'add', dir, new())
  refused('EIO: i/o error', 'update', dir, 'C1', { line = 4 })
  refused('EIO: i/o error', 'remove', dir, 'C2')
  refused('EIO: i/o error', 'mark_sent', dir, { 'C2' }, 2)
  eq(H.ls(dir), { 'comments.json' })
end

T['a field of a newer kind is kept'] = function()
  local dir = H.tmpdir()
  H.write(path_in(dir), vim.json.encode({
    version = 1, next_id = 2, comments = { stored({ colour = 'red' }) }, shape = { 'round' },
  }))
  eq({ S().update(dir, 'C1', { line = 4 }) }, { true })
  eq(read_json(dir), {
    version = 1, next_id = 2, comments = { stored({ colour = 'red', line = 4 }) }, shape = { 'round' },
  })
end

T['load leaves out a batch, a time and a thread that cannot be right, and keeps the comment'] = function()
  local S, dir = require('agent_review.store'), H.tmpdir()
  local function with(fields)
    return vim.tbl_extend('force', { kind = 'change', side = 'new', state = 'sent', path = 'a.lua', body = 'x',
      line = 1, line_end = 1, anchor = { before = {}, lines = { 'x' }, after = {} } }, fields)
  end
  H.write(dir .. '/comments.json', vim.json.encode({ version = 1, next_id = 9, comments = {
    with({ id = 'C1', batch = 1, sent = '2026-12-21T00:00:00Z' }), with({ id = 'C2', batch = 'x', sent = 5 }),
    with({ id = 'C3', batch = 1.5, in_reply_to = 'C1' }), with({ id = 'C4', in_reply_to = 'C7' }),
    with({ id = 'C5', in_reply_to = 'C5' }), with({ id = 'C6', in_reply_to = 5 }), with({ id = 'C8', in_reply_to = 'C3' }),
  } }))
  eq(vim.tbl_map(function(c) return { c.id, c.batch or '-', c.sent or '-', c.in_reply_to or '-' } end, assert(S.load(dir)).comments), {
    { 'C1', 1, '2026-12-21T00:00:00Z', '-' }, { 'C2', '-', '-', '-' }, { 'C3', '-', '-', 'C1' }, { 'C4', '-', '-', '-' },
    { 'C5', '-', '-', '-' }, { 'C6', '-', '-', '-' }, { 'C8', '-', '-', '-' },
  })
end

return T
