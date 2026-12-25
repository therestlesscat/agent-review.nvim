-- Helpers shared by the test files.
local H = {}

-- tests/run starts the suite from the top of its copy of the repository.
H.root = vim.fn.getcwd()
H.tool = H.root .. '/bin/agent-review'

-- A new empty folder, deleted when the current test case ends. Its path is
-- short (Neovim's temporary folder), so a server socket fits inside it.
function H.tmpdir()
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, 'p')
  MiniTest.finally(function() vim.fn.delete(dir, 'rf') end)
  return dir
end

-- Writes `text` to `path`, creating its folders, and, when `executable` is
-- set, makes it executable.
function H.write(path, text, executable)
  vim.fn.mkdir(vim.fs.dirname(path), 'p')
  local f = assert(io.open(path, 'wb'))
  f:write(text)
  f:close()
  if executable then vim.fn.setfperm(path, 'rwxr-xr-x') end
end

-- The environment of a command run by a test, defined exactly: a home,
-- config and runtime folder of its own, no system git config, and no NVIM
-- (which would point the tool at the Neovim running the tests). An
-- `agent-review` that is not the tool is first on PATH, so the tool names
-- itself by its path whatever the user has on theirs. `extra` adds or
-- replaces variables.
function H.env(extra)
  local home, other = H.tmpdir(), H.tmpdir()
  H.write(other .. '/agent-review', '#!/bin/sh\necho another agent-review\nexit 1\n', true)
  local env = {
    PATH = other .. ':' .. vim.env.PATH,
    HOME = home,
    XDG_CONFIG_HOME = home .. '/.config',
    XDG_DATA_HOME = home .. '/.local/share',
    XDG_STATE_HOME = home .. '/.local/state',
    XDG_CACHE_HOME = home .. '/.cache',
    XDG_RUNTIME_DIR = H.tmpdir(),
    GIT_CONFIG_NOSYSTEM = '1',
  }
  return vim.tbl_extend('force', env, extra or {})
end

-- Runs `cmd` to its end and returns vim.system's result: code, stdout,
-- stderr. Its standard input is the text `opts.stdin`, or empty. A command
-- still running after 10 seconds is stopped (code 124).
function H.run(cmd, opts)
  opts = opts or {}
  return vim.system(cmd, {
    env = require('agent_review.process_env').exact(opts.env or H.env()),
    clear_env = true,
    cwd = opts.cwd,
    stdin = opts.stdin,
    text = true,
    timeout = 10000,
  }):wait()
end

-- Runs git in `dir` with a fixed identity and default branch, and returns
-- its standard output. Fails the test when git fails.
function H.git(dir, ...)
  local cmd = {
    'git', '-C', dir,
    '-c', 'user.name=Test', '-c', 'user.email=test@example.invalid',
    '-c', 'init.defaultBranch=main', '-c', 'commit.gpgsign=false',
    '-c', 'protocol.file.allow=always',
    -- After a commit, git goes on in the background, and a file it makes under
    -- .git is gone again while a case lists that folder.
    '-c', 'maintenance.auto=false',
    ...,
  }
  local res = vim.system(cmd, { text = true }):wait()
  if res.code ~= 0 then
    error(('%s\nexit %d: %s'):format(table.concat(cmd, ' '), res.code, res.stderr), 2)
  end
  return res.stdout
end

-- A new git repository in a temporary folder; returns its top folder. The
-- test's git, and the plugin code it calls in this process, get a home and
-- config folder of their own and no system config, so the user's git setup
-- cannot change a result; nor can a system git attributes file. `init_args`
-- are added to `git init`.
function H.repo(init_args)
  local home = H.tmpdir()
  local env = {
    HOME = home,
    XDG_CONFIG_HOME = home .. '/.config',
    GIT_CONFIG_NOSYSTEM = '1',
    GIT_ATTR_NOSYSTEM = '1',
  }
  -- The environment as it was before the case is put back when the case
  -- ends, so no later case sees a home folder that no longer exists. Only
  -- the first call in a case saves it; mini.test runs `finally` callbacks
  -- in the order they were registered.
  if not H.saved_env then
    H.saved_env = {}
    for name in pairs(env) do H.saved_env[name] = vim.env[name] or false end
    MiniTest.finally(function()
      for name, value in pairs(H.saved_env) do vim.env[name] = value or nil end
      H.saved_env = nil
    end)
  end
  for name, value in pairs(env) do vim.env[name] = value end
  local top = vim.uv.fs_realpath(H.tmpdir())
  H.git(top, 'init', '-q', unpack(init_args or {}))
  -- init.defaultBranch is new in git 2.28; this names the branch on any git.
  H.git(top, 'symbolic-ref', 'HEAD', 'refs/heads/main')
  return top
end

-- Stages everything in `dir` and commits it; returns the commit's hash.
function H.commit_all(dir, message)
  H.git(dir, 'add', '-A')
  H.git(dir, 'commit', '-q', '-m', message or 'commit')
  return vim.trim(H.git(dir, 'rev-parse', 'HEAD'))
end

-- The bytes of the file at `path`.
function H.read(path)
  local f = assert(io.open(path, 'rb'))
  local text = f:read('a')
  f:close()
  return text
end

-- The names in `dir`, sorted.
function H.ls(dir)
  local names = {}
  for name in vim.fs.dir(dir) do table.insert(names, name) end
  table.sort(names)
  return names
end

-- Makes `child` answer Leave open when closing a review asks whether to
-- finish it. Any other question goes to the confirm() there is now, so a
-- test file that answers questions itself calls this after its own.
function H.leave_open(child)
  child.lua([[
    local before = vim.fn.confirm
    vim.fn.confirm = function(msg, ...)
      -- The dialog breaks its words into lines: joined again.
      if type(msg) == 'string' and msg:gsub('\n', ' '):find('is not finished: the agent keeps waiting for it.', 1, true) then
        return 2
      end
      return before(msg, ...)
    end
  ]])
end

-- Sends the drafts `ids` of the session in `dir` as Send does: the batch
-- files of the next batch, the marks, then its event. A comment marked sent
-- with no event is a Send cut short, which opening the review repairs.
function H.send(dir, ids)
  local batch, store = require('agent_review.batch'), require('agent_review.store')
  local list = vim.tbl_filter(function(c) return vim.list_contains(ids, c.id) end, assert(store.load(dir)).comments)
  local n = #assert(batch.sent_in(dir)) + 1
  assert(batch.write(dir, n, list, assert(require('agent_review.session').load(dir))))
  assert(store.mark_sent(dir, ids, n))
  assert(require('agent_review.events').append(dir, { type = 'batch', n = n }))
end

return H
