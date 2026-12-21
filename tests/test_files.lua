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

-- Replaces vim.uv.fs_fsync and fs_close for this case: each call goes in
-- `calls` as 'sync' or 'close', and a sync gives what `sync` returns, by
-- default what the real one does.
local function recorded(sync)
  local real_sync, real_close, calls = vim.uv.fs_fsync, vim.uv.fs_close, {}
  MiniTest.finally(function() vim.uv.fs_fsync, vim.uv.fs_close = real_sync, real_close end)
  vim.uv.fs_fsync = function(fd)
    table.insert(calls, 'sync')
    if sync then return sync() end
    return real_sync(fd)
  end
  vim.uv.fs_close = function(fd)
    table.insert(calls, 'close')
    return real_close(fd)
  end
  return calls
end

T['write_atomic']['waits until the disk has the file before it closes and renames it'] = function()
  local dir = H.tmpdir()
  local calls = recorded()
  eq(F().write_atomic(dir .. '/a', 'one'), true)
  eq({ calls, H.read(dir .. '/a') }, { { 'sync', 'close' }, 'one' })
end

T['write_atomic']['a wait for the disk that fails is an error; the file stays as it was, and no other file is left'] = function()
  local dir = H.tmpdir()
  H.write(dir .. '/a', 'old')
  local calls = recorded(function() return nil, 'EIO: i/o error', 'EIO' end)
  eq({ F().write_atomic(dir .. '/a', 'new') }, { nil, 'cannot write ' .. dir .. '/a: EIO: i/o error' })
  eq({ calls, H.read(dir .. '/a'), H.ls(dir) }, { { 'sync', 'close' }, 'old', { 'a' } })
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

T['append_line'] = MiniTest.new_set()

T['append_line']['makes the file, then adds to it'] = function()
  local path = H.tmpdir() .. '/log'
  eq({ F().append_line(path, 'one') }, { true })
  eq({ F().append_line(path, 'two') }, { true })
  eq(H.read(path), 'one\ntwo\n')
end

T['append_line']['cuts off an unfinished last line first'] = function()
  local path = H.tmpdir() .. '/log'
  for before, after in pairs({
    [''] = 'new\n',
    ['half'] = 'new\n',
    ['\nhalf'] = '\nnew\n',
    ['one\n'] = 'one\nnew\n',
    ['one\ntwo\nhalf'] = 'one\ntwo\nnew\n',
    -- The half line may be the longer one.
    ['one\n' .. ('x'):rep(100)] = 'one\nnew\n',
  }) do
    H.write(path, before)
    eq({ before, F().append_line(path, 'new') }, { before, true })
    eq({ before, H.read(path) }, { before, after })
  end
end

T['append_line']['a write that fails leaves the whole lines that were there'] = function()
  local path = H.tmpdir() .. '/log'
  local write, calls = vim.uv.fs_write, 0
  MiniTest.finally(function() vim.uv.fs_write = write end)
  -- Half of the text is written, and then nothing more: a disk that fills.
  vim.uv.fs_write = function(fd, data, offset)
    calls = calls + 1
    if calls == 1 then return write(fd, data:sub(1, 2), offset) end
    return nil, 'ENOSPC: no space left on device', 'ENOSPC'
  end
  local close, closed = vim.uv.fs_close, 0
  MiniTest.finally(function() vim.uv.fs_close = close end)
  vim.uv.fs_close = function(fd)
    closed = closed + 1
    return close(fd)
  end
  for _, before in ipairs({ 'one\n', 'one\nhalf' }) do
    H.write(path, before)
    calls, closed = 0, 0
    eq({ F().append_line(path, 'new') }, { nil, 'cannot write ' .. path .. ': ENOSPC: no space left on device' })
    eq({ before, calls, closed, H.read(path) }, { before, 2, 1, 'one\n' })
  end
end

T['append_line']['a text written in parts is written whole'] = function()
  local path = H.tmpdir() .. '/log'
  local write = vim.uv.fs_write
  MiniTest.finally(function() vim.uv.fs_write = write end)
  vim.uv.fs_write = function(fd, data, offset) return write(fd, data:sub(1, 2), offset) end
  H.write(path, 'one\n')
  eq({ F().append_line(path, 'a longer line') }, { true })
  eq(H.read(path), 'one\na longer line\n')
end

T['append_line']['a file read in parts keeps its whole lines'] = function()
  local path = H.tmpdir() .. '/log'
  local read = vim.uv.fs_read
  MiniTest.finally(function() vim.uv.fs_read = read end)
  -- As few bytes at a time as a read may give.
  vim.uv.fs_read = function(fd, size, offset) return read(fd, math.min(size, 5), offset) end
  H.write(path, 'one\ntwo\nthree\nhalf')
  eq({ F().append_line(path, 'new') }, { true })
  eq(H.read(path), 'one\ntwo\nthree\nnew\n')
end

T['append_line']['a file that cannot be read is an error, and stays as it is'] = function()
  local path = H.tmpdir() .. '/log'
  local read = vim.uv.fs_read
  MiniTest.finally(function() vim.uv.fs_read = read end)
  vim.uv.fs_read = function(fd, _, offset)
    if offset == 0 then return read(fd, 5, 0) end
    return nil, 'EIO: i/o error', 'EIO'
  end
  H.write(path, 'one\ntwo\nhalf')
  eq({ F().append_line(path, 'new') }, { nil, 'cannot write ' .. path .. ': EIO: i/o error' })
  eq(H.read(path), 'one\ntwo\nhalf')
end

T['append_line']['a half line that cannot be cut off is an error'] = function()
  local path = H.tmpdir() .. '/log'
  local truncate = vim.uv.fs_ftruncate
  MiniTest.finally(function() vim.uv.fs_ftruncate = truncate end)
  vim.uv.fs_ftruncate = function() return nil, 'EIO: i/o error', 'EIO' end
  H.write(path, 'one\nhalf')
  eq({ F().append_line(path, 'new') }, { nil, 'cannot write ' .. path .. ': EIO: i/o error' })
  eq(H.read(path), 'one\nhalf')
end

T['append_line']['a line that was written whole stays, even when closing fails'] = function()
  local path = H.tmpdir() .. '/log'
  local close = vim.uv.fs_close
  MiniTest.finally(function() vim.uv.fs_close = close end)
  vim.uv.fs_close = function(fd)
    close(fd)
    return nil, 'EIO: i/o error', 'EIO'
  end
  eq({ F().append_line(path, 'new') }, { nil, 'cannot write ' .. path .. ': EIO: i/o error' })
  eq(H.read(path), 'new\n')
end

T['append_line']['waits until the disk has the line before it closes the file'] = function()
  local path = H.tmpdir() .. '/log'
  H.write(path, 'one\n')
  local calls = recorded()
  eq({ F().append_line(path, 'new') }, { true })
  eq({ calls, H.read(path) }, { { 'sync', 'close' }, 'one\nnew\n' })
end

T['append_line']['a line that was written whole stays, even when the wait for the disk fails'] = function()
  local path = H.tmpdir() .. '/log'
  local calls = recorded(function() return nil, 'EIO: i/o error', 'EIO' end)
  eq({ F().append_line(path, 'new') }, { nil, 'cannot write ' .. path .. ': EIO: i/o error' })
  eq({ calls, H.read(path) }, { { 'sync', 'close' }, 'new\n' })
end

T['a storage that cannot be waited for: what was written counts as done'] = MiniTest.new_set({
  parametrize = { { 'EINVAL' }, { 'EROFS' }, { 'ENOTSUP' }, { 'ENOSYS' } },
})
T['a storage that cannot be waited for: what was written counts as done']['on'] = function(name)
  local dir = H.tmpdir()
  recorded(function() return nil, name .. ': no', name end)
  eq({ F().write_atomic(dir .. '/a', 'one'), F().append_line(dir .. '/log', 'two') }, { true, true })
  eq({ H.read(dir .. '/a'), H.read(dir .. '/log') }, { 'one', 'two\n' })
end

T['append_line']['writes only to a regular file, not through a link'] = function()
  local dir = H.tmpdir()
  H.write(dir .. '/outside', 'kept\n')
  vim.uv.fs_symlink(dir .. '/outside', dir .. '/link')
  vim.uv.fs_symlink(dir .. '/nowhere', dir .. '/dangling')
  vim.fn.mkdir(dir .. '/folder')
  eq(vim.system({ 'mkfifo', dir .. '/fifo' }):wait().code, 0)
  local script = H.tmpdir() .. '/append.lua'
  H.write(script, [[
    vim.opt.runtimepath:prepend(_G.arg[1])
    local ok, err = require('agent_review.files').append_line(_G.arg[2], 'new')
    io.stdout:write(tostring(ok), ' ', err or 'no error')
  ]])
  -- In a process of its own: a FIFO could block this one.
  for _, name in ipairs({ 'link', 'dangling', 'folder', 'fifo' }) do
    local path = dir .. '/' .. name
    local res = vim.system({ vim.v.progpath, '--clean', '-l', script, H.root, path }, { text = true }):wait(5000)
    eq({ name, res.stdout }, { name, 'nil ' .. path .. ' is not a regular file' })
  end
  eq({ H.read(dir .. '/outside'), vim.uv.fs_lstat(dir .. '/nowhere') == nil }, { 'kept\n', true })
end

T['append_line']['a link made after it looked is not followed'] = function()
  local dir = H.tmpdir()
  vim.uv.fs_symlink(dir .. '/outside', dir .. '/log')
  local lstat = vim.uv.fs_lstat
  MiniTest.finally(function() vim.uv.fs_lstat = lstat end)
  vim.uv.fs_lstat = function() return nil, 'ENOENT: no such file or directory', 'ENOENT' end
  local ok, err = F().append_line(dir .. '/log', 'new')
  eq({ ok, err:find('EEXIST', 1, true) ~= nil, H.ls(dir) }, { nil, true, { 'log' } })
end

T['append_line']['a folder that is missing is an error'] = function()
  local ok, err = F().append_line(H.tmpdir() .. '/none/log', 'x')
  eq({ ok, err:find('ENOENT', 1, true) ~= nil }, { nil, true })
end

T['append_line']['a file that may not be written is an error'] = function()
  if vim.uv.getuid() == 0 then MiniTest.skip('root may write any file') end
  local path = H.tmpdir() .. '/log'
  H.write(path, 'one\n')
  vim.uv.fs_chmod(path, 256) -- 0400
  local ok, err = F().append_line(path, 'new')
  eq({ ok, err:find('EACCES', 1, true) ~= nil, H.read(path) }, { nil, true, 'one\n' })
end

T['real_dir'] = MiniTest.new_set()

T['real_dir']['a folder is one, and nothing is not'] = function()
  local dir = H.tmpdir()
  eq({ F().real_dir(dir) }, { true })
  eq({ F().real_dir(dir .. '/none') }, { false })
end

T['real_dir']['a link, even to a folder, and a file are errors'] = function()
  local dir = H.tmpdir()
  vim.uv.fs_symlink(H.tmpdir(), dir .. '/link')
  H.write(dir .. '/file', '')
  for _, name in ipairs({ 'link', 'file' }) do
    eq({ F().real_dir(dir .. '/' .. name) }, { nil, dir .. '/' .. name .. ' is not a folder' })
  end
  local ok, err = F().real_dir(dir .. '/file/x')
  eq({ ok, type(err) }, { nil, 'string' })
end

T['random_hex'] = MiniTest.new_set()

T['random_hex']['gives two digits for each byte, others each time'] = function()
  local seen = {}
  for _ = 1, 20 do
    local text = F().random_hex(8)
    eq({ text, text:match('^[0-9a-f]+$'), #text, seen[text] }, { text, text, 16, nil })
    seen[text] = true
  end
  eq(#F().random_hex(16), 32)
end

T['random_hex']['writes a byte below 16 with two digits'] = function()
  local real = vim.uv.random
  MiniTest.finally(function() vim.uv.random = real end)
  vim.uv.random = function(n) return ('\0\1\15\16\255'):sub(1, n) end
  eq(F().random_hex(5), '00010f10ff')
end

T['random_hex']['a failure is an error'] = function()
  local real = vim.uv.random
  MiniTest.finally(function() vim.uv.random = real end)
  vim.uv.random = function() return nil, 'EIO: i/o error', 'EIO' end
  eq({ F().random_hex(8) }, { nil, 'no random bytes: EIO: i/o error' })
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

T['lock_owner']['the token is the one in the file, and one that is not text is an error'] = function()
  local path = H.tmpdir() .. '/wait.lock'
  local tokens = {}
  for n = 1, 2 do
    tokens[n] = F().take_lock(path)
    eq({ tokens[n]:match('^[0-9a-f]+$'), #tokens[n] }, { tokens[n], 32 })
    local owner = F().lock_owner(path)
    eq({ owner.token, owner.pid, owner.alive, owner.address }, { tokens[n], vim.uv.os_getpid(), true, nil })
  end
  eq(tokens[1] ~= tokens[2], true)
  H.write(path, vim.json.encode({ version = 1, pid = 1, token = 3 }))
  eq({ F().lock_owner(path) }, { nil, path .. ' is damaged: the token is not text' })
  H.write(path, vim.json.encode({ version = 1, pid = 1 }))
  eq(F().lock_owner(path).token, nil)
end

T['lock_owner']['guard: a link, a newer version and an empty file are errors that name the lock'] = function()
  local dir = H.tmpdir()
  local path = dir .. '/nvim.lock'
  local valid = vim.json.encode({ version = 1, pid = vim.uv.os_getpid() })
  H.write(dir .. '/valid', valid)
  vim.uv.fs_symlink(dir .. '/valid', path)
  local owner, err = F().lock_owner(path)
  eq({ owner, (err or ''):find(path, 1, true) ~= nil }, { nil, true })
  vim.uv.fs_unlink(path)
  for _, text in ipairs({ '{"version":2,"pid":1}', '' }) do
    H.write(path, text)
    owner, err = F().lock_owner(path)
    eq({ text, owner, (err or ''):find(path, 1, true) ~= nil }, { text, nil, true })
  end
end

T['take_lock'] = MiniTest.new_set()

T['take_lock']['a failure is an error'] = function()
  local path = H.tmpdir() .. '/none/wait.lock'
  local token, err = F().take_lock(path)
  eq({ token, type(err) }, { nil, 'string' })
  local real = vim.uv.random
  MiniTest.finally(function() vim.uv.random = real end)
  vim.uv.random = function() return nil, 'EIO: i/o error', 'EIO' end
  path = H.tmpdir() .. '/wait.lock'
  eq({ F().take_lock(path) }, { nil, 'no random bytes: EIO: i/o error' })
  eq(vim.uv.fs_lstat(path), nil)
end

T['take_lock']['writes the address when there is one'] = function()
  local path = H.tmpdir() .. '/nvim.lock'
  local token = F().take_lock(path, '/run/nvim.sock')
  eq(vim.json.decode(H.read(path)), { version = 1, pid = vim.uv.os_getpid(), token = token, address = '/run/nvim.sock' })
  token = F().take_lock(path)
  eq(vim.json.decode(H.read(path)), { version = 1, pid = vim.uv.os_getpid(), token = token })
end

T['release_lock'] = MiniTest.new_set()

T['release_lock']['marks a lock that has the token released, and keeps the rest'] = function()
  local path = H.tmpdir() .. '/nvim.lock'
  local token = F().take_lock(path, '/a')
  eq(F().release_lock(path, token), true)
  eq(vim.json.decode(H.read(path)),
    { version = 1, pid = vim.uv.os_getpid(), token = token, address = '/a', released = true })
  eq(F().lock_owner(path).released, true)
end

T['release_lock']['leaves a lock with another token, and no lock, as they are'] = function()
  local path = H.tmpdir() .. '/nvim.lock'
  local mine = F().take_lock(path)
  local theirs = F().take_lock(path)
  local before = H.read(path)
  eq(F().release_lock(path, mine), true)
  eq(H.read(path), before)
  vim.uv.fs_unlink(path)
  eq(F().release_lock(path, theirs), true)
  eq(vim.uv.fs_lstat(path), nil)
end

T['release_lock']['a lock that cannot be read is an error'] = function()
  local path = H.tmpdir() .. '/nvim.lock'
  H.write(path, 'nonsense')
  eq({ F().release_lock(path, 'x') }, { nil, path .. ' is damaged: not a JSON object with a version' })
end

T['lock_owner']['released is true, false or not there, and anything else is an error'] = function()
  local path = H.tmpdir() .. '/nvim.lock'
  local base = { version = 1, pid = vim.uv.os_getpid() }
  for _, value in ipairs({ true, false }) do
    H.write(path, vim.json.encode(vim.tbl_extend('force', base, { released = value })))
    eq(F().lock_owner(path).released, value)
  end
  H.write(path, vim.json.encode(base))
  eq(F().lock_owner(path).released, nil)
  for _, value in ipairs({ 1, 'yes', {} }) do
    H.write(path, vim.json.encode(vim.tbl_extend('force', base, { released = value })))
    eq({ F().lock_owner(path) }, { nil, path .. ' is damaged: released is not true or false' })
  end
end

T['renew_lock'] = MiniTest.new_set()

T['renew_lock']['renews a lock that is a minute old, and no other'] = function()
  local path = H.tmpdir() .. '/nvim.lock'
  F().take_lock(path)
  local function age(seconds)
    local at = os.time() - seconds
    assert(vim.uv.fs_utime(path, at, at))
    return at
  end
  local function time() return vim.uv.fs_lstat(path).mtime.sec end
  local old = age(59)
  F().renew_lock(path)
  eq(time(), old)
  age(60)
  F().renew_lock(path)
  eq(os.time() - time() < 5, true)
  vim.uv.fs_unlink(path)
  F().renew_lock(path)
  eq(vim.uv.fs_lstat(path), nil)
end

return T
