-- Placing the threads of a review in their files as they are now
-- (lua/agent_review/ui/layout.lua, with ui/threads.lua), in a Neovim of its
-- own.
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
        function _G.panel()
          return vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(vim.api.nvim_tabpage_list_wins(0)[1]), 0, -1, false)
        end
      ]])
    end,
    post_once = child.stop,
  },
})

local function notes() return child.lua('local n = _G.notes _G.notes = {} return n') end
local function panel() return child.lua('return panel()') end
local function places() return child.lua('return review().places') end
local function dir_of(top, id) return top .. '/.agent-review/' .. id end

local FILE = 'local a = 1\nlocal b = 2\nlocal c = 3\nlocal d = 4\n'
local LINES = vim.split(FILE, '\n', { trimempty = true })
-- The same file with two lines added above.
local MOVED = '-- one\n-- two\n' .. FILE

-- A repository whose a.lua is committed as FILE and changed on disk, with a
-- session; returns its top folder and the session's folder.
local function setup(mode)
  local top = H.repo()
  H.write(top .. '/a.lua', FILE)
  H.write(top .. '/b.lua', 'x\n')
  H.commit_all(top)
  H.write(top .. '/b.lua', 'y\n')
  local git = require('agent_review.git')
  mode = mode or 'worktree'
  local id = assert(require('agent_review.session').create(top, {
    mode = mode, base_commit = git.base_commit(top, mode), files = {},
  }))
  return top, dir_of(top, id), id
end

-- Adds a sent comment on lines `first` to `last` of `lines`, the new side of
-- `path` unless `fields` says otherwise; returns its id.
local function comment(dir, lines, first, last, fields)
  local place = anchor.capture(lines, first, last)
  local id = assert(store.add(dir, vim.tbl_extend('force', {
    kind = 'change', body = 'Why?', side = 'new', path = 'a.lua',
    line = place.line, line_end = place.line_end, anchor = place.anchor, fingerprint = place.fingerprint,
  }, fields or {})))
  H.send(dir, { id })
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
end

T['at open, a thread is placed and its move written; the panel counts it'] = function()
  local top, dir = setup()
  comment(dir, LINES, 3, 3)
  comment(dir, LINES, 2, 2, { path = 'b.lua' })
  H.write(top .. '/a.lua', MOVED)
  open(top)
  eq(notes(), {})
  eq(places().C1, { side = 'new', path = 'a.lua', line = 5, line_end = 5 })
  local c1 = record(dir, 'C1')
  eq({ c1.line, c1.line_end, c1.fingerprint }, { 5, 5, anchor.fingerprint(vim.split(MOVED, '\n', { trimempty = true })) })
  -- b.lua has one line now: its comment on line 2 is lost, and kept as it was.
  eq(places().C2, false)
  eq(record(dir, 'C2').line, 2)
  eq(vim.list_slice(panel(), 1, 5),
    { 'Working tree · 2 files', '1 waiting · 1 lost', '', 'M a.lua  ↑1', 'M b.lua  !1' })
end

T['replies set the state of their threads; one that cannot be read is said, and counts as none'] = function()
  local top, dir = setup()
  comment(dir, LINES, 1, 1)
  comment(dir, LINES, 2, 2)
  comment(dir, LINES, 3, 3)
  assert(require('agent_review.reply').write(dir, { comment = 'C1', verdict = 'fixed', body = 'Done.', files = {} }))
  H.write(dir .. '/replies/C2.json', 'nonsense')
  open(top)
  eq(child.lua('return vim.tbl_map(function(t) return t.state end, review().threads)'), { 'fixed', 'waiting', 'waiting' })
  eq(panel()[2], '2 waiting · 1 replied')
  eq(notes(), { ('agent-review: the replies to C2 cannot be read: %s/replies/C2.json is damaged: not a JSON object with a version'):format(dir) })
end

T['a buffer with unsaved text is placed in memory, and written once saved'] = function()
  local top, dir = setup()
  comment(dir, LINES, 3, 3)
  child.cmd('edit ' .. top .. '/a.lua')
  child.api.nvim_buf_set_lines(0, 0, 0, false, { '-- new' })
  open(top)
  eq(places().C1, { side = 'new', path = 'a.lua', line = 4, line_end = 4 })
  eq(record(dir, 'C1').line, 3)
  child.lua('vim.api.nvim_buf_call(vim.fn.bufnr(...), function() vim.cmd("write") end)', { top .. '/a.lua' })
  child.cmd('AgentReview refresh')
  eq(record(dir, 'C1').line, 4)
end

T['staged mode writes a move although the file in the working tree has unsaved text'] = function()
  local top, dir = setup('staged')
  comment(dir, LINES, 3, 3)
  H.write(top .. '/a.lua', MOVED)
  H.git(top, 'add', 'a.lua')
  child.cmd('edit ' .. top .. '/a.lua')
  child.api.nvim_buf_set_lines(0, 0, 0, false, { '-- typed' })
  open(top)
  eq({ places().C1.line, record(dir, 'C1').line }, { 5, 5 })
end

T['a file is read once for all its threads'] = function()
  local top, dir = setup()
  for line = 1, 3 do comment(dir, LINES, line, line) end
  open(top)
  -- b.lua is shown, so only placing reads a.lua.
  child.lua([[
    local r = review()
    for _, row in ipairs(r.rows) do
      if row.path == 'b.lua' then require('agent_review.ui.layout').show(r, row) end
    end
    local sides = require('agent_review.ui.sides')
    local new = sides.new
    _G.reads = 0
    sides.new = function(top, session, row)
      if row.path == 'a.lua' then _G.reads = _G.reads + 1 end
      return new(top, session, row)
    end
  ]])
  child.cmd('AgentReview refresh')
  eq(child.lua_get('_G.reads'), 1)
end

T['a loaded buffer older than its file is read again before placing'] = function()
  local top, dir = setup()
  comment(dir, LINES, 3, 3)
  child.cmd('edit ' .. top .. '/a.lua')
  child.cmd('enew')
  H.write(top .. '/a.lua', MOVED)
  open(top)
  eq({ places().C1.line, record(dir, 'C1').line }, { 5, 5 })
end

T['staged mode places against the staged copy, not the file loaded'] = function()
  local top, dir = setup('staged')
  comment(dir, LINES, 3, 3)
  H.write(top .. '/a.lua', MOVED)
  H.git(top, 'add', 'a.lua')
  -- The working tree's file differs, and is loaded.
  H.write(top .. '/a.lua', '-- three\n' .. MOVED)
  child.cmd('edit ' .. top .. '/a.lua')
  open(top)
  eq({ places().C1.line, record(dir, 'C1').line }, { 5, 5 })
end

T['the new side of a link is placed against where it leads'] = function()
  local top, dir = setup()
  vim.uv.fs_symlink('target.txt', top .. '/a.lnk')
  comment(dir, { 'target.txt' }, 1, 1, { path = 'a.lnk' })
  open(top)
  eq(places().C1, { side = 'new', path = 'a.lnk', line = 1, line_end = 1 })
end

T['a path through a linked folder out of the repository is not read'] = function()
  local top, dir = setup()
  local outside = H.tmpdir()
  H.write(outside .. '/f.lua', FILE)
  vim.uv.fs_symlink(outside, top .. '/out')
  comment(dir, LINES, 3, 3, { path = 'out/f.lua' })
  open(top)
  eq(places().C1, false)
end

T['a read-only review places in memory and writes nothing'] = function()
  local top, dir, id = setup()
  comment(dir, LINES, 3, 3)
  H.write(dir .. '/events.jsonl', '{"type":"finish","seq":1}\n')
  H.write(top .. '/a.lua', MOVED)
  open(top, id)
  eq({ child.lua_get('review().read_only'), places().C1.line, record(dir, 'C1').line }, { 'finished', 5, 3 })
end

T['a review taken over a moment ago writes nothing, and turns read-only'] = function()
  local top, dir = setup()
  comment(dir, LINES, 3, 3)
  open(top)
  -- Another Neovim, alive, holds the lock now.
  H.write(dir .. '/nvim.lock', vim.json.encode({ version = 1, pid = vim.fn.getpid(), token = 'other' }))
  H.write(top .. '/a.lua', MOVED)
  child.cmd('AgentReview refresh')
  local why = ('taken over by another Neovim (process %d)'):format(vim.fn.getpid())
  eq({ record(dir, 'C1').line, places().C1.line }, { 3, 5 })
  eq({ child.lua_get('review().read_only'), panel()[3] }, { why, 'Read-only: ' .. why })
end

T['a review that can write again places and writes'] = function()
  local top, dir = setup()
  comment(dir, LINES, 3, 3)
  open(top)
  H.write(dir .. '/events.jsonl', 'nonsense\n')
  child.lua('require("agent_review.ui.layout").check()')
  H.write(top .. '/a.lua', MOVED)
  child.cmd('AgentReview refresh')
  eq({ places().C1.line, record(dir, 'C1').line }, { 5, 3 })
  vim.uv.fs_unlink(dir .. '/events.jsonl')
  child.lua('require("agent_review.ui.layout").check()')
  eq({ child.lua_get('review().read_only'), record(dir, 'C1').line }, { vim.NIL, 5 })
end

T['a review that takes its lock again by open places and writes'] = function()
  local top, dir = setup()
  comment(dir, LINES, 3, 3)
  -- Another Neovim, alive, holds the lock.
  H.write(dir .. '/nvim.lock', vim.json.encode({ version = 1, pid = vim.fn.getpid(), token = 'other' }))
  H.write(top .. '/a.lua', MOVED)
  open(top)
  eq({ places().C1.line, record(dir, 'C1').line }, { 5, 3 })
  H.write(dir .. '/nvim.lock', vim.json.encode({ version = 1, pid = vim.fn.getpid(), token = 'other', released = true }))
  open(top)
  eq({ child.lua_get('review().read_only'), record(dir, 'C1').line }, { vim.NIL, 5 })
end

T['a comments.json missing for a moment is waited for; missing for longer, it is written again'] = function()
  local top, dir = setup()
  comment(dir, LINES, 3, 3)
  comment(dir, LINES, 1, 1, { path = 'b.lua', side = 'old' })
  open(top)
  local path = dir .. '/comments.json'
  -- Away, and back 100 ms later, as another Neovim's write does it on a
  -- Windows drive.
  vim.uv.fs_rename(path, path .. '.away')
  local back = vim.system({ 'sh', '-c', 'sleep 0.1; mv "$1.away" "$1"', 'sh', path })
  H.write(top .. '/a.lua', MOVED)
  child.cmd('AgentReview refresh')
  back:wait(5000)
  eq({ record(dir, 'C1').line, record(dir, 'C2') ~= nil, notes() }, { 5, true, {} })
  vim.uv.fs_rename(path, path .. '.away')
  H.write(top .. '/a.lua', '-- more\n' .. MOVED)
  child.cmd('AgentReview refresh')
  eq(vim.uv.fs_stat(path) ~= nil, true)
  eq({ record(dir, 'C1').line, record(dir, 'C2') ~= nil, notes() },
    { 6, true, { 'agent-review: wrote comments.json back, it was missing' } })
end

T['a review taken over while a write waits for comments.json writes nothing'] = function()
  local top, dir = setup()
  comment(dir, LINES, 3, 3)
  open(top)
  local path = dir .. '/comments.json'
  vim.uv.fs_rename(path, path .. '.away')
  -- Another Neovim, alive, takes the lock and puts the file back while the
  -- write waits for it.
  local lock = vim.json.encode({ version = 1, pid = vim.fn.getpid(), token = 'other' })
  child.lua([[
    local dir, lock = ...
    -- Only the write's own wait, for 500 ms: git's commands wait too.
    local wait = vim.wait
    vim.wait = function(ms, ...)
      if ms ~= 500 then return wait(ms, ...) end
      vim.wait = wait
      local f = assert(io.open(dir .. '/nvim.lock', 'w'))
      f:write(lock)
      f:close()
      vim.uv.fs_rename(dir .. '/comments.json.away', dir .. '/comments.json')
      return wait(ms, ...)
    end
  ]], { dir, lock })
  H.write(top .. '/a.lua', MOVED)
  child.cmd('AgentReview refresh')
  local why = ('taken over by another Neovim (process %d)'):format(vim.fn.getpid())
  eq({ record(dir, 'C1').line, child.lua_get('review().read_only') }, { 3, why })
  eq(notes(), { 'agent-review: this review is ' .. why .. '; nothing was written' })
end

return T
