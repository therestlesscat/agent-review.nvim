-- Reading and writing the files of a session folder. The command-line tool
-- and the plugin both use this module, and may be two copies of it at
-- different versions, so every JSON file carries a `version`.
local M = {}

-- The folder of this copy of agent-review: <root>/lua/agent_review/files.lua.
local ROOT = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h:h')

-- The bytes of the file at `path`; nil when there is none, and nil and the
-- reason when it cannot be read. Only a regular file is opened: a FIFO would
-- block, a device may have no end, and a link may lead out of the repository.
function M.read(path)
  local stat, stat_err, name = vim.uv.fs_lstat(path)
  if not stat and name == 'ENOENT' then return nil end
  if not stat then return nil, stat_err end
  if stat.type ~= 'file' then return nil, path .. ' is not a regular file' end
  local f, err, code = io.open(path, 'rb')
  if not f then
    if code == 2 then return nil end -- ENOENT: removed since
    return nil, err
  end
  local text
  text, err = f:read('*a')
  f:close()
  if not text then return nil, ('%s: %s'):format(path, err) end
  return text
end

-- The object in the JSON file at `path`, null values left out. Returns nil
-- when there is no such file. Returns nil and the reason for a file that
-- cannot be read, holds something else, or has a version newer than
-- `max_version`, which this copy could misread; of such a file, what it holds
-- is the third value, for a message to name who wrote it.
function M.read_json(path, max_version)
  local text, err = M.read(path)
  if not text then return nil, err end
  local ok, data = pcall(vim.json.decode, text, { luanil = { object = true } })
  local version = ok and type(data) == 'table' and data.version
  if type(version) ~= 'number' or not (version >= 1) or version ~= math.floor(version) then
    return nil, path .. ' is damaged: not a JSON object with a version'
  end
  if data.version > max_version then
    return nil, ('%s was written by a newer agent-review (version %s, this copy reads up to %d); '
      .. 'update the copy of agent-review in %s'):format(path, data.version, max_version, ROOT), data
  end
  return data
end

-- What fsync says of a storage that has none. Neovim's own writes take the
-- first three as done, too (file_fsync in src/nvim/os/fileio.c).
local CANNOT_WAIT = { EINVAL = true, EROFS = true, ENOTSUP = true, ENOSYS = true }

-- Puts what was written to the open file `fd` on the disk. Returns true, or nil
-- and the reason.
local function to_disk(fd)
  local ok, err, name = vim.uv.fs_fsync(fd)
  if ok or CANNOT_WAIT[name] then return true end
  return nil, err
end

-- Writes `text` to `path` so that a reader sees the old file or the new
-- one, never a part: it is written beside it, and renamed over it once the disk
-- has it, as the new name could reach the disk before the text does. Returns
-- true, or nil and the reason.
function M.write_atomic(path, text)
  local tmp = ('%s.%d.tmp'):format(path, vim.uv.os_getpid())
  -- 'wx' makes a new file or fails, so nothing is written through a link
  -- left at that name. What is there is a crashed process's, and goes.
  local fd, err, name = vim.uv.fs_open(tmp, 'wx', 438) -- 0666, less the umask
  if not fd and name == 'EEXIST' and vim.uv.fs_unlink(tmp) then
    fd, err = vim.uv.fs_open(tmp, 'wx', 438)
  end
  if not fd then return nil, err end
  local done = 0
  while done < #text do
    local n
    n, err = vim.uv.fs_write(fd, text:sub(done + 1))
    if not n then break end
    done = done + n
  end
  local synced, sync_err = true, nil
  if done == #text then synced, sync_err = to_disk(fd) end
  local closed, close_err = vim.uv.fs_close(fd)
  if done < #text or not synced or not closed then
    vim.uv.fs_unlink(tmp)
    return nil, ('cannot write %s: %s'):format(path, err or sync_err or close_err)
  end
  local ok
  ok, err = vim.uv.fs_rename(tmp, path)
  if ok then return true end
  vim.uv.fs_unlink(tmp)
  return nil, err
end

-- The lines of the file at `path`, without a last one that does not end in
-- a newline yet: its writer is still at it. Empty when there is no file;
-- nil and the reason when it cannot be read.
function M.complete_lines(path)
  local text, err = M.read(path)
  if err then return nil, err end
  local lines = {}
  for line in (text or ''):gmatch('([^\n]*)\n') do table.insert(lines, line) end
  return lines
end

-- Adds `line` and a newline to the file at `path`, which is made if there is
-- none. A last line with no newline is cut off first: its writer stopped
-- halfway, and no reader has counted it. Returns true, or nil and the
-- reason. A line that cannot be written whole is cut off again; one that
-- was is left, so a line that a reader saw never goes away, also when the wait
-- for the disk fails.
function M.append_line(path, line)
  local stat, stat_err, name = vim.uv.fs_lstat(path)
  if not stat and name ~= 'ENOENT' then return nil, stat_err end
  if stat and stat.type ~= 'file' then return nil, path .. ' is not a regular file' end
  -- 'wx+' makes a new file or fails, so it follows no link made since.
  local fd, err = vim.uv.fs_open(path, stat and 'r+' or 'wx+', 438) -- 0666, less the umask
  if not fd then return nil, err end
  local function failed(reason)
    vim.uv.fs_close(fd)
    return nil, ('cannot write %s: %s'):format(path, reason)
  end

  -- A read may give less than it is asked for; only an empty one is the end.
  local before, part = '', nil
  repeat
    part, err = vim.uv.fs_read(fd, 65536, #before)
    if not part then return failed(err) end
    before = before .. part
  until part == ''
  local start = #(before:match('^.*\n') or '')
  if start < #before then
    local ok
    ok, err = vim.uv.fs_ftruncate(fd, start)
    if not ok then return failed(err) end
  end
  local text, done = line .. '\n', 0
  while done < #text do
    local n
    n, err = vim.uv.fs_write(fd, text:sub(done + 1), start + done)
    if not n then
      vim.uv.fs_ftruncate(fd, start)
      return failed(err)
    end
    done = done + n
  end
  local synced, sync_err = to_disk(fd)
  local closed, close_err = vim.uv.fs_close(fd)
  if not synced or not closed then return nil, ('cannot write %s: %s'):format(path, sync_err or close_err) end
  return true
end

-- Whether there is a folder at `path`. Returns nil and the reason when
-- something else is there, or that cannot be told. A symlink is something
-- else: what is read and written there must stay inside the repository.
function M.real_dir(path)
  local stat, err, name = vim.uv.fs_lstat(path)
  if not stat and name == 'ENOENT' then return false end
  if not stat then return nil, err end
  if stat.type ~= 'directory' then return nil, path .. ' is not a folder' end
  return true
end

-- `count` random bytes, as twice as many hexadecimal digits; nil and the
-- reason when there are none.
function M.random_hex(count)
  local bytes, err = vim.uv.random(count)
  if not bytes then return nil, 'no random bytes: ' .. err end
  return (bytes:gsub('.', function(c) return ('%02x'):format(c:byte()) end))
end

-- Whether a process with this id is running. A refusal (EPERM) means that
-- it is, under another user.
local function alive(pid)
  local ok, _, name = vim.uv.kill(pid, 0)
  return ok == 0 or name == 'EPERM'
end

-- Takes the lock file at `path`, whoever has it, and returns its token, which
-- tells its holder from any other: a process id can be the same in two
-- sandboxes. `address`, when given, is the server address of a Neovim.
-- Returns nil and the reason when it cannot be written.
function M.take_lock(path, address)
  local token, err = M.random_hex(16)
  if not token then return nil, err end
  local ok
  ok, err = M.write_atomic(path, vim.json.encode({
    version = 1, pid = vim.uv.os_getpid(), token = token, address = address,
  }) .. '\n')
  if not ok then return nil, err end
  return token
end

-- Marks the lock file at `path` as given up, if it still has `token`: the
-- file stays, as its time tells when its holder was last there. Returns true,
-- also when there is no lock or another holder has it, or nil and the reason.
function M.release_lock(path, token)
  local lock, err = M.read_json(path, 1)
  if err then return nil, err end
  if not lock then return true end
  if lock.token ~= token then return true end
  lock.released = true
  return M.write_atomic(path, vim.json.encode(lock) .. '\n')
end

-- How old the time of a lock may be before it is renewed.
local RENEW_SECONDS = 60

-- Renews the time of the lock at `path` when it is a minute old. A failure
-- only makes its holder look longer gone than it is.
function M.renew_lock(path)
  local stat, now = vim.uv.fs_lstat(path), os.time()
  if stat and now - stat.mtime.sec >= RENEW_SECONDS then vim.uv.fs_utime(path, now, now) end
end

-- Who holds the lock file at `path`: its `pid`, its server `address` and its
-- `token` if it has them, whether it was `released`, whether that process is
-- `alive`, and the `time` the file was last written or renewed. Returns nil when there is no lock, and nil
-- and the reason when it cannot be read.
function M.lock_owner(path)
  local lock, err = M.read_json(path, 1)
  if not lock then return nil, err end
  local pid = lock.pid
  -- 0 and negative ids would signal a group of processes, and an id over
  -- 31 bits wraps around to another one.
  if type(pid) ~= 'number' or not (pid >= 1 and pid < 2 ^ 31) or pid ~= math.floor(pid) then
    return nil, path .. ' is damaged: no process id'
  end
  if lock.address ~= nil and type(lock.address) ~= 'string' then
    return nil, path .. ' is damaged: the address is not text'
  end
  if lock.token ~= nil and type(lock.token) ~= 'string' then
    return nil, path .. ' is damaged: the token is not text'
  end
  if lock.released ~= nil and type(lock.released) ~= 'boolean' then
    return nil, path .. ' is damaged: released is not true or false'
  end
  local stat = vim.uv.fs_stat(path)
  if not stat then return nil end -- removed since it was read
  return {
    pid = pid, address = lock.address, token = lock.token, released = lock.released, alive = alive(pid),
    time = stat.mtime.sec,
  }
end

return M
