-- The marks of threads in the review's diff windows
-- (lua/agent_review/ui/marks.lua, from ui/layout.lua), in a Neovim of its own.
local H = dofile('tests/helpers.lua')
local eq = MiniTest.expect.equality

local anchor = require('agent_review.anchor')
local store = require('agent_review.store')

local child = MiniTest.new_child_neovim()

local T = MiniTest.new_set({
  hooks = {
    pre_case = function()
      child.restart({ '--cmd', 'set runtimepath^=' .. vim.fn.fnameescape(H.root) })
      -- Closing an open review asks whether to finish it.
      H.leave_open(child)
      -- Wide enough for the sides beside each other.
      child.o.columns, child.o.lines = 200, 30
      child.lua([[
        _G.notes = {}
        vim.notify = function(msg) table.insert(_G.notes, msg) end
        vim.g.maplocalleader = ','
        function _G.review() return require('agent_review.ui.layout').current() end
        function _G.wins()
          local w = vim.api.nvim_tabpage_list_wins(0)
          return { panel = w[1], old = w[2], new = w[3] }
        end
        -- Each thread's place in the window `name`: its first and last line,
        -- the bar on its first line and its colour, and its note.
        function _G.marks_in(name)
          local r = review()
          local buf = vim.api.nvim_win_get_buf(wins()[name])
          local all = vim.api.nvim_buf_get_extmarks(buf, r.ns, 0, -1, { details = true })
          local out = {}
          for _, m in ipairs(all) do
            local d = m[4]
            if not d.sign_text then
              -- The thread's bar on its first line, that Neovim still draws.
              local bar = {}
              for _, entry in pairs(r.marks[buf].ids) do
                if entry.at == m[1] then
                  for _, id in ipairs(entry.bars) do
                    local b = vim.api.nvim_buf_get_extmark_by_id(buf, r.ns, id, { details = true })
                    if b[1] == m[2] and not b[3].invalid then bar = b[3] end
                  end
                end
              end
              table.insert(out, {
                m[2] + 1, d.end_col == 0 and d.end_row or d.end_row + 1, bar.sign_text, bar.sign_hl_group,
                bar.virt_text and bar.virt_text[1][1],
              })
            end
          end
          return out
        end
        -- What the screen shows on line `lnum` of the buffer in window `win`.
        function _G.screen(win, lnum)
          vim.cmd('redraw')
          local row = vim.fn.screenpos(win, lnum, 1).row
          if row == 0 then return nil end
          local left = vim.fn.win_screenpos(win)[2]
          local text = ''
          for col = left, left + vim.api.nvim_win_get_width(win) - 1 do text = text .. vim.fn.screenstring(row, col) end
          return text
        end
      ]])
    end,
    post_once = child.stop,
  },
})

local function notes() return child.lua('local n = _G.notes _G.notes = {} return n') end
local function marks_in(name) return child.lua('return marks_in(...)', { name }) end
local function screen(name, lnum)
  return child.lua('local w = ... return screen(type(w) == "string" and wins()[w] or w, select(2, ...))', { name, lnum })
end
local function go(name) child.lua('vim.api.nvim_set_current_win(wins()[...])', { name }) end
local function bar_on(text) return text ~= nil and text:find('▍', 1, true) ~= nil end

local FILE = 'local a = 1\nlocal b = 2\nlocal c = 3\nlocal d = 4\nlocal e = 5\nlocal f = 6\n'
local LINES = vim.split(FILE, '\n', { trimempty = true })

-- A repository with a.lua committed as FILE and changed on disk, b.lua
-- changed too, and a session; returns its top folder, the session's folder
-- and its id.
local function setup(mode)
  local top = H.repo()
  H.write(top .. '/a.lua', FILE)
  H.write(top .. '/b.lua', 'x\n')
  H.commit_all(top)
  H.write(top .. '/a.lua', FILE .. '-- end\n')
  H.write(top .. '/b.lua', 'y\n')
  mode = mode or 'worktree'
  if mode == 'staged' then H.git(top, 'add', '-A') end
  local id = assert(require('agent_review.session').create(top, {
    mode = mode, base_commit = require('agent_review.git').base_commit(top, mode), files = {},
  }))
  return top, top .. '/.agent-review/' .. id, id
end

-- Adds a comment on lines `first` to `last`; sent unless `fields.draft`.
local function comment(dir, first, last, fields)
  fields = fields or {}
  local draft = fields.draft
  fields.draft = nil
  local place = anchor.capture(LINES, first, last)
  local id = assert(store.add(dir, vim.tbl_extend('force', {
    kind = 'change', body = 'Why?', side = 'new', path = 'a.lua',
    line = place.line, line_end = place.line_end, anchor = place.anchor, fingerprint = place.fingerprint,
  }, fields)))
  if not draft then H.send(dir, { id }) end
  return id
end

local function replied(dir, id, verdict, location)
  assert(require('agent_review.reply').write(dir, {
    comment = id, verdict = verdict, body = 'Done.', files = {}, location = location,
  }))
end

local function open(top, id)
  child.fn.chdir(top)
  child.cmd('AgentReview open' .. (id and ' ' .. id or ''))
end

T['a thread of three lines has a bar on each and its note on the first; the old side too'] = function()
  local top, dir = setup()
  comment(dir, 2, 4)
  comment(dir, 1, 2, { side = 'old' })
  open(top)
  eq(notes(), {})
  eq(marks_in('new'), { { 2, 4, '▍ ', 'AgentReviewWaiting', 'C1 change · waiting' } })
  eq(marks_in('old'), { { 1, 2, '▍ ', 'AgentReviewWaiting', 'C2 change · waiting' } })
  eq(vim.tbl_map(function(n) return bar_on(screen('new', n)) end, { 1, 2, 3, 4, 5 }), { false, true, true, true, false })
  eq(vim.tbl_map(function(n) return bar_on(screen('old', n)) end, { 1, 2, 3 }), { true, true, false })
  eq({ screen('new', 2):find('C1 change · waiting', 1, true) ~= nil, screen('new', 3):find('C1', 1, true) }, { true, nil })
end

T['the marks are not in another tab on the same file, nor after the review is closed'] = function()
  local top, dir = setup()
  comment(dir, 2, 4)
  open(top)
  child.cmd('tabnew ' .. top .. '/a.lua')
  local win = child.api.nvim_get_current_win()
  local first = screen(win, 2)
  -- Every line, on 0.10 too: each bar is a mark of one line.
  eq({ bar_on(first), first:find('C1', 1, true), bar_on(screen(win, 3)), bar_on(screen(win, 4)) }, { false, nil, false, false })
  child.cmd('tabprevious')
  local ns = child.lua_get('review().ns')
  local buf = child.fn.bufnr(top .. '/a.lua')
  -- Its place, and a bar on each of its three lines.
  eq(#child.api.nvim_buf_get_extmarks(buf, ns, 0, -1, {}), 4)
  child.cmd('AgentReview close')
  eq(#child.api.nvim_buf_get_extmarks(buf, ns, 0, -1, {}), 0)
end

T['two reviews of one repository each show their own marks'] = function()
  local top, dir, first = setup()
  comment(dir, 2, 2)
  local second = assert(require('agent_review.session').create(top, {
    mode = 'worktree', base_commit = require('agent_review.git').base_commit(top, 'worktree'), files = {},
  }))
  comment(top .. '/.agent-review/' .. second, 4, 4)
  open(top, first)
  open(top, second)
  eq({ bar_on(screen('new', 2)), bar_on(screen('new', 4)) }, { false, true })
  child.cmd('tabprevious')
  eq({ bar_on(screen('new', 2)), bar_on(screen('new', 4)) }, { true, false })
end

T['the old side and a staged new side have their marks on the right lines when shown again'] = function()
  local top, dir = setup('staged')
  comment(dir, 3, 3)
  comment(dir, 2, 2, { side = 'old' })
  open(top)
  local function both() return { marks_in('old')[1][1], marks_in('new')[1][1] } end
  eq(both(), { 2, 3 })
  go('panel')
  child.fn.search('b.lua')
  child.type_keys('<CR>')
  go('panel')
  child.fn.search('a.lua')
  child.type_keys('<CR>')
  eq(both(), { 2, 3 })
end

T['a mark moves with what is typed above it, and stays there while the text is unsaved'] = function()
  local top, dir = setup()
  comment(dir, 3, 3)
  open(top)
  child.lua('vim.api.nvim_buf_set_lines(vim.api.nvim_win_get_buf(wins().new), 0, 0, false, { "-- new" })')
  eq(marks_in('new')[1][1], 4)
  go('panel')
  child.fn.search('b.lua')
  child.type_keys('<CR>')
  go('panel')
  child.fn.search('a.lua')
  child.type_keys('<CR>')
  eq({ marks_in('new')[1][1], child.lua_get('review().places.C1.line') }, { 4, 4 })
  -- A reply changes its look, not its place.
  replied(dir, 'C1', 'fixed')
  child.cmd('AgentReview refresh')
  eq({ marks_in('new')[1], child.lua_get('review().places.C1.line') },
    { { 4, 4, '▍ ', 'AgentReviewDone', 'C1 change · fixed' }, 4 })
end

T['a commented line deleted in unsaved text: its mark is left as it is, to be found by its text when saved'] = function()
  local top, dir = setup()
  comment(dir, 3, 3)
  open(top)
  child.lua('vim.api.nvim_buf_set_lines(vim.api.nvim_win_get_buf(wins().new), 2, 3, false, {})')
  go('panel')
  child.fn.search('b.lua')
  child.type_keys('<CR>')
  go('panel')
  child.fn.search('a.lua')
  child.type_keys('<CR>')
  eq(child.lua([[
    local r, buf = review(), vim.api.nvim_win_get_buf(wins().new)
    local id = r.marks[buf].ids.C1
    return { require('agent_review.ui.marks').lines(buf, r.ns, id) }
  ]]), {})
  -- Nothing of it shows on the line that moved up, on 0.10 and 0.11 too.
  local text = screen('new', 3)
  eq({ bar_on(text), text:find('C1', 1, true) }, { false, nil })
end

T['the lines of a thread deleted in unsaved text: neither its bars nor its note show'] = function()
  local top, dir = setup()
  comment(dir, 3, 4)
  open(top)
  child.lua('vim.api.nvim_buf_set_lines(vim.api.nvim_win_get_buf(wins().new), 2, 4, false, {})')
  child.cmd('AgentReview refresh')
  local text = screen('new', 3)
  eq({ bar_on(text), text:find('C1', 1, true) }, { false, nil })
end

T['a review that can write again draws its marks where they are now'] = function()
  local top, dir = setup()
  comment(dir, 3, 3)
  open(top)
  H.write(dir .. '/events.jsonl', 'nonsense\n')
  child.lua('require("agent_review.ui.layout").check()')
  H.write(top .. '/a.lua', '-- one\n-- two\n' .. FILE)
  vim.uv.fs_unlink(dir .. '/events.jsonl')
  child.lua('require("agent_review.ui.layout").check()')
  eq({ child.lua_get('review().read_only'), marks_in('new')[1][1] }, { vim.NIL, 5 })
end

T['a review that takes its lock again by open draws its marks where they are now'] = function()
  local top, dir = setup()
  comment(dir, 3, 3)
  H.write(dir .. '/nvim.lock', vim.json.encode({ version = 1, pid = vim.fn.getpid(), token = 'other' }))
  open(top)
  H.write(top .. '/a.lua', '-- one\n-- two\n' .. FILE)
  H.write(dir .. '/nvim.lock', vim.json.encode({ version = 1, pid = vim.fn.getpid(), token = 'other', released = true }))
  open(top)
  eq({ child.lua_get('review().read_only'), marks_in('new')[1][1] }, { vim.NIL, 5 })
end

T['a file changed on disk, then a refresh: the mark is on the new lines'] = function()
  local top, dir = setup()
  comment(dir, 3, 3)
  open(top)
  H.write(top .. '/a.lua', '-- one\n-- two\n' .. FILE)
  child.cmd('AgentReview refresh')
  eq(marks_in('new'), { { 5, 5, '▍ ', 'AgentReviewWaiting', 'C1 change · waiting' } })
end

T['the last line of a thread deleted in unsaved text: the thread ends on the line before'] = function()
  local top, dir = setup()
  comment(dir, 2, 3)
  open(top)
  child.lua('vim.api.nvim_buf_set_lines(vim.api.nvim_win_get_buf(wins().new), 2, 3, false, {})')
  child.cmd('AgentReview refresh')
  eq({ child.lua_get('review().places.C1'), marks_in('new')[1][2] },
    { { side = 'new', path = 'a.lua', line = 2, line_end = 2 }, 2 })
end

T['the last line of a thread emptied in unsaved text stays in the thread'] = function()
  local top, dir = setup()
  comment(dir, 2, 3)
  open(top)
  child.lua('vim.api.nvim_buf_set_text(vim.api.nvim_win_get_buf(wins().new), 2, 0, 2, 11, { "" })')
  child.cmd('AgentReview refresh')
  eq(child.lua_get('review().places.C1'), { side = 'new', path = 'a.lua', line = 2, line_end = 3 })
end

T['a commented line deleted in unsaved text, then a refresh: the thread keeps its place and its mark'] = MiniTest.new_set({
  parametrize = { { '1 waiting' }, { '1 draft' } },
})
T['a commented line deleted in unsaved text, then a refresh: the thread keeps its place and its mark']['for'] = function(state)
  local top, dir = setup()
  comment(dir, 3, 3, { draft = state == '1 draft' })
  open(top)
  child.lua('vim.api.nvim_buf_set_lines(vim.api.nvim_win_get_buf(wins().new), 2, 3, false, {})')
  child.cmd('AgentReview refresh')
  eq({ child.lua_get('review().places.C1.line'), #marks_in('new') }, { 3, 1 })
  eq(child.lua('return vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(wins().panel), 1, 2, false)[1]'), state)
end

T['a reply that moves a thread to another file wins over its mark in unsaved text, whole or not'] = MiniTest.new_set({
  parametrize = { { 'whole' }, { 'broken' } },
})
T['a reply that moves a thread to another file wins over its mark in unsaved text, whole or not']['as'] = function(mark)
  local top, dir = setup()
  comment(dir, 3, 3)
  open(top)
  local buf = 'vim.api.nvim_win_get_buf(wins().new)'
  if mark == 'whole' then
    child.lua('vim.api.nvim_buf_set_lines(' .. buf .. ', 0, 0, false, { "-- one" })')
  else
    child.lua('vim.api.nvim_buf_set_lines(' .. buf .. ', 2, 3, false, {})')
  end
  replied(dir, 'C1', 'fixed', { path = 'b.lua', line = 1, line_end = 1, fingerprint = anchor.fingerprint({ 'y' }) })
  child.cmd('AgentReview refresh')
  eq({ child.lua_get('review().places.C1'), marks_in('new') }, { { side = 'new', path = 'b.lua', line = 1, line_end = 1 }, {} })
end

T['a draft lost at a refresh loses its mark'] = function()
  local top, dir = setup()
  comment(dir, 3, 3, { draft = true })
  open(top)
  eq(#marks_in('new'), 1)
  H.write(top .. '/a.lua', 'all\nnew\n')
  child.cmd('AgentReview refresh')
  eq({ marks_in('new'), child.lua_get('review().places.C1') }, { {}, false })
  -- Its bar too.
  eq(child.lua('return #vim.api.nvim_buf_get_extmarks(vim.api.nvim_win_get_buf(wins().new), review().ns, 0, -1, {})'), 0)
end

T['in a buffer with unsaved text the mark wins over the text: a changed line keeps its thread'] = function()
  local top, dir = setup()
  comment(dir, 3, 3)
  open(top)
  -- Typed inside the line: the mark stays whole, while the text is found no more.
  child.lua('vim.api.nvim_buf_set_text(vim.api.nvim_win_get_buf(wins().new), 2, 11, 2, 11, { "0" })')
  child.cmd('AgentReview refresh')
  eq({ marks_in('new')[1][1], child.lua_get('review().places.C1.line') }, { 3, 3 })
  eq(child.lua('return vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(wins().panel), 1, 2, false)[1]'), '1 waiting')
end

T['in one file, a thread that was found has its mark, and a lost one has none'] = function()
  local top, dir = setup()
  comment(dir, 3, 3)
  local place = anchor.capture({ 'gone away', 'for good' }, 1, 1)
  assert(store.add(dir, {
    kind = 'change', body = 'Why?', side = 'new', path = 'a.lua', line = 1, line_end = 1,
    anchor = place.anchor, fingerprint = place.fingerprint,
  }))
  open(top)
  eq({ #marks_in('new'), marks_in('new')[1][5], child.lua_get('review().places.C2') }, { 1, 'C1 change · waiting', false })
end

T['each state has its colour and note; two threads on one line show both notes'] = function()
  local top, dir = setup()
  comment(dir, 1, 1, { draft = true })
  comment(dir, 2, 2)
  comment(dir, 3, 3)
  comment(dir, 4, 4, { kind = 'question' })
  comment(dir, 5, 5)
  comment(dir, 6, 6)
  comment(dir, 1, 1)
  comment(dir, 2, 2, { kind = 'question' })
  comment(dir, 3, 3)
  replied(dir, 'C3', 'fixed')
  replied(dir, 'C4', 'answered')
  replied(dir, 'C5', 'refused')
  replied(dir, 'C6', 'anchor-lost')
  -- The verdict need not be the one its kind asks for.
  replied(dir, 'C8', 'fixed')
  replied(dir, 'C9', 'answered')
  open(top)
  local got = marks_in('new')
  table.sort(got, function(a, b) return a[5] < b[5] end)
  eq(got, {
    { 1, 1, '▍ ', 'AgentReviewDraft', 'C1 change · draft' },
    { 2, 2, '▍ ', 'AgentReviewWaiting', 'C2 change · waiting' },
    { 3, 3, '▍ ', 'AgentReviewDone', 'C3 change · fixed' },
    { 4, 4, '▍ ', 'AgentReviewDone', 'C4 question · answered' },
    { 5, 5, '▍ ', 'AgentReviewRefused', 'C5 change · refused' },
    { 6, 6, '▍ ', 'AgentReviewRefused', 'C6 change · anchor-lost' },
    { 1, 1, '▍ ', 'AgentReviewWaiting', 'C7 change · waiting' },
    { 2, 2, '▍ ', 'AgentReviewDone', 'C8 question · fixed' },
    { 3, 3, '▍ ', 'AgentReviewDone', 'C9 change · answered' },
  })
  local line = screen('new', 1)
  eq({ line:find('C1 change · draft', 1, true) ~= nil, line:find('C7 change · waiting', 1, true) ~= nil }, { true, true })
  eq(child.api.nvim_get_hl(0, { name = 'AgentReviewDone' }).link, 'DiagnosticOk')
end

T['the keys for the next and the previous comment move between marks, and say so at the ends'] = function()
  local top, dir = setup()
  comment(dir, 1, 1)
  comment(dir, 3, 3)
  comment(dir, 5, 6)
  open(top)
  go('new')
  child.api.nvim_win_set_cursor(0, { 2, 0 })
  local function line() return child.api.nvim_win_get_cursor(0)[1] end
  child.type_keys(',n')
  eq(line(), 3)
  child.type_keys(',n')
  eq(line(), 5)
  child.type_keys(',n')
  eq({ line(), notes() }, { 5, { 'agent-review: no comment below' } })
  child.type_keys(',p')
  eq(line(), 3)
  child.type_keys(',p', ',p')
  eq({ line(), notes() }, { 1, { 'agent-review: no comment above' } })
end

T['the key for the next comment passes over a thread whose lines were deleted'] = function()
  local top, dir = setup()
  comment(dir, 3, 3)
  open(top)
  child.lua('vim.api.nvim_buf_set_lines(vim.api.nvim_win_get_buf(wins().new), 2, 3, false, {})')
  go('new')
  child.api.nvim_win_set_cursor(0, { 1, 0 })
  child.type_keys(',n')
  eq({ child.api.nvim_win_get_cursor(0)[1], notes() }, { 1, { 'agent-review: no comment below' } })
end

return T
