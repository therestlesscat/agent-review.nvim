-- The exact environment of a command (lua/agent_review/process_env.lua).
local eq = MiniTest.expect.equality

local T = MiniTest.new_set()

T['a command gets the given variables and no others'] = function()
  local saved = vim.env.AR_PARENT_ONLY
  MiniTest.finally(function() vim.env.AR_PARENT_ONLY = saved end)
  vim.env.AR_PARENT_ONLY = 'must not be passed on'
  local env = require('agent_review.process_env').exact({ AR_GIVEN = 'given' })
  local res = vim.system({ '/usr/bin/env' }, { env = env, clear_env = true, text = true }):wait()
  -- The whole output: a search would also find '1=AR_GIVEN=given', which a
  -- list gives on Neovim 0.11.3 and later.
  eq(res.stdout, 'AR_GIVEN=given\n')
end

return T
