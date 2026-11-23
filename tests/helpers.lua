-- Helpers shared by the test files.
local H = {}

-- tests/run starts the suite from the repository root.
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

-- Writes `text` to `path` and, when `executable` is set, makes it executable.
function H.write(path, text, executable)
  local f = assert(io.open(path, 'w'))
  f:write(text)
  f:close()
  if executable then vim.fn.setfperm(path, 'rwxr-xr-x') end
end

-- The environment of a command run by a test, defined exactly: a home,
-- config and runtime folder of its own, no system git config, and no NVIM
-- (which would point the tool at the Neovim running the tests). `extra`
-- adds or replaces variables.
function H.env(extra)
  local home = H.tmpdir()
  local env = {
    PATH = vim.env.PATH,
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
-- stderr. A command still running after 10 seconds is stopped (code 124).
function H.run(cmd, opts)
  opts = opts or {}
  return vim.system(cmd, {
    env = opts.env or H.env(),
    clear_env = true,
    cwd = opts.cwd,
    text = true,
    timeout = 10000,
  }):wait()
end

-- The names in `dir`, sorted.
function H.ls(dir)
  local names = {}
  for name in vim.fs.dir(dir) do table.insert(names, name) end
  table.sort(names)
  return names
end

return H
