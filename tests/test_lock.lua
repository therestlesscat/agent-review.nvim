-- The lock of the Neovim that owns a review (lua/agent_review/ui/layout.lua):
-- one Neovim writes a review, any other shows it read-only.
local H = dofile('tests/helpers.lua')
local eq = MiniTest.expect.equality

local a = MiniTest.new_child_neovim()
local b = MiniTest.new_child_neovim()

local top, dir

-- Starts `child` with the plugin, in the repository.
local function start(child)
  child.restart({ '--cmd', 'set runtimepath^=' .. vim.fn.fnameescape(H.root) })
  -- Closing an open review asks whether to finish it.
  H.leave_open(child)
  child.lua([[
    _G.notes = {}
    vim.notify = function(msg) table.insert(_G.notes, msg) end
  ]])
  child.fn.chdir(top)
end

-- A repository with a changed file and a session, and both Neovims in it.
local function prepare()
  top = H.repo()
  H.write(top .. '/a.txt', 'one\n')
  H.commit_all(top)
  H.write(top .. '/a.txt', 'two\n')
  local base = require('agent_review.git').base_commit(top, 'worktree')
  dir = top .. '/.agent-review/' .. assert(require('agent_review.session').create(top,
    { mode = 'worktree', base_commit = base, files = {} }))
  start(a)
  start(b)
end

local function lock() return vim.json.decode(H.read(dir .. '/nvim.lock')) end
local function has_lock() return vim.uv.fs_lstat(dir .. '/nvim.lock') ~= nil end
local function write_lock(data) H.write(dir .. '/nvim.lock', vim.json.encode(vim.tbl_extend('force', { version = 1 }, data))) end
-- Why the review in this tab of `child` is read-only, or vim.NIL.
local function read_only(child)
  return child.lua('local r = require("agent_review.ui.layout").current() return r and r.read_only or vim.NIL')
end
-- The line of the panel that says why the review is read-only.
local function reason_line(child)
  return child.lua('return vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(vim.api.nvim_tabpage_list_wins(0)[1]), 2, 3, false)[1]')
end
local function notes(child) return child.lua('local n = _G.notes _G.notes = {} return n') end
local function check(child) child.lua('require("agent_review.ui.layout").check()') end
local function owns(child) return child.lua('return require("agent_review.ui.layout").owns(require("agent_review.ui.layout").current())') end

local function dead_pid()
  local gone = vim.system({ 'true' })
  gone:wait()
  return gone.pid
end

local T = MiniTest.new_set({ hooks = { post_once = function() a.stop() b.stop() end } })

T['the first Neovim takes the lock, with its process and its address'] = function()
  a.cmd('AgentReview open')
  local data = lock()
  eq({ data.version, data.pid, data.address, #data.token, data.released },
    { 1, a.fn.getpid(), a.v.servername, 32, nil })
  eq({ read_only(a), reason_line(a), owns(a) }, { vim.NIL, '', true })
end

T['a second Neovim is read-only and names the process'] = function()
  a.cmd('AgentReview open')
  local before = H.read(dir .. '/nvim.lock')
  b.cmd('AgentReview open')
  local why = ('open in another Neovim (process %d)'):format(a.fn.getpid())
  eq({ read_only(b), reason_line(b), owns(b), H.read(dir .. '/nvim.lock') }, { why, 'Read-only: ' .. why, false, before })
end

T['a lock that is free is taken'] = MiniTest.new_set({
  parametrize = { { 'a process that is gone' }, { 'released' }, { 'this Neovim' } },
})
T['a lock that is free is taken']['of'] = function(kind)
  local pid = kind == 'a process that is gone' and dead_pid() or kind == 'released' and vim.uv.os_getpid() or a.fn.getpid()
  write_lock({ pid = pid, token = 'x', released = kind == 'released' or nil })
  a.cmd('AgentReview open')
  eq({ read_only(a), lock().pid, lock().token ~= 'x' }, { vim.NIL, a.fn.getpid(), true })
end

T['closing the tab gives the lock up, and the next Neovim takes it'] = MiniTest.new_set({
  parametrize = { { 'AgentReview close' }, { 'quit' }, { 'tabclose' } },
})
T['closing the tab gives the lock up, and the next Neovim takes it']['by'] = function(command)
  a.cmd('AgentReview open')
  local token = lock().token
  a.cmd(command)
  a.lua('vim.wait(20)')
  eq({ lock().token, lock().released }, { token, true })
  b.cmd('AgentReview open')
  eq({ read_only(b), lock().pid }, { vim.NIL, b.fn.getpid() })
end

T['leaving Neovim gives the lock up'] = function()
  a.cmd('AgentReview open')
  local token = lock().token
  pcall(a.cmd, 'qall!')
  eq(vim.wait(5000, function() return lock().released == true end, 20), true)
  eq(lock().token, token)
end

T['open! takes the lock, and the first Neovim turns read-only when it looks'] = function()
  a.cmd('AgentReview open')
  b.cmd('AgentReview open!')
  eq({ read_only(b), lock().pid }, { vim.NIL, b.fn.getpid() })
  eq({ read_only(a), owns(a) }, { vim.NIL, false })
  check(a)
  local why = ('taken over by another Neovim (process %d)'):format(b.fn.getpid())
  eq({ read_only(a), reason_line(a), notes(a) }, { why, 'Read-only: ' .. why, { 'agent-review: this review is ' .. why } })
  check(a)
  eq(notes(a), {})
  -- Its release changes nothing now.
  a.cmd('AgentReview close')
  eq({ lock().pid, lock().released }, { b.fn.getpid(), nil })
end

T['open and open! in a tab that is read-only try again'] = function()
  a.cmd('AgentReview open')
  b.cmd('AgentReview open')
  b.cmd('AgentReview open')
  eq(read_only(b) ~= vim.NIL, true)
  b.cmd('AgentReview open!')
  eq({ read_only(b), reason_line(b), b.fn.tabpagenr('$'), lock().pid }, { vim.NIL, '', 2, b.fn.getpid() })
  check(a)
  a.cmd('AgentReview close')
  -- Released by b now? No: b has it. a lost it, so a plain open in a is read-only.
  a.cmd('AgentReview open')
  eq(read_only(a), ('open in another Neovim (process %d)'):format(b.fn.getpid()))
  b.cmd('AgentReview close')
  a.cmd('AgentReview open')
  eq({ read_only(a), lock().pid }, { vim.NIL, a.fn.getpid() })
end

T['a finished and a replaced review take no lock'] = MiniTest.new_set({
  parametrize = { { 'events.jsonl', '{"type":"finish","seq":1}\n', 'finished' }, { 'closed', '{}', 'replaced by a newer review' } },
})
T['a finished and a replaced review take no lock']['by'] = function(file, text, why)
  H.write(dir .. '/' .. file, text)
  -- Without an id, open looks for one that is open.
  a.cmd('AgentReview open ' .. vim.fs.basename(dir))
  eq({ read_only(a), has_lock() }, { why, false })
  a.cmd('AgentReview open!')
  eq({ read_only(a), has_lock() }, { why, false })
end

T['a review that is finished while it is open turns read-only when it looks'] = function()
  a.cmd('AgentReview open')
  H.write(dir .. '/events.jsonl', '{"type":"finish","seq":1}\n')
  check(a)
  eq({ read_only(a), notes(a) }, { 'finished', { 'agent-review: this review is finished' } })
end

T['a lock that cannot be read makes it read-only, and open! takes it'] = function()
  H.write(dir .. '/nvim.lock', 'nonsense')
  a.cmd('AgentReview open')
  eq(read_only(a), dir .. '/nvim.lock is damaged: not a JSON object with a version')
  a.cmd('AgentReview open!')
  eq({ read_only(a), lock().pid }, { vim.NIL, a.fn.getpid() })
end

T['a lock that is damaged while it is held makes the review read-only'] = function()
  a.cmd('AgentReview open')
  H.write(dir .. '/nvim.lock', 'nonsense')
  eq(owns(a), false)
  check(a)
  eq(read_only(a), dir .. '/nvim.lock is damaged: not a JSON object with a version')
end

T['a lock that cannot be written makes the review read-only'] = function()
  vim.fn.setfperm(dir, 'r-xr-xr-x')
  MiniTest.finally(function() vim.fn.setfperm(dir, 'rwxr-xr-x') end)
  a.cmd('AgentReview open')
  local why = read_only(a)
  eq({ type(why), has_lock(), owns(a) }, { 'string', false, false })
  eq(why:find('EACCES', 1, true) ~= nil, true)
end

T['open! in a tab whose lock was taken takes it back'] = function()
  a.cmd('AgentReview open')
  b.cmd('AgentReview open!')
  check(a)
  a.cmd('AgentReview open!')
  eq({ read_only(a), lock().pid, owns(a), a.fn.tabpagenr('$') }, { vim.NIL, a.fn.getpid(), true, 2 })
end

T['a state that could not be read once is forgotten when it can be read again'] = function()
  a.cmd('AgentReview open')
  H.write(dir .. '/events.jsonl', 'nonsense\n')
  check(a)
  eq(read_only(a), dir .. '/events.jsonl is damaged: line 1 is not an event')
  vim.uv.fs_unlink(dir .. '/events.jsonl')
  check(a)
  eq({ read_only(a), reason_line(a), owns(a) }, { vim.NIL, '', true })
end

T['the lock is read once when it is looked at'] = function()
  a.cmd('AgentReview open')
  a.lua([[
    local files = require('agent_review.files')
    local real, n = files.lock_owner, 0
    files.lock_owner = function(...)
      n = n + 1
      if n == 1 then return { pid = 1, token = 'other', alive = true, time = os.time() } end
      return nil
    end
    _G.restore = function() files.lock_owner = real end
  ]])
  check(a)
  a.lua('_G.restore()')
  eq({ read_only(a), a.v.errmsg }, { 'taken over by another Neovim (process 1)', '' })
end

T['a third Neovim that takes the lock is named by the others'] = function()
  local c = MiniTest.new_child_neovim()
  MiniTest.finally(c.stop)
  start(c)
  a.cmd('AgentReview open')
  b.cmd('AgentReview open')
  c.cmd('AgentReview open!')
  check(a)
  check(b)
  local why = ('taken over by another Neovim (process %d)'):format(c.fn.getpid())
  eq({ read_only(a), read_only(b) }, { why, ('open in another Neovim (process %d)'):format(c.fn.getpid()) })
end

T['a read-only Neovim stays read-only when the owner leaves, until open takes the lock'] = function()
  a.cmd('AgentReview open')
  b.cmd('AgentReview open')
  a.cmd('AgentReview close')
  check(b)
  eq({ read_only(b), owns(b) }, { ('open in another Neovim (process %d)'):format(a.fn.getpid()), false })
  b.cmd('AgentReview open')
  eq({ read_only(b), owns(b) }, { vim.NIL, true })
end

T['a lock that is missing for a moment still counts as owned'] = function()
  a.cmd('AgentReview open')
  vim.uv.fs_unlink(dir .. '/nvim.lock')
  eq(owns(a), true)
  check(a)
  eq({ read_only(a), notes(a), has_lock() }, { vim.NIL, {}, false })
end

T['looking renews the time of the lock when it is a minute old'] = function()
  a.cmd('AgentReview open')
  local at = os.time() - 120
  assert(vim.uv.fs_utime(dir .. '/nvim.lock', at, at))
  check(a)
  eq(os.time() - vim.uv.fs_lstat(dir .. '/nvim.lock').mtime.sec < 5, true)
end

T['a timer looks every 30 seconds'] = function()
  a.lua('_G.timers = {} local new = vim.uv.new_timer vim.uv.new_timer = function() local t = new() table.insert(_G.timers, t) return t end')
  a.cmd('AgentReview open')
  -- The lock's timer, among the review's timers (the replies have one too).
  local lock = [[
    local found = vim.tbl_filter(function(t) return t:get_repeat() == 30000 end, _G.timers)
    return { #found, found[1] and found[1]:is_closing() }
  ]]
  eq(a.lua(lock), { 1, false })
  a.cmd('AgentReview close')
  eq(a.lua(lock), { 1, true })
end

T['refresh keeps the reason of the lock'] = function()
  a.cmd('AgentReview open')
  b.cmd('AgentReview open')
  b.cmd('AgentReview refresh')
  eq(read_only(b), ('open in another Neovim (process %d)'):format(a.fn.getpid()))
end

T['guard: the review shows the same either way'] = function()
  a.cmd('AgentReview open')
  b.cmd('AgentReview open')
  local function sides(child)
    return child.lua('return vim.tbl_map(function(w) return vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(w)) end, vim.api.nvim_tabpage_list_wins(0))')
  end
  eq(sides(a), sides(b))
end

-- Not in pre_case: what a hook makes is removed when the hook ends.
local function prepared(set)
  for name, case in pairs(set) do
    if type(case) == 'function' then
      set[name] = function(...)
        prepare()
        return case(...)
      end
    elseif type(case) == 'table' then
      prepared(case)
    end
  end
  return set
end

return prepared(T)
