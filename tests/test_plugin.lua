-- The command :AgentReview, before there is a review.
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

T[':AgentReview says what it can be asked for'] = function()
  start()
  child.cmd('AgentReview')
  child.cmd('AgentReview opne')
  local err = child.lua_get('vim.log.levels.ERROR')
  local usage = 'use :AgentReview open [id] [repository], :AgentReview send, :AgentReview finish, :AgentReview close, :AgentReview refresh or :AgentReview comments'
  eq(child.lua_get('_G.notes'), {
    { 'agent-review: ' .. usage, err },
    { "agent-review: there is no 'opne': " .. usage, err },
  })
end

T[':AgentReview open says when there is no session'] = function()
  start()
  local top = H.repo()
  child.fn.chdir(top)
  child.cmd('AgentReview open')
  eq(child.lua_get('_G.notes'), {
    { 'agent-review: no review session to open in ' .. top, child.lua_get('vim.log.levels.ERROR') },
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
