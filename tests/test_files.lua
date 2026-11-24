-- Reading and writing the session files (lua/agent_review/files.lua).
local H = dofile('tests/helpers.lua')
local eq = MiniTest.expect.equality

local function F() return require('agent_review.files') end

local T = MiniTest.new_set()

T['read_json'] = MiniTest.new_set()

T['read_json']['reads an object, null as nil'] = function()
  local path = H.tmpdir() .. '/a.json'
  H.write(path, '{"version":1,"a":null,"b":[1]}')
  eq({ F().read_json(path, 1) }, { { version = 1, b = { 1 } } })
end

T['read_json']['a missing file is nil without an error'] = function()
  eq({ F().read_json(H.tmpdir() .. '/none.json', 1) }, {})
end

T['read_json']['a newer version is refused, naming the copy to update'] = function()
  local path = H.tmpdir() .. '/a.json'
  H.write(path, '{"version":2}')
  local data, err = F().read_json(path, 1)
  eq(data, nil)
  for _, part in ipairs({ path, 'version 2', 'update the copy of agent-review in ' .. H.root }) do
    eq({ part, err:find(part, 1, true) ~= nil }, { part, true })
  end
end

T['read_json']['what is not an object with a version is an error naming the file'] = function()
  local path = H.tmpdir() .. '/a.json'
  for _, text in ipairs({ '', '{"version":1', '3', 'null', '[]', '{}', '{"version":"1"}', '{"version":0}',
    '{"version":1.5}', '{"version":NaN}' }) do
    H.write(path, text)
    local data, err = F().read_json(path, 1)
    eq({ text, data, type(err) }, { text, nil, 'string' })
    eq({ text, err:find(path, 1, true) ~= nil }, { text, true })
  end
end

T['read_json']['a FIFO, a folder, a link or a file that may not be read is an error, not a hang'] = function()
  local dir = H.tmpdir()
  eq(vim.system({ 'mkfifo', dir .. '/fifo' }):wait().code, 0)
  vim.fn.mkdir(dir .. '/folder')
  vim.uv.fs_symlink('/dev/zero', dir .. '/device')
  H.write(dir .. '/target', '{"version":1}')
  vim.uv.fs_symlink(dir .. '/target', dir .. '/link')
  H.write(dir .. '/secret', '{"version":1}')
  vim.uv.fs_chmod(dir .. '/secret', 0)
  -- Run apart, and killed if it hangs.
  local script = H.tmpdir() .. '/read.lua'
  H.write(script, [[
    vim.opt.runtimepath:prepend(_G.arg[1])
    local data, err = require('agent_review.files').read_json(_G.arg[2], 1)
    io.stdout:write(tostring(data), ' ', err or 'no error')
  ]])
  local reasons = { fifo = 'is not a regular file', folder = 'is not a regular file', device = 'is not a regular file',
    link = 'is not a regular file' }
  -- Below a file there can be no file: not the same as a missing one.
  H.write(dir .. '/plain', 'x')
  reasons['plain/a.json'] = 'ENOTDIR'
  -- Root may read any file.
  if vim.uv.getuid() ~= 0 then reasons.secret = 'ermission denied' end
  for name, reason in pairs(reasons) do
    local path = dir .. '/' .. name
    local job = vim.system({ vim.v.progpath, '--clean', '-l', script, H.root, path }, { text = true })
    local res = job:wait(5000)
    eq({ name, vim.startswith(res.stdout or '', 'nil '), res.stdout:find(path, 1, true) ~= nil,
      res.stdout:find(reason, 1, true) ~= nil }, { name, true, true, true })
  end
end

T['write_atomic'] = MiniTest.new_set()

T['write_atomic']['writes and replaces a file, and leaves no other file'] = function()
  local dir = H.tmpdir()
  eq(F().write_atomic(dir .. '/a', 'one'), true)
  eq(F().write_atomic(dir .. '/a', 'two\0\n'), true)
  eq(H.read(dir .. '/a'), 'two\0\n')
  eq(H.ls(dir), { 'a' })
end

T['write_atomic']['a failure is an error, and leaves no other file'] = function()
  local dir = H.tmpdir()
  local ok, err = F().write_atomic(dir .. '/none/a', 'x')
  eq({ ok, type(err) }, { nil, 'string' })
  -- A folder in the place of the file: the rename fails.
  vim.fn.mkdir(dir .. '/a')
  ok, err = F().write_atomic(dir .. '/a', 'x')
  eq({ ok, type(err) }, { nil, 'string' })
  eq(H.ls(dir), { 'a' })
end

T['write_atomic']['does not write through a link left at its temporary name'] = function()
  local dir, outside = H.tmpdir(), H.tmpdir() .. '/outside'
  H.write(outside, 'kept')
  vim.uv.fs_symlink(outside, ('%s/a.%d.tmp'):format(dir, vim.uv.os_getpid()))
  eq(F().write_atomic(dir .. '/a', 'new'), true)
  eq({ H.read(outside), H.read(dir .. '/a'), vim.uv.fs_lstat(dir .. '/a').type }, { 'kept', 'new', 'file' })
  eq(H.ls(dir), { 'a' })
end

T['complete_lines'] = MiniTest.new_set()

T['complete_lines']['leaves out a last line with no newline yet'] = function()
  local path = H.tmpdir() .. '/log'
  eq(F().complete_lines(path), {})
  H.write(path, '')
  eq(F().complete_lines(path), {})
  H.write(path, 'one\ntwo\n')
  eq(F().complete_lines(path), { 'one', 'two' })
  H.write(path, 'one\ntwo')
  eq(F().complete_lines(path), { 'one' })
end

T['complete_lines']['a file that cannot be read is an error, not an empty one'] = function()
  local dir = H.tmpdir()
  eq({ F().complete_lines(dir) }, { nil, dir .. ' is not a regular file' })
end

T['lock_owner'] = MiniTest.new_set()

T['lock_owner']['no lock is nil without an error'] = function()
  eq({ F().lock_owner(H.tmpdir() .. '/nvim.lock') }, {})
end

T['lock_owner']['tells a live process from one that is gone'] = function()
  local path = H.tmpdir() .. '/nvim.lock'
  H.write(path, vim.json.encode({ version = 1, pid = vim.uv.os_getpid(), address = '/a' }))
  vim.uv.fs_utime(path, 1000, 1000)
  eq(F().lock_owner(path), { pid = vim.uv.os_getpid(), address = '/a', alive = true, time = 1000 })
  -- Process 1 belongs to root, so signalling it is refused (unless the
  -- tests run as root).
  H.write(path, vim.json.encode({ version = 1, pid = 1 }))
  eq(F().lock_owner(path).alive, true)
  local gone = vim.system({ 'true' })
  gone:wait()
  H.write(path, vim.json.encode({ version = 1, pid = gone.pid }))
  eq(F().lock_owner(path).alive, false)
end

T['lock_owner']['a lock without a process id is an error'] = function()
  local path = H.tmpdir() .. '/nvim.lock'
  for _, pid in ipairs({ 0, -1, 1.5, 'x', 2 ^ 31, 2 ^ 32, 1e300 }) do
    H.write(path, vim.json.encode({ version = 1, pid = pid }))
    local owner, err = F().lock_owner(path)
    eq({ pid, owner, type(err) }, { pid, nil, 'string' })
  end
end

T['lock_owner']['an address that is not text is an error'] = function()
  local path = H.tmpdir() .. '/nvim.lock'
  H.write(path, vim.json.encode({ version = 1, pid = 1, address = { 1 } }))
  local owner, err = F().lock_owner(path)
  eq({ owner, type(err) }, { nil, 'string' })
end

return T
