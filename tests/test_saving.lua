-- Saving and reloading a file of a review: where its threads are is written
-- (lua/agent_review/ui/layout.lua), in a Neovim of its own.
local H = dofile('tests/helpers.lua')
local eq = MiniTest.expect.equality

local anchor = require('agent_review.anchor')
local store = require('agent_review.store')

local child = MiniTest.new_child_neovim()

local T = MiniTest.new_set({
  hooks = {
    pre_case = function()
      child.restart({ '--cmd', 'set runtimepath^=' .. vim.fn.fnameescape(H.root) })
      child.lua([[
        _G.notes = {}
        vim.notify = function(msg) table.insert(_G.notes, msg) end
        function _G.review() return require('agent_review.ui.layout').current() end
        function _G.wins()
          local w = vim.api.nvim_tabpage_list_wins(0)
          return { panel = w[1], old = w[2], new = w[3] }
        end
        -- How many times the comments were moved.
        local store = require('agent_review.store')
        local move = store.move
        _G.moved = 0
        store.move = function(...)
          _G.moved = _G.moved + 1
          return move(...)
        end
      ]])
    end,
    post_once = child.stop,
  },
})

local function notes() return child.lua('local n = _G.notes _G.notes = {} return n') end
local function moved() return child.lua('local n = _G.moved _G.moved = 0 return n') end
local function go(name) child.lua('vim.api.nvim_set_current_win(wins()[...])', { name }) end
-- The first lines of the threads marked in the buffer of `path`: where the
-- marks that hold their places, those without a bar, start.
local function marked(top, path)
  return child.lua([[
    local r, buf = review(), vim.fn.bufnr(...)
    local out = {}
    for _, m in ipairs(vim.api.nvim_buf_get_extmarks(buf, r.ns, 0, -1, { details = true })) do
      if not m[4].sign_text then table.insert(out, m[2] + 1) end
    end
    return out
  ]], { top .. '/' .. path })
end
-- Runs the command `cmd` in the buffer of `path`.
local function in_buf(top, path, cmd)
  child.lua('local p, c = ... vim.api.nvim_buf_call(vim.fn.bufnr(p), function() vim.cmd(c) end)', { top .. '/' .. path, cmd })
end
local function set_lines(top, path, first, last, lines)
  child.lua('local p, a, b, l = ... vim.api.nvim_buf_set_lines(vim.fn.bufnr(p), a, b, false, l)',
    { top .. '/' .. path, first, last, lines })
end

local FILE = 'local a = 1\nlocal b = 2\nlocal c = 3\nlocal d = 4\n'
local LINES = vim.split(FILE, '\n', { trimempty = true })

-- A repository with a.lua and b.lua committed and changed on disk, and a
-- session; returns its top folder, the session's folder and its id.
local function setup(file)
  local top = H.repo()
  H.write(top .. '/a.lua', file or FILE)
  H.write(top .. '/b.lua', 'x\n')
  H.commit_all(top)
  H.write(top .. '/a.lua', (file or FILE) .. '-- end\n')
  H.write(top .. '/b.lua', 'y\n')
  local id = assert(require('agent_review.session').create(top, {
    mode = 'worktree', base_commit = require('agent_review.git').base_commit(top, 'worktree'), files = {},
  }))
  return top, top .. '/.agent-review/' .. id, id
end

-- Adds a comment on lines `first` to `last` of `lines`, sent unless `draft`;
-- returns its id.
local function comment(dir, first, last, lines, draft)
  local place = anchor.capture(lines or LINES, first, last)
  local id = assert(store.add(dir, {
    kind = 'change', body = 'Why?', side = 'new', path = 'a.lua',
    line = place.line, line_end = place.line_end, anchor = place.anchor, fingerprint = place.fingerprint,
  }))
  if not draft then H.send(dir, { id }) end
  return id
end

local function record(dir, id)
  for _, c in ipairs(assert(store.load(dir)).comments) do
    if c.id == id then return c end
  end
end

local function open(top, id)
  child.fn.chdir(top)
  child.cmd('AgentReview open' .. (id and ' ' .. id or ''))
  eq(notes(), {})
  moved()
end

local function disk(top) return vim.split(H.read(top .. '/a.lua'), '\n', { trimempty = true }) end

T['saving after lines are added above writes the new lines and fingerprint'] = function()
  local top, dir = setup()
  comment(dir, 3, 3)
  open(top)
  set_lines(top, 'a.lua', 0, 0, { '-- one', '-- two' })
  in_buf(top, 'a.lua', 'write')
  local c1 = record(dir, 'C1')
  eq({ c1.line, c1.line_end, c1.fingerprint, c1.anchor.lines, moved() }, { 5, 5, anchor.fingerprint(disk(top)), { 'local c = 3' }, 1 })
end

T['a whole mark wins over the text: a line typed in is saved where it is, with its new text'] = function()
  local top, dir = setup()
  comment(dir, 3, 3)
  open(top)
  set_lines(top, 'a.lua', 0, 0, { '-- one' })
  child.lua('vim.api.nvim_buf_set_text(vim.fn.bufnr(...), 3, 11, 3, 11, { "0" })', { top .. '/a.lua' })
  in_buf(top, 'a.lua', 'write')
  eq({ record(dir, 'C1').line, record(dir, 'C1').anchor.lines }, { 4, { 'local c = 30' } })
end

T['a follow-up moves with its thread when the file is saved'] = function()
  local top, dir = setup()
  comment(dir, 3, 3)
  local place = anchor.capture(LINES, 3, 3)
  assert(store.add(dir, {
    kind = 'question', body = 'And?', side = 'new', path = 'a.lua', in_reply_to = 'C1',
    line = place.line, line_end = place.line_end, anchor = place.anchor, fingerprint = place.fingerprint,
  }))
  open(top)
  set_lines(top, 'a.lua', 0, 0, { '-- one' })
  in_buf(top, 'a.lua', 'write')
  eq({ record(dir, 'C1').line, record(dir, 'C2').line }, { 4, 4 })
end

T['saving after the lines are deleted: the thread is lost, its record kept, its mark gone'] = function()
  local top, dir = setup()
  comment(dir, 3, 3)
  open(top)
  set_lines(top, 'a.lua', 2, 3, {})
  in_buf(top, 'a.lua', 'write')
  eq({ record(dir, 'C1').line, child.lua_get('review().places.C1'), marked(top, 'a.lua') }, { 3, false, {} })
end

T['deleting the lines, then u, then saving: the thread is on its lines'] = function()
  local top, dir = setup()
  comment(dir, 2, 3)
  open(top)
  set_lines(top, 'a.lua', 0, 0, { '-- one' })
  go('new')
  child.api.nvim_win_set_cursor(0, { 3, 0 })
  child.type_keys('2dd', 'u')
  child.cmd('write')
  eq({ record(dir, 'C1').line, record(dir, 'C1').line_end, marked(top, 'a.lua') }, { 3, 4, { 3 } })
end

T['the last line of a thread deleted, then saved: the thread ends on the line before'] = function()
  local top, dir = setup()
  comment(dir, 2, 3)
  open(top)
  go('new')
  child.api.nvim_win_set_cursor(0, { 3, 0 })
  child.type_keys('dd')
  child.cmd('write')
  local c1 = record(dir, 'C1')
  eq({ c1.line, c1.line_end, c1.anchor.lines }, { 2, 2, { 'local b = 2' } })
end

T['the last line of a thread typed again with cc, then saved: the thread keeps it'] = function()
  local top, dir = setup()
  comment(dir, 2, 3)
  open(top)
  go('new')
  child.api.nvim_win_set_cursor(0, { 3, 0 })
  child.type_keys('cc', 'local c = 33', '<Esc>')
  child.cmd('write')
  local c1 = record(dir, 'C1')
  eq({ c1.line, c1.line_end, c1.anchor.lines }, { 2, 3, { 'local b = 2', 'local c = 33' } })
end

T['the last line of the file deleted, with a thread ending on it, then saved: the thread ends on the line before'] = function()
  local top, dir = setup()
  -- On disk a.lua has a fifth line, `-- end`.
  comment(dir, 4, 5, disk(top))
  open(top)
  go('new')
  child.api.nvim_win_set_cursor(0, { 5, 0 })
  child.type_keys('dd')
  child.cmd('write')
  local c1 = record(dir, 'C1')
  eq({ c1.line, c1.line_end, c1.anchor.lines }, { 4, 4, { 'local d = 4' } })
end

T['the last line of a thread deleted before an empty line, then saved: the empty line is not taken in'] = function()
  local file = 'local a = 1\nlocal b = 2\nlocal c = 3\n\nlocal d = 4\n'
  local top, dir = setup(file)
  comment(dir, 2, 3, vim.split(file, '\n', { trimempty = true }))
  open(top)
  go('new')
  child.api.nvim_win_set_cursor(0, { 3, 0 })
  child.type_keys('dd')
  child.cmd('write')
  eq({ record(dir, 'C1').line, record(dir, 'C1').line_end }, { 2, 2 })
end

T['a commented line deleted, a refresh, u, then saving: the thread is on its line'] = function()
  local top, dir = setup()
  comment(dir, 3, 3)
  open(top)
  set_lines(top, 'a.lua', 0, 0, { '-- one' })
  go('new')
  child.api.nvim_win_set_cursor(0, { 4, 0 })
  child.type_keys('dd')
  child.cmd('AgentReview refresh')
  go('new')
  child.type_keys('u')
  child.cmd('write')
  eq({ record(dir, 'C1').line, child.lua_get('review().places.C1.line'), marked(top, 'a.lua') }, { 4, 4, { 4 } })
end

T['a thread moved by a reply while its file is not shown: a save keeps the move'] = function()
  local top, dir = setup()
  comment(dir, 3, 3)
  open(top)
  go('panel')
  child.fn.search('b.lua')
  child.type_keys('<CR>')
  assert(require('agent_review.reply').write(dir, {
    comment = 'C1', verdict = 'fixed', body = 'Moved.', files = {},
    location = { path = 'a.lua', line = 1, line_end = 1, fingerprint = anchor.fingerprint(disk(top)) },
  }))
  child.cmd('AgentReview refresh')
  eq({ record(dir, 'C1').line, marked(top, 'a.lua') }, { 1, { 1 } })
  in_buf(top, 'a.lua', 'write')
  eq({ record(dir, 'C1').line, marked(top, 'a.lua') }, { 1, { 1 } })
end

T['a thread moved to another file by a reply while its mark is broken: u and a save keep the move'] = function()
  local top, dir = setup()
  comment(dir, 3, 3)
  open(top)
  set_lines(top, 'a.lua', 2, 3, {})
  assert(require('agent_review.reply').write(dir, {
    comment = 'C1', verdict = 'fixed', body = 'Moved.', files = {},
    location = { path = 'b.lua', line = 1, line_end = 1, fingerprint = anchor.fingerprint({ 'y' }) },
  }))
  child.cmd('AgentReview refresh')
  go('new')
  child.type_keys('u')
  child.cmd('write')
  eq({ record(dir, 'C1').path, child.lua_get('review().places.C1.path') }, { 'b.lua', 'b.lua' })
end

T['a commented line typed again with cc, then saved: the thread is on its line'] = function()
  local top, dir = setup()
  comment(dir, 3, 3)
  open(top)
  set_lines(top, 'a.lua', 0, 0, { '-- one' })
  go('new')
  child.api.nvim_win_set_cursor(0, { 4, 0 })
  child.type_keys('cc', 'local c = 3', '<Esc>')
  child.cmd('write')
  eq({ record(dir, 'C1').line, child.lua_get('review().places.C1.line'), marked(top, 'a.lua') }, { 4, 4, { 4 } })
end

T['a comment on an empty line stays on it when the file is saved'] = function()
  local file = 'local a = 1\n\nlocal c = 3\nlocal d = 4\n'
  local top, dir = setup(file)
  comment(dir, 2, 2, vim.split(file, '\n', { trimempty = false }))
  open(top)
  set_lines(top, 'a.lua', 0, 0, { '-- one' })
  in_buf(top, 'a.lua', 'write')
  eq({ record(dir, 'C1').line, marked(top, 'a.lua') }, { 3, { 3 } })
end

T[':w other.txt writes nothing; a :w after it writes the place'] = function()
  local top, dir = setup()
  comment(dir, 3, 3)
  open(top)
  set_lines(top, 'a.lua', 0, 0, { '-- one' })
  in_buf(top, 'a.lua', 'write ' .. top .. '/other.txt')
  eq({ record(dir, 'C1').line, moved() }, { 3, 0 })
  in_buf(top, 'a.lua', 'write')
  eq({ record(dir, 'C1').line, moved() }, { 4, 1 })
end

T[':saveas writes nothing for the thread'] = function()
  local top, dir = setup()
  comment(dir, 3, 3)
  open(top)
  set_lines(top, 'a.lua', 0, 0, { '-- one' })
  in_buf(top, 'a.lua', 'write')
  eq({ record(dir, 'C1').line, moved() }, { 4, 1 })
  set_lines(top, 'a.lua', 0, 0, { '-- two' })
  in_buf(top, 'a.lua', 'saveas ' .. top .. '/other.txt')
  eq({ record(dir, 'C1').line, moved() }, { 4, 0 })
end

T['a save in another tab, of a file of the review not shown now, moves its threads'] = function()
  local top, dir = setup()
  comment(dir, 3, 3)
  open(top)
  go('panel')
  child.fn.search('b.lua')
  child.type_keys('<CR>')
  child.cmd('tabnew ' .. top .. '/a.lua')
  child.api.nvim_buf_set_lines(0, 0, 0, false, { '-- one' })
  child.cmd('write')
  eq(record(dir, 'C1').line, 4)
end

T['a read-only review writes nothing on save, and its places follow the marks'] = function()
  local top, dir, id = setup()
  comment(dir, 3, 3)
  H.write(dir .. '/events.jsonl', '{"type":"finish","seq":1}\n')
  open(top, id)
  set_lines(top, 'a.lua', 0, 0, { '-- one' })
  in_buf(top, 'a.lua', 'write')
  eq({ record(dir, 'C1').line, child.lua_get('review().places.C1.line'), moved(), notes() }, { 3, 4, 0, {} })
end

T['a save after another Neovim took the review over writes nothing, and turns it read-only'] = function()
  local top, dir = setup()
  comment(dir, 3, 3)
  open(top)
  H.write(dir .. '/nvim.lock', vim.json.encode({ version = 1, pid = vim.fn.getpid(), token = 'other' }))
  set_lines(top, 'a.lua', 0, 0, { '-- one' })
  in_buf(top, 'a.lua', 'write')
  local why = ('taken over by another Neovim (process %d)'):format(vim.fn.getpid())
  eq({ record(dir, 'C1').line, child.lua_get('review().read_only') }, { 3, why })
  eq(notes(), { 'agent-review: this review is ' .. why .. '; nothing was written' })
end

T['a draft lost before a reload is found again when its text comes back'] = function()
  local top, dir = setup()
  comment(dir, 3, 3, LINES, true)
  open(top)
  H.write(top .. '/a.lua', 'all\nnew\n')
  child.cmd('AgentReview refresh')
  eq(child.lua_get('review().places.C1'), false)
  H.write(top .. '/a.lua', '-- one\n' .. FILE)
  in_buf(top, 'a.lua', 'checktime')
  eq({ child.lua_get('review().places.C1.line'), record(dir, 'C1').line, marked(top, 'a.lua') }, { 4, 4, { 4 } })
end

T['a reload after the file changed on disk places its threads again, once, shown or not'] = MiniTest.new_set({
  parametrize = { { 'checktime', true }, { 'edit!', true }, { 'checktime', false } },
})
T['a reload after the file changed on disk places its threads again, once, shown or not']['by'] = function(cmd, shown)
  local top, dir = setup()
  comment(dir, 3, 3)
  open(top)
  if not shown then
    go('panel')
    child.fn.search('b.lua')
    child.type_keys('<CR>')
  end
  H.write(top .. '/a.lua', '-- one\n-- two\n-- three\n' .. FILE)
  -- Neovim notices a change of size, whatever the time of the file.
  in_buf(top, 'a.lua', cmd)
  eq({ record(dir, 'C1').line, marked(top, 'a.lua'), moved() }, { 6, { 6 }, 1 })
  set_lines(top, 'a.lua', 0, 0, { '-- zero' })
  in_buf(top, 'a.lua', 'write')
  eq({ record(dir, 'C1').line, marked(top, 'a.lua') }, { 7, { 7 } })
end

return T
