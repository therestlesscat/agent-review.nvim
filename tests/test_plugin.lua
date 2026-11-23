-- The plugin's skeleton: the :AgentReview command, before sessions exist.
local H = dofile('tests/helpers.lua')
local eq = MiniTest.expect.equality

local child = MiniTest.new_child_neovim()

-- Starts a child Neovim with this plugin on its runtimepath, so plugin/ is
-- loaded at start-up as a plugin manager would have it. `before` is Lua run
-- before plugins load. vim.notify is replaced by a recorder.
local function start(before)
  local args = { '--cmd', 'set runtimepath^=' .. vim.fn.fnameescape(H.root) }
  if before then vim.list_extend(args, { '--cmd', 'lua ' .. before }) end
  child.restart(args)
  child.lua([[
    _G.notes = {}
    vim.notify = function(msg, level) table.insert(_G.notes, { msg, level }) end
  ]])
end

local T = MiniTest.new_set({ hooks = { post_once = child.stop } })

T[':AgentReview exists'] = function()
  start()
  eq(child.fn.exists(':AgentReview'), 2)
end

T[':AgentReview says when there is no session'] = function()
  start()
  child.cmd('AgentReview')
  child.cmd('AgentReview open')
  local warn = child.lua_get('vim.log.levels.WARN')
  eq(child.lua_get('_G.notes'), {
    { 'agent-review: no review session to open', warn },
    { 'agent-review: no review session to open', warn },
  })
end

T[':AgentReview on a Neovim older than 0.10 says so'] = function()
  start('vim.version = function() return { major = 0, minor = 9, patch = 5 } end')
  child.cmd('AgentReview')
  eq(child.lua_get('_G.notes'), {
    { 'agent-review needs Neovim 0.10 or later, but this Neovim is 0.9.5', child.lua_get('vim.log.levels.ERROR') },
  })
end

return T
