-- The command `status` (lua/agent_review/cli.lua).
local H = dofile('tests/helpers.lua')
local eq = MiniTest.expect.equality

local function store() return require('agent_review.store') end
local function events() return require('agent_review.events') end

local T = MiniTest.new_set()

-- Runs the tool in `dir`; returns its exit code, its output and its error
-- text.
local function tool(dir, ...)
  local res = H.run({ H.tool, ... }, { cwd = dir })
  return res.code, res.stdout, res.stderr
end

-- A repository with a session; returns its top folder, the folder of the
-- session and its id. `args` go to start.
local function started(...)
  local top = H.repo()
  H.write(top .. '/a.txt', 'one\n')
  H.git(top, 'add', '-A')
  local _, out = tool(top, 'start', ...)
  local id = out:match('^SESSION (%S+)\n')
  return top, top .. '/.agent-review/' .. id, id
end

-- Adds `count` drafts to the session in `dir`; returns their ids.
local function add(dir, count)
  local ids = {}
  for i = 1, count do
    ids[i] = assert(store().add(dir, {
      kind = 'change', side = 'new', path = 'a.txt', line = 1, line_end = 1,
      anchor = { before = {}, lines = { 'one' }, after = {} }, body = 'Why?',
    }))
  end
  return ids
end

-- Sends the comments `ids` as batch `n`.
local function send(dir, n, ids)
  local list = vim.tbl_filter(function(c) return vim.list_contains(ids, c.id) end, store().load(dir).comments)
  assert(require('agent_review.batch').write(dir, n, list, require('agent_review.session').load(dir)))
  assert(store().mark_sent(dir, ids, n))
  assert(events().append(dir, { type = 'batch', n = n }))
end

local function answer(dir, id)
  assert(require('agent_review.reply').write(dir, { comment = id, verdict = 'fixed', body = 'Done.', files = {} }))
end

-- Runs status in this process, with the clock held at `now`; returns its exit
-- code and its output lines.
local function status(top, now)
  local time, stdout, out = os.time, io.stdout, {}
  MiniTest.finally(function() os.time, io.stdout = time, stdout end)
  os.time = function() return now or time() end
  io.stdout = { write = function(_, ...) table.insert(out, table.concat({ ... })) end }
  local ok, code = pcall(require('agent_review.cli').main, { 'status', '--repo', top })
  os.time, io.stdout = time, stdout
  if not ok then error(code) end
  return code, vim.split(table.concat(out), '\n', { trimempty = true })
end

-- What status says on the line that starts with `keyword`.
local function line(top, keyword, now)
  local code, out = status(top, now)
  eq({ code, #out }, { 0, 7 })
  for _, text in ipairs(out) do
    local value = text:match('^' .. keyword .. ' (.+)$')
    if value then return value end
  end
end

local function lines(...) return table.concat({ ... }, '\n') .. '\n' end

T['a new session'] = function()
  local top, _, id = started()
  eq({ tool(top, 'status') }, { 0, lines('SESSION ' .. id, 'MODE worktree', 'STATE open', 'DRAFTS 0',
    'UNANSWERED none', 'NVIM never', 'WAIT never'), '' })
end

T['everything there is to say'] = function()
  local top, dir, id = started('--staged')
  send(dir, 1, add(dir, 2))
  add(dir, 1)
  H.write(dir .. '/nvim.lock', '{"version":1,"pid":1}')
  H.write(dir .. '/wait.lock', '{"version":1,"pid":1}')
  local at = os.time() - 1000
  assert(vim.uv.fs_utime(dir .. '/nvim.lock', at, at))
  assert(vim.uv.fs_utime(dir .. '/wait.lock', at - 5, at - 5))
  local code, out = status(top, at + 20)
  eq({ code, out }, { 0, { 'SESSION ' .. id, 'MODE staged', 'STATE open', 'DRAFTS 1', 'UNANSWERED C1 C2',
    'NVIM seen 20 seconds ago', 'WAIT seen 25 seconds ago' } })
end

T['the drafts and the comments without a reply, oldest batch first'] = function()
  local top, dir = started()
  local first, second = add(dir, 3), add(dir, 2)
  -- The later comments are sent first.
  send(dir, 1, second)
  send(dir, 2, first)
  eq({ line(top, 'DRAFTS'), line(top, 'UNANSWERED') }, { '0', 'C4 C5 C1 C2 C3' })
  add(dir, 2)
  answer(dir, 'C2')
  answer(dir, 'C4')
  eq({ line(top, 'DRAFTS'), line(top, 'UNANSWERED') }, { '2', 'C5 C1 C3' })
  for _, id in ipairs({ 'C5', 'C1', 'C3' }) do answer(dir, id) end
  eq({ line(top, 'DRAFTS'), line(top, 'UNANSWERED') }, { '2', 'none' })
  eq((tool(top, 'status')), 0)
end

T['the mode of a branch review'] = function()
  local top = H.repo()
  H.write(top .. '/a.txt', 'one\n')
  H.commit_all(top)
  H.write(top .. '/a.txt', 'two\n')
  eq((tool(top, 'start', '--base', 'main')), 0)
  eq(line(top, 'MODE'), 'branch')
end

T['each state of a session'] = function()
  local top, dir = started()
  eq(line(top, 'STATE'), 'open')
  assert(events().append(dir, { type = 'finish' }))
  eq(line(top, 'STATE'), 'finished')
  assert(require('agent_review.session').close(dir))
  eq(line(top, 'STATE'), 'closed')
end

T['when the owner of each lock was last seen'] = function()
  local top, dir = started()
  local gone = vim.system({ 'true' })
  gone:wait()
  local now = os.time()
  for keyword, name in pairs({ NVIM = 'nvim.lock', WAIT = 'wait.lock' }) do
    local path = dir .. '/' .. name
    eq({ keyword, line(top, keyword, now) }, { keyword, 'never' })
    for _, pid in ipairs({ vim.uv.os_getpid(), gone.pid }) do
      H.write(path, vim.json.encode({ version = 1, pid = pid }))
      for seconds, said in pairs({ [130] = 130, [0] = 0, [1] = 1, [200000] = 200000, [-30] = 0 }) do
        assert(vim.uv.fs_utime(path, now - seconds, now - seconds))
        eq({ keyword, seconds, line(top, keyword, now) }, { keyword, seconds, ('seen %d seconds ago'):format(said) })
      end
    end
    -- The other line is not this lock's.
    eq(line(top, keyword == 'NVIM' and 'WAIT' or 'NVIM', now), 'never')
    vim.fn.delete(path)
  end
end

T['a lock that Neovim gave up was released, not seen'] = function()
  local top, dir = started()
  local now = os.time()
  for released, word in pairs({ [true] = 'released', [false] = 'seen' }) do
    H.write(dir .. '/nvim.lock', vim.json.encode({ version = 1, pid = 1, released = released }))
    assert(vim.uv.fs_utime(dir .. '/nvim.lock', now - 67, now - 67))
    eq(line(top, 'NVIM', now), word .. ' 67 seconds ago')
  end
end

T['a wait that is over was seen'] = function()
  local top = started()
  eq((tool(top, 'wait', '--timeout', '0')), 0)
  local _, out = tool(top, 'status')
  eq(out:match('\nNVIM never\nWAIT seen %d seconds ago\n$') ~= nil, true)
end

T['a file that cannot be read is an error that names it, and nothing else is said'] = function()
  local top, dir = started()
  send(dir, 1, add(dir, 1))
  add(dir, 1)
  H.write(dir .. '/nvim.lock', '{"version":1,"pid":1}')
  H.write(dir .. '/wait.lock', '{"version":1,"pid":1}')
  for _, name in ipairs({
    'session.json', 'comments.json', 'events.jsonl', 'batches/1.json', 'nvim.lock', 'wait.lock',
  }) do
    local path = dir .. '/' .. name
    local before = H.read(path)
    for _, text in ipairs(name == 'events.jsonl' and { 'x\n' } or { 'x', '{"version":99}' }) do
      H.write(path, text)
      local code, out, err = tool(top, 'status')
      eq({ name, text, code, out, vim.startswith(err, 'agent-review: ' .. path .. ' ') }, { name, text, 1, '', true })
      eq({ name, select(2, err:gsub('\n', '')) }, { name, 1 })
    end
    H.write(path, before)
  end
  eq((tool(top, 'status')), 0)
end

T['finds the session'] = function()
  local top, _, old = started()
  local _, out = tool(top, 'start', '--replace')
  local new = out:match('^SESSION (%S+)\n')
  -- Without --session the newest, in any state.
  eq(select(2, tool(top, 'status')):match('^SESSION (%S+)\n'), new)
  assert(require('agent_review.session').close(top .. '/.agent-review/' .. new))
  eq(select(2, tool(top, 'status')):match('^SESSION (%S+)\n'), new)
  eq(select(2, tool(H.tmpdir(), 'status', '--repo', top, '--session', old)):match('^SESSION (%S+)\n.*\nSTATE closed\n'),
    old)
  -- The id is the one that --session takes, whatever session.json says.
  H.write(top .. '/.agent-review/' .. old .. '/session.json', '{"version":1,"id":"other","mode":"worktree"}')
  eq(select(2, tool(top, 'status', '--session', old)):match('^SESSION (%S+)\n'), old)
  eq({ tool(top, 'status', '--session', '20200101-000000') },
    { 1, '', "agent-review: no review session '20200101-000000' in " .. top .. '\n' })
  local other = H.repo()
  eq({ tool(other, 'status') }, { 1, '', 'agent-review: no review session in ' .. other .. '\n' })
  local code, said, err = tool(H.tmpdir(), 'status')
  eq({ code, said, vim.startswith(err, 'agent-review: git cannot use .: ') }, { 1, '', true })
end

T['bad arguments exit 1 with the usage'] = function()
  local top = started()
  for message, args in pairs({
    ["unknown argument 'x'"] = { 'x' },
    ["unknown argument '--timeout'"] = { '--timeout', '1' },
    ['--session needs a value'] = { '--session' },
    ['--repo is given twice'] = { '--repo', '.', '--repo', '.' },
  }) do
    local code, out, err = tool(top, 'status', unpack(args))
    eq({ message, code, out, vim.startswith(err, ('agent-review: status: %s\nusage: agent-review'):format(message)) },
      { message, 1, '', true })
    eq(err:find('\n       agent-review status [--session <id>] [--repo <path>]\n', 1, true) ~= nil, true)
  end
end

T['nothing is written'] = function()
  local top, dir = started()
  send(dir, 1, add(dir, 1))
  answer(dir, 'C1')
  H.write(dir .. '/wait.lock', '{"version":1,"pid":1}')
  -- Every file, with its text and time.
  local function all()
    local found = {}
    for _, path in ipairs(vim.fn.globpath(dir, '**', true, true)) do
      local stat = vim.uv.fs_lstat(path)
      found[path] = { stat.type == 'file' and H.read(path), stat.mtime.sec, stat.mtime.nsec }
    end
    return found
  end
  local before = all()
  eq(before[dir .. '/replies/C1.json'] ~= nil, true)
  eq((tool(top, 'status')), 0)
  eq(all(), before)
end

return T
