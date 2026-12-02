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

T['Ctrl-C at the question keeps the tab, and q asks again'] = function()
  local top, dir, id = repo()
  open(top)
  answer('interrupt')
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
  eq(vim.tbl_map(function(q) return q[1] end, asked()), { question(id), '1 draft is not sent: C1.' })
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

T[':q, Finish, a draft left'] = MiniTest.new_set({ parametrize = { { 3 }, { 'interrupt' } } })
T[':q, Finish, a draft left']['Cancel or Ctrl-C at the drafts question: left open, and the lock given up'] = function(at_drafts)
  local top, dir, id = repo()
  comment(dir, 2)
  open(top)
  answer(1, at_drafts)
  go('new')
  close_by(':q<CR>')
  -- Ctrl-C's error is Neovim's to show, as from <localleader>f.
  child.lua('vim.wait(200, function() return false end)')
  eq(vim.tbl_map(function(q) return q[1] end, asked()), { question(id), '1 draft is not sent: C1.' })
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
  data.tool = { version = '0.0.1' }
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

return T
