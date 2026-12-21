-- Saving a comment from the comment window as a draft
-- (lua/agent_review/ui/comments.lua, ui/layout.lua), in a Neovim of its own.
local H = dofile('tests/helpers.lua')
local eq = MiniTest.expect.equality

local anchor = require('agent_review.anchor')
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
        _G.asked, _G.answer = {}, 2
        vim.fn.confirm = function(msg) table.insert(_G.asked, msg) return _G.answer end
        function _G.review() return require('agent_review.ui.layout').current() end
        function _G.wins()
          local w = vim.tbl_filter(function(win) return vim.api.nvim_win_get_config(win).relative == '' end,
            vim.api.nvim_tabpage_list_wins(0))
          return { panel = w[1], old = w[2], new = w[3] }
        end
        function _G.floats()
          return #vim.tbl_filter(function(win) return vim.api.nvim_win_get_config(win).relative ~= '' end,
            vim.api.nvim_list_wins())
        end
      ]])
    end,
    post_once = child.stop,
  },
})

local function notes() return child.lua('local n = _G.notes _G.notes = {} return n') end
local function floats() return child.lua('return floats()') end
local function go(name) child.lua('vim.api.nvim_set_current_win(wins()[...])', { name }) end
-- Lets what a save put off run: the window closes after the command.
local function settle() child.lua('vim.wait(20)') end

local FILE = 'local a = 1\nlocal b = 2\nlocal c = 3\nlocal d = 4\n'
local LINES = vim.split(FILE, '\n', { trimempty = true })
local NOW = vim.list_extend(vim.deepcopy(LINES), { '-- end' })

-- A repository with a.lua changed and old.lua renamed to new.lua, and a
-- session; returns its top folder, the session's folder and its id.
local function repo()
  local top = H.repo()
  H.write(top .. '/a.lua', FILE)
  H.write(top .. '/old.lua', 'one\ntwo\n')
  H.commit_all(top)
  H.write(top .. '/a.lua', FILE .. '-- end\n')
  H.git(top, 'mv', 'old.lua', 'new.lua')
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

local function saved(dir) return assert(store.load(dir)).comments end

-- Writes `text` in a comment window opened by `key` on line `line` of the
-- side `side`, and leaves insert mode.
local function write(side, line, key, text)
  go(side)
  child.api.nvim_win_set_cursor(0, { line, 0 })
  child.type_keys(key, text, '<Esc>')
end

-- The place of a comment, as it is saved.
local function place_of(c) return { c.side, c.path, c.line, c.line_end, c.anchor, c.fingerprint } end
local function captured(side, path, lines, first, last)
  local at = anchor.capture(lines, first, last)
  return { side, path, at.line, at.line_end, at.anchor, at.fingerprint }
end

T['a comment is saved where it was written: a line, a range, the old side, a renamed file'] = function()
  local top, dir = repo()
  open(top)
  write('new', 3, ',c', 'Why?')
  child.type_keys(':w<CR>')
  settle()
  go('new')
  child.api.nvim_win_set_cursor(0, { 1, 0 })
  child.type_keys('V', 'j', ',q', 'And?', '<Esc>', ':w<CR>')
  settle()
  write('old', 2, ',c', 'Old?')
  child.type_keys(':w<CR>')
  settle()
  go('panel')
  child.fn.search('new.lua')
  child.type_keys('<CR>')
  write('old', 1, ',c', 'Renamed?')
  child.type_keys(':w<CR>')
  settle()
  local c = saved(dir)
  eq(vim.tbl_map(function(x) return { x.id, x.kind, x.body, x.state } end, c), {
    { 'C1', 'change', 'Why?', 'draft' }, { 'C2', 'question', 'And?', 'draft' },
    { 'C3', 'change', 'Old?', 'draft' }, { 'C4', 'change', 'Renamed?', 'draft' },
  })
  eq(place_of(c[1]), captured('new', 'a.lua', NOW, 3, 3))
  eq(place_of(c[2]), captured('new', 'a.lua', NOW, 1, 2))
  eq(place_of(c[3]), captured('old', 'a.lua', LINES, 2, 2))
  eq(place_of(c[4]), captured('old', 'old.lua', { 'one', 'two' }, 1, 1))
  eq({ floats(), notes() }, { 0, {} })
  -- Counted and marked at once; the marks that followed the lines are gone.
  eq(child.lua('return vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(wins().panel), 1, 2, false)[1]'), '4 drafts')
  eq(child.lua([[
    local ns = vim.api.nvim_create_namespace('agent_review_comment')
    local out = {}
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
      out[#out + 1] = #vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, {})
    end
    return math.max(unpack(out))
  ]]), 0)
  go('panel')
  child.fn.search('a.lua')
  child.type_keys('<CR>')
  eq(child.lua([[return #vim.tbl_filter(function(m) return m[4].virt_text ~= nil end,
    vim.api.nvim_buf_get_extmarks(vim.api.nvim_win_get_buf(wins().new), review().ns, 0, -1, { details = true }))]]), 2)
end

T[':w and <C-s> each save one comment; q then yes saves none, q then no keeps the window'] = function()
  local top, dir = repo()
  open(top)
  write('new', 1, ',c', 'One')
  child.type_keys(':w<CR>')
  settle()
  eq({ #saved(dir), floats() }, { 1, 0 })
  go('new')
  child.type_keys(',c', 'Two', '<C-s>')
  settle()
  -- Out of insert mode too, back in the diff window.
  eq({ #saved(dir), floats(), child.fn.mode() }, { 2, 0, 'n' })
  write('new', 1, ',c', 'Normal')
  child.type_keys('<C-s>')
  settle()
  eq({ #saved(dir), floats() }, { 3, 0 })
  child.lua('_G.answer = 1')
  write('new', 1, ',c', 'Three')
  child.type_keys('q')
  settle()
  eq({ #saved(dir), floats() }, { 3, 0 })
  child.lua('_G.answer = 2')
  write('new', 1, ',c', 'Four')
  child.type_keys('q')
  settle()
  eq({ #saved(dir), floats() }, { 3, 1 })
end

T['a window left and the next opened in one go: both comments are saved'] = function()
  local top, dir = repo()
  open(top)
  write('new', 2, ',c', 'First')
  -- A macro: Neovim runs nothing that was put off while keys wait, so the
  -- first window's close comes after the second is open.
  child.lua([[vim.fn.setreg('q', vim.api.nvim_replace_termcodes('<C-w>p,cSecond<Esc>', true, false, true))]])
  child.type_keys('@q')
  settle()
  child.type_keys(':w<CR>')
  settle()
  eq({ vim.tbl_map(function(c) return c.body end, saved(dir)), floats() }, { { 'First', 'Second' }, 0 })
end

T['a text over 8,000 characters is refused: :w keeps the window, :wq says it once'] = function()
  local top, dir = repo()
  open(top)
  go('new')
  child.type_keys(',c', '<Esc>')
  child.api.nvim_buf_set_lines(0, 0, -1, false, { ('x'):rep(8001) })
  child.type_keys(':w<CR>')
  settle()
  eq({ #saved(dir), floats(), notes() }, { 0, 1, { 'agent-review: the comment is over 8,000 characters' } })
  child.type_keys(':wq<CR>')
  settle()
  eq({ #saved(dir), floats(), #child.fn.getreg('"') }, { 0, 0, 8001 })
  eq(notes(), {
    'agent-review: the comment is over 8,000 characters',
    'agent-review: the text of the comment is in the unnamed register',
  })
end

T['a save that failed is tried again when the window is left later'] = function()
  local top, dir = repo()
  open(top)
  write('new', 1, ',c', 'One')
  child.type_keys(':w<CR>')
  settle()
  -- The review's folder is away for longer than the write waits for it.
  local path = dir .. '/comments.json'
  vim.uv.fs_rename(dir, dir .. '.away')
  write('new', 2, ',c', 'Two')
  child.type_keys(':w<CR>')
  settle()
  -- The write waits half a second for the file, and answers meanwhile.
  vim.wait(3000, function() return #child.lua_get('_G.notes') > 0 end, 50)
  eq({ floats(), notes() }, { 1, { 'agent-review: ' .. path .. ' is missing; nothing was written' } })
  vim.uv.fs_rename(dir .. '.away', dir)
  child.type_keys('<C-w>w')
  settle()
  eq({ vim.tbl_map(function(c) return c.body end, saved(dir)), floats(), notes() }, { { 'One', 'Two' }, 0, {} })
end

T[':wq saves one comment, and the review stays open'] = function()
  local top, dir = repo()
  open(top)
  write('new', 1, ',c', 'Why?')
  child.type_keys(':wq<CR>')
  settle()
  eq({ #saved(dir), floats(), child.fn.tabpagenr('$'), #child.api.nvim_tabpage_list_wins(0) }, { 1, 0, 2, 3 })
  eq(child.lua_get('review() ~= nil'), true)
end

T['an empty text saves nothing, where one word saves a comment'] = function()
  local top, dir = repo()
  open(top)
  write('new', 1, ',c', '')
  child.type_keys(':w<CR>')
  settle()
  write('new', 1, ',c', '  <CR>')
  child.type_keys(':w<CR>')
  settle()
  eq({ #saved(dir), floats() }, { 0, 0 })
  write('new', 1, ',c', 'Word<CR><CR>  <CR>')
  child.type_keys(':w<CR>')
  settle()
  -- Without the empty lines after it.
  eq(vim.tbl_map(function(c) return c.body end, saved(dir)), { 'Word' })
end

T['leaving the window, :q and :q! each save the text once'] = MiniTest.new_set({
  parametrize = { { '<C-w>w' }, { ':q<CR>' }, { ':q!<CR>' } },
})
T['leaving the window, :q and :q! each save the text once']['by'] = function(keys)
  local top, dir = repo()
  open(top)
  write('new', 2, ',c', 'Why?')
  child.type_keys(keys)
  settle()
  eq({ vim.tbl_map(function(c) return c.body end, saved(dir)), floats(), child.lua_get('review() ~= nil') },
    { { 'Why?' }, 0, true })
end

T[':qa with text in the window leaves a draft'] = function()
  local top, dir = repo()
  open(top)
  write('new', 2, ',c', 'Why?')
  local ok = pcall(child.lua, 'vim.cmd("qa")')
  eq({ ok, vim.tbl_map(function(c) return c.body end, saved(dir)) }, { false, { 'Why?' } })
end

T['the lines edited while the comment is written: it is saved on them as they are now'] = function()
  local top, dir = repo()
  open(top)
  write('new', 3, ',c', 'Why?')
  -- A line above, and the commented line itself changed: its text alone
  -- would not find it.
  child.lua([[
    local buf = vim.api.nvim_win_get_buf(wins().new)
    vim.api.nvim_buf_set_lines(buf, 0, 0, false, { '-- one' })
    vim.api.nvim_buf_set_text(buf, 3, 11, 3, 11, { '0' })
  ]])
  child.type_keys(':w<CR>')
  settle()
  local now = { '-- one', 'local a = 1', 'local b = 2', 'local c = 30', 'local d = 4', '-- end' }
  eq(place_of(saved(dir)[1]), captured('new', 'a.lua', now, 4, 4))
end

T['the file read again from disk while the comment is written: saved on its text, refused when it is gone'] = function()
  local top, dir = repo()
  open(top)
  write('new', 3, ',c', 'Why?')
  local now = vim.list_extend({ '-- 1', '-- 2', '-- 3' }, NOW)
  H.write(top .. '/a.lua', table.concat(now, '\n') .. '\n')
  child.cmd('checktime ' .. child.fn.bufnr(top .. '/a.lua'))
  child.type_keys(':w<CR>')
  settle()
  eq(place_of(saved(dir)[1]), captured('new', 'a.lua', now, 6, 6))
  -- Read again with the same text: saved on the lines it was written on.
  write('new', 2, ',c', 'Same?')
  local path = top .. '/a.lua'
  H.write(path, table.concat(now, '\n') .. '\n')
  local later = os.time() + 5
  vim.uv.fs_utime(path, later, later)
  child.cmd('checktime ' .. child.fn.bufnr(path))
  child.type_keys(':w<CR>')
  settle()
  eq({ saved(dir)[2].body, place_of(saved(dir)[2]) }, { 'Same?', captured('new', 'a.lua', now, 2, 2) })
  write('new', 6, ',c', 'Gone?')
  H.write(top .. '/a.lua', 'other\ntext\n')
  child.cmd('checktime ' .. child.fn.bufnr(top .. '/a.lua'))
  child.type_keys(':w<CR>')
  settle()
  eq({ #saved(dir), floats(), child.api.nvim_buf_get_lines(0, 0, -1, false) }, { 2, 1, { 'Gone?' } })
  eq(notes(), { 'agent-review: the lines of this comment are gone; it was not saved' })
end

T['a review taken over before the save: nothing written, read-only, the text kept, and in the register when leaving'] = function()
  local top, dir = repo()
  open(top)
  write('new', 2, ',c', 'Why?')
  H.write(dir .. '/nvim.lock', vim.json.encode({ version = 1, pid = vim.fn.getpid(), token = 'other' }))
  child.type_keys(':w<CR>')
  settle()
  local why = ('taken over by another Neovim (process %d)'):format(vim.fn.getpid())
  eq({ #saved(dir), child.lua_get('review().read_only'), floats(), child.api.nvim_buf_get_lines(0, 0, -1, false) },
    { 0, why, 1, { 'Why?' } })
  eq(notes(), { 'agent-review: this review is ' .. why .. '; nothing was written' })
  child.type_keys('<C-w>w')
  settle()
  eq({ #saved(dir), floats(), child.fn.getreg('"') }, { 0, 0, 'Why?' })
  eq(notes(), {
    'agent-review: this review is ' .. why .. '; nothing was written',
    'agent-review: the text of the comment is in the unnamed register',
  })
end

T['a draft is there when the review is closed and opened again'] = function()
  local top, _, id = repo()
  open(top)
  write('new', 3, ',c', 'Why?')
  child.type_keys(':w<CR>')
  settle()
  child.cmd('AgentReview close')
  open(top, id)
  eq(child.lua('return vim.tbl_map(function(t) return { t.id, t.state, t.first.body } end, review().threads)'),
    { { 'C1', 'draft', 'Why?' } })
  eq(child.lua('return vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(wins().panel), 1, 2, false)[1]'), '1 draft')
end

return T
