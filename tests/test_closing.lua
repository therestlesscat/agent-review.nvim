-- Closing the tab of a review that is not finished asks whether to finish it
-- first (lua/agent_review/ui/layout.lua, M.close), in a Neovim of its own.
local H = dofile('tests/helpers.lua')
local eq = MiniTest.expect.equality

local anchor = require('agent_review.anchor')
local session = require('agent_review.session')
local store = require('agent_review.store')

local child = MiniTest.new_child_neovim()

local T = MiniTest.new_set({
  hooks = {
    pre_case = function()
      child.restart({ '--cmd', 'set runtimepath^=' .. vim.fn.fnameescape(H.root) })
      child.o.columns, child.o.lines = 120, 30
      child.lua([[
        _G.notes = {}
        vim.notify = function(msg, level)
          table.insert(_G.notes, msg)
          _G.level = level
        end
        vim.g.maplocalleader = ','
        -- confirm() takes its answers in order, and notes each question, its
        -- buttons and its default; with none left it answers as <Esc> does.
        -- It lets scheduled work run before it answers, as Neovim 0.11 and
        -- later do while a question waits, unless `no_yield` is set, as on
        -- 0.10; `waiting` counts the questions waiting meanwhile, and
        -- `during`, when set, runs then.
        _G.asked, _G.answers, _G.waiting = {}, {}, 0
        vim.fn.confirm = function(msg, buttons, default)
          table.insert(_G.asked, { msg, buttons or vim.NIL, default or vim.NIL })
          _G.waiting = _G.waiting + 1
          if _G.during then _G.during() end
          if not _G.no_yield then vim.wait(20) end
          _G.waiting = _G.waiting - 1
          local choice = table.remove(_G.answers, 1)
          -- Ctrl-C makes confirm() throw.
          if choice == 'interrupt' then error('Keyboard interrupt', 0) end
          -- Another error, as nothing here makes confirm() give.
          if choice == 'error' then error('E999: another error', 0) end
          return choice or 0
        end
        function _G.review() return require('agent_review.ui.layout').current() end
        function _G.wins()
          local w = vim.tbl_filter(function(win) return vim.api.nvim_win_get_config(win).relative == '' end,
            vim.api.nvim_tabpage_list_wins(0))
          return { panel = w[1], old = w[2], new = w[3] }
        end
      ]])
    end,
    post_once = child.stop,
  },
})

local BUTTONS = '&Finish\n&Leave open\n&Cancel'

-- The close question of the review `id`.
local function question(id) return ('Review %s is not finished: the agent keeps waiting for it.\n'):format(id) end

local function notes() return child.lua('local n = _G.notes _G.notes = {} return n') end
local function asked() return child.lua('local a = _G.asked _G.asked = {} return a') end
local function answer(...) child.lua('_G.answers = { ... }', { ... }) end
local function go(name) child.lua('vim.api.nvim_set_current_win(wins()[...])', { name }) end

-- Types `keys`, and waits until no question waits for its answer: the child
-- answers requests while one waits, and would show its state halfway.
local function press(...)
  child.type_keys(...)
  for _ = 1, 300 do
    if child.lua('return _G.waiting') == 0 then return end
    vim.uv.sleep(10)
  end
  error('a question still waits')
end

local A = { 'local a = 1', 'local b = 2', 'local c = 3' }

-- A repository with a.lua changed, and b.lua too when `two`, and a session;
-- returns its top folder, the session's folder and its id.
local function repo(two)
  local top = H.repo()
  H.write(top .. '/a.lua', 'old\n')
  if two then H.write(top .. '/b.lua', 'old b\n') end
  H.commit_all(top)
  H.write(top .. '/a.lua', table.concat(A, '\n') .. '\n')
  if two then H.write(top .. '/b.lua', 'new b\n') end
  local id = assert(session.create(top, {
    mode = 'worktree', base_commit = require('agent_review.git').base_commit(top, 'worktree'), files = {},
  }))
  return top, top .. '/.agent-review/' .. id, id
end

-- Adds a draft on line `line` of the new side of a.lua.
local function comment(dir, line)
  local at = anchor.capture(A, line, line)
  assert(store.add(dir, {
    kind = 'change', side = 'new', path = 'a.lua', body = 'Why?',
    line = at.line, line_end = at.line_end, anchor = at.anchor, fingerprint = at.fingerprint,
  }))
end

local function open(top)
  child.fn.chdir(top)
  child.cmd('AgentReview open')
  notes()
end

local function lock(dir) return vim.json.decode(H.read(dir .. '/nvim.lock')) end

-- Whether the review in `dir` still has its tab in the child.
local function has_tab(dir) return child.lua('return require("agent_review.ui.layout").find(...) ~= nil', { dir }) end

-- Waits until the review in `dir` has no tab: a tab closes after the window
-- that finished the review, later.
local function until_closed(dir)
  child.lua('local d = ... vim.wait(2000, function() return require("agent_review.ui.layout").find(d) == nil end, 10)',
    { dir })
end

-- Whether the final comment window is open.
local function final_open()
  return child.lua('local s = require("agent_review.ui.comments").current() return s ~= nil and s.final == true')
end

-- What the reviewer sees and what is on disk: whether the review has its tab,
-- the number of tabs, whether its lock was given up, and its state.
local function after(dir) return { has_tab(dir), child.fn.tabpagenr('$'), lock(dir).released == true, session.state(dir) } end

T['q in the panel'] = MiniTest.new_set({ parametrize = { { 'Cancel', 3 }, { 'Esc', nil } } })
T['q in the panel']['asks once; Cancel keeps the tab, the lock and the review'] = function(_, choice)
  local top, dir, id = repo()
  open(top)
  local token = lock(dir).token
  if choice then answer(choice) end
  go('panel')
  press('q')
  eq(asked(), { { question(id), BUTTONS, 3 } })
  eq({ after(dir), final_open() }, { { true, 2, false, 'open' }, false })
  eq({ lock(dir).token, notes() }, { token, {} })
end

T['Ctrl-C at the question'] = MiniTest.new_set({ parametrize = { { 'interrupt' }, { 'error' } } })
T['Ctrl-C at the question']['or another error keeps the tab, and q asks again'] = function(how)
  local top, dir, id = repo()
  open(top)
  answer(how)
  go('panel')
  press('q')
  eq({ asked(), after(dir) }, { { { question(id), BUTTONS, 3 } }, { true, 2, false, 'open' } })
  answer(2)
  press('q')
  eq({ asked(), after(dir) }, { { { question(id), BUTTONS, 3 } }, { false, 1, true, 'open' } })
end

T['Leave open'] = MiniTest.new_set({ parametrize = { { 'q' }, { 'AgentReview close' } } })
T['Leave open']['closes the tab and gives the lock up; the review stays open'] = function(how)
  local top, dir, id = repo()
  open(top)
  answer(2)
  if how == 'q' then
    go('panel')
    press('q')
  else
    child.cmd(how)
  end
  eq(asked(), { { question(id), BUTTONS, 3 } })
  eq(after(dir), { false, 1, true, 'open' })
end

T['Finish, then :w in the final comment window: finished, then the tab closes'] = function()
  local top, dir, id = repo()
  open(top)
  answer(1)
  go('panel')
  press('q')
  eq(asked(), { { question(id), BUTTONS, 3 } })
  eq({ final_open(), has_tab(dir), child.fn.tabpagenr('$'), session.state(dir) }, { true, true, 2, 'open' })
  child.type_keys('Done.', '<Esc>', ':w<CR>')
  until_closed(dir)
  eq(after(dir), { false, 1, true, 'finished' })
  eq(notes(), { 'agent-review: the review is finished; your final comment was sent' })
end

T['Finish with a draft left, Cancel at the drafts question: the tab and the review stay'] = function()
  local top, dir, id = repo()
  comment(dir, 2)
  open(top)
  answer(1, 3)
  go('panel')
  press('q')
  eq(vim.tbl_map(function(q) return q[1] end, asked()), { question(id), '1 draft is not sent: C1.\n' })
  eq({ final_open(), after(dir) }, { false, { true, 2, false, 'open' } })
end

T['Finish, then q in the final comment window: the tab and the review stay'] = function()
  local top, dir = repo()
  open(top)
  answer(1)
  go('panel')
  press('q')
  eq(final_open(), true)
  child.type_keys('<Esc>', 'q')
  child.lua('vim.wait(200, function() return false end)')
  eq({ final_open(), after(dir), notes() }, { false, { true, 2, false, 'open' }, {} })
end

T['a read-only review closes without asking'] = MiniTest.new_set({
  parametrize = { { 'finished', 'q' }, { 'held', 'q' }, { 'finished', ':q' }, { 'held', ':q' } },
})
T['a read-only review closes without asking']['by q and by :q'] = function(why, how)
  local top, dir = repo()
  if why == 'held' then
    -- The lock of a Neovim that runs: this test's own process.
    H.write(dir .. '/nvim.lock', vim.json.encode({ version = 1, pid = vim.fn.getpid(), token = 'other' }))
  end
  open(top)
  if why == 'finished' then
    go('panel')
    child.type_keys('F', '<Esc>', ':w<CR>')
    eq(session.state(dir), 'finished')
  end
  asked()
  if how == 'q' then
    go('panel')
    press('q')
  else
    go('new')
    press(':q<CR>')
    until_closed(dir)
  end
  eq({ asked(), has_tab(dir), child.fn.tabpagenr('$') }, { {}, false, 1 })
end

T['a review replaced on disk since the last look closes without asking'] = function()
  local top, dir = repo()
  open(top)
  H.write(dir .. '/closed', '{}')
  go('panel')
  press('q')
  eq({ asked(), has_tab(dir), child.fn.tabpagenr('$'), session.state(dir) }, { {}, false, 1, 'closed' })
end

T[':AgentReview close typed in the final comment window closes without asking'] = function()
  local top, dir = repo()
  open(top)
  go('panel')
  child.type_keys('F', '<Esc>', ':AgentReview close<CR>')
  child.lua('vim.wait(200, function() return false end)')
  eq({ asked(), final_open(), after(dir) }, { {}, false, { false, 1, true, 'open' } })
end

-- Types `keys` that close a window of a review, and waits until the `n`
-- questions (1 by default) it leads to were answered: what an answer does
-- runs before the question's callback returns.
local function close_by(keys, n)
  child.type_keys(keys)
  for _ = 1, 100 do
    if child.lua('return #_G.asked >= ... and _G.waiting == 0', { n or 1 }) then return end
    vim.uv.sleep(10)
  end
  error('nothing was asked')
end

-- Shows b.lua in the review.
local function show_b()
  child.lua([[
    local layout = require('agent_review.ui.layout')
    for _, row in ipairs(review().rows) do
      if row.path == 'b.lua' then assert(layout.show(review(), row)) end
    end
  ]])
end

-- The review in `dir`: its place in the tab line, the file it shows, and
-- whether it has its lock.
local function reopened(dir)
  return child.lua([[
    local r = require('agent_review.ui.layout').find(...)
    local lock = vim.json.decode(table.concat(vim.fn.readfile(r.dir .. '/nvim.lock'), '\n'))
    return { vim.api.nvim_tabpage_get_number(r.tab), r.row and r.row.path, lock.token == r.token and not lock.released }
  ]], { dir })
end

local CLOSES = {
  { 'panel', ':q<CR>' }, { 'old', ':q<CR>' }, { 'new', ':q<CR>' }, { 'new', ':only<CR>' }, { 'new', ':tabclose<CR>' },
}
local by_answer = {}
for _, answer_with in ipairs({ 2, 0 }) do
  for _, c in ipairs(CLOSES) do table.insert(by_answer, { c[1], c[2], answer_with }) end
end

T['a window close'] = MiniTest.new_set({ parametrize = by_answer })
T['a window close']['asks once; Leave open closes the tab, Esc opens the review again'] = function(win, keys, choice)
  local top, dir, id = repo()
  open(top)
  if choice ~= 0 then answer(choice) end
  go(win)
  close_by(keys)
  eq(asked(), { { question(id), BUTTONS, 3 } })
  if choice == 2 then
    until_closed(dir)
    eq(after(dir), { false, 1, true, 'open' })
  else
    eq({ reopened(dir), child.fn.tabpagenr('$'), session.state(dir) }, { { 2, 'a.lua', true }, 2, 'open' })
  end
  eq(child.v.errmsg, '')
end

T['Cancel after :q opens the review again at the file that was shown'] = MiniTest.new_set({
  parametrize = { { 3 }, { 0 }, { 'interrupt' } },
})
T['Cancel after :q opens the review again at the file that was shown']['in the same place'] = function(choice)
  local top, dir, id = repo(true)
  open(top)
  show_b()
  if choice ~= 0 then answer(choice) end
  go('new')
  close_by(':q<CR>')
  eq(asked(), { { question(id), BUTTONS, 3 } })
  eq({ reopened(dir), child.fn.tabpagenr('$') }, { { 2, 'b.lua', true }, 2 })
end

T[':tabclose of a review between two tabs, Cancel: opened again once, between them'] = function()
  local top, dir, id = repo()
  open(top)
  child.cmd('tabnew')
  child.cmd('2tabnext')
  answer(3)
  close_by(':tabclose<CR>')
  eq(asked(), { { question(id), BUTTONS, 3 } })
  eq({ reopened(dir), child.fn.tabpagenr('$') }, { { 2, 'a.lua', true }, 3 })
end

T[':q in a review whose tab is the only one, Cancel: one tab, the review\'s'] = function()
  local top, dir = repo(true)
  open(top)
  child.cmd('1tabclose')
  show_b()
  answer(3)
  go('new')
  close_by(':q<CR>')
  eq({ reopened(dir), child.fn.tabpagenr('$') }, { { 1, 'b.lua', true }, 1 })
end

-- Closes the new side by :q and answers Finish: the tab is gone, and the
-- final comment window is open.
local function finish_after_q(dir)
  answer(1)
  go('new')
  close_by(':q<CR>')
  eq({ has_tab(dir), child.fn.tabpagenr('$'), final_open(), lock(dir).released == true }, { false, 1, true, false })
end

T[':q, Finish, a final comment saved: finished, and the lock given up'] = function()
  local top, dir, id = repo()
  open(top)
  finish_after_q(dir)
  child.type_keys('Done.', '<Esc>', ':w<CR>')
  child.lua('vim.wait(2000, function() return not require("agent_review.ui.comments").current() end, 10)')
  eq({ session.state(dir), H.read(dir .. '/final.md'):find('Done.', 1, true) ~= nil, lock(dir).released },
    { 'finished', true, true })
  eq(notes(), { 'agent-review: the review is finished; your final comment was sent' })
  child.cmd('AgentReview open ' .. id)
  eq(child.lua('return review().read_only'), 'finished')
end

T[':q, Finish, the window left with text: one warning, and the review stays open'] = function()
  local top, dir, id = repo()
  open(top)
  finish_after_q(dir)
  child.type_keys('Later.', '<Esc>', '<C-w>w')
  child.lua('vim.wait(2000, function() return not require("agent_review.ui.comments").current() end, 10)')
  eq(notes(), {
    ('agent-review: review %s was left open; the agent keeps waiting; the final comment is in the unnamed register')
      :format(id),
  })
  eq({ child.lua('return _G.level'), child.fn.getreg('"'), session.state(dir), lock(dir).released },
    { vim.log.levels.WARN, 'Later.', 'open', true })
end

T[':q, Finish: the review cannot be opened while its final comment window is open'] = function()
  local top, dir, id = repo()
  open(top)
  finish_after_q(dir)
  child.cmd('AgentReview open ' .. id)
  eq({ notes(), has_tab(dir), final_open() }, { { 'agent-review: the review is being finished' }, false, true })
end

T[':q, Finish: the 30-second look renews the lock while the final comment is written'] = function()
  local top, dir = repo()
  child.lua('_G.timers = {} local new = vim.uv.new_timer vim.uv.new_timer = function() local t = new() table.insert(_G.timers, t) return t end')
  open(top)
  finish_after_q(dir)
  local at = os.time() - 120
  assert(vim.uv.fs_utime(dir .. '/nvim.lock', at, at))
  child.lua('require("agent_review.ui.layout").check()')
  local timer = [[
    local found = vim.tbl_filter(function(t) return t:get_repeat() == 30000 end, _G.timers)
    -- The reply watch's, every second by default: stopped with the tab.
    local watch = vim.tbl_filter(function(t) return t:get_repeat() == 1000 and not t:is_closing() end, _G.timers)
    return { #found, found[1] and found[1]:is_active(), #watch }
  ]]
  eq({ os.time() - vim.uv.fs_lstat(dir .. '/nvim.lock').mtime.sec < 5, lock(dir).released == true, child.lua(timer) },
    { true, false, { 1, true, 0 } })
end

T[':q, Finish: leaving Neovim gives the lock up'] = function()
  local top, dir = repo()
  open(top)
  finish_after_q(dir)
  child.lua('vim.api.nvim_exec_autocmds("VimLeavePre", {})')
  eq(lock(dir).released, true)
end

T[':q, Finish, a draft left'] = MiniTest.new_set({ parametrize = { { 3 }, { 'interrupt' }, { 'error' } } })
T[':q, Finish, a draft left']['Cancel, Ctrl-C or an error at the drafts question: left open, and the lock given up'] = function(at_drafts)
  local top, dir, id = repo()
  comment(dir, 2)
  open(top)
  answer(1, at_drafts)
  go('new')
  close_by(':q<CR>')
  eq(vim.tbl_map(function(q) return q[1] end, asked()), { question(id), '1 draft is not sent: C1.\n' })
  -- Ctrl-C answers Cancel; another error is raised, after the review is left.
  -- Raised as it was, with no place put before it.
  eq(child.v.errmsg:find('callback: E999: another error', 1, true) ~= nil, at_drafts == 'error')
  eq({ has_tab(dir), final_open(), session.state(dir), lock(dir).released },
    { false, false, 'open', true })
  eq(notes(), { ('agent-review: review %s was left open; the agent keeps waiting'):format(id) })
  -- No longer being finished: it opens again.
  child.cmd('AgentReview open ' .. id)
  eq(has_tab(dir), true)
end

T['while the question after :q waits, the reply watch and the 30-second look hold off'] = function()
  local top, dir = repo()
  child.lua('require("agent-review").setup({ poll_interval_ms = 100 })')
  open(top)
  child.lua([[
    local d = ...
    _G.during = function()
      local layout = require('agent_review.ui.layout')
      local r = layout.find(d)
      local looks = r.looks
      vim.wait(350)
      _G.looked = r.looks - looks
      -- Replaced on disk while asked: a look would say so. The lock, a
      -- minute old, is renewed all the same.
      vim.fn.writefile({ '{}' }, d .. '/closed')
      vim.uv.fs_utime(d .. '/nvim.lock', os.time() - 120, os.time() - 120)
      layout.check()
      _G.renewed = os.time() - vim.uv.fs_stat(d .. '/nvim.lock').mtime.sec < 5
    end
  ]], { dir })
  answer(2)
  go('new')
  close_by(':q<CR>')
  until_closed(dir)
  eq({ child.lua('return _G.looked'), child.lua('return _G.renewed'), notes() }, { 0, true, {} })
end

T[':tabonly with two open reviews, Esc to both'] = MiniTest.new_set({ parametrize = { { false }, { true } } })
T[':tabonly with two open reviews, Esc to both']['asks each, and opens each again'] = function(no_yield)
  local top, dir, id = repo()
  local id2 = assert(session.create(top, {
    mode = 'worktree', base_commit = require('agent_review.git').base_commit(top, 'worktree'), files = {},
  }))
  local dir2 = top .. '/.agent-review/' .. id2
  child.fn.chdir(top)
  child.cmd('AgentReview open ' .. id)
  child.cmd('AgentReview open ' .. id2)
  notes()
  child.lua('_G.no_yield = ...', { no_yield })
  child.cmd('tabnew')
  close_by(':tabonly<CR>', 2)
  local asked_ids = vim.tbl_map(function(q) return q[1] end, asked())
  table.sort(asked_ids)
  eq(asked_ids, { question(id), question(id2) })
  eq({ has_tab(dir), has_tab(dir2), reopened(dir)[3], reopened(dir2)[3], child.fn.tabpagenr('$') },
    { true, true, true, true, 3 })
end

T['Esc after :q opens the review again without its version notice'] = function()
  local top, dir = repo()
  local data = vim.json.decode(H.read(dir .. '/session.json'))
  data.tool = { version = '0.1.0-dev.4' }
  H.write(dir .. '/session.json', vim.json.encode(data))
  child.fn.chdir(top)
  child.cmd('AgentReview open')
  eq(#notes(), 1)
  go('new')
  close_by(':q<CR>')
  eq({ has_tab(dir), notes() }, { true, {} })
end

T['Esc after :q: a lock another Neovim took meanwhile is not taken from it'] = function()
  local top, dir = repo()
  open(top)
  child.lua([[
    local d, pid = ...
    _G.during = function()
      vim.fn.writefile({ vim.json.encode({ version = 1, pid = pid, token = 'other' }) }, d .. '/nvim.lock')
    end
  ]], { dir, vim.fn.getpid() })
  go('new')
  close_by(':q<CR>')
  eq({ has_tab(dir), lock(dir).token, child.lua('return review().read_only') },
    { true, 'other', ('open in another Neovim (process %d)'):format(vim.fn.getpid()) })
end

-- Whether the child Neovim still runs: its job has not ended.
local function running() return vim.fn.jobwait({ child.job.id }, 50)[1] == -1 end

-- Types the quit `keys`; Neovim may leave meanwhile. When it stays, waits
-- until the `n` questions (1 by default) were answered.
local function quit_by(keys, n)
  pcall(child.type_keys, keys)
  for _ = 1, 100 do
    if not running() then return end
    local ok, done = pcall(child.lua, 'return #_G.asked >= ... and _G.waiting == 0', { n or 1 })
    if ok and done then return end
    vim.uv.sleep(10)
  end
end

T[':qa with an open review, Cancel'] = MiniTest.new_set({ parametrize = { { 3 }, { 0 }, { 'interrupt' } } })
T[':qa with an open review, Cancel']['Neovim stays, and so does the review'] = function(choice)
  local top, dir, id = repo()
  open(top)
  child.cmd('tabfirst')
  if choice ~= 0 then answer(choice) end
  quit_by(':qa<CR>')
  eq(running(), true)
  eq({ asked(), notes(), after(dir) },
    { { { question(id), BUTTONS, 3 } }, { 'agent-review: Neovim did not quit' }, { true, 2, false, 'open' } })
end

-- Waits until the child Neovim has ended; returns whether it did.
local function ended() return vim.wait(5000, function() return not running() end, 20) end

-- A second review of the repository at `top`: its folder and id.
local function second(top)
  local id = assert(session.create(top, {
    mode = 'worktree', base_commit = require('agent_review.git').base_commit(top, 'worktree'), files = {},
  }))
  return top .. '/.agent-review/' .. id, id
end

T[':qa with an open review, Leave open: Neovim quits and gives the lock up'] = function()
  local top, dir, id = repo()
  open(top)
  child.cmd('tabfirst')
  answer(2)
  -- The child is gone when the check reads: it notes the question in a file.
  local mark = H.tmpdir() .. '/asked'
  child.lua('local m = ... _G.during = function() vim.fn.writefile({ (_G.asked[#_G.asked][1]:gsub(string.char(10), "")) }, m) end',
    { mark })
  quit_by(':qa<CR>')
  eq({ ended(), lock(dir).released, session.state(dir), H.read(mark) },
    { true, true, 'open', question(id):gsub('\n', '') .. '\n' })
end

T[':wqa with a changed file and an open review, Cancel: nothing written'] = function()
  local top, dir = repo()
  H.write(top .. '/notes.txt', 'before\n')
  open(top)
  child.cmd('tabfirst')
  child.cmd('edit ' .. vim.fn.fnameescape(top .. '/notes.txt'))
  child.api.nvim_buf_set_lines(0, 0, -1, false, { 'after' })
  answer(3)
  quit_by(':wqa<CR>')
  eq({ running(), H.read(top .. '/notes.txt'), has_tab(dir) }, { true, 'before\n', true })
end

T[':qa outside two open reviews: Leave open for one, Cancel for the next'] = function()
  local top, dir, id = repo()
  local dir2, id2 = second(top)
  child.fn.chdir(top)
  child.cmd('AgentReview open ' .. id)
  child.cmd('AgentReview open ' .. id2)
  notes()
  child.cmd('tabfirst')
  answer(2, 3)
  quit_by(':qa<CR>', 2)
  eq(running(), true)
  eq(vim.tbl_map(function(q) return q[1] end, asked()), { question(id), question(id2) })
  eq({ has_tab(dir), has_tab(dir2), notes() }, { true, true, { 'agent-review: Neovim did not quit' } })
end

T[':qa outside the review, Finish: finished in its tab, then quit again'] = function()
  local top, dir, id = repo()
  open(top)
  child.cmd('tabfirst')
  answer(1)
  quit_by(':qa<CR>')
  child.lua('vim.wait(1000, function() return require("agent_review.ui.comments").current() ~= nil end, 10)')
  eq({ running(), final_open(), child.fn.tabpagenr() }, { true, true, 2 })
  child.type_keys('Done.', '<Esc>', ':w<CR>')
  until_closed(dir)
  eq({ running(), session.state(dir), has_tab(dir), lock(dir).released }, { true, 'finished', false, true })
  eq(notes(), { 'agent-review: the review is finished; your final comment was sent; quit again' })
end

T[':qa typed in a side of the review, Cancel'] = MiniTest.new_set({ parametrize = { { false }, { true } } })
T[':qa typed in a side of the review, Cancel']['its tab opens again'] = function(only)
  local top, dir, id = repo(true)
  open(top)
  -- Its tab the only one: the tab that stands in for it while it closes goes.
  if only then child.cmd('1tabclose') end
  show_b()
  answer(3)
  go('new')
  quit_by(':qa<CR>')
  child.lua('local d = ... vim.wait(1000, function() return require("agent_review.ui.layout").find(d) ~= nil end, 10)',
    { dir })
  eq({ running(), asked(), reopened(dir), child.fn.tabpagenr('$') },
    { true, { { question(id), BUTTONS, 3 } }, { only and 1 or 2, 'b.lua', true }, only and 1 or 2 })
  eq(notes(), { 'agent-review: Neovim did not quit' })
end

T[':qa with only a finished review quits, asking nothing'] = function()
  local top, dir = repo()
  open(top)
  go('panel')
  child.type_keys('F', '<Esc>', ':w<CR>')
  eq(session.state(dir), 'finished')
  asked()
  child.cmd('tabfirst')
  quit_by(':qa<CR>')
  eq(ended(), true)
end

T[':cq with an open review quits, asking nothing, and gives the lock up'] = function()
  local top, dir = repo()
  open(top)
  child.cmd('tabfirst')
  pcall(child.type_keys, ':cq<CR>')
  eq({ ended(), lock(dir).released }, { true, true })
end

T[':qa typed in a side of review B with A open: B first, Leave open, then Cancel for A'] = function()
  local top, dir, id = repo()
  local dir2, id2 = second(top)
  child.fn.chdir(top)
  child.cmd('AgentReview open ' .. id)
  child.cmd('AgentReview open ' .. id2)
  notes()
  answer(2, 3)
  go('new')
  quit_by(':qa<CR>', 2)
  -- Its tab is gone at once; the close that gives the lock up comes after.
  vim.wait(1000, function() return lock(dir2).released == true end, 10)
  eq(running(), true)
  eq(vim.tbl_map(function(q) return q[1] end, asked()), { question(id2), question(id) })
  eq({ has_tab(dir), has_tab(dir2), lock(dir2).released, session.state(dir2) }, { true, false, true, 'open' })
end

T[':qa while the final comment window is open'] = MiniTest.new_set({ parametrize = { { 'in it' }, { 'elsewhere' } } })
T[':qa while the final comment window is open']['is refused, and asks nothing'] = function(where)
  local top, dir = repo()
  open(top)
  answer(1)
  go('new')
  close_by(':q<CR>')
  asked()
  child.type_keys('Not yet', '<Esc>')
  if where == 'elsewhere' then child.cmd('noautocmd wincmd p') end
  quit_by(':qa<CR>', 0)
  child.lua('vim.wait(200, function() return false end)')
  eq({ running(), asked(), final_open(), session.state(dir), lock(dir).released == true }, { true, {}, true, 'open', false })
  eq(child.lua('return vim.api.nvim_buf_get_lines(require("agent_review.ui.comments").current().buf, 0, -1, false)'),
    { 'Not yet' })
  eq(notes(), { 'agent-review: finish or leave the final comment window first; Neovim did not quit' })
end

T[':qa typed in the comment window, Cancel: Neovim stays, and the text is a draft'] = function()
  local top, dir = repo()
  open(top)
  answer(3)
  go('new')
  child.type_keys('2G', ',c', 'Why?', '<Esc>')
  quit_by(':qa<CR>')
  child.lua('vim.wait(200, function() return false end)')
  local drafts = vim.tbl_map(function(c) return c.body end, assert(store.load(dir)).comments)
  eq({ running(), drafts, child.lua('return require("agent_review.ui.comments").current() == nil') }, { true, { 'Why?' }, true })
  eq({ #asked(), notes() }, { 1, { 'agent-review: Neovim did not quit' } })
end

T[':qa outside two open reviews, Cancel for the first: the next is not asked'] = function()
  local top, dir, id = repo()
  local dir2, id2 = second(top)
  child.fn.chdir(top)
  child.cmd('AgentReview open ' .. id)
  child.cmd('AgentReview open ' .. id2)
  notes()
  child.cmd('tabfirst')
  answer(3, 2)
  quit_by(':qa<CR>')
  child.lua('vim.wait(100, function() return false end)')
  eq({ running(), vim.tbl_map(function(q) return q[1] end, asked()), has_tab(dir), has_tab(dir2) },
    { true, { question(id) }, true, true })
end

T[':qa outside the review, Finish, the window cancelled: a later Finish does not say quit again'] = function()
  local top, dir = repo()
  open(top)
  child.cmd('tabfirst')
  answer(1)
  quit_by(':qa<CR>')
  child.lua('vim.wait(1000, function() return require("agent_review.ui.comments").current() ~= nil end, 10)')
  child.type_keys('<Esc>', 'q')
  child.lua('vim.wait(200, function() return false end)')
  eq({ final_open(), session.state(dir) }, { false, 'open' })
  notes()
  go('panel')
  child.type_keys('F', '<Esc>', ':w<CR>')
  child.lua('vim.wait(1000, function() return require("agent_review.ui.comments").current() == nil end, 10)')
  eq({ session.state(dir), notes() }, { 'finished', { 'agent-review: the review is finished' } })
end

T[':qa while the final comment window is open, typed in a side the move left without leaving it'] = function()
  local top, dir = repo()
  open(top)
  go('panel')
  child.type_keys('F', 'Not yet', '<Esc>')
  -- A move that fires no WinLeave, as check 27's "elsewhere".
  child.cmd('noautocmd wincmd p')
  quit_by(':qa<CR>', 0)
  child.lua('vim.wait(200, function() return false end)')
  eq({ running(), asked(), final_open(), child.fn.getreg('"') }, { true, {}, false, 'Not yet' })
  eq(notes(), {
    'agent-review: nothing was finished; the final comment is in the unnamed register',
    'agent-review: finish or leave the final comment window first; Neovim did not quit',
  })
  -- Not stuck: the next quit goes on.
  quit_by(':qa<CR>', 0)
  eq(ended(), true)
end

T[':qa with a review another Neovim took since the last look: nothing asked'] = function()
  local top, dir = repo()
  open(top)
  child.cmd('tabfirst')
  H.write(dir .. '/nvim.lock', vim.json.encode({ version = 1, pid = vim.fn.getpid(), token = 'other' }))
  local mark = H.tmpdir() .. '/asked'
  child.lua('local m = ... _G.during = function() vim.fn.writefile({ "asked" }, m) end', { mark })
  quit_by(':qa<CR>', 0)
  eq({ ended(), vim.uv.fs_stat(mark) == nil }, { true, true })
end

T[':qa typed in a side of the review, Finish: Finish runs over the tab left'] = function()
  local top, dir = repo()
  open(top)
  answer(1)
  go('new')
  quit_by(':qa<CR>')
  child.lua('vim.wait(1000, function() return require("agent_review.ui.comments").current() ~= nil end, 10)')
  eq({ running(), has_tab(dir), child.fn.tabpagenr('$'), final_open() }, { true, false, 1, true })
  child.type_keys('Done.', '<Esc>', ':w<CR>')
  child.lua('vim.wait(1000, function() return require("agent_review.ui.comments").current() == nil end, 10)')
  eq({ running(), session.state(dir), lock(dir).released }, { true, 'finished', true })
  eq(notes(), { 'agent-review: the review is finished; your final comment was sent; quit again' })
end

T[':qa asks the reviews in the order of their tabs, after a :tabmove'] = function()
  local top, dir, id = repo()
  local dir2, id2 = second(top)
  child.fn.chdir(top)
  child.cmd('AgentReview open ' .. id)
  child.cmd('AgentReview open ' .. id2)
  notes()
  -- The second review's tab before the first's.
  child.cmd('tabmove 1')
  child.cmd('tabfirst')
  answer(2, 3)
  quit_by(':qa<CR>', 2)
  eq(vim.tbl_map(function(q) return q[1] end, asked()), { question(id2), question(id) })
end

T[':q, Finish, the review finished by another Neovim before the save'] = MiniTest.new_set({
  parametrize = { { 'Done.' }, { '' } },
})

T[':q, Finish, the review finished by another Neovim before the save']['is not said to be left open'] = function(text)
  local top, dir = repo()
  open(top)
  finish_after_q(dir)
  -- As another Neovim's open! and Finish leave it.
  H.write(dir .. '/nvim.lock', vim.json.encode({ version = 1, pid = vim.fn.getpid(), token = 'other' }))
  assert(require('agent_review.events').append(dir, { type = 'finish' }))
  notes()
  -- Each message with its level; the stub keeps only the last level.
  child.lua('_G.heard = {} local shown = vim.notify vim.notify = function(m, l) table.insert(_G.heard, { m, l }) shown(m, l) end')
  if text ~= '' then child.type_keys(text) end
  child.type_keys('<Esc>', ':w<CR>', '<C-w>w')
  child.lua('vim.wait(2000, function() return not require("agent_review.ui.comments").current() end, 10)')
  local WARN = vim.log.levels.WARN
  if text ~= '' then
    eq(child.lua('return _G.heard'), {
      { 'agent-review: your final comment was not sent; this review is already finished', WARN },
      { 'agent-review: the final comment is in the unnamed register', WARN },
    })
    eq(child.fn.getreg('"'), 'Done.')
  else
    eq(child.lua('return _G.heard'), { { 'agent-review: this review is already finished', vim.log.levels.INFO } })
  end
  eq({ has_tab(dir), final_open(), session.state(dir) }, { false, false, 'finished' })
end

-- What another Neovim or the agent did while the final comment window was
-- open, after :q and Finish (#19), each message with its level.
local REGISTER = '; the final comment is in the unnamed register'
local WARN, INFO, ERROR = vim.log.levels.WARN, vim.log.levels.INFO, vim.log.levels.ERROR

local function hear()
  notes()
  child.lua('_G.heard = {} local shown = vim.notify vim.notify = function(m, l) table.insert(_G.heard, { m, l }) shown(m, l) end')
end
local function heard() return child.lua('local h = _G.heard _G.heard = {} return h') end

-- As another Neovim's open! leaves the lock of the review in `dir`: its
-- process runs (this test's own), and with `released` it has let go again.
local function take_over(dir, released)
  H.write(dir .. '/nvim.lock', vim.json.encode({ version = 1, pid = vim.fn.getpid(), token = 'other', released = released }))
end
-- As another Neovim's Finish leaves the review in `dir`.
local function finish_elsewhere(dir) assert(require('agent_review.events').append(dir, { type = 'finish' })) end
-- As start --replace leaves it.
local function replace(dir) H.write(dir .. '/closed', '{}') end

local function until_left()
  child.lua('vim.wait(2000, function() return not require("agent_review.ui.comments").current() end, 10)')
end

-- Why a save was refused when the Neovim of process `pid` (this test's own
-- when not given) took the review over.
local function refused(pid)
  return ('agent-review: this review is taken over by another Neovim (process %d); it was not finished')
    :format(pid or vim.fn.getpid())
end

T[':q, Finish, finished by another Neovim, the window left'] = MiniTest.new_set({
  parametrize = { { 'Later.' }, { '' } },
})

T[':q, Finish, finished by another Neovim, the window left']['says it is finished'] = function(text)
  local top, dir, id = repo()
  open(top)
  finish_after_q(dir)
  take_over(dir)
  finish_elsewhere(dir)
  hear()
  if text ~= '' then child.type_keys(text) end
  child.type_keys('<Esc>', '<C-w>w')
  until_left()
  if text ~= '' then
    eq(heard(), { { ('agent-review: review %s is finished%s'):format(id, REGISTER), WARN } })
    eq(child.fn.getreg('"'), 'Later.')
  else
    eq(heard(), { { ('agent-review: review %s is finished'):format(id), INFO } })
  end
  eq({ final_open(), session.state(dir), lock(dir).token }, { false, 'finished', 'other' })
end

T[':q, Finish, replaced by a newer review, the window left: says so, and gives the lock up'] = function()
  local top, dir, id = repo()
  open(top)
  finish_after_q(dir)
  replace(dir)
  hear()
  child.type_keys('<Esc>', '<C-w>w')
  until_left()
  eq(heard(), { { ('agent-review: review %s is replaced by a newer review'):format(id), WARN } })
  eq({ session.state(dir), lock(dir).released }, { 'closed', true })
end

T[':q, Finish, taken over, a save refused, finished by the other Neovim: the next save says so'] = function()
  local top, dir = repo()
  open(top)
  finish_after_q(dir)
  take_over(dir)
  hear()
  child.type_keys('Done.', '<Esc>', ':w<CR>')
  eq(heard(), { { refused(), ERROR } })
  finish_elsewhere(dir)
  child.type_keys(':w<CR>')
  eq(heard(), { { 'agent-review: your final comment was not sent; this review is already finished', WARN } })
  child.type_keys('<C-w>w')
  until_left()
  eq(heard(), { { 'agent-review: the final comment is in the unnamed register', WARN } })
  eq(child.fn.getreg('"'), 'Done.')
end

T[':q, Finish, taken over, a save refused, the window left'] = MiniTest.new_set({
  parametrize = { { 'still held' }, { 'finished' }, { 'replaced' } },
})

T[':q, Finish, taken over, a save refused, the window left']['says only what is new since the save'] = function(since)
  local top, dir, id = repo()
  open(top)
  finish_after_q(dir)
  take_over(dir)
  hear()
  child.type_keys('Done.', '<Esc>', ':w<CR>')
  eq(heard(), { { refused(), ERROR } })
  if since == 'finished' then finish_elsewhere(dir) end
  if since == 'replaced' then replace(dir) end
  child.type_keys('<C-w>w')
  until_left()
  local said = {
    ['still held'] = 'agent-review: the final comment is in the unnamed register',
    finished = ('agent-review: review %s is finished%s'):format(id, REGISTER),
    replaced = ('agent-review: review %s is replaced by a newer review%s'):format(id, REGISTER),
  }
  eq(heard(), { { said[since], WARN } })
  eq(lock(dir).token, 'other')
end

T[':q, Finish, taken over by another Neovim, the window left'] = MiniTest.new_set({
  parametrize = { { false }, { true } },
})

T[':q, Finish, taken over by another Neovim, the window left']['is left open, held or let go'] = function(released)
  local top, dir, id = repo()
  open(top)
  finish_after_q(dir)
  take_over(dir, released or nil)
  hear()
  child.type_keys('<Esc>', '<C-w>w')
  until_left()
  eq(heard(), { { ('agent-review: review %s was left open; the agent keeps waiting'):format(id), WARN } })
  eq({ lock(dir).token, lock(dir).released == true }, { 'other', released })
end

T['Finish in the tab, taken over, a save refused, finished by the other Neovim, saved again: the panel says finished'] = function()
  local top, dir = repo()
  open(top)
  go('panel')
  child.type_keys('F')
  eq(final_open(), true)
  take_over(dir)
  hear()
  child.type_keys('Done.', '<Esc>', ':w<CR>')
  eq(heard(), { { refused(), ERROR } })
  finish_elsewhere(dir)
  child.type_keys(':w<CR>')
  eq(heard(), { { 'agent-review: your final comment was not sent; this review is already finished', WARN } })
  eq(child.lua([[return vim.tbl_filter(function(l) return l:find('Read-only:', 1, true) ~= nil end,
    vim.api.nvim_buf_get_lines(review().panel_buf, 0, -1, false))]]), { 'Read-only: finished' })
end

T['Finish in the tab, session.json missing at the 30-second look, then back: the save finishes'] = function()
  local top, dir = repo()
  open(top)
  go('panel')
  child.type_keys('F')
  eq(final_open(), true)
  -- As on a Windows drive while another process replaces it.
  assert(vim.uv.fs_rename(dir .. '/session.json', dir .. '/session.json.x'))
  child.lua('require("agent_review.ui.layout").check()')
  assert(vim.uv.fs_rename(dir .. '/session.json.x', dir .. '/session.json'))
  notes()
  child.type_keys('Done.', '<Esc>', ':w<CR>')
  eq(session.state(dir), 'finished')
  eq(notes(), { 'agent-review: the review is finished; your final comment was sent' })
end

-- With ask_on_close off: a close or a quit leaves the review open, asking
-- nothing; a close says so.
local function off() child.lua('require("agent-review").setup({ ask_on_close = false })') end
local function left(id) return ('agent-review: review %s was left open; the agent keeps waiting'):format(id) end

T['ask_on_close off, q or :AgentReview close'] = MiniTest.new_set({ parametrize = { { 'q' }, { 'AgentReview close' } } })
T['ask_on_close off, q or :AgentReview close']['closes the tab unasked, with one note'] = function(how)
  local top, dir, id = repo()
  off()
  open(top)
  if how == 'q' then
    go('panel')
    press('q')
  else
    child.cmd(how)
  end
  eq({ asked(), after(dir) }, { {}, { false, 1, true, 'open' } })
  eq({ notes(), child.lua('return _G.level') }, { { left(id) }, vim.log.levels.INFO })
end

T['ask_on_close off, a window close'] = MiniTest.new_set({ parametrize = CLOSES })
T['ask_on_close off, a window close']['closes the tab unasked, with one note'] = function(win, keys)
  local top, dir, id = repo()
  off()
  open(top)
  go(win)
  child.type_keys(keys)
  until_closed(dir)
  eq({ asked(), after(dir), notes(), child.v.errmsg }, { {}, { false, 1, true, 'open' }, { left(id) }, '' })
end

T['ask_on_close off, :qa'] = MiniTest.new_set({ parametrize = { { 1 }, { 2 } } })
T['ask_on_close off, :qa']['with open reviews quits unasked, and leaves each open'] = function(n)
  local top, dir, id = repo()
  local dirs = { dir }
  child.fn.chdir(top)
  child.cmd('AgentReview open ' .. id)
  if n == 2 then
    local dir2, id2 = second(top)
    child.cmd('AgentReview open ' .. id2)
    table.insert(dirs, dir2)
  end
  -- Turned off once the reviews are open: read at the quit.
  off()
  child.cmd('tabfirst')
  -- The child is gone when the check reads: a question would leave a file.
  local mark = H.tmpdir() .. '/asked'
  child.lua('local m = ... _G.during = function() vim.fn.writefile({ "asked" }, m) end', { mark })
  quit_by(':qa<CR>', 0)
  eq({ ended(), vim.fn.filereadable(mark) }, { true, 0 })
  for _, d in ipairs(dirs) do eq({ lock(d).released, session.state(d) }, { true, 'open' }) end
end

T['ask_on_close off, a finished review closes without the note'] = function()
  local top, dir = repo()
  off()
  open(top)
  go('panel')
  child.type_keys('F', '<Esc>', ':w<CR>')
  eq(session.state(dir), 'finished')
  notes()
  go('panel')
  press('q')
  eq({ asked(), has_tab(dir), notes() }, { {}, false, {} })
end

T['ask_on_close is read at each close'] = function()
  local top, dir, id = repo()
  open(top)
  off()
  go('panel')
  press('q')
  eq({ asked(), after(dir) }, { {}, { false, 1, true, 'open' } })
  child.lua('require("agent-review").setup({})')
  open(top)
  answer(2)
  go('panel')
  press('q')
  eq({ asked(), after(dir) }, { { { question(id), BUTTONS, 3 } }, { false, 1, true, 'open' } })
end

T['ask_on_close off, :qa while the final comment window is open'] = MiniTest.new_set({
  parametrize = { { 'in it' }, { 'elsewhere' } },
})
T['ask_on_close off, :qa while the final comment window is open']['is refused, as with the question'] = function(where)
  local top, dir = repo()
  off()
  open(top)
  go('panel')
  child.type_keys('F', 'Not yet', '<Esc>')
  if where == 'elsewhere' then child.cmd('noautocmd wincmd p') end
  quit_by(':qa<CR>', 0)
  child.lua('vim.wait(200, function() return false end)')
  local refused = 'agent-review: finish or leave the final comment window first; Neovim did not quit'
  if where == 'in it' then
    eq({ running(), asked(), final_open(), session.state(dir), lock(dir).released == true },
      { true, {}, true, 'open', false })
    eq(notes(), { refused })
  else
    eq({ running(), asked(), final_open(), child.fn.getreg('"') }, { true, {}, false, 'Not yet' })
    eq(notes(), { 'agent-review: nothing was finished; the final comment is in the unnamed register', refused })
  end
end

-- Turns the final comment window off, after the review opens; the code
-- before warned of a setting it did not know, which is cleared.
local function no_final()
  child.lua('require("agent-review").setup({ final_comment = false })')
  notes()
end

-- Waits until the review in `dir` is finished and its lock given up, which
-- comes after the window close that asked, later.
local function until_finished(dir)
  for _ = 1, 200 do
    if session.state(dir) == 'finished' and lock(dir).released == true then return end
    vim.uv.sleep(10)
  end
end

T['final_comment off: q in the panel, Finish: finished, then the tab closes, with no window'] = function()
  local top, dir, id = repo()
  open(top)
  no_final()
  answer(1)
  go('panel')
  press('q')
  eq(asked(), { { question(id), BUTTONS, 3 } })
  until_closed(dir)
  eq({ final_open(), after(dir) }, { false, { false, 1, true, 'finished' } })
  eq(notes(), { 'agent-review: the review is finished' })
end

T['final_comment off: :q in a side, Finish: the tab closes and the review is finished, not left open'] = function()
  local top, dir, id = repo()
  open(top)
  no_final()
  answer(1)
  go('old')
  close_by(':q<CR>')
  eq(asked(), { { question(id), BUTTONS, 3 } })
  until_finished(dir)
  eq({ final_open(), after(dir) }, { false, { false, 1, true, 'finished' } })
  eq(notes(), { 'agent-review: the review is finished' })
end

T['final_comment off: :q in a side, Finish, a finish that throws: the review is not left held'] = function()
  local top, dir = repo()
  open(top)
  no_final()
  child.lua('require("agent_review.send").finish = function() error("boom") end')
  answer(1)
  go('old')
  close_by(':q<CR>')
  for _ = 1, 200 do
    if lock(dir).released == true then break end
    vim.uv.sleep(10)
  end
  eq({ has_tab(dir), lock(dir).released == true, session.state(dir) }, { false, true, 'open' })
  eq(child.v.errmsg:find('boom', 1, true) ~= nil, true)
  child.v.errmsg = ''
  -- It opens again: nothing holds it as being finished.
  child.cmd('AgentReview open')
  eq({ has_tab(dir), child.fn.tabpagenr('$') }, { true, 2 })
end

T['final_comment off: :qa outside the review, Finish: finished, quit again, and the next :qa quits'] = function()
  local top, dir = repo()
  open(top)
  no_final()
  child.cmd('tabfirst')
  answer(1)
  quit_by(':qa<CR>')
  until_finished(dir)
  until_closed(dir)
  eq({ running(), final_open(), session.state(dir), has_tab(dir) }, { true, false, 'finished', false })
  eq(notes(), { 'agent-review: the review is finished; quit again' })
  quit_by(':qa<CR>', 0)
  eq(ended(), true)
end

T['final_comment off: :qa typed in a side of the review, Finish: finished, quit again'] = function()
  local top, dir = repo()
  open(top)
  no_final()
  answer(1)
  go('new')
  quit_by(':qa<CR>')
  until_finished(dir)
  eq({ running(), final_open(), session.state(dir), has_tab(dir), lock(dir).released }, { true, false, 'finished', false, true })
  eq(notes(), { 'agent-review: the review is finished; quit again' })
  quit_by(':qa<CR>', 0)
  eq(ended(), true)
end

-- Another Neovim takes the review in `dir` over while the drafts question
-- waits: its lock is written as that question, the second, is asked.
local function taken_at_drafts(dir)
  child.lua([[
    local path = ...
    _G.during = function()
      if #_G.asked == 2 then
        vim.fn.writefile({ vim.json.encode({ version = 1, pid = vim.fn.getpid(), token = 'other' }) }, path)
      end
    end
  ]], { dir .. '/nvim.lock' })
end

-- Waits until a message says the review was not finished, and returns the
-- messages.
local function until_not_finished()
  return child.lua([[
    vim.wait(2000, function()
      for _, n in ipairs(_G.notes) do if n:find('not finished', 1, true) then return true end end
    end, 10)
    local n = _G.notes
    _G.notes = {}
    return n
  ]])
end

T['final_comment off: q in the panel, Finish, taken over at the drafts question: nothing finished, the tab stays'] = function()
  local top, dir = repo()
  comment(dir, 2)
  open(top)
  no_final()
  taken_at_drafts(dir)
  answer(1, 2)
  go('panel')
  press('q')
  until_not_finished()
  eq({ has_tab(dir), session.state(dir), #assert(store.load(dir)).comments }, { true, 'open', 1 })
end

T['final_comment off: :q in a side, Finish, taken over at the drafts question: nothing finished, only why said'] = function()
  local top, dir = repo()
  comment(dir, 2)
  open(top)
  no_final()
  taken_at_drafts(dir)
  answer(1, 2)
  go('old')
  close_by(':q<CR>', 2)
  local said = until_not_finished()
  eq({ session.state(dir), #assert(store.load(dir)).comments }, { 'open', 1 })
  -- The error alone: a message after it brings the hit-enter prompt.
  -- taken_at_drafts writes the test Neovim's own process.
  eq(said, { refused(child.fn.getpid()) })
end

T[':q in a side, Finish, taken over at the drafts question, Send: nothing sent, only why said'] = function()
  local top, dir = repo()
  comment(dir, 2)
  open(top)
  taken_at_drafts(dir)
  answer(1, 1)
  go('old')
  close_by(':q<CR>', 2)
  local said = child.lua([[
    vim.wait(2000, function()
      for _, n in ipairs(_G.notes) do if n:find('taken over', 1, true) then return true end end
    end, 10)
    local n = _G.notes
    _G.notes = {}
    return n
  ]])
  eq({ session.state(dir), final_open() }, { 'open', false })
  -- The error alone: a message after it brings the hit-enter prompt.
  eq(said, { ('agent-review: this review is taken over by another Neovim (process %d); nothing more was sent')
    :format(child.fn.getpid()) })
end

return T
