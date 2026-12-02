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
        vim.notify = function(msg) table.insert(_G.notes, msg) end
        vim.g.maplocalleader = ','
        -- confirm() takes its answers in order, and notes each question, its
        -- buttons and its default; with none left it answers as <Esc> does.
        -- It lets scheduled work run before it answers, as Neovim 0.11 and
        -- later do while a question waits; `waiting` is set meanwhile.
        _G.asked, _G.answers = {}, {}
        vim.fn.confirm = function(msg, buttons, default)
          table.insert(_G.asked, { msg, buttons or vim.NIL, default or vim.NIL })
          _G.waiting = true
          vim.wait(20)
          _G.waiting = false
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
    if not child.lua('return _G.waiting == true') then return end
    vim.uv.sleep(10)
  end
  error('a question still waits')
end

local A = { 'local a = 1', 'local b = 2', 'local c = 3' }

-- A repository with a.lua changed, and a session; returns its top folder,
-- the session's folder and its id.
local function repo()
  local top = H.repo()
  H.write(top .. '/a.lua', 'old\n')
  H.commit_all(top)
  H.write(top .. '/a.lua', table.concat(A, '\n') .. '\n')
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

T['a read-only review closes without asking'] = MiniTest.new_set({ parametrize = { { 'finished' }, { 'held' } } })
T['a read-only review closes without asking']['by q'] = function(why)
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
  go('panel')
  press('q')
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

-- Until a later commit asks there too.
T[':q in a side closes the tab without asking'] = function()
  local top, dir = repo()
  open(top)
  go('new')
  press(':q<CR>')
  until_closed(dir)
  eq({ asked(), after(dir) }, { {}, { false, 1, true, 'open' } })
end

T[':AgentReview close typed in the final comment window closes without asking'] = function()
  local top, dir = repo()
  open(top)
  go('panel')
  child.type_keys('F', '<Esc>', ':AgentReview close<CR>')
  child.lua('vim.wait(200, function() return false end)')
  eq({ asked(), final_open(), after(dir) }, { {}, false, { false, 1, true, 'open' } })
end

return T
