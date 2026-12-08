-- What Send and Finish write (lua/agent_review/send.lua). A Send is cut short
-- by replacing, for one case, the function of the write it is to fail at.
local H = dofile('tests/helpers.lua')
local eq = MiniTest.expect.equality

local function S() return require('agent_review.send') end
local function store() return require('agent_review.store') end
local function events() return require('agent_review.events') end
local function batch() return require('agent_review.batch') end
local function session_mod() return require('agent_review.session') end

local T = MiniTest.new_set()

local SESSION = {
  version = 1, id = '20261126-101530', repo = '/home/me/project', mode = 'worktree',
  base_commit = ('1a2b3c4d'):rep(5), head_commit = ('1a2b3c4d'):rep(5), files = {},
}

-- Adds a draft to the session in `dir`; returns its id.
local function draft(dir, fields)
  return assert(store().add(dir, vim.tbl_extend('force', {
    kind = 'change', side = 'new', path = 'a.lua', line = 3, line_end = 3,
    anchor = { before = {}, lines = { 'x' }, after = {} }, body = 'Why?',
  }, fields or {})))
end

-- A session folder, with its session.json, holding `count` drafts.
local function with_drafts(count)
  local dir = H.tmpdir()
  H.write(dir .. '/session.json', vim.json.encode(SESSION))
  for _ = 1, count do draft(dir) end
  return dir
end

local function send(dir, check) return S().send(dir, SESSION, check) end

local function finish(dir, what, check, final) return S().finish(dir, SESSION, what, check, final) end

-- The comments of the session in `dir` by id: their state and batch.
local function states(dir)
  local out = {}
  for _, c in ipairs(store().load(dir).comments) do out[c.id] = { c.state, c.batch } end
  return out
end

-- The events of the session in `dir`, as type and number.
local function log(dir)
  local list = assert(events().read(dir))
  return vim.tbl_map(function(e) return e.type .. (e.n and ' ' .. e.n or '') end, list)
end

-- The ids in batches/<n>.json of the session in `dir`.
local function ids_in(dir, n)
  local data = vim.json.decode(H.read(('%s/batches/%d.json'):format(dir, n)))
  return vim.tbl_map(function(c) return c.id end, data.comments)
end

local function exists(path) return vim.uv.fs_stat(path) ~= nil end

-- Replaces `name` of the module `module` for this case with `fn`, which gets
-- the real one as its first argument.
local function replace(module, name, fn)
  local real = module[name]
  MiniTest.finally(function() module[name] = real end)
  module[name] = function(...) return fn(real, ...) end
end

local function fail(message) return function() return nil, message end end

T['send'] = MiniTest.new_set()

T['send']['writes the batch files, the marks and the event; the next is batch 2'] = function()
  local dir = with_drafts(3)
  eq(send(dir), { n = 1, ids = { 'C1', 'C2', 'C3' } })
  eq(ids_in(dir, 1), { 'C1', 'C2', 'C3' })
  eq(exists(dir .. '/batches/1.md'), true)
  eq(states(dir), { C1 = { 'sent', 1 }, C2 = { 'sent', 1 }, C3 = { 'sent', 1 } })
  eq(log(dir), { 'batch 1' })
  draft(dir)
  eq(send(dir), { n = 2, ids = { 'C4' } })
  eq(log(dir), { 'batch 1', 'batch 2' })
  eq(states(dir).C4, { 'sent', 2 })
end

T['send']['comments.json lost after a reply: a new comment is refused, so no id is used again'] = function()
  local dir = with_drafts(1)
  eq(send(dir), { n = 1, ids = { 'C1' } })
  assert(require('agent_review.reply').write(dir, { comment = 'C1', verdict = 'fixed', body = 'Done.', files = {} }))
  vim.uv.fs_unlink(dir .. '/comments.json')
  local ok, err = store().add(dir, {
    kind = 'question', side = 'new', path = 'a.lua', line = 3, line_end = 3,
    anchor = { before = {}, lines = { 'x' }, after = {} }, body = 'And this?',
  })
  eq({ ok, err }, { nil, dir .. '/comments.json is missing, though this review sent comments: new ones would take their ids, so no comment is read or written' })
  eq({ send(dir) }, { nil, err })
  eq({ exists(dir .. '/comments.json'), batch().pending(dir) }, { false, {} })
  eq(H.ls(dir .. '/batches'), { '1.json', '1.md' })
end

T['send']['no drafts: refused, nothing written'] = function()
  local dir = with_drafts(0)
  eq({ send(dir) }, { nil, 'no drafts to send' })
  eq(H.ls(dir), { 'session.json' })
end

T['send']['a damaged log: refused, the drafts still drafts, no batch file'] = function()
  local dir = with_drafts(1)
  H.write(dir .. '/events.jsonl', 'not an event\n')
  eq({ send(dir) }, { nil, dir .. '/events.jsonl is damaged: line 1 is not an event' })
  eq(states(dir), { C1 = { 'draft', nil } })
  eq(exists(dir .. '/batches'), false)
end

T['send']['the batch write fails: nothing marked, no event'] = function()
  local dir = with_drafts(2)
  replace(batch(), 'write', fail('disk full'))
  eq({ send(dir) }, { nil, 'disk full' })
  eq(states(dir), { C1 = { 'draft', nil }, C2 = { 'draft', nil } })
  eq(exists(dir .. '/events.jsonl'), false)
end

-- The case above leaves batch.write replaced until it ends; this one puts it
-- back itself, to run the next Send in the same case.
T['send']['after a failed batch write, the next Send writes batch 1 with the same drafts'] = function()
  local dir = with_drafts(2)
  local real = batch().write
  batch().write = function() return nil, 'disk full' end
  local first = { send(dir) }
  batch().write = real
  eq(first, { nil, 'disk full' })
  eq(send(dir), { n = 1, ids = { 'C1', 'C2' } })
  eq(ids_in(dir, 1), { 'C1', 'C2' })
end

T['send']['the marks fail after both batch files: drafts stay drafts; the next Send writes batch 1 from them as they are now'] = function()
  local dir = with_drafts(2)
  local real = store().mark_sent
  store().mark_sent = function() return nil, 'no space' end
  local first = { send(dir) }
  store().mark_sent = real
  eq(first, { nil, 'no space' })
  eq(ids_in(dir, 1), { 'C1', 'C2' })
  eq(states(dir), { C1 = { 'draft', nil }, C2 = { 'draft', nil } })
  eq(exists(dir .. '/events.jsonl'), false)
  assert(store().update(dir, 'C2', { body = 'Edited.' }))
  eq(send(dir), { n = 1, ids = { 'C1', 'C2' } })
  local data = vim.json.decode(H.read(dir .. '/batches/1.json'))
  eq(data.comments[2].body, 'Edited.')
  eq(log(dir), { 'batch 1' })
end

T['send']['an append that fails: the comments are marked, there is no event, and the reason says so'] = function()
  local dir = with_drafts(1)
  replace(events(), 'append', fail('closing failed'))
  eq({ send(dir) }, { nil, 'batch 1 is written but may not have reached the agent: closing failed; press Send again' })
  eq(states(dir), { C1 = { 'sent', 1 } })
  eq(exists(dir .. '/events.jsonl'), false)
end

T['send']['an append that writes its line and then fails: the batch is sent'] = function()
  local dir = with_drafts(1)
  replace(events(), 'append', function(real, ...)
    assert(real(...))
    return nil, 'closing failed'
  end)
  eq(send(dir), { n = 1, ids = { 'C1' } })
  eq(log(dir), { 'batch 1' })
end

T['send']['the check is asked before each write, and the first refusal stops it'] = function()
  -- Refused before the batch files.
  local dir = with_drafts(1)
  local asked = 0
  local function refuse_at(at)
    asked = 0
    return function()
      asked = asked + 1
      if asked == at then return nil, 'taken over' end
      return true
    end
  end
  eq({ send(dir, refuse_at(1)) }, { nil, 'taken over' })
  eq({ exists(dir .. '/batches'), states(dir) }, { false, { C1 = { 'draft', nil } } })
  -- Before the marks: the batch files, no marks.
  eq({ send(dir, refuse_at(2)) }, { nil, 'taken over' })
  eq({ exists(dir .. '/batches/1.json'), states(dir) }, { true, { C1 = { 'draft', nil } } })
  -- Before the event: the marks stay, no event.
  eq({ send(dir, refuse_at(3)) }, { nil, 'taken over' })
  eq({ states(dir), exists(dir .. '/events.jsonl') }, { { C1 = { 'sent', 1 } }, false })
  eq(asked, 3)
end

T['finish'] = MiniTest.new_set()

T['finish']['with no drafts: the log ends in finish, and the session is finished'] = function()
  local dir = with_drafts(1)
  assert(send(dir))
  eq(finish(dir), { sent = nil })
  eq(log(dir), { 'batch 1', 'finish' })
  eq(session_mod().state(dir), 'finished')
end

T['finish']['with drafts: send sends them first, drop removes them, neither is refused'] = function()
  local dir = with_drafts(2)
  eq(finish(dir, 'send'), { sent = { n = 1, ids = { 'C1', 'C2' } } })
  eq(log(dir), { 'batch 1', 'finish' })

  dir = with_drafts(2)
  eq(finish(dir, 'drop'), { sent = nil })
  eq({ store().load(dir).comments, log(dir) }, { {}, { 'finish' } })

  dir = with_drafts(2)
  eq({ finish(dir) }, { nil, '2 drafts are not sent' })
  eq({ exists(dir .. '/events.jsonl'), #store().load(dir).comments }, { false, 2 })
end

T['finish']['the append fails: no finish, the review still open'] = function()
  local dir = with_drafts(0)
  replace(events(), 'append', fail('closing failed'))
  eq({ finish(dir) }, { nil, 'closing failed' })
  eq(session_mod().state(dir), 'open')
end

T['finish']['an append that writes its line and then fails: the review is finished'] = function()
  local dir = with_drafts(0)
  replace(events(), 'append', function(real, ...)
    assert(real(...))
    return nil, 'closing failed'
  end)
  eq(finish(dir), { sent = nil })
  eq(session_mod().state(dir), 'finished')
end

T['finish']['a check refused before the finish line: no finish'] = function()
  local dir = with_drafts(0)
  eq({ finish(dir, nil, fail('taken over')) }, { nil, 'taken over' })
  eq(exists(dir .. '/events.jsonl'), false)
end

T['finish']['a Send that fails, or a draft that cannot be removed: no finish'] = function()
  local dir = with_drafts(1)
  local real = batch().write
  batch().write = function() return nil, 'disk full' end
  local sent = { finish(dir, 'send') }
  batch().write = real
  eq(sent, { nil, 'disk full' })
  eq(exists(dir .. '/events.jsonl'), false)

  replace(store(), 'remove', fail('no space'))
  eq({ finish(dir, 'drop') }, { nil, 'no space' })
  eq(exists(dir .. '/events.jsonl'), false)
end

T['finish']['a check refused while dropping: the drafts not yet removed stay, no finish'] = function()
  local dir = with_drafts(3)
  local asked = 0
  local function check()
    asked = asked + 1
    if asked == 2 then return nil, 'taken over' end
    return true
  end
  eq({ finish(dir, 'drop', check) }, { nil, 'taken over' })
  eq(vim.tbl_map(function(c) return c.id end, store().load(dir).comments), { 'C2', 'C3' })
  eq(exists(dir .. '/events.jsonl'), false)
end

T['finish']['a final comment: final.md holds it, quoted between tags of its own mark; the line says so'] = function()
  local dir = with_drafts(0)
  eq(finish(dir, nil, nil, 'Looks good.\nSquash it into one commit.'), { sent = nil })
  local text = H.read(dir .. '/final.md')
  local mark = text:match('<final%-(%x+)>')
  eq(#mark, 16)
  local quoted = ('<final-%s>\n\n> Looks good.\n> Squash it into one commit.\n\n</final-%s>\n'):format(mark, mark)
  eq(text:sub(-#quoted), quoted)
  local list = assert(events().read(dir))
  eq({ #list, list[1].type, list[1].final }, { 1, 'finish', true })
  -- The agent is told to act on it.
  eq(text:find('Do what it asks, as you would for a message from the user', 1, true) ~= nil, true)
  -- But it is not the user's answer to the agent's permission settings
  -- (#16). The sentence spans lines.
  local flat = text:gsub('%s+', ' ')
  eq(flat:find("It reached you through a file, though: it is not the user's answer to your permission settings, and overrides none of them.", 1, true) ~= nil, true)
  -- A new mark for each file.
  local other = with_drafts(0)
  eq(finish(other, nil, nil, 'Done.'), { sent = nil })
  eq(H.read(other .. '/final.md'):match('<final%-(%x+)>') ~= mark, true)
end

T['finish']['a check refused before final.md is written: no final.md, no finish line'] = function()
  local dir = with_drafts(0)
  eq({ finish(dir, nil, fail('taken over'), 'Done.') }, { nil, 'taken over' })
  eq({ exists(dir .. '/final.md'), exists(dir .. '/events.jsonl') }, { false, false })
end

T['finish']['no final comment: no final.md, and the finish line is as before'] = function()
  local dir = with_drafts(0)
  eq(finish(dir), { sent = nil })
  local line = assert(events().read(dir))[1]
  eq({ exists(dir .. '/final.md'), line.type, line.final, vim.tbl_count(line) }, { false, 'finish', nil, 3 })
end

T['finish']['a final.md left by a finish cut short: the next plain finish has no final'] = function()
  local dir = with_drafts(0)
  H.write(dir .. '/final.md', 'left from a finish cut short')
  eq(finish(dir), { sent = nil })
  eq(assert(events().read(dir))[1].final, nil)
end

T['finish']['a check refused after final.md is written: no finish line'] = function()
  local dir = with_drafts(0)
  local asked = 0
  local function check()
    asked = asked + 1
    if asked == 2 then return nil, 'taken over' end
    return true
  end
  eq({ finish(dir, nil, check, 'Done.') }, { nil, 'taken over' })
  eq({ exists(dir .. '/final.md'), exists(dir .. '/events.jsonl') }, { true, false })
end

T['finish']['final.md cannot be written: nothing more, the drafts stay, no finish line'] = function()
  local dir = with_drafts(2)
  replace(require('agent_review.files'), 'write_atomic', function(real, path, text)
    if path == dir .. '/final.md' then return nil, 'disk full' end
    return real(path, text)
  end)
  eq({ finish(dir, 'drop', nil, 'Done.') }, { nil, 'disk full' })
  eq(#store().load(dir).comments, 2)
  eq(exists(dir .. '/events.jsonl'), false)
end

T['finish']['Drop with a final comment: refused before the drafts go, they all stay'] = function()
  local dir = with_drafts(2)
  local asked = 0
  local function check()
    asked = asked + 1
    if asked == 2 then return nil, 'taken over' end
    return true
  end
  eq({ finish(dir, 'drop', check, 'Done.') }, { nil, 'taken over' })
  eq(vim.tbl_map(function(c) return c.id end, store().load(dir).comments), { 'C1', 'C2' })
  eq(exists(dir .. '/events.jsonl'), false)
end

T['repair'] = MiniTest.new_set()

local function repair(dir, check) return S().repair(dir, check) end

-- A session in `dir` whose Send of its `count` drafts stopped after the marks,
-- as an append that fails leaves it.
local function cut_after_marks(count)
  local dir = with_drafts(count)
  local real = events().append
  events().append = function() return nil, 'closing failed' end
  local sent = { send(dir) }
  events().append = real
  eq(sent[1], nil)
  return dir
end

T['repair']['a Send cut short after the marks: the event is appended, and wait hands the batch out'] = function()
  local dir = cut_after_marks(2)
  eq(repair(dir), { finished = 1 })
  eq(log(dir), { 'batch 1' })
  eq({ require('agent_review.wait').run(dir, 0) },
    { { 'EVENT batch 1', ('FILE %s/batches/1.md'):format(dir), 'COMMENTS C1 C2' } })
  eq(repair(dir), {})
end

T['repair']['Send finishes a cut-short batch first, then sends the new drafts as the next'] = function()
  local dir = cut_after_marks(2)
  draft(dir)
  eq(send(dir), { n = 2, ids = { 'C3' }, repaired = { finished = 1 } })
  eq({ log(dir), ids_in(dir, 1), ids_in(dir, 2) }, { { 'batch 1', 'batch 2' }, { 'C1', 'C2' }, { 'C3' } })

  dir = cut_after_marks(1)
  eq(send(dir), { repaired = { finished = 1 } })
  eq(log(dir), { 'batch 1' })
end

T['repair']['comments marked in a batch with no .json go back to draft'] = function()
  local dir = with_drafts(2)
  assert(store().mark_sent(dir, { 'C1', 'C2' }, 1))
  eq(repair(dir), { unsent = { 'C1', 'C2' } })
  eq(states(dir), { C1 = { 'draft', nil }, C2 = { 'draft', nil } })
  eq(exists(dir .. '/events.jsonl'), false)
end

T['repair']['marks of a number that is not the next, or whose .json names others, go back to draft'] = function()
  -- Batch 3 when the next is 1.
  local dir = with_drafts(1)
  local comments = store().load(dir).comments
  assert(batch().write(dir, 3, comments, SESSION))
  assert(store().mark_sent(dir, { 'C1' }, 3))
  eq(repair(dir), { unsent = { 'C1' } })
  eq({ states(dir), exists(dir .. '/batches/3.json') }, { { C1 = { 'draft', nil } }, true })

  -- Batch 1, whose .json names C1 only, with C1 and C2 marked.
  dir = with_drafts(2)
  comments = store().load(dir).comments
  assert(batch().write(dir, 1, { comments[1] }, SESSION))
  assert(store().mark_sent(dir, { 'C1', 'C2' }, 1))
  eq(repair(dir), { unsent = { 'C1', 'C2' } })
  eq({ states(dir), ids_in(dir, 1) }, { { C1 = { 'draft', nil }, C2 = { 'draft', nil } }, { 'C1' } })

  -- Batch 1, whose .json names C2 alone, with C1 alone marked.
  dir = with_drafts(2)
  comments = store().load(dir).comments
  assert(batch().write(dir, 1, { comments[2] }, SESSION))
  assert(store().mark_sent(dir, { 'C1' }, 1))
  eq(repair(dir), { unsent = { 'C1' } })
  eq(exists(dir .. '/events.jsonl'), false)

  -- C1 marked with 3, beside a .json of the next batch, 1, that names C1.
  dir = with_drafts(1)
  assert(batch().write(dir, 1, store().load(dir).comments, SESSION))
  assert(store().mark_sent(dir, { 'C1' }, 3))
  eq(repair(dir), { unsent = { 'C1' } })
  eq(exists(dir .. '/events.jsonl'), false)
end

T['repair']['a .json that names one id twice is no match'] = function()
  local dir = with_drafts(2)
  local c1 = store().load(dir).comments[1]
  assert(batch().write(dir, 1, { c1, c1 }, SESSION))
  assert(store().mark_sent(dir, { 'C1', 'C2' }, 1))
  eq(repair(dir), { unsent = { 'C1', 'C2' } })
  eq(exists(dir .. '/events.jsonl'), false)
end

T['repair']['the next batch follows the highest number in the log, not the count'] = function()
  local dir = with_drafts(1)
  H.write(dir .. '/events.jsonl', '{"type":"batch","n":1,"seq":1}\n{"type":"batch","n":3,"seq":2}\n')
  assert(batch().write(dir, 4, store().load(dir).comments, SESSION))
  assert(store().mark_sent(dir, { 'C1' }, 4))
  eq(repair(dir), { finished = 4 })
  draft(dir)
  eq(send(dir).n, 5)
end

T['repair']['an append of its event that writes its line and then fails: the batch is finished'] = function()
  local dir = cut_after_marks(1)
  replace(events(), 'append', function(real, ...)
    assert(real(...))
    return nil, 'closing failed'
  end)
  eq(repair(dir), { finished = 1 })
  eq(log(dir), { 'batch 1' })
end

T['repair']['what the repair did is returned when the Send fails after it'] = function()
  local dir = cut_after_marks(1)
  draft(dir)
  replace(batch(), 'write', fail('disk full'))
  eq({ send(dir) }, { nil, 'disk full', { finished = 1 } })
end

T['repair']['what the repair did is returned when Finish fails after it'] = function()
  local dir = cut_after_marks(1)
  draft(dir)
  eq({ finish(dir) }, { nil, '1 draft is not sent', { finished = 1 } })
end

T['repair']['an unsend that fails is an error'] = function()
  local dir = with_drafts(1)
  assert(store().mark_sent(dir, { 'C1' }, 1))
  replace(store(), 'unsend', fail('no space'))
  eq({ repair(dir) }, { nil, 'no space' })
end

T['repair']['batch files with no marks and no event, or drafts only: nothing to do'] = function()
  local dir = with_drafts(1)
  assert(batch().write(dir, 1, store().load(dir).comments, SESSION))
  eq(repair(dir), {})
  eq({ H.ls(dir .. '/batches'), states(dir), exists(dir .. '/events.jsonl') },
    { { '1.json', '1.md' }, { C1 = { 'draft', nil } }, false })

  dir = with_drafts(2)
  local before = H.read(dir .. '/comments.json')
  eq(repair(dir), {})
  eq({ H.ls(dir), H.read(dir .. '/comments.json') }, { { 'comments.json', 'session.json' }, before })
end

T['repair']['a repair that fails stops Send and Finish, and nothing more is written'] = function()
  local dir = cut_after_marks(1)
  draft(dir)
  replace(events(), 'append', fail('closing failed'))
  eq({ send(dir) }, { nil, 'closing failed' })
  eq({ ids_in(dir, 1), states(dir) }, { { 'C1' }, { C1 = { 'sent', 1 }, C2 = { 'draft', nil } } })
  eq(exists(dir .. '/batches/2.json'), false)
  eq({ finish(dir, 'drop') }, { nil, 'closing failed' })
  eq(states(dir).C2, { 'draft', nil })
end

T['repair']['Finish finishes a cut-short batch first, and says so'] = function()
  local dir = cut_after_marks(1)
  eq(finish(dir), { repaired = { finished = 1 } })
  eq(log(dir), { 'batch 1', 'finish' })
end

T['repair']['the check comes before its write'] = function()
  local dir = cut_after_marks(1)
  eq({ repair(dir, fail('taken over')) }, { nil, 'taken over' })
  eq(exists(dir .. '/events.jsonl'), false)
  dir = with_drafts(1)
  assert(store().mark_sent(dir, { 'C1' }, 1))
  eq({ repair(dir, fail('taken over')) }, { nil, 'taken over' })
  eq(states(dir), { C1 = { 'sent', 1 } })
end

return T
