-- Where a comment is after its file changed (lua/agent_review/anchor.lua).
local H = dofile('tests/helpers.lua')
local eq = MiniTest.expect.equality

local function A() return require('agent_review.anchor') end

local T = MiniTest.new_set()

local BOM = '\239\187\191'

-- The lines of `text`, which are written with '|' between them.
local function L(text) return vim.split(text, '|', { plain = true }) end

-- Ten lines, all different.
local TEN = 'one|two|three|four|five|six|seven|eight|nine|ten'

-- A comment on the lines `first` to `last` of `file`, in f.
local function on(file, first, last, fields)
  local comment = A().capture(L(file), first, last or first)
  return vim.tbl_extend('force', comment, { id = 'C1', path = 'f', side = 'new' }, fields or {})
end

-- Where `comment` is when `now` is the text of f, or a table of files: a text
-- such as 'f:3-4', 'stays' or 'lost'. `reply` is the reply to it.
local function place(comment, now, reply)
  local files = type(now) == 'table' and now or { f = now }
  local fields = A().place(comment, reply, function(path) return files[path] and L(files[path]) end)
  if not fields then return 'lost' end
  if next(fields) == nil then return 'stays' end
  eq(fields, vim.tbl_extend('force', A().capture(L(files[fields.path]), fields.line, fields.line_end), {
    path = fields.path, side = 'new',
  }))
  return ('%s:%d-%d'):format(fields.path, fields.line, fields.line_end)
end

-- A reply whose location is the lines `first` to `last` of `file`; `fields`
-- adds or replaces some of the location.
local function reply_at(file, first, last, fields)
  return {
    verdict = 'fixed',
    location = vim.tbl_extend('force', {
      path = 'f', line = first, line_end = last or first, fingerprint = A().fingerprint(L(file)),
    }, fields or {}),
  }
end

T['fingerprint: line ends, byte-order mark and final newline do not count'] = function()
  local same = A().fingerprint({ 'a', 'b' })
  eq(same:match('^sha256:%x+$') == same and #same, 7 + 64)
  eq(A().fingerprint({ 'a\r', 'b\r' }), same)
  eq(A().fingerprint({ 'a\r', 'b' }), same)
  eq(A().fingerprint({ BOM .. 'a', 'b' }), same)
  eq(A().fingerprint({ BOM .. 'a\r', 'b\r' }), same)
end

T['fingerprint: other differences count'] = function()
  local seen = {}
  for _, lines in ipairs({
    { 'a', 'b' }, { 'a', 'c' }, { 'a', 'b', '' }, { '', 'a', 'b' }, { 'a b' }, { 'a ', 'b' }, { 'b', 'a' },
    { 'a', BOM .. 'b' }, { 'a\rb' }, { 'a\r\r', 'b' }, { 'A', 'b' }, {},
  }) do
    local fingerprint = A().fingerprint(lines)
    eq({ lines, seen[fingerprint] }, { lines, nil })
    seen[fingerprint] = lines
  end
end

T['fingerprint: takes any bytes, a NUL as a buffer holds it'] = function()
  eq(A().fingerprint({ 'a\0b' }), A().fingerprint({ 'a\nb' }))
  eq(A().fingerprint({ '\0' }) ~= A().fingerprint({ '' }), true)
  eq(A().fingerprint({ 'a\255' }) ~= A().fingerprint({ 'a\254' }), true)
  -- An empty file, as it is read from disk and as a buffer holds it.
  eq(A().fingerprint({}), A().fingerprint({ '' }))
end

T['fingerprint: is that of the buffer Neovim reads a file into'] = function()
  local path = H.tmpdir() .. '/f'
  for _, text in ipairs({ 'a\nb\n', 'a\nb', 'a\r\nb\r\n', BOM .. 'a\nb\n', BOM .. 'a\r\nb\r\n', 'a\0b\nc\n', '\n', '' }) do
    H.write(path, text)
    local buf = vim.fn.bufadd(path)
    MiniTest.finally(function() pcall(vim.api.nvim_buf_delete, buf, { force = true }) end)
    vim.fn.bufload(buf)
    eq({ text, A().fingerprint(assert(require('agent_review.git').disk_lines(vim.fs.dirname(path), 'f'))) },
      { text, A().fingerprint(vim.api.nvim_buf_get_lines(buf, 0, -1, true)) })
    vim.api.nvim_buf_delete(buf, { force = true })
  end
end

T['capture: the lines, with two on either side'] = function()
  local ten = L(TEN)
  local function anchor(first, last)
    local kept = A().capture(ten, first, last)
    eq({ kept.line, kept.line_end, kept.fingerprint }, { first, last, A().fingerprint(ten) })
    return { kept.anchor.before, kept.anchor.lines, kept.anchor.after }
  end
  eq(anchor(4, 5), { { 'two', 'three' }, { 'four', 'five' }, { 'six', 'seven' } })
  eq(anchor(1, 1), { {}, { 'one' }, { 'two', 'three' } })
  eq(anchor(2, 2), { { 'one' }, { 'two' }, { 'three', 'four' } })
  eq(anchor(9, 9), { { 'seven', 'eight' }, { 'nine' }, { 'ten' } })
  eq(anchor(10, 10), { { 'eight', 'nine' }, { 'ten' }, {} })
  eq(anchor(1, 10), { {}, ten, {} })
end

T['capture: keeps lines without byte-order mark and carriage returns'] = function()
  local anchor = A().capture({ BOM .. 'a\r', 'b\r', 'c\0d\r' }, 2, 2).anchor
  eq({ anchor.before, anchor.lines, anchor.after }, { { 'a' }, { 'b' }, { 'c\nd' } })
end

T['capture: how loosely the lines and their block are still the only ones'] = function()
  -- The commented line is the third; the rest of the file has its twin.
  local function numbers(rest, line)
    local anchor = A().capture(L('p|q|' .. (line or 'a  b') .. '|r|s|' .. rest), 3, 3).anchor
    return { anchor.block, anchor.alone }
  end
  eq(numbers('x'), { 4, 4 })
  eq(numbers('a b'), { 4, 3 })
  eq(numbers('  a  b'), { 4, 2 })
  eq(numbers('a  b  '), { 4, 1 })
  eq(numbers('a  b'), { 4, 0 })
  eq(numbers('p|q|a b|r|s'), { 3, 3 })
  eq(numbers('p|q|  a  b|r|s'), { 2, 2 })
  eq(numbers('p|q|a  b  |r|s'), { 1, 1 })
  eq(numbers('p|q|a  b|r|s'), { 0, 0 })
  -- Two twins, of which the tighter one counts.
  eq(numbers('a b|a  b  '), { 4, 1 })
  -- Without a letter or digit, the lines alone do not do.
  eq(numbers('x', ''), { 4, 0 })
  eq(numbers('x', '  })'), { 4, 0 })
  eq(numbers('x', '7'), { 4, 4 })
  eq(numbers('x', 'é'), { 4, 4 })
  local anchor = A().capture(L('}||})|a'), 1, 1).anchor
  eq({ anchor.block, anchor.alone }, { 0, 0 })
  eq(A().capture(L('}|b|c'), 2, 2).anchor.block, 4)
end

T['capture: is taken anew when the twin is gone'] = function()
  eq(A().capture(L('a|b|c|a'), 1, 1).anchor.alone, 0)
  eq(A().capture(L('a|b|c|d'), 1, 1).anchor.alone, 4)
end

T['capture: is kept by the store, and read back the same'] = function()
  local store = require('agent_review.store')
  local dir = H.tmpdir()
  local kept = A().capture(L(TEN .. '|\255'), 1, 1)
  assert(store.add(dir, vim.tbl_extend('force', kept, { kind = 'change', side = 'new', path = 'f', body = 'x' })))
  local comment = assert(store.load(dir)).comments[1]
  eq(vim.tbl_map(function(field) return comment[field] end, { 'line', 'line_end', 'anchor', 'fingerprint' }),
    { kept.line, kept.line_end, kept.anchor, kept.fingerprint })
  local fields = A().place(comment, nil, function() return L('zero|' .. TEN) end)
  eq(store.update(dir, 'C1', fields), true)
  eq(store.load(dir).comments[1].line, 2)
end

T['place: stays when the file is the same'] = function()
  eq(place(on(TEN, 4, 5), TEN), 'stays')
  -- Also when its text has a twin.
  eq(place(on('a|a|a|a|a|a|a', 4), 'a|a|a|a|a|a|a'), 'stays')
  eq(place(on('a|b', 1), BOM .. 'a\r|b\r'), 'stays')
end

T['place: moves with its text'] = function()
  eq(place(on(TEN, 4, 5), 'new|new 2|' .. TEN), 'f:6-7')
  eq(place(on(TEN, 4, 5), 'two|three|four|five|six|seven|eight'), 'f:3-4')
  eq(place(on(TEN, 1), 'new|' .. TEN), 'f:2-2')
  eq(place(on(TEN, 10), 'new|' .. TEN), 'f:11-11')
  eq(place(on(TEN, 10), 'eight|nine|ten'), 'f:3-3')
  eq(place(on('a|b', 1, 2), 'new|a|b|new 2'), 'f:2-3')
  -- The same lines, but another file around them.
  eq(place(on(TEN, 4, 5), TEN .. '|new'), 'f:4-5')
end

T['place: lost when it is past the end of its file'] = function()
  eq(place(on(TEN, 10, 10, { fingerprint = A().fingerprint(L('a')) }), 'a'), 'lost')
end

T['place: a comment on an empty file'] = function()
  local comment = on('', 1)
  for _, lines in ipairs({ { '' }, {} }) do
    eq({ lines, A().place(comment, nil, function() return lines end) }, { lines, {} })
    local reply = reply_at('', 1)
    local fields = A().place(on(TEN, 4), reply, function() return lines end)
    eq({ fields.line, fields.anchor.lines }, { 1, { '' } })
    eq(A().capture(lines, 1, 1), A().capture({ '' }, 1, 1))
  end
  eq(place(comment, {}), 'lost')
end

T['place: line ends and a byte-order mark do not matter'] = function()
  eq(place(on(BOM .. 'a\r|b\r|c\r', 2), 'new|a|b|c'), 'f:3-3')
  eq(place(on('a|b|c', 1), BOM .. 'a\r|b\r|c\r|new\r'), 'f:1-1')
  eq(place(on('a|b\0c|d', 2), 'new|a|b\nc|d'), 'f:3-3')
end

-- A file that only one comparison finds, the tightest that does: the block
-- of 'c  d' in 'a|b|c  d|e|f', and the line alone.
local ONLY = { 'c  d', 'c  d ', '  c  d', ' c d ' }

T['place: each comparison finds the block'] = function()
  for _, line in ipairs(ONLY) do
    eq({ line, place(on('a|b|c  d|e|f', 3), 'new|a|b|' .. line .. '|e|f') }, { line, 'f:4-4' })
  end
  eq(place(on('a|b|c  d|e|f', 3), 'new|a|b|cd|e|f'), 'lost')
  -- A blank line in it whose blanks are gone.
  eq(place(on('a|  |b', 2), 'new|a||b'), 'f:3-3')
end

T['place: each comparison finds the lines alone'] = function()
  for _, line in ipairs(ONLY) do
    eq({ line, place(on('a|b|c  d|e|f', 3), 'new|a|B|' .. line .. '|E|f') }, { line, 'f:4-4' })
  end
  eq(place(on('a|b|c  d|e|f', 3), 'new|a|B|cd|E|f'), 'lost')
end

T['place: the tightest comparison that finds the text decides'] = function()
  eq(place(on('a|b|c d|e|f', 3), 'a|b| c  d|e|f|a|b|c d|e|f'), 'f:8-8')
  eq(place(on('a|b|c d|e|f', 3), '  c  d|x|y|c d'), 'f:4-4')
  eq(place(on('a|b|c d|e|f', 3), 'x| c d|y|c d |z|c d '), 'lost')
end

T['place: lost when a copy was added'] = function()
  eq(place(on('a|b|c|d|e', 3), 'a|b|c|d|e|x|a|b|c|d|e'), 'lost')
  eq(place(on('a|b|c|d|e', 3), 'A|c|x|c'), 'lost')
  -- Two matches that overlap.
  eq(place(on('x|y|a|b|a|y|x', 3, 5), 'a|b|a|b|a'), 'lost')
end

T['place: the lines alone are tried when the block is found twice'] = function()
  -- The block twice, with other white space; the line once, as it was.
  eq(place(on('a|b|c  d|e|f', 3), ' a|b|c  d|e|f|x| a|b|c d|e|f'), 'f:3-3')
end

T['place: lines whose neighbours changed'] = function()
  eq(place(on(TEN, 4, 5), 'x|one|two|THREE|four|five|SIX|seven'), 'f:5-6')
  eq(place(on(TEN, 4, 5), 'four|five'), 'f:1-2')
end

T['place: lost without its lines or its file, found when they are back'] = function()
  local comment = on(TEN, 4, 5)
  eq(place(comment, 'one|two|three|six|seven'), 'lost')
  eq(place(comment, 'one|two|three|four|x|five|six'), 'lost')
  eq(place(comment, ''), 'lost')
  eq(place(comment, {}), 'lost')
  eq(place(comment, 'x|' .. TEN), 'f:5-6')
  eq(place(comment, TEN), 'stays')
end

T['place: an old side comment stays'] = function()
  for _, now in ipairs({ TEN, 'x|' .. TEN, 'x', {} }) do
    eq(place(on(TEN, 4, 5, { side = 'old' }), now), 'stays')
  end
end

T['place: does not jump to a twin'] = function()
  -- The line is in two functions, and the commented one is changed.
  local file = 'f1|if a|return nil|end|x|f2|y|z|return nil|end|w'
  eq(place(on(file, 3), (file:gsub('return nil', 'return nil, 1', 1))), 'lost')
  -- A copied block.
  file = 'f1|a|b|c|d|e|f2|a|b|c|d|e'
  eq(place(on(file, 4), (file:gsub('c', 'C', 1))), 'lost')
  -- A twin that only has another indentation.
  file = 'f1|if a|return nil|end|x|f2|y|z|  return nil|end|w'
  eq(place(on(file, 3), (file:gsub('return nil', 'return 1', 1))), 'lost')
  -- Moved, with other neighbours: the exact text was the only one.
  eq(place(on(file, 3), 'new|f1|IF|return nil|END|x|f2|y|z|  return nil|end|w'), 'f:4-4')
end

T['place: lost when its twin is still there and it moved'] = function()
  eq(place(on('a|b|c|b|a', 2), 'x|a|B|b|c|b|a'), 'lost')
end

T['place: does not go by lines that could be anywhere'] = function()
  for _, line in ipairs({ '', '}', '  })' }) do
    local comment = on('a|b|' .. line .. '|c|d', 3)
    eq({ line, place(comment, 'A|B|' .. line .. '|C|D') }, { line, 'lost' })
    eq({ line, place(comment, 'x|a|b|' .. line .. '|c|d') }, { line, 'f:4-4' })
    -- Not by a block of nothing else either.
    eq({ line, place(on(line, 1), 'a|' .. line .. '|b') }, { line, 'lost' })
  end
end

T['place: goes to text that was the only one and was added elsewhere'] = function()
  -- Known: nothing tells the two apart.
  eq(place(on('a|b|return nil|c|d|e|f', 3), 'a|b|return 1|c|d|e|return nil|f'), 'f:7-7')
end

T['place: an anchor without sound numbers is not searched for'] = function()
  for _, number in ipairs({ false, 0, -1, 5, 1.5, '4', 0 / 0 }) do
    local comment = on(TEN, 4, 5)
    comment.anchor.block, comment.anchor.alone = number or nil, number or nil
    eq({ tostring(number), place(comment, 'x|' .. TEN) }, { tostring(number), 'lost' })
  end
  local comment = on(TEN, 4)
  comment.anchor.lines = {}
  eq(place(comment, 'x|one|two|three|five|six'), 'lost')
end

-- C1 is on the line 'four'; the agent made it 'FOUR' and added two lines
-- above.
local FIXED = 'new|new 2|' .. TEN:gsub('four', 'FOUR')

T['location: in time, it is followed'] = function()
  local comment, reply = on(TEN, 4), reply_at(FIXED, 6)
  eq(place(comment, FIXED, reply), 'f:6-6')
  comment = on(FIXED, 6)
  eq(place(comment, FIXED, reply), 'stays')
  eq(place(on(TEN, 4, 5), FIXED, reply_at(FIXED, 5, 7)), 'f:5-7')
  -- Before a comment that could stay: an answer about other lines.
  eq(place(on(TEN, 4), TEN, reply_at(TEN, 8)), 'f:8-8')
  eq(place(on(TEN, 4), TEN, reply_at(TEN, 3, 4)), 'f:3-4')
  eq(place(on(TEN, 4), TEN, reply_at(TEN, 4, 5)), 'f:4-5')
end

T['location: not on another version of the file'] = function()
  local late = 'late|late 2|' .. FIXED
  eq(place(on(TEN, 4), late, reply_at(FIXED, 6)), 'lost')
  -- Its own text decides.
  eq(place(on(TEN, 8), late, reply_at(FIXED, 6)), 'f:12-12')
  eq(place(on(TEN, 8), TEN, reply_at(FIXED, 6)), 'stays')
  -- Also when that was added elsewhere, as without a location.
  eq(place(on(TEN, 4), late .. '|z|four', reply_at(FIXED, 6)), 'f:16-16')
end

T['location: does not draw the comment back later'] = function()
  local reply = reply_at(FIXED, 6)
  -- Followed, then the line was edited, and the old text came back elsewhere.
  local edited = FIXED:gsub('FOUR', 'FOUR and more')
  local comment = on(edited, 6)
  eq(place(comment, 'FOUR|' .. edited, reply), 'f:7-7')
  eq(place(comment, edited .. '|two|three|FOUR|five|six', reply), 'f:6-6')
  -- Unless the file is what it was.
  eq(place(comment, FIXED, reply), 'f:6-6')
end

T['location: two comments of one file each go to their own'] = function()
  local now = TEN:gsub('four', 'FOUR'):gsub('eight', 'EIGHT')
  eq(place(on(TEN, 4), now, reply_at(now, 4)), 'f:4-4')
  eq(place(on(TEN, 8), now, reply_at(now, 8)), 'f:8-8')
end

T['location: moves the comment to the new side of its file'] = function()
  local g = 'a|b|c'
  local there = reply_at(g, 2, 3, { path = 'g' })
  eq(place(on(TEN, 4), { f = TEN, g = g }, there), 'g:2-3')
  eq(place(on(TEN, 4), { g = g }, there), 'g:2-3')
  -- Also on the same lines of a file with the same text.
  eq(place(on(TEN, 4), { f = TEN, g = TEN }, reply_at(TEN, 4, 4, { path = 'g' })), 'g:4-4')
  eq(place(on(TEN, 4, 4, { side = 'old' }), FIXED, reply_at(FIXED, 6)), 'f:6-6')
  eq(place(on(TEN, 4, 4, { side = 'old' }), TEN, reply_at(TEN, 4)), 'f:4-4')
  -- The other file changed since.
  for _, side in ipairs({ 'old', 'new' }) do
    eq(place(on(TEN, 4, 4, { side = side }), { f = TEN, g = 'x|' .. g }, there), 'stays')
    eq(place(on(TEN, 4, 4, { side = side }), { f = TEN }, there), 'stays')
  end
  eq(place(on(TEN, 4), { f = 'x|' .. TEN, g = 'x|' .. g }, there), 'f:5-5')
end

T['location: counted on disk, followed in a buffer'] = function()
  eq(place(on(TEN, 4), 'x|FOUR|y', reply_at(BOM .. 'x\r|FOUR\r|y\r', 2)), 'f:2-2')
end

T['location: a damaged one is not followed'] = function()
  -- Its file is as it counted it, so nothing else keeps it from being used.
  local now = 'x|' .. TEN
  local function with(fields) return reply_at(now, 2, 3, fields) end
  eq(place(on(TEN, 4), now, with()), 'f:2-3')
  for _, fields in ipairs({
    { line = 0 }, { line = -1 }, { line = 1.5 }, { line = '2' }, { line = 4 }, { line_end = 12 }, { line_end = 2.5 },
    { line_end = '3' }, { line_end = math.huge }, { line = 0 / 0 }, { fingerprint = 'sha256:00' },
    { fingerprint = 3 }, { path = 3 }, { path = '' },
  }) do
    eq({ fields, place(on(TEN, 4), now, with(fields)) }, { fields, 'f:5-5' })
  end
  for _, field in ipairs({ 'path', 'line', 'line_end', 'fingerprint' }) do
    local reply = with()
    reply.location[field] = nil
    eq({ field, place(on(TEN, 4), now, reply) }, { field, 'f:5-5' })
  end
  for _, location in ipairs({ 3, 'f:2', true, {} }) do
    eq({ location, place(on(TEN, 4), now, { location = location }) }, { location, 'f:5-5' })
  end
  eq(place(on(TEN, 4), now, { verdict = 'fixed', body = 'x' }), 'f:5-5')
end

T['location: the file of one that is seen to be damaged is not read'] = function()
  local comment, now = on(TEN, 4), 'x|' .. TEN
  local function check(what, fields)
    local reply = reply_at(now, 2, 3, fields)
    if what == 'fingerprint' then reply.location.fingerprint = nil end
    local placed = A().place(comment, reply, function(asked)
      eq({ what, asked }, { what, 'f' })
      return L(now)
    end)
    eq({ what, placed.line }, { what, 5 })
  end
  -- Out of the repository, and not a path.
  for _, path in ipairs({ '/etc/hosts', '..', '../f', 'a/../../f', 'a/..', '/', 3, {} }) do
    check(vim.inspect(path), { path = path })
  end
  check('line', { path = 'g', line = 0 })
  check('line_end', { path = 'g', line_end = 1 })
  check('fingerprint', { path = 'g' })
  for _, path in ipairs({ 'a..b', '..a', 'a../b' }) do
    eq(place(comment, { f = TEN, [path] = now }, reply_at(now, 2, 3, { path = path })), path .. ':2-3')
  end
end

T['place: a line of many blanks takes no time'] = function()
  local file = 'a|' .. (' '):rep(20000) .. '|b'
  local start = vim.uv.hrtime()
  eq(place(on(file, 1), 'x|' .. file), 'f:2-2')
  eq((vim.uv.hrtime() - start) / 1e6 < 1000, true)
end

-- Where the lines `first` to `last` of `was` are in `now`.
local function follow(was, now, first, last) return { A().follow(L(was), L(now))(first, last or first) } end

T['follow: an edited line is the one in its place, a deleted one the line after it'] = function()
  eq(follow('a|b|c|d', 'a|B|c|d', 2), { 2, 2 })
  eq(follow('a|b|c|d', 'x|y|a|B|c|d', 2), { 4, 4 })
  eq(follow('a|b|c|d', 'a|c|d', 2), { 2, 2 })
  eq(follow('a|b|c|d', 'x|a|c|d', 2), { 3, 3 })
  -- With no line after it: the last.
  eq(follow('a|b|c|d', 'a|b', 4), { 2, 2 })
  eq(follow('a|b|c|d', 'a|b', 3, 4), { 2, 2 })
  -- What changed below does not count.
  eq(follow('a|b|c|d', 'a|b|c|D|e', 2), { 2, 2 })
end

T['follow: lines added beside a blank line leave it on that line'] = function()
  eq(follow('a||b', 'a|new||b', 2), { 3, 3 })
  eq(follow('a||b', 'a||new|b', 2), { 2, 2 })
end

T['follow: lines edited with others added among them keep to those most like them'] = function()
  eq(follow('a|local one = 1|b', 'a|-- a note|local one = 2|b', 2), { 3, 3 })
  eq(follow('a|local one = 1|local two = 2|b', 'a|local one = 10|local two = 20|b', 2, 3), { 2, 3 })
  -- Fewer lines than before: no further than the last new one.
  eq(follow('a|one|two|three|b', 'a|X|b', 2, 4), { 2, 2 })
  eq(follow('a|b|c|d|e', 'q|w', 5), { 2, 2 })
  -- Also in a change too large for its lines to be paired.
  local function many(n, text) return vim.trim((text .. '|'):rep(n)):sub(1, -2) end
  eq(follow(many(50, 'old') .. '|e|f|g|h', many(40, 'new') .. '|e|f|g|h', 49), { 40, 40 })
end

T['follow: an empty file has no place; a NUL byte in a line is not a line of its own'] = function()
  eq(A().follow({ 'a' }, {})(1, 1), nil)
  eq({ A().follow({ 'x\ny', 'b', 'c' }, { 'x\ny', 'new', 'b', 'c' })(2, 2) }, { 3, 3 })
  -- Neovim 0.10.0 crashed on a NUL byte in the text of the diff.
  eq({ A().follow({ 'c', 'x\ny', 'b', 'e', '', 'x\ny', 'b' }, { '', '' })(5, 5) }, { 1, 1 })
end

T['follow: a file as it is on disk and as a buffer has it are the same lines'] = function()
  -- Too many for their lines to be paired by how alike they are.
  local disk, buffer = { '\239\187\191first\r', 'x\0y\r' }, { 'first', 'new', 'x\ny' }
  for n = 3, 80 do
    table.insert(disk, ('line %d\r'):format(n))
    table.insert(buffer, ('line %d'):format(n))
  end
  eq({ A().follow(disk, buffer)(40, 40) }, { 41, 41 })
  eq({ A().follow(buffer, disk)(41, 41) }, { 40, 40 })
end

return T
