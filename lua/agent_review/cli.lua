-- The agent-review command-line tool. bin/agent-review runs this file as a
-- script with `nvim --clean -l`; it can also be loaded as a module, which
-- only defines the functions below.
--
-- Output: every line on standard output starts with a keyword (VERSION, ...)
-- that an agent can read without guessing. Errors go to standard error,
-- with exit code 1.
local M = {}

M.usage = 'usage: agent-review --version\n'

-- Ends the process with `code`. `:cquit` is used rather than os.exit(),
-- because os.exit() leaves Neovim's server socket file behind, while
-- `:cquit` removes it.
function M.exit(code)
  io.stdout:flush()
  io.stderr:flush()
  vim.cmd('cquit ' .. code)
end

-- Runs the command in `args` (args[1] is the command) and returns the exit
-- code.
function M.main(args)
  local command = args[1]
  if command == '--version' then
    io.stdout:write('VERSION ', require('agent_review.version').version, '\n')
    return 0
  elseif command == nil then
    io.stderr:write(M.usage)
    return 1
  end
  io.stderr:write(("agent-review: unknown command '%s'\n"):format(command), M.usage)
  return 1
end

-- What `nvim -l` runs. The order matters: messages off, then the module path,
-- then the version check, and only then anything that needs 0.10.
local function run_script(this_file)
  -- `-l` sets 'verbose' to 1, which would mix Neovim's messages into the
  -- output.
  vim.o.verbose = 0
  -- Under --clean the plugin is not on the runtimepath, so its modules
  -- cannot be required until it is added. This file is
  -- <plugin>/lua/agent_review/cli.lua.
  vim.opt.runtimepath:prepend(vim.fn.fnamemodify(this_file, ':h:h:h'))

  local nvim = vim.env.AGENT_REVIEW_NVIM
  if nvim == nil or nvim == '' then nvim = vim.v.progpath end
  local too_old = require('agent_review.version').check_nvim(nvim)
  if too_old then
    io.stderr:write('agent-review: ', too_old, '\n',
      'agent-review: set AGENT_REVIEW_NVIM to the path of a newer Neovim\n')
    M.exit(1)
  end

  local ok, result = xpcall(M.main, debug.traceback, _G.arg)
  if not ok then
    io.stderr:write('agent-review: internal error: ', tostring(result), '\n')
    M.exit(1)
  end
  M.exit(result)
end

-- Run as a script when `nvim -l` was given this file; loaded as a module
-- otherwise (then arg[0] is the script that loaded it, or there is none).
local this_file = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p')
if _G.arg and _G.arg[0] and vim.fn.fnamemodify(_G.arg[0], ':p') == this_file then
  -- arg[0] stays this file for the whole run, so a later
  -- require('agent_review.cli') would run the tool again; registering the
  -- module first makes that require return it.
  package.loaded['agent_review.cli'] = M
  run_script(this_file)
end

return M
