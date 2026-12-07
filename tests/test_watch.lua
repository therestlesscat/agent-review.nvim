-- A review that looks for the agent's replies on a timer
-- (lua/agent_review/ui/watch.lua, from ui/layout.lua), in a Neovim of its own.
local H = dofile('tests/helpers.lua')
local eq = MiniTest.expect.equality

local anchor = require('agent_review.anchor')
local reply = require('agent_review.reply')
local store = require('agent_review.store')

local child = MiniTest.new_child_neovim()

local T = MiniTest.new_set({
  hooks = {
    pre_case = function()
      child.restart({ '--cmd', 'set runtimepath^=' .. vim.fn.fnameescape(H.root) })
      H.leave_open(child)
      child.o.columns, child.o.lines = 160, 40
      child.lua([[
        _G.notes = {}
        vim.notify = function(msg) table.insert(_G.notes, msg) end
        vim.g.maplocalleader = ','
        require('agent-review').setup({ poll_interval_ms = 100 })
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
        function _G.panel() return vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(wins().panel), 0, -1, false) end
        -- The notes at the ends of lines in the new side, with their colours.
        function _G.notes_drawn()
          local r = review()
          local out = {}
          local buf = vim.api.nvim_win_get_buf(wins().new)
          for _, m in ipairs(vim.api.nvim_buf_get_extmarks(buf, r.ns, 0, -1, { details = true })) do
            if m[4].virt_text then table.insert(out, { m[2] + 1, m[4].virt_text[1][1], m[4].virt_text[1][2] }) end
          end
          return out
        end
        -- The lines of the floating window open, or nil.
        function _G.float()
          for _, win in ipairs(vim.api.nvim_list_wins()) do
            if vim.api.nvim_win_get_config(win).relative ~= '' then
              return vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(win), 0, -1, false)
            end
          end
        end
        -- Waits for `fn` to hold, as the timer runs; whether it did.
        function _G.until_(fn) return vim.wait(3000, function() return fn() end, 20) end
      ]])
    end,
    post_once = child.stop,
  },
})

local function notes() return child.lua('local n = _G.notes _G.notes = {} return n') end
local function panel() return child.lua('return panel()') end
local function notes_drawn() return child.lua('return notes_drawn()') end
local function float() return child.lua('return float()') end
-- Waits in the child until the Lua expression `expr` is true.
local function wait_for(expr) eq(child.lua('return until_(function() return ' .. expr .. ' end)'), true) end

local FILE = 'local a = 1\nlocal b = 2\nlocal c = 3\nlocal d = 4\n'
local LINES = vim.split(FILE, '\n', { trimempty = true })

-- A repository whose a.lua is committed as FILE and changed on disk, and a
-- session with a sent comment C1 on line 2; returns its top folder and the
-- session's folder.
local function setup()
  local top = H.repo()
  H.write(top .. '/a.lua', FILE)
  H.write(top .. '/b.lua', 'b = 1\n')
  H.write(top .. '/c.lua', 'c = 1\n')
  H.commit_all(top)
  H.write(top .. '/a.lua', FILE .. '-- end\n')
  local git = require('agent_review.git')
  local id = assert(require('agent_review.session').create(top, {
    mode = 'worktree', base_commit = git.base_commit(top, 'worktree'), files = {},
  }))
  local dir = top .. '/.agent-review/' .. id
  local at = anchor.capture(LINES, 2, 2)
  assert(store.add(dir, {
    kind = 'change', body = 'Why?', side = 'new', path = 'a.lua',
    line = at.line, line_end = at.line_end, anchor = at.anchor, fingerprint = at.fingerprint,
  }))
  H.send(dir, { 'C1' })
  return top, dir
end

local function open(top)
  child.fn.chdir(top)
  child.cmd('AgentReview open')
end

-- Writes a reply to `id` as `agent-review reply` does: a file renamed in.
local function answer(dir, id, verdict, body, files)
  assert(reply.write(dir, { comment = id, verdict = verdict or 'fixed', body = body or 'Done.', files = files or {} }))
end

-- a.lua as the agent leaves it: two lines added above the comment's.
local MOVED = '-- one\n-- two\n' .. FILE .. '-- end\n'

-- The lines of the loaded buffer of `path` in the repository `top`.
local function buf_lines(top, path)
  return child.lua('return vim.api.nvim_buf_get_lines(vim.fn.bufnr(...), 0, -1, false)', { top .. '/' .. path })
end

-- Loads `path` of `top` in a buffer of its own, not shown.
local function load(top, path) child.lua('vim.fn.bufload(vim.fn.bufadd(...))', { top .. '/' .. path }) end

T['a reply written while the review is open shows its verdict, without R'] = function()
  local top, dir = setup()
  open(top)
  eq({ notes_drawn(), panel()[2] }, { { { 2, 'C1 change · waiting', 'AgentReviewWaiting' } }, '1 waiting' })
  answer(dir, 'C1')
  wait_for('review().threads[1].state == "fixed"')
  eq({ notes_drawn(), panel()[2] }, { { { 2, 'C1 change · fixed', 'AgentReviewDone' } }, '1 replied' })
  eq(notes(), {})
end

T['an open thread window gains the reply'] = function()
  local top, dir = setup()
  open(top)
  child.lua('vim.api.nvim_set_current_win(wins().new)')
  child.api.nvim_win_set_cursor(0, { 2, 0 })
  child.type_keys(',t')
  eq(float(), { 'C1 change request · sent in batch 1', 'Why?' })
  answer(dir, 'C1', 'fixed', 'Renamed.')
  wait_for('#float() > 2')
  eq(float(), { 'C1 change request · sent in batch 1', 'Why?', '', '↳ agent · fixed', 'Renamed.' })
end

T['a replaced reply is seen too; with nothing changed, looks read no reply again'] = function()
  local top, dir = setup()
  open(top)
  answer(dir, 'C1')
  wait_for('review().threads[1].state == "fixed"')
  answer(dir, 'C1', 'refused', 'Not now.')
  wait_for('review().threads[1].state == "refused"')
  child.lua([[
    local reply = require('agent_review.reply')
    local load = reply.load
    _G.reads = 0
    reply.load = function(...) _G.reads = _G.reads + 1 return load(...) end
    _G.from = review().looks
  ]])
  wait_for('review().looks >= _G.from + 3')
  eq(child.lua_get('_G.reads'), 0)
end

T['a review open read-only in a second Neovim shows the reply, and writes nothing'] = function()
  local top, dir = setup()
  -- Another Neovim, alive, holds the lock: this one opens the review read-only.
  H.write(dir .. '/nvim.lock', vim.json.encode({ version = 1, pid = vim.fn.getpid(), token = 'other' }))
  local before = H.read(dir .. '/comments.json')
  open(top)
  eq(child.lua_get('review().read_only'), ('open in another Neovim (process %d)'):format(vim.fn.getpid()))
  answer(dir, 'C1')
  wait_for('review().threads[1].state == "fixed"')
  eq(H.read(dir .. '/comments.json'), before)
end

T['the review has a timer of its own while it is open, and none after its tab closes'] = function()
  local top = setup()
  -- Not vim.uv.walk: on 0.10.0 it ends Neovim with a crash.
  child.lua('_G.timers = {} local new = vim.uv.new_timer vim.uv.new_timer = function() local t = new() table.insert(_G.timers, t) return t end')
  local count = [[
    local n = 0
    for _, t in ipairs(_G.timers) do
      if not t:is_closing() and t:get_repeat() == 100 then n = n + 1 end
    end
    return n
  ]]
  open(top)
  eq(child.lua(count), 1)
  child.cmd('tabclose')
  child.lua('vim.wait(20)')
  eq(child.lua(count), 0)
end

T['control characters in a reply that arrives are written out in the thread window'] = function()
  local top, dir = setup()
  open(top)
  child.lua('vim.api.nvim_set_current_win(wins().new)')
  child.api.nvim_win_set_cursor(0, { 2, 0 })
  child.type_keys(',t')
  answer(dir, 'C1', 'fixed', 'a\27[31mred')
  wait_for('#float() > 2')
  eq(float()[5], 'a^[[31mred')
end

T['the file a reply names is reloaded, and its thread moves with the code'] = function()
  local top, dir = setup()
  open(top)
  H.write(top .. '/a.lua', MOVED)
  answer(dir, 'C1', 'fixed', 'Done.', { 'a.lua' })
  wait_for('review().threads[1].state == "fixed"')
  eq(buf_lines(top, 'a.lua'), vim.split(MOVED, '\n', { trimempty = true }))
  eq({ child.lua_get('review().places.C1'), notes_drawn() },
    { { side = 'new', path = 'a.lua', line = 4, line_end = 4 }, { { 4, 'C1 change · fixed', 'AgentReviewDone' } } })
  eq(notes(), {})
end

T['with noautoread, the file is not reloaded, nothing asks, and a warning names it'] = function()
  local top, dir = setup()
  child.o.autoread = false
  open(top)
  -- A headless Neovim asks nothing; FileChangedShell tells that it checked.
  child.lua('_G.asked = 0 vim.api.nvim_create_autocmd("FileChangedShell", { callback = function() _G.asked = _G.asked + 1 end })')
  H.write(top .. '/a.lua', MOVED)
  answer(dir, 'C1', 'fixed', 'Done.', { 'a.lua' })
  wait_for('#_G.notes > 0')
  child.lua('vim.wait(300)')
  eq(child.lua_get('_G.asked'), 0)
  eq(notes(), { 'agent-review: a.lua changed on disk; not reloaded (noautoread)' })
  eq(buf_lines(top, 'a.lua'), vim.split(FILE .. '-- end\n', '\n', { trimempty = true }))
end

T['guard: with noautoread, R still checks a file the agent changed, and leaves it as it was'] = function()
  local top = setup()
  child.o.autoread = false
  open(top)
  child.lua('_G.asked = 0 vim.api.nvim_create_autocmd("FileChangedShell", { callback = function() _G.asked = _G.asked + 1 end })')
  H.write(top .. '/a.lua', MOVED)
  -- A headless Neovim shows no question here (W11); FileChangedShell tells
  -- that Neovim checked, as it does when it asks.
  child.cmd('AgentReview refresh')
  eq({ child.lua_get('_G.asked') > 0, buf_lines(top, 'a.lua'), child.o.autoread, notes() },
    { true, vim.split(FILE .. '-- end\n', '\n', { trimempty = true }), false, {} })
end

T['of the other files a reply names, a clean one is reloaded, one with unsaved text is not'] = function()
  local top, dir = setup()
  open(top)
  load(top, 'b.lua')
  load(top, 'c.lua')
  child.lua('vim.api.nvim_buf_set_lines(vim.fn.bufnr(...), 0, -1, false, { "mine" })', { top .. '/c.lua' })
  H.write(top .. '/b.lua', 'b = 2\n')
  H.write(top .. '/c.lua', 'c = 2\n')
  answer(dir, 'C1', 'fixed', 'Done.', { 'a.lua', 'b.lua', 'c.lua' })
  wait_for('#_G.notes > 0')
  eq(notes(), { 'agent-review: the agent changed c.lua, which has unsaved text here; it was not reloaded' })
  eq({ buf_lines(top, 'b.lua'), buf_lines(top, 'c.lua') }, { { 'b = 2' }, { 'mine' } })
end

T['a deleted file a reply names is not checked: no E211'] = function()
  local top, dir = setup()
  open(top)
  load(top, 'b.lua')
  vim.fn.delete(top .. '/b.lua')
  answer(dir, 'C1', 'fixed', 'Done.', { 'b.lua' })
  wait_for('review().threads[1].state == "fixed"')
  child.lua('vim.wait(300)')
  eq({ child.lua('return vim.fn.execute("messages"):find("E211") ~= nil'), buf_lines(top, 'b.lua') }, { false, { 'b = 1' } })
end

T['with noautoread and unsaved text, both are told on one line'] = function()
  local top, dir = setup()
  child.o.autoread = false
  open(top)
  load(top, 'c.lua')
  child.lua('vim.api.nvim_buf_set_lines(vim.fn.bufnr(...), 0, -1, false, { "mine" })', { top .. '/c.lua' })
  H.write(top .. '/a.lua', MOVED)
  answer(dir, 'C1', 'fixed', 'Done.', { 'a.lua', 'c.lua' })
  wait_for('#_G.notes > 0')
  eq(notes(), { 'agent-review: the agent changed c.lua, which has unsaved text here; it was not reloaded; '
    .. 'a.lua changed on disk; not reloaded (noautoread)' })
end

T['a reply read first by something else still has its files reloaded'] = function()
  local top, dir = setup()
  open(top)
  load(top, 'b.lua')
  H.write(top .. '/b.lua', 'b = 2\n')
  -- The reply and a refresh in one go: the refresh reads it before a look.
  child.lua([[
    local dir = ...
    assert(require('agent_review.reply').write(dir, { comment = 'C1', verdict = 'fixed', body = 'Done.', files = { 'b.lua' } }))
    require('agent_review.ui.layout').refresh(review())
  ]], { dir })
  wait_for('vim.api.nvim_buf_get_lines(vim.fn.bufnr("b.lua"), 0, -1, false)[1] == "b = 2"')
end

T['an open thread window stays on its thread when the reload moved it off the line'] = function()
  local top, dir = setup()
  open(top)
  child.lua('vim.api.nvim_set_current_win(wins().new)')
  child.api.nvim_win_set_cursor(0, { 2, 0 })
  child.type_keys(',t')
  H.write(top .. '/a.lua', MOVED)
  answer(dir, 'C1', 'fixed', 'Moved.', { 'a.lua' })
  wait_for('review().places.C1.line == 4')
  child.lua('vim.wait(250)')
  eq(float(), { 'C1 change request · sent in batch 1', 'Why?', '', '↳ agent · fixed · a.lua', 'Moved.' })
end

T['a reply whose --at names another loaded file: that file is reloaded, and the thread goes there'] = function()
  local top, dir = setup()
  open(top)
  load(top, 'b.lua')
  H.write(top .. '/b.lua', 'b = 2\nlocal b = 2\n')
  local lines = { 'b = 2', 'local b = 2' }
  assert(reply.write(dir, {
    comment = 'C1', verdict = 'fixed', body = 'Moved.', files = {},
    location = { path = 'b.lua', line = 2, line_end = 2, fingerprint = anchor.fingerprint(lines) },
  }))
  wait_for('review().threads[1].state == "fixed"')
  eq({ buf_lines(top, 'b.lua'), child.lua_get('review().places.C1') },
    { lines, { side = 'new', path = 'b.lua', line = 2, line_end = 2 } })
end

T['a reply naming a new file: the panel lists it, and the file shown stays'] = function()
  local top, dir = setup()
  open(top)
  H.write(top .. '/d.lua', 'd = 1\n')
  answer(dir, 'C1', 'fixed', 'Added d.lua.', { 'd.lua' })
  wait_for('vim.tbl_contains(panel(), "A d.lua")')
  eq(child.lua_get('review().row.path'), 'a.lua')
end

-- A repository whose a.lua is committed as FILE, and changed and staged, and
-- a staged session; returns its top folder.
local function staged_setup(top)
  top = top or H.repo()
  H.write(top .. '/a.lua', FILE)
  H.commit_all(top)
  H.write(top .. '/a.lua', FILE .. '-- end\n')
  H.git(top, 'add', 'a.lua')
  local git = require('agent_review.git')
  assert(require('agent_review.session').create(top, {
    mode = 'staged', base_commit = git.base_commit(top, 'staged'), files = {},
  }))
  return top
end

local function new_side() return child.lua('return vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(wins().new), 0, -1, false)') end

T['in a staged review, git add of a changed file: the new side shows the new staged copy'] = function()
  local top = staged_setup()
  open(top)
  eq(new_side(), vim.split(FILE .. '-- end\n', '\n', { trimempty = true }))
  H.write(top .. '/a.lua', MOVED)
  H.git(top, 'add', 'a.lua')
  wait_for('vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(wins().new), 0, -1, false)[1] == "-- one"')
  eq(new_side(), vim.split(MOVED, '\n', { trimempty = true }))
  -- The diff was drawn again: the two lines added show as added.
  eq(child.lua('return vim.api.nvim_win_call(wins().new, function() return vim.fn.synIDattr(vim.fn.diff_hlID(1, 1), "name") end)'), 'DiffAdd')
end

T['in a staged review, a newly staged file appears in the panel; the file shown stays'] = function()
  local top = staged_setup()
  open(top)
  H.write(top .. '/e.lua', 'e = 1\n')
  H.git(top, 'add', 'e.lua')
  wait_for('vim.tbl_contains(panel(), "A e.lua")')
  eq(child.lua_get('review().row.path'), 'a.lua')
end

T['in a staged review, the file shown, unstaged, leaves the panel and stays shown'] = function()
  local top = staged_setup()
  open(top)
  H.git(top, 'reset', '-q', 'a.lua')
  wait_for('not vim.tbl_contains(panel(), "M a.lua")')
  eq({ child.lua_get('review().row.path'), new_side()[5] }, { 'a.lua', '-- end' })
end

T['in a linked worktree, its index is found and watched; a relative path is joined to the top folder'] = function()
  local main = H.repo()
  H.write(main .. '/x', 'x\n')
  H.commit_all(main)
  local tree = vim.uv.fs_realpath(H.tmpdir()) .. '/wt'
  H.git(main, 'worktree', 'add', '-q', '-b', 'side', tree)
  local git = require('agent_review.git')
  eq(git.index_path(main), main .. '/.git/index')
  eq(git.index_path(tree), main .. '/.git/worktrees/wt/index')
  staged_setup(tree)
  open(tree)
  H.write(tree .. '/a.lua', MOVED)
  H.git(tree, 'add', 'a.lua')
  wait_for('vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(wins().new), 0, -1, false)[1] == "-- one"')
end

T['in a staged review, a thread is placed against the new staged copy'] = function()
  local top = staged_setup()
  local dir = vim.fs.dirname(vim.fn.glob(top .. '/.agent-review/*/session.json'))
  local at = anchor.capture(vim.split(FILE .. '-- end\n', '\n', { trimempty = true }), 2, 2)
  assert(store.add(dir, {
    kind = 'change', body = 'Why?', side = 'new', path = 'a.lua',
    line = at.line, line_end = at.line_end, anchor = at.anchor, fingerprint = at.fingerprint,
  }))
  H.send(dir, { 'C1' })
  open(top)
  H.write(top .. '/a.lua', MOVED)
  H.git(top, 'add', 'a.lua')
  wait_for('review().places.C1.line == 4')
  eq(notes_drawn(), { { 4, 'C1 change · waiting', 'AgentReviewWaiting' } })
end

T['in a staged review, the file shown deleted and staged is shown afresh as deleted'] = function()
  local top = staged_setup()
  open(top)
  H.git(top, 'rm', '-q', '-f', 'a.lua')
  wait_for('review().row.status == "deleted"')
  -- The old side alone, its bar saying why.
  eq({ child.lua_get('review().hidden'), vim.endswith(child.lua_get('vim.wo[wins().old].winbar'), ' · deleted'), notes() },
    { 'new', true, {} })
end

T['a staged review in a tab not shown hides the new side of a file staged as deleted, and the tab stays'] = function()
  local top = staged_setup()
  open(top)
  local dir = vim.fs.dirname(vim.fn.glob(top .. '/.agent-review/*/session.json'))
  child.cmd('tabfirst')
  H.git(top, 'rm', '-q', '-f', 'a.lua')
  local find = 'require("agent_review.ui.layout").find(' .. vim.inspect(dir) .. ')'
  wait_for(find .. '.row.status == "deleted"')
  eq(child.lua([[
    local r, tab = ]] .. find .. [[, vim.api.nvim_get_current_tabpage()
    local wins = vim.tbl_filter(function(win) return vim.api.nvim_win_get_config(win).relative == '' end,
      vim.api.nvim_tabpage_list_wins(r.tab))
    return { vim.api.nvim_tabpage_get_number(tab), r.hidden, #wins, vim.endswith(vim.wo[r.old_win].winbar, ' · deleted') }
  ]]), { 1, 'new', 2, true })
  eq(notes(), {})
end

T['in a staged review, the file shown turned binary stays as it was'] = function()
  local top = staged_setup()
  open(top)
  H.write(top .. '/a.lua', 'x\0y\n')
  H.git(top, 'add', 'a.lua')
  wait_for('vim.tbl_contains(panel(), "M a.lua  binary")')
  eq({ new_side()[5], notes() }, { '-- end', {} })
end

T['a file staged while the review opens is listed at the first look'] = function()
  local top = staged_setup()
  H.write(top .. '/e.lua', 'e = 1\n')
  -- Staged just after the review asked git for its files.
  child.lua([[
    local git = require('agent_review.git')
    local changed = git.changed_files
    local once = false
    git.changed_files = function(top, ...)
      local rows, err = changed(top, ...)
      if not once then
        once = true
        vim.system({ 'git', '-C', top, 'add', 'e.lua' }):wait()
      end
      return rows, err
    end
  ]])
  open(top)
  eq(vim.tbl_contains(panel(), 'A e.lua'), false)
  wait_for('vim.tbl_contains(panel(), "A e.lua")')
end

T['guard: a working-tree review does not watch the index'] = function()
  local top = setup()
  open(top)
  child.lua([[
    local git = require('agent_review.git')
    local changed = git.changed_files
    _G.asked = 0
    git.changed_files = function(...) _G.asked = _G.asked + 1 return changed(...) end
    _G.from = review().looks
  ]])
  H.git(top, 'add', 'a.lua')
  wait_for('review().looks >= _G.from + 3')
  eq(child.lua_get('_G.asked'), 0)
end

T['a reply leaves the panel\'s cursor on its file'] = function()
  local top, dir = setup()
  H.write(top .. '/c.lua', 'c = 2\n')
  open(top)
  child.lua('vim.api.nvim_set_current_win(wins().panel) vim.api.nvim_win_set_cursor(0, { 5, 2 })')
  eq(child.lua('return vim.api.nvim_get_current_line()'), 'M c.lua')
  -- A file comes in above the cursor, named by the reply.
  H.write(top .. '/b.lua', 'b = 2\n')
  answer(dir, 'C1', 'fixed', 'Changed b.lua.', { 'b.lua' })
  wait_for('vim.tbl_contains(panel(), "M b.lua")')
  eq(child.lua('return { vim.api.nvim_get_current_line(), vim.api.nvim_win_get_cursor(0)[2], review().row.path }'),
    { 'M c.lua', 2, 'a.lua' })
end

T['a closed folder stays closed when a reply comes in'] = function()
  local top, dir = setup()
  H.write(top .. '/d/e.lua', 'e = 1\n')
  open(top)
  child.lua('vim.api.nvim_set_current_win(wins().panel) vim.api.nvim_win_set_cursor(0, { 4, 0 })')
  eq(child.lua('return vim.api.nvim_get_current_line()'), '▾ d/')
  child.type_keys('<CR>')
  eq(vim.list_slice(panel(), 4, 5), { '▸ d/', 'M a.lua  ↑1' })
  H.write(top .. '/b.lua', 'b = 2\n')
  answer(dir, 'C1', 'fixed', 'Changed b.lua.', { 'b.lua' })
  wait_for('vim.tbl_contains(panel(), "M b.lua")')
  eq(vim.list_slice(panel(), 4, 6)[1], '▸ d/')
end

return T
