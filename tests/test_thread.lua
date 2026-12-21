-- The thread window (lua/agent_review/ui/thread.lua): its lines, and its keys
-- in a review, in a Neovim of its own.
local H = dofile('tests/helpers.lua')
local eq = MiniTest.expect.equality

local anchor = require('agent_review.anchor')
local store = require('agent_review.store')

local child = MiniTest.new_child_neovim()

local T = MiniTest.new_set({
  hooks = {
    pre_case = function()
      child.restart({ '--cmd', 'set runtimepath^=' .. vim.fn.fnameescape(H.root) })
      child.o.columns, child.o.lines = 120, 40
      child.lua([[
        _G.notes = {}
        vim.notify = function(msg, level)
          table.insert(_G.notes, msg)
          _G.level = level
        end
        vim.g.maplocalleader = ','
        -- 'interrupt' throws, as Ctrl-C makes confirm() do.
        _G.asked, _G.answer = {}, 1
        vim.fn.confirm = function(msg)
          table.insert(_G.asked, msg)
          if _G.answer == 'interrupt' then error('Keyboard interrupt', 0) end
          return _G.answer
        end
        function _G.review() return require('agent_review.ui.layout').current() end
        function _G.wins()
          local w = vim.tbl_filter(function(win) return vim.api.nvim_win_get_config(win).relative == '' end,
            vim.api.nvim_tabpage_list_wins(0))
          return { panel = w[1], old = w[2], new = w[3] }
        end
        -- The floating window open: its title and lines, its footer, its
        -- height and the rows its text takes; nil when none is.
        function _G.float()
          for _, win in ipairs(vim.api.nvim_list_wins()) do
            local c = vim.api.nvim_win_get_config(win)
            if c.relative ~= '' then
              return { c.title[1][1], vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(win), 0, -1, false),
                c.footer[1][1], vim.api.nvim_win_get_height(win), vim.api.nvim_win_text_height(win, {}).all }
            end
          end
        end
      ]])
    end,
    post_once = child.stop,
  },
})

local function notes() return child.lua('local n = _G.notes _G.notes = {} return n') end
local function float() return child.lua('return float()') end
local function go(name) child.lua('vim.api.nvim_set_current_win(wins()[...])', { name }) end
local function settle() child.lua('vim.wait(20)') end

local function lines(list, replies, unread)
  return require('agent_review.ui.thread').lines(list, replies or {}, unread or {})
end

local function c(id, fields)
  return vim.tbl_extend('force', { id = id, kind = 'change', body = 'Why?', state = 'draft' }, fields or {})
end

T['the lines of a draft, a sent comment with a reply and its files, and a follow-up'] = function()
  local first = c('C3', { state = 'sent', batch = 1, body = 'Handle a non-zero exit here.' })
  local follow = c('C7', { kind = 'question', in_reply_to = 'C3', body = 'Why not vim.fn.system?' })
  local replies = { C3 = { verdict = 'fixed', body = 'Checks res.code.\nAnd stderr.', files = { 'lua/x/git.lua', 'b.lua' } } }
  local text, owners = lines({ { id = 'C3', first = first, comments = { first, follow } } }, replies)
  eq(text, {
    'C3 change request · sent in batch 1',
    'Handle a non-zero exit here.',
    '',
    '↳ agent · fixed · lua/x/git.lua, b.lua',
    'Checks res.code.',
    'And stderr.',
    '',
    'C7 follow-up · question · draft',
    'Why not vim.fn.system?',
  })
  eq({ owners[1], owners[6], owners[7], owners[8], owners[9] }, { 'C3', 'C3', nil, 'C7', 'C7' })
  eq(lines({ { id = 'C1', first = c('C1'), comments = { c('C1') } } }), { 'C1 change request · draft', 'Why?' })
end

T['the lines of two threads on one line, and of a reply that cannot be read'] = function()
  local one, two = c('C1', { state = 'sent', batch = 2 }), c('C2', { kind = 'question' })
  eq(lines({ { id = 'C1', first = one, comments = { one } }, { id = 'C2', first = two, comments = { two } } }, {}, { C1 = true }), {
    'C1 change request · sent in batch 2', 'Why?', '', '↳ agent · the reply cannot be read',
    '', 'C2 question · draft', 'Why?',
  })
end

T['control characters in a comment and in a reply are written out'] = function()
  local one = c('C1', { state = 'sent', batch = 1, body = 'a\27[31mred' })
  eq(lines({ { id = 'C1', first = one, comments = { one } } }, { C1 = { verdict = 'answered', body = 'b\tc', files = { 'x\1y' } } }), {
    'C1 change request · sent in batch 1', 'a^[[31mred', '', '↳ agent · answered · x^Ay', 'b^Ic',
  })
end

local FILE = 'local a = 1\nlocal b = 2\nlocal c = 3\nlocal d = 4\n'
local NOW = vim.split(FILE .. '-- end\n', '\n', { trimempty = true })

-- A repository with a.lua changed, and a session with a sent comment C1 on
-- line 2 and a draft C2 on line 3; returns its top folder, the session's
-- folder and its id.
local function repo()
  local top = H.repo()
  H.write(top .. '/a.lua', FILE)
  H.commit_all(top)
  H.write(top .. '/a.lua', FILE .. '-- end\n')
  local id = assert(require('agent_review.session').create(top, {
    mode = 'worktree', base_commit = require('agent_review.git').base_commit(top, 'worktree'), files = {},
  }))
  local dir = top .. '/.agent-review/' .. id
  for n, line in ipairs({ 2, 3 }) do
    local at = anchor.capture(NOW, line, line)
    assert(store.add(dir, {
      kind = 'change', body = 'Body ' .. n, side = 'new', path = 'a.lua',
      line = at.line, line_end = at.line_end, anchor = at.anchor, fingerprint = at.fingerprint,
    }))
  end
  H.send(dir, { 'C1' })
  return top, dir, id
end

local function open(top, id)
  child.fn.chdir(top)
  child.cmd('AgentReview open' .. (id and ' ' .. id or ''))
  eq(notes(), {})
end

local function saved(dir)
  return vim.tbl_map(function(x) return { x.id, x.state, x.body, x.in_reply_to, x.line } end, assert(store.load(dir)).comments)
end

-- Opens the thread window on line `line` of the new side.
local function thread_at(line)
  go('new')
  child.api.nvim_win_set_cursor(0, { line, 0 })
  child.type_keys(',t')
end

T['<localleader>t shows the thread on the line, and says when there is none'] = function()
  local top = repo()
  open(top)
  thread_at(2)
  eq(vim.list_slice(float(), 1, 2), { ' C1 · new side · line 2 ', { 'C1 change request · sent in batch 1', 'Body 1' } })
  child.type_keys('q')
  settle()
  thread_at(1)
  eq({ float(), notes() }, { vim.NIL, { 'agent-review: no comment on this line' } })
end

T['the thread window shows the agent\'s reply, read with the review'] = function()
  local top, dir = repo()
  assert(require('agent_review.reply').write(dir, { comment = 'C1', verdict = 'fixed', body = 'Done.', files = { 'a.lua' } }))
  open(top)
  thread_at(2)
  eq(float()[2], { 'C1 change request · sent in batch 1', 'Body 1', '', '↳ agent · fixed · a.lua', 'Done.' })
end

T['a thread window left and the next opened in one go: leaving the second closes it'] = function()
  local top = repo()
  open(top)
  thread_at(2)
  -- A macro: what leaving the first put off runs after the second is open.
  child.lua([[vim.fn.setreg('q', vim.api.nvim_replace_termcodes('<C-w>p,t', true, false, true))]])
  child.type_keys('@q')
  settle()
  eq(float()[1], ' C1 · new side · line 2 ')
  child.type_keys('<C-w>p')
  settle()
  eq(float(), vim.NIL)
end

T['keys set otherwise between two thread windows: the second has only its own'] = function()
  local top = repo()
  open(top)
  thread_at(2)
  child.type_keys('q')
  settle()
  child.lua('require("agent-review").setup({ keys = { thread = { close = "<C-x>" } } })')
  thread_at(2)
  eq({ child.fn.maparg('q', 'n'), child.fn.maparg('<C-x>', 'n') ~= '' }, { '', true })
end

T['with no file shown, <localleader>t says so'] = function()
  local top = H.repo()
  H.write(top .. '/a.lua', FILE)
  H.commit_all(top)
  require('agent_review.session').create(top, {
    mode = 'worktree', base_commit = require('agent_review.git').base_commit(top, 'worktree'), files = {},
  })
  open(top)
  go('new')
  child.type_keys(',t')
  eq({ float(), notes() }, { vim.NIL, { 'agent-review: no file is shown' } })
end

T['r adds a follow-up on the thread\'s place; refused on a draft thread'] = function()
  local top, dir = repo()
  open(top)
  thread_at(2)
  child.type_keys('r')
  eq(float()[1], ' Follow-up to C1 · change request ')
  child.type_keys('And?', '<Esc>', ':w<CR>')
  settle()
  eq(saved(dir)[3], { 'C3', 'draft', 'And?', 'C1', 2 })
  thread_at(3)
  child.type_keys('r')
  eq({ float()[1], notes() }, { ' C2 · new side · line 3 ', { 'agent-review: C2 is a draft; edit it with e' } })
end

T['e on a draft saves the change; on a sent comment it says so and opens nothing'] = function()
  local top, dir = repo()
  open(top)
  thread_at(3)
  child.type_keys('e')
  eq(vim.list_slice(float(), 1, 2), { ' Edit C2 · change request · new side · line 3 ', { 'Body 2' } })
  child.type_keys('<Esc>', 'cc', 'Changed', '<Esc>', '<Tab>', ':w<CR>')
  settle()
  local c2 = assert(store.load(dir)).comments[2]
  eq({ c2.body, c2.kind, c2.line }, { 'Changed', 'question', 3 })
  thread_at(2)
  child.type_keys('e')
  eq({ float()[1], notes() }, { ' C1 · new side · line 2 ', { 'agent-review: C1 was sent; write a follow-up with r' } })
end

T['d removes a draft after yes and keeps it after no; a save of the file then writes the others'] = function()
  local top, dir = repo()
  open(top)
  child.lua('_G.answer = 2')
  thread_at(3)
  child.type_keys('d')
  eq({ child.lua_get('_G.asked'), #saved(dir), float() ~= vim.NIL }, { { 'Delete C2?\n' }, 2, true })
  child.lua('_G.answer = 1')
  child.type_keys('d')
  settle()
  eq({ #saved(dir), float() }, { 1, vim.NIL })
  -- The other thread moves with a line added above, and is written on save.
  go('new')
  child.api.nvim_buf_set_lines(0, 0, 0, false, { '-- one' })
  child.cmd('write')
  eq(saved(dir), { { 'C1', 'sent', 'Body 1', nil, 3 } })
end

-- Adds a draft on line `line` with `body`.
local function draft(dir, line, body)
  local at = anchor.capture(NOW, line, line)
  return assert(store.add(dir, {
    kind = 'change', body = body, side = 'new', path = 'a.lua',
    line = at.line, line_end = at.line_end, anchor = at.anchor, fingerprint = at.fingerprint,
  }))
end

T['the window is as high as its text takes, wrapped'] = function()
  local top, dir = repo()
  draft(dir, 4, ('word '):rep(80))
  open(top)
  thread_at(4)
  local f = float()
  eq({ f[4] > 2, f[4] == math.min(f[5], 12) }, { true, true })
end

T['d with another thread on the line: the window shows it, with its title'] = function()
  local top, dir = repo()
  draft(dir, 3, 'Other')
  open(top)
  thread_at(3)
  eq(float()[1], ' C2, C3 · new side · line 3 ')
  child.fn.search('^C3 ')
  child.type_keys('d')
  settle()
  eq({ float()[1], float()[2] }, { ' C2 · new side · line 3 ', { 'C2 change request · draft', 'Body 2' } })
end

T['a reply that names no files is shown'] = function()
  local top, dir = repo()
  H.write(dir .. '/replies/C1.json', vim.json.encode({ version = 1, comment = 'C1', verdict = 'fixed', body = 'Done.' }))
  open(top)
  thread_at(2)
  eq(float()[2], { 'C1 change request · sent in batch 1', 'Body 1', '', '↳ agent · fixed', 'Done.' })
end

T['e goes on after the draft\'s text, and saves even when its lines went away'] = function()
  local top, dir = repo()
  open(top)
  thread_at(3)
  child.type_keys('e', ' more', '<Esc>')
  -- The file read again without the thread's lines.
  H.write(top .. '/a.lua', 'other\n')
  child.cmd('checktime ' .. child.fn.bufnr(top .. '/a.lua'))
  child.type_keys(':w<CR>')
  settle()
  eq({ assert(store.load(dir)).comments[2].body, notes() }, { 'Body 2 more', {} })
end

T['the window opens on the thread\'s draft, which d then deletes'] = function()
  local top, dir = repo()
  local at = anchor.capture(NOW, 2, 2)
  for _, body in ipairs({ 'And?', 'Also?' }) do
    assert(store.add(dir, {
      kind = 'question', body = body, side = 'new', path = 'a.lua', in_reply_to = 'C1',
      line = at.line, line_end = at.line_end, anchor = at.anchor, fingerprint = at.fingerprint,
    }))
  end
  open(top)
  thread_at(2)
  -- The newest of its two drafts.
  eq(child.fn.getline('.'), 'C4 follow-up · question · draft')
  child.type_keys('d')
  settle()
  eq({ child.lua_get('_G.asked'), #saved(dir) }, { { 'Delete C4?\n' }, 3 })
end

T['a draft in a second thread on the line leaves the cursor on the first'] = function()
  local top, dir = repo()
  draft(dir, 2, 'New')
  open(top)
  thread_at(2)
  eq(child.fn.getline('.'), 'C1 change request · sent in batch 1')
  child.type_keys('r')
  eq(float()[1], ' Follow-up to C1 · change request ')
end

T['in a read-only review r, e and d refuse with the reason'] = function()
  local top, dir, id = repo()
  H.write(dir .. '/events.jsonl', '{"type":"finish","seq":1}\n')
  open(top, id)
  thread_at(3)
  for _, key in ipairs({ 'r', 'e', 'd' }) do child.type_keys(key) end
  eq(notes(), vim.fn['repeat']({ 'agent-review: this review is finished; it takes no comments' }, 3))
  eq({ #saved(dir), float()[1], float()[3] }, { 2, ' C2 · new side · line 3 ', ' q close ' })
end

T['d, then Ctrl-C at the question: the draft is kept'] = function()
  local top, dir = repo()
  open(top)
  child.lua('_G.answer = "interrupt"')
  thread_at(3)
  child.type_keys('d')
  eq({ child.lua_get('_G.asked'), #saved(dir), float() ~= vim.NIL }, { { 'Delete C2?\n' }, 2, true })
end

-- With ask_on_discard off, turned off while the window is open.
local function off()
  child.lua('require("agent-review").setup({ ask_on_discard = false })')
  notes()
end

T['ask_on_discard off: q in the edit of a draft asks nothing, and keeps the draft as it was'] = function()
  local top, dir = repo()
  open(top)
  thread_at(3)
  child.type_keys('e', '<Esc>', 'cc', 'Changed', '<Esc>')
  off()
  child.type_keys('q')
  settle()
  eq({ child.lua_get('_G.asked'), child.fn.getreg('"'), assert(store.load(dir)).comments[2].body },
    { {}, 'Changed', 'Body 2' })
  eq(notes(), { 'agent-review: the text of the comment is in the unnamed register' })
end

T['ask_on_discard off: d deletes the draft unasked, and its text is in the unnamed register'] = function()
  local top, dir = repo()
  open(top)
  thread_at(3)
  off()
  child.type_keys('d')
  settle()
  eq({ child.lua_get('_G.asked'), #saved(dir), float(), child.fn.getreg('"') }, { {}, 1, vim.NIL, 'Body 2' })
  eq({ notes(), child.lua_get('_G.level') }, { { 'agent-review: C2 was deleted; its text is in the unnamed register' }, vim.log.levels.INFO })
end

T['a follow-up to no thread, from a file written by hand, is shown, and r answers it'] = function()
  local top, dir = repo()
  local data = vim.json.decode(H.read(dir .. '/comments.json'))
  data.comments[1].in_reply_to = 'C99'
  H.write(dir .. '/comments.json', vim.json.encode(data))
  open(top)
  thread_at(2)
  eq({ notes(), (float() or vim.NIL) ~= vim.NIL }, { {}, true })
  child.type_keys('r')
  settle()
  child.type_keys('More', '<C-s>')
  settle()
  local last = saved(dir)[3]
  eq({ last[3], last[4] }, { 'More', 'C1' })
end

return T
