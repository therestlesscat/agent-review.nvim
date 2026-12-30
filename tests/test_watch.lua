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
      -- Wide enough for the sides beside each other.
      child.o.columns, child.o.lines = 200, 40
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

-- Has a reply to C1 written during the child's next look, or its open. Its
-- temporary file comes between the look's two first steps, the folder's
-- signature and the list of temporary files, and the child's land() renames
-- it. The time of the folder is the same after each, as when the clock that
-- sets it stands still. _G.read is whether the replies were read.
local function write_halfway(dir)
  local replies, rename = dir .. '/replies', vim.uv.fs_rename
  local from, to
  vim.uv.fs_rename = function(a, b) from, to = a, b return true end
  local ok, err = pcall(answer, dir, 'C1')
  vim.uv.fs_rename = rename
  assert(ok, err)
  assert(vim.uv.fs_rename(from, dir .. '/reply'))
  assert(vim.uv.fs_utime(replies, 1e9, 1e9))
  child.lua([[
    local replies, held, from, to = ...
    local function step(a, b)
      if not vim.uv.fs_stat(a) then return end
      assert(vim.uv.fs_rename(a, b))
      assert(vim.uv.fs_utime(replies, 1e9, 1e9))
    end
    function _G.land() step(from, to) end
    -- Has `fn` run after each call of `module`[name], and `before` before it.
    function _G.hook(module, name, fn, before)
      local call = require(module)[name]
      require(module)[name] = call and function(...)
        if before then before() end
        local a, b = call(...)
        fn()
        return a, b
      end
    end
    for _, name in ipairs({ 'signature', 'unfinished' }) do
      hook('agent_review.ui.watch', name, function() step(held, from) end)
    end
    hook('agent_review.reply', 'load', function() _G.read = true end)
  ]], { replies, dir .. '/reply', from, to })
end

T['a reply that lands right after a look read the replies shows, though the time of its folder stays'] = function()
  local top, dir = setup()
  open(top)
  child.lua('review().looking = true')
  write_halfway(dir)
  child.lua([[
    hook('agent_review.reply', 'load', land)
    review().looking = false
  ]])
  wait_for('review().threads[1].state == "fixed"')
end

T['a reply that lands right after the review opened shows, though the time of its folder stays'] = function()
  local top, dir = setup()
  write_halfway(dir)
  child.fn.chdir(top)
  -- Before a list made after the replies are read, which would not see it.
  child.lua([[
    hook('agent_review.ui.watch', 'unfinished', function() end, function() if _G.read then land() end end)
    vim.cmd('AgentReview open')
    land()
  ]])
  wait_for('review().threads[1].state == "fixed"')
end

T['the temporary files are found in a folder with the name of a variable in its path'] = function()
  local folder = H.tmpdir() .. '/a$HOME'
  H.write(folder .. '/C1.json.1.tmp', '{')
  H.write(folder .. '/C1.json', '{}')
  local unfinished = require('agent_review.ui.watch').unfinished
  eq({ unfinished(folder), unfinished(folder .. '/none') }, { 'C1.json.1.tmp', '' })
end

T['a first reply that lands right after a look met its folder empty shows, though the time of the folder stays'] = function()
  local top, dir = setup()
  open(top)
  local replies = dir .. '/replies'
  child.lua([[
    assert(vim.uv.fs_mkdir(..., 493))
    assert(vim.uv.fs_utime(..., 1e9, 1e9))
    _G.from = review().looks
  ]], { replies })
  wait_for('review().looks > _G.from')
  child.lua('review().looking = true')
  answer(dir, 'C1')
  assert(vim.uv.fs_utime(replies, 1e9, 1e9))
  child.lua('review().looking = false')
  wait_for('review().threads[1].state == "fixed"')
end

T['a temporary file left behind does not have the replies read at every look'] = function()
  local top, dir = setup()
  open(top)
  answer(dir, 'C1')
  wait_for('review().threads[1].state == "fixed"')
  H.write(dir .. '/replies/C1.json.1.tmp', '{')
  child.lua('_G.from = review().looks')
  wait_for('review().looks >= _G.from + 3')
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

-- Neovim 0.13 also checks a loaded file by itself when it changes on disk, and
-- reloads it, ahead of the review now and then. Called before the review opens,
-- which loads the files, so that only the review checks them.
local function unwatched()
  if child.fn.has('nvim-0.13') == 1 then child.api.nvim_del_augroup_by_name('nvim.autoread') end
end

-- From now on, each `event` (BufReadPre when nil) in the child runs an
-- autocommand that fails.
local function failing(event)
  child.lua([[vim.api.nvim_create_autocmd(..., { callback = function() error('oops') end })]], { event or 'BufReadPre' })
end

-- The lines of `path` of `top` in its buffer, and whether it is read-only.
local function state(top, path) return { buf_lines(top, path), child.fn.getbufvar(top .. '/' .. path, '&readonly') } end

-- The same, when the buffer holds the file as the agent left it.
local RELOADED = { vim.split(MOVED, '\n', { trimempty = true }), 0 }

T['a BufReadPre autocommand that fails: a reply still reloads its file'] = function()
  local top, dir = setup()
  unwatched()
  open(top)
  failing()
  H.write(top .. '/a.lua', MOVED)
  answer(dir, 'C1', 'fixed', 'Done.', { 'a.lua' })
  wait_for('review().threads[1].state == "fixed"')
  eq(state(top, 'a.lua'), RELOADED)
end

T['an autocommand that fails: a refresh still reloads the file shown'] = MiniTest.new_set({
  parametrize = { { 'BufReadPre' }, { 'BufReadPost' }, { 'FileType' } },
})
T['an autocommand that fails: a refresh still reloads the file shown']['on'] = function(event)
  local top, dir = setup()
  vim.uv.fs_unlink(dir .. '/comments.json')
  unwatched()
  open(top)
  failing(event)
  child.cmd('autocmd BufReadPost * echomsg "from another"')
  H.write(top .. '/a.lua', MOVED)
  child.cmd('AgentReview refresh')
  eq(state(top, 'a.lua'), RELOADED)
  eq(child.fn.execute('messages'):find('from another', 1, true) ~= nil, true)
end

T['a BufReadPre autocommand that throws: a file is still reloaded, its comment with it'] = MiniTest.new_set({
  parametrize = { { 'reply' }, { 'refresh' } },
})
T['a BufReadPre autocommand that throws: a file is still reloaded, its comment with it']['by a'] = function(by)
  local top, dir = setup()
  unwatched()
  open(top)
  child.cmd('autocmd BufReadPre * throw "oops"')
  H.write(top .. '/a.lua', MOVED)
  if by == 'reply' then answer(dir, 'C1', 'fixed', 'Done.', { 'a.lua' }) else child.cmd('AgentReview refresh') end
  wait_for('review().places.C1.line == 4')
  child.lua('vim.wait(50)')
  eq({ state(top, 'a.lua'), notes_drawn()[1][1] }, { RELOADED, 4 })
end

T['a BufReadPre autocommand that fails: a file the user made read-only is reloaded, and stays so'] = function()
  local top = setup()
  unwatched()
  open(top)
  child.fn.setbufvar(top .. '/a.lua', '&readonly', 1)
  failing()
  H.write(top .. '/a.lua', MOVED)
  child.cmd('AgentReview refresh')
  eq(state(top, 'a.lua'), { RELOADED[1], 1 })
end

T['a BufReadPre autocommand that fails: a refresh still reloads a commented file not shown'] = function()
  local top = setup()
  H.write(top .. '/b.lua', 'b = 2\n')
  unwatched()
  open(top)
  child.lua('vim.api.nvim_set_current_win(wins().new)')
  child.type_keys(',]')
  eq(child.lua_get('review().row.path'), 'b.lua')
  failing()
  H.write(top .. '/a.lua', MOVED)
  child.cmd('AgentReview refresh')
  eq({ child.lua_get('review().row.path'), state(top, 'a.lua') }, { 'b.lua', RELOADED })
end

-- Reloads `path` of `top` as Neovim 0.13's file watcher does, or any Lua code that runs :checktime.
local function reload_elsewhere(top, path)
  -- A time of its own: :checktime does not see a second write in one tick of
  -- the clock.
  local at = os.time() + 2
  vim.uv.fs_utime(top .. '/' .. path, at, at)
  child.lua('pcall(vim.cmd.checktime, vim.fn.bufnr(...))', { top .. '/' .. path })
end

-- As `failing`, with an error of Vimscript's :throw when `how` is 'throw'.
local function failing_by(event, how)
  if how == 'throw' then child.cmd('autocmd ' .. event .. ' * throw "oops"') else failing(event) end
end

-- Only the looks a case asks for: none comes by itself.
local function no_looks() child.lua('require("agent-review").setup({ poll_interval_ms = 60000 })') end

T['a reload that is not the review\'s and fails: the file and its comment are right at the next look'] = MiniTest.new_set({
  parametrize = { { 'BufReadPre' }, { 'BufReadPost' }, { 'FileType' }, { 'BufReadPre', 'throw' }, { 'BufReadPost', 'throw' } },
})
T['a reload that is not the review\'s and fails: the file and its comment are right at the next look']['on'] = function(event, how)
  local top = setup()
  unwatched()
  open(top)
  failing_by(event, how)
  H.write(top .. '/a.lua', MOVED)
  reload_elsewhere(top, 'a.lua')
  child.lua('vim.wait(250)')
  eq({ state(top, 'a.lua'), child.lua_get('review().places.C1.line'), notes_drawn()[1][1] }, { RELOADED, 4, 4 })
  eq(notes(), {})
end

T['a reload that is not the review\'s and fails: :w right after it keeps the agent\'s change'] = MiniTest.new_set({
  parametrize = { { 'BufReadPost' }, { 'FileType' } },
})
T['a reload that is not the review\'s and fails: :w right after it keeps the agent\'s change']['on'] = function(event)
  no_looks()
  local top = setup()
  unwatched()
  -- As in a user's configuration, before the review's own autocommands, and the
  -- file opened by typing: Neovim then lets :w write it.
  failing(event)
  child.fn.chdir(top)
  child.api.nvim_input(':silent! edit a.lua<CR>')
  wait_for('vim.fn.expand("%:t") == "a.lua"')
  pcall(child.cmd, 'AgentReview open')
  H.write(top .. '/a.lua', MOVED)
  reload_elsewhere(top, 'a.lua')
  child.lua('vim.api.nvim_set_current_win(wins().new) pcall(vim.cmd, "silent write")')
  eq(H.read(top .. '/a.lua'), MOVED)
end

T['a reload that is not the review\'s and fails: a refresh brings the agent\'s text, before any look'] = function()
  no_looks()
  local top = setup()
  unwatched()
  -- Before the review's own autocommands, as in a user's configuration.
  failing()
  open(top)
  H.write(top .. '/a.lua', MOVED)
  reload_elsewhere(top, 'a.lua')
  child.lua('vim.wait(50)')
  child.cmd('AgentReview refresh')
  eq({ state(top, 'a.lua'), child.lua_get('review().places.C1.line') }, { RELOADED, 4 })
end

T['a reload that failed before the review opened: the review opens with the agent\'s text'] = MiniTest.new_set({
  parametrize = { { 'BufReadPre' }, { 'BufReadPost' } },
})
T['a reload that failed before the review opened: the review opens with the agent\'s text']['on'] = function(event)
  no_looks()
  local top, dir = setup()
  vim.uv.fs_unlink(dir .. '/comments.json')
  unwatched()
  child.fn.chdir(top)
  child.cmd('edit a.lua')
  failing(event)
  H.write(top .. '/a.lua', MOVED)
  reload_elsewhere(top, 'a.lua')
  child.cmd('AgentReview open')
  eq({ state(top, 'a.lua'), child.lua('return vim.api.nvim_win_get_cursor(wins().new)[1]') }, { RELOADED, 1 })
end

T['a reload that is not the review\'s and fails: a loaded file with no comment, not shown, is right too'] = MiniTest.new_set({
  parametrize = { { 'c = 1\n', 'new\nc = 1\n' }, { '', 'new\n' }, { 'c = 1\n', '' } },
})
T['a reload that is not the review\'s and fails: a loaded file with no comment, not shown, is right too']['from'] = function(before, after)
  local top = setup()
  H.write(top .. '/c.lua', before)
  unwatched()
  open(top)
  load(top, 'c.lua')
  child.lua('vim.wait(250)')
  failing()
  H.write(top .. '/c.lua', after)
  reload_elsewhere(top, 'c.lua')
  child.lua('vim.wait(250)')
  eq(state(top, 'c.lua'), { vim.split(after, '\n', { trimempty = after ~= '' }), 0 })
end

T['Neovim 0.13\'s own reload that fails: the agent\'s text comes with no reply'] = function()
  if child.fn.has('nvim-0.13') == 0 then return MiniTest.skip('this Neovim does not watch files') end
  local top = setup()
  open(top)
  failing('BufReadPost')
  H.write(top .. '/a.lua', MOVED)
  wait_for('review().places.C1.line == 4')
  eq(state(top, 'a.lua'), RELOADED)
end

T['a reload that is not the review\'s and fails: a file the user made read-only stays so'] = MiniTest.new_set({
  parametrize = { { 'BufReadPre' }, { 'BufReadPost' } },
})
T['a reload that is not the review\'s and fails: a file the user made read-only stays so']['on'] = function(event)
  local top = setup()
  unwatched()
  open(top)
  child.fn.setbufvar(top .. '/a.lua', '&readonly', 1)
  child.lua('vim.wait(250)')
  failing(event)
  H.write(top .. '/a.lua', MOVED)
  reload_elsewhere(top, 'a.lua')
  child.lua('vim.wait(250)')
  eq(state(top, 'a.lua'), { RELOADED[1], 1 })
end

T['a reload that is not the review\'s and fails: a file that cannot be read for a while is right once it can'] = function()
  local top = setup()
  MiniTest.finally(function() vim.uv.fs_chmod(top .. '/a.lua', 420) end)
  unwatched()
  open(top)
  failing('BufReadPost')
  H.write(top .. '/a.lua', MOVED)
  child.lua('pcall(vim.cmd.checktime, vim.fn.bufnr(...)) vim.uv.fs_chmod(..., 0) vim.wait(250)', { top .. '/a.lua' })
  local before = #buf_lines(top, 'a.lua')
  vim.uv.fs_chmod(top .. '/a.lua', 420)
  child.lua('vim.wait(250)')
  eq({ before, state(top, 'a.lua') }, { 7, RELOADED })
end

T['guard: a reload that is not the review\'s and fails: text typed since stays'] = function()
  local top = setup()
  unwatched()
  open(top)
  failing('BufReadPost')
  H.write(top .. '/a.lua', MOVED)
  child.lua([[local buf = vim.fn.bufnr(...)
    pcall(vim.cmd.checktime, buf)
    vim.api.nvim_buf_set_lines(buf, 0, 1, false, { 'typed' })
    vim.wait(250)]], { top .. '/a.lua' })
  child.cmd('AgentReview refresh')
  eq(buf_lines(top, 'a.lua'), { 'typed', 'local b = 2', 'local c = 3', 'local d = 4', '-- end', '', '' })
end

T['a reload that is not the review\'s and fails: right too when the file was saved just before'] = function()
  no_looks()
  local top = setup()
  unwatched()
  failing()
  open(top)
  child.lua('vim.api.nvim_set_current_win(wins().new)')
  child.fn.setline(1, 'mine')
  child.cmd('silent write')
  H.write(top .. '/a.lua', MOVED)
  reload_elsewhere(top, 'a.lua')
  child.cmd('AgentReview refresh')
  eq(state(top, 'a.lua'), RELOADED)
end

T['a reload that is not the review\'s and fails: right too when the buffer was written to another file since'] = function()
  no_looks()
  local top = setup()
  unwatched()
  failing()
  open(top)
  H.write(top .. '/a.lua', MOVED)
  reload_elsewhere(top, 'a.lua')
  child.lua('vim.api.nvim_set_current_win(wins().new)')
  child.cmd('silent write other.lua')
  child.cmd('AgentReview refresh')
  eq(state(top, 'a.lua'), RELOADED)
end

T['a reload that failed after the text changed, between two reviews: the second opens with the agent\'s text'] = function()
  no_looks()
  local top = setup()
  unwatched()
  open(top)
  child.cmd('AgentReview close')
  child.cmd('edit ' .. top .. '/a.lua')
  child.fn.setline(1, 'mine')
  child.cmd('silent write')
  failing('BufReadPost')
  H.write(top .. '/a.lua', MOVED)
  reload_elsewhere(top, 'a.lua')
  child.cmd('AgentReview open')
  eq(state(top, 'a.lua'), RELOADED)
end

T['a reload that is not the review\'s and fails: right after a mapping that waited for a key, which gets it'] = function()
  local top = setup()
  unwatched()
  failing()
  open(top)
  child.lua('vim.api.nvim_set_current_win(wins().panel)')
  child.lua([[vim.keymap.set('n', 'gz', function() _G.got = { pcall(vim.fn.getcharstr) } return '' end, { expr = true })]])
  H.write(top .. '/a.lua', MOVED)
  reload_elsewhere(top, 'a.lua')
  -- Until its key comes, Neovim lets no text change.
  child.api.nvim_input('gz')
  vim.uv.sleep(350)
  child.api.nvim_input('x')
  wait_for('_G.got ~= nil')
  child.lua('vim.wait(250)')
  eq({ child.lua_get('_G.got'), state(top, 'a.lua') }, { { true, 'x' }, RELOADED })
end

T['a reload that is not the review\'s and fails: the encoding and line ends the user chose, the view and an unlisted buffer stay'] = function()
  local top, lines = setup(), {}
  -- "Привет" in cp1251, which Neovim takes for latin1 by itself.
  for i = 1, 100 do lines[i] = '\207\240\232\226\229\242 ' .. i end
  H.write(top .. '/n.txt', table.concat(lines, '\r\n') .. '\r\n')
  unwatched()
  open(top)
  child.cmd('tabnew')
  child.cmd('edit ++enc=cp1251 ++ff=unix ' .. top .. '/n.txt')
  child.lua('vim.bo.buflisted = false vim.fn.winrestview({ topline = 40, lnum = 45 }) vim.cmd.redraw() vim.wait(250)')
  child.cmd('autocmd BufReadPost * throw "oops"')
  lines[1] = 'new'
  H.write(top .. '/n.txt', table.concat(lines, '\r\n') .. '\r\n')
  reload_elsewhere(top, 'n.txt')
  child.lua('vim.wait(250)')
  eq({ child.fn.getline(1), child.fn.getline(2), child.bo.buflisted, child.fn.line('w0'), child.fn.line('.') },
    { 'new\r', 'Привет 2\r', false, 40, 45 })
end

-- What a failed reload also leaves: two empty lines at the end.
for _, event in ipairs({ 'FileChangedShell', 'FileChangedShellPost' }) do
  for _, why in ipairs({ 'unsaved text', 'noautoread' }) do
    T['guard: a ' .. event .. ' autocommand that fails: text that ends in two empty lines stays, with ' .. why] = function()
      local top = setup()
      H.write(top .. '/a.lua', FILE .. '\n\n')
      child.o.autoread = why ~= 'noautoread'
      unwatched()
      open(top)
      if why == 'unsaved text' then child.fn.setbufline(top .. '/a.lua', 1, 'unsaved') end
      failing(event)
      H.write(top .. '/a.lua', MOVED)
      local before = buf_lines(top, 'a.lua')
      child.lua([[pcall(vim.cmd, 'AgentReview refresh')]])
      eq(buf_lines(top, 'a.lua'), before)
    end
  end
end

T['guard: a FileChangedShell autocommand that changes the buffer, then fails: unsaved text stays'] = MiniTest.new_set({
  parametrize = {
    { 'vim.bo[...].readonly = true', { 'typed', '', '' }, { 'typed', '', '' } },
    { 'vim.bo[...].readonly = true', { '' }, { '' } },
    { 'vim.api.nvim_buf_set_lines(..., -1, -1, false, { "", "" })', { 'typed' }, { 'typed', '', '' } },
  },
})
T['guard: a FileChangedShell autocommand that changes the buffer, then fails: unsaved text stays']['by'] = function(change, typed, want)
  local top = setup()
  unwatched()
  open(top)
  child.lua('vim.api.nvim_buf_set_lines(vim.fn.bufnr(...), 0, -1, false, select(2, ...))', { top .. '/a.lua', typed })
  child.lua([[local change = loadstring(...)
    vim.api.nvim_create_autocmd('FileChangedShell', { callback = function(event)
      change(event.buf)
      error('oops')
    end })]], { change })
  H.write(top .. '/a.lua', MOVED)
  child.lua([[pcall(vim.cmd, 'AgentReview refresh')]])
  eq({ buf_lines(top, 'a.lua'), child.fn.getbufvar(top .. '/a.lua', '&modified') }, { want, 1 })
end

T['guard: unsaved text that ends in two empty lines stays as a review opens'] = function()
  local top = setup()
  unwatched()
  child.cmd('edit ' .. top .. '/a.lua')
  child.fn.append(5, { 'unsaved', '', '' })
  child.fn.chdir(top)
  child.cmd('AgentReview open')
  child.lua('vim.wait(250)')
  eq({ vim.list_slice(buf_lines(top, 'a.lua'), 6), child.fn.getbufvar(top .. '/a.lua', '&modified') }, { { 'unsaved', '', '' }, 1 })
end

T['guard: a file in latin1 that ends in two empty lines is not read again after a save, and keeps its folds'] = function()
  local top = setup()
  H.write(top .. '/n.txt', '\233\ntwo\nthree\n\n\n')
  unwatched()
  open(top)
  child.cmd('tabnew')
  child.cmd('edit ' .. top .. '/n.txt')
  child.lua('vim.wait(250)')
  child.cmd('let g:reads = 0 | autocmd BufReadPost n.txt let g:reads += 1')
  child.cmd('setlocal foldmethod=manual | 1,2fold')
  child.fn.setline(3, 'edited')
  child.cmd('silent write')
  child.lua('vim.wait(250)')
  eq({ child.g.reads, child.fn.foldclosed(1) }, { 0, 1 })
end

T['guard: a file in latin1 that ends in two empty lines, made read-only: it stays so, and is not read again'] = MiniTest.new_set({
  parametrize = { { 'once' }, { 'after each read' } },
})
T['guard: a file in latin1 that ends in two empty lines, made read-only: it stays so, and is not read again']['by'] = function(when)
  local top = setup()
  H.write(top .. '/n.txt', '\233\ntwo\n\n\n')
  unwatched()
  open(top)
  child.cmd('edit ' .. top .. '/n.txt')
  child.lua('vim.wait(250)')
  -- It stops at the twentieth read, or a review that goes on reading never ends.
  child.lua([[
    local when, buf = ..., vim.api.nvim_get_current_buf()
    _G.reads = 0
    local function readonly() vim.bo[buf].readonly = true end
    vim.api.nvim_create_autocmd('BufReadPost', { buffer = buf, callback = function()
      _G.reads = _G.reads + 1
      if when ~= 'once' and _G.reads < 20 then vim.schedule(readonly) end
    end })
    readonly()
  ]], { when })
  child.lua('vim.wait(250)')
  eq({ child.lua_get('_G.reads'), child.bo.readonly }, { 0, true })
end

T['guard: a file in latin1 with unsaved text as the review opened: its first save does not read it again'] = function()
  local top = setup()
  H.write(top .. '/n.txt', '\233\ntwo\nthree\n\n\n')
  unwatched()
  child.fn.chdir(top)
  child.cmd('edit n.txt')
  child.cmd('setlocal foldmethod=manual | 1,2fold')
  child.fn.setline(3, 'edited')
  child.cmd('AgentReview open')
  child.cmd('let g:reads = 0 | autocmd BufReadPost n.txt let g:reads += 1')
  child.cmd('tabprevious | silent write')
  child.lua('vim.wait(250)')
  eq({ child.fn.expand('%:t'), child.g.reads, child.fn.foldclosed(1) }, { 'n.txt', 0, 1 })
end

T['guard: a file that an autocommand shows with no text of its own, such as a picture, stays so'] = MiniTest.new_set({
  parametrize = { { 'before', '' }, { 'after', '' }, { 'before', 'readonly' } },
})
T['guard: a file that an autocommand shows with no text of its own, such as a picture, stays so']['opened'] = function(when, readonly)
  local top = setup()
  H.write(top .. '/p.png', 'PNG\nbytes\n')
  child.cmd('let g:reads = 0 | autocmd BufReadCmd *.png let g:reads += 1 | setlocal nomodified ' .. readonly)
  if when == 'before' then load(top, 'p.png') end
  open(top)
  if when == 'after' then load(top, 'p.png') end
  child.lua('vim.wait(450)')
  -- Read-only and empty is also what a failed reload leaves: once more, then no more.
  eq({ buf_lines(top, 'p.png'), child.g.reads <= (readonly == '' and 1 or 2) }, { { '' }, true })
end

T['guard: an empty buffer that Lua code named as a file, and has not filled, stays empty'] = function()
  local top = setup()
  open(top)
  child.lua([[_G.buf = vim.api.nvim_create_buf(true, false) vim.api.nvim_buf_set_name(_G.buf, ...) vim.wait(250)]], { top .. '/c.lua' })
  eq(child.lua('return vim.api.nvim_buf_get_lines(_G.buf, 0, -1, false)'), { '' })
end

T['an autocommand that closes the file\'s buffer as it is read again gives no error'] = function()
  local top = setup()
  unwatched()
  open(top)
  load(top, 'c.lua')
  child.lua('vim.wait(250)')
  child.lua([[_G.reads = 0
    vim.api.nvim_create_autocmd('BufReadPost', { pattern = 'c.lua', callback = function(event)
      _G.reads = _G.reads + 1
      if _G.reads == 2 then vim.cmd('bwipeout! ' .. event.buf) end
      error('oops')
    end })]])
  child.cmd('messages clear')
  H.write(top .. '/c.lua', 'new\nc = 1\n')
  reload_elsewhere(top, 'c.lua')
  child.lua('vim.wait(250)')
  eq({ child.lua_get('_G.reads'), child.fn.bufexists(top .. '/c.lua'), notes(), child.fn.execute('messages') }, { 2, 0, {}, '' })
end

T['guard: a buffer that is no file, named as one, keeps its text'] = function()
  local top = setup()
  child.lua([[local buf = vim.api.nvim_create_buf(true, true)
    vim.api.nvim_buf_set_name(buf, ... .. '/c.lua')
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'mine', '', '' })
    vim.bo[buf].modified = false]], { top })
  open(top)
  child.lua('vim.wait(250)')
  eq(buf_lines(top, 'c.lua'), { 'mine', '', '' })
end

T['guard: with noautoread, a file that ends in two empty lines, changed before the review opened, keeps its text'] = function()
  local top = setup()
  H.write(top .. '/a.lua', FILE .. '\n\n')
  child.o.autoread = false
  child.cmd('edit ' .. top .. '/a.lua')
  H.write(top .. '/a.lua', MOVED)
  open(top)
  child.lua('vim.wait(250)')
  eq(buf_lines(top, 'a.lua')[1], 'local a = 1')
end

T['guard: with noautoread, a file made read-only that an autocommand has Neovim reload stays read-only'] = function()
  local top = setup()
  child.o.autoread = false
  child.cmd('autocmd FileChangedShell * let v:fcs_choice = "reload"')
  open(top)
  child.fn.setbufvar(top .. '/a.lua', '&readonly', 1)
  failing()
  H.write(top .. '/a.lua', MOVED)
  child.cmd('AgentReview refresh')
  eq(state(top, 'a.lua'), { RELOADED[1], 1 })
end

T['guard: a file that ends in empty lines, or is empty, is read once'] = MiniTest.new_set({
  -- The last two are in latin1, and have one empty line at their end, or a
  -- line after it: neither ends as a failed reload leaves a file.
  parametrize = { { FILE .. '\n\n' }, { 'one\r\n\r\n\r\n' }, { '' }, { '', 292 }, { '\233\n\n' }, { '\233\n\nx\n' } },
})
T['guard: a file that ends in empty lines, or is empty, is read once']['with'] = function(text, mode)
  local top = setup()
  H.write(top .. '/a.lua', text)
  -- 292 is 444, which nobody can write to.
  if mode then vim.uv.fs_chmod(top .. '/a.lua', mode) end
  child.cmd('let g:reads = 0 | autocmd BufReadPost a.lua let g:reads += 1')
  open(top)
  child.lua('vim.wait(350)')
  eq(child.g.reads, 1)
end

T['guard: a file that an autocommand shows as another text, ending in two empty lines, is not read at every look'] = MiniTest.new_set({
  parametrize = { { 'at once' }, { 'later' } },
})
T['guard: a file that an autocommand shows as another text, ending in two empty lines, is not read at every look']['set'] = function(when)
  local top = setup()
  H.write(top .. '/a.lua', FILE .. '\n\n')
  -- It stops at the twentieth read, or a review that goes on reading never ends.
  child.lua([[
    local when = ...
    _G.reads = 0
    vim.api.nvim_create_autocmd('BufReadPost', { pattern = 'a.lua', callback = function(event)
      _G.reads = _G.reads + 1
      local function decode()
        vim.api.nvim_buf_set_lines(event.buf, 0, 1, false, { 'decoded' })
        vim.bo[event.buf].modified = false
      end
      if _G.reads < 20 then if when == 'later' then vim.schedule(decode) else decode() end end
    end })
  ]], { when })
  open(top)
  child.lua('vim.wait(550)')
  eq({ child.lua_get('_G.reads') <= 2, buf_lines(top, 'a.lua')[1] }, { true, 'decoded' })
end

T['guard: a reload that fails, of a file outside the repository, is left alone'] = function()
  local top, other = setup(), H.tmpdir()
  unwatched()
  open(top)
  H.write(other .. '/z.lua', 'z\n')
  load(other, 'z.lua')
  failing('BufReadPost')
  H.write(other .. '/z.lua', 'new\nz\n')
  reload_elsewhere(other, 'z.lua')
  child.lua('vim.wait(250)')
  eq(buf_lines(other, 'z.lua'), { 'z', '', '' })
end

-- The retry of a reload that failed must not take the text that Neovim kept.
for _, event in ipairs({ 'FileChangedShell', 'FileChangedShellPost' }) do
  for _, why in ipairs({ 'unsaved text', 'noautoread', 'its file deleted' }) do
    T['guard: a ' .. event .. ' autocommand that fails: a buffer keeps its text with ' .. why] = function()
      local top = setup()
      H.write(top .. '/b.lua', 'b = 2\n')
      child.o.autoread = why ~= 'noautoread'
      unwatched()
      open(top)
      if why == 'unsaved text' then
        child.fn.setbufline(top .. '/a.lua', 1, 'unsaved')
      elseif why == 'its file deleted' then
        child.lua('vim.api.nvim_set_current_win(wins().new)')
        child.type_keys(',]')
      end
      failing(event)
      if why == 'its file deleted' then vim.uv.fs_unlink(top .. '/a.lua') else H.write(top .. '/a.lua', MOVED) end
      local before = buf_lines(top, 'a.lua')
      child.lua([[pcall(vim.cmd, 'AgentReview refresh')]])
      eq(buf_lines(top, 'a.lua'), before)
    end
  end
end

T['guard: a file that can no longer be read keeps its text'] = function()
  local top, dir = setup()
  H.write(top .. '/b.lua', 'b = 2\n')
  MiniTest.finally(function() vim.uv.fs_chmod(top .. '/a.lua', 420) end)
  open(top)
  H.write(top .. '/a.lua', MOVED)
  vim.uv.fs_chmod(top .. '/a.lua', 0)
  answer(dir, 'C1', 'fixed', 'Done.', { 'a.lua' })
  wait_for('review().threads[1].state == "fixed" or #_G.notes > 0')
  child.lua('vim.wait(300)')
  eq(vim.list_slice(buf_lines(top, 'a.lua'), 1, 5), vim.split(FILE .. '-- end\n', '\n', { trimempty = true }))
end

T['guard: an autocommand that closes the file\'s buffer, then fails: a refresh gives no error'] = function()
  local top = setup()
  H.write(top .. '/b.lua', 'b = 2\n')
  unwatched()
  open(top)
  child.lua('vim.api.nvim_set_current_win(wins().new)')
  child.type_keys(',]')
  child.lua([[vim.api.nvim_create_autocmd('FileChangedShellPost', { callback = function(event)
    vim.cmd('bwipeout! ' .. event.buf)
    error('oops')
  end })]])
  H.write(top .. '/a.lua', MOVED)
  child.cmd('AgentReview refresh')
  eq({ notes(), child.fn.bufexists(top .. '/a.lua'), child.lua_get('review().row.path') }, { {}, 0, 'b.lua' })
end

T['guard: an autocommand that fails once the file is reloaded: the file is read once'] = function()
  local top = setup()
  unwatched()
  open(top)
  child.cmd('let g:reads = 0 | autocmd BufReadPost * let g:reads += 1')
  failing('FileChangedShellPost')
  H.write(top .. '/a.lua', MOVED)
  child.lua([[pcall(vim.cmd, 'AgentReview refresh')]])
  eq({ child.g.reads, state(top, 'a.lua') }, { 1, RELOADED })
end

T['guard: an autocommand that runs as a file is reloaded can tell that its own command failed'] = function()
  local top = setup()
  open(top)
  child.lua([[vim.api.nvim_create_autocmd('BufReadPost', { callback = function() _G.ok = pcall(vim.cmd, 'nosuchcommand') end })]])
  H.write(top .. '/a.lua', MOVED)
  child.cmd('AgentReview refresh')
  eq({ child.lua_get('_G.ok'), state(top, 'a.lua') }, { false, RELOADED })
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

T['guard: while the cursor is in the command-line window, no look runs; the reply is shown once it closes'] = function()
  local top, dir = setup()
  open(top)
  child.type_keys('q:')
  eq({ child.fn.getcmdwintype(), child.fn.win_gettype() }, { ':', 'command' })
  local looks = child.lua_get('review().looks')
  answer(dir, 'C1')
  -- Six looks' time.
  child.lua('vim.wait(600)')
  eq({ child.lua_get('review().looks'), child.lua_get('review().threads[1].state'), child.v.errmsg }, { looks, 'waiting', '' })
  child.cmd('quit')
  wait_for('review().threads[1].state == "fixed"')
  eq(child.v.errmsg, '')
end

-- From Neovim 0.13 the cursor can leave the command-line window open.
if vim.fn.has('nvim-0.13') == 1 then
  T['with the command-line window left open, a reply is shown'] = function()
    local top, dir = setup()
    open(top)
    child.type_keys('q:')
    child.cmd('wincmd p')
    eq({ child.fn.getcmdwintype(), child.fn.win_gettype() }, { ':', '' })
    answer(dir, 'C1')
    wait_for('review().threads[1].state == "fixed"')
  end
end

T['a deleted file a reply names is not checked: no E211'] = function()
  local top, dir = setup()
  -- Neovim 0.13's own check gives E211 for a deleted file.
  unwatched()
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

T['in a staged review, from a file that left the panel, next file goes to the first and previous file to the last'] = function()
  local top = H.repo()
  for _, name in ipairs({ 'b', 'c' }) do
    H.write(top .. '/' .. name .. '.lua', name .. ' = 1\n')
    H.git(top, 'add', name .. '.lua')
  end
  staged_setup(top)
  for _, name in ipairs({ 'b', 'c' }) do
    H.write(top .. '/' .. name .. '.lua', name .. ' = 2\n')
    H.git(top, 'add', name .. '.lua')
  end
  for key, want in vim.spairs({ [',['] = 'c.lua', [',]'] = 'b.lua' }) do
    H.git(top, 'add', 'a.lua')
    open(top)
    eq(child.lua_get('review().row.path'), 'a.lua')
    H.git(top, 'reset', '-q', 'a.lua')
    wait_for('not vim.tbl_contains(panel(), "M a.lua")')
    notes()
    child.type_keys(key)
    eq({ child.lua_get('review().row.path'), notes() }, { want, {} })
    child.cmd('AgentReview close')
  end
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
  -- Staged just after the review asked git for its files. That first
  -- listing's paths are kept and checked, not the panel: the first look may
  -- have listed e.lua by the time the test reads the panel.
  child.lua([[
    local git = require('agent_review.git')
    local changed = git.changed_files
    _G.first = nil
    git.changed_files = function(top, ...)
      local rows, err = changed(top, ...)
      if not _G.first then
        _G.first = vim.tbl_map(function(row) return row.path end, rows or {})
        vim.system({ 'git', '-C', top, 'add', 'e.lua' }):wait()
      end
      return rows, err
    end
  ]])
  open(top)
  eq(child.lua_get('_G.first'), { 'a.lua' })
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

-- A user's autocommand that folds code by treesitter, as many configurations
-- have, and one that sets the other window options of diff mode.
local CODE_FOLDS = [[vim.api.nvim_create_autocmd('FileType', { pattern = 'lua', callback = function()
  vim.treesitter.start()
  vim.wo[0][0].foldmethod = 'expr'
  vim.wo[0][0].foldexpr = 'v:lua.vim.treesitter.foldexpr()'
end })]]
local OPTIONS = [[vim.api.nvim_create_autocmd('FileType', { pattern = 'lua', callback = function()
  vim.cmd('setlocal wrap nofoldenable foldlevel=3 foldcolumn=4')
end })]]

-- 300 lines, a function in each ten, with the lines of `changed` by number.
local function functions(changed)
  local lines = {}
  for n = 1, 300 do
    local at = n % 10
    lines[n] = changed[n] or at == 1 and 'function f' .. n .. '()' or at == 9 and 'end' or '  v' .. n .. ' = ' .. n
  end
  return table.concat(lines, '\n') .. '\n'
end

-- f.lua with line 100 changed, and as the agent leaves it: line 200 too.
local BEFORE, AFTER = functions({ [100] = 'x = 1' }), functions({ [100] = 'x = 1', [200] = 'y = 1' })

-- Opens a review of f.lua, the first file shown, in a Neovim that ran
-- `config`; returns its top folder and the session's folder. `opts`: `added`
-- for a file not in git, `staged` for a staged review.
local function folded(config, opts)
  opts = opts or {}
  local top = H.repo()
  if not opts.added then H.write(top .. '/f.lua', functions({})) end
  H.write(top .. '/z.lua', 'z = 1\n')
  H.write(top .. '/zz.lua', 'gone\n')
  H.commit_all(top)
  vim.fn.delete(top .. '/zz.lua')
  H.write(top .. '/f.lua', BEFORE)
  H.write(top .. '/z.lua', 'z = 2\n')
  local mode = opts.staged and 'staged' or 'worktree'
  if opts.staged then H.git(top, 'add', 'f.lua') end
  local id = assert(require('agent_review.session').create(top, {
    mode = mode, base_commit = require('agent_review.git').base_commit(top, mode), files = {},
  }))
  local dir = top .. '/.agent-review/' .. id
  local at = anchor.capture(vim.split(BEFORE, '\n', { trimempty = true }), 100, 100)
  assert(store.add(dir, {
    kind = 'change', body = 'Why?', side = 'new', path = 'f.lua',
    line = at.line, line_end = at.line_end, anchor = at.anchor, fingerprint = at.fingerprint,
  }))
  H.send(dir, { 'C1' })
  if config then child.lua(config) end
  open(top)
  return top, dir
end

-- Each side shown: its 'foldmethod' and its closed folds, as first-last.
local function folds()
  return child.lua([[
    local out = {}
    for side, win in pairs({ old = wins().old, new = wins().new }) do
      vim.api.nvim_win_call(win, function()
        local closed, line = {}, 1
        while line <= vim.fn.line('$') do
          local last = vim.fn.foldclosedend(line)
          if last ~= -1 then table.insert(closed, line .. '-' .. last) end
          line = math.max(line, last) + 1
        end
        out[side] = vim.wo.foldmethod .. ' ' .. table.concat(closed, ' ')
      end)
    end
    return out
  ]])
end

-- Writes `text` as the agent's change of f.lua, and its reply; waits until the
-- file was read again and what that put off has run.
local function change(top, dir, text)
  H.write(top .. '/f.lua', text)
  answer(dir, 'C1', 'fixed', 'Done.', { 'f.lua' })
  wait_for('review().threads[1].state == "fixed"')
  child.lua('vim.wait(50)')
  eq(buf_lines(top, 'f.lua'), vim.split(text, '\n', { trimempty = true }))
end

local function go(side) child.lua('vim.api.nvim_set_current_win(wins()[...])', { side }) end

-- The folds of AFTER: all but the changed lines and six around each.
local KEPT = { old = 'diff 1-93 107-193 207-300', new = 'diff 1-93 107-193 207-300' }

for _, side in ipairs({ 'new', 'panel' }) do
  T['folds of code for the file type: the agent\'s change leaves the diff\'s folds, from the ' .. side] = function()
    local top, dir = folded(CODE_FOLDS)
    go(side)
    eq(folds(), { old = 'diff 1-93 107-300', new = 'diff 1-93 107-300' })
    change(top, dir, AFTER)
    eq(folds(), KEPT)
    -- And at each change after it.
    H.write(top .. '/f.lua', functions({ [100] = 'x = 1', [250] = 'z = 1' }))
    child.cmd('checktime')
    child.lua('vim.wait(50)')
    eq(folds(), { old = 'diff 1-93 107-243 257-300', new = 'diff 1-93 107-243 257-300' })
  end
end

T['folds of code for the file type: lines added above move the diff\'s folds'] = function()
  local top, dir = folded(CODE_FOLDS)
  change(top, dir, '-- one\n-- two\n' .. AFTER)
  eq(folds(), { old = 'diff 7-93 107-193 207-300', new = 'diff 9-95 109-195 209-302' })
end

for _, command in ipairs({ 'checktime', 'edit', 'edit | edit' }) do
  T['folds of code for the file type: :' .. command .. ', with no reply, leaves the diff\'s folds'] = function()
    local top = folded(CODE_FOLDS)
    H.write(top .. '/f.lua', AFTER)
    go('new')
    child.cmd(command)
    child.lua('vim.wait(50)')
    eq({ buf_lines(top, 'f.lua')[200], folds() }, { 'y = 1', KEPT })
  end
end

T['folds of code for the file type: a fold opened by hand stays open in both sides'] = function()
  local top, dir = folded(CODE_FOLDS)
  go('new')
  child.cmd('1foldopen')
  go('old')
  child.cmd('1foldopen')
  go('panel')
  eq(folds(), { old = 'diff 107-300', new = 'diff 107-300' })
  change(top, dir, '-- one\n-- two\n' .. AFTER)
  eq(folds(), { old = 'diff 107-193 207-300', new = 'diff 109-195 209-302' })
end

T['the window options a file type sets are put back after the agent\'s change'] = function()
  local top, dir = folded(OPTIONS)
  local function options()
    return child.lua([[local o = vim.wo[wins().new] return { o.wrap, o.foldenable, o.foldlevel, o.foldcolumn }]])
  end
  local before = options()
  eq(before, { false, true, 0, '2' })
  change(top, dir, AFTER)
  eq(options(), before)
  -- Only the side's own: not what later windows start with.
  eq({ child.go.wrap, child.go.foldmethod }, { true, 'manual' })
end

-- Configurations that open all folds of a file type, as 'foldlevel' 99 does.
-- Neovim gives that level to the other side in diff mode as well.
for name, config in vim.spairs({
  ['foldlevel, then folds of code'] = 'setlocal foldlevel=99 foldmethod=expr foldexpr=v:lua.vim.treesitter.foldexpr()',
  ['folds of code, then foldlevel'] = 'setlocal foldmethod=expr foldexpr=v:lua.vim.treesitter.foldexpr() foldlevel=99',
  ['foldlevel alone'] = 'setlocal foldlevel=99',
}) do
  T['a file type that sets ' .. name .. ': closed folds stay closed, and one opened by hand open'] = function()
    local top, dir = folded(([[vim.api.nvim_create_autocmd('FileType', { pattern = 'lua', command = '%s' })]]):format(config))
    change(top, dir, AFTER)
    eq(folds(), KEPT)
    go('new')
    child.cmd('normal! ggzo')
    H.write(top .. '/f.lua', '-- one\n' .. AFTER)
    child.cmd('checktime')
    child.lua('vim.wait(50)')
    eq(folds(), { old = 'diff 107-193 207-300', new = 'diff 108-194 208-301' })
  end
end

T['with no folds for the file type, :edit leaves a fold opened by hand open in both sides'] = function()
  local top = folded()
  go('new')
  child.cmd('normal! ggzo')
  H.write(top .. '/f.lua', AFTER)
  child.cmd('edit')
  child.lua('vim.wait(50)')
  eq(folds(), { old = 'diff 107-193 207-300', new = 'diff 107-193 207-300' })
end

T['folds of code for the file type: with folding off in the old side, no fold is opened'] = function()
  local top, dir = folded(CODE_FOLDS)
  go('old')
  child.cmd('setlocal nofoldenable')
  change(top, dir, AFTER)
  -- From Neovim 0.13, 'foldenable' set in one side of a diff is set in the
  -- other too.
  eq(folds(), { old = 'diff ', new = child.fn.has('nvim-0.13') == 1 and 'diff ' or KEPT.new })
  child.cmd('setlocal foldenable')
  eq(folds(), KEPT)
end

T['a side closed at the moment its file is read again gives no error'] = function()
  child.o.diffopt = 'internal,filler'
  local top = folded(CODE_FOLDS)
  H.write(top .. '/f.lua', AFTER)
  go('new')
  child.lua('vim.v.errmsg = "" local old = wins().old vim.cmd("edit") vim.api.nvim_win_close(old, true) vim.wait(50)')
  eq(child.v.errmsg, '')
end

T['folds of code for the file type: an added file, shown alone, stays without them'] = function()
  local top, dir = folded(CODE_FOLDS, { added = true })
  eq(folds(), { new = 'diff ' })
  change(top, dir, AFTER)
  eq(folds(), { new = 'diff ' })
end

T['folds of code for the file type: the diff\'s folds stay in a file shown again after another'] = function()
  local top, dir = folded(CODE_FOLDS)
  go('new')
  child.type_keys(',]')
  eq(child.lua_get('review().row.path'), 'z.lua')
  child.type_keys(',[')
  eq(child.lua_get('review().row.path'), 'f.lua')
  change(top, dir, AFTER)
  eq(folds(), KEPT)
  -- One hold, on the file shown, and none once a deleted one is shown, besides
  -- the one of each loaded file, for a reload that fails.
  local function holds()
    return child.lua([[return vim.tbl_map(function(name)
      return #vim.api.nvim_get_autocmds({ event = 'BufReadPre', buffer = vim.fn.bufnr(name) })
    end, { 'f.lua', 'z.lua' })]])
  end
  eq(holds(), { 2, 1 })
  child.type_keys(',]')
  eq(holds(), { 1, 2 })
  child.type_keys(',]')
  eq({ child.lua_get('review().row.path'), holds() }, { 'zz.lua', { 1, 1 } })
end

T['folds of code for the file type: the diff\'s folds stay after another file could not be shown'] = function()
  local top, dir = folded(CODE_FOLDS)
  go('old')
  child.cmd('edit other.txt')
  child.api.nvim_buf_set_lines(0, 0, -1, false, { 'unsaved' })
  child.o.hidden = false
  child.lua('require("agent_review.ui.layout").show(review(), vim.iter(review().rows):find(function(r) return r.path == "z.lua" end))')
  eq(child.lua_get('review().row.path'), 'f.lua')
  child.cmd('buffer! ' .. child.lua_get('review().old_buf'))
  eq(folds(), { old = 'diff 1-93 107-300', new = 'diff 1-93 107-300' })
  change(top, dir, AFTER)
  eq(folds(), KEPT)
end

T['folds of code for the file type: a side that goes to another file during the reload takes nothing along'] = function()
  local top = folded(CODE_FOLDS)
  H.write(top .. '/plain.txt', 'plain\n')
  go('new')
  child.cmd('edit | edit plain.txt')
  child.lua('vim.wait(50)')
  eq({ child.fn.expand('%:t'), child.wo.diff, child.wo.foldmethod }, { 'plain.txt', false, 'manual' })
end

T['folds of code for the file type: with a fold of the user\'s own in the old side, the new side\'s stay closed'] = function()
  local top, dir = folded(CODE_FOLDS)
  go('old')
  child.cmd('setlocal foldmethod=manual')
  child.cmd('normal! zE')
  child.cmd('10,20fold | 10foldopen')
  change(top, dir, AFTER)
  eq(folds(), { old = 'manual ', new = KEPT.new })
end

T['folds of code for the file type: a fold opened by hand stays the one open when another above it splits'] = function()
  local top, dir = folded(CODE_FOLDS)
  go('new')
  child.cmd('normal! Gzo')
  eq(folds(), { old = 'diff 1-93', new = 'diff 1-93' })
  change(top, dir, functions({ [50] = 'w = 1', [100] = 'x = 1' }))
  eq(folds(), { old = 'diff 1-43 57-93', new = 'diff 1-43 57-93' })
end

T['guard: with no folds for the file type, a fold opened by hand stays open'] = function()
  local top, dir = folded()
  go('new')
  child.cmd('1foldopen')
  go('old')
  child.cmd('1foldopen')
  change(top, dir, AFTER)
  eq(folds(), { old = 'diff 107-193 207-300', new = 'diff 107-193 207-300' })
end

T['guard: folds of code for the file type: the diff\'s folds stay when another tab is current'] = function()
  local top, dir = folded(CODE_FOLDS)
  child.lua('_G.kept = review() vim.cmd("tabnew")')
  H.write(top .. '/f.lua', AFTER)
  answer(dir, 'C1', 'fixed', 'Done.', { 'f.lua' })
  wait_for('_G.kept.threads[1].state == "fixed"')
  child.lua('vim.wait(50) vim.cmd("tabclose")')
  eq({ buf_lines(top, 'f.lua')[200], folds() }, { 'y = 1', KEPT })
end

T['guard: folds of code for the file type: a staged review keeps the diff\'s folds'] = function()
  local top = folded(CODE_FOLDS, { staged = true })
  H.write(top .. '/f.lua', AFTER)
  H.git(top, 'add', 'f.lua')
  wait_for('vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(wins().new), 199, 200, false)[1] == "y = 1"')
  eq(folds(), KEPT)
end

-- A review of `mode` with a comment C1 sent on line `line` of a.lua, open;
-- returns its top folder, the session's folder, and a function that writes
-- a.lua as the agent does, and waits until the new side shows it.
local BLANK = 'local a = 1\nlocal b = 2\n\nlocal c = 3\nlocal d = 4\n'
local function commented(mode, line, fields)
  local top = H.repo()
  H.write(top .. '/a.lua', BLANK)
  H.commit_all(top)
  H.write(top .. '/a.lua', BLANK .. '-- end\n')
  if mode == 'staged' then H.git(top, 'add', 'a.lua') end
  local id = assert(require('agent_review.session').create(top, {
    mode = mode, base_commit = require('agent_review.git').base_commit(top, mode), files = {},
  }))
  local dir = top .. '/.agent-review/' .. id
  local at = anchor.capture(vim.split(BLANK .. '-- end', '\n'), line, line)
  assert(store.add(dir, {
    kind = 'change', body = 'Why?', side = 'new', path = 'a.lua',
    line = at.line, line_end = at.line_end, anchor = at.anchor, fingerprint = at.fingerprint,
  }))
  H.send(dir, { 'C1' })
  open(top)
  local later = os.time()
  return top, dir, function(text)
    H.write(top .. '/a.lua', text)
    -- A time of its own: :checktime does not see a second write in one tick of
    -- the clock that file times are taken from, nor a time one second apart.
    later = later + 2
    assert(vim.uv.fs_utime(top .. '/a.lua', later, later))
    if mode == 'staged' then H.git(top, 'add', 'a.lua') else child.cmd('checktime') end
    eq(child.lua([[local text = ...
      return until_(function()
        return table.concat(vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(wins().new), 0, -1, false), '\n') .. '\n' == text
      end)]], { text }), true)
  end
end
local function waiting(line) return { { line, 'C1 change · waiting', 'AgentReviewWaiting' } } end

T['a comment stays on its line while the agent changes it, before the reply'] = MiniTest.new_set({
  parametrize = { { 'staged' }, { 'worktree' } },
})
T['a comment stays on its line while the agent changes it, before the reply']['in'] = function(mode)
  local _, dir, change = commented(mode, 2)
  local record = store.load(dir).comments[1]
  change((BLANK:gsub('b = 2', 'b = 20')))
  eq({ notes_drawn(), panel()[2] }, { waiting(2), '1 waiting' })
  -- Followed from there, not from where it was sent.
  change('-- one\n-- two\n' .. BLANK:gsub('b = 2', 'b = 20'))
  eq(notes_drawn(), waiting(4))
  change((BLANK:gsub('local b = 2\n', '')))
  eq({ notes_drawn(), panel()[2] }, { waiting(2), '1 waiting' })
  -- Not written: the change undone, it is found by its own text.
  eq(store.load(dir).comments[1], record)
  change('-- one\n' .. BLANK)
  eq(notes_drawn(), waiting(3))
  -- The reply says where it is.
  change('-- one\n' .. BLANK:gsub('b = 2', 'b = 20'))
  assert(reply.write(dir, { comment = 'C1', verdict = 'fixed', body = 'Done.', files = { 'a.lua' },
    location = { path = 'a.lua', line = 5, line_end = 5,
      fingerprint = anchor.fingerprint(vim.split('-- one\n' .. BLANK:gsub('b = 2', 'b = 20'), '\n', { trimempty = true })) } }))
  wait_for('review().threads[1].state == "fixed"')
  eq(notes_drawn(), { { 5, 'C1 change · fixed', 'AgentReviewDone' } })
end

T['a comment on a blank line stays on it when a line is added above'] = MiniTest.new_set({
  parametrize = { { 'staged' }, { 'worktree' } },
})
T['a comment on a blank line stays on it when a line is added above']['in'] = function(mode)
  local _, _, change = commented(mode, 3)
  change((BLANK:gsub('b = 2\n', 'b = 2\n-- new\n')))
  eq({ notes_drawn(), panel()[2] }, { waiting(4), '1 waiting' })
end

T['a comment whose line was changed keeps its place with a reply that names none'] = function()
  local _, dir, change = commented('staged', 2)
  change((BLANK:gsub('b = 2', 'b = 20')))
  answer(dir, 'C1')
  wait_for('review().threads[1].state == "fixed"')
  eq({ notes_drawn(), panel()[2] }, { { { 2, 'C1 change · fixed', 'AgentReviewDone' } }, '1 replied' })
end

T['a follow-up written on a line the agent changed leaves the thread there'] = function()
  local _, dir, change = commented('staged', 2)
  change((BLANK:gsub('b = 2', 'b = 20')))
  local at = anchor.capture(vim.split(BLANK:gsub('b = 2', 'b = 20'), '\n', { trimempty = true }), 2, 2)
  assert(store.add(dir, {
    kind = 'change', body = 'And this?', side = 'new', path = 'a.lua', in_reply_to = 'C1',
    line = at.line, line_end = at.line_end, anchor = at.anchor, fingerprint = at.fingerprint,
  }))
  child.cmd('AgentReview refresh')
  eq(notes_drawn(), { { 2, 'C1 change · draft', 'AgentReviewDraft' } })
end

-- Shows the file `path` of the review.
local function show(path)
  child.lua([[local layout, r = require('agent_review.ui.layout'), review()
    for _, row in ipairs(r.rows) do if row.path == ... then assert(layout.show(r, row)) end end]], { path })
end

T['a comment is followed in a file that is not shown'] = function()
  local top, _, change = commented('worktree', 2)
  change((BLANK:gsub('b = 2', 'b = 20')))
  H.write(top .. '/b.lua', 'b = 1\n')
  child.cmd('AgentReview refresh')
  show('b.lua')
  eq({ notes_drawn(), panel()[2] }, { {}, '1 waiting' })
  H.write(top .. '/a.lua', '-- one\n' .. BLANK:gsub('b = 2', 'b = 200'))
  child.cmd('AgentReview refresh')
  eq({ child.lua_get('review().places.C1.line'), panel()[2] }, { 3, '1 waiting' })
end

T['a comment is followed from the unsaved text, and from the text saved'] = function()
  local top, _, change = commented('worktree', 2)
  local function type_above(lines)
    child.lua('vim.api.nvim_buf_set_lines(vim.api.nvim_win_get_buf(wins().new), 0, 0, false, ...)', { lines })
  end
  -- Saved: a later change is followed from what was written.
  type_above({ '-- one', '-- two' })
  child.lua('vim.api.nvim_win_call(wins().new, function() vim.cmd("silent write") end)')
  change('-- one\n-- two\n' .. BLANK:gsub('b = 2', 'b = 20'))
  eq(notes_drawn(), waiting(4))
  -- Unsaved, then dropped for what the agent wrote.
  H.write(top .. '/b.lua', 'b = 1\n')
  child.cmd('AgentReview refresh')
  type_above({ '-- three' })
  show('b.lua')
  show('a.lua')
  eq(notes_drawn(), waiting(5))
  H.write(top .. '/a.lua', '-- one\n-- two\n' .. BLANK:gsub('b = 2', 'b = 200'))
  child.lua('vim.api.nvim_win_call(wins().new, function() vim.cmd("silent edit!") end)')
  wait_for('review().places.C1.line == 4')
  eq(notes_drawn(), waiting(4))
end

-- Adds a follow-up to C1, a draft on line 2 of `text`.
local function follow_up(dir, text)
  local at = anchor.capture(vim.split(text, '\n', { trimempty = true }), 2, 2)
  assert(store.add(dir, {
    kind = 'change', body = 'And this?', side = 'new', path = 'a.lua', in_reply_to = 'C1',
    line = at.line, line_end = at.line_end, anchor = at.anchor, fingerprint = at.fingerprint,
  }))
  child.cmd('AgentReview refresh')
end

T['Send says that a follow-up lost its lines, also while its thread is followed'] = MiniTest.new_set({
  parametrize = { { 'before', ' (C2 lost its lines; it is sent with the lines it was written on)' }, { 'after', '' } },
})
T['Send says that a follow-up lost its lines, also while its thread is followed']['written'] = function(when, said)
  local _, dir, change = commented('staged', 2)
  if when == 'before' then follow_up(dir, BLANK .. '-- end\n') end
  local edited = BLANK:gsub('b = 2', 'b = 20')
  change(edited)
  if when == 'after' then follow_up(dir, edited) end
  notes()
  child.lua('vim.api.nvim_set_current_win(wins().new)')
  child.type_keys(',s')
  eq(notes(), { 'agent-review: batch 2 sent: C2' .. said })
end

T['where a comment was followed to is not stored by a save, for it or for its drafts'] = function()
  local top, dir, change = commented('worktree', 2)
  follow_up(dir, BLANK .. '-- end\n')
  local stored = store.load(dir).comments
  change((BLANK:gsub('local b = 2\n', '')))
  -- Twice: what is kept of the first save must not be written by the next.
  for n = 1, 2 do
    child.lua('vim.api.nvim_buf_set_lines(vim.api.nvim_win_get_buf(wins().new), 0, 0, false, { "-- mine" })')
    -- The second with its place read from its mark first, as a refresh does.
    if n == 2 then child.cmd('AgentReview refresh') end
    child.lua('vim.api.nvim_win_call(wins().new, function() vim.cmd("silent write") end)')
    eq({ vim.tbl_map(function(note) return note[1] end, notes_drawn()), store.load(dir).comments }, { { n + 2 }, stored })
  end
  -- The agent puts the line back.
  H.write(top .. '/a.lua', '-- one\n-- two\n-- three\n' .. BLANK)
  child.lua('vim.api.nvim_win_call(wins().new, function() vim.cmd("silent edit!") end)')
  wait_for('review().places.C1.line == 5')
  eq(store.load(dir).comments[2].anchor.lines, { 'local b = 2' })
end

T['the comments of one file are followed through one diff'] = function()
  local _, dir, change = commented('staged', 2)
  for _, line in ipairs({ 4, 5 }) do
    local at = anchor.capture(vim.split(BLANK .. '-- end', '\n'), line, line)
    H.send(dir, { assert(store.add(dir, {
      kind = 'change', body = 'Why?', side = 'new', path = 'a.lua',
      line = at.line, line_end = at.line_end, anchor = at.anchor, fingerprint = at.fingerprint,
    })) })
  end
  child.cmd('AgentReview refresh')
  child.lua('_G.diffs = 0 local diff = vim.diff vim.diff = function(...) _G.diffs = _G.diffs + 1 return diff(...) end')
  change((BLANK:gsub('= ', '= 1')))
  eq({ #notes_drawn(), child.lua_get('_G.diffs') }, { 3, 1 })
end

T['guard: a comment whose file the agent deleted is lost, with no error'] = function()
  local top = commented('staged', 2)
  H.git(top, 'rm', '-q', '-f', 'a.lua')
  wait_for('review().places.C1 == false')
  eq({ panel()[2], notes() }, { '1 lost', {} })
end

-- A reply written after the review was finished (#57): finishes the review
-- open in the child, with its tab left open.
local function finish_by(how)
  if how == 'command' then
    child.lua('require("agent-review").setup({ poll_interval_ms = 100, final_comment = false })')
    child.cmd('AgentReview finish')
  elseif how == 'keys' then
    child.lua('vim.api.nvim_set_current_win(wins().new)')
    child.type_keys(',fc')
  else
    child.cmd('AgentReview finish')
    child.type_keys('ok', '<Esc>', ':w<CR>')
  end
  wait_for('#vim.tbl_filter(function(n) return n:find("the review is finished", 1, true) end, _G.notes) == 1')
end

T['after a finish, with the tab open, a reply shows'] = MiniTest.new_set({ parametrize = { { 'command' }, { 'keys' }, { 'window' } } })
T['after a finish, with the tab open, a reply shows']['by'] = function(how)
  local top, dir = setup()
  open(top)
  finish_by(how)
  eq(child.lua_get('review().read_only'), 'finished')
  answer(dir, 'C1')
  wait_for('review().threads[1].state == "fixed"')
  eq({ notes_drawn(), panel()[2]:match('%d replied') }, { { { 2, 'C1 change · fixed', 'AgentReviewDone' } }, '1 replied' })
end

T['a finished review closed: names the comment without a reply, and opened again shows the reply'] =
  MiniTest.new_set({ parametrize = { { 'tabclose' }, { 'AgentReview close' } } })
T['a finished review closed: names the comment without a reply, and opened again shows the reply']['by'] = function(cmd)
  local top, dir = setup()
  open(top)
  finish_by('keys')
  notes()
  child.cmd(cmd)
  child.lua('vim.wait(50)')
  eq(vim.json.decode(H.read(dir .. '/nvim.lock')).released, true)
  local id = vim.fs.basename(dir)
  answer(dir, 'C1')
  child.lua('vim.wait(400)')
  eq(notes(), { 'agent-review: 1 unanswered; :AgentReview open ' .. id })
  child.cmd('AgentReview open ' .. id)
  eq(notes_drawn(), { { 2, 'C1 change · fixed', 'AgentReviewDone' } })
end

T['guard: a finished review with every comment answered closes without a word'] = function()
  local top, dir = setup()
  answer(dir, 'C1')
  open(top)
  finish_by('keys')
  notes()
  child.cmd('tabclose')
  child.lua('vim.wait(50)')
  eq(notes(), {})
end

T['Finish at the close question: the message says how to see the reply'] =
  MiniTest.new_set({ parametrize = { { 'AgentReview close' }, { 'tabclose' }, { 'quit' } } })
T['Finish at the close question: the message says how to see the reply']['by'] = function(cmd)
  local top, dir = setup()
  child.lua('require("agent-review").setup({ poll_interval_ms = 100, final_comment = false })')
  child.lua('vim.fn.confirm = function() return 1 end')
  open(top)
  child.cmd(cmd)
  wait_for('require("agent_review.ui.layout").current() == nil')
  child.lua('vim.wait(50)')
  eq(notes(), { 'agent-review: finished; 1 unanswered; :AgentReview open ' .. vim.fs.basename(dir) })
end

T['Finish at the close question, outside the repository: the message has no command'] = function()
  local top = setup()
  child.lua('require("agent-review").setup({ poll_interval_ms = 100, final_comment = false })')
  child.lua('vim.fn.confirm = function() return 1 end')
  open(top)
  child.fn.chdir('/')
  child.cmd('AgentReview close')
  eq(notes(), { 'agent-review: the review is finished; 1 comment still waits for a reply' })
end

T['Finish at the question of a quit from another tab: the message says how to see the reply'] = function()
  local top, dir = setup()
  child.lua('require("agent-review").setup({ poll_interval_ms = 100, final_comment = false })')
  child.lua('vim.fn.confirm = function() return 1 end')
  open(top)
  child.cmd('tabnew')
  pcall(child.cmd, 'qa')
  wait_for('#_G.notes > 0')
  child.lua('vim.wait(50)')
  eq(notes(), { 'agent-review: finished; 1 unanswered; :AgentReview open ' .. vim.fs.basename(dir) .. '; quit again' })
end

T['Finish at the close question, with a final comment: the message says that it was sent'] = function()
  local top, dir = setup()
  child.lua('vim.fn.confirm = function() return 1 end')
  open(top)
  child.cmd('AgentReview close')
  child.type_keys('ok', '<Esc>', ':w<CR>')
  wait_for('#_G.notes > 0')
  child.lua('vim.wait(50)')
  eq(notes(), { 'agent-review: finished; 1 unanswered; :AgentReview open ' .. vim.fs.basename(dir)
    .. '; your final comment was sent' })
end

T['a Finish at the question of a quit cancelled, then finished and closed: the close says it'] = function()
  local top, dir = setup()
  child.lua('vim.fn.confirm = function() return 1 end')
  open(top)
  child.cmd('tabnew')
  pcall(child.cmd, 'qa')
  wait_for('(require("agent_review.ui.comments").current() or {}).final == true')
  child.type_keys('<Esc>', 'q')
  wait_for('require("agent_review.ui.comments").current() == nil')
  finish_by('keys')
  notes()
  child.cmd('AgentReview close')
  eq(notes(), { 'agent-review: 1 unanswered; :AgentReview open ' .. vim.fs.basename(dir) })
end

T['a Finish at the close question cancelled, then finished and closed: the close says it'] = function()
  local top, dir = setup()
  child.lua('vim.fn.confirm = function() return 1 end')
  open(top)
  child.cmd('AgentReview close')
  child.type_keys('<Esc>', 'q')
  wait_for('require("agent_review.ui.comments").current() == nil')
  finish_by('keys')
  eq(notes(), { 'agent-review: the review is finished; 1 comment still waits for a reply; your final comment was sent' })
  child.cmd('AgentReview close')
  eq(notes(), { 'agent-review: 1 unanswered; :AgentReview open ' .. vim.fs.basename(dir) })
end

T['a finished review closed outside the repository, or where the command does not fit: no command'] =
  MiniTest.new_set({ parametrize = { { 'in no repository' }, { 'in another repository' }, { 'narrow' } } })
T['a finished review closed outside the repository, or where the command does not fit: no command']['when'] = function(when)
  local top, dir = setup()
  local id = assert(store.add(dir, { kind = 'change', body = 'And?', side = 'new', path = 'a.lua', line = 2, line_end = 2,
    anchor = anchor.capture(LINES, 2, 2).anchor }))
  H.send(dir, { id })
  local other = H.tmpdir()
  H.git(other, 'init', '-q')
  open(top)
  finish_by('keys')
  notes()
  if when == 'narrow' then
    child.o.columns = 60
  else
    child.fn.chdir(when == 'in no repository' and '/' or other)
  end
  child.cmd('AgentReview close')
  eq(notes(), { 'agent-review: 2 comments have no reply yet' })
end

T['a finished review closed: the command goes by the folder of the tab shown then'] = function()
  local top = setup()
  open(top)
  finish_by('keys')
  notes()
  child.cmd('tabfirst')
  child.cmd('tcd /')
  child.cmd('tablast')
  child.cmd('tcd ' .. vim.fn.fnameescape(top))
  child.cmd('AgentReview close')
  eq(child.fn.getcwd(), '/')
  eq(notes(), { 'agent-review: 1 comment has no reply yet' })
end

T['a finished review closed: a reply written just before is not counted'] = function()
  local top, dir = setup()
  child.lua('require("agent-review").setup({ poll_interval_ms = 60000 })')
  open(top)
  finish_by('keys')
  notes()
  answer(dir, 'C1')
  child.cmd('AgentReview close')
  eq(notes(), {})
end

T['guard: closing says nothing of a replaced review, nor of one with an unreadable reply'] =
  MiniTest.new_set({ parametrize = { { 'replaced' }, { 'unreadable' } } })
T['guard: closing says nothing of a replaced review, nor of one with an unreadable reply']['it is'] = function(what)
  local top, dir = setup()
  open(top)
  finish_by('keys')
  if what == 'replaced' then
    assert(require('agent_review.session').close(dir))
  else
    H.write(dir .. '/replies/C1.json', 'x')
    child.lua('vim.wait(300)')
  end
  notes()
  child.cmd('AgentReview close')
  eq(notes(), {})
end

T['a finished review closed: two comments without a reply are counted'] = function()
  local top, dir = setup()
  local at = anchor.capture(LINES, 3, 3)
  assert(store.add(dir, { kind = 'change', body = 'And?', side = 'new', path = 'a.lua',
    line = at.line, line_end = at.line_end, anchor = at.anchor, fingerprint = at.fingerprint }))
  H.send(dir, { 'C2' })
  open(top)
  finish_by('keys')
  notes()
  child.cmd('AgentReview close')
  eq(notes(), { 'agent-review: 2 unanswered; :AgentReview open ' .. vim.fs.basename(dir) })
end

T['a finished review closed: the command is given while it fits, to the last column'] = function()
  local top, dir = setup()
  open(top)
  finish_by('keys')
  notes()
  local whole = 'agent-review: 1 unanswered; :AgentReview open ' .. vim.fs.basename(dir)
  for over, said in pairs({ [0] = whole, [1] = 'agent-review: 1 comment has no reply yet' }) do
    child.cmd('AgentReview open ' .. vim.fs.basename(dir))
    child.o.columns = 200
    child.o.columns = 200 - (child.v.echospace - #whole) - over
    eq({ over, child.v.echospace }, { over, #whole - over })
    child.cmd('AgentReview close')
    eq({ over, notes() }, { over, { said } })
  end
end

T['guard: closing a review another Neovim holds says nothing'] = function()
  local top, dir = setup()
  H.write(dir .. '/nvim.lock', vim.json.encode({ version = 1, pid = vim.fn.getpid(), token = 'other' }))
  open(top)
  notes()
  child.cmd('AgentReview close')
  eq(notes(), {})
end

T['status says released once the review\'s tab is closed'] = function()
  local top, dir = setup()
  open(top)
  local function status() return H.run({ H.tool, 'status' }, { cwd = top }).stdout:match('\nNVIM (%a+) ') end
  eq(status(), 'seen')
  finish_by('keys')
  eq(status(), 'seen')
  child.cmd('AgentReview close')
  eq({ status(), dir ~= nil }, { 'released', true })
end

-- A staged review of a.lua and b.lua, open, whose timer does not look: what is
-- seen comes from the change of file alone. `counted` in the child is how often
-- git was asked for a staged copy.
local function two_staged()
  local top = H.repo()
  H.write(top .. '/a.lua', FILE)
  H.write(top .. '/b.lua', FILE)
  H.commit_all(top)
  H.write(top .. '/a.lua', FILE .. '-- end\n')
  H.write(top .. '/b.lua', FILE .. '-- end\n')
  H.git(top, 'add', 'a.lua', 'b.lua')
  local git = require('agent_review.git')
  assert(require('agent_review.session').create(top, {
    mode = 'staged', base_commit = git.base_commit(top, 'staged'), files = {},
  }))
  child.lua([[
    require('agent-review').setup({ poll_interval_ms = 600000 })
    local git = require('agent_review.git')
    local staged = git.staged_lines
    _G.counted = 0
    git.staged_lines = function(...) _G.counted = _G.counted + 1 return staged(...) end
  ]])
  open(top)
  return top
end

local function shown() return child.lua_get('review().row.path') end

T['in a staged review, a file gone back to is not written again'] = function()
  two_staged()
  local ticks = [[{ vim.api.nvim_buf_get_changedtick(review().old_buf), vim.api.nvim_buf_get_changedtick(review().new_buf) }]]
  eq(shown(), 'a.lua')
  local before = child.lua_get(ticks)
  child.type_keys(',]')
  eq(shown(), 'b.lua')
  child.type_keys(',[')
  eq({ shown(), child.lua_get(ticks) }, { 'a.lua', before })
end

T['in a staged review, a file gone back to is not asked of git again'] = function()
  two_staged()
  child.type_keys(',]')
  eq({ shown(), child.lua_get('_G.counted') }, { 'b.lua', 2 })
  child.type_keys(',[')
  eq({ shown(), child.lua_get('_G.counted') }, { 'a.lua', 2 })
end

T['guard: in a staged review, a file staged again since it was shown shows the new staged copy'] = function()
  local top = two_staged()
  child.type_keys(',]')
  H.write(top .. '/a.lua', MOVED)
  H.git(top, 'add', 'a.lua')
  child.type_keys(',[')
  eq({ shown(), new_side() }, { 'a.lua', vim.split(MOVED, '\n', { trimempty = true }) })
end

T['guard: in a staged review, a refresh asks git for the staged copy again'] = function()
  two_staged()
  local before = child.lua_get('_G.counted')
  child.cmd('AgentReview refresh')
  eq({ shown(), child.lua_get('_G.counted') > before }, { 'a.lua', true })
end

T['guard: in a staged review, a side the user emptied with :edit has its text again once gone back to'] = function()
  two_staged()
  child.lua('vim.api.nvim_win_call(wins().new, function() vim.cmd("setlocal buftype= | silent! edit!") end)')
  child.type_keys(',]')
  child.type_keys(',[')
  eq({ shown(), new_side() }, { 'a.lua', vim.split(FILE .. '-- end\n', '\n', { trimempty = true }) })
end

-- The limits of Neovim's bracket matcher in the old and the new side.
local LIMITS = [[{ vim.b[review().old_buf].matchparen_timeout or 'none', vim.b[review().new_buf].matchparen_timeout or 'none' }]]

T['Neovim\'s bracket matcher is limited in both sides of a staged review'] = function()
  two_staged()
  eq(child.lua_get(LIMITS), { 30, 30 })
end

T['a lower limit of the user\'s for the bracket matcher is kept'] = function()
  child.g.matchparen_timeout = 10
  two_staged()
  eq(child.lua_get(LIMITS), { 10, 10 })
end

T['the bracket matcher is limited in the user\'s own file while the review shows it, and no longer'] = MiniTest.new_set({
  parametrize = { { 'none' }, { 100 }, { 5 } },
})
T['the bracket matcher is limited in the user\'s own file while the review shows it, and no longer']['set before to'] = function(was)
  local top = setup()
  H.write(top .. '/b.lua', 'b = 2\n')
  child.fn.chdir(top)
  child.cmd('edit a.lua')
  child.lua('local was = ... _G.own = vim.api.nvim_get_current_buf() if was ~= "none" then vim.b.matchparen_timeout = was end', { was })
  local own = 'vim.b[_G.own].matchparen_timeout or "none"'
  local held = was == 5 and 5 or 30
  open(top)
  eq({ shown(), child.lua_get(own) }, { 'a.lua', held })
  child.type_keys(',]')
  eq({ shown(), child.lua_get(own) }, { 'b.lua', was })
  child.type_keys(',[')
  eq({ shown(), child.lua_get(own) }, { 'a.lua', held })
  child.cmd('tabclose')
  wait_for('review() == nil')
  child.lua('vim.wait(200)')
  eq(child.lua_get(own), was)
end

T['guard: in a staged review, a file staged again while git reads it shows the new staged copy once gone back to'] = function()
  local top = two_staged()
  child.type_keys(',]')
  H.write(top .. '/a.lua', FILE .. '-- end 2\n')
  H.git(top, 'add', 'a.lua')
  H.write(top .. '/a.lua', MOVED)
  child.lua([[
    local git = require('agent_review.git')
    local staged, top = git.staged_lines, ...
    git.staged_lines = function(...)
      local lines, unended = staged(...)
      git.staged_lines = staged
      vim.system({ 'git', '-C', top, 'add', 'a.lua' }):wait()
      return lines, unended
    end
  ]], { top })
  child.type_keys(',[')
  eq(new_side()[5], '-- end 2')
  child.type_keys(',]')
  child.type_keys(',[')
  eq({ shown(), new_side() }, { 'a.lua', vim.split(MOVED, '\n', { trimempty = true }) })
end

T['guard: in a staged review, a file whose staged copy git could not give is asked for again'] = function()
  two_staged()
  child.lua([[
    local git = require('agent_review.git')
    local staged = git.staged_lines
    git.staged_lines = function() git.staged_lines = staged return nil, 'git said no' end
  ]])
  child.type_keys(',]')
  eq({ shown(), notes() }, { 'a.lua', { 'agent-review: git said no' } })
  child.type_keys(',]')
  eq({ shown(), notes() }, { 'b.lua', {} })
end

T['guard: the user\'s own file closed since the review showed it: the next file is shown, with no error'] = function()
  local top = setup()
  H.write(top .. '/b.lua', 'b = 2\n')
  open(top)
  child.lua([[
    _G.own = review().new_buf
    vim.api.nvim_win_set_buf(review().new_win, vim.api.nvim_create_buf(true, false))
    vim.api.nvim_buf_delete(_G.own, { force = true })
    vim.api.nvim_set_current_win(review().panel_win)
  ]])
  child.type_keys('<Tab>')
  eq({ child.lua_get('vim.api.nvim_buf_is_valid(_G.own)'), shown(), notes() }, { false, 'b.lua', {} })
end

T['guard: in a working-tree review, a file deleted on disk since it was shown is shown so once gone back to'] = function()
  local top = setup()
  H.write(top .. '/b.lua', 'b = 2\n')
  open(top)
  child.type_keys(',]')
  eq({ shown(), child.lua_get('review().hidden or "none"') }, { 'b.lua', 'none' })
  child.type_keys(',[')
  vim.uv.fs_unlink(top .. '/b.lua')
  child.type_keys(',]')
  eq({ shown(), child.lua_get('review().hidden or "none"') }, { 'b.lua', 'new' })
end

T['guard: in a staged review, a file staged again after its deletion shows its text, also when gone to before the look'] = function()
  local top = H.repo()
  H.write(top .. '/a.lua', FILE)
  H.write(top .. '/b.lua', FILE)
  H.commit_all(top)
  H.write(top .. '/a.lua', FILE .. '-- end\n')
  H.write(top .. '/b.lua', FILE .. '-- end\n')
  H.git(top, 'add', 'a.lua')
  H.git(top, 'rm', '-q', '--cached', 'b.lua')
  local git = require('agent_review.git')
  assert(require('agent_review.session').create(top, {
    mode = 'staged', base_commit = git.base_commit(top, 'staged'), files = {},
  }))
  open(top)
  -- No look runs until the file is shown.
  child.lua('review().looking = true')
  H.git(top, 'add', 'b.lua')
  child.type_keys(',]')
  eq({ shown(), child.lua_get('review().hidden or "none"') }, { 'b.lua', 'new' })
  child.lua('review().looking = false')
  wait_for('review().row.status == "modified"')
  eq(child.lua_get('review().hidden or "none"'), 'none')
  eq(new_side(), vim.split(FILE .. '-- end\n', '\n', { trimempty = true }))
end

T['guard: in a staged review, no side can be typed in: not one of one empty line, nor one made modifiable, once gone back to'] = function()
  local top = H.repo()
  H.write(top .. '/a.lua', 'x\n')
  H.write(top .. '/b.lua', '\n')
  H.commit_all(top)
  H.write(top .. '/a.lua', '\n')
  H.write(top .. '/b.lua', 'x\n')
  H.git(top, 'add', 'a.lua', 'b.lua')
  local git = require('agent_review.git')
  assert(require('agent_review.session').create(top, {
    mode = 'staged', base_commit = git.base_commit(top, 'staged'), files = {},
  }))
  open(top)
  local open_to = '{ vim.bo[review().old_buf].modifiable, vim.bo[review().new_buf].modifiable }'
  eq({ shown(), child.lua_get(open_to) }, { 'a.lua', { false, false } })
  child.lua('vim.bo[review().old_buf].modifiable = true vim.bo[review().new_buf].modifiable = true')
  child.type_keys(',]')
  eq({ shown(), child.lua_get(open_to) }, { 'b.lua', { false, false } })
  child.type_keys(',[')
  eq({ shown(), child.lua_get(open_to) }, { 'a.lua', { false, false } })
end

T['the bracket matcher is limited in the user\'s own file from its first search, as when the old side closes under the cursor'] = function()
  local top = setup()
  H.write(top .. '/d.lua', '(\n')
  open(top)
  -- The matcher runs at WinEnter too, before the file is all shown.
  child.lua([[
    _G.limits = {}
    vim.api.nvim_create_autocmd('WinEnter', { callback = function()
      if vim.fn.expand('%:t') == 'd.lua' then table.insert(_G.limits, vim.b.matchparen_timeout or 'none') end
    end })
    vim.api.nvim_set_current_win(review().old_win)
  ]])
  child.type_keys(',]')
  eq({ shown(), child.lua_get('review().hidden') }, { 'd.lua', 'old' })
  eq({ child.lua_get('#_G.limits > 0'), child.lua('return vim.tbl_filter(function(l) return l ~= 30 end, _G.limits)') }, { true, {} })
end

T['the bracket matcher stays limited in the file shown when Neovim refuses the next one, which gets no limit'] = function()
  local top = setup()
  H.write(top .. '/b.lua', 'b = 2\n')
  open(top)
  child.o.hidden = false
  child.lua('vim.api.nvim_set_current_win(review().new_win) vim.api.nvim_buf_set_lines(0, 0, 1, false, { "typed" })')
  child.type_keys(',]')
  eq({ shown(), #notes() }, { 'a.lua', 1 })
  eq({ child.lua_get('vim.b[review().new_buf].matchparen_timeout'), child.lua_get('vim.b[vim.fn.bufnr("b.lua")].matchparen_timeout or "none"') },
    { 30, 'none' })
end

T['guard: in a staged review whose new side is gone, a next file that Neovim refuses gives its reason alone'] = function()
  local top = two_staged()
  H.write(top .. '/other.txt', 'x\n')
  child.o.hidden = false
  child.lua([[
    local side, path = review().new_buf, ...
    vim.api.nvim_set_current_win(review().new_win)
    vim.cmd('edit ' .. path)
    pcall(vim.api.nvim_buf_delete, side, { force = true })
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'typed' })
    vim.api.nvim_set_current_win(review().panel_win)
  ]], { top .. '/other.txt' })
  child.type_keys('<Tab>')
  eq({ shown(), notes() }, { 'a.lua', { 'agent-review: other.txt has unsaved text; save it first' } })
end

T['the bracket matcher is limited when nothing says how long it may search, as when its plugin is off'] = function()
  child.lua('vim.g.matchparen_timeout = nil')
  two_staged()
  eq({ shown(), child.lua_get(LIMITS) }, { 'a.lua', { 30, 30 } })
end

T['guard: a limit for the bracket matcher the user sets while the review shows the file stays'] = function()
  local top = setup()
  H.write(top .. '/b.lua', 'b = 2\n')
  open(top)
  child.lua('_G.own = review().new_buf vim.b[_G.own].matchparen_timeout = 200')
  child.type_keys(',]')
  eq({ shown(), child.lua_get('vim.b[_G.own].matchparen_timeout') }, { 'b.lua', 200 })
end

return T
