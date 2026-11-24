-- The event log of a session (lua/agent_review/events.lua).
local H = dofile('tests/helpers.lua')
local eq = MiniTest.expect.equality

local function E() return require('agent_review.events') end

local T = MiniTest.new_set()

-- A session folder whose event log holds `text`, or which has none.
local function dir_with(text)
  local dir = H.tmpdir()
  if text then H.write(dir .. '/events.jsonl', text) end
  return dir
end

T['read: no log has no events'] = function()
  eq({ E().read(dir_with(nil)) }, { {}, 0 })
  eq({ E().read(dir_with('')) }, { {}, 0 })
end

T['read: the events, and the number of complete lines'] = function()
  local dir = dir_with('{"seq":1,"type":"batch","n":1}\n{"seq":2,"type":"new"}\n{"seq":3,"ty')
  eq({ E().read(dir) }, { { { seq = 1, type = 'batch', n = 1 }, { seq = 2, type = 'new' } }, 2 })
end

T['read: stops at a damaged line, and names it'] = function()
  for _, damage in ipairs({ 'x', '', '3', 'null', '"batch"', '{"seq":2,"ty' }) do
    local dir = dir_with('{"seq":1,"type":"batch","n":1}\n' .. damage .. '\n{"seq":3,"type":"finish"}\n')
    eq({ damage, E().read(dir) }, {
      damage, { { seq = 1, type = 'batch', n = 1 } }, 3, dir .. '/events.jsonl is damaged: line 2 is not an event',
    })
  end
end

T['read: a log that cannot be read is an error'] = function()
  local dir = H.tmpdir()
  vim.fn.mkdir(dir .. '/events.jsonl')
  eq({ E().read(dir) }, { nil, nil, dir .. '/events.jsonl is not a regular file' })
end

T['append: numbers the events, and gives them the time'] = function()
  local dir = dir_with(nil)
  local event = { type = 'batch', n = 1 }
  local before = os.time()
  eq({ E().append(dir, event) }, { true })
  eq({ E().append(dir, { type = 'finish', seq = 9, at = 'now' }) }, { true })
  eq(event, { type = 'batch', n = 1 }) -- the caller's own table is left alone
  local events, lines, err = E().read(dir)
  eq({ lines, err }, { 2, nil })
  for _, e in ipairs(events) do
    local now = os.time()
    local allowed = {}
    for at = before, now do allowed[os.date('!%Y-%m-%dT%H:%M:%SZ', at)] = true end
    eq({ e.at, allowed[e.at] }, { e.at, true })
    e.at = nil
  end
  eq(events, { { seq = 1, type = 'batch', n = 1 }, { seq = 2, type = 'finish' } })
end

T['append: a line that a crash left unfinished is cut off'] = function()
  local dir = dir_with('{"seq":1,"type":"batch","n":1}\n{"seq":2,"ty')
  eq({ E().append(dir, { type = 'finish' }) }, { true })
  local events, lines, err = E().read(dir)
  eq({ lines, err, events[2].seq, events[2].type }, { 2, nil, 2, 'finish' })
end

T['append: a damaged log is refused, and stays as it is'] = function()
  local text = '{"seq":1,"type":"batch","n":1}\nx\n{"seq":3,"ty'
  local dir = dir_with(text)
  eq({ E().append(dir, { type = 'finish' }) },
    { nil, dir .. '/events.jsonl is damaged: line 2 is not an event' })
  eq(H.read(dir .. '/events.jsonl'), text)
end

T['append: a log that is a link is not written through'] = function()
  local dir, outside = H.tmpdir(), H.tmpdir() .. '/outside'
  H.write(outside, '{"seq":1,"type":"batch","n":1}\n')
  vim.uv.fs_symlink(outside, dir .. '/events.jsonl')
  eq({ E().append(dir, { type = 'finish' }) }, { nil, dir .. '/events.jsonl is not a regular file' })
  eq(H.read(outside), '{"seq":1,"type":"batch","n":1}\n')
end

T['append: a write that fails is an error'] = function()
  local dir = H.tmpdir()
  -- No file may grow, as on a full disk. In a process of its own, because
  -- the limit cannot be taken back.
  local script = H.tmpdir() .. '/append.lua'
  H.write(script, [[
    vim.opt.runtimepath:prepend(_G.arg[1])
    local ok, err = require('agent_review.events').append(_G.arg[2], { type = 'finish' })
    io.stdout:write(tostring(ok), ' ', err or 'no error')
  ]])
  local res = H.run({
    'sh', '-c', [[ulimit -f 0; trap '' XFSZ; exec "$0" --clean -l "$@"]], vim.v.progpath, script, H.root, dir,
  })
  eq(res.stdout:find('^nil cannot write ' .. vim.pesc(dir .. '/events.jsonl') .. ': EFBIG') ~= nil, true)
  eq({ E().read(dir) }, { {}, 0 })
end

return T
