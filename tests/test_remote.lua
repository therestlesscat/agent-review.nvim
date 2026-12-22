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
    _G.notes, _G.shown = {}, vim.notify
    vim.notify = function(msg) table.insert(_G.notes, msg) end
    _G.dialogs = {}
    vim.fn.confirm = function(msg, buttons)
      -- The words, with the lines the dialog breaks them into joined again.
      table.insert(_G.dialogs, { (msg:gsub('\n(.)', ' %1')), buttons, vim.api.nvim_get_mode().mode })
      return 1
    end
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

-- Types the command of a COMMAND line in a child Neovim open in another
-- folder, with : pressed first, as a user who pastes it does: typed, or as
-- the text a terminal pastes.
local function run_command(line, pasted)
  start_child()
  child.fn.chdir(H.tmpdir())
  local text = line:gsub('^COMMAND ', '')
  child.api.nvim_input(':')
  if pasted then
    child.api.nvim_paste(text, true, -1)
  else
    child.api.nvim_input((text:gsub('<', '<lt>')))
  end
  child.api.nvim_input('<CR>')
  -- The keys are taken in turn, after the calls that gave them.
  vim.wait(5000, function() return child.fn.tabpagenr('$') > 1 or #child.lua_get('_G.notes') > 0 end, 20)
end

T['the COMMAND line opens the review in a Neovim open in another folder (#6)'] = MiniTest.new_set({
  parametrize = {
    { 'plain' }, { 'a b' }, { "it's" }, { 'back\\slash' }, { 'a\\ b' }, { '100%' }, { 'a|b' }, { 'a<b>' }, { 'tab\there' },
  },
})
T['the COMMAND line opens the review in a Neovim open in another folder (#6)']['in'] = function(name)
  local top = repo_named(name)
  local code, out = start(top)
  local id = out[1]:match('^SESSION (%S+)$')
  eq({ code, out[5]:match('^COMMAND :AgentReview open ') ~= nil }, { 0, true })
  for _, pasted in ipairs({ false, true }) do
    run_command(out[5], pasted)
    eq({ pasted, child.lua_get('_G.notes'), panel_name() }, { pasted, {}, 'agent-review://' .. id .. '/files' })
  end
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
  -- Its COMMAND line is the same words, for a Neovim already open.
  eq(lines[6], 'COMMAND :' .. args[2])
end

T['a repository with a line break in its name is left out of OPEN'] = function()
  local top = repo_named('a\nb')
  local _, out = start(top)
  local id = out[1]:match('^SESSION (%S+)$')
  eq({ out[4], out[5] }, { "OPEN nvim -c 'AgentReview open " .. id .. "'", 'COMMAND :AgentReview open ' .. id })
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
  -- Wide enough for the whole message that says where the review is.
  child.o.columns = 120
  local code, out = start(top, { NVIM = address })
  local id = out[1]:match('^SESSION (%S+)$')
  -- Nothing to open it with is printed: NEXT comes right after.
  eq({ code, #out, out[4], out[5]:match('^%u+') }, { 0, 5, 'OPENED', 'NEXT' })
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

-- Attaches a screen `cols` columns wide to the child, over a socket of its
-- own: a headless Neovim shows no prompt. What Neovim draws is dropped; an
-- RPC channel closes on it ("Invalid channel").
local function screen(cols)
  local ui = vim.fn.sockconnect('pipe', child.v.servername, { on_data = function() end })
  MiniTest.finally(function() pcall(vim.fn.chanclose, ui) end)
  vim.fn.chansend(ui, vim.mpack.encode({ 0, 1, 'nvim_ui_attach', { cols, 24, { ext_linegrid = true } } }))
  eq(vim.wait(2000, function() return #child.api.nvim_list_uis() > 0 end, 20), true)
end

-- Runs `start` in `top` against the Neovim at `address`; returns its fourth
-- line and the seconds it took.
local function timed_start(top, address)
  local before = vim.uv.hrtime()
  local _, out = start(top, { NVIM = address })
  return out[4], (vim.uv.hrtime() - before) / 1e9
end

-- At a prompt Neovim answers no --remote-expr, but it answers what mode it
-- is in. A dialog is a prompt that blocks on 0.10 only; with a screen, 0.11.2
-- shows it in mode c, where remote says busy.
T['OPEN at once when that Neovim waits at a prompt, and nothing opens after it'] = MiniTest.new_set({
  parametrize = { { ':echo "a\\nb"<CR>' }, { ':echo repeat("x\\n", 100)<CR>' }, { ':call confirm("x")<CR>' } },
})
T['OPEN at once when that Neovim waits at a prompt, and nothing opens after it']['in'] = function(keys)
  local top = repo_named('prompt')
  local address = host()
  screen(80)
  child.type_keys(keys)
  eq(vim.wait(2000, function() return child.api.nvim_get_mode().mode ~= 'n' end, 20), true)
  local line, took = timed_start(top, address)
  eq({ vim.startswith(line, 'OPEN nvim'), took < 1 }, { true, true })
  child.type_keys('<Esc>')
  eq(vim.wait(2000, function() return child.api.nvim_get_mode().mode == 'n' end, 20), true)
  vim.uv.sleep(300)
  eq(child.fn.tabpagenr('$'), 1)
end

-- $NVIM is a host and port when that Neovim was started with --listen on one.
T['OPENED from a Neovim that listens on a TCP port'] = function()
  local top = repo_named('tcp')
  host()
  local address = child.fn.serverstart('127.0.0.1:0')
  eq(address:match('^127%.0%.0%.1:%d+$') ~= nil, true)
  local line = timed_start(top, address)
  eq({ line, child.fn.tabpagenr('$') }, { 'OPENED', 2 })
end

-- Blocking too, but no prompt: it ends by itself, and the review opens then,
-- as before the mode was asked. Wide, so that the message that says where
-- the review is shows no prompt of its own.
T['a key of a mapping still pending holds the open until it times out'] = function()
  local top = repo_named('pending')
  local address = host()
  screen(120)
  child.cmd('set timeoutlen=1000')
  child.cmd('nnoremap <Space>a <Nop>')
  child.type_keys('<Space>')
  eq(child.api.nvim_get_mode(), { mode = 'n', blocking = true })
  local line, took = timed_start(top, address)
  eq({ line, took > 0.5, took < 4, child.fn.tabpagenr('$') }, { 'OPENED', true, true, 2 })
end

-- One that answers the mode after 2 seconds, its first bytes at once and the
-- rest then, and then says nothing: the open request gets the time left of
-- the 5 seconds, not 5 more.
T['the open request has the time the mode left, within the 5 seconds'] = function()
  local top = repo_named('slow')
  local path = H.tmpdir() .. '/slow.sock'
  local server = vim.uv.new_pipe(false)
  local held, timer = {}, vim.uv.new_timer()
  server:bind(path)
  server:listen(8, function()
    local client = vim.uv.new_pipe(false)
    server:accept(client)
    table.insert(held, client)
    if #held > 1 then return end
    local answer = vim.mpack.encode({ 1, 1, vim.NIL, { mode = 'n', blocking = false } })
    client:write(answer:sub(1, 6))
    timer:start(2000, 0, function() client:write(answer:sub(7)) end)
  end)
  MiniTest.finally(function()
    timer:close()
    for _, client in ipairs(held) do client:close() end
    server:close()
  end)
  local line, took = timed_start(top, path)
  eq({ vim.startswith(line, 'OPEN nvim'), #held, took > 4.5, took < 6 }, { true, 2, true, true })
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

-- Its mode is n, as outside it, but a command is being typed there; and
-- before Neovim 0.13, Neovim makes no tab there and changes none: a switch
-- back to the user's own tab raised E11. Before 0.13 it also opens with Ctrl-F
-- from input() and from an expression typed after Ctrl-R =.
local cmdwins = { { 'q:', ':' }, { 'q/', '/' }, { 'q?', '?' } }
if vim.fn.has('nvim-0.13') == 0 then
  vim.list_extend(cmdwins, { { ':call input("x")<CR><C-f>', '@' }, { 'i<C-r>=<C-f>', '=' } })
end
T['in the command-line window, remote says busy and tries nothing'] = MiniTest.new_set({ parametrize = cmdwins })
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

-- From Neovim 0.13 the cursor can leave the command-line window open.
if vim.fn.has('nvim-0.13') == 1 then
  T['with the command-line window left open in another window, remote opens the review'] = function()
    local top = repo_named('left')
    local _, out = start(top)
    local id = out[1]:match('^SESSION (%S+)$')
    start_child()
    child.type_keys('q:')
    child.cmd('wincmd p')
    local win = child.api.nvim_get_current_win()
    eq({ child.fn.getcmdwintype(), child.fn.win_gettype() }, { ':', '' })
    eq(child.lua('return require("agent_review.command").remote(...)', { id, top }), 'OPENED')
    eq({ child.fn.tabpagenr('$'), child.api.nvim_get_current_win() }, { 2, win })
  end
end

T['keys typed to a terminal just after OPENED stay in the terminal'] = MiniTest.new_set({
  parametrize = { { 't' }, { 'nt' }, { 'n' } },
})
T['keys typed to a terminal just after OPENED stay in the terminal']['in'] = function(mode)
  local top = repo_named('typing')
  local address = host()
  child.o.columns = 120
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

-- Shows each message for real too, besides noting it: one longer than the
-- space a message has puts Neovim at the hit-enter prompt.
local function shown()
  child.lua([[
    local note = vim.notify
    vim.notify = function(msg, level) note(msg, level) _G.shown(msg, level) end
  ]])
end

-- Keeps the level of each message the child shows, in _G.levels.
local function levels()
  child.lua([[
    _G.levels = {}
    local notify = vim.notify
    vim.notify = function(msg, level) table.insert(_G.levels, level) notify(msg, level) end
  ]])
end

-- Shown after the answer: inside the request, a prompt it caused held the
-- answer until start gave up. The whole message is 73 cells; the space a
-- message has is the width less 12: 72 at 84 columns, 73 at 85.
T['the message that says where the review is fits the screen, or takes its short form'] = MiniTest.new_set({
  parametrize = {
    { 84, 'agent-review: review in tab 2' },
    { 85, 'agent-review: the review is ready in tab 2 (:AgentReview open goes there)' },
  },
})
T['the message that says where the review is fits the screen, or takes its short form']['at'] = function(cols, message)
  local top = repo_named('fits')
  local address = host()
  screen(cols)
  shown()
  local line = timed_start(top, address)
  eq({ line, child.api.nvim_get_mode() }, { 'OPENED', { mode = 'n', blocking = false } })
  eq(vim.wait(1000, function() return #child.lua_get('_G.notes') > 0 end, 20), true)
  eq({ child.lua_get('_G.notes'), child.api.nvim_get_mode() }, { { message }, { mode = 'n', blocking = false } })
end

T['an error and the message that says where the review is show as one, without a prompt'] = function()
  local top = repo_named('both')
  local address = host()
  screen(80)
  shown()
  child.lua([[
    local layout = require('agent_review.ui.layout')
    local open = layout.open
    layout.open = function(...)
      open(...)
      error('no room', 0)
    end
  ]])
  levels()
  local line = timed_start(top, address)
  eq({ line, child.api.nvim_get_mode() }, { 'OPENED', { mode = 'n', blocking = false } })
  -- One message, an error: an error and a message after it are two lines,
  -- a prompt.
  eq(vim.wait(1000, function() return #child.lua_get('_G.notes') > 0 end, 20), true)
  eq({ child.lua_get('_G.notes'), child.lua_get('_G.levels'), child.api.nvim_get_mode() },
    { { 'agent-review: no room; review in tab 2' }, { vim.log.levels.ERROR }, { mode = 'n', blocking = false } })
end

T['an error that opened nothing shows on its own, as an error'] = function()
  local top = repo_named('alone')
  local address = host()
  screen(80)
  shown()
  child.lua([[require('agent_review.ui.layout').open = function() error('no room', 0) end]])
  levels()
  local line = timed_start(top, address)
  eq(vim.startswith(line, 'OPEN nvim'), true)
  eq(vim.wait(1000, function() return #child.lua_get('_G.notes') > 0 end, 20), true)
  eq({ child.lua_get('_G.notes'), child.lua_get('_G.levels'), child.api.nvim_get_mode() },
    { { 'agent-review: no room' }, { vim.log.levels.ERROR }, { mode = 'n', blocking = false } })
end

-- The error first, then where the review is, then the notice, in one error.
T['an error and the version notice join the message that says where the review is'] = function()
  local top = repo_named('notice')
  local address = host()
  screen(120)
  shown()
  child.lua([[
    local layout = require('agent_review.ui.layout')
    local open = layout.open
    layout.open = function(...)
      open(...)
      layout.current().notice = 'the agent runs 99'
      error('no room', 0)
    end
  ]])
  levels()
  local line = timed_start(top, address)
  eq({ line, child.api.nvim_get_mode() }, { 'OPENED', { mode = 'n', blocking = false } })
  eq(vim.wait(1000, function() return #child.lua_get('_G.notes') > 0 end, 20), true)
  eq({ child.lua_get('_G.notes'), child.lua_get('_G.levels'), child.api.nvim_get_mode() }, {
    { 'agent-review: no room; the review is ready in tab 2 (:AgentReview open goes there); the agent runs 99' },
    { vim.log.levels.ERROR }, { mode = 'n', blocking = false },
  })
end

-- The space a message has is less without a status line: 85 columns no
-- longer hold the whole message.
T['the message that says where the review is fits the space a message has, not the width'] = function()
  local top = repo_named('nostatus')
  local address = host()
  child.o.laststatus = 0
  screen(85)
  shown()
  local line = timed_start(top, address)
  eq({ line, child.api.nvim_get_mode() }, { 'OPENED', { mode = 'n', blocking = false } })
  eq(vim.wait(1000, function() return #child.lua_get('_G.notes') > 0 end, 20), true)
  eq({ child.lua_get('_G.notes'), child.api.nvim_get_mode() },
    { { 'agent-review: review in tab 2' }, { mode = 'n', blocking = false } })
end

-- In Terminal mode, Neovim draws -- TERMINAL -- over a message at its next
-- redraw: what remote says is said again once Terminal mode ends. In a
-- terminal of its own in the child, at 120 columns, where the whole message
-- that says where the review is fits.
local function in_terminal()
  screen(120)
  shown()
  child.cmd('terminal cat')
  child.cmd('startinsert')
  eq(vim.wait(2000, function() return child.api.nvim_get_mode().mode == 't' end, 20), true)
end

-- The last line of the child's screen, without the spaces after it.
local function last_line()
  local rows = child.get_screenshot().text
  return (table.concat(rows[#rows]):gsub('%s+$', ''))
end

-- Waits until the child has shown `n` messages, and returns them.
local function notes(n)
  eq(vim.wait(2000, function() return #child.lua_get('_G.notes') >= n end, 20), true)
  return child.lua_get('_G.notes')
end

local READY = 'agent-review: the review is ready in tab 2 (:AgentReview open goes there)'

T['in Terminal mode, the message that says where the review is shows again once it ends'] = function()
  local top = repo_named('terminal')
  local address = host()
  in_terminal()
  eq(timed_start(top, address), 'OPENED')
  eq(notes(1), { READY })
  child.type_keys([[<C-\><C-n>]])
  eq(notes(2), { READY, READY })
  eq(vim.wait(2000, function() return last_line() == READY end, 20), true)
  eq({ child.api.nvim_get_mode().mode, child.fn.tabpagenr() }, { 'nt', 1 })
  -- Said again once only.
  child.cmd('startinsert')
  eq(vim.wait(2000, function() return child.api.nvim_get_mode().mode == 't' end, 20), true)
  child.type_keys([[<C-\><C-n>]])
  vim.uv.sleep(200)
  eq(#child.lua_get('_G.notes'), 2)
end

T['in Terminal mode, an error that opened nothing shows again once it ends'] = function()
  local top = repo_named('terminalerror')
  local address = host()
  child.lua([[require('agent_review.ui.layout').open = function() error('no room', 0) end]])
  in_terminal()
  levels()
  eq(vim.startswith(timed_start(top, address), 'OPEN nvim'), true)
  eq(notes(1), { 'agent-review: no room' })
  -- type_keys raises on the error message the keys bring.
  child.api.nvim_input([[<C-\><C-n>]])
  eq(notes(2), { 'agent-review: no room', 'agent-review: no room' })
  -- One line, no prompt: not shown from inside the autocommand.
  eq({ child.lua_get('_G.levels'), child.api.nvim_get_mode() },
    { { vim.log.levels.ERROR, vim.log.levels.ERROR }, { mode = 'nt', blocking = false } })
end

-- <C-\><C-o> runs one command and goes back to Terminal mode, where the
-- message would be drawn over again.
T['in Terminal mode, one command run with Ctrl-\\ Ctrl-O does not show it again'] = function()
  local top = repo_named('terminalone')
  local address = host()
  in_terminal()
  eq(timed_start(top, address), 'OPENED')
  eq(notes(1), { READY })
  child.type_keys([[<C-\><C-o>:let g:ran = 1<CR>]])
  eq(vim.wait(2000, function() return child.api.nvim_get_mode().mode == 't' end, 20), true)
  eq({ child.g.ran, child.lua_get('_G.notes') }, { 1, { READY } })
  child.type_keys([[<C-\><C-n>]])
  eq(notes(2), { READY, READY })
end

-- Into a window of another buffer, as a click would: Terminal mode ends in
-- Normal mode, not in the terminal's own.
T['in Terminal mode, going to another window shows it again'] = function()
  local top = repo_named('terminalwindow')
  local address = host()
  child.cmd('vnew')
  in_terminal()
  child.cmd('tnoremap <F2> <Cmd>wincmd p<CR>')
  eq(timed_start(top, address), 'OPENED')
  eq(notes(1), { READY })
  child.type_keys('<F2>')
  eq(notes(2), { READY, READY })
  eq(child.api.nvim_get_mode().mode, 'n')
end

-- One command run with Ctrl-\ Ctrl-O that leaves the terminal's window ends
-- Terminal mode too: what it says waits no longer.
T['in Terminal mode, one command with Ctrl-\\ Ctrl-O that leaves its window shows it again'] = function()
  local top = repo_named('terminalleft')
  local address = host()
  child.cmd('vnew')
  in_terminal()
  eq(timed_start(top, address), 'OPENED')
  eq(notes(1), { READY })
  child.type_keys([[<C-\><C-o>:wincmd p<CR>]])
  eq(notes(2), { READY, READY })
  eq(child.bo.buftype, '')
end

T['in Terminal mode, a review closed before it ends is not shown again'] = function()
  local top = repo_named('terminalclosed')
  local address = host()
  child.lua('require("agent-review").setup({ ask_on_close = false })')
  in_terminal()
  eq(timed_start(top, address), 'OPENED')
  eq(notes(1), { READY })
  child.lua([[
    local layout = require('agent_review.ui.layout')
    local review = layout.find(require('agent_review.session').resolve(...))
    layout.close(review)
  ]], { top })
  eq({ child.fn.tabpagenr('$'), child.api.nvim_get_mode().mode }, { 1, 't' })
  local closed = notes(2)
  child.type_keys([[<C-\><C-n>]])
  vim.uv.sleep(200)
  eq(child.lua_get('_G.notes'), closed)
end

-- As a click on its tab would: the review is in front of the user.
T['in Terminal mode, going to the review\'s tab does not show it again'] = function()
  local top = repo_named('terminaltab')
  local address = host()
  in_terminal()
  eq(timed_start(top, address), 'OPENED')
  eq(notes(1), { READY })
  child.api.nvim_set_current_tabpage(child.api.nvim_list_tabpages()[2])
  -- Terminal mode ends at Neovim's next look at it, not at once.
  eq(vim.wait(2000, function() return child.api.nvim_get_mode().mode == 'n' end, 20), true)
  vim.uv.sleep(200)
  eq(child.lua_get('_G.notes'), { READY })
end

-- The newer start replaces what the older one had still to say. The newer
-- review opens next to the terminal's tab, as tab 2, and the older one moves
-- to tab 3: said again too, it would add a fourth message.
T['in Terminal mode, a second start before it ends shows only the newer review again'] = function()
  local top = repo_named('terminaltwice')
  local address = host()
  in_terminal()
  eq(timed_start(top, address), 'OPENED')
  eq(notes(1), { READY })
  eq(timed_start(top, address), 'OPENED')
  eq({ notes(2), child.fn.tabpagenr('$'), child.api.nvim_get_mode().mode }, { { READY, READY }, 3, 't' })
  child.type_keys([[<C-\><C-n>]])
  eq(notes(3), { READY, READY, READY })
  vim.uv.sleep(200)
  eq(#child.lua_get('_G.notes'), 3)
end

-- With its tab number as it is when Terminal mode ends: the review opens as
-- tab 3, after the terminal's tab 2, and is tab 2 once tab 1 has closed.
T['in Terminal mode, it is shown again with the tab number the review has then'] = function()
  local top = repo_named('terminalmoved')
  local address = host()
  child.cmd('tabnew')
  in_terminal()
  eq(timed_start(top, address), 'OPENED')
  eq(notes(1), { 'agent-review: the review is ready in tab 3 (:AgentReview open goes there)' })
  child.cmd('tabclose 1')
  eq({ child.fn.tabpagenr('$'), child.api.nvim_get_mode().mode }, { 2, 't' })
  child.type_keys([[<C-\><C-n>]])
  eq(notes(2)[2], READY)
end

-- Started in Normal mode, the message stays on the last line: Terminal mode
-- entered and left after it says nothing more.
T['started in Normal mode, Terminal mode entered and left after says nothing more'] = function()
  local top = repo_named('normalfirst')
  local address = host()
  screen(120)
  shown()
  child.cmd('terminal cat')
  eq(child.api.nvim_get_mode().mode, 'nt')
  eq(timed_start(top, address), 'OPENED')
  eq(notes(1), { READY })
  child.cmd('startinsert')
  eq(vim.wait(2000, function() return child.api.nvim_get_mode().mode == 't' end, 20), true)
  child.type_keys([[<C-\><C-n>]])
  vim.uv.sleep(200)
  eq(child.lua_get('_G.notes'), { READY })
end

-- Without 'showmode' no -- TERMINAL -- draws over the message.
T['in Terminal mode without showmode, the message is shown once'] = function()
  local top = repo_named('noshowmode')
  local address = host()
  child.o.showmode = false
  in_terminal()
  eq(timed_start(top, address), 'OPENED')
  eq(notes(1), { READY })
  child.type_keys([[<C-\><C-n>]])
  vim.uv.sleep(200)
  eq(child.lua_get('_G.notes'), { READY })
end

-- A repository with a changed file and a review of it, made by a tool at
-- version `tool` when given; the child, started afresh, is in its folder.
local function review_in(name, tool)
  local top = repo_named(name)
  local git = require('agent_review.git')
  assert(require('agent_review.session').create(top, {
    mode = 'worktree', base_commit = git.base_commit(top, 'worktree'), files = {},
    tool = tool and { version = tool, path = H.tool } or nil,
  }))
  start_child()
  child.fn.chdir(top)
  return top
end

-- The mode the child is in once the command typed has run, read after the
-- review's tab is there when `tabs` is given: while the open waits for git,
-- the mode reads ntT or niI.
local function settled(tabs)
  if tabs then eq(vim.wait(2000, function() return child.fn.tabpagenr('$') == tabs end, 20), true) end
  local mode
  eq(vim.wait(2000, function()
    mode = child.api.nvim_get_mode().mode
    return mode == 'n' or mode == 'nt' or mode == 'i' or mode == 'R' or mode == 'Rv' or mode == 't'
  end, 20), true)
  return mode
end

local function in_new_side()
  return child.lua([[
    local review = require('agent_review.ui.layout').current()
    return review ~= nil and vim.api.nvim_get_current_win() == review.new_win
  ]])
end

-- <C-\><C-o> runs one command and goes back to Insert mode in the window it
-- left the cursor in: the review is read in Normal mode, and a key typed
-- after it changes nothing.
T['open with Ctrl-\\ Ctrl-O from Terminal mode stays in Normal mode in the new side'] = function()
  review_in('ctrlterminal')
  in_terminal()
  child.type_keys([[<C-\><C-o>:AgentReview open<CR>]])
  eq({ settled(2), in_new_side() }, { 'n', true })
  child.type_keys('<CR>')
  eq({ child.api.nvim_get_mode().mode, child.bo.modified }, { 'n', false })
end

T['open with Ctrl-O from Insert mode stays in Normal mode in the new side'] = MiniTest.new_set({
  parametrize = { { 'i' }, { 'R' }, { 'gR' } },
})
T['open with Ctrl-O from Insert mode stays in Normal mode in the new side']['from'] = function(key)
  review_in('ctrlinsert')
  child.cmd('edit a.txt')
  child.type_keys(key, '<C-o>:AgentReview open<CR>')
  eq({ settled(2), in_new_side(), child.lua_get('_G.notes') }, { 'n', true, {} })
end

T['open with Ctrl-\\ Ctrl-O of a review open in another tab stays in Normal mode there'] = function()
  review_in('ctrlagain')
  child.cmd('AgentReview open')
  child.cmd('tabnext 1')
  in_terminal()
  child.type_keys([[<C-\><C-o>:AgentReview open<CR>]])
  eq({ child.fn.tabpagenr(), settled(), in_new_side() }, { 2, 'n', true })
end

-- The cursor stays where it was: Neovim goes back to the mode it came from.
T['guard: open with Ctrl-O from Insert mode in the new side of the review stays in Insert mode'] = function()
  review_in('ctrlside')
  child.cmd('AgentReview open')
  eq(in_new_side(), true)
  child.type_keys('i', '<C-o>:AgentReview open<CR>')
  eq({ settled(), in_new_side(), child.fn.tabpagenr('$') }, { 'i', true, 2 })
end

T['guard: open with Ctrl-\\ Ctrl-O from a terminal in the review\'s tab goes back to Terminal mode'] = function()
  review_in('ctrlinside')
  child.cmd('AgentReview open')
  child.cmd('split')
  in_terminal()
  child.type_keys([[<C-\><C-o>:AgentReview open<CR>]])
  eq({ settled(), child.bo.buftype, child.fn.tabpagenr('$') }, { 't', 'terminal', 2 })
end

-- Nothing opened, so nothing to read: Neovim goes back to Insert mode where
-- the command was typed.
T['guard: an open with Ctrl-O that fails goes back to Insert mode'] = function()
  local top = repo_named('ctrlfails')
  start_child()
  child.fn.chdir(top)
  child.cmd('edit a.txt')
  child.type_keys('i', '<C-o>:AgentReview open<CR>')
  eq(notes(1)[1]:match('^agent%-review: no review') ~= nil, true)
  eq({ settled(), child.fn.bufname(), child.fn.tabpagenr('$') }, { 'i', 'a.txt', 1 })
end

-- Back in Insert mode, -- INSERT -- drew over it. :stopinsert clears the
-- last line too: the notice is shown after it.
T['the version notice shows after an open with Ctrl-O'] = function()
  review_in('ctrlnotice', '0.1.0-dev.4')
  screen(160)
  shown()
  child.cmd('edit a.txt')
  child.type_keys('i', '<C-o>:AgentReview open<CR>')
  eq({ settled(2), in_new_side() }, { 'n', true })
  local own = child.lua('return require("agent_review.version").version')
  local notice = ("agent-review: the agent runs 0.1.0-dev.4, this Neovim %s: update the agent's plugin (README, Updating)")
    :format(own)
  eq(vim.wait(2000, function() return last_line() == notice end, 20), true)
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


T['a Neovim whose plugin does not work with the tool: REFUSED and why, nothing opens'] = function()
  local top = repo_named('refused')
  local address = host()
  child.lua('require("agent_review.version").OLDEST_TOOL = "99.0.0"')
  local code, out = start(top, { NVIM = address })
  local own = require('agent_review.version').version
  local why = ("update the agent's plugin (README, Updating) and start a new review: %s started this one, "
    .. 'and this Neovim has %s'):format(own, own)
  eq({ code, #out, out[4], out[5]:match('^%u+'), child.fn.tabpagenr('$') }, { 0, 5, 'REFUSED ' .. why, 'NEXT', 1 })
  eq(vim.wait(2000, function() return #child.lua_get('_G.dialogs') > 0 end, 20), true)
  eq({ child.lua_get('_G.dialogs'), child.lua_get('_G.notes') }, { { { 'agent-review: ' .. why .. '\n', '&OK', 'n' } }, {} })
end

-- Typed in the agent's terminal, Enter or o would answer the dialog unread.
T['in Terminal mode, the refusal waits for Terminal mode to end'] = function()
  local top = repo_named('refusedterminal')
  local address = host()
  child.lua('require("agent_review.version").OLDEST_TOOL = "99.0.0"')
  in_terminal()
  eq(vim.startswith(timed_start(top, address), 'REFUSED '), true)
  vim.uv.sleep(200)
  eq({ child.lua_get('_G.dialogs'), child.api.nvim_get_mode().mode }, { {}, 't' })
  -- One command run with Ctrl-\ Ctrl-O goes back to Terminal mode: still no dialog.
  child.type_keys([[<C-\><C-o>:let g:ran = 1<CR>]])
  eq(vim.wait(2000, function() return child.api.nvim_get_mode().mode == 't' end, 20), true)
  vim.uv.sleep(200)
  eq({ child.g.ran, child.lua_get('_G.dialogs') }, { 1, {} })
  child.type_keys([[<C-\><C-n>]])
  eq(vim.wait(2000, function() return #child.lua_get('_G.dialogs') > 0 end, 20), true)
  local said = child.lua_get('_G.dialogs')
  eq({ #said, said[1][1]:find("update the agent's plugin", 1, true) ~= nil, said[1][3], child.lua_get('_G.notes') },
    { 1, true, 'nt', {} })
  -- Shown once only.
  child.cmd('startinsert')
  eq(vim.wait(2000, function() return child.api.nvim_get_mode().mode == 't' end, 20), true)
  child.type_keys([[<C-\><C-n>]])
  vim.uv.sleep(200)
  eq(#child.lua_get('_G.dialogs'), 1)
end

T['in Terminal mode, of two refusals waiting, the newer is shown alone'] = function()
  local top = repo_named('refusedtwice')
  local address = host()
  child.lua('require("agent_review.version").OLDEST_TOOL = "99.0.0"')
  in_terminal()
  local first = timed_start(top, address)
  vim.uv.sleep(1100)
  -- So that the two refusals say different things.
  child.lua('require("agent_review.version").version = "0.2.98"')
  local second = timed_start(top, address)
  eq({ vim.startswith(first, 'REFUSED '), vim.startswith(second, 'REFUSED ') }, { true, true })
  child.type_keys([[<C-\><C-n>]])
  eq(vim.wait(2000, function() return #child.lua_get('_G.dialogs') > 0 end, 20), true)
  vim.uv.sleep(200)
  local said = child.lua_get('_G.dialogs')
  eq({ #said, vim.endswith(said[1][1], 'this Neovim has 0.2.98\n') }, { 1, true })
end

-- Out of Terminal mode and on into Insert mode in a file, as Ctrl-\ Ctrl-O
-- with a move to another window does: the dialog waits for Normal mode.
T['in Terminal mode, the refusal waits through Insert mode in a file'] = function()
  local top = repo_named('refusedinsert')
  local address = host()
  child.lua('require("agent_review.version").OLDEST_TOOL = "99.0.0"')
  child.cmd('vnew')
  in_terminal()
  eq(vim.startswith(timed_start(top, address), 'REFUSED '), true)
  child.type_keys([[<C-\><C-o><C-w>p]])
  eq(vim.wait(2000, function() return child.api.nvim_get_mode().mode == 'i' end, 20), true)
  vim.uv.sleep(200)
  eq(child.lua_get('_G.dialogs'), {})
  child.type_keys('<Esc>')
  eq(vim.wait(2000, function() return #child.lua_get('_G.dialogs') > 0 end, 20), true)
  eq(vim.tbl_map(function(d) return d[3] end, child.lua_get('_G.dialogs')), { 'n' })
end

-- A mapping that leaves Terminal mode for another terminal, where an
-- autocommand starts Terminal mode again: the dialog waits on.
T['in Terminal mode, the refusal waits through a move to another terminal'] = function()
  local top = repo_named('refusedother')
  local address = host()
  child.lua('require("agent_review.version").OLDEST_TOOL = "99.0.0"')
  child.cmd('terminal cat')
  child.cmd('vnew')
  in_terminal()
  child.cmd('autocmd WinEnter term://* startinsert')
  child.cmd([[tnoremap <F3> <C-\><C-n><C-w>p]])
  eq(vim.startswith(timed_start(top, address), 'REFUSED '), true)
  child.type_keys('<F3>')
  vim.uv.sleep(200)
  eq({ child.lua_get('_G.dialogs'), child.api.nvim_get_mode().mode }, { {}, 't' })
  child.type_keys([[<C-\><C-n>]])
  eq(vim.wait(2000, function() return #child.lua_get('_G.dialogs') > 0 end, 20), true)
  eq(vim.tbl_map(function(d) return d[3] end, child.lua_get('_G.dialogs')), { 'nt' })
end

-- Asked for by the user, in Terminal mode too.
T['in Terminal mode, :AgentReview open of a refused review shows the dialog at once'] = function()
  local top = repo_named('refusedcmd')
  start_child()
  child.lua('require("agent_review.version").OLDEST_TOOL = "99.0.0"')
  local _, out = start(top, {})
  local id = out[1]:match('^SESSION (%S+)$')
  in_terminal()
  child.cmd(('tnoremap <F4> <Cmd>AgentReview open %s %s<CR>'):format(id, top))
  child.type_keys('<F4>')
  eq(vim.wait(2000, function() return #child.lua_get('_G.dialogs') > 0 end, 20), true)
  local said = child.lua_get('_G.dialogs')
  eq({ #said, said[1][3], child.fn.tabpagenr('$') }, { 1, 't', 1 })
end

-- The same when the user opens a review that works: with Ctrl-\ Ctrl-O from
-- the terminal, which ends Terminal mode as the review opens.
T['in Terminal mode, a refusal still waiting is dropped when :AgentReview open opens a review'] = function()
  local top = repo_named('refusedthenmine')
  local address = host()
  local oldest = child.lua_get('require("agent_review.version").OLDEST_TOOL')
  child.lua('require("agent_review.version").OLDEST_TOOL = "99.0.0"')
  in_terminal()
  local _, out = start(top, { NVIM = address })
  eq(vim.startswith(out[4], 'REFUSED '), true)
  local id = out[1]:match('^SESSION (%S+)$')
  child.lua(('require("agent_review.version").OLDEST_TOOL = %q'):format(oldest))
  child.type_keys(([[<C-\><C-o>:AgentReview open %s %s<CR>]]):format(id, top))
  eq(vim.wait(2000, function() return child.fn.tabpagenr('$') == 2 end, 20), true)
  vim.uv.sleep(200)
  eq(child.lua_get('_G.dialogs'), {})
end

-- Once the review opens, what an older start had to say no longer holds.
T['in Terminal mode, a refusal still waiting is dropped when a later start opens the review'] = function()
  local top = repo_named('refusedthenopened')
  local address = host()
  local oldest = child.lua_get('require("agent_review.version").OLDEST_TOOL')
  child.lua('require("agent_review.version").OLDEST_TOOL = "99.0.0"')
  in_terminal()
  eq(vim.startswith(timed_start(top, address), 'REFUSED '), true)
  vim.uv.sleep(1100)
  child.lua(('require("agent_review.version").OLDEST_TOOL = %q'):format(oldest))
  eq(timed_start(top, address), 'OPENED')
  child.type_keys([[<C-\><C-n>]])
  eq(notes(2), { READY, READY })
  vim.uv.sleep(200)
  eq(child.lua_get('_G.dialogs'), {})
end

return T
