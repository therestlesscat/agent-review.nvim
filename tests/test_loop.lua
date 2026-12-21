-- Send and Finish in the review tab (lua/agent_review/ui/layout.lua), in a
-- Neovim of its own.
local H = dofile('tests/helpers.lua')
local eq = MiniTest.expect.equality

local anchor = require('agent_review.anchor')
local store = require('agent_review.store')
local events = require('agent_review.events')
local batch = require('agent_review.batch')

local child = MiniTest.new_child_neovim()

local T = MiniTest.new_set({
  hooks = {
    pre_case = function()
      child.restart({ '--cmd', 'set runtimepath^=' .. vim.fn.fnameescape(H.root) })
      child.o.columns, child.o.lines = 120, 30
      child.lua([[
        _G.notes = {}
        -- Each message with its level, in the order shown.
        vim.notify = function(msg, level) table.insert(_G.notes, { msg, level }) end
        vim.g.maplocalleader = ','
        -- confirm() takes its answers in order, and notes what it asked; with
        -- none left it answers as <Esc> does. 'interrupt' throws, as Ctrl-C
        -- makes confirm() do.
        _G.asked, _G.answers, _G.defaults = {}, {}, {}
        vim.fn.confirm = function(msg, _, default)
          table.insert(_G.asked, msg)
          table.insert(_G.defaults, default)
          local choice = table.remove(_G.answers, 1)
          if choice == 'interrupt' then error('Keyboard interrupt', 0) end
          return choice or 0
        end
        function _G.review() return require('agent_review.ui.layout').current() end
        function _G.wins()
          local w = vim.tbl_filter(function(win) return vim.api.nvim_win_get_config(win).relative == '' end,
            vim.api.nvim_tabpage_list_wins(0))
          return { panel = w[1], old = w[2], new = w[3] }
        end
        function _G.panel() return vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(wins().panel), 0, -1, false) end
        -- The colours of the bars in the sign column of the new side, each once.
        function _G.bars()
          local r, seen, out = review(), {}, {}
          local buf = vim.api.nvim_win_get_buf(wins().new)
          for _, m in ipairs(vim.api.nvim_buf_get_extmarks(buf, r.ns, 0, -1, { details = true })) do
            local group = m[4].sign_hl_group
            if group and not seen[group] then seen[group] = true table.insert(out, group) end
          end
          table.sort(out)
          return out
        end
      ]])
    end,
    post_once = child.stop,
  },
})

-- The messages shown since the last call, taken off the list: notes() gives
-- their text, heard() each text with its level.
local function notes()
  return child.lua('local n = _G.notes _G.notes = {} return vim.tbl_map(function(m) return m[1] end, n)')
end
local function heard() return child.lua('local n = _G.notes _G.notes = {} return n') end
local ERROR, WARN, INFO = vim.log.levels.ERROR, vim.log.levels.WARN, vim.log.levels.INFO
local function asked() return child.lua('local a = _G.asked _G.asked = {} return a') end
local function defaults() return child.lua('local d = _G.defaults _G.defaults = {} return d') end
local function answer(...) child.lua('_G.answers = { ... }', { ... }) end
local function go(name) child.lua('vim.api.nvim_set_current_win(wins()[...])', { name }) end
local function panel() return child.lua('return panel()') end

local A = { 'local a = 1', 'local b = 2', 'local c = 3', 'local d = 4' }
local B = { 'one', 'two', 'three' }

-- A repository with a.lua and b.lua changed, and a session; returns its top
-- folder, the session's folder and its id.
local function repo()
  local top = H.repo()
  H.write(top .. '/a.lua', 'old\n')
  H.write(top .. '/b.lua', 'old\n')
  H.commit_all(top)
  H.write(top .. '/a.lua', table.concat(A, '\n') .. '\n')
  H.write(top .. '/b.lua', table.concat(B, '\n') .. '\n')
  local id = assert(require('agent_review.session').create(top, {
    mode = 'worktree', base_commit = require('agent_review.git').base_commit(top, 'worktree'), files = {},
  }))
  return top, top .. '/.agent-review/' .. id, id
end

-- Adds a draft on lines `first` to `last` of the new side of `path`, whose
-- lines are `lines`; returns its id.
local function comment(dir, path, lines, first, last, body)
  local at = anchor.capture(lines, first, last or first)
  return assert(store.add(dir, {
    kind = 'change', side = 'new', path = path, body = body or 'Why?',
    line = at.line, line_end = at.line_end, anchor = at.anchor, fingerprint = at.fingerprint,
  }))
end

local function open(top, id)
  child.fn.chdir(top)
  child.cmd('AgentReview open' .. (id and ' ' .. id or ''))
end

-- The comments of the session in `dir` by id: their state and batch.
local function states(dir)
  local out = {}
  for _, c in ipairs(assert(store.load(dir)).comments) do out[c.id] = { c.state, c.batch } end
  return out
end

local function log(dir)
  return vim.tbl_map(function(e) return e.type .. (e.n and ' ' .. e.n or '') end, assert(events.read(dir)))
end

local function exists(path) return vim.uv.fs_stat(path) ~= nil end

-- Opens the file at `path` of the review in its two sides.
local function show(path)
  go('panel')
  child.fn.search('\\V' .. path)
  child.type_keys('<CR>')
end

-- Types `text` as a new first line in the new side, and leaves it unsaved.
local function edit_unsaved(text)
  go('new')
  child.type_keys('gg', 'O', text, '<Esc>')
  eq(child.bo.modified, true)
end

T['S in the panel and <localleader>s in a diff window send; wait hands the batch out'] = function()
  local top, dir, id = repo()
  comment(dir, 'a.lua', A, 2)
  comment(dir, 'a.lua', A, 3, 4)
  open(top)
  eq({ notes(), child.lua('return bars()') }, { {}, { 'AgentReviewDraft' } })
  go('panel')
  child.type_keys('S')
  eq(notes(), { 'agent-review: batch 1 sent: C1 C2' })
  eq(child.lua('return bars()'), { 'AgentReviewWaiting' })
  eq(states(dir), { C1 = { 'sent', 1 }, C2 = { 'sent', 1 } })
  eq({ log(dir), panel()[2] }, { { 'batch 1' }, '2 waiting' })
  local res = H.run({ H.tool, 'wait', '--session', id, '--timeout', '0' }, { cwd = top })
  eq({ res.code, res.stdout }, { 0, ('EVENT batch 1\nFILE %s/batches/1.md\nCOMMENTS C1 C2\n'):format(dir) })

  comment(dir, 'a.lua', A, 1)
  child.cmd('AgentReview refresh')
  go('new')
  child.type_keys(',s')
  eq(notes(), { 'agent-review: batch 2 sent: C3' })
  eq({ log(dir), states(dir).C3 }, { { 'batch 1', 'batch 2' }, { 'sent', 2 } })
end

T[':AgentReview send sends; outside a review tab it says there is none'] = function()
  local top, dir = repo()
  comment(dir, 'a.lua', A, 2)
  open(top)
  child.cmd('AgentReview send')
  eq({ notes(), log(dir) }, { { 'agent-review: batch 1 sent: C1' }, { 'batch 1' } })
  child.cmd('tabnew')
  child.cmd('AgentReview send')
  eq(notes(), { 'agent-review: no review in this tab' })
end

T['no drafts: nothing to send'] = function()
  local top, dir = repo()
  open(top)
  go('panel')
  child.type_keys('S')
  eq({ notes(), exists(dir .. '/events.jsonl') }, { { 'agent-review: no drafts to send' }, false })
end

T['a draft on an unsaved file: Save writes it first, and the batch has the lines as saved'] = function()
  local top, dir = repo()
  comment(dir, 'a.lua', A, 3)
  open(top)
  edit_unsaved('-- new')
  answer(1)
  go('panel')
  child.type_keys('S')
  eq({ asked(), defaults() }, { { 'a.lua holds drafts and has unsaved changes.\n' }, { 1 } })
  eq(notes(), { 'agent-review: batch 1 sent: C1' })
  eq(H.read(top .. '/a.lua'), '-- new\n' .. table.concat(A, '\n') .. '\n')
  local sent = vim.json.decode(H.read(dir .. '/batches/1.json')).comments[1]
  eq({ sent.line, sent.line_end, sent.anchor.lines }, { 4, 4, { 'local c = 3' } })
end

T['a draft on an unsaved file: Cancel'] = MiniTest.new_set({ parametrize = { { 2 }, { 'interrupt' } } })
T['a draft on an unsaved file: Cancel']['or Ctrl-C sends nothing and leaves it unsaved'] = function(choice)
  local top, dir = repo()
  comment(dir, 'a.lua', A, 3)
  open(top)
  edit_unsaved('-- new')
  answer(choice)
  go('panel')
  child.type_keys('S')
  eq(#asked(), 1)
  eq({ notes(), states(dir), exists(dir .. '/batches') }, { {}, { C1 = { 'draft', nil } }, false })
  eq(child.api.nvim_get_option_value('modified', { buf = child.api.nvim_win_get_buf(child.lua_get('wins().new')) }), true)
end

T['a draft on an unsaved file that cannot be written: Neovim says why, nothing is sent'] = function()
  if vim.uv.getuid() == 0 then
    MiniTest.skip('root writes a read-only file')
  end
  local top, dir = repo()
  comment(dir, 'a.lua', A, 3)
  open(top)
  edit_unsaved('-- new')
  vim.uv.fs_chmod(top .. '/a.lua', tonumber('444', 8))
  MiniTest.finally(function() vim.uv.fs_chmod(top .. '/a.lua', tonumber('644', 8)) end)
  answer(1)
  go('panel')
  child.type_keys('S')
  eq(notes(), { ('agent-review: E505: "%s/a.lua" is read-only (add ! to override)'):format(top) })
  eq({ states(dir), exists(dir .. '/batches') }, { { C1 = { 'draft', nil } }, false })
end

T['two unsaved files with drafts: one question for both'] = function()
  local top, dir = repo()
  comment(dir, 'a.lua', A, 3)
  comment(dir, 'b.lua', B, 1)
  open(top)
  edit_unsaved('-- new')
  show('b.lua')
  edit_unsaved('-- new')
  answer(1)
  go('panel')
  child.type_keys('S')
  eq(asked(), { '2 files with drafts have unsaved changes: a.lua, b.lua\n' })
  eq(notes(), { 'agent-review: batch 1 sent: C1 C2' })
end

T['an unsaved file with no draft is not asked about'] = function()
  local top, dir = repo()
  comment(dir, 'a.lua', A, 3)
  open(top)
  show('b.lua')
  edit_unsaved('-- new')
  go('panel')
  child.type_keys('S')
  eq({ asked(), notes() }, { {}, { 'agent-review: batch 1 sent: C1' } })
  eq(H.read(top .. '/b.lua'), table.concat(B, '\n') .. '\n')
end

T['a draft on the old side of a file with unsaved text is not asked about'] = function()
  local top, dir = repo()
  local at = anchor.capture({ 'old' }, 1, 1)
  assert(store.add(dir, {
    kind = 'change', side = 'old', path = 'a.lua', body = 'Why?',
    line = at.line, line_end = at.line_end, anchor = at.anchor, fingerprint = at.fingerprint,
  }))
  open(top)
  edit_unsaved('-- new')
  go('panel')
  child.type_keys('S')
  eq({ asked(), notes() }, { {}, { 'agent-review: batch 1 sent: C1' } })
end

T['in a staged review, the user\'s own buffer of a file with unsaved text is not asked about'] = function()
  local top = H.repo()
  H.write(top .. '/a.lua', 'old\n')
  H.commit_all(top)
  H.write(top .. '/a.lua', table.concat(A, '\n') .. '\n')
  H.git(top, 'add', 'a.lua')
  local id = assert(require('agent_review.session').create(top, {
    mode = 'staged', base_commit = require('agent_review.git').base_commit(top, 'staged'), files = {},
  }))
  local dir = top .. '/.agent-review/' .. id
  comment(dir, 'a.lua', A, 2)
  open(top)
  notes()
  child.cmd('tabnew ' .. vim.fn.fnameescape(top .. '/a.lua'))
  child.type_keys('O', '-- mine', '<Esc>')
  child.cmd('tabprevious')
  go('panel')
  child.type_keys('S')
  eq({ asked(), notes() }, { {}, { 'agent-review: batch 1 sent: C1' } })
end

T['a file the agent changed while it had unsaved text: Neovim asks; no sends nothing'] = function()
  local top, dir = repo()
  comment(dir, 'a.lua', A, 3)
  open(top)
  edit_unsaved('-- mine')
  H.write(top .. '/a.lua', '-- the agent\n' .. table.concat(A, '\n') .. '\n')
  local later = os.time() + 10
  vim.uv.fs_utime(top .. '/a.lua', later, later)
  answer(1)
  go('panel')
  -- The n answers Neovim's own question.
  child.type_keys('S', 'n')
  eq(notes(), { 'agent-review: a.lua was not saved; nothing was sent' })
  eq({ states(dir), exists(dir .. '/batches') }, { { C1 = { 'draft', nil } }, false })
  eq(H.read(top .. '/a.lua'), '-- the agent\n' .. table.concat(A, '\n') .. '\n')
  go('new')
  eq(child.bo.modified, true)
end

T['a review open in another Neovim: Send is refused, nothing written'] = function()
  local top, dir = repo()
  comment(dir, 'a.lua', A, 2)
  H.write(dir .. '/nvim.lock', vim.json.encode({ version = 1, pid = vim.fn.getpid(), token = 'other' }))
  open(top)
  notes()
  go('panel')
  child.type_keys('S')
  eq(notes(), { ('agent-review: this review is open in another Neovim (process %d); nothing was sent'):format(vim.fn.getpid()) })
  eq({ states(dir), exists(dir .. '/batches') }, { { C1 = { 'draft', nil } }, false })
end

T[':AgentReview send typed in the comment window is refused, and the text stays'] = function()
  local top, dir = repo()
  open(top)
  go('new')
  child.api.nvim_win_set_cursor(0, { 2, 0 })
  child.type_keys(',c', 'Unsaved text', '<Esc>')
  child.cmd('AgentReview send')
  eq(notes(), { 'agent-review: save or close the comment window first' })
  eq(child.api.nvim_buf_get_lines(0, 0, -1, false), { 'Unsaved text' })
  eq(exists(dir .. '/comments.json'), false)
end

-- Writes batch 1 of the drafts of the session in `dir` and marks them, with
-- no event: a Send cut short after its marks.
local function cut_after_marks(dir)
  local list = assert(store.load(dir)).comments
  assert(batch.write(dir, 1, list, assert(require('agent_review.session').load(dir))))
  assert(store.mark_sent(dir, vim.tbl_map(function(c) return c.id end, list), 1))
end

T['opening a review whose Send was cut short after its marks appends the event, and says so'] = function()
  local top, dir = repo()
  comment(dir, 'a.lua', A, 2)
  cut_after_marks(dir)
  open(top)
  eq(notes(), { 'agent-review: batch 1 had not reached the agent; it is sent now' })
  eq(log(dir), { 'batch 1' })
end

T['opening a review whose marks have no batch files puts them back to draft, and says so'] = function()
  local top, dir = repo()
  comment(dir, 'a.lua', A, 2)
  comment(dir, 'a.lua', A, 3)
  assert(store.mark_sent(dir, { 'C1', 'C2' }, 1))
  open(top)
  eq(notes(), { 'agent-review: C1 C2 were marked sent in a batch that was never handed over; they are drafts again' })
  eq(states(dir), { C1 = { 'draft', nil }, C2 = { 'draft', nil } })
end

T['a Send that fails after its repair says what the repair did, and why it failed'] = function()
  local top, dir = repo()
  comment(dir, 'a.lua', A, 2)
  open(top)
  child.lua([[
    local events = require('agent_review.events')
    local real = events.append
    events.append = function() events.append = real return nil, 'closing failed' end
  ]])
  go('panel')
  child.type_keys('S')
  notes()
  comment(dir, 'a.lua', A, 3)
  child.cmd('AgentReview refresh')
  child.lua([[
    local batch = require('agent_review.batch')
    local real = batch.write
    batch.write = function() batch.write = real return nil, 'disk full' end
  ]])
  go('panel')
  child.type_keys('S')
  eq(notes(), { 'agent-review: batch 1 had not reached the agent; it is sent now', 'agent-review: disk full' })
  eq({ log(dir), states(dir).C2 }, { { 'batch 1' }, { 'draft', nil } })
end

T['opened read-only, a Send cut short is not repaired'] = function()
  local top, dir = repo()
  comment(dir, 'a.lua', A, 2)
  cut_after_marks(dir)
  H.write(dir .. '/nvim.lock', vim.json.encode({ version = 1, pid = vim.fn.getpid(), token = 'other' }))
  open(top)
  eq({ notes(), exists(dir .. '/events.jsonl') }, { {}, false })
end

T['an append that fails: the threads wait, the line says so, and S with nothing new finishes it'] = function()
  local top, dir = repo()
  comment(dir, 'a.lua', A, 2)
  open(top)
  child.lua([[
    local events = require('agent_review.events')
    local real = events.append
    events.append = function() events.append = real return nil, 'closing failed' end
  ]])
  go('panel')
  child.type_keys('S')
  eq(notes(), { 'agent-review: batch 1 is written but may not have reached the agent: closing failed; press Send again' })
  eq({ states(dir), panel()[2], exists(dir .. '/events.jsonl') }, { { C1 = { 'sent', 1 } }, '1 waiting', false })
  child.type_keys('S')
  eq({ notes(), log(dir) }, { { 'agent-review: batch 1 had not reached the agent; it is sent now' }, { 'batch 1' } })
end

T['guard: a review with drafts only opens as before, and nothing is said'] = function()
  local top, dir = repo()
  comment(dir, 'a.lua', A, 2)
  local before = H.read(dir .. '/comments.json')
  open(top)
  eq({ notes(), H.read(dir .. '/comments.json'), exists(dir .. '/events.jsonl') }, { {}, before, false })
end

T['a review taken over a moment before S sends nothing, and turns read-only'] = function()
  local top, dir = repo()
  comment(dir, 'a.lua', A, 2)
  open(top)
  H.write(dir .. '/nvim.lock', vim.json.encode({ version = 1, pid = vim.fn.getpid(), token = 'other' }))
  go('panel')
  child.type_keys('S')
  local why = ('taken over by another Neovim (process %d)'):format(vim.fn.getpid())
  eq(notes(), { 'agent-review: this review is ' .. why .. '; nothing more was sent' })
  eq({ states(dir), exists(dir .. '/batches') }, { { C1 = { 'draft', nil } }, false })
  eq({ child.lua_get('review().read_only'), panel()[3] }, { why, 'Read-only: ' .. why })
end

T['a draft whose lines are lost is sent, and the line says so'] = function()
  local top, dir = repo()
  comment(dir, 'a.lua', { 'gone 1', 'gone 2', 'gone 3' }, 2)
  open(top)
  eq(panel()[2], '1 lost')
  go('panel')
  child.type_keys('S')
  eq(notes(), { 'agent-review: batch 1 sent: C1 (C1 lost its lines; it is sent with the lines it was written on)' })
end


-- Finish opens the final comment window, in insert mode; <C-s> saves it,
-- and so finishes the review.
local function save_final() child.type_keys('<C-s>') end

-- Writes a reply to `id` in the session in `dir`, as `reply` does.
local function reply(dir, id)
  H.write(dir .. '/replies/' .. id .. '.json', vim.json.encode({
    version = 1, comment = id, verdict = 'fixed', body = 'Done.', files = {}, location = vim.NIL,
    at = '2026-11-26T10:00:00Z',
  }))
end

T['F, then q in its window: nothing written'] = function()
  local top, dir = repo()
  open(top)
  go('panel')
  child.type_keys('F', '<Esc>', 'q')
  eq({ asked(), notes(), exists(dir .. '/events.jsonl') }, { {}, {}, false })
  eq(child.lua_get('review().read_only'), vim.NIL)
end

T['F with no drafts: read-only at once, comments refused, and a late reply still shows'] = function()
  local top, dir = repo()
  comment(dir, 'a.lua', A, 2)
  H.send(dir, { 'C1' })
  open(top)
  go('panel')
  child.type_keys('F')
  save_final()
  eq(asked(), {})
  eq(notes(), { 'agent-review: the review is finished; 1 comment still waits for a reply' })
  eq({ log(dir), child.lua_get('review().read_only'), panel()[3] }, { { 'batch 1', 'finish' }, 'finished', 'Read-only: finished' })
  go('new')
  child.type_keys(',c')
  eq(notes(), { 'agent-review: this review is finished; it takes no comments' })
  reply(dir, 'C1')
  child.lua('vim.wait(3000, function() return panel()[2] == "1 replied" end, 50)')
  eq(panel()[2], '1 replied')
end

T['<localleader>f finishes'] = function()
  local top, dir = repo()
  open(top)
  go('new')
  child.type_keys(',f')
  save_final()
  eq({ notes(), log(dir) }, { { 'agent-review: the review is finished' }, { 'finish' } })
end

T[':AgentReview finish finishes; outside a review tab there is none'] = function()
  local top, dir = repo()
  open(top)
  child.cmd('tabnew')
  child.cmd('AgentReview finish')
  eq(notes(), { 'agent-review: no review in this tab' })
  child.cmd('tabprevious')
  child.cmd('AgentReview finish')
  save_final()
  eq({ notes(), log(dir) }, { { 'agent-review: the review is finished' }, { 'finish' } })
end

-- The lines of the one question asked, without the line break it ends in, and
-- whether each is at most 74 cells wide: noice.nvim's box has 76 at 80 columns.
local function question_lines()
  local said = asked()
  local lines = vim.split(said[1] or '', '\n', { trimempty = true })
  local fits = #said == 1
  for _, line in ipairs(lines) do fits = fits and vim.api.nvim_strwidth(line) <= 74 end
  return lines, fits
end

local function ids(n)
  local out = {}
  for i = 1, n do out[i] = 'C' .. i end
  return table.concat(out, ' ')
end

T['Finish with 20 drafts: every line of its question fits the screen'] = function()
  local top, dir = repo()
  for _ = 1, 20 do comment(dir, 'a.lua', A, 2) end
  child.o.columns = 80
  open(top)
  child.cmd('AgentReview finish')
  local lines, fits = question_lines()
  eq({ fits, table.concat(lines, ' ') }, { true, '20 drafts are not sent: ' .. ids(20) .. '.' })
end

T['Finish with 200 drafts: its question is cut to 10 lines, with a mark'] = function()
  local top, dir = repo()
  for _ = 1, 200 do comment(dir, 'a.lua', A, 2) end
  child.o.columns = 80
  open(top)
  child.cmd('AgentReview finish')
  local lines, fits = question_lines()
  local text = table.concat(lines, ' ')
  eq({ fits, #lines, text:sub(1, 30), vim.endswith(text, ' …') }, { true, 10, '200 drafts are not sent: C1 C2', true })
end

-- The widths of the lines `text` is asked in, on a screen of `columns`, with
-- `text` as they give it back.
local function broken(columns, text)
  child.o.columns = columns
  child.lua('require("agent_review.ui.question").confirm(..., "&OK", 1)', { text })
  local said = asked()[1]
  return { vim.tbl_map(vim.api.nvim_strwidth, vim.split(said, '\n', { trimempty = true })), (said:gsub('\n', '')) }
end

local TEN = vim.trim((('x'):rep(72) .. ' '):rep(10))

T['a question of 10 lines is whole, with no mark'] = function()
  child.o.columns = 80
  child.lua('require("agent_review.ui.question").confirm(..., "&OK", 1)', { TEN })
  eq(asked(), { TEN:gsub(' ', '\n') .. '\n' })
end

T['a path wider than the screen is broken with nothing lost'] = function()
  local path = 'lua/' .. ('é'):rep(150) .. '.lua'
  eq(broken(80, path), { { 72, 72, 14 }, path })
  eq(broken(120, path), { { 112, 46 }, path })
  -- Characters two cells wide.
  eq(broken(80, ('漢'):rep(50)), { { 72, 28 }, ('漢'):rep(50) })
  -- Never narrower than 20.
  eq(broken(24, ('x'):rep(30)), { { 20, 10 }, ('x'):rep(30) })
end

-- 'showbreak' and the number column are drawn in the window, not the dialog.
T['a question is broken the same from a narrow window'] = function()
  local half, whole = ('x'):rep(35), ('y'):rep(72)
  child.o.columns = 80
  child.lua([[
    vim.o.showbreak = '>>>> '
    vim.cmd('vsplit')
    vim.wo.number = true
    vim.api.nvim_win_set_width(0, 30)
    require('agent_review.ui.question').confirm(..., '&OK', 1)
  ]], { ('%s %s %s'):format(half, half, whole) })
  eq(asked(), { ('%s %s\n%s\n'):format(half, half, whole) })
end

T['Finish with drafts: Send them sends first'] = function()
  local top, dir = repo()
  comment(dir, 'a.lua', A, 2)
  comment(dir, 'a.lua', A, 3)
  open(top)
  answer(1)
  go('panel')
  child.type_keys('F')
  save_final()
  eq(asked(), { '2 drafts are not sent: C1 C2.\n' })
  eq(notes(), { 'agent-review: batch 1 sent: C1 C2', 'agent-review: the review is finished; 2 comments still wait for a reply' })
  eq(log(dir), { 'batch 1', 'finish' })
end

T['Finish with drafts, Send them, and Cancel at the unsaved-file question: nothing finished'] = function()
  local top, dir = repo()
  comment(dir, 'a.lua', A, 2)
  open(top)
  edit_unsaved('-- new')
  answer(1, 2)
  go('panel')
  child.type_keys('F')
  eq(#asked(), 2)
  eq({ notes(), exists(dir .. '/events.jsonl'), states(dir) }, { {}, false, { C1 = { 'draft', nil } } })
  eq(exists(dir .. '/batches'), false)
end

T['Finish with drafts: Drop them removes them, and the review is finished'] = function()
  local top, dir = repo()
  comment(dir, 'a.lua', A, 2)
  open(top)
  answer(2)
  go('panel')
  child.type_keys('F')
  save_final()
  eq({ asked(), defaults() }, { { '1 draft is not sent: C1.\n' }, { 3 } })
  eq(notes(), { 'agent-review: the review is finished' })
  eq({ assert(store.load(dir)).comments, log(dir) }, { {}, { 'finish' } })
  eq({ panel()[2], child.lua('return bars()') }, { '', {} })
end

T['Finish in a review open in another Neovim is refused'] = function()
  local top, dir = repo()
  H.write(dir .. '/nvim.lock', vim.json.encode({ version = 1, pid = vim.fn.getpid(), token = 'other' }))
  open(top)
  notes()
  go('panel')
  child.type_keys('F')
  eq(heard(), {
    { ('agent-review: this review is open in another Neovim (process %d); it was not finished'):format(vim.fn.getpid()), ERROR },
  })
  eq({ asked(), exists(dir .. '/events.jsonl') }, { {}, false })
end

T[':AgentReview finish typed in the comment window is refused'] = function()
  local top, dir = repo()
  open(top)
  go('new')
  child.type_keys(',c', 'Unsaved text', '<Esc>')
  child.cmd('AgentReview finish')
  eq(notes(), { 'agent-review: save or close the comment window first' })
  eq({ asked(), exists(dir .. '/events.jsonl') }, { {}, false })
  eq(child.api.nvim_buf_get_lines(0, 0, -1, false), { 'Unsaved text' })
end


T['Finish with drafts, Cancel at the drafts question'] = MiniTest.new_set({ parametrize = { { 3 }, { 'interrupt' } } })
T['Finish with drafts, Cancel at the drafts question']['or Ctrl-C: nothing written, nothing said'] = function(choice)
  local top, dir = repo()
  comment(dir, 'a.lua', A, 2)
  open(top)
  answer(choice)
  go('panel')
  child.type_keys('F')
  eq(asked(), { '1 draft is not sent: C1.\n' })
  eq({ notes(), exists(dir .. '/events.jsonl'), states(dir) }, { {}, false, { C1 = { 'draft', nil } } })
  eq(child.lua_get('require("agent_review.ui.comments").current()'), vim.NIL)
  -- And Finish asks again.
  child.type_keys('F')
  eq(asked(), { '1 draft is not sent: C1.\n' })
end

-- The final comment window, when it is open: whether it is that window,
-- the mode, and where it is drawn.
local function final_window()
  return child.lua([[
    local c = require('agent_review.ui.comments').current()
    if not (c and c.final and vim.api.nvim_win_is_valid(c.win)) then return nil end
    local cfg = vim.api.nvim_win_get_config(c.win)
    return {
      current = vim.api.nvim_get_current_win() == c.win, mode = vim.api.nvim_get_mode().mode,
      relative = cfg.relative, width = cfg.width, col = cfg.col, row = cfg.row, height = cfg.height,
      title = cfg.title[1][1], footer = cfg.footer[1][1],
    }
  ]])
end

T['the final comment window'] = MiniTest.new_set()

T['the final comment window']['opens at once on <localleader>fd, in insert mode, and writes nothing'] = function()
  local top, dir = repo()
  open(top)
  go('new')
  child.type_keys(',fd')
  local columns = child.o.columns
  local width = math.min(math.max(40, math.floor(columns * 2 / 3)), 100)
  eq(final_window(), {
    current = true, mode = 'i', relative = 'editor', width = width, col = math.floor((columns - width) / 2),
    row = math.floor((child.o.lines - 3) / 2) - 1, height = 3,
    title = ' Finish the review · final comment, optional ', footer = ' :w finish · q cancel ',
  })
  -- It grows with its text.
  child.type_keys('1<CR>2<CR>3<CR>4<CR>5')
  eq(final_window().height, 5)
  eq({ asked(), notes(), exists(dir .. '/events.jsonl') }, { {}, {}, false })
end

T['the final comment window'][':w with two lines finishes with them'] = function()
  local top, dir = repo()
  open(top)
  go('new')
  child.type_keys(',f', 'Looks good.', '<CR>', 'Commit it.', '<CR>', '<CR>', '<Esc>', ':w<CR>')
  eq(notes(), { 'agent-review: the review is finished; your final comment was sent' })
  -- Blank lines at the end are not part of it.
  eq(H.read(dir .. '/final.md'):find('\n> Looks good.\n> Commit it.\n\n</final-', 1, true) ~= nil, true)
  eq({ log(dir), assert(require('agent_review.events').read(dir))[1].final }, { { 'finish' }, true })
  eq(final_window(), vim.NIL)
end

T['the final comment window']['<C-s> in insert mode finishes as :w does'] = function()
  local top, dir = repo()
  open(top)
  go('new')
  child.type_keys(',f', 'Done.', '<C-s>')
  eq(notes(), { 'agent-review: the review is finished; your final comment was sent' })
  eq({ exists(dir .. '/final.md'), log(dir), final_window() }, { true, { 'finish' }, vim.NIL })
end

T['the final comment window'][':w with nothing but blanks finishes with no final comment'] = function()
  local top, dir = repo()
  open(top)
  go('new')
  child.type_keys(',f', '   ', '<CR>', '<Esc>', ':w<CR>')
  eq(notes(), { 'agent-review: the review is finished' })
  local line = assert(require('agent_review.events').read(dir))[1]
  eq({ exists(dir .. '/final.md'), line.type, line.final, final_window() }, { false, 'finish', nil, vim.NIL })
end

T['the final comment window']['q, then Yes, closes it and finishes nothing'] = function()
  local top, dir = repo()
  open(top)
  go('new')
  answer(1)
  child.type_keys(',f', 'Not yet.', '<Esc>', 'q')
  eq({ asked(), notes(), exists(dir .. '/events.jsonl'), final_window() },
    { { 'Throw away this comment?\n' }, {}, false, vim.NIL })
  eq(child.lua_get('review().read_only'), vim.NIL)
end

T['the final comment window']['leaving it with <C-w>w finishes nothing and keeps the text'] = function()
  local top, dir = repo()
  open(top)
  go('new')
  child.type_keys(',f', 'Half a thought', '<Esc>', '<C-w>w')
  eq(notes(), { 'agent-review: nothing was finished; the final comment is in the unnamed register' })
  eq({ child.fn.getreg('"'), exists(dir .. '/events.jsonl'), final_window() }, { 'Half a thought', false, vim.NIL })
end

T['the final comment window']['with ask_on_discard off, q asks nothing, finishes nothing and keeps the text'] = function()
  local top, dir = repo()
  open(top)
  go('new')
  child.type_keys(',f', 'Not yet.', '<Esc>')
  child.lua('require("agent-review").setup({ ask_on_discard = false })')
  notes()
  child.type_keys('q')
  child.lua('vim.wait(20)')
  eq({ asked(), notes() }, { {}, { 'agent-review: nothing was finished; the final comment is in the unnamed register' } })
  eq({ child.fn.getreg('"'), exists(dir .. '/events.jsonl'), final_window() }, { 'Not yet.', false, vim.NIL })
  eq(child.lua_get('review().read_only'), vim.NIL)
end

T['the final comment window']['ZZ writes nothing there: it leaves, and finishes nothing'] = function()
  local top, dir = repo()
  open(top)
  go('new')
  child.type_keys(',f', 'Half a thought', '<Esc>', 'ZZ')
  eq(notes(), { 'agent-review: nothing was finished; the final comment is in the unnamed register' })
  eq({ child.fn.getreg('"'), exists(dir .. '/events.jsonl'), final_window() }, { 'Half a thought', false, vim.NIL })
end

T['the final comment window']['drafts left, Send them: the batch goes before the window opens'] = function()
  local top, dir = repo()
  comment(dir, 'a.lua', A, 2)
  open(top)
  answer(1)
  go('panel')
  child.type_keys('F')
  eq({ log(dir), final_window() ~= vim.NIL }, { { 'batch 1' }, true })
  child.type_keys('Done.', '<C-s>')
  eq(log(dir), { 'batch 1', 'finish' })
  eq(assert(require('agent_review.events').read(dir))[2].final, true)
end

T['the final comment window']['drafts left, Drop them, then q: the drafts stay'] = function()
  local top, dir = repo()
  comment(dir, 'a.lua', A, 2)
  open(top)
  answer(2)
  go('panel')
  child.type_keys('F')
  eq({ asked(), final_window() ~= vim.NIL }, { { '1 draft is not sent: C1.\n' }, true })
  child.type_keys('<Esc>', 'q')
  eq({ states(dir), exists(dir .. '/events.jsonl'), final_window() }, { { C1 = { 'draft', nil } }, false, vim.NIL })
end

T['the final comment window']['taken over while it is open: the save is refused, and it stays'] = function()
  local top, dir = repo()
  open(top)
  go('new')
  child.type_keys(',f', 'Done.')
  H.write(dir .. '/nvim.lock', vim.json.encode({ version = 1, pid = vim.fn.getpid(), token = 'other' }))
  child.type_keys('<C-s>')
  local why = ('taken over by another Neovim (process %d)'):format(vim.fn.getpid())
  eq(heard(), { { 'agent-review: this review is ' .. why .. '; it was not finished', ERROR } })
  eq({ exists(dir .. '/events.jsonl'), final_window() ~= vim.NIL }, { false, true })
  eq(child.api.nvim_buf_get_lines(0, 0, -1, false), { 'Done.' })
end

T['the final comment window'][':wq finishes, and leaves the review\'s windows as they were'] = function()
  local top, dir = repo()
  open(top)
  go('new')
  child.type_keys(',f', 'Done.', '<Esc>', ':wq<CR>')
  eq({ log(dir), final_window() }, { { 'finish' }, vim.NIL })
  eq(#child.lua('return vim.tbl_values(wins())'), 3)
end

T['the final comment window']['a change in normal mode, then ZZ: nothing finished'] = function()
  local top, dir = repo()
  open(top)
  go('new')
  child.type_keys(',f', 'Done.', '<Esc>', 'yy', 'p', 'ZZ')
  eq({ exists(dir .. '/events.jsonl'), final_window(), child.fn.getreg('"') }, { false, vim.NIL, 'Done.\nDone.' })
end

T['the final comment window']['left with text, then Finish again: it opens empty'] = function()
  local top, dir = repo()
  open(top)
  go('new')
  child.type_keys(',f', 'Half a thought', '<Esc>', '<C-w>w')
  go('new')
  child.type_keys(',fd')
  eq({ final_window() ~= vim.NIL, child.api.nvim_buf_get_lines(0, 0, -1, false) }, { true, { '' } })
  eq(exists(dir .. '/events.jsonl'), false)
end

T['the final comment window']['after a refused save, leaving it still closes it and keeps the text'] = function()
  local top, dir = repo()
  open(top)
  go('new')
  child.type_keys(',f', 'Done.')
  H.write(dir .. '/nvim.lock', vim.json.encode({ version = 1, pid = vim.fn.getpid(), token = 'other' }))
  child.type_keys('<C-s>', '<Esc>', '<C-w>w')
  eq({ final_window(), child.fn.getreg('"'), exists(dir .. '/events.jsonl') }, { vim.NIL, 'Done.', false })
end

T['the final comment window']['a save that throws: leaving it still closes it'] = function()
  local top, dir = repo()
  open(top)
  child.lua('require("agent_review.send").finish = function() error("boom") end')
  go('new')
  child.type_keys(',f', 'Done.', '<Esc>')
  pcall(child.cmd, 'w')
  child.type_keys('<C-w>w')
  eq({ final_window(), child.fn.getreg('"'), exists(dir .. '/events.jsonl') }, { vim.NIL, 'Done.', false })
end

T['the final comment window']['in a wide Neovim it is 100 columns wide'] = function()
  local top = repo()
  open(top)
  child.o.columns = 200
  go('new')
  child.type_keys(',fd')
  local win = final_window()
  eq({ win.width, win.col }, { 100, 50 })
end

T['the final comment window']['a review replaced while it is open: the save is refused'] = function()
  local top, dir = repo()
  open(top)
  go('new')
  child.type_keys(',f', 'Done.')
  H.write(dir .. '/closed', '{}')
  child.lua('require("agent_review.ui.layout").check()')
  notes()
  child.type_keys('<C-s>')
  eq(heard(), { { 'agent-review: this review is replaced by a newer review; it was not finished', ERROR } })
  eq({ exists(dir .. '/events.jsonl'), final_window() ~= vim.NIL }, { false, true })
end

T['the final comment window']['Neovim quitting with it open saves nothing in it'] = function()
  local top, dir = repo()
  open(top)
  go('new')
  child.type_keys(',f', 'Done.')
  -- What VimLeavePre runs first; a line comment window is saved there.
  child.lua('require("agent_review.ui.comments").leave()')
  eq({ notes(), exists(dir .. '/events.jsonl'), final_window() ~= vim.NIL }, { {}, false, true })
end

T['the final comment window'][':AgentReview send and finish typed in it are refused'] = function()
  local top, dir = repo()
  comment(dir, 'a.lua', A, 2)
  open(top)
  answer(2)
  go('panel')
  child.type_keys('F', '<Esc>')
  child.cmd('AgentReview send')
  child.cmd('AgentReview finish')
  eq(notes(), { 'agent-review: save or close the comment window first', 'agent-review: save or close the comment window first' })
  eq({ asked(), exists(dir .. '/batches'), final_window() ~= vim.NIL }, { { '1 draft is not sent: C1.\n' }, false, true })
end

T['the line after Finish counts only the comments without a reply'] = function()
  local top, dir = repo()
  comment(dir, 'a.lua', A, 2)
  comment(dir, 'a.lua', A, 3)
  H.send(dir, { 'C1', 'C2' })
  reply(dir, 'C1')
  open(top)
  go('panel')
  child.type_keys('F')
  save_final()
  eq(notes(), { 'agent-review: the review is finished; 1 comment still waits for a reply' })
end

T['a review taken over a moment before F finishes nothing, and turns read-only'] = function()
  local top, dir = repo()
  open(top)
  H.write(dir .. '/nvim.lock', vim.json.encode({ version = 1, pid = vim.fn.getpid(), token = 'other' }))
  go('panel')
  child.type_keys('F')
  local why = ('taken over by another Neovim (process %d)'):format(vim.fn.getpid())
  eq(heard(), { { 'agent-review: this review is ' .. why .. '; it was not finished', ERROR } })
  eq({ exists(dir .. '/events.jsonl'), child.lua_get('review().read_only') }, { false, why })
  eq(child.lua_get('require("agent_review.ui.comments").current()'), vim.NIL)
end

T['Finish finishes a Send that an append cut short, and says so'] = function()
  local top, dir = repo()
  comment(dir, 'a.lua', A, 2)
  open(top)
  child.lua([[
    local events = require('agent_review.events')
    local real = events.append
    events.append = function() events.append = real return nil, 'closing failed' end
  ]])
  go('panel')
  child.type_keys('S')
  notes()
  child.type_keys('F')
  save_final()
  eq(notes(), {
    'agent-review: batch 1 had not reached the agent; it is sent now',
    'agent-review: the review is finished; 1 comment still waits for a reply',
  })
  eq(log(dir), { 'batch 1', 'finish' })
end

T['Finish shows what its repair did before it asks about drafts'] = function()
  local top, dir = repo()
  comment(dir, 'a.lua', A, 2)
  open(top)
  assert(store.mark_sent(dir, { 'C1' }, 1))
  child.lua('require("agent_review.ui.layout").refresh(review())')
  eq({ child.lua_get('review().threads[1].comments[1].state'), panel()[2] }, { 'sent', '1 waiting' })
  answer(3)
  go('panel')
  child.type_keys('F')
  eq({ child.lua_get('review().threads[1].comments[1].state'), panel()[2] }, { 'draft', '1 draft' })
end

T['a comment whose reply cannot be read does not wait, after Finish'] = function()
  local top, dir = repo()
  comment(dir, 'a.lua', A, 2)
  H.send(dir, { 'C1' })
  H.write(dir .. '/replies/C1.json', 'not json')
  open(top)
  eq(child.lua_get('review().unread.C1 ~= nil'), true)
  notes()
  go('panel')
  child.type_keys('F')
  save_final()
  -- The threads read again after the finish say again that it cannot be read.
  local said = notes()
  eq(said[#said], 'agent-review: the review is finished')
end

T['a finish that fails after dropping a draft shows the drafts that are left'] = function()
  local top, dir = repo()
  comment(dir, 'a.lua', A, 2)
  comment(dir, 'a.lua', A, 3)
  open(top)
  child.lua([[
    local store = require('agent_review.store')
    local real, n = store.remove, 0
    store.remove = function(...)
      n = n + 1
      if n == 2 then return nil, 'no space' end
      return real(...)
    end
  ]])
  answer(2)
  go('panel')
  child.type_keys('F')
  save_final()
  eq(notes(), { 'agent-review: no space' })
  eq({ child.lua_get('#review().threads'), panel()[2] }, { 1, '1 draft' })
  eq(exists(dir .. '/events.jsonl'), false)
end

T['a repair that fails stops Finish, said once'] = function()
  local top, dir = repo()
  comment(dir, 'a.lua', A, 2)
  open(top)
  H.write(dir .. '/events.jsonl', 'not json\n')
  go('panel')
  child.type_keys('F')
  eq(asked(), {})
  eq(notes(), { ('agent-review: %s/events.jsonl is damaged: line 1 is not an event'):format(dir) })
  eq(H.read(dir .. '/events.jsonl'), 'not json\n')
end

T['comments.json unreadable when Finish asks about drafts: said, nothing finished'] = function()
  local top, dir = repo()
  comment(dir, 'a.lua', A, 2)
  open(top)
  -- Only Finish's own read fails, the one before the drafts question: the
  -- repair, in send.lua, reads it first.
  child.lua([[
    local store = require('agent_review.store')
    local real = store.load
    store.load = function(...)
      if debug.getinfo(2, 'S').source:find('ui/layout%.lua$') then return nil, 'comments.json is damaged' end
      return real(...)
    end
  ]])
  go('panel')
  child.type_keys('F')
  eq(asked(), {})
  eq(notes(), { 'agent-review: comments.json is damaged' })
  eq(exists(dir .. '/events.jsonl'), false)
end

T['Finish repairs a cut-short Send, then its own finish line fails: both are said'] = function()
  local top, dir = repo()
  comment(dir, 'a.lua', A, 2)
  open(top)
  child.lua([[
    local events = require('agent_review.events')
    local real = events.append
    events.append = function() events.append = real return nil, 'closing failed' end
  ]])
  go('panel')
  child.type_keys('S')
  notes()
  -- The repair's batch line is written; the finish line after it fails.
  child.lua([[
    local events = require('agent_review.events')
    local real, n = events.append, 0
    events.append = function(...)
      n = n + 1
      if n == 2 then return nil, 'disk full' end
      return real(...)
    end
  ]])
  child.type_keys('F')
  save_final()
  eq(notes(), {
    'agent-review: batch 1 had not reached the agent; it is sent now',
    'agent-review: disk full',
  })
  eq(log(dir), { 'batch 1' })
end

T['Finish repairs first, so the drafts question names the comments a repair put back'] = function()
  local top, dir = repo()
  comment(dir, 'a.lua', A, 2)
  open(top)
  -- Marked after the review opened, with no batch files: only by hand.
  assert(store.mark_sent(dir, { 'C1' }, 1))
  answer(3)
  go('panel')
  child.type_keys('F')
  eq(asked(), { '1 draft is not sent: C1.\n' })
  eq(notes(), { 'agent-review: C1 was marked sent in a batch that was never handed over; it is a draft again' })
  eq(exists(dir .. '/events.jsonl'), false)
end

T['the final comment window']['q, then Ctrl-C at the question: it stays, with its text'] = function()
  local top, dir = repo()
  open(top)
  go('new')
  answer('interrupt')
  child.type_keys(',f', 'Not yet.', '<Esc>', 'q')
  eq({ asked(), notes(), exists(dir .. '/events.jsonl'), final_window() ~= vim.NIL },
    { { 'Throw away this comment?\n' }, {}, false, true })
  eq(child.api.nvim_buf_get_lines(0, 0, -1, false), { 'Not yet.' })
end

-- Finishes the review in `dir` as another Neovim would, after `open!`: its
-- lock and the finish line.
local function finish_elsewhere(dir)
  H.write(dir .. '/nvim.lock', vim.json.encode({ version = 1, pid = vim.fn.getpid(), token = 'other' }))
  assert(events.append(dir, { type = 'finish' }))
end

T['Finish again on a finished review'] = MiniTest.new_set({
  parametrize = {
    { 'panel', 'F' }, { 'new', ',fd' }, { 'new', ',fc' }, { 'new', ',ff' }, { 'new', ':AgentReview finish<CR>' },
  },
})

T['Finish again on a finished review']['says it is already finished, as news, and does nothing'] = function(win, keys)
  local top, dir = repo()
  open(top)
  go('panel')
  child.type_keys('F')
  save_final()
  eq(notes(), { 'agent-review: the review is finished' })
  go(win)
  child.type_keys(keys)
  -- Nothing typed is left over: a key that ran as two would leave Neovim
  -- waiting for a motion or a character. Answered even while it waits.
  eq(child.api.nvim_get_mode(), { mode = 'n', blocking = false })
  eq(heard(), { { 'agent-review: this review is already finished', INFO } })
  eq({ asked(), final_window(), log(dir) }, { {}, vim.NIL, { 'finish' } })
end

T['Finish on a review another Neovim finished before this one looked: already finished'] = function()
  local top, dir = repo()
  open(top)
  notes()
  finish_elsewhere(dir)
  -- Not looked at yet: F finds it finished in its own check.
  eq(child.lua_get('review().read_only'), vim.NIL)
  go('panel')
  child.type_keys('F')
  eq(heard(), { { 'agent-review: this review is already finished', INFO } })
  eq({ asked(), final_window(), log(dir) }, { {}, vim.NIL, { 'finish' } })
end

-- Waits for a message: a command waits half a second for comments.json in a
-- plain vim.wait, answering requests meanwhile.
local function told() vim.wait(3000, function() return #child.lua_get('_G.notes') > 0 end, 20) end

local BACK = 'agent-review: wrote comments.json back, it was missing'

T['comments.json gone: Send writes it again and sends the drafts'] = function()
  local top, dir = repo()
  comment(dir, 'a.lua', A, 2)
  comment(dir, 'a.lua', A, 3)
  open(top)
  notes()
  os.remove(dir .. '/comments.json')
  go('panel')
  child.type_keys('S')
  told()
  eq(notes(), { BACK, 'agent-review: batch 1 sent: C1 C2' })
  eq({ states(dir), log(dir) }, { { C1 = { 'sent', 1 }, C2 = { 'sent', 1 } }, { 'batch 1' } })
end

T['comments.json gone: Finish writes it again and asks about the drafts'] = function()
  local top, dir = repo()
  comment(dir, 'a.lua', A, 2)
  open(top)
  notes()
  os.remove(dir .. '/comments.json')
  go('panel')
  child.type_keys('F')
  told()
  eq({ notes(), #asked(), states(dir), log(dir) }, { { BACK }, 1, { C1 = { 'draft' } }, {} })
end

T['comments.json gone after a Send: a new comment gets the next id'] = function()
  local top, dir = repo()
  comment(dir, 'a.lua', A, 2)
  comment(dir, 'a.lua', A, 3)
  open(top)
  child.type_keys(',s')
  notes()
  local before = H.read(dir .. '/comments.json')
  os.remove(dir .. '/comments.json')
  go('new')
  child.type_keys('gg', ',c', 'New', '<C-s>')
  told()
  eq(notes(), { BACK })
  eq(states(dir), { C1 = { 'sent', 1 }, C2 = { 'sent', 1 }, C3 = { 'draft' } })
  eq(before:find('"next_id":3', 1, true) ~= nil, true)
end

T['comments.json gone, and the lock with another Neovim: nothing is written again'] = function()
  local top, dir = repo()
  comment(dir, 'a.lua', A, 2)
  open(top)
  notes()
  H.write(dir .. '/nvim.lock', vim.json.encode({ version = 1, pid = vim.fn.getpid(), token = 'other' }))
  os.remove(dir .. '/comments.json')
  go('panel')
  child.type_keys('S')
  told()
  local said = notes()
  eq({ exists(dir .. '/comments.json'), #said, said[1]:find('taken over by another Neovim', 1, true) ~= nil,
    said[1]:find('; nothing was sent', 1, true) ~= nil }, { false, 1, true, true })
end

T['comments.json gone after another Neovim had the review: what this one read before is not written'] = function()
  local top, dir = repo()
  comment(dir, 'a.lua', A, 2)
  open(top)
  -- Another Neovim takes it over, sends C1 and C2, and leaves.
  H.write(dir .. '/nvim.lock', vim.json.encode({ version = 1, pid = vim.fn.getpid(), token = 'other' }))
  go('panel')
  child.type_keys('S')
  comment(dir, 'a.lua', A, 3)
  assert(require('agent_review.send').send(dir, assert(require('agent_review.session').load(dir))))
  H.write(dir .. '/nvim.lock', vim.json.encode({ version = 1, pid = vim.fn.getpid(), token = 'other', released = true }))
  os.remove(dir .. '/comments.json')
  child.cmd('AgentReview open')
  eq(child.lua_get('review().read_only'), vim.NIL)
  -- Reopening said that the file is missing.
  notes()
  go('panel')
  child.type_keys('S')
  told()
  eq({ exists(dir .. '/comments.json'), log(dir) }, { false, { 'batch 1' } })
end

T['comments.json gone while the final comment window is open: the save writes it back and finishes'] = function()
  local top, dir = repo()
  comment(dir, 'a.lua', A, 2)
  open(top)
  go('panel')
  child.type_keys('S', 'F')
  notes()
  os.remove(dir .. '/comments.json')
  child.type_keys('commit', '<Esc>', ':w<CR>')
  told()
  local said = notes()
  eq({ said[1], (said[2] or ''):find('the review is finished', 1, true) ~= nil }, { BACK, true })
  eq({ states(dir), log(dir) }, { { C1 = { 'sent', 1 } }, { 'batch 1', 'finish' } })
end

T['comments.json gone, then the review is left: it is written back first'] = MiniTest.new_set({
  parametrize = { { 'AgentReview close' }, { 'qa!' } },
})
T['comments.json gone, then the review is left: it is written back first']['by'] = function(command)
  local top, dir = repo()
  comment(dir, 'a.lua', A, 2)
  child.lua('require("agent-review").setup({ ask_on_close = false })')
  open(top)
  os.remove(dir .. '/comments.json')
  pcall(child.cmd, command)
  vim.wait(3000, function() return exists(dir .. '/comments.json') end, 20)
  eq({ exists(dir .. '/comments.json'), exists(dir .. '/comments.json') and states(dir) or 'none' }, { true, { C1 = { 'draft' } } })
end

T['the folder of the review gone: Send says so, and the draft is in the unnamed register'] = function()
  local top, dir = repo()
  comment(dir, 'a.lua', A, 2)
  open(top)
  notes()
  vim.fn.delete(top .. '/.agent-review', 'rf')
  go('panel')
  child.type_keys('S')
  told()
  eq(notes(), { 'agent-review: folder gone; ""p pastes 1 draft' })
  eq(child.fn.getreg('"'), 'a.lua:2\nWhy?\n')
end

T['the folder of the review gone, then the tab is closed: the drafts are in the unnamed register'] = function()
  local top, dir = repo()
  comment(dir, 'a.lua', A, 2)
  comment(dir, 'a.lua', A, 3, 4, 'Two\nlines')
  child.lua('require("agent-review").setup({ ask_on_close = false })')
  open(top)
  vim.fn.delete(top .. '/.agent-review', 'rf')
  notes()
  child.cmd('AgentReview close')
  told()
  eq(vim.list_contains(notes(), 'agent-review: folder gone; ""p pastes 2 drafts'), true)
  eq(child.fn.getreg('"'), 'a.lua:2\nWhy?\n\na.lua:3\nTwo\nlines\n')
end

T['Finish with the folder of the review gone says that comments.json is missing, as an error'] = function()
  local top, dir = repo()
  comment(dir, 'a.lua', A, 2)
  open(top)
  notes()
  vim.fn.delete(dir, 'rf')
  go('panel')
  child.type_keys('F')
  -- Finish waits half a second for the file in a plain vim.wait, answering
  -- requests meanwhile: wait for its message.
  vim.wait(3000, function() return #child.lua_get('_G.notes') > 0 end, 50)
  eq(heard(), { { 'agent-review: ' .. dir .. '/comments.json is missing; it was not finished', ERROR } })
  eq({ asked(), exists(dir .. '/events.jsonl') }, { {}, false })
end

T['the final comment window']['finished by another Neovim while it is open'] = MiniTest.new_set({
  parametrize = {
    { 'a look first, with text', true, 'Done.' },
    { 'no look, with text', false, 'Done.' },
    { 'a look first, empty', true, '' },
  },
})

T['the final comment window']['finished by another Neovim while it is open']['the save says so'] = function(_, looked, text)
  local top, dir = repo()
  open(top)
  go('new')
  child.type_keys(',fd')
  if text ~= '' then child.type_keys(text) end
  notes()
  finish_elsewhere(dir)
  if looked then
    child.lua('require("agent_review.ui.layout").check()')
    eq(heard(), { { 'agent-review: this review is finished', ERROR } })
  else
    -- The save's own check finds it.
    eq(child.lua_get('review().read_only'), vim.NIL)
  end
  child.type_keys('<C-s>')
  if text ~= '' then
    eq(heard(), { { 'agent-review: your final comment was not sent; this review is already finished', WARN } })
  else
    eq(heard(), { { 'agent-review: this review is already finished', INFO } })
  end
  eq({ final_window() ~= vim.NIL, exists(dir .. '/final.md'), log(dir) }, { true, false, { 'finish' } })
  eq(child.api.nvim_buf_get_lines(0, 0, -1, false), { text })
end

-- With ask_on_send off, turned off once the review is open: Send saves the
-- files that hold drafts unasked.
local function send_unasked() child.lua('require("agent-review").setup({ ask_on_send = false })') end

T['ask_on_send off: a draft on an unsaved file is saved unasked, and sent with the lines as saved'] = function()
  local top, dir = repo()
  comment(dir, 'a.lua', A, 3)
  open(top)
  edit_unsaved('-- new')
  send_unasked()
  go('panel')
  child.type_keys('S')
  eq({ asked(), notes() }, { {}, { 'agent-review: batch 1 sent: C1' } })
  eq(H.read(top .. '/a.lua'), '-- new\n' .. table.concat(A, '\n') .. '\n')
  local sent = vim.json.decode(H.read(dir .. '/batches/1.json')).comments[1]
  eq({ sent.line, sent.line_end }, { 4, 4 })
end

T['ask_on_send off: two unsaved files with drafts are both saved unasked'] = function()
  local top, dir = repo()
  comment(dir, 'a.lua', A, 3)
  comment(dir, 'b.lua', B, 1)
  open(top)
  edit_unsaved('-- new')
  show('b.lua')
  edit_unsaved('-- new')
  send_unasked()
  go('panel')
  child.type_keys('S')
  eq({ asked(), notes() }, { {}, { 'agent-review: batch 1 sent: C1 C2' } })
  eq({ H.read(top .. '/a.lua'):sub(1, 7), H.read(top .. '/b.lua'):sub(1, 7) }, { '-- new\n', '-- new\n' })
end

T['ask_on_send off: a file that cannot be written sends nothing'] = function()
  if vim.uv.getuid() == 0 then
    MiniTest.skip('root writes a read-only file')
  end
  local top, dir = repo()
  comment(dir, 'a.lua', A, 3)
  open(top)
  edit_unsaved('-- new')
  vim.uv.fs_chmod(top .. '/a.lua', tonumber('444', 8))
  MiniTest.finally(function() vim.uv.fs_chmod(top .. '/a.lua', tonumber('644', 8)) end)
  send_unasked()
  go('panel')
  child.type_keys('S')
  eq({ asked(), notes() }, { {}, { ('agent-review: E505: "%s/a.lua" is read-only (add ! to override)'):format(top) } })
  eq({ states(dir), exists(dir .. '/batches') }, { { C1 = { 'draft', nil } }, false })
end

T['ask_on_send off: a file the agent changed meanwhile, n at Neovim\'s question, sends nothing'] = function()
  local top, dir = repo()
  comment(dir, 'a.lua', A, 3)
  open(top)
  edit_unsaved('-- mine')
  H.write(top .. '/a.lua', '-- the agent\n' .. table.concat(A, '\n') .. '\n')
  local later = os.time() + 10
  vim.uv.fs_utime(top .. '/a.lua', later, later)
  send_unasked()
  go('panel')
  -- The n answers Neovim's own question; with no question, it is a search,
  -- and fails with E35.
  child.type_keys('S', 'n')
  eq({ asked(), notes() }, { {}, { 'agent-review: a.lua was not saved; nothing was sent' } })
  eq({ states(dir), exists(dir .. '/batches') }, { { C1 = { 'draft', nil } }, false })
  eq(H.read(top .. '/a.lua'), '-- the agent\n' .. table.concat(A, '\n') .. '\n')
end

T['ask_on_send off: Finish, Send them, saves the file unasked and sends before the final comment window'] = function()
  local top, dir = repo()
  comment(dir, 'a.lua', A, 2)
  open(top)
  edit_unsaved('-- new')
  send_unasked()
  answer(1)
  go('panel')
  child.type_keys('F')
  eq({ asked(), notes() }, { { '1 draft is not sent: C1.\n' }, { 'agent-review: batch 1 sent: C1' } })
  eq(H.read(top .. '/a.lua'), '-- new\n' .. table.concat(A, '\n') .. '\n')
  eq(final_window() ~= nil, true)
  save_final()
  eq(log(dir), { 'batch 1', 'finish' })
end

-- Turns the final comment window off, after the review opens; the code
-- before warned of a setting it did not know, which is cleared.
local function no_final()
  child.lua('require("agent-review").setup({ final_comment = false }) _G.notes = {}')
end

T['final_comment off: <localleader>fd finishes at once, with no window and no final comment'] = function()
  local top, dir = repo()
  open(top)
  no_final()
  go('new')
  child.type_keys(',fd')
  eq({ final_window(), notes(), log(dir), exists(dir .. '/final.md') },
    { vim.NIL, { 'agent-review: the review is finished' }, { 'finish' }, false })
end

T['final_comment off: Finish, Send them, sends, then finishes with no window'] = function()
  local top, dir = repo()
  comment(dir, 'a.lua', A, 2)
  comment(dir, 'a.lua', A, 3)
  open(top)
  no_final()
  answer(1)
  go('panel')
  child.type_keys('F')
  eq(asked(), { '2 drafts are not sent: C1 C2.\n' })
  eq({ final_window(), notes(), log(dir) }, { vim.NIL,
    { 'agent-review: batch 1 sent: C1 C2', 'agent-review: the review is finished; 2 comments still wait for a reply' },
    { 'batch 1', 'finish' } })
end

T['final_comment off: Finish, Drop them, drops the draft, then finishes with no window'] = function()
  local top, dir = repo()
  comment(dir, 'a.lua', A, 2)
  open(top)
  no_final()
  answer(2)
  go('panel')
  child.type_keys('F')
  eq(asked(), { '1 draft is not sent: C1.\n' })
  eq({ final_window(), notes(), assert(store.load(dir)).comments, log(dir) },
    { vim.NIL, { 'agent-review: the review is finished' }, {}, { 'finish' } })
end

T['final_comment off: Finish, Cancel at the drafts question, finishes nothing'] = function()
  local top, dir = repo()
  comment(dir, 'a.lua', A, 2)
  open(top)
  child.lua('require("agent-review").setup({ final_comment = false })')
  answer(3)
  go('panel')
  child.type_keys('F')
  eq({ final_window(), exists(dir .. '/events.jsonl'), states(dir) }, { vim.NIL, false, { C1 = { 'draft', nil } } })
end

T['final_comment is read at each Finish'] = function()
  local top, dir = repo()
  open(top)
  go('new')
  child.type_keys(',fd')
  eq(final_window() ~= vim.NIL, true)
  child.type_keys('<Esc>', 'q')
  eq(final_window(), vim.NIL)
  no_final()
  go('new')
  child.type_keys(',fd')
  eq({ final_window(), notes(), log(dir) }, { vim.NIL, { 'agent-review: the review is finished' }, { 'finish' } })
end

T['<localleader>fc and <localleader>ff'] = MiniTest.new_set()

T['<localleader>fc and <localleader>ff']['<localleader>fc finishes at once with the final comment commit'] = MiniTest.new_set({
  parametrize = { { true }, { false } },
})

T['<localleader>fc and <localleader>ff']['<localleader>fc finishes at once with the final comment commit']['final_comment'] = function(on)
  local top, dir = repo()
  open(top)
  child.lua('require("agent-review").setup({ final_comment = ... }) _G.notes = {}', { on })
  go('new')
  child.type_keys(',fc')
  eq({ asked(), final_window(), notes() },
    { {}, vim.NIL, { 'agent-review: the review is finished; your final comment was sent' } })
  eq(H.read(dir .. '/final.md'):find('\n> commit\n\n</final-', 1, true) ~= nil, true)
  eq({ log(dir), assert(events.read(dir))[1].final }, { { 'finish' }, true })
end

T['<localleader>fc and <localleader>ff']['<localleader>ff finishes at once with no final comment'] = function()
  local top, dir = repo()
  open(top)
  go('new')
  child.type_keys(',ff')
  eq({ asked(), final_window(), notes() }, { {}, vim.NIL, { 'agent-review: the review is finished' } })
  local line = assert(events.read(dir))[1]
  eq({ exists(dir .. '/final.md'), log(dir), line.final }, { false, { 'finish' }, nil })
end

T['<localleader>fc and <localleader>ff']['with drafts left finish nothing, and ask nothing'] = MiniTest.new_set({
  parametrize = {
    { ',fc', 2, '2 drafts are not sent: C1 C2' }, { ',ff', 2, '2 drafts are not sent: C1 C2' },
    { ',fc', 1, '1 draft is not sent: C1' },
  },
})

T['<localleader>fc and <localleader>ff']['with drafts left finish nothing, and ask nothing']['with'] = function(keys, n, said)
  local top, dir = repo()
  local want = {}
  for line = 2, n + 1 do
    comment(dir, 'a.lua', A, line)
    want['C' .. (line - 1)] = { 'draft', nil }
  end
  open(top)
  notes()
  go('new')
  child.type_keys(keys)
  eq(child.api.nvim_get_mode(), { mode = 'n', blocking = false })
  eq({ asked(), heard() }, { {}, { { 'agent-review: ' .. said .. '; not finished', ERROR } } })
  eq({ exists(dir .. '/events.jsonl'), exists(dir .. '/final.md'), final_window() }, { false, false, vim.NIL })
  eq(states(dir), want)
end

T['<localleader>fc and <localleader>ff']['after a Send cut short, refuses with the drafts the repair gave back'] = function()
  local top, dir = repo()
  comment(dir, 'a.lua', A, 2)
  comment(dir, 'a.lua', A, 3)
  open(top)
  notes()
  -- Marked after the review opened, with no batch files: only by hand.
  assert(store.mark_sent(dir, { 'C1', 'C2' }, 1))
  go('new')
  child.type_keys(',fc')
  eq({ asked(), heard() }, { {}, {
    { 'agent-review: C1 C2 were marked sent in a batch that was never handed over; they are drafts again', INFO },
    { 'agent-review: 2 drafts are not sent: C1 C2; not finished', ERROR },
  } })
  eq({ exists(dir .. '/events.jsonl'), exists(dir .. '/final.md') }, { false, false })
end

T['<localleader>fc and <localleader>ff']['guard: <localleader>f alone still opens the window, after timeoutlen'] = function()
  local top = repo()
  open(top)
  child.o.timeoutlen = 100
  go('new')
  child.type_keys(',f')
  -- Neovim waits for a longer key; the test's own wait lets the time run out.
  vim.uv.sleep(300)
  eq({ asked(), final_window() ~= vim.NIL }, { {}, true })
end

T['the folder of the review gone, and a look since: Send still saves the draft, and the panel says why'] = function()
  local top, dir = repo()
  comment(dir, 'a.lua', A, 2)
  open(top)
  vim.fn.delete(top .. '/.agent-review', 'rf')
  child.lua('require("agent_review.ui.layout").check()')
  eq(vim.list_contains(panel(), 'Read-only: gone, its folder was deleted'), true)
  notes()
  go('panel')
  child.type_keys('S')
  eq({ notes(), child.fn.getreg('"') }, { { 'agent-review: folder gone; ""p pastes 1 draft' }, 'a.lua:2\nWhy?\n' })
  -- Again: it is there once.
  child.type_keys('S')
  eq(child.fn.getreg('"'), 'a.lua:2\nWhy?\n')
end

T['the folder of the review gone while a comment is typed: its text stays in the register, with the draft'] = function()
  local top, dir = repo()
  comment(dir, 'a.lua', A, 2)
  child.lua('require("agent-review").setup({ ask_on_close = false })')
  open(top)
  go('new')
  child.type_keys('gg', ',c', 'Just typed', '<Esc>')
  vim.fn.delete(top .. '/.agent-review', 'rf')
  child.cmd('AgentReview close')
  vim.wait(3000, function() return child.fn.getreg('"'):find('Why?', 1, true) ~= nil end, 20)
  eq(child.fn.getreg('"'), 'Just typed\n\na.lua:2\nWhy?\n')
end

T['the folder of the review gone, then Neovim quits: the draft is in the register before it does'] = function()
  local top, dir = repo()
  comment(dir, 'a.lua', A, 2)
  child.lua('require("agent-review").setup({ ask_on_close = false })')
  open(top)
  vim.fn.delete(top .. '/.agent-review', 'rf')
  local out = H.tmpdir() .. '/register'
  child.lua([[local out = ... vim.api.nvim_create_autocmd('VimLeavePre', { callback = function()
    vim.fn.writefile(vim.split(vim.fn.getreg('"'), '\n'), out) end })]], { out })
  pcall(child.cmd, 'qa!')
  vim.wait(3000, function() return exists(out) end, 20)
  eq(exists(out) and H.read(out) or 'none', 'a.lua:2\nWhy?\n\n')
end

T['the folder of the review emptied: nothing is written into it, and the draft is in the register'] = function()
  local top, dir = repo()
  comment(dir, 'a.lua', A, 2)
  child.lua('require("agent-review").setup({ ask_on_close = false })')
  open(top)
  for name in vim.fs.dir(dir) do vim.fn.delete(dir .. '/' .. name, 'rf') end
  child.cmd('AgentReview close')
  eq({ exists(dir .. '/comments.json'), child.fn.getreg('"') }, { false, 'a.lua:2\nWhy?\n' })
end

-- The other ways text gets into the register before the drafts do: a comment
-- cancelled and a draft deleted with ask_on_discard off, and a final comment
-- that is left.
T['the folder of the review gone after text was put in the register: the draft is added under it'] = MiniTest.new_set({
  parametrize = {
    { 'cancelled', { 'gg', ',c', 'My text', '<Esc>', 'q' } },
    { 'deleted', { '3G', ',t', 'd' } },
    { 'final', { ',s', ',fd', 'My text', '<Esc>', '<C-w>w' } },
  },
})
T['the folder of the review gone after text was put in the register: the draft is added under it']['by'] = function(how, keys)
  local top, dir = repo()
  if how ~= 'final' then comment(dir, 'a.lua', A, 2) end
  if how == 'deleted' then comment(dir, 'a.lua', A, 3, 3, 'My text') end
  child.lua('require("agent-review").setup({ ask_on_close = false, ask_on_discard = false })')
  if how == 'final' then comment(dir, 'a.lua', A, 1) end
  open(top)
  go('new')
  for _, key in ipairs(keys) do
    child.type_keys(key)
    child.lua('vim.wait(30)')
  end
  eq(child.fn.getreg('"'), 'My text')
  if how == 'final' then
    comment(dir, 'a.lua', A, 2)
    child.cmd('AgentReview refresh')
  end
  vim.fn.delete(top .. '/.agent-review', 'rf')
  child.cmd('AgentReview close')
  eq(child.fn.getreg('"'), 'My text\n\na.lua:2\nWhy?\n')
end

T['the folder of the review gone: only drafts are saved, and with none nothing is'] = function()
  local top, dir = repo()
  comment(dir, 'a.lua', A, 2, 2, 'Sent')
  child.lua('require("agent-review").setup({ ask_on_close = false })')
  open(top)
  go('panel')
  child.type_keys('S')
  child.fn.setreg('"', 'mine')
  notes()
  vim.fn.delete(top .. '/.agent-review', 'rf')
  child.type_keys('S')
  eq({ notes(), child.fn.getreg('"') }, { { 'agent-review: the folder of the review is gone' }, 'mine' })
  child.cmd('AgentReview close')
  eq({ child.fn.getreg('"'), vim.iter(notes()):any(function(note) return note:find('folder', 1, true) ~= nil end) }, { 'mine', false })
end

T['the folder of the review gone, and another Neovim has it: its drafts are not put in the register'] = function()
  local top, dir = repo()
  comment(dir, 'a.lua', A, 2)
  H.write(dir .. '/nvim.lock', vim.json.encode({ version = 1, pid = vim.fn.getpid(), token = 'other' }))
  open(top)
  eq(child.lua_get('review().read_only'), ('open in another Neovim (process %d)'):format(vim.fn.getpid()))
  child.fn.setreg('"', 'mine')
  vim.fn.delete(top .. '/.agent-review', 'rf')
  child.cmd('AgentReview close')
  eq(child.fn.getreg('"'), 'mine')
end

T['the folder of the review emptied, then a comment saved: nothing is written into it'] = function()
  local top, dir = repo()
  comment(dir, 'a.lua', A, 2)
  open(top)
  notes()
  for name in vim.fs.dir(dir) do vim.fn.delete(dir .. '/' .. name, 'rf') end
  go('new')
  child.type_keys('gg', ',c', 'New', '<C-s>')
  told()
  eq({ exists(dir .. '/comments.json'), notes() },
    { false, { 'agent-review: ' .. dir .. '/comments.json is missing; nothing was written' } })
end

T['comments.json gone, and it cannot be written back: Send says that it is missing'] = function()
  local top, dir = repo()
  comment(dir, 'a.lua', A, 2)
  open(top)
  notes()
  child.lua([[require('agent_review.store').restore = function() return nil, 'no space' end]])
  os.remove(dir .. '/comments.json')
  go('panel')
  child.type_keys('S')
  told()
  eq(notes(), { 'agent-review: ' .. dir .. '/comments.json is missing; nothing was sent' })
end

T['comments.json gone, then the tab is closed: it is back before the question is asked'] = function()
  local top, dir = repo()
  comment(dir, 'a.lua', A, 2)
  open(top)
  notes()
  os.remove(dir .. '/comments.json')
  child.lua([[local path, real = ..., vim.fn.confirm
    vim.fn.confirm = function(...) _G.there = vim.uv.fs_stat(path) ~= nil return real(...) end]], { dir .. '/comments.json' })
  answer(2)
  child.cmd('AgentReview close')
  told()
  eq({ child.lua_get('_G.there'), notes()[1] }, { true, BACK })
end

T['a finished review is closed at once, also with comments.json gone'] = function()
  local top, dir = repo()
  comment(dir, 'a.lua', A, 2)
  open(top)
  child.type_keys(',s', ',ff')
  eq(child.lua_get('review().read_only'), 'finished')
  os.remove(dir .. '/comments.json')
  local ms = child.lua([[local t = vim.uv.hrtime() vim.cmd('AgentReview close') return (vim.uv.hrtime() - t) / 1e6]])
  eq({ ms < 400, exists(dir .. '/comments.json') }, { true, false })
end

T['a review in a copy of its repository opens read-only, and says where it was started'] = function()
  local top, dir, id = repo()
  comment(dir, 'a.lua', A, 2)
  local copy = H.tmpdir() .. '/copy'
  eq(vim.system({ 'cp', '-r', top, copy }):wait().code, 0)
  open(copy)
  local from = 'a copy from ' .. vim.fn.fnamemodify(top, ':~')
  eq(child.lua_get('review().read_only'), from)
  notes()
  go('panel')
  child.type_keys('S')
  eq(notes(), { ('agent-review: this review is %s; nothing was sent'):format(from) })
  -- The original is as it was.
  child.cmd('AgentReview close')
  open(top, id)
  eq({ child.lua_get('review().dir'), child.lua_get('review().read_only') }, { dir, vim.NIL })
  answer(2)
  child.cmd('AgentReview close')
  -- With the original's review gone, its folder still there, the copy is
  -- written in once it is opened again, also from its own tab.
  open(copy, id)
  eq(child.lua_get('review().read_only'), from)
  os.remove(dir .. '/session.json')
  child.cmd('AgentReview open ' .. id)
  eq({ child.lua_get('review().dir'), child.lua_get('review().read_only') }, { copy .. '/.agent-review/' .. id, vim.NIL })
end

T['guard: a repository in session.json that is no text, holds no such review or is a link to this one opens as any other'] = MiniTest.new_set({
  parametrize = { { '5' }, { '{}' }, { '""' }, { '"NUL"' }, { 'other' }, { 'link' } },
})
T['guard: a repository in session.json that is no text, holds no such review or is a link to this one opens as any other']['as'] = function(value)
  local top, dir = repo()
  local data = vim.json.decode(H.read(dir .. '/session.json'))
  if value == 'other' then
    data.repo = H.repo()
  elseif value == 'link' then
    data.repo = H.tmpdir() .. '/link'
    vim.uv.fs_symlink(top, data.repo)
  else
    data.repo = vim.json.decode(value)
    -- The system cuts a path at a NUL byte: this one names a folder there is.
    if data.repo == 'NUL' then data.repo = H.tmpdir() .. '\0' end
  end
  H.write(dir .. '/session.json', vim.json.encode(data))
  open(top)
  eq({ child.lua_get('review().read_only'), notes() }, { vim.NIL, {} })
end

T['a copy of a review says that it is finished first, and the path of the original on one line'] = function()
  local top, dir, id = repo()
  local first = H.tmpdir() .. '/x\ny'
  eq(vim.system({ 'cp', '-r', top, first }):wait().code, 0)
  local data = vim.json.decode(H.read(dir .. '/session.json'))
  data.repo = first
  H.write(dir .. '/session.json', vim.json.encode(data))
  open(top, id)
  eq(child.lua_get('review().read_only'), 'a copy from ' .. vim.fn.fnamemodify(first, ':~'):gsub('\n', '^J'))
  child.cmd('AgentReview close')
  finish_elsewhere(dir)
  open(top, id)
  eq(child.lua_get('review().read_only'), 'finished')
end

return T
