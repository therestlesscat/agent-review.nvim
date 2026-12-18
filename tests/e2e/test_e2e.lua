-- A whole review, end to end: the agent's side is tests/e2e/agent.sh, which
-- runs the tool as the skill says; the user's side is a Neovim with the
-- plugin, driven by keys. Nothing between them is made by the test: each
-- reads what the other wrote, through the tool's files and Neovim's server.
local H = dofile('tests/helpers.lua')
local eq = MiniTest.expect.equality

-- The user's Neovim, and in case 3 a second one, without the plugin, whose
-- terminal the agent runs in.
local child = MiniTest.new_child_neovim()
local bare = MiniTest.new_child_neovim()

local T = MiniTest.new_set({
  hooks = {
    post_once = function()
      child.stop()
      bare.stop()
    end,
  },
})

local AGENT = H.root .. '/tests/e2e/agent.sh'

-- The tool the agent runs and the plugin in the user's Neovim: this version,
-- but for the cases with a released one.
local tool, plugin = H.tool, H.root

-- A repository with a.lua and b.lua changed; returns its top folder and the
-- path of the agent's log.
local function repo()
  local top = H.repo()
  H.write(top .. '/a.lua', 'old\n')
  H.write(top .. '/b.lua', 'b = 1\n')
  H.commit_all(top)
  H.write(top .. '/a.lua', 'local a = 1\nlocal b = 2\nlocal c = 3\nlocal d = 4\n')
  H.write(top .. '/b.lua', 'b = 2\n')
  return top, H.tmpdir() .. '/agent.log'
end

local function read_log(log)
  local f = io.open(log, 'rb')
  if not f then return '' end
  local text = f:read('a')
  f:close()
  return text
end

-- Waits at most 5 s for `fn` to hold, and fails, with the agent's log, if it
-- does not. It stops waiting as soon as the agent script has ended.
local function poll(log, what, fn)
  vim.wait(5000, function()
    if fn() then return true end
    local text = read_log(log)
    return text:find('\nDONE\n', 1, true) ~= nil or text:find('UNEXPECTED', 1, true) ~= nil
  end, 50)
  if not fn() then error(('%s: not seen in 5 s. The agent log:\n%s'):format(what, read_log(log)), 2) end
end

-- The process of the agent's wait on the session in `dir`, while it runs.
local function wait_pid(dir)
  local f = io.open(dir .. '/wait.lock', 'rb')
  if not f then return nil end
  local ok, lock = pcall(vim.json.decode, f:read('a'))
  f:close()
  if ok and type(lock) == 'table' and type(lock.pid) == 'number' and vim.uv.kill(lock.pid, 0) == 0 then
    return lock.pid
  end
end

-- Starts the user's Neovim, with the plugin.
local function start_child()
  child.restart({ '--cmd', 'set runtimepath^=' .. vim.fn.fnameescape(plugin) })
  child.o.columns, child.o.lines = 160, 40
  child.lua([[
    vim.g.maplocalleader = ','
    require('agent-review').setup({ poll_interval_ms = 100 })
    _G.notes = {}
    vim.notify = function(msg) table.insert(_G.notes, msg) end
    -- No question is expected: Finish opens a window, and Send finds no
    -- unsaved file. One that comes all the same gets its first choice.
    vim.fn.confirm = function() return 1 end
    function _G.wins()
      local w = vim.tbl_filter(function(win) return vim.api.nvim_win_get_config(win).relative == '' end,
        vim.api.nvim_tabpage_list_wins(0))
      return { panel = w[1], old = w[2], new = w[3] }
    end
    -- What the user sees once both replies are in: line 2 of the new side, the
    -- hidden b.lua, the notes at the ends of lines, the panel's count.
    function _G.seen(top)
      local new = vim.api.nvim_win_get_buf(wins().new)
      local notes = {}
      local ns = require('agent_review.ui.layout').current().ns
      for _, m in ipairs(vim.api.nvim_buf_get_extmarks(new, ns, 0, -1, { details = true })) do
        if m[4].virt_text then table.insert(notes, { m[2] + 1, m[4].virt_text[1][1], m[4].virt_text[1][2] }) end
      end
      return {
        line = vim.api.nvim_buf_get_lines(new, 1, 2, false)[1],
        b = vim.api.nvim_buf_get_lines(vim.fn.bufnr(top .. '/b.lua'), 0, -1, false),
        notes = notes,
        count = vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(wins().panel), 1, 2, false)[1],
      }
    end
  ]])
end

-- Ends the process group `pgid`, the agent script and what it runs, when
-- the case ends, and waits until it is gone; a Neovim that is quit takes a
-- moment to end its terminal's processes. A busy `nvim -l` can ignore the
-- first signal, so KILL follows.
local function ends_with_case(pgid)
  MiniTest.finally(function()
    local function gone() return vim.uv.kill(-pgid, 0) ~= 0 end
    if gone() then return end
    vim.uv.kill(-pgid, 'sigterm')
    if not vim.wait(2000, gone, 20) then
      vim.uv.kill(-pgid, 'sigkill')
      vim.wait(1000, gone, 20)
    end
  end)
end

-- Runs the agent script in a terminal of `nvim`, in the repository `top`.
-- Its exit code goes into g:agent_status: jobwait() no longer knows a
-- terminal's job once it has ended.
local function in_terminal(nvim, top, log)
  nvim.fn.chdir(top)
  nvim.cmd('autocmd TermClose * let g:agent_status = v:event.status')
  nvim.cmd(('terminal sh %s %s %s'):format(
    -- Escaped for :terminal too, which expands % and # in its command.
    vim.fn.shellescape(AGENT, 1), vim.fn.shellescape(tool, 1), vim.fn.shellescape(log, 1)))
  -- A terminal's job leads a process group of its own.
  ends_with_case(nvim.lua_get('vim.fn.jobpid(vim.b.terminal_job_id)'))
end

-- Waits for the end of the terminal's job in `nvim`; returns its exit code.
local function status(nvim)
  vim.wait(5000, function() return nvim.g.agent_status ~= vim.NIL and nvim.g.agent_status ~= nil end, 50)
  return nvim.g.agent_status
end

-- Opens the review in the child from the OPEN line in the agent's log, as
-- the user would run it, from another folder.
local function open_line(log)
  poll(log, 'OPEN', function() return read_log(log):find('\nNEXT ', 1, true) ~= nil end)
  local line = read_log(log):match('\nOPEN ([^\n]+)')
  -- The line's arguments, read as a shell reads them.
  local fake = H.tmpdir()
  H.write(fake .. '/nvim', '#!/bin/sh\nfor a do printf "%s\\0" "$a"; done\n', true)
  local res = H.run({ 'sh', '-c', line }, { env = H.env({ PATH = fake .. ':' .. vim.env.PATH }) })
  local args = vim.split(res.stdout, '\0', { trimempty = true })
  eq({ res.code, #args, args[1] }, { 0, 2, '-c' })
  child.fn.chdir(H.tmpdir())
  child.cmd(args[2])
end

local function go(name) child.lua('vim.api.nvim_set_current_win(wins()[...])', { name }) end

-- What the user does once the review is open in the current tab of the
-- child, and what they see; then the agent's log, read in order. The review
-- is finished with the `final` comment, when there is one.
local function review(top, log, final)
  poll(log, "start's lines", function() return read_log(log):find('\nNEXT ', 1, true) ~= nil end)
  local id = read_log(log):match('^SESSION (%S+)\n')
  local dir = top .. '/.agent-review/' .. id
  for _, path in ipairs({ 'b.lua', 'a.lua' }) do
    go('panel')
    child.fn.search('\\V' .. path)
    child.type_keys('<CR>')
  end
  go('new')
  child.api.nvim_win_set_cursor(0, { 2, 0 })
  child.type_keys(',c', 'Rename b.', '<C-s>')
  go('new')
  child.api.nvim_win_set_cursor(0, { 4, 0 })
  child.type_keys(',q', 'What is d?', '<C-s>')

  -- Sent while the agent's wait runs, so that it has to wake.
  poll(log, 'the first wait', function() return wait_pid(dir) ~= nil end)
  local first = wait_pid(dir)
  go('new')
  child.type_keys(',s')
  local notes = child.lua_get('_G.notes')
  eq(notes[#notes], 'agent-review: batch 1 sent: C1 C2')
  -- What the user typed is what the agent reads.
  local text = H.read(dir .. '/batches/1.md')
  eq({ text:find('\n> Rename b.\n', 1, true) ~= nil, text:find('\n> What is d?\n', 1, true) ~= nil }, { true, true })

  poll(log, 'both replies', function()
    local seen = child.lua('return seen(...)', { top })
    return #seen.notes == 2 and seen.notes[2][2] == 'C2 question · answered'
  end)
  eq(child.lua('return seen(...)', { top }), {
    line = 'local bee = 2',
    b = { "b = 'agent'" },
    notes = { { 2, 'C1 change · fixed', 'AgentReviewDone' }, { 4, 'C2 question · answered', 'AgentReviewDone' } },
    count = '2 replied',
  })

  -- Finished while the agent's third wait runs, after its status.
  poll(log, 'the third wait', function()
    local pid = wait_pid(dir)
    return read_log(log):find('\nUNANSWERED none\n', 1, true) ~= nil and pid ~= nil and pid ~= first
  end)
  go('new')
  child.type_keys(',f')
  if final then child.type_keys(final) end
  child.type_keys('<C-s>')
  poll(log, 'the end of the agent script', function() return read_log(log):find('\nDONE\n', 1, true) ~= nil end)

  local said = {}
  for line in read_log(log):gmatch('[^\n]+') do
    local word = line:match('^(%u+)')
    if word == 'OPEN' or word == 'OPENED' or word == 'AGAIN' or word == 'DONE' or word == 'FILE' then
      table.insert(said, word)
    elseif word == 'EVENT' or word == 'COMMENTS' or word == 'REPLIED' or word == 'STATE' or word == 'UNANSWERED'
      or word == 'UNEXPECTED' or word == 'FINAL' then
      table.insert(said, line)
    end
  end
  return said
end

-- What the agent's log says after the line on how the review opened.
local AFTER = {
  'EVENT batch 1', 'FILE', 'COMMENTS C1 C2', 'REPLIED C1 fixed',
  'EVENT batch 1', 'FILE', 'COMMENTS C2', 'AGAIN', 'REPLIED C2 answered', 'STATE open', 'UNANSWERED none',
  'EVENT finish', 'DONE',
}

T['the agent in a terminal of the Neovim with the plugin: the review opens there'] = function()
  local top, log = repo()
  start_child()
  in_terminal(child, top, log)
  poll(log, 'OPENED', function() return child.fn.tabpagenr('$') == 2 end)
  child.cmd('tabnext 2')
  eq(review(top, log), vim.list_extend({ 'OPENED' }, AFTER))
  eq(status(child), 0)
end

T['the agent in a terminal of its own: the review opens from the OPEN line'] = function()
  local top, log = repo()
  -- In a process group of its own, so that the wait it runs is stopped with it.
  local agent = vim.system({ 'sh', AGENT, tool, log }, {
    cwd = top, detach = true, clear_env = true, env = require('agent_review.process_env').exact(H.env()),
  })
  ends_with_case(agent.pid)
  start_child()
  open_line(log)
  eq(review(top, log), vim.list_extend({ 'OPEN' }, AFTER))
  eq(agent:wait(5000).code, 0)
end

T['a final comment written when finishing reaches the agent'] = function()
  local top, log = repo()
  local agent = vim.system({ 'sh', AGENT, tool, log }, {
    cwd = top, detach = true, clear_env = true, env = require('agent_review.process_env').exact(H.env()),
  })
  ends_with_case(agent.pid)
  start_child()
  open_line(log)
  local after = vim.list_slice(AFTER, 1, #AFTER - 1)
  vim.list_extend(after, { 'FILE', 'FINAL Looks good, commit it.', 'DONE' })
  eq(review(top, log, 'Looks good, commit it.'), vim.list_extend({ 'OPEN' }, after))
  eq(agent:wait(5000).code, 0)
end

T['the agent in a terminal of a Neovim without the plugin: the review opens from the OPEN line'] = function()
  local top, log = repo()
  bare.restart()
  in_terminal(bare, top, log)
  start_child()
  open_line(log)
  eq(review(top, log), vim.list_extend({ 'OPEN' }, AFTER))
  eq(status(bare), 0)
end

-- A review with one side at a released version (tests/run). When one fails
-- after a change to what the two sides exchange, either keep that version
-- working, or have it refused: raise VERSION in session.lua when its plugin
-- is what stopped working, set OLDEST_TOOL in version.lua when its tool is,
-- and have the cases of that side expect the refusal.
T['tests/run names a released version'] = function()
  eq((vim.env.AGENT_REVIEW_TEST_RELEASED or '') ~= '', true)
end

for _, rev in ipairs(vim.split(vim.env.AGENT_REVIEW_TEST_RELEASED or '', ' ', { trimempty = true })) do
  for _, side in ipairs({ 'tool', 'plugin' }) do
    for _, name in ipairs({
      'the agent in a terminal of the Neovim with the plugin: the review opens there',
      'a final comment written when finishing reaches the agent',
    }) do
      T[('the %s of %s: %s'):format(side, rev:sub(1, 7), name)] = function()
        local old = H.root .. '/deps/released/' .. rev
        if not vim.uv.fs_stat(old) then error('git has no commit ' .. rev .. ' (tests/run): fetch it') end
        -- Not left over from another case in the same Neovim.
        eq({ tool, plugin }, { H.tool, H.root })
        MiniTest.finally(function() tool, plugin = H.tool, H.root end)
        if side == 'tool' then tool = old .. '/bin/agent-review' else plugin = old end
        T[name]()
      end
    end
  end
end

return T
