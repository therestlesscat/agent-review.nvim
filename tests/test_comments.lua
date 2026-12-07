-- The comment window (lua/agent_review/ui/comments.lua), opened from the
-- diff windows of a review, in a Neovim of its own.
local H = dofile('tests/helpers.lua')
local eq = MiniTest.expect.equality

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
        -- confirm() answers what _G.answer says, and notes that it asked;
        -- 'interrupt' throws, as Ctrl-C makes confirm() do.
        _G.asked, _G.answer = {}, 2
        vim.fn.confirm = function(msg)
          table.insert(_G.asked, msg)
          if _G.answer == 'interrupt' then error('Keyboard interrupt', 0) end
          return _G.answer
        end
        function _G.review() return require('agent_review.ui.layout').current() end
        -- The side windows by the review's own handles: a side can be hidden.
        function _G.wins()
          local r = review()
          if r then
            local function shown(win) return vim.api.nvim_win_is_valid(win) and win or nil end
            return { panel = r.panel_win, old = shown(r.old_win), new = shown(r.new_win) }
          end
          local w = vim.tbl_filter(function(win) return vim.api.nvim_win_get_config(win).relative == '' end,
            vim.api.nvim_tabpage_list_wins(0))
          return { panel = w[1], old = w[2], new = w[3] }
        end
        -- The floating windows, as { title, footer, height, the line they are
        -- under (from 1), the window they are in, as 'old' or 'new' }.
        function _G.floats()
          local out = {}
          for _, win in ipairs(vim.api.nvim_list_wins()) do
            local c = vim.api.nvim_win_get_config(win)
            if c.relative ~= '' then
              table.insert(out, {
                c.title and c.title[1][1], c.footer and c.footer[1][1], vim.api.nvim_win_get_height(win),
                c.bufpos and c.bufpos[1] + 1, c.win == wins().old and 'old' or c.win == wins().new and 'new' or c.win,
              })
            end
          end
          return out
        end
      ]])
    end,
    post_once = child.stop,
  },
})

local function notes() return child.lua('local n = _G.notes _G.notes = {} return n') end
local function asked() return child.lua('local n = _G.asked _G.asked = {} return n') end
local function floats() return child.lua('return floats()') end
local function go(name) child.lua('vim.api.nvim_set_current_win(wins()[...])', { name }) end
local function setup(opts) child.lua('require("agent-review").setup(' .. opts .. ')') end

local FILE = 'local a = 1\nlocal b = 2\nlocal c = 3\nlocal d = 4\n'

-- A repository with a.lua changed, c.lua added and d.lua deleted, and a
-- session; returns its top folder, the session's folder and its id.
local function repo()
  local top = H.repo()
  H.write(top .. '/a.lua', FILE)
  H.write(top .. '/d.lua', 'gone\n')
  H.commit_all(top)
  H.write(top .. '/a.lua', FILE .. '-- end\n')
  H.write(top .. '/c.lua', 'new\n')
  vim.uv.fs_unlink(top .. '/d.lua')
  local id = assert(require('agent_review.session').create(top, {
    mode = 'worktree', base_commit = require('agent_review.git').base_commit(top, 'worktree'), files = {},
  }))
  return top, top .. '/.agent-review/' .. id, id
end

local function open(top, id)
  child.fn.chdir(top)
  child.cmd('AgentReview open' .. (id and ' ' .. id or ''))
  eq(notes(), {})
end

-- Shows the file `path` from the panel.
local function show(path)
  go('panel')
  child.fn.search(path)
  child.type_keys('<CR>')
end

local FOOT = ' :w save · <Tab> question · q cancel '

T['the window opens under one line, under a range, and on the old side, in insert mode'] = function()
  local top = repo()
  open(top)
  go('new')
  child.api.nvim_win_set_cursor(0, { 3, 0 })
  child.type_keys(',c')
  eq({ floats(), child.fn.mode() }, { { { ' New change request · new side · line 3 ', FOOT, 3, 3, 'new' } }, 'i' })
  child.type_keys('<Esc>', 'q')
  eq(floats(), {})
  go('new')
  child.api.nvim_win_set_cursor(0, { 2, 0 })
  child.type_keys('V', 'j', ',q')
  eq({ floats(), child.fn.mode() }, {
    { { ' New question · new side · lines 2–3 ', ' :w save · <Tab> change · q cancel ', 3, 3, 'new' } }, 'i',
  })
  child.type_keys('<Esc>', 'q')
  go('old')
  child.api.nvim_win_set_cursor(0, { 1, 0 })
  child.type_keys(',c')
  eq(floats(), { { ' New change request · old side · line 1 ', FOOT, 3, 1, 'old' } })
  -- As wide as the diff window less 4 columns.
  eq(child.api.nvim_win_get_width(0), child.api.nvim_win_get_width(child.lua_get('wins().old')) - 4)
end

T['an empty side and a read-only review take no comments, where a side with lines does'] = function()
  local top, dir, id = repo()
  open(top)
  -- Added: its new side, shown alone, takes one.
  show('c.lua')
  go('new')
  child.type_keys(',c')
  eq(#floats(), 1)
  child.type_keys('<Esc>', 'q')
  -- Gone from disk as well: both sides empty, both shown, neither takes one.
  vim.uv.fs_unlink(top .. '/c.lua')
  show('d.lua')
  show('c.lua')
  go('old')
  child.type_keys(',c')
  eq({ floats(), notes() }, { {}, { 'agent-review: there is nothing to comment on: old · no such file' } })
  go('new')
  child.type_keys(',c')
  eq({ floats(), notes() }, { {}, { 'agent-review: there is nothing to comment on: new · not on disk' } })
  child.cmd('AgentReview close')
  H.write(dir .. '/events.jsonl', '{"type":"finish","seq":1}\n')
  open(top, id)
  go('new')
  child.type_keys(',c')
  eq({ floats(), notes() }, { {}, { 'agent-review: this review is finished; it takes no comments' } })
end

T['with no file shown, the keys say so and open nothing'] = function()
  local top = H.repo()
  H.write(top .. '/a.lua', FILE)
  H.commit_all(top)
  require('agent_review.session').create(top, {
    mode = 'worktree', base_commit = require('agent_review.git').base_commit(top, 'worktree'), files = {},
  })
  open(top)
  go('new')
  child.type_keys(',c')
  eq({ floats(), notes() }, { {}, { 'agent-review: no file is shown' } })
end

T['keys set otherwise between two windows: the second has only its own'] = function()
  local top = repo()
  open(top)
  go('new')
  child.type_keys(',c', '<Esc>', 'q')
  setup('{ keys = { input = { cancel = "<C-x>" } } }')
  go('new')
  child.type_keys(',c', '<Esc>')
  eq({ child.fn.maparg('q', 'n'), child.fn.maparg('<C-x>', 'n') ~= '' }, { '', true })
end

T['a key that cannot be mapped is told of once'] = function()
  setup('{ keys = { input = { cancel = ("x"):rep(80) } } }')
  local top = repo()
  open(top)
  for _ = 1, 2 do
    go('new')
    child.type_keys(',c', '<Esc>', '<C-w>w')
  end
  eq(#vim.tbl_filter(function(n) return n:find('keys.input.cancel', 1, true) ~= nil end, notes()), 1)
end

T['the text of the last window is not in the undo history of the next'] = function()
  local top = repo()
  open(top)
  go('new')
  child.type_keys(',c', 'One', '<Esc>', '<C-w>w')
  go('new')
  child.type_keys(',c', '<Esc>', 'u')
  eq(child.api.nvim_buf_get_lines(0, 0, -1, false), { '' })
end

T['<Tab> switches the kind and the title; q asks when text was typed'] = function()
  local top = repo()
  open(top)
  go('new')
  child.fn.cursor(1, 1)
  child.type_keys(',c', 'Why?', '<Esc>', '<Tab>')
  eq(floats()[1][1], ' New question · new side · line 1 ')
  eq(floats()[1][2], ' :w save · <Tab> change · q cancel ')
  child.type_keys('<Tab>')
  eq(floats()[1][1], ' New change request · new side · line 1 ')
  -- No: the window stays, with its text.
  child.type_keys('q')
  eq({ asked(), #floats(), child.api.nvim_buf_get_lines(0, 0, -1, false) }, { { 'Throw away this comment?\n' }, 1, { 'Why?' } })
  child.lua('_G.answer = 1')
  child.type_keys('q')
  eq({ asked(), floats() }, { { 'Throw away this comment?\n' }, {} })
  -- Nothing typed: closed without asking.
  go('new')
  child.type_keys(',c', '<Esc>', 'q')
  eq({ asked(), floats() }, { {}, {} })
end

T[':qa with the window open and text in it is not refused by the window'] = function()
  local top = repo()
  open(top)
  go('new')
  child.type_keys(',c', 'Why?', '<Esc>')
  eq(child.bo.modified, false)
  -- Neovim leaves, so the call ends with its channel closed, and so does the
  -- next one; refused, it would end with E37.
  local ok, err = pcall(child.lua, 'vim.cmd("qa")')
  eq({ ok, tostring(err):find('E37', 1, true), (pcall(child.lua, 'return 1')) }, { false, nil, false })
end

T['the window grows with the text up to float_max_height'] = function()
  setup('{ float_max_height = 5 }')
  local top = repo()
  open(top)
  go('new')
  child.type_keys(',c')
  eq(floats()[1][3], 3)
  child.type_keys('1<CR>2<CR>3<CR>4')
  eq(floats()[1][3], 4)
  child.type_keys('<CR>5<CR>6<CR>7')
  eq(floats()[1][3], 5)
end

T['the footer shows a key as it is set, and leaves out an action set to false'] = function()
  setup('{ keys = { input = { toggle_kind = "<C-t>", cancel = false } } }')
  local top = repo()
  open(top)
  go('new')
  child.type_keys(',q')
  eq(floats()[1][2], ' :w save · <C-T> change ')
end

T['the buffer of the window is gone once the review is closed'] = function()
  local top, _, id = repo()
  open(top)
  go('new')
  child.type_keys(',c', 'Why?', '<Esc>', '<C-w>w')
  eq(floats(), {})
  local name = 'agent-review://' .. id .. '/comment'
  eq(child.fn.bufnr(name) > 0, true)
  child.cmd('AgentReview close')
  eq(child.fn.bufnr(name), -1)
end

T['q, then Ctrl-C at the question: the window stays, with its text'] = function()
  local top = repo()
  open(top)
  go('new')
  child.lua('_G.answer = "interrupt"')
  child.type_keys(',c', 'Why?', '<Esc>', 'q')
  eq({ asked(), #floats(), child.api.nvim_buf_get_lines(0, 0, -1, false) }, { { 'Throw away this comment?\n' }, 1, { 'Why?' } })
end

-- With ask_on_discard off, turned off while the window is open: q asks
-- nothing, and the text goes to the unnamed register.
T['ask_on_discard off: q closes unasked, and the text is in the unnamed register'] = function()
  local top, dir = repo()
  open(top)
  go('new')
  child.fn.cursor(1, 1)
  child.type_keys(',c', 'Why?', '<CR>', '<Esc>')
  setup('{ ask_on_discard = false }')
  notes()
  child.type_keys('q')
  child.lua('vim.wait(20)')
  eq({ asked(), floats(), child.fn.getreg('"') }, { {}, {}, 'Why?' })
  eq({ notes(), child.lua_get('_G.level') }, { { 'agent-review: the text of the comment is in the unnamed register' }, vim.log.levels.INFO })
  eq(#assert(require('agent_review.store').load(dir)).comments, 0)
end

T['ask_on_discard off: q with nothing typed leaves the unnamed register as it was'] = function()
  local top = repo()
  open(top)
  setup('{ ask_on_discard = false }')
  notes()
  child.fn.setreg('"', 'before')
  go('new')
  child.type_keys(',c', '<Esc>', 'q')
  child.lua('vim.wait(20)')
  eq({ asked(), floats(), child.fn.getreg('"'), notes() }, { {}, {}, 'before', {} })
end

return T
