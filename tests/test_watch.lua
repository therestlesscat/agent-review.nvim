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
      child.o.columns, child.o.lines = 160, 40
      child.lua([[
        _G.notes = {}
        vim.notify = function(msg) table.insert(_G.notes, msg) end
        vim.g.maplocalleader = ','
        require('agent-review').setup({ poll_interval_ms = 100 })
        function _G.review() return require('agent_review.ui.layout').current() end
        function _G.wins()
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
  assert(store.mark_sent(dir, { 'C1' }, 1))
  return top, dir
end

local function open(top)
  child.fn.chdir(top)
  child.cmd('AgentReview open')
end

-- Writes a reply to `id` as `agent-review reply` does: a file renamed in.
local function answer(dir, id, verdict, body)
  assert(reply.write(dir, { comment = id, verdict = verdict or 'fixed', body = body or 'Done.', files = {} }))
end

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

return T
