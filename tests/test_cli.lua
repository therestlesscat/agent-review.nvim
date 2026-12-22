-- The command-line tool's skeleton: bin/agent-review, --version, the Neovim
-- version check, and exiting without leaving a server socket or a log behind.
local H = dofile('tests/helpers.lua')
local eq = MiniTest.expect.equality

local T = MiniTest.new_set()

-- The version the tool should print, read from its source.
local function version() return dofile(H.root .. '/lua/agent_review/version.lua').version end

-- Fails unless `text` contains `part`, showing both.
local function contains(text, part)
  if not text:find(part, 1, true) then
    error(('expected %q to contain %q'):format(text, part), 2)
  end
end

T['--version prints the version and exits 0'] = function()
  local res = H.run({ H.tool, '--version' })
  eq(res.stdout, 'VERSION ' .. version() .. '\n')
  eq(res.stderr, '')
  eq(res.code, 0)
end

T['the wrapper finds the plugin from any folder'] = function()
  local res = H.run({ H.tool, '--version' }, { cwd = H.tmpdir() })
  eq(res.stdout, 'VERSION ' .. version() .. '\n')
  eq(res.code, 0)
end

T['the wrapper finds the plugin through a symlink'] = function()
  -- As when a user links bin/agent-review into a folder on PATH, such as
  -- ~/.local/bin.
  local bin = H.tmpdir()
  vim.uv.fs_symlink(H.tool, bin .. '/agent-review')
  local res = H.run({ bin .. '/agent-review', '--version' }, { cwd = bin })
  eq(res.stdout, 'VERSION ' .. version() .. '\n')
  eq(res.code, 0)
end

T['no command prints the usage and exits 1'] = function()
  local res = H.run({ H.tool })
  eq(res.stdout, '')
  contains(res.stderr, 'usage: agent-review')
  eq(res.code, 1)
end

T['an unknown command is named and exits 1'] = function()
  local res = H.run({ H.tool, 'frobnicate' })
  eq(res.stdout, '')
  contains(res.stderr, "unknown command 'frobnicate'")
  eq(res.code, 1)
end

T['a Neovim older than 0.10 is refused, naming it'] = function()
  -- A stand-in for an old Neovim: the real one, made to report 0.9.5 before
  -- the tool's file runs.
  local fake = H.tmpdir() .. '/old-nvim'
  H.write(fake, table.concat({
    '#!/bin/sh',
    [[exec nvim --cmd 'lua vim.version = function() return { major = 0, minor = 9, patch = 5 } end' "$@"]],
    '',
  }, '\n'), true)
  local res = H.run({ H.tool, '--version' }, { env = H.env({ AGENT_REVIEW_NVIM = fake }) })
  eq(res.stdout, '')
  contains(res.stderr, fake)
  contains(res.stderr, '0.9.5')
  contains(res.stderr, '0.10 or later')
  eq(res.code, 1)
end

T['without AGENT_REVIEW_NVIM, the refusal names the nvim on PATH'] = function()
  -- The stand-in is called nvim and comes first on PATH. It runs the same
  -- Neovim binary as this test, so the name the tool reports, v:progpath,
  -- is this Neovim's own.
  local bin = H.tmpdir()
  H.write(bin .. '/nvim', table.concat({
    '#!/bin/sh',
    ([[exec '%s' --cmd 'lua vim.version = function() return { major = 0, minor = 9, patch = 5 } end' "$@"]]):format(vim.v.progpath),
    '',
  }, '\n'), true)
  local res = H.run({ H.tool, '--version' }, { env = H.env({ PATH = bin .. ':' .. vim.env.PATH }) })
  eq(res.stdout, '')
  contains(res.stderr, 'but ' .. vim.v.progpath .. ' is 0.9.5')
  eq(res.code, 1)
end

-- AGENT_REVIEW_NVIM that cannot be run: a missing path, a file without the
-- executable bit, a folder.
T['an AGENT_REVIEW_NVIM that cannot run is named and exits 1'] = MiniTest.new_set({
  parametrize = { { 'missing' }, { 'not executable' }, { 'folder' } },
})

T['an AGENT_REVIEW_NVIM that cannot run is named and exits 1']['when it is'] = function(kind)
  local dir = H.tmpdir()
  local nvim = dir .. '/nvim'
  if kind == 'not executable' then H.write(nvim, '#!/bin/sh\n') end
  if kind == 'folder' then vim.fn.mkdir(nvim) end
  local res = H.run({ H.tool, '--version' }, { env = H.env({ AGENT_REVIEW_NVIM = nvim }) })
  eq(res.stdout, '')
  contains(res.stderr, "'" .. nvim .. "'")
  eq(res.code, 1)
end

-- Where its state folder cannot be written, as in Codex's sandbox, Neovim
-- makes its log in the current folder: the repository under review. A terminal
-- inside Neovim has NVIM_LOG_FILE set, to the log of that Neovim.
T['no log of Neovim is left in the repository'] = MiniTest.new_set({
  parametrize = { { 'not set' }, { 'a file that cannot be made' } },
})

T['no log of Neovim is left in the repository']['when NVIM_LOG_FILE is'] = function(case)
  local top = H.repo()
  -- Nothing can be made below a regular file, by root either.
  local file = H.tmpdir() .. '/file'
  H.write(file, '')
  local env = H.env({ XDG_STATE_HOME = file .. '/state' })
  if case ~= 'not set' then env.NVIM_LOG_FILE = file .. '/log' end
  local res = H.run({ H.tool, 'list' }, { cwd = top, env = env })
  eq({ res.code, res.stdout, res.stderr }, { 0, 'NO SESSIONS\n', '' })
  eq(H.ls(top), { '.git' })
end

T['guard: a plain argument is refused where none is taken'] = function()
  for _, command in ipairs({ 'start', 'list', 'wait' }) do
    local res = H.run({ H.tool, command, 'x' }, { cwd = H.tmpdir() })
    eq({ res.code, res.stdout }, { 1, '' })
    contains(res.stderr, ("agent-review: %s: unknown argument 'x'\nusage: agent-review"):format(command))
  end
end

T['an option given twice is refused, also with the same value'] = function()
  for command, options in pairs({
    start = { { '--staged' }, { '--replace' }, { '--base', 'x' }, { '--repo', '.' } }, list = { { '--repo', '.' } },
    wait = { { '--timeout', '1' }, { '--session', 'x' }, { '--repo', '.' } },
  }) do
    for _, option in ipairs(options) do
      local cmd = vim.list_extend({ H.tool, command }, option)
      local res = H.run(vim.list_extend(cmd, option), { cwd = H.tmpdir() })
      eq({ command, res.code, res.stdout }, { command, 1, '' })
      contains(res.stderr, ('agent-review: %s: %s is given twice\nusage: agent-review'):format(command, option[1]))
    end
  end
end

-- Every Neovim, the tool's included, starts a server socket in
-- XDG_RUNTIME_DIR. Each test below gives the tool a runtime folder of its own
-- and checks it is empty after the exit.
T['no server socket is left'] = MiniTest.new_set()

T['no server socket is left']['by an exit with code 0'] = function()
  local env = H.env()
  local res = H.run({ H.tool, '--version' }, { env = env })
  eq(res.code, 0)
  eq(H.ls(env.XDG_RUNTIME_DIR), {})
end

T['no server socket is left']['by an exit with code 1'] = function()
  local env = H.env()
  local res = H.run({ H.tool, 'frobnicate' }, { env = env })
  eq(res.code, 1)
  eq(H.ls(env.XDG_RUNTIME_DIR), {})
end

T['no server socket is left']['by an exit with code 2'] = function()
  -- No command exits 2 yet, so this calls the tool's exit function directly,
  -- the one every command ends through.
  local env = H.env()
  local script = H.tmpdir() .. '/exit2.lua'
  H.write(script, table.concat({
    ('vim.opt.runtimepath:prepend(%q)'):format(H.root),
    "require('agent_review.cli').exit(2)",
    '',
  }, '\n'))
  local res = H.run({ 'nvim', '--clean', '-l', script }, { env = env })
  eq(res.code, 2)
  eq(H.ls(env.XDG_RUNTIME_DIR), {})
end

T['no server socket is left']['guard: the check sees one left by a Neovim that is killed'] = function()
  -- Shows the three checks above can fail: a Neovim killed with SIGKILL
  -- leaves the socket, as os.exit() did before Neovim 0.13.
  local env = H.env()
  local script = H.tmpdir() .. '/kill.lua'
  H.write(script, "vim.uv.kill(vim.uv.os_getpid(), 'sigkill')\n")
  local res = H.run({ 'nvim', '--clean', '-l', script }, { env = env })
  eq(res.signal, 9)
  eq(#H.ls(env.XDG_RUNTIME_DIR), 1)
end

return T
