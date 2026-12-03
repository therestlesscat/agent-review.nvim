-- How `start` says to open a review: the OPEN line, which works from any
-- folder, and OPENED, when the agent runs in a terminal of a Neovim that
-- opens it itself.
local H = dofile('tests/helpers.lua')
local eq = MiniTest.expect.equality

local child = MiniTest.new_child_neovim()

local T = MiniTest.new_set({ hooks = { post_once = child.stop } })

-- Starts the child Neovim, with the plugin unless `bare`.
local function start_child(bare)
  child.restart(bare and {} or { '--cmd', 'set runtimepath^=' .. vim.fn.fnameescape(H.root) })
  child.lua([[
    _G.notes = {}
    vim.notify = function(msg) table.insert(_G.notes, msg) end
  ]])
end

-- A repository with a changed file, in a folder named `name`.
local function repo_named(name)
  local top = H.repo()
  local named = vim.fs.dirname(top) .. '/' .. name
  assert(vim.uv.fs_rename(top, named))
  MiniTest.finally(function() vim.fn.delete(named, 'rf') end)
  H.write(named .. '/a.txt', 'one\n')
  H.commit_all(named)
  H.write(named .. '/a.txt', 'two\n')
  return named
end

-- Runs `start` in `top`, with `env` added; returns its exit code and lines.
-- Each start replaces the review that the one before it made.
local function start(top, env)
  local res = H.run({ H.tool, 'start', '--replace' }, { cwd = top, env = H.env(env) })
  eq(res.stderr, '')
  return res.code, vim.split(res.stdout, '\n', { trimempty = true })
end

-- The arguments of the nvim command of an OPEN line, as a shell reads them.
local function open_args(line)
  local fake = H.tmpdir()
  H.write(fake .. '/nvim', '#!/bin/sh\nfor a do printf "%s\\0" "$a"; done\n', true)
  local res = H.run({ 'sh', '-c', line:gsub('^OPEN ', '') }, { env = H.env({ PATH = fake .. ':' .. vim.env.PATH }) })
  eq(res.code, 0)
  return vim.split(res.stdout, '\0', { trimempty = true })
end

-- The name of the panel of the review in the current tab of the child.
local function panel_name()
  return child.lua('return vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(vim.api.nvim_tabpage_list_wins(0)[1]))')
end

T['the OPEN line opens the review from any folder'] = MiniTest.new_set({
  parametrize = {
    { 'plain' }, { 'a b' }, { "it's" }, { 'back\\slash' }, { 'a\\ b' }, { '100%' }, { 'a|b' }, { 'tab\there' },
  },
})
T['the OPEN line opens the review from any folder']['in'] = function(name)
  local top = repo_named(name)
  local code, out = start(top)
  local id = out[1]:match('^SESSION (%S+)$')
  eq({ code, out[4]:match('^OPEN ') ~= nil }, { 0, true })
  local args = open_args(out[4])
  eq({ #args, args[1] }, { 2, '-c' })
  start_child()
  child.fn.chdir(H.tmpdir())
  child.cmd(args[2])
  eq({ child.lua_get('_G.notes'), panel_name() }, { {}, 'agent-review://' .. id .. '/files' })
end

T['the OPEN line of a review still open opens it from any folder'] = function()
  local top = repo_named("it's a")
  local _, out = start(top)
  local id = out[1]:match('^SESSION (%S+)$')
  -- A draft keeps it open: start would close a review that holds nothing.
  assert(require('agent_review.store').add(top .. '/.agent-review/' .. id, {
    kind = 'change', side = 'new', path = 'a.txt', line = 1, line_end = 1,
    anchor = { before = {}, lines = { 'two' }, after = {} }, body = 'Why?',
  }))
  local res = H.run({ H.tool, 'start' }, { cwd = top })
  local lines = vim.split(res.stdout, '\n', { trimempty = true })
  eq({ res.code, lines[1], lines[5]:match('^OPEN ') ~= nil }, { 3, 'OPEN SESSION ' .. id, true })
  local args = open_args(lines[5])
  eq({ #args, args[1] }, { 2, '-c' })
  start_child()
  child.fn.chdir(H.tmpdir())
  child.cmd(args[2])
  eq({ child.lua_get('_G.notes'), panel_name() }, { {}, 'agent-review://' .. id .. '/files' })
end

T['a repository with a line break in its name is left out of OPEN'] = function()
  local top = repo_named('a\nb')
  local _, out = start(top)
  local id = out[1]:match('^SESSION (%S+)$')
  eq(out[4], "OPEN nvim -c 'AgentReview open " .. id .. "'")
  -- It works from inside the repository.
  local args = open_args(out[4])
  start_child()
  child.fn.chdir(top)
  child.cmd(args[2])
  eq({ child.lua_get('_G.notes'), panel_name() }, { {}, 'agent-review://' .. id .. '/files' })
end

-- A Neovim that has the plugin, listening, as the one an agent runs in.
local function host()
  start_child()
  return child.v.servername
end

T['OPENED: a Neovim with the plugin opens the review in a tab of its own, and stays where it was'] = function()
  local top = repo_named('opened')
  local address = host()
  local code, out = start(top, { NVIM = address })
  local id = out[1]:match('^SESSION (%S+)$')
  eq({ code, out[4] }, { 0, 'OPENED' })
  eq({ child.fn.tabpagenr('$'), child.fn.tabpagenr(), child.lua_get('_G.notes') }, {
    2, 1, { 'agent-review: the review is ready in tab 2 (:AgentReview open goes there)' },
  })
  child.cmd('tabnext 2')
  eq(panel_name(), 'agent-review://' .. id .. '/files')
end

T['OPENED with a quote and a line break in the repository'] = MiniTest.new_set({
  parametrize = { { "it's" }, { 'a\nb' } },
})
T['OPENED with a quote and a line break in the repository']['in'] = function(name)
  local top = repo_named(name)
  local _, out = start(top, { NVIM = host() })
  eq({ out[4], child.fn.tabpagenr('$') }, { 'OPENED', 2 })
end

T['OPEN when that Neovim has no plugin, answers nothing, or is not there'] = function()
  local top = repo_named('open')
  start_child(true)
  local _, out = start(top, { NVIM = child.v.servername })
  eq({ vim.startswith(out[4], 'OPEN nvim'), child.fn.tabpagenr('$') }, { true, 1 })
  -- One that takes the connection and says nothing.
  local path = H.tmpdir() .. '/mute.sock'
  local server = vim.uv.new_pipe(false)
  local held = {}
  server:bind(path)
  server:listen(8, function()
    local client = vim.uv.new_pipe(false)
    server:accept(client)
    table.insert(held, client)
  end)
  MiniTest.finally(function()
    for _, client in ipairs(held) do client:close() end
    server:close()
  end)
  local before = vim.uv.hrtime()
  _, out = start(top, { NVIM = path })
  local took = (vim.uv.hrtime() - before) / 1e9
  eq({ vim.startswith(out[4], 'OPEN nvim'), took >= 5, took < 9 }, { true, true, true })
  _, out = start(top, { NVIM = H.tmpdir() .. '/none.sock' })
  eq(vim.startswith(out[4], 'OPEN nvim'), true)
end

T['a Neovim where text is being typed opens nothing'] = MiniTest.new_set({
  parametrize = { { 'i' }, { ':' }, { 'v' }, { 'q:' } },
})
T['a Neovim where text is being typed opens nothing']['in'] = function(keys)
  local top = repo_named('busy')
  local address = host()
  child.type_keys(keys)
  local _, out = start(top, { NVIM = address })
  eq({ vim.startswith(out[4], 'OPEN nvim'), child.fn.tabpagenr('$') }, { true, 1 })
end

-- Its mode is n, as outside it, but Neovim makes no tab there and changes
-- none: a switch back to the user's own tab raised E11. It also opens with
-- Ctrl-F from input() and from an expression typed after Ctrl-R =.
T['in the command-line window, remote says busy and tries nothing'] = MiniTest.new_set({
  parametrize = {
    { 'q:', ':' }, { 'q/', '/' }, { 'q?', '?' }, { ':call input("x")<CR><C-f>', '@' }, { 'i<C-r>=<C-f>', '=' },
  },
})
T['in the command-line window, remote says busy and tries nothing']['in'] = function(keys, kind)
  local top = repo_named('window')
  local _, out = start(top)
  local id = out[1]:match('^SESSION (%S+)$')
  start_child()
  child.lua([[
    local layout = require('agent_review.ui.layout')
    local open = layout.open
    _G.opens = 0
    layout.open = function(...)
      _G.opens = _G.opens + 1
      return open(...)
    end
  ]])
  -- A tab of the user's own, besides the one the window is in.
  child.cmd('tabnew')
  child.type_keys(keys)
  eq(child.fn.getcmdwintype(), kind)
  local win = child.api.nvim_get_current_win()
  eq(child.lua('return require("agent_review.command").remote(...)', { id, top }), 'busy: command-line window')
  eq({ child.lua_get('_G.opens'), child.fn.tabpagenr('$'), child.lua_get('_G.notes'), child.api.nvim_get_current_win() },
    { 0, 2, {}, win })
end

T['keys typed to a terminal just after OPENED stay in the terminal'] = MiniTest.new_set({
  parametrize = { { 't' }, { 'nt' }, { 'n' } },
})
T['keys typed to a terminal just after OPENED stay in the terminal']['in'] = function(mode)
  local top = repo_named('typing')
  local address = host()
  child.cmd('terminal cat')
  if mode == 't' then child.cmd('startinsert') end
  if mode == 'n' then child.cmd('enew') end
  child.lua('vim.wait(200)')
  local win = child.api.nvim_get_current_win()
  local before = child.api.nvim_get_mode().mode
  local _, out = start(top, { NVIM = address })
  eq({ out[4], child.api.nvim_get_current_win(), child.api.nvim_get_mode().mode }, { 'OPENED', win, before })
  eq(child.lua_get('_G.notes'), { 'agent-review: the review is ready in tab 2 (:AgentReview open goes there)' })
  if mode == 't' then
    -- Each with an Enter: a line without one does not always show on 0.10.
    child.api.nvim_input('hello<CR>more<CR>')
    -- Asked from here: a wait inside the child holds its terminal back on 0.10.
    vim.wait(3000, function()
      local lines = child.api.nvim_buf_get_lines(0, 0, -1, false)
      return table.concat(lines, '\n'):find('more', 1, true) ~= nil
    end, 50)
    local lines = child.api.nvim_buf_get_lines(0, 0, -1, false)
    -- What the terminal shows of them differs between versions.
    local text = table.concat(lines, '\n')
    eq({ text:find('hello', 1, true) ~= nil, text:find('more', 1, true) ~= nil }, { true, true })
  end
  child.cmd('tabnext 2')
  eq(child.lua('return vim.bo[vim.api.nvim_win_get_buf(vim.api.nvim_tabpage_list_wins(0)[3])].modified'), false)
end

T['OPEN when the review cannot be opened, also from the tab of another review'] = function()
  local other = repo_named('other')
  local address = host()
  start(other, { NVIM = address })
  child.cmd('tabnext 2')
  local top = repo_named('narrow')
  -- A width that leaves no room failed only now and then: Neovim does not
  -- always refuse it.
  child.lua('require("agent_review.ui.layout").open = function() error("no room") end')
  local _, out = start(top, { NVIM = address })
  eq({ vim.startswith(out[4], 'OPEN nvim'), child.fn.tabpagenr('$'), child.fn.tabpagenr() }, { true, 2, 2 })
  eq(#child.lua_get('_G.notes'), 2)
end

T['OPENED for a review that is open already goes nowhere either'] = function()
  local top = repo_named('twice')
  local address = host()
  local _, out = start(top, { NVIM = address })
  local id = out[1]:match('^SESSION (%S+)$')
  local res = H.run({ vim.v.progpath, '--clean', '--headless', '--server', address, '--remote-expr',
    ("v:lua.require'agent_review.command'.remote('%s', '%s')"):format(id, top) }, { env = H.env() })
  eq({ res.stdout, child.fn.tabpagenr('$'), child.fn.tabpagenr() }, { 'OPENED', 2, 1 })
end

-- Sets agent_terminal.open in the child, and clears its notes after: the
-- code before warned of a setting it did not know.
local function terminal_open(on)
  child.lua(('require("agent-review").setup({ agent_terminal = { open = %s } }) _G.notes = {}'):format(on))
end

T['agent_terminal.open off: OPEN, and the Neovim opens nothing and notes nothing'] = function()
  local top = repo_named('off')
  local address = host()
  terminal_open(false)
  local code, out = start(top, { NVIM = address })
  eq({ code, vim.startswith(out[4], 'OPEN nvim') }, { 0, true })
  eq({ child.fn.tabpagenr('$'), child.lua_get('_G.notes') }, { 1, {} })
end

T['agent_terminal.open is read at each start'] = function()
  local top = repo_named('again')
  local address = host()
  terminal_open(false)
  local _, out = start(top, { NVIM = address })
  eq({ vim.startswith(out[4], 'OPEN nvim'), child.fn.tabpagenr('$') }, { true, 1 })
  terminal_open(true)
  _, out = start(top, { NVIM = address })
  eq({ out[4], child.fn.tabpagenr('$') }, { 'OPENED', 2 })
end

return T
