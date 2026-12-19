-- The command `wait` (lua/agent_review/wait.lua). Most cases run it in this
-- process, with vim.wait replaced by what happens meanwhile, so they take no
-- time and have no races. The others run the command.
local H = dofile('tests/helpers.lua')
local eq = MiniTest.expect.equality

local function W() return require('agent_review.wait') end
local function files() return require('agent_review.files') end
local function store() return require('agent_review.store') end
local function events() return require('agent_review.events') end
local function batch() return require('agent_review.batch') end

local T = MiniTest.new_set()

-- Waits in `dir` with the limit `timeout`. Each time it would block, the next
-- of `steps` is called; with none left, the test fails.
local function run(dir, timeout, steps, during)
  local real, n = vim.wait, 0
  MiniTest.finally(function() vim.wait = real end)
  vim.wait = function()
    n = n + 1
    if not (steps or {})[n] then error('blocked ' .. n .. ' times') end
    steps[n]()
    return false
  end
  local result = { W().run(dir, timeout, during) }
  vim.wait = real
  eq(n, #(steps or {}))
  return result
end

local function lock_in(dir) return dir .. '/wait.lock' end

local function append(dir, event) assert(events().append(dir, event)) end

-- Sends batch `n` with `count` comments in the session in `dir`.
local function send(dir, n, count)
  local ids, list = {}, {}
  for i = 1, count or 1 do
    ids[i] = assert(store().add(dir, {
      kind = 'change', side = 'new', path = 'a.lua', line = 3, line_end = 3,
      anchor = { before = {}, lines = { 'x' }, after = {} }, body = 'Why?',
    }))
  end
  for _, comment in ipairs(store().load(dir).comments) do
    if vim.list_contains(ids, comment.id) then table.insert(list, comment) end
  end
  assert(batch().write(dir, n, list, { id = '20261124-101530', repo = '/r', mode = 'worktree' }))
  assert(store().mark_sent(dir, ids, n))
  append(dir, { type = 'batch', n = n })
end

local function reply(dir, id) H.write(dir .. '/replies/' .. id .. '.json', '{}') end

local function batch_lines(dir, n, ids, again)
  local lines = { 'EVENT batch ' .. n, ('FILE %s/batches/%d.md'):format(dir, n), 'COMMENTS ' .. ids }
  if again then table.insert(lines, 'AGAIN') end
  return { lines }
end

local FINISH, CLOSED, NONE, SUPERSEDED = { { 'EVENT finish' } }, { { 'EVENT closed' } }, { { 'EVENT none' } },
  { { 'EVENT superseded' } }

T['with nothing pending the time limit ends it'] = function()
  eq(run(H.tmpdir(), 0), NONE)
  -- It blocks for a second at a time, or for what is left.
  local real_wait, real_time, now, waits = vim.wait, vim.uv.hrtime, 5e9, {}
  MiniTest.finally(function() vim.wait, vim.uv.hrtime = real_wait, real_time end)
  vim.uv.hrtime = function() return now end
  vim.wait = function(ms)
    table.insert(waits, ms)
    now = now + ms * 1e6 + 300e6
    return false
  end
  eq({ W().run(H.tmpdir(), 3) }, NONE)
  eq(waits, { 1000, 1000, 400 })
end

T['a batch that is there, or is sent meanwhile, is printed'] = function()
  local dir = H.tmpdir()
  send(dir, 1, 2)
  eq(run(dir, 100), batch_lines(dir, 1, 'C1 C2'))
  dir = H.tmpdir()
  eq(run(dir, 100, { function() end, function() send(dir, 1) end }), batch_lines(dir, 1, 'C1'))
end

T['the oldest pending batch first, and only what has no reply'] = function()
  local dir = H.tmpdir()
  send(dir, 1, 2)
  send(dir, 2)
  eq(run(dir, 0), batch_lines(dir, 1, 'C1 C2'))
  reply(dir, 'C1')
  eq(run(dir, 0), batch_lines(dir, 1, 'C2', true))
  reply(dir, 'C2')
  eq(run(dir, 0), batch_lines(dir, 2, 'C3'))
  reply(dir, 'C3')
  eq(run(dir, 0), NONE)
end

T['the finish comes when nothing is pending'] = function()
  local dir = H.tmpdir()
  send(dir, 1)
  append(dir, { type = 'finish' })
  eq(run(dir, 100), batch_lines(dir, 1, 'C1'))
  reply(dir, 'C1')
  append(dir, { type = 'other' })
  eq(run(dir, 100), FINISH)
  dir = H.tmpdir()
  eq(run(dir, 100, { function() append(dir, { type = 'finish' }) end }), FINISH)
end

T['a finish with a final comment names final.md'] = function()
  local dir = H.tmpdir()
  append(dir, { type = 'finish', final = true })
  eq(run(dir, 100), { { 'EVENT finish', 'FILE ' .. dir .. '/final.md' } })
end

T['a finish with a final comment comes after a batch still pending'] = function()
  local dir = H.tmpdir()
  send(dir, 1)
  append(dir, { type = 'finish', final = true })
  eq(run(dir, 100), batch_lines(dir, 1, 'C1'))
end

T['during a batch, its finish is told at once, and the batch is not handed out again'] = function()
  local dir = H.tmpdir()
  send(dir, 1, 2)
  local nothing = function() end
  eq(run(dir, 100, { nothing, function() reply(dir, 'C1') end, function() append(dir, { type = 'finish' }) end }, 1),
    { { 'FINISHED' } })
  dir = H.tmpdir()
  send(dir, 1)
  append(dir, { type = 'finish', final = true })
  eq(run(dir, 100, nil, 1), { { 'FINISHED', 'FILE ' .. dir .. '/final.md' } })
end

T['during a batch, what comes after it waits for its last reply'] = function()
  local dir = H.tmpdir()
  send(dir, 1, 2)
  eq(run(dir, 100, {
    function() send(dir, 2) end, function() reply(dir, 'C1') end, function() end, function() reply(dir, 'C2') end,
  }, 1), batch_lines(dir, 2, 'C3'))
  -- Nothing left of it: a wait like any other.
  eq(run(dir, 100, nil, 1), batch_lines(dir, 2, 'C3'))
  reply(dir, 'C3')
  append(dir, { type = 'finish' })
  eq(run(dir, 100, nil, 1), FINISH)
end

T['during a batch, a finish that sent another batch is told at once too'] = function()
  local dir = H.tmpdir()
  send(dir, 1)
  send(dir, 2)
  append(dir, { type = 'finish' })
  eq(run(dir, 100, nil, 1), { { 'FINISHED' } })
end

T['during a batch, an earlier one without its replies is not handed out either'] = function()
  local dir = H.tmpdir()
  send(dir, 1)
  send(dir, 2)
  eq(run(dir, 100, { function() reply(dir, 'C2') end }, 2), batch_lines(dir, 1, 'C1'))
end

T['during a batch, closed and superseded end it as they end any wait'] = function()
  local dir = H.tmpdir()
  send(dir, 1)
  eq(run(dir, 100, { function() H.write(dir .. '/closed', '') end }, 1), CLOSED)
  dir = H.tmpdir()
  send(dir, 1)
  eq(run(dir, 100, { function() assert(files().take_lock(lock_in(dir))) end }, 1), SUPERSEDED)
end

T['a finish line without final names no file, even with a final.md there'] = function()
  local dir = H.tmpdir()
  H.write(dir .. '/final.md', 'left from a finish cut short')
  append(dir, { type = 'finish' })
  eq(run(dir, 100), FINISH)
end

T['closed comes before both'] = function()
  local dir = H.tmpdir()
  send(dir, 1)
  append(dir, { type = 'finish' })
  H.write(dir .. '/closed', '{}')
  eq(run(dir, 100), CLOSED)
  dir = H.tmpdir()
  eq(run(dir, 100, {
    function()
      send(dir, 1)
      H.write(dir .. '/closed', '{}')
    end,
  }), CLOSED)
end

T['a folder or a closed that cannot be looked for is an error'] = function()
  local dir = H.tmpdir()
  local real = vim.uv.fs_lstat
  MiniTest.finally(function() vim.uv.fs_lstat = real end)
  for _, refused in ipairs({ dir, dir .. '/closed' }) do
    vim.uv.fs_lstat = function(path)
      if path == refused then return nil, 'EACCES: permission denied', 'EACCES' end
      return real(path)
    end
    eq({ refused, run(dir, 100) }, { refused, { nil, 'EACCES: permission denied' } })
  end
end

T['an unfinished last line of the log is not an event'] = function()
  local dir = H.tmpdir()
  H.write(dir .. '/events.jsonl', '{"seq":1,"type":"finish"}')
  eq(run(dir, 100, {
    function() end,
    function() H.write(dir .. '/events.jsonl', '{"seq":1,"type":"finish"}\n') end,
  }), FINISH)
end

T['the batches are worked out again only when the log has another number of lines'] = function()
  local dir = H.tmpdir()
  local real, calls = batch().pending, 0
  MiniTest.finally(function() batch().pending = real end)
  batch().pending = function(...)
    calls = calls + 1
    return real(...)
  end
  eq(run(dir, 100, {
    function() end,
    function() append(dir, { type = 'other' }) end,
    function() end,
    function() append(dir, { type = 'finish' }) end,
  }), FINISH)
  eq(calls, 3)
end

T['a newer wait ends it'] = function()
  local dir = H.tmpdir()
  -- By the same process, so with the same id.
  eq(run(dir, 100, { function() assert(files().take_lock(lock_in(dir))) end }), SUPERSEDED)
  -- Also when a lock without a token is there.
  eq(run(dir, 100, {
    function() H.write(lock_in(dir), vim.json.encode({ version = 1, pid = vim.uv.os_getpid() })) end,
  }), SUPERSEDED)
  -- And before what is due.
  eq(run(dir, 100, {
    function()
      append(dir, { type = 'finish' })
      H.write(dir .. '/closed', '{}')
      assert(files().take_lock(lock_in(dir)))
    end,
  }), SUPERSEDED)
end

T['a newer wait that comes while the batches are worked out prints alone'] = function()
  local dir = H.tmpdir()
  send(dir, 1)
  local real, meanwhile = batch().pending, nil
  MiniTest.finally(function() batch().pending = real end)
  batch().pending = function(...)
    local list, err = real(...)
    meanwhile()
    return list, err
  end
  meanwhile = function() assert(files().take_lock(lock_in(dir))) end
  eq(run(dir, 100), SUPERSEDED)
  -- A lock that cannot be read any more is an error then too.
  meanwhile = function() H.write(lock_in(dir), 'x') end
  eq(run(dir, 100), { nil, lock_in(dir) .. ' is damaged: not a JSON object with a version' })
end

T['it takes the lock, whatever is there'] = function()
  local dir = H.tmpdir()
  for _, text in ipairs({ '', 'x', '{"version":9}', '{"version":1,"pid":1,"token":"a"}' }) do
    H.write(lock_in(dir), text)
    eq({ text, run(dir, 0) }, { text, NONE })
    local owner = files().lock_owner(lock_in(dir))
    eq({ text, owner.pid, #owner.token }, { text, vim.uv.os_getpid(), 32 })
  end
end

T['a lock that cannot be taken is an error'] = function()
  local real = vim.uv.random
  MiniTest.finally(function() vim.uv.random = real end)
  vim.uv.random = function() return nil, 'EIO: i/o error', 'EIO' end
  eq(run(H.tmpdir(), 100), { nil, 'no random bytes: EIO: i/o error' })
end

T['a closed session gets its lock too'] = function()
  local dir = H.tmpdir()
  H.write(dir .. '/closed', '{}')
  eq(run(dir, 0), CLOSED)
  eq(files().lock_owner(lock_in(dir)).pid, vim.uv.os_getpid())
end

T['a lock that goes away is not written again, and the wait goes on'] = function()
  local dir = H.tmpdir()
  eq(run(dir, 100, {
    function() vim.fn.delete(lock_in(dir)) end,
    function() eq(vim.uv.fs_lstat(lock_in(dir)), nil) end,
    function() send(dir, 1) end,
  }), batch_lines(dir, 1, 'C1'))
  eq(vim.uv.fs_lstat(lock_in(dir)), nil)
end

T['a lock that cannot be read ends it'] = function()
  for _, text in ipairs({ 'x', '{"version":9}', '{"version":1,"pid":1,"token":3}' }) do
    local dir = H.tmpdir()
    local lines, err = unpack(run(dir, 100, { function() H.write(lock_in(dir), text) end }), 1, 2)
    eq({ text, lines, vim.startswith(err, lock_in(dir) .. ' ') }, { text, nil, true })
  end
end

T['the time of the lock is renewed when it is a minute old'] = function()
  local dir = H.tmpdir()
  local function age(seconds)
    local at = os.time() - seconds
    assert(vim.uv.fs_utime(lock_in(dir), at, at))
    return at
  end
  local function time() return vim.uv.fs_lstat(lock_in(dir)).mtime.sec end
  local old, real = nil, vim.uv.fs_utime
  MiniTest.finally(function() vim.uv.fs_utime = real end)
  eq(run(dir, 100, {
    function() age(120) end,
    function()
      eq(os.time() - time() < 10, true)
      old = age(30)
    end,
    function()
      eq(time(), old)
      old = age(120)
      vim.uv.fs_utime = function() return nil, 'EPERM: operation not permitted', 'EPERM' end
    end,
    function()
      eq(time(), old)
      append(dir, { type = 'finish' })
    end,
  }), FINISH)
end

T['a session folder that goes away ends it'] = function()
  local dir = H.tmpdir() .. '/s'
  vim.fn.mkdir(dir)
  eq(run(dir, 100, { function() vim.fn.delete(dir, 'rf') end }), { nil, dir .. ' is gone' })
end

T['damage ends it'] = function()
  local dir = H.tmpdir()
  send(dir, 1)
  H.write(dir .. '/batches/1.json', 'x')
  eq(run(dir, 100), { nil, dir .. '/batches/1.json is damaged: not a JSON object with a version' })
  dir = H.tmpdir()
  append(dir, { type = 'finish' })
  H.write(dir .. '/events.jsonl', H.read(dir .. '/events.jsonl') .. 'x\n')
  eq(run(dir, 100), { nil, dir .. '/events.jsonl is damaged: line 2 is not an event' })
  dir = H.tmpdir()
  vim.fn.mkdir(dir .. '/events.jsonl')
  eq(run(dir, 100), { nil, dir .. '/events.jsonl is not a regular file' })
end

T['a look that fails is made once more'] = function()
  -- A reader can meet the log while an append cuts a half line off.
  local dir = H.tmpdir()
  append(dir, { type = 'finish' })
  local real, calls, bad = events().read, 0, 0
  MiniTest.finally(function() events().read = real end)
  events().read = function(...)
    calls = calls + 1
    if calls <= bad then return {}, 1, 'damaged ' .. calls end
    return real(...)
  end
  bad = 1
  eq(run(dir, 100), FINISH)
  calls, bad = 0, 2
  eq(run(dir, 100), { nil, 'damaged 2' })
  eq(calls, 2)
end

T['session.json is not read'] = function()
  local dir = H.tmpdir()
  H.write(dir .. '/session.json', '{"version":99}')
  eq(run(dir, 0), NONE)
end

T['SIGINT ends it, at once, with the exit code'] = function()
  local real_signal, real_wait, name, handler = vim.uv.new_signal, vim.wait, nil, nil
  MiniTest.finally(function() vim.uv.new_signal, vim.wait = real_signal, real_wait end)
  vim.uv.new_signal = function()
    return { close = function() end, start = function(_, given, fn) name, handler = given, fn end }
  end
  vim.wait = function(_, stopped)
    eq(stopped(), false)
    handler()
    eq(stopped(), true)
  end
  eq({ W().run(H.tmpdir(), 100) }, { nil, nil, 130 })
  eq(name, 'sigint')
end

T['it leaves no signal handler behind'] = function()
  local real, open = vim.uv.new_signal, {}
  MiniTest.finally(function() vim.uv.new_signal = real end)
  vim.uv.new_signal = function()
    local handle = real()
    table.insert(open, handle)
    return handle
  end
  eq(run(H.tmpdir(), 0), NONE)
  local dir = H.tmpdir()
  H.write(dir .. '/events.jsonl', 'x\n')
  run(dir, 0)
  eq(#open, 2)
  for _, handle in ipairs(open) do eq(handle:is_closing(), true) end
end

T['the command'] = MiniTest.new_set()

-- Runs the tool in `dir`; returns its exit code, its output and its error
-- text.
local function tool(dir, ...)
  local res = H.run({ H.tool, ... }, { cwd = dir })
  return res.code, res.stdout, res.stderr
end

-- A repository with a session; returns its top folder, the id of the session
-- and its folder.
local function started()
  local top = H.repo()
  H.write(top .. '/a.txt', 'one\n')
  local _, out = tool(top, 'start')
  local id = out:match('^SESSION (%S+)\n')
  return top, id, top .. '/.agent-review/' .. id
end

-- Starts a wait of `seconds` in `top`, and returns once it has the lock of
-- the session in `dir`: the process, and its environment.
local function waiting(top, dir, seconds)
  local before = vim.uv.fs_lstat(lock_in(dir)) and H.read(lock_in(dir))
  local env = H.env()
  local process = vim.system({ H.tool, 'wait', '--timeout', tostring(seconds) }, {
    cwd = top, text = true, clear_env = true, timeout = 10000,
    env = require('agent_review.process_env').exact(env),
  })
  eq(vim.wait(5000, function()
    return vim.uv.fs_lstat(lock_in(dir)) ~= nil and H.read(lock_in(dir)) ~= before
  end, 10), true)
  return process, env
end

T['the command']['--timeout 0 prints none at once, and 1 after a second'] = function()
  local top = started()
  eq({ tool(top, 'wait', '--timeout', '0') }, { 0, 'EVENT none\n', '' })
  local from = vim.uv.hrtime()
  eq({ tool(top, 'wait', '--timeout', '1') }, { 0, 'EVENT none\n', '' })
  local seconds = (vim.uv.hrtime() - from) / 1e9
  eq({ seconds >= 1, seconds < 5 }, { true, true })
end

T['the command']['prints a batch that is sent while it blocks'] = function()
  local top, _, dir = started()
  local process = waiting(top, dir, 9)
  send(dir, 1, 2)
  local res = process:wait()
  eq({ res.code, res.stdout, res.stderr }, { 0, table.concat(batch_lines(dir, 1, 'C1 C2')[1], '\n') .. '\n', '' })
end

T['the command']['a second one ends the first'] = function()
  local top, _, dir = started()
  local first = waiting(top, dir, 9)
  local second = waiting(top, dir, 9)
  local res = first:wait()
  eq({ res.code, res.stdout, res.stderr }, { 0, 'EVENT superseded\n', '' })
  append(dir, { type = 'finish' })
  eq(second:wait().stdout, 'EVENT finish\n')
end

T['the command']['a signal ends it, and no socket is left'] = function()
  local top, _, dir = started()
  for _, name in ipairs({ 'sigint', 'sigterm' }) do
    local process, env = waiting(top, dir, 9)
    local from = vim.uv.hrtime()
    process:kill(name)
    local res = process:wait()
    eq({ name, (vim.uv.hrtime() - from) / 1e9 < 5, res.stdout }, { name, true, '' })
    if name == 'sigint' then eq(res.code, vim.fn.has('nvim-0.12') == 1 and 1 or 130) end
    eq({ name, H.ls(env.XDG_RUNTIME_DIR) }, { name, {} })
  end
end

T['the command']['--during waits through the batch it names, and is refused when it is no number'] = function()
  local top, _, dir = started()
  send(dir, 1)
  eq({ tool(top, 'wait', '--timeout', '0') }, { 0, table.concat(batch_lines(dir, 1, 'C1')[1], '\n') .. '\n', '' })
  eq({ tool(top, 'wait', '--timeout', '0', '--during', '1') }, { 0, 'EVENT none\n', '' })
  for _, bad in ipairs({ '0', 'x', '1.5' }) do
    local code, out, err = tool(top, 'wait', '--during', bad)
    eq({ bad, code, out, err:match('^[^\n]*') }, { bad, 1, '', 'agent-review: wait: --during is the number of a batch' })
  end
end

T['the command']['finds the session'] = function()
  local top, id, dir = started()
  eq({ tool(H.tmpdir(), 'wait', '--timeout', '0', '--repo', top, '--session', id) }, { 0, 'EVENT none\n', '' })
  eq({ tool(top, 'wait', '--timeout', '0', '--session', '20200101-000000') },
    { 1, '', "agent-review: no review session '20200101-000000' in " .. top .. '\n' })
  -- Without --session the newest, in any state.
  H.write(dir .. '/closed', '{}')
  eq({ tool(top, 'wait') }, { 0, 'EVENT closed\n', '' })
  local other = H.repo()
  eq({ tool(other, 'wait') }, { 1, '', 'agent-review: no review session in ' .. other .. '\n' })
  eq((tool(H.tmpdir(), 'wait')), 1)
end

T['the command']['an error is exit 1 with the reason'] = function()
  local top, _, dir = started()
  H.write(dir .. '/events.jsonl', 'x\n')
  eq({ tool(top, 'wait') }, { 1, '', 'agent-review: ' .. dir .. '/events.jsonl is damaged: line 1 is not an event\n' })
end

T['the command']['a --timeout that is not a whole number of seconds is refused'] = function()
  local top = started()
  for _, value in ipairs({ '-1', '1.5', 'x', '10000000', '', '1e3', '0x10', ' 1' }) do
    local code, out, err = tool(top, 'wait', '--timeout', value)
    eq({ value, code, out, err:find('\n       agent-review wait [--session <id>] ', 1, true) ~= nil },
      { value, 1, '', true })
  end
  local code, _, err = tool(top, 'wait', 'x')
  eq({ code, err:find("wait: unknown argument 'x'", 1, true) ~= nil }, { 1, true })
end

T['the command']['waits 600 seconds unless told, and 9,999,999 at most'] = function()
  local top = started()
  local real, given = W().run, {}
  MiniTest.finally(function() W().run = real end)
  W().run = function(_, timeout)
    table.insert(given, timeout)
    return {}
  end
  local cli = require('agent_review.cli')
  eq(cli.main({ 'wait', '--repo', top }), 0)
  eq(cli.main({ 'wait', '--repo', top, '--timeout', '9999999' }), 0)
  eq(given, { 600, 9999999 })
end

T['the command']['NEXT of a review still open runs as printed, from any folder'] = function()
  local top = vim.uv.fs_realpath(H.tmpdir()) .. "/it's a"
  assert(vim.uv.fs_rename(H.repo(), top))
  H.write(top .. '/a.txt', 'one\n')
  local id = select(2, tool(top, 'start')):match('^SESSION (%S+)\n')
  -- A draft keeps it open: start would close a review that holds nothing.
  assert(require('agent_review.store').add(top .. '/.agent-review/' .. id, {
    kind = 'change', side = 'new', path = 'a.txt', line = 1, line_end = 1,
    anchor = { before = {}, lines = { 'one' }, after = {} }, body = 'Why?',
  }))
  local res = H.run({ H.tool, 'start' }, { cwd = top })
  eq(res.code, 3)
  local next_line = res.stdout:match('\nNEXT ([^\n]*)\n$')
  eq(vim.startswith(next_line, "'" .. H.tool .. "' wait "), true)
  local run = H.run({ 'sh', '-c', next_line .. ' --timeout 0' }, { cwd = H.tmpdir() })
  eq({ run.code, run.stdout, run.stderr }, { 0, 'EVENT none\n', '' })
end

T['the command']['NEXT of start --repo runs as printed, from any folder'] = function()
  local parent = vim.uv.fs_realpath(H.tmpdir())
  assert(vim.uv.fs_rename(H.repo(), parent .. "/it's a"))
  H.write(parent .. "/it's a/a.txt", 'one\n')
  local _, out = tool(parent, 'start', '--repo', "it's a")
  local next_line = out:match('\nNEXT ([^\n]*)\n$')
  eq(vim.startswith(next_line, "'" .. H.tool .. "' wait "), true)
  local res = H.run({ 'sh', '-c', next_line .. ' --timeout 0' }, { cwd = H.tmpdir() })
  eq({ res.code, res.stdout, res.stderr }, { 0, 'EVENT none\n', '' })
end

return T
