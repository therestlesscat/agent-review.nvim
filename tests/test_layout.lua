-- The review tab (lua/agent_review/ui/layout.lua) and :AgentReview, in a
-- Neovim of its own.
local H = dofile('tests/helpers.lua')
local eq = MiniTest.expect.equality

local child = MiniTest.new_child_neovim()

local T = MiniTest.new_set({
  hooks = {
    pre_case = function()
      child.restart({ '--cmd', 'set runtimepath^=' .. vim.fn.fnameescape(H.root) })
      -- Closing an open review asks whether to finish it.
      H.leave_open(child)
      child.lua([[
        _G.notes = {}
        vim.notify = function(msg) table.insert(_G.notes, msg) end
        -- The windows of the review in this tab, by what they are: by the
        -- review's own handles while it is open, as a side can be hidden;
        -- nil for a hidden side, and for a hidden panel. `count` counts every
        -- window of the tab.
        function _G.wins()
          local w = vim.api.nvim_tabpage_list_wins(0)
          local r = require('agent_review.ui.layout').current()
          if not r then return { panel = w[1], old = w[2], new = w[3], count = #w } end
          local function shown(win) return vim.api.nvim_win_is_valid(win) and win or nil end
          return { panel = shown(r.panel_win), old = shown(r.old_win), new = shown(r.new_win), count = #w }
        end
        function _G.look(name)
          local win = wins()[name]
          local buf = vim.api.nvim_win_get_buf(win)
          return {
            name = vim.api.nvim_buf_get_name(buf), lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false),
            diff = vim.wo[win].diff, bar = vim.wo[win].winbar, ft = vim.bo[buf].filetype,
            modifiable = vim.bo[buf].modifiable, listed = vim.bo[buf].buflisted,
          }
        end
        -- The highlight groups of the diff on each line of a window.
        function _G.diff_of(name)
          return vim.api.nvim_win_call(wins()[name], function()
            local out = {}
            for n = 1, vim.fn.line('$') do
              out[n] = vim.fn.synIDattr(vim.fn.diff_hlID(n, 1), 'name')
            end
            return out
          end)
        end
        -- Presses the keys in the panel, on the line that has the text.
        function _G.press(text, keys)
          vim.api.nvim_set_current_win(wins().panel)
          vim.fn.cursor(1, 1)
          vim.fn.search('\\V' .. text, 'cW')
          vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(keys, true, true, true), 'mx', false)
        end
      ]])
    end,
    post_once = child.stop,
  },
})

local function look(name) return child.lua('return look(...)', { name }) end
local function diff_of(name) return child.lua('return diff_of(...)', { name }) end
local function press(text, keys) child.lua('press(...)', { text, keys }) end
local function notes() return child.lua('local n = _G.notes _G.notes = {} return n') end
-- The lines of the panel but the foot, which the tests of keys look at.
local function panel()
  local lines = look('panel').lines
  if lines[#lines] == '? help' then lines = vim.list_slice(lines, 1, #lines - 2) end
  return lines
end
local function tabs() return child.fn.tabpagenr('$') end
-- The side the review of this tab hides, 'old' or 'new'; nil when both show.
local function hidden() return child.lua('return require("agent_review.ui.layout").current().hidden or false') end

-- Goes to the review window `name`.
local function go(name) child.lua('vim.api.nvim_set_current_win(wins()[...])', { name }) end

-- The name of the review window the cursor is in.
local function where()
  return child.lua([[
    for name, win in pairs(wins()) do
      if win == vim.api.nvim_get_current_win() then return name end
    end
  ]])
end

-- A repository whose files are `before` in its commit and `after` on disk;
-- false for a file that is gone.
local function repo(before, after)
  local top = H.repo()
  for path, text in pairs(before) do H.write(top .. '/' .. path, text) end
  H.write(top .. '/.keep', '')
  H.commit_all(top)
  for path, text in pairs(after) do
    if text then H.write(top .. '/' .. path, text) else vim.uv.fs_unlink(top .. '/' .. path) end
  end
  return top
end

-- Creates a session of `top` and returns its id.
local function session(top, mode, ref)
  local git = require('agent_review.git')
  local base = git.base_commit(top, mode or 'worktree', ref)
  return assert(require('agent_review.session').create(top, {
    mode = mode or 'worktree', base_ref = ref, base_commit = base, files = {},
  }))
end

local function dir_of(top, id) return top .. '/.agent-review/' .. id end

-- Keeps the panel, and the sides beside each other, also in a narrow Neovim,
-- for a case that looks at them so; `more` holds other settings.
local function never_stacked(more)
  child.lua([[require("agent-review").setup(vim.tbl_extend("force",
    { stack_sides_when_columns_below = 0, hide_files_panel = { enabled = false } }, ...))]], { more or {} })
end

-- A repository with a session, opened in the child; returns both.
local function opened(before, after, mode)
  local top = repo(before, after)
  local id = session(top, mode)
  child.fn.chdir(top)
  child.cmd('AgentReview open')
  eq(notes(), {})
  return top, id
end

local TWO = { ['a.lua'] = 'one\ntwo\nthree\n', ['b.lua'] = 'x\n' }
local TWO_AFTER = { ['a.lua'] = 'one\nTWO\nthree\n', ['b.lua'] = 'y\n' }

-- The options a window of the user must not have from the review.
local function plain()
  return child.lua([[
    local o = vim.wo
    return { o.diff, o.winbar, o.foldmethod, o.scrollbind, o.cursorbind, o.wrap, o.foldcolumn }
  ]])
end
local PLAIN = { false, '', 'manual', false, false, true, '0' }

-- The number of reviews that are open: each has a panel.
local function known()
  return child.lua([[return #vim.tbl_filter(function(buf)
    return vim.api.nvim_buf_get_name(buf):find('^agent%-review://.*/files$') ~= nil
  end, vim.api.nvim_list_bufs())]])
end

-- What is left when the only review is closed: nothing of it.
local function eq_gone(top)
  eq({ tabs(), known(), child.o.scrollopt, notes() }, { 1, 0, 'ver,jump', {} })
  for _, name in ipairs(child.lua('return vim.tbl_map(vim.api.nvim_buf_get_name, vim.api.nvim_list_bufs())')) do
    eq({ name, vim.startswith(name, 'agent-review://') }, { name, false })
  end
  eq(child.lua([[return vim.tbl_filter(function(event)
    return (event.group_name or ''):find('agent_review', 1, true) ~= nil
  end, vim.api.nvim_get_autocmds({ event = { 'WinClosed', 'BufEnter' } }))]]), {})
  -- What went wrong after the command, if anything.
  eq(child.v.errmsg, '')
  child.cmd('edit ' .. top .. '/a.lua')
  eq({ child.wo.diff, child.wo.winbar }, { false, '' })
end


T['the notice'] = MiniTest.new_set()

-- What the child says of a review that the tool `tool` started.
local function notice_of(tool)
  return child.lua('return require("agent_review.version").notice({ tool = ... })', { tool })
end

T['the notice']['names the side to update when the versions differ'] = function()
  local own = child.lua('return require("agent_review.version").version')
  eq(notice_of({ version = '99.0.0' }), ('the agent runs 99.0.0, this Neovim %s: update the plugin in Neovim'):format(own))
  eq(notice_of({ version = '0.0.1' }),
    ("the agent runs 0.0.1, this Neovim %s: update the agent's plugin (README, Updating)"):format(own))
  for _, odd in ipairs({ 'garbage', '1.2.3junk', '' }) do
    eq({ odd, notice_of({ version = odd }) },
      { odd, ('the agent runs %s, this Neovim %s: update the older one (README, Updating)'):format(odd, own) })
  end
  eq(notice_of({ version = 'a\nb' }),
    ('the agent runs a^Jb, this Neovim %s: update the older one (README, Updating)'):format(own))
end

T['the notice']['says nothing of the same version or of a tool it cannot read'] = function()
  local own = child.lua('return require("agent_review.version").version')
  eq(notice_of({ version = own }), vim.NIL)
  -- What follows a + names a build, which says nothing of the version.
  eq(notice_of({ version = own .. '+abc' }), vim.NIL)
  eq(notice_of({ version = own .. '+a+b' }), vim.NIL)
  eq(child.lua('return require("agent_review.version").notice({}) == nil'), true)
  for _, tool in ipairs({ 5, 'x', { version = 5 }, { path = '/a' } }) do
    eq({ tool, notice_of(tool) }, { tool, vim.NIL })
  end
end

-- A repository with a session that the tool at `version` started.
local function started_by(version)
  local top = repo(TWO, TWO_AFTER)
  local git = require('agent_review.git')
  local id = assert(require('agent_review.session').create(top, {
    mode = 'worktree', base_commit = git.base_commit(top, 'worktree'), files = {},
    tool = { version = version, path = H.tool },
  }))
  return top, id
end

T['the notice']['is given once, when the review opens in a new tab'] = function()
  local top = started_by('99.0.0')
  child.fn.chdir(top)
  child.cmd('AgentReview open')
  local own = child.lua('return require("agent_review.version").version')
  eq(notes(), { ('agent-review: the agent runs 99.0.0, this Neovim %s: update the plugin in Neovim'):format(own) })
  child.cmd('tabfirst')
  child.cmd('AgentReview open')
  eq({ notes(), tabs() }, { {}, 2 })
end

T['the notice']['opened from the agent, joins the one message that says where the review is'] = function()
  local top, id = started_by('99.0.0')
  -- Wide enough for the whole message that says where the review is.
  child.o.columns = 120
  local own = child.lua('return require("agent_review.version").version')
  child.lua([[
    _G.levels = {}
    local notify = vim.notify
    vim.notify = function(msg, level) table.insert(_G.levels, level) notify(msg, level) end
  ]])
  eq(child.lua('return require("agent_review.command").remote(...)', { id, top }), 'OPENED')
  eq(notes(), {
    ('agent-review: the review is ready in tab 2 (:AgentReview open goes there); '
      .. 'the agent runs 99.0.0, this Neovim %s: update the plugin in Neovim'):format(own),
  })
  -- Asked again, the review is there already.
  eq(child.lua('return require("agent_review.command").remote(...)', { id, top }), 'OPENED')
  eq(notes(), { 'agent-review: the review is ready in tab 2 (:AgentReview open goes there)' })
  -- A warning with the notice, as without the agent's terminal.
  eq(child.lua_get('_G.levels'), { vim.log.levels.WARN, vim.log.levels.INFO })
end

T['the notice']['guard: a review the tool started at this version opens without one'] = function()
  local top = started_by(require('agent_review.version').version)
  child.fn.chdir(top)
  child.cmd('AgentReview open')
  eq(notes(), {})
end

T['open shows the panel and the two sides of the first file'] = function()
  local top, id = opened(TWO, TWO_AFTER)
  eq({ tabs(), child.lua_get('wins().count'), where() }, { 2, 3, 'new' })
  local base = H.git(top, 'rev-parse', 'HEAD'):sub(1, 7)
  local prefix = 'agent-review://' .. id .. '/'
  eq(look('panel'), {
    name = prefix .. 'files', diff = false, bar = '', ft = '', modifiable = false, listed = false,
    lines = { 'Working tree · 2 files', '', '', 'M a.lua', 'M b.lua', '', '? help' },
  })
  eq(look('old'), {
    name = prefix .. 'old/a.lua', diff = true, bar = 'old · HEAD ' .. base, ft = 'lua', modifiable = false,
    listed = false, lines = { 'one', 'two', 'three' },
  })
  eq(look('new'), {
    name = top .. '/a.lua', diff = true, bar = 'new · working tree', ft = 'lua', modifiable = true,
    listed = true, lines = { 'one', 'TWO', 'three' },
  })
  eq({ diff_of('old'), diff_of('new') }, { { '', 'DiffText', '' }, { '', 'DiffText', '' } })
  eq(child.lua('return vim.api.nvim_win_get_width(wins().panel)'), 32)
end

T['the panel has the width that was set, and keeps it'] = function()
  child.lua('require("agent-review").setup({ panel_width = 20 })')
  child.o.equalalways = false
  opened(TWO, TWO_AFTER)
  eq(child.lua('return vim.api.nvim_win_get_width(wins().panel)'), 20)
  eq(child.lua('return vim.api.nvim_win_get_cursor(wins().panel)[1]'), 4)
  local old, new = unpack(child.lua('local w = wins() return { vim.api.nvim_win_get_width(w.old), vim.api.nvim_win_get_width(w.new) }'))
  eq(math.abs(old - new) <= 1, true)
end

T['the open file is marked in the panel'] = function()
  opened(TWO, TWO_AFTER)
  local function marked()
    return child.lua([[
      local buf = vim.api.nvim_win_get_buf(wins().panel)
      local out = {}
      for _, ns in pairs(vim.api.nvim_get_namespaces()) do
        for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, {})) do
          table.insert(out, vim.api.nvim_buf_get_lines(buf, mark[2], mark[2] + 1, false)[1] or 'no line')
        end
      end
      return out
    ]])
  end
  eq(marked(), { 'M a.lua' })
  press('b.lua', '<CR>')
  eq(marked(), { 'M b.lua' })
end

-- The panel's cursor line, and its first and last lines on screen.
local function panel_view()
  return child.lua([[return vim.api.nvim_win_call(wins().panel, function()
    return { vim.fn.line('.'), vim.fn.line('w0'), vim.fn.line('w$') }
  end)]])
end

-- Forty added files, f01.lua to f40.lua: file n is on line 3 + n of the panel.
local MANY = {}
for n = 1, 40 do MANY[('f%02d.lua'):format(n)] = 'new\n' end

-- Opens MANY in a Neovim too low for the panel to show them all.
local function opened_many()
  child.o.lines = 24
  child.g.maplocalleader = ','
  return opened({}, MANY)
end

T['next file scrolls the panel to the file it opens'] = function()
  local top = opened_many()
  -- One press a request: the keys come to the new file's buffer after it is shown.
  for n = 2, 31 do
    child.type_keys(',]')
    eq(look('new').name, ('%s/f%02d.lua'):format(top, n))
  end
  local at, first, last = unpack(panel_view())
  eq({ at, first <= at and at <= last }, { 34, true })
end

T['previous file scrolls the panel back to the file it opens'] = function()
  local top = opened_many()
  press('f40.lua', '<CR>')
  eq(panel_view()[1], 43)
  for _ = 39, 10, -1 do child.type_keys(',[') end
  eq(look('new').name, top .. '/f10.lua')
  local at, first, last = unpack(panel_view())
  eq({ at, first <= at and at <= last }, { 13, true })
end

local ABC = { ['a.lua'] = 'a\n', ['b.lua'] = 'b\n', ['c.lua'] = 'c\n', ['d.lua'] = 'd\n' }

T['the panel\'s cursor stays on its file when a file comes in above it'] = function()
  local top = opened(ABC, { ['a.lua'] = 'A\n', ['c.lua'] = 'C\n' })
  go('panel')
  child.fn.cursor(5, 3)
  eq(child.fn.getline('.'), 'M c.lua')
  H.write(top .. '/b.lua', 'B\n')
  child.cmd('AgentReview refresh')
  eq({ child.fn.getline('.'), child.fn.col('.'), look('new').name }, { 'M c.lua', 3, top .. '/a.lua' })
end

T['guard: a draw that keeps the open file leaves the panel\'s cursor where it is'] = function()
  local top = opened(TWO, TWO_AFTER)
  go('panel')
  child.fn.cursor(5, 3)
  child.cmd('AgentReview refresh')
  eq({ child.fn.line('.'), child.fn.col('.'), look('new').name }, { 5, 3, top .. '/a.lua' })
end

T['guard: the panel\'s cursor keeps its line when its file is gone'] = function()
  local top = opened(ABC, { ['a.lua'] = 'A\n', ['b.lua'] = 'B\n', ['c.lua'] = 'C\n', ['d.lua'] = 'D\n' })
  go('panel')
  child.fn.cursor(6, 1)
  H.write(top .. '/c.lua', 'c\n')
  child.cmd('AgentReview refresh')
  eq({ child.fn.line('.'), child.fn.getline('.') }, { 6, 'M d.lua' })
end

T['guard: a draw keeps the panel scrolled sideways'] = function()
  local long = ('long_'):rep(12) .. '.lua'
  opened({ [long] = 'a\n' }, { [long] = 'A\n' })
  go('panel')
  child.fn.cursor(4, 1)
  child.type_keys('10zl')
  eq(child.fn.winsaveview().leftcol, 10)
  child.cmd('AgentReview refresh')
  eq(child.fn.winsaveview().leftcol, 10)
end

T['a refresh while the panel\'s window holds another buffer follows the file it opens'] = function()
  local top = opened(ABC, { ['a.lua'] = 'A\n', ['b.lua'] = 'B\n', ['c.lua'] = 'C\n' })
  go('panel')
  child.fn.cursor(6, 1)
  child.cmd('enew')
  H.write(top .. '/a.lua', 'a\n')
  child.cmd('AgentReview refresh')
  eq({ look('panel').lines[4], panel_view()[1], look('new').name }, { 'M b.lua', 4, top .. '/b.lua' })
end

-- The text of the panel's cursor line.
local function panel_line()
  return child.lua('return vim.api.nvim_win_call(wins().panel, function() return vim.fn.getline(".") end)')
end

local TREE = { ['a/x.lua'] = 'x\n', ['a/y.lua'] = 'y\n', ['b/z.lua'] = 'z\n' }
local TREE_AFTER = { ['a/x.lua'] = 'X\n', ['a/y.lua'] = 'Y\n', ['b/z.lua'] = 'Z\n' }

T['a step into a closed folder opens it, and the panel\'s cursor goes to the file'] = function()
  child.g.maplocalleader = ','
  local top = opened(TREE, TREE_AFTER)
  press('▾ b/', '<CR>')
  eq(panel(), { 'Working tree · 3 files', '', '', '▾ a/', '  M x.lua', '  M y.lua', '▸ b/' })
  go('new')
  child.type_keys(',]')
  -- A step inside a/ leaves b/ closed.
  eq({ look('new').name, panel()[7] }, { top .. '/a/y.lua', '▸ b/' })
  child.type_keys(',]')
  eq({ look('new').name, panel()[7], panel_line() }, { top .. '/b/z.lua', '▾ b/', '  M z.lua' })
end

T['going round to a file in a closed folder opens it, and the panel\'s cursor goes to the file'] = function()
  child.g.maplocalleader = ','
  local top = opened(TREE, TREE_AFTER)
  child.type_keys('2,]')
  press('▾ a/', '<CR>')
  child.lua('vim.api.nvim_set_current_win(wins().new)')
  eq({ look('new').name, panel()[4] }, { top .. '/b/z.lua', '▸ a/' })
  child.type_keys(',]')
  eq({ look('new').name, panel()[4], panel_line() }, { top .. '/a/x.lua', '▾ a/', '  M x.lua' })
end

T['guard: a count that leads back to the open file leaves the cursor and an opened fold'] = function()
  child.g.maplocalleader = ','
  local rest = ('same\n'):rep(30)
  local top = opened({ ['a.lua'] = 'a\n', ['b.lua'] = 'b\n' .. rest }, { ['a.lua'] = 'A\n', ['b.lua'] = 'B\n' .. rest })
  child.type_keys(',]')
  child.fn.cursor(20, 3)
  eq({ look('new').name, child.fn.foldclosed(20) > 0 }, { top .. '/b.lua', true })
  child.type_keys('zo')
  child.type_keys('4,]')
  eq({ look('new').name, child.fn.line('.'), child.fn.foldclosed(20) }, { top .. '/b.lua', 20, -1 })
end

T['the first file and next file follow the panel\'s order, folders first'] = function()
  child.g.maplocalleader = ','
  local top = opened({ ['a.lua'] = 'a\n', ['b/c.lua'] = 'c\n' }, { ['a.lua'] = 'A\n', ['b/c.lua'] = 'C\n' })
  eq({ panel(), look('new').name }, { { 'Working tree · 2 files', '', '', '▾ b/', '  M c.lua', 'M a.lua' }, top .. '/b/c.lua' })
  child.type_keys(',]')
  eq({ look('new').name, panel_line() }, { top .. '/a.lua', 'M a.lua' })
end

T['<CR> on a folder closes it and opens it again, and shows no other file'] = function()
  local top = opened(TREE, TREE_AFTER)
  press('▾ a/', '<CR>')
  eq({ panel(), child.fn.line('.'), where(), look('new').name },
    { { 'Working tree · 3 files', '', '', '▸ a/', '▾ b/', '  M z.lua' }, 4, 'panel', top .. '/a/x.lua' })
  child.type_keys('<CR>')
  eq({ panel()[4], panel()[5], child.fn.line('.'), look('new').name }, { '▾ a/', '  M x.lua', 4, top .. '/a/x.lua' })
end

T['a refresh that loses the open file opens the first in the panel\'s order, and the cursor follows'] = function()
  local top = opened({ ['a.lua'] = 'a\n', ['b/c.lua'] = 'c\n', ['d/e.lua'] = 'e\n' },
    { ['a.lua'] = 'A\n', ['b/c.lua'] = 'C\n', ['d/e.lua'] = 'E\n' })
  eq(look('new').name, top .. '/b/c.lua')
  go('panel')
  child.fn.cursor(8, 1)
  H.write(top .. '/b/c.lua', 'c\n')
  child.cmd('AgentReview refresh')
  eq({ look('new').name, panel_line() }, { top .. '/d/e.lua', '  M e.lua' })
end

T['a closed folder stays closed after a refresh'] = function()
  local top = opened(TREE, TREE_AFTER)
  press('▾ b/', '<CR>')
  H.write(top .. '/c.lua', 'new\n')
  child.cmd('AgentReview refresh')
  eq(panel(), { 'Working tree · 4 files', '', '', '▾ a/', '  M x.lua', '  M y.lua', '▸ b/', 'A c.lua' })
end

T['a closed folder stays closed when its line of joined folders splits'] = function()
  local top = opened({ ['lua/agent/x.lua'] = 'x\n' }, { ['lua/agent/x.lua'] = 'X\n' })
  press('▾ lua/agent/', '<CR>')
  eq(panel()[4], '▸ lua/agent/')
  H.write(top .. '/lua/y.lua', 'new\n')
  child.cmd('AgentReview refresh')
  eq(panel(), { 'Working tree · 2 files', '', '', '▾ lua/', '  ▸ agent/', '  A y.lua' })
  -- And back: the line is joined again, still closed.
  vim.uv.fs_unlink(top .. '/lua/y.lua')
  child.cmd('AgentReview refresh')
  eq(panel(), { 'Working tree · 1 file', '', '', '▸ lua/agent/' })
end

T['a closed folder stays closed when it is joined into one line'] = function()
  local top = opened({ ['one/g.lua'] = 'g\n', ['one/two/three/x.lua'] = 'x\n' },
    { ['one/g.lua'] = 'G\n', ['one/two/three/x.lua'] = 'X\n' })
  eq(panel()[4], '▾ one/')
  press('▾ one/', '<CR>')
  H.write(top .. '/one/g.lua', 'g\n')
  child.cmd('AgentReview refresh')
  eq(panel(), { 'Working tree · 1 file', '', '', '▸ one/two/three/' })
  child.type_keys('<CR>')
  eq(panel(), { 'Working tree · 1 file', '', '', '▾ one/two/three/', '  M x.lua' })
end

-- The text of the panel's line marked as the open file's, or false.
local function marked_line()
  return child.lua([[
    local buf = vim.api.nvim_win_get_buf(wins().panel)
    local ns = vim.api.nvim_create_namespace('agent_review_panel')
    local m = vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, {})
    return m[1] and vim.api.nvim_buf_get_lines(buf, m[1][2], m[1][2] + 1, false)[1] or false
  ]])
end

T['the panel\'s cursor stays on a folder\'s line when a line comes in above it'] = function()
  local top = opened(TREE, TREE_AFTER)
  go('panel')
  child.fn.cursor(7, 1)
  eq(child.fn.getline('.'), '▾ b/')
  H.write(top .. '/a/w.lua', 'w\n')
  child.cmd('AgentReview refresh')
  eq({ child.fn.line('.'), child.fn.getline('.') }, { 8, '▾ b/' })
end

T['a closed folder that holds the open file stays closed after a refresh, and is marked'] = function()
  local top = opened(TREE, TREE_AFTER)
  eq(look('new').name, top .. '/a/x.lua')
  press('▾ a/', '<CR>')
  child.cmd('AgentReview refresh')
  eq({ panel()[4], marked_line(), look('new').name }, { '▸ a/', '▸ a/', top .. '/a/x.lua' })
end

T['a closed inner folder that holds the open file is marked'] = function()
  local top = opened({ ['a/y/z.lua'] = 'z\n', ['a/x.lua'] = 'x\n' }, { ['a/y/z.lua'] = 'Z\n', ['a/x.lua'] = 'X\n' })
  eq(look('new').name, top .. '/a/y/z.lua')
  press('▾ y/', '<CR>')
  eq(marked_line(), '  ▸ y/')
end

T['a step opens every closed folder above the file, and only those'] = function()
  child.g.maplocalleader = ','
  local top = opened({ ['a/y/z.lua'] = 'z\n', ['a/w/v.lua'] = 'v\n', ['b.lua'] = 'b\n' },
    { ['a/y/z.lua'] = 'Z\n', ['a/w/v.lua'] = 'V\n', ['b.lua'] = 'B\n' })
  eq(panel(), { 'Working tree · 3 files', '', '', '▾ a/', '  ▾ w/', '    M v.lua', '  ▾ y/', '    M z.lua', 'M b.lua' })
  go('new')
  child.type_keys(',]')
  child.type_keys(',]')
  eq(look('new').name, top .. '/b.lua')
  press('▾ w/', '<CR>')
  press('▾ y/', '<CR>')
  press('▾ a/', '<CR>')
  go('new')
  child.type_keys(',[')
  eq({ look('new').name, panel_line(), panel() },
    { top .. '/a/y/z.lua', '    M z.lua', { 'Working tree · 3 files', '', '', '▾ a/', '  ▸ w/', '  ▾ y/', '    M z.lua', 'M b.lua' } })
end

T['a step leaves a closed folder under "Not shown" closed'] = function()
  child.g.maplocalleader = ','
  local top = opened({ ['a.lua'] = 'a\n', ['img/x.lua'] = 'x\n', ['img/logo.png'] = 'p\0q\n' },
    { ['a.lua'] = 'A\n', ['img/x.lua'] = 'X\n', ['img/logo.png'] = 'p\0r\n' })
  eq(panel(), { 'Working tree · 3 files', '', '', '▾ img/', '  M x.lua', 'M a.lua', '', 'Not shown', '▾ img/', '  M logo.png  binary' })
  go('new')
  child.type_keys(',]')
  eq(look('new').name, top .. '/a.lua')
  press('Not shown', 'j<CR>')
  press('▾ img/', '<CR>')
  eq({ panel()[4], panel()[8] }, { '▸ img/', '▸ img/' })
  go('new')
  child.type_keys(',[')
  eq({ look('new').name, panel()[4], panel()[9] }, { top .. '/img/x.lua', '▾ img/', '▸ img/' })
end

-- nvim-web-devicons in the child as a stand-in: `get_icon` is `body`, Lua code
-- with `name` and `opts`.
local function devicons(body)
  child.lua('package.preload["nvim-web-devicons"] = function() return { get_icon = function(name, ext, opts) '
    .. body .. ' end } end')
end

-- The icons coloured in the panel: the text each mark covers, and its group.
local function icon_marks()
  return child.lua([[
    local buf = vim.api.nvim_win_get_buf(wins().panel)
    local out = {}
    for _, name in ipairs({ 'agent_review_panel_icons', 'agent_review_panel' }) do
      local ns = vim.api.nvim_create_namespace(name)
      for _, m in ipairs(vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })) do
        if m[4].hl_group then
          local line = vim.api.nvim_buf_get_lines(buf, m[2], m[2] + 1, false)[1]
          table.insert(out, { name, m[2] + 1, line:sub(m[3] + 1, m[4].end_col), m[4].hl_group })
        end
      end
    end
    return out
  ]])
end

T['with nvim-web-devicons, the panel shows icons in their colours'] = function()
  devicons('_G.asked = { name, ext, opts and opts.default } return "I", "DevIconTest"')
  opened({ ['a/x.lua'] = 'x\n' }, { ['a/x.lua'] = 'X\n' })
  eq(panel(), { 'Working tree · 1 file', '', '', '▾ \239\129\188 a/', '  M I x.lua' })
  eq(child.lua('return _G.asked'), { 'x.lua', vim.NIL, true })
  eq(icon_marks(), {
    { 'agent_review_panel_icons', 4, '\239\129\188', 'AgentReviewFolder' }, { 'agent_review_panel_icons', 5, 'I', 'DevIconTest' },
  })
  eq(child.lua('return vim.api.nvim_get_hl(0, { name = "AgentReviewFolder" }).link'), 'Directory')
end

T['without nvim-web-devicons, or with panel_icons off, there are no icons'] = function()
  opened({ ['a/x.lua'] = 'x\n' }, { ['a/x.lua'] = 'X\n' })
  eq({ panel()[4], panel()[5], icon_marks() }, { '▾ a/', '  M x.lua', {} })
  devicons('return "I", "DevIconTest"')
  child.lua('require("agent-review").setup({ panel_icons = false })')
  child.cmd('AgentReview refresh')
  eq({ panel()[4], panel()[5], icon_marks() }, { '▾ a/', '  M x.lua', {} })
  -- On again: the next draw shows them.
  child.lua('require("agent-review").setup({})')
  child.cmd('AgentReview refresh')
  eq({ panel()[4], panel()[5] }, { '▾ \239\129\188 a/', '  M I x.lua' })
end

T['an icon that cannot be had is left out, and nothing is said'] = function()
  devicons('if name == "x.lua" then error("no icon") end if name == "y.lua" then return nil end '
    .. 'if name == "w.lua" then return "" end return "I"')
  opened({ ['a/w.lua'] = 'w\n', ['a/x.lua'] = 'x\n', ['a/y.lua'] = 'y\n', ['a/z.lua'] = 'z\n' },
    { ['a/w.lua'] = 'W\n', ['a/x.lua'] = 'X\n', ['a/y.lua'] = 'Y\n', ['a/z.lua'] = 'Z\n' })
  eq(panel(), { 'Working tree · 4 files', '', '', '▾ \239\129\188 a/', '  M w.lua', '  M x.lua', '  M y.lua', '  M I z.lua' })
  eq({ notes(), child.v.errmsg }, { {}, '' })
  eq(icon_marks(), { { 'agent_review_panel_icons', 4, '\239\129\188', 'AgentReviewFolder' } })
end

T['the sides scroll together'] = function()
  local lines = {}
  for n = 1, 200 do lines[n] = 'line ' .. n end
  local before = table.concat(lines, '\n') .. '\n'
  opened({ ['a.txt'] = before }, { ['a.txt'] = 'new first\n' .. before:gsub('line 100\n', 'changed\n') })
  child.cmd('set nofoldenable')
  child.lua('vim.api.nvim_win_call(wins().old, function() vim.cmd("setlocal nofoldenable") end)')
  child.type_keys('100', '<C-e>')
  local function tops() return child.lua('local w = wins() return { vim.fn.line("w0", w.old), vim.fn.line("w0", w.new) }') end
  eq(tops(), { 100, 101 })
end

T['guard: the sides are level for a file that was left half way down'] = function()
  local lines = {}
  for n = 1, 200 do lines[n] = 'line ' .. n end
  local before = table.concat(lines, '\n') .. '\n'
  child.o.diffopt = 'internal,filler,closeoff,context:9999'
  opened({ ['a.txt'] = before, ['b.txt'] = 'x\n' }, { ['a.txt'] = 'new first\n' .. before, ['b.txt'] = 'y\n' })
  child.cmd('normal! 150Gzt')
  press('b.txt', '<CR>')
  press('a.txt', '<CR>')
  child.cmd('redraw')
  local tops = child.lua('local w = wins() return { vim.fn.line("w0", w.old), vim.fn.line("w0", w.new) }')
  eq({ tops[2] - tops[1], tops[2] > 100, child.fn.line('.') }, { 1, true, 150 })
end

T['guard: the sides are level for a file that was left half way down before the review'] = function()
  never_stacked()
  local lines = {}
  for n = 1, 200 do lines[n] = 'line ' .. n end
  local before = table.concat(lines, '\n') .. '\n'
  child.o.diffopt = 'internal,filler,closeoff,context:9999'
  local top = repo({ ['a.txt'] = before }, { ['a.txt'] = (before:gsub('line 150\n', 'new\nline 150\n')) })
  session(top)
  child.fn.chdir(top)
  child.cmd('edit a.txt | normal! 60Gzt')
  child.cmd('enew')
  child.cmd('AgentReview open')
  child.cmd('redraw')
  local tops = child.lua('local w = wins() return { vim.fn.line("w0", w.old), vim.fn.line("w0", w.new) }')
  eq({ tops[1], tops[2], child.fn.line('.') }, { 141, 141, 150 })
end

-- The text of 300 numbered lines, those in `changed` replaced, by number.
local function numbered(changed)
  local lines = {}
  for n = 1, 300 do lines[n] = changed and changed[n] or ('line ' .. n) end
  return table.concat(lines, '\n') .. '\n'
end

-- The line the cursor is on in the old and the new side.
local function cursors()
  return child.lua('local w = wins() return { vim.fn.line(".", w.old), vim.fn.line(".", w.new) }')
end

-- The first line of the closed fold that holds line 1, in the old and the
-- new side; -1 where line 1 is in no closed fold.
local function top_folds()
  return child.lua([[
    local w = wins()
    local function of(win) return vim.api.nvim_win_call(win, function() return vim.fn.foldclosed(1) end) end
    return { of(w.old), of(w.new) }
  ]])
end

T['a file opens at its first change, with no jump of its own'] = function()
  opened({ ['a.txt'] = numbered() }, { ['a.txt'] = numbered({ [290] = 'changed' }) })
  eq({ cursors(), top_folds() }, { { 290, 290 }, { 1, 1 } })
  -- ]c alone would leave a jump to line 1 of the file in each side.
  eq(child.lua([[
    local w, out = wins(), {}
    for _, name in ipairs({ 'old', 'new' }) do
      local buf = vim.api.nvim_win_get_buf(w[name])
      for _, jump in ipairs(vim.fn.getjumplist(w[name])[1]) do
        if jump.bufnr == buf then table.insert(out, name .. ' ' .. jump.lnum) end
      end
    end
    return out
  ]]), {})
end

T['a scheduled zx of the user leaves the lines above the first change folded'] = function()
  child.lua([[vim.api.nvim_create_autocmd('BufReadPost', { callback = function()
    vim.schedule(function() vim.cmd('normal! zx') _G.zx = true end)
  end })]])
  opened({ ['a.txt'] = numbered() }, { ['a.txt'] = numbered({ [290] = 'changed' }) })
  child.lua('vim.wait(5000, function() return _G.zx end)')
  eq({ child.lua_get('_G.zx'), cursors(), top_folds() }, { true, { 290, 290 }, { 1, 1 } })
end

T['the next file, and a file picked in the panel, open at their first change'] = function()
  opened({ ['a.txt'] = 'x\n', ['b.txt'] = numbered(), ['c.txt'] = numbered() },
    { ['a.txt'] = 'y\n', ['b.txt'] = numbered({ [250] = 'changed' }), ['c.txt'] = numbered({ [280] = 'changed' }) })
  child.type_keys('\\]')
  eq({ look('new').name:match('[^/]*$'), cursors() }, { 'b.txt', { 250, 250 } })
  press('c.txt', '<CR>')
  eq({ look('new').name:match('[^/]*$'), cursors() }, { 'c.txt', { 280, 280 } })
end

T['each side goes to its own first change, also when lines were deleted'] = function()
  local cut = {}
  for n = 1, 300 do
    if n < 100 or n > 102 then cut[#cut + 1] = 'line ' .. n end
  end
  opened({ ['a.txt'] = numbered() }, { ['a.txt'] = table.concat(cut, '\n') .. '\n' })
  -- The old side's first change is the first line deleted; on the new side,
  -- the line below the gap.
  eq(cursors(), { 100, 100 })
end

T['guard: a file whose first change is at its top opens on line 1'] = function()
  local cut = {}
  for n = 4, 300 do cut[#cut + 1] = n == 250 and 'changed' or ('line ' .. n) end
  opened({ ['a.txt'] = numbered(), ['b.txt'] = numbered() }, {
    ['a.txt'] = numbered({ [1] = 'changed', [200] = 'changed' }),
    ['b.txt'] = table.concat(cut, '\n') .. '\n',
    ['c.txt'] = 'new\nfile\n',
  })
  local seen = { cursors() }
  press('b.txt', '<CR>')
  table.insert(seen, cursors())
  -- Added: its new side alone.
  press('c.txt', '<CR>')
  table.insert(seen, { hidden(), child.lua('return vim.fn.line(".", wins().new)') })
  eq(seen, { { 1, 1 }, { 1, 1 }, { 'old', 1 } })
end

T['guard: refresh leaves the cursor where the reviewer put it'] = function()
  opened({ ['a.txt'] = numbered() }, { ['a.txt'] = numbered({ [290] = 'changed' }) })
  child.fn.cursor(100, 1)
  child.cmd('AgentReview refresh')
  eq({ where(), cursors()[2] }, { 'new', 100 })
end

T['the old side cannot be changed'] = function()
  opened(TWO, TWO_AFTER)
  child.lua('vim.api.nvim_set_current_win(wins().old)')
  eq(pcall(child.cmd, 'normal! x'), false)
  eq(look('old').lines[1], 'one')
end

T['a deleted file shows its old side alone, an added file its new side alone'] = function()
  local top = opened({ ['gone.lua'] = 'was\n' }, { ['gone.lua'] = false, ['new.lua'] = 'is\n' })
  press('gone.lua', '<CR>')
  local commit = vim.trim(H.git(top, 'rev-parse', '--short=7', 'HEAD'))
  eq({ hidden(), child.lua_get('wins().count'), look('old').lines, look('old').bar },
    { 'new', 2, { 'was' }, 'old · HEAD ' .. commit .. ' · deleted' })
  eq({ look('old').modifiable, look('old').diff }, { false, true })
  eq(pcall(child.cmd, 'write'), false)
  eq(vim.uv.fs_stat(top .. '/gone.lua'), nil)
  press('new.lua', '<CR>')
  eq({ hidden(), child.lua_get('wins().count'), look('new').lines, look('new').bar, look('new').diff },
    { 'old', 2, { 'is' }, 'new · working tree · added', true })
end

T['the fifth file opened shows only its own change'] = function()
  local before, after = {}, {}
  for n = 1, 6 do
    before[n .. '.txt'] = ('a%d\nold\nc%d\n'):format(n, n)
    after[n .. '.txt'] = ('a%d\nNEW\nc%d\n'):format(n, n)
  end
  opened(before, after)
  for n = 1, 6 do
    press(n .. '.txt', '<CR>')
    eq({ n, diff_of('new'), diff_of('old') }, { n, { '', 'DiffText', '' }, { '', 'DiffText', '' } })
  end
  eq(notes(), {})
end

T['staged mode shows the staged copy, which cannot be changed'] = function()
  local top = repo({ ['a.lua'] = 'one\n' }, { ['a.lua'] = 'two\n' })
  H.git(top, 'add', 'a.lua')
  H.write(top .. '/a.lua', 'three\n')
  local id = session(top, 'staged')
  child.fn.chdir(top)
  child.cmd('AgentReview open')
  local new = look('new')
  eq({ new.name, new.lines, new.modifiable, new.ft, new.bar },
    { 'agent-review://' .. id .. '/staged/a.lua', { 'two' }, false, 'lua', 'new · staged' })
  H.git(top, 'add', 'a.lua')
  child.cmd('AgentReview refresh')
  eq(look('new').lines, { 'three' })
end

T['a percent sign in a name is text in the bar'] = function()
  local top = repo({ ['o%{1+1}.txt'] = 'kept\n' }, {})
  H.git(top, 'mv', 'o%{1+1}.txt', 'new.txt')
  H.git(top, 'branch', 'ma%{2+2}in')
  session(top, 'branch', 'ma%{2+2}in')
  child.fn.chdir(top)
  child.cmd('AgentReview open')
  local shown = child.lua([[
    local win = wins().old
    return vim.api.nvim_eval_statusline(vim.wo[win].winbar, { winid = win, maxwidth = 200 }).str
  ]])
  local base = H.git(top, 'rev-parse', 'HEAD'):sub(1, 7)
  eq(shown, 'old · ma%{2+2}in, merge-base ' .. base .. ' · o%{1+1}.txt')
end

T['a file with odd characters in its name opens'] = function()
  local name = "a b%#*[x]'|\tq.txt"
  local top = opened({ [name] = 'one\n' }, { [name] = 'two\n' })
  eq({ look('new').name, look('new').lines, look('old').lines }, { top .. '/' .. name, { 'two' }, { 'one' } })
end

T['a CRLF file shows only its changed line'] = function()
  opened({ ['a.txt'] = 'one\r\ntwo\r\n' }, { ['a.txt'] = 'one\r\nTWO\r\n' })
  eq({ look('old').lines, diff_of('new') }, { { 'one', 'two' }, { '', 'DiffText' } })
end

T['<CR> opens a file and goes to its new side'] = function()
  local top = opened(TWO, TWO_AFTER)
  press('b.lua', '<CR>')
  eq({ look('new').name, look('old').lines, where() }, { top .. '/b.lua', { 'x' }, 'new' })
end

T['<CR> on a file that is not shown says so, and on an empty line does nothing'] = function()
  local top = opened(TWO, { ['a.lua'] = 'ONE\n', ['lo\ngo.png'] = 'x\0' })
  press('go.png', '<CR>')
  eq({ notes(), where(), look('new').name }, { { 'agent-review: lo^Jgo.png: binary, not shown' }, 'panel', top .. '/a.lua' })
  child.fn.cursor(2, 1)
  child.type_keys('<CR>')
  eq({ notes(), where(), look('new').name }, { {}, 'panel', top .. '/a.lua' })
end

T['only files that are not shown leave two empty sides'] = function()
  opened({}, { ['logo.png'] = 'x\0' })
  eq({ look('old').lines, look('new').lines, look('new').modifiable }, { { '' }, { '' }, false })
  eq(panel(), { 'Working tree · 1 file', '', '', 'Not shown', 'A logo.png  binary' })
end

T['a file that cannot be shown says why, and the last one stays'] = function()
  local top = opened(TWO, TWO_AFTER)
  vim.uv.fs_unlink(top .. '/b.lua')
  eq(vim.system({ 'mkfifo', top .. '/b.lua' }):wait().code, 0)
  press('b.lua', '<CR>')
  eq(notes(), { 'agent-review: ' .. top .. '/b.lua is not a regular file' })
  eq({ look('new').name, look('old').lines, where() }, { top .. '/a.lua', { 'one', 'two', 'three' }, 'panel' })
  eq({ look('new').diff, look('old').diff }, { true, true })
end

T['with nohidden, unsaved text keeps its file and says so'] = function()
  local top = opened(TWO, TWO_AFTER)
  child.o.hidden = false
  child.lua('vim.api.nvim_buf_set_lines(vim.api.nvim_win_get_buf(wins().new), 0, 1, false, { "unsaved" })')
  press('b.lua', '<CR>')
  eq(notes(), { 'agent-review: a.lua has unsaved text; save it first' })
  eq({ look('new').name, look('old').lines[1], where() }, { top .. '/a.lua', 'one', 'panel' })
  eq({ look('new').diff, look('old').diff, diff_of('new') },
    { true, true, { 'DiffText', 'DiffText', '' } })
end

T['refresh shows what was added, and keeps the open file'] = function()
  local top = opened(TWO, TWO_AFTER)
  press('b.lua', '<CR>')
  H.write(top .. '/aa.lua', 'new\n')
  press('b.lua', 'R')
  eq(panel(), { 'Working tree · 3 files', '', '', 'M a.lua', 'A aa.lua', 'M b.lua' })
  eq({ look('new').name, where() }, { top .. '/b.lua', 'panel' })
end

T['refresh reads the open file again from disk'] = function()
  local top = opened(TWO, TWO_AFTER)
  vim.uv.sleep(20)
  H.write(top .. '/a.lua', 'one\nTWO\nTHREE\n')
  child.cmd('AgentReview refresh')
  eq({ look('new').lines, diff_of('old') }, { { 'one', 'TWO', 'THREE' }, { '', 'DiffText', 'DiffText' } })
end

T['refresh opens another file when the open one is as before'] = function()
  local top = opened(TWO, TWO_AFTER)
  H.write(top .. '/a.lua', TWO['a.lua'])
  child.cmd('AgentReview refresh')
  eq({ panel(), look('new').name }, { { 'Working tree · 1 file', '', '', 'M b.lua' }, top .. '/b.lua' })
  H.write(top .. '/b.lua', TWO['b.lua'])
  child.cmd('AgentReview refresh')
  eq(panel(), { 'Working tree · 0 files', '', '', 'No changes' })
  eq({ look('new').lines, look('old').lines, look('new').modifiable, look('new').bar }, { { '' }, { '' }, false, 'new' })
  -- And back.
  H.write(top .. '/b.lua', 'z\n')
  child.cmd('AgentReview refresh')
  eq({ look('new').name, look('old').lines }, { top .. '/b.lua', { 'x' } })
end

T['refresh tells a rename from what the file was before'] = function()
  local top = opened({ ['a.txt'] = 'kept\nhere\n' }, { ['b.txt'] = 'kept\nhere\n', ['a.txt'] = false })
  press('b.txt', '<CR>')
  eq(hidden(), 'old')
  H.git(top, 'add', '-A')
  child.cmd('AgentReview refresh')
  eq(panel()[4], 'R a.txt → b.txt')
  eq({ look('old').lines, vim.endswith(look('old').bar, ' · a.txt') }, { { 'kept', 'here' }, true })
  eq(vim.endswith(look('old').name, '/old/a.txt'), true)
end

T['refresh puts the lines back after :edit emptied a side'] = function()
  opened(TWO, TWO_AFTER)
  child.lua('vim.api.nvim_set_current_win(wins().old)')
  child.cmd('edit')
  eq(look('old').lines, { '' })
  child.cmd('AgentReview refresh')
  eq({ look('old').lines, look('old').modifiable, look('old').diff }, { { 'one', 'two', 'three' }, false, true })
end

T['a refresh that git refuses keeps what is shown'] = function()
  local top = opened(TWO, TWO_AFTER)
  vim.uv.fs_rename(top .. '/.git', top .. '/.gone')
  child.cmd('AgentReview refresh')
  local said = notes()
  eq({ #said, said[1]:lower():find('not a git repository', 1, true) ~= nil }, { 1, true })
  eq({ said[1]:find('\n', 1, true), said[1]:find('^J', 1, true) }, {})
  press('b.lua', 'R')
  eq(#notes(), 1)
  eq({ #panel(), look('new').lines[2] }, { 5, 'TWO' })
end

T['a finished and a replaced review are read-only, and refresh notices'] = function()
  local top, id = opened(TWO, TWO_AFTER)
  H.write(dir_of(top, id) .. '/events.jsonl', '{"type":"finish","seq":1}\n')
  child.cmd('AgentReview refresh')
  eq(panel()[3], 'Read-only: finished')
  H.write(dir_of(top, id) .. '/closed', '{}')
  child.cmd('AgentReview refresh')
  eq(panel()[3], 'Read-only: replaced by a newer review')
  child.cmd('AgentReview close')
  child.cmd('AgentReview open ' .. id)
  eq({ panel()[3], look('new').modifiable }, { 'Read-only: replaced by a newer review', true })
end

T['a review whose state cannot be told is read-only and says why'] = function()
  local top = repo(TWO, TWO_AFTER)
  local id = session(top)
  H.write(dir_of(top, id) .. '/events.jsonl', 'nonsense\n')
  child.fn.chdir(top)
  child.cmd('AgentReview open ' .. id)
  eq(panel()[3], ('Read-only: %s/events.jsonl is damaged: line 1 is not an event'):format(dir_of(top, id)))
end

T['the old side is asked of git once'] = function()
  local top = opened(TWO, TWO_AFTER)
  press('b.lua', '<CR>')
  vim.uv.fs_rename(top .. '/.git', top .. '/.gone')
  press('a.lua', '<CR>')
  eq({ notes(), look('old').lines }, { {}, { 'one', 'two', 'three' } })
end

T['a buffer of the review that was wiped out is made again'] = function()
  opened(TWO, TWO_AFTER)
  local name = look('old').name
  press('b.lua', '<CR>')
  child.cmd('bwipeout ' .. name)
  press('a.lua', '<CR>')
  eq({ look('old').name, look('old').lines }, { name, { 'one', 'two', 'three' } })
end

T['a file that turned binary is no longer shown'] = function()
  local top = opened(TWO, TWO_AFTER)
  press('b.lua', '<CR>')
  H.write(top .. '/b.lua', 'x\0')
  child.cmd('AgentReview refresh')
  eq({ look('new').name, notes() }, { top .. '/a.lua', {} })
end

T['the filetype of the old side is worked out as for a file'] = function()
  -- By its first line, and by the user's own rules.
  child.lua([[vim.filetype.add({ extension = { zz = function()
    return 'zed', function(buf) vim.b[buf].zed = 1 end
  end } })]])
  opened({ ['launch'] = '#!/bin/bash\nold\n', ['x.zz'] = 'old\n' }, { ['launch'] = '#!/bin/bash\nnew\n', ['x.zz'] = 'new\n' })
  eq({ look('old').ft, look('new').ft }, { 'sh', 'sh' })
  press('x.zz', '<CR>')
  eq({ look('old').ft, child.lua('return vim.b[vim.api.nvim_win_get_buf(wins().old)].zed') }, { 'zed', 1 })
end

T['a modeline in the old side is not read'] = function()
  opened({ ['a.txt'] = '# vim: ft=lua sw=7 :\n' }, { ['a.txt'] = 'x\n' })
  eq({ look('old').ft, child.lua('return vim.bo[vim.api.nvim_win_get_buf(wins().old)].shiftwidth') }, { 'text', 8 })
end

T['a review with the id of one that is open says so'] = function()
  local top, id = opened(TWO, TWO_AFTER)
  local other = repo(TWO, TWO_AFTER)
  vim.uv.fs_rename(dir_of(other, session(other)), dir_of(other, id))
  child.cmd('AgentReview open ' .. other)
  eq({ notes(), tabs() }, { { 'agent-review: there is a buffer agent-review://' .. id .. '/files already' }, 2 })
  eq({ look('new').name, panel()[1] }, { top .. '/a.lua', 'Working tree · 2 files' })
end

T['buffers that a restored session left are no obstacle'] = function()
  local top = repo(TWO, TWO_AFTER)
  local id = session(top)
  child.fn.chdir(top)
  for _, name in ipairs({ 'files', 'old/a.lua' }) do
    child.lua('vim.fn.bufload(vim.fn.bufadd(...))', { 'agent-review://' .. id .. '/' .. name })
  end
  child.cmd('AgentReview open')
  eq({ notes(), look('old').lines, panel()[1] }, { {}, { 'one', 'two', 'three' }, 'Working tree · 2 files' })
end

T['a review whose tab went away unnoticed can be opened again'] = function()
  opened(TWO, TWO_AFTER)
  child.cmd('noautocmd tabclose')
  child.cmd('AgentReview open')
  eq({ notes(), tabs(), look('new').diff }, { {}, 2, true })
end

T['a buffer of the review that was deleted by its number is no file when it is shown again'] = function()
  opened(TWO, TWO_AFTER)
  local buf = child.fn.bufnr(look('old').name)
  press('b.lua', '<CR>')
  child.cmd('bdelete ' .. buf)
  press('a.lua', '<CR>')
  eq({ look('old').lines, child.lua('return vim.bo[vim.api.nvim_win_get_buf(wins().old)].buftype') },
    { { 'one', 'two', 'three' }, 'nofile' })
  eq(pcall(child.cmd, 'wall'), true)
end

T['a window of the user on a file of the review has nothing of it'] = MiniTest.new_set({
  parametrize = {
    { 'tabfirst | edit a.lua' }, { 'tabedit a.lua' }, { 'tabnew | edit a.lua' }, { 'tabfirst | split a.lua' },
    { 'tabfirst | buffer a.lua' }, { 'tabnew | drop a.lua' }, { 'tab split' }, { 'wincmd T' },
  },
})
T['a window of the user on a file of the review has nothing of it']['by'] = function(command)
  opened(TWO, TWO_AFTER)
  child.cmd(command)
  child.lua('vim.wait(20)')
  if command == 'tabnew | drop a.lua' then
    -- It goes to the window of the review.
    eq(look('new').diff, true)
    return
  end
  eq({ plain(), vim.endswith(child.fn.bufname(), 'a.lua') }, { PLAIN, true })
  if command ~= 'wincmd T' then
    eq(child.o.scrollopt, 'ver,jump,hor')
    child.cmd('tablast')
    if child.lua_get('wins().count') ~= 3 then child.cmd('tabprevious') end
    eq({ look('new').diff, look('old').diff, look('new').bar }, { true, true, 'new · working tree' })
  end
end

T['a split on a file that was shown before does not join the diff'] = function()
  opened(TWO, TWO_AFTER)
  press('b.lua', '<CR>')
  child.cmd('botright split a.lua')
  eq(plain(), PLAIN)
  eq({ diff_of('new'), diff_of('old') }, { { 'DiffText' }, { 'DiffText' } })
end

T['a split on a file that left a diff window for another does not join the diff'] = function()
  opened(TWO, TWO_AFTER)
  child.cmd('edit other.txt')
  child.cmd('botright split a.lua')
  eq(plain(), PLAIN)
end

T['a split of a diff window stays in the diff until the next file is opened'] = function()
  opened(TWO, TWO_AFTER)
  child.cmd('split')
  local win = child.api.nvim_get_current_win()
  eq(child.wo.diff, true)
  press('b.lua', '<CR>')
  eq(child.lua('return vim.wo[...].diff', { win }), false)
  eq(diff_of('old'), { 'DiffText' })
end

T['the bar goes when a file that was shown before comes into a diff window'] = MiniTest.new_set({
  parametrize = { { 'new', 'edit a.lua' }, { 'new', 'buffer #' }, { 'old', 'edit a.lua' }, { 'old', 'edit b.lua' } },
})
T['the bar goes when a file that was shown before comes into a diff window']['by'] = function(name, command)
  opened(TWO, TWO_AFTER)
  press('b.lua', '<CR>')
  go(name)
  child.cmd(command)
  eq({ look(name).bar, look(name).diff, look('old').diff and look('new').diff }, { '', false, false })
end

T['another file in one review leaves sideways scrolling to the other'] = function()
  local top = repo(TWO, TWO_AFTER)
  local ids = { session(top), session(top) }
  child.fn.chdir(top)
  for _, id in ipairs(ids) do child.cmd('AgentReview open ' .. id) end
  child.cmd('edit other.txt')
  eq(child.o.scrollopt, 'ver,jump,hor')
end

T['an old side that cannot change leaves both sides as they were'] = function()
  local top = opened(TWO, TWO_AFTER)
  go('old')
  child.cmd('edit other.txt')
  child.api.nvim_buf_set_lines(0, 0, -1, false, { 'unsaved' })
  child.o.hidden = false
  press('b.lua', '<CR>')
  eq({ notes(), look('new').name, look('old').lines },
    { { 'agent-review: other.txt has unsaved text; save it first' }, top .. '/a.lua', { 'unsaved' } })
end

-- A repository with a review of a.lua, which has the swap file of a Neovim that
-- was killed; the child is ready to open it. Returns its top folder.
local function swapped()
  local top = repo(TWO, TWO_AFTER)
  session(top)
  local swaps = H.tmpdir()
  -- Left by a Neovim that was killed.
  local dead = vim.system({ vim.v.progpath, '--clean', '--headless', '--cmd', 'set directory=' .. swaps,
    '-c', 'edit ' .. top .. '/a.lua', '-c', 'call setline(1, "lost") | preserve | call writefile([], "' .. swaps .. '/ready")' },
    { env = { NVIM_LOG_FILE = '/dev/null' } })
  eq(vim.wait(5000, function() return vim.uv.fs_stat(swaps .. '/ready') ~= nil end, 20), true)
  dead:kill('sigkill')
  dead:wait()
  child.fn.chdir(top)
  child.o.directory = swaps
  child.o.swapfile = true
  child.o.updatecount = 200
  return top
end

T['a file with a swap file says so'] = function()
  swapped()
  child.cmd('AgentReview open')
  eq({ notes(), look('new').lines }, {
    { 'agent-review: a.lua has a swap file: another Neovim has it open, or left unsaved text' }, { 'one', 'TWO', 'three' },
  })
end

-- What the review says of it.
local SWAP = 'agent-review: a.lua has a swap file: another Neovim has it open, or left unsaved text'

-- From now on, each file read in the child runs an autocommand that fails.
local function failing()
  child.lua([[vim.api.nvim_create_autocmd('BufReadPre', { callback = function() error('oops') end })]])
end

T['a file with a swap file shows its text with a BufReadPre autocommand too'] = function()
  swapped()
  child.cmd('autocmd BufReadPre * let g:hooked = 1')
  local shortmess = child.o.shortmess
  child.cmd('AgentReview open')
  go('new')
  eq({ child.g.hooked, notes(), look('new').lines, child.bo.readonly, child.o.shortmess },
    { 1, { SWAP }, { 'one', 'TWO', 'three' }, false, shortmess })
end

T['a file with a swap file is reloaded when a BufReadPre autocommand fails, and Neovim asks nothing'] = function()
  local top = swapped()
  -- Neovim 0.13's own check of loaded files can reload it ahead of the review.
  if child.fn.has('nvim-0.13') == 1 then child.api.nvim_del_augroup_by_name('nvim.autoread') end
  child.cmd('AgentReview open')
  eq(notes(), { SWAP })
  failing()
  H.write(top .. '/a.lua', 'zero\none\nTWO\nthree\n')
  child.cmd('AgentReview refresh')
  eq({ notes(), look('new').lines }, { {}, { 'zero', 'one', 'TWO', 'three' } })
end

T['guard: a file with a swap file says so when a BufReadPre autocommand throws'] = function()
  swapped()
  child.cmd('autocmd BufReadPre * throw "oops"')
  child.cmd('AgentReview open')
  -- On Neovim 0.10.0 the review then stops at the autocommand's own error.
  eq(notes()[1], SWAP)
end

T['a file shows its text when a BufReadPre autocommand throws'] = function()
  local top = repo(TWO, TWO_AFTER)
  session(top)
  child.fn.chdir(top)
  child.cmd('autocmd BufReadPre * throw "oops"')
  child.cmd('AgentReview open')
  go('new')
  eq({ notes(), look('new').lines, child.bo.readonly }, { {}, { 'one', 'TWO', 'three' }, false })
end

T['a file shows its text when a BufReadPre autocommand fails, as another decodes it, whose message stays'] = function()
  local top = repo(TWO, TWO_AFTER)
  session(top)
  child.fn.chdir(top)
  failing()
  child.cmd('autocmd BufReadPost * call setline(1, "decoded") | setlocal nomodified | echomsg "from another"')
  child.cmd('AgentReview open')
  go('new')
  eq({ notes(), look('new').lines, child.bo.readonly }, { {}, { 'decoded', 'TWO', 'three' }, false })
  eq(child.fn.execute('messages'):find('from another', 1, true) ~= nil, true)
end

T['an autocommand that fails once the file is read runs again, once'] = function()
  local top = repo(TWO, TWO_AFTER)
  session(top)
  child.fn.chdir(top)
  child.lua([[
    _G.runs = 0
    vim.api.nvim_create_autocmd('BufReadPost', { callback = function() _G.runs = _G.runs + 1 error('oops') end })
  ]])
  child.cmd('AgentReview open')
  eq({ child.lua_get('_G.runs'), look('new').lines }, { 2, { 'one', 'TWO', 'three' } })
end

T['an autocommand that fails as a review opens: :w in the new side writes the file'] = MiniTest.new_set({
  parametrize = { { 'BufReadPost' }, { 'FileType' } },
})
T['an autocommand that fails as a review opens: :w in the new side writes the file']['on'] = function(event)
  local top = repo(TWO, TWO_AFTER)
  session(top)
  child.fn.chdir(top)
  child.lua([[local event = ...
    vim.api.nvim_create_autocmd(event, { pattern = { '*.lua', 'lua' }, callback = function() error('oops') end })]], { event })
  pcall(child.cmd, 'AgentReview open')
  go('new')
  pcall(child.fn.setline, 1, 'mine')
  local ok, err = pcall(child.cmd, 'silent write')
  eq({ ok or tostring(err):match('E%d+[^\n]*'), H.read(top .. '/a.lua') }, { true, 'mine\nTWO\nthree\n' })
end

-- As the agent's `start` opens it: a request from another process, under which
-- Neovim keeps an error of an autocommand for the next call.
T['a FileType autocommand that fails: a review opened from outside shows its file, with no error'] = MiniTest.new_set({
  parametrize = { { 'an error' }, { ':throw' } },
})
T['a FileType autocommand that fails: a review opened from outside shows its file, with no error']['by'] = function(how)
  local top = repo(TWO, TWO_AFTER)
  session(top)
  child.fn.chdir(top)
  if how == ':throw' then
    child.cmd('autocmd FileType lua throw "oops"')
  else
    child.lua([[vim.api.nvim_create_autocmd('FileType', { pattern = 'lua', callback = function() error('oops') end })]])
  end
  local ok = pcall(child.cmd, 'AgentReview open')
  eq({ ok, notes(), look('old').lines, look('new').lines }, { true, {}, { 'one', 'two', 'three' }, { 'one', 'TWO', 'three' } })
end

T['a FileType autocommand of the configuration that fails: both sides have their colours'] = MiniTest.new_set({
  parametrize = { { 'lua vim.api.nvim_create_autocmd("FileType", { pattern = "python", callback = function() error("oops") end })' },
    { 'autocmd FileType python call NoSuchFunction()' } },
})
T['a FileType autocommand of the configuration that fails: both sides have their colours']['as'] = function(autocommand)
  -- Set before Neovim's own, which sets the syntax.
  child.restart({ '--cmd', 'set runtimepath^=' .. vim.fn.fnameescape(H.root), '--cmd', autocommand })
  H.leave_open(child)
  child.o.columns = 200
  local top = repo({ ['a.py'] = 'one = 1\n' }, { ['a.py'] = 'one = 2\n' })
  session(top)
  child.fn.chdir(top)
  pcall(child.cmd, 'AgentReview open')
  eq(child.lua([[local review = require('agent_review.ui.layout').current()
    return vim.tbl_map(function(win) return vim.bo[vim.api.nvim_win_get_buf(win)].syntax end, { review.old_win, review.new_win })]]),
    { 'python', 'python' })
end

T['guard: a file with a swap file, outside the repository, that Lua code loads shows its text'] = function()
  local other = swapped()
  local top = repo(TWO, TWO_AFTER)
  session(top)
  child.fn.chdir(top)
  child.cmd('AgentReview open')
  eq(child.lua([[local buf = vim.fn.bufadd(...)
    pcall(vim.fn.bufload, buf)
    vim.wait(50)
    return vim.api.nvim_buf_get_lines(buf, 0, -1, false)]], { other .. '/a.lua' }), { 'one', 'TWO', 'three' })
end

T['guard: an autocommand that runs as a file is opened can tell that its own command failed'] = MiniTest.new_set({
  parametrize = { { 'BufReadPre' }, { 'BufReadPost' }, { 'FileType' } },
})
T['guard: an autocommand that runs as a file is opened can tell that its own command failed']['on'] = function(event)
  local top = repo(TWO, TWO_AFTER)
  session(top)
  child.fn.chdir(top)
  child.lua([[
    vim.api.nvim_create_autocmd(..., { pattern = { '*.lua', 'lua' }, callback = function()
      _G.ok = pcall(vim.cmd, 'nosuchcommand')
    end })
  ]], { event })
  child.cmd('AgentReview open')
  eq({ child.lua_get('_G.ok'), look('new').lines }, { false, { 'one', 'TWO', 'three' } })
end

T['a file with a swap file that Neovim unloaded shows its text again after a refresh'] = function()
  local top = swapped()
  child.cmd('AgentReview open')
  go('new')
  child.cmd('edit ' .. top .. '/b.lua | bunload a.lua')
  child.cmd('AgentReview refresh')
  eq(look('new').lines, { 'one', 'TWO', 'three' })
end

T['no row is marked when the only file turned binary'] = function()
  local top = opened({ ['a.lua'] = 'one\n' }, { ['a.lua'] = 'two\n' })
  H.write(top .. '/a.lua', 'x\0')
  child.cmd('AgentReview refresh')
  eq(child.lua([[
    return #vim.api.nvim_buf_get_extmarks(vim.api.nvim_win_get_buf(wins().panel),
      vim.api.nvim_get_namespaces().agent_review_panel, 0, -1, {})
  ]]), 0)
end

T['the mark of the open file has a colour, which is the user\'s own if there is one'] = function()
  opened(TWO, TWO_AFTER)
  eq(child.api.nvim_get_hl(0, { name = 'AgentReviewOpenFile' }).link, 'Visual')
  eq(child.api.nvim_get_hl(0, { name = 'AgentReviewFolder' }).link, 'Directory')
  child.cmd('AgentReview close')
  child.cmd('highlight! link AgentReviewOpenFile Error')
  child.cmd('highlight! link AgentReviewFolder Title')
  child.cmd('AgentReview open')
  eq(child.api.nvim_get_hl(0, { name = 'AgentReviewOpenFile' }).link, 'Error')
  eq(child.api.nvim_get_hl(0, { name = 'AgentReviewFolder' }).link, 'Title')
end

T['the options of the panel stay with it'] = function()
  child.o.number = true
  opened(TWO, TWO_AFTER)
  go('panel')
  eq({ child.wo.wrap, child.wo.winfixwidth }, { false, true })
  child.cmd('enew')
  eq({ child.wo.number, child.wo.wrap, child.wo.cursorline }, { true, true, false })
end

T['an error is one message, with no control characters'] = function()
  child.fn.chdir(H.tmpdir())
  child.cmd('AgentReview open /no\\\tsuch')
  local said = notes()
  eq({ #said, said[1]:find('/no^Isuch', 1, true) ~= nil }, { 1, true })
  opened(TWO, TWO_AFTER)
  child.lua('require("agent_review.ui.layout").refresh = function() error("boom") end')
  child.cmd('AgentReview refresh')
  said = notes()
  eq({ #said, vim.startswith(said[1], 'agent-review: '), vim.endswith(said[1], 'boom') }, { 1, true, true })
end

T['an error while a file is read does not keep it from showing'] = function()
  local top = repo(TWO, TWO_AFTER)
  session(top)
  child.fn.chdir(top)
  child.cmd('autocmd BufReadPost * throw "oops"')
  child.cmd('AgentReview open')
  eq({ notes(), look('new').lines, look('new').diff }, { {}, { 'one', 'TWO', 'three' }, true })
end

T['an error of an autocommand when a file comes into its window does not keep it from showing'] = MiniTest.new_set({
  parametrize = { { 'BufEnter' }, { 'BufWinEnter' } },
})
T['an error of an autocommand when a file comes into its window does not keep it from showing']['on'] = function(event)
  local top = opened(TWO, TWO_AFTER)
  child.cmd('autocmd ' .. event .. ' *.lua throw "oops"')
  press('b.lua', '<CR>')
  eq({ look('new').name, look('old').lines, look('new').diff, look('old').diff, notes() },
    { top .. '/b.lua', { 'x' }, true, true, {} })
end

T['a side that may not change its buffer says so'] = MiniTest.new_set({ parametrize = { { 'old' }, { 'new' } } })
T['a side that may not change its buffer says so']['in'] = function(name)
  local top = opened(TWO, TWO_AFTER)
  child.lua('vim.wo[wins()[...]].winfixbuf = true', { name })
  press('b.lua', '<CR>')
  local said = notes()
  eq({ #said, said[1]:find('winfixbuf', 1, true) ~= nil }, { 1, true })
  eq({ look('new').name, look('old').lines[1], look('new').diff }, { top .. '/a.lua', 'one', true })
end

T['a refresh that cannot show the open file still shows the list'] = function()
  local top = opened(TWO, TWO_AFTER)
  child.lua('vim.wo[wins().new].winfixbuf = true')
  H.write(top .. '/a.lua', TWO['a.lua'])
  H.write(top .. '/c.lua', '')
  child.cmd('AgentReview refresh')
  eq({ #notes(), panel()[#panel()], look('new').name }, { 1, 'A c.lua', top .. '/a.lua' })
end

T['where no tab can be made, nothing is left'] = function()
  local top = repo(TWO, TWO_AFTER)
  session(top)
  child.fn.chdir(top)
  -- In the command-line window.
  child.type_keys('q:')
  child.cmd('AgentReview open')
  eq({ notes(), tabs() }, { { 'agent-review: close the command-line window first' }, 1 })
  child.cmd('quit')
  -- No room for three windows.
  child.o.winwidth = 30
  child.o.winminwidth = 30
  child.cmd('AgentReview open')
  eq({ #notes(), tabs() }, { 1, 1 })
  child.o.winminwidth = 1
  child.cmd('AgentReview open')
  eq({ notes(), child.lua_get('wins().count') }, { {}, 3 })
end

-- From Neovim 0.13 the cursor can leave the command-line window open.
if vim.fn.has('nvim-0.13') == 1 then
  T['with the command-line window left open in another window, open makes the review'] = function()
    local top = repo(TWO, TWO_AFTER)
    session(top)
    child.fn.chdir(top)
    child.type_keys('q:')
    child.cmd('wincmd p')
    eq({ child.fn.getcmdwintype(), child.fn.win_gettype() }, { ':', '' })
    child.cmd('AgentReview open')
    eq({ notes(), tabs(), child.lua_get('wins().count') }, { {}, 2, 3 })
  end
end

T['a failure opens no tab'] = function()
  local top = repo(TWO, TWO_AFTER)
  local id = session(top)
  child.fn.chdir(top)
  -- A commit that is not there.
  local file = dir_of(top, id) .. '/session.json'
  local data = vim.json.decode(H.read(file))
  data.base_commit = ('0'):rep(40)
  H.write(file, vim.json.encode(data))
  child.cmd('AgentReview open')
  local said = notes()
  eq({ #said, vim.startswith(said[1], 'agent-review: fatal: '), tabs() }, { 1, true, 1 })
  H.write(file, 'nonsense')
  child.cmd('AgentReview open')
  eq({ notes(), tabs() }, { { 'agent-review: ' .. file .. ' is damaged: not a JSON object with a version' }, 1 })
  eq(#child.api.nvim_list_bufs(), 1)
end

T['open finds the newest open review, or the one that is named'] = function()
  local top = repo(TWO, TWO_AFTER)
  local first, second = session(top), session(top)
  H.write(top .. '/sub/x', '')
  child.fn.chdir(top .. '/sub')
  child.cmd('AgentReview open')
  eq(look('panel').name, 'agent-review://' .. second .. '/files')
  child.cmd('AgentReview open ' .. first)
  eq({ look('panel').name, tabs() }, { 'agent-review://' .. first .. '/files', 3 })
end

T['open finds a repository that is named'] = function()
  local top = repo(TWO, TWO_AFTER)
  local id = session(top)
  local spaced = H.tmpdir() .. '/a b'
  vim.uv.fs_symlink(top, spaced)
  child.fn.chdir(H.tmpdir())
  child.cmd('AgentReview open ' .. spaced:gsub(' ', '\\ '))
  eq({ look('panel').name, look('new').lines[2], notes() }, { 'agent-review://' .. id .. '/files', 'TWO', {} })
  child.cmd('AgentReview close')
  child.lua('vim.env.HOME = ...', { vim.fs.dirname(spaced) })
  child.cmd([[AgentReview open ]] .. id .. [[ ~/a\ b]])
  eq({ look('panel').name, notes() }, { 'agent-review://' .. id .. '/files', {} })
end

T['open says what it did not find'] = function()
  local top = repo(TWO, TWO_AFTER)
  child.fn.chdir(top)
  child.cmd('AgentReview open')
  child.cmd('AgentReview open 20200101-000000')
  local outside = H.tmpdir()
  child.fn.chdir(outside)
  child.cmd('AgentReview open')
  local said = notes()
  eq({ said[1], said[2], #said }, {
    'agent-review: no review session in ' .. top,
    "agent-review: no review session '20200101-000000' in " .. top, 3,
  })
  eq(said[3]:find('git cannot use ' .. outside, 1, true) ~= nil, true)
  eq(tabs(), 1)
end

-- What :AgentReview open with no id shows, from the folder of `top`: the
-- review in the tab, why it is read-only, the messages and the tabs.
local function open_newest(top)
  child.fn.chdir(top)
  child.cmd('AgentReview open')
  local id = child.lua('local r = require("agent_review.ui.layout").current() return r and r.id or ""')
  return { id = id, read_only = id ~= '' and panel()[3] or nil, notes = notes(), tabs = tabs() }
end

local FINISHED = '{"type":"finish","seq":1}\n'

T['open with no id opens the newest review when it is finished, read-only'] = function()
  local top = repo(TWO, TWO_AFTER)
  local id = session(top)
  H.write(dir_of(top, id) .. '/events.jsonl', FINISHED)
  eq(open_newest(top), { id = id, read_only = 'Read-only: finished', notes = {}, tabs = 2 })
end

T['open with no id opens the newest review, finished, over an older open one'] = function()
  local top = repo(TWO, TWO_AFTER)
  local _, newer = session(top), session(top)
  H.write(dir_of(top, newer) .. '/events.jsonl', FINISHED)
  eq(open_newest(top), { id = newer, read_only = 'Read-only: finished', notes = {}, tabs = 2 })
end

T['open with no id opens the newest review when its events cannot be read, and says why'] = function()
  local top = repo(TWO, TWO_AFTER)
  local _, newer = session(top), session(top)
  H.write(dir_of(top, newer) .. '/events.jsonl', 'nonsense\n')
  eq(open_newest(top), {
    id = newer, notes = {}, tabs = 2,
    read_only = ('Read-only: %s/events.jsonl is damaged: line 1 is not an event'):format(dir_of(top, newer)),
  })
end

T['open with no id opens the newest review when it was replaced'] = function()
  local top = repo(TWO, TWO_AFTER)
  local _, newer = session(top), session(top)
  H.write(dir_of(top, newer) .. '/closed', '{"version":1}\n')
  eq(open_newest(top), { id = newer, read_only = 'Read-only: replaced by a newer review', notes = {}, tabs = 2 })
end

T['open with no id says why when the newest review cannot be looked into'] = function()
  -- Registered before the folders' own removal, so it runs first: a folder
  -- left closed could not be removed.
  local closed
  MiniTest.finally(function()
    if closed then vim.uv.fs_chmod(closed, tonumber('755', 8)) end
  end)
  local top = repo(TWO, TWO_AFTER)
  local _, newer = session(top), session(top)
  closed = dir_of(top, newer)
  vim.uv.fs_chmod(closed, 0)
  local seen = open_newest(top)
  eq({ seen.id, seen.tabs, #seen.notes }, { '', 1, 1 })
  eq(seen.notes[1], 'agent-review: EACCES: permission denied: ' .. closed .. '/session.json')
end

T['open with no id goes to the tab of a review finished while it was open'] = function()
  local top, id = opened(TWO, TWO_AFTER)
  H.write(dir_of(top, id) .. '/events.jsonl', FINISHED)
  child.cmd('AgentReview refresh')
  notes()
  child.cmd('tabfirst')
  eq(open_newest(top), { id = id, read_only = 'Read-only: finished', notes = {}, tabs = 2 })
  eq(child.fn.tabpagenr(), 2)
end

T['opening a review twice goes to its tab'] = function()
  local top, id = opened(TWO, TWO_AFTER)
  child.cmd('tabfirst')
  child.cmd('AgentReview open')
  eq({ tabs(), child.fn.tabpagenr() }, { 2, 2 })
  child.cmd('tabfirst')
  child.cmd('AgentReview open ' .. id .. ' ' .. top)
  eq({ tabs(), child.fn.tabpagenr(), notes() }, { 2, 2, {} })
end

T['close and refresh outside a review say so'] = function()
  opened(TWO, TWO_AFTER)
  child.cmd('tabfirst')
  child.cmd('AgentReview close')
  child.cmd('AgentReview refresh')
  eq({ notes(), tabs() }, { { 'agent-review: no review in this tab', 'agent-review: no review in this tab' }, 2 })
end

T['two reviews, closed in either order, leave scrollopt as it was'] = MiniTest.new_set({
  parametrize = { { 'ver,jump', 1 }, { 'ver,jump', 2 }, { 'ver,jump,hor', 1 }, { 'ver,hor', 2 } },
})
T['two reviews, closed in either order, leave scrollopt as it was']['with'] = function(value, first)
  local top = repo(TWO, TWO_AFTER)
  local ids = { session(top), session(top) }
  child.fn.chdir(top)
  child.o.scrollopt = value
  for _, id in ipairs(ids) do child.cmd('AgentReview open ' .. id) end
  eq(child.o.scrollopt:find('hor', 1, true) ~= nil, true)
  child.cmd('AgentReview open ' .. ids[first])
  child.cmd('AgentReview close')
  child.cmd('AgentReview open ' .. ids[3 - first])
  child.cmd('AgentReview close')
  eq({ child.o.scrollopt, tabs() }, { value, 1 })
  -- And again, with another value.
  child.o.scrollopt = 'jump'
  child.cmd('AgentReview open')
  child.cmd('AgentReview close')
  eq(child.o.scrollopt, 'jump')
end

T['closing the first of two leaves sideways scrolling to the other'] = function()
  local top = repo(TWO, TWO_AFTER)
  local ids = { session(top), session(top) }
  child.fn.chdir(top)
  for _, id in ipairs(ids) do child.cmd('AgentReview open ' .. id) end
  child.cmd('AgentReview close')
  eq({ tabs(), child.o.scrollopt }, { 2, 'ver,jump,hor' })
end

T['closing keeps the unsaved text of the open file, with nohidden too'] = function()
  local top = opened(TWO, TWO_AFTER)
  child.o.hidden = false
  child.api.nvim_buf_set_lines(0, 0, 1, false, { 'unsaved' })
  child.cmd('AgentReview close')
  eq({ notes(), tabs() }, { {}, 1 })
  local buf = child.fn.bufnr(top .. '/a.lua')
  eq({ child.api.nvim_buf_get_lines(buf, 0, 1, false), child.api.nvim_get_option_value('modified', { buf = buf }) },
    { { 'unsaved' }, true })
end

T['closing leaves what the user had'] = function()
  local top = repo(TWO, TWO_AFTER)
  session(top)
  child.fn.chdir(top)
  child.cmd('edit a.lua | setlocal nowrap foldcolumn=1')
  local before = child.lua('return vim.tbl_map(vim.api.nvim_buf_get_name, vim.api.nvim_list_bufs())')
  child.cmd('AgentReview open')
  child.lua('vim.api.nvim_buf_set_lines(vim.api.nvim_win_get_buf(wins().new), 0, 1, false, { "unsaved" })')
  press('b.lua', '<CR>')
  child.o.hidden = false
  press('b.lua', 'q')
  eq({ tabs(), notes() }, { 1, {} })
  local after = child.lua('return vim.tbl_map(vim.api.nvim_buf_get_name, vim.api.nvim_list_bufs())')
  eq(after, vim.list_extend(before, { top .. '/b.lua' }))
  eq(child.api.nvim_buf_get_lines(0, 0, 1, false), { 'unsaved' })
  eq({ child.bo.modified, child.wo.wrap, child.wo.foldcolumn, child.wo.diff, child.wo.winbar },
    { true, false, '1', false, '' })
end

T['a file that was first seen in the review opens as any other'] = function()
  local top = opened(TWO, TWO_AFTER)
  press('b.lua', '<CR>')
  child.cmd('AgentReview close')
  for _, path in ipairs({ 'a.lua', 'b.lua' }) do
    child.cmd('edit ' .. top .. '/' .. path)
    eq({ path, child.wo.diff, child.wo.winbar, child.wo.foldmethod, child.wo.scrollbind, child.wo.cursorbind,
      child.wo.wrap, child.wo.foldcolumn }, { path, false, '', 'manual', false, false, true, '0' })
    eq(child.fn.diff_hlID(2, 1), 0)
  end
end

T['closing the only tab leaves an empty one'] = function()
  opened(TWO, TWO_AFTER)
  child.cmd('tabonly')
  child.cmd('AgentReview close')
  eq({ tabs(), child.fn.winnr('$'), child.fn.bufname(), notes() }, { 1, 1, '', {} })
end

T['opening from a floating window takes none of its colours'] = function()
  local top = repo(TWO, TWO_AFTER)
  session(top)
  child.fn.chdir(top)
  child.lua([[
    local win = vim.api.nvim_open_win(vim.api.nvim_create_buf(false, true), true,
      { relative = 'editor', row = 1, col = 1, width = 20, height = 5, style = 'minimal' })
    vim.wo[win].winhighlight = 'Normal:Error'
  ]])
  child.cmd('AgentReview open')
  eq(child.lua([[
    local w = wins()
    return { vim.wo[w.panel].winhighlight, vim.wo[w.old].winhighlight, vim.wo[w.new].winhighlight }
  ]]), { '', '', '' })
  eq(child.lua('return vim.wo[wins().new].number'), child.go.number)
end

T['closing one of the windows closes the tab'] = MiniTest.new_set({
  parametrize = {
    { 'panel', 'quit' }, { 'old', 'quit' }, { 'new', 'quit' }, { 'panel', 'only' }, { 'old', 'only' },
    { 'new', 'only' }, { 'new', 'close' }, { 'panel', 'tabclose' }, { 'new', 'wincmd T' }, { 'old', 'bwipeout' },
    { 'panel', 'bdelete' }, { 'old', 'wincmd T' },
  },
})
T['closing one of the windows closes the tab']['with'] = function(name, command)
  local top = opened(TWO, TWO_AFTER)
  go(name)
  child.cmd(command)
  -- :wincmd T takes the window to a tab of its own, which is the user's.
  -- A buffer of the review does not stay in one.
  if command == 'wincmd T' and name == 'new' then
    eq({ tabs(), child.api.nvim_buf_get_name(0) }, { 2, top .. '/a.lua' })
    child.cmd('tabclose')
  end
  eq_gone(top)
end

T['the review can be opened again after its tab was closed by a window'] = function()
  local top = opened(TWO, TWO_AFTER)
  child.cmd('quit')
  child.cmd('AgentReview open')
  eq({ tabs(), known(), notes() }, { 2, 1, {} })
  go('old')
  child.cmd('quit')
  eq_gone(top)
end

T['unsaved text stays when another window is closed, with nohidden too'] = MiniTest.new_set({
  parametrize = { { true }, { false } },
})
T['unsaved text stays when another window is closed, with nohidden too']['hidden'] = function(hidden)
  local top = opened(TWO, TWO_AFTER)
  child.o.hidden = hidden
  child.api.nvim_buf_set_lines(0, 0, 1, false, { 'unsaved' })
  go('panel')
  child.cmd('quit')
  eq({ tabs(), known(), notes() }, { 1, 0, {} })
  eq(child.api.nvim_buf_get_lines(child.fn.bufnr(top .. '/a.lua'), 0, 1, false), { 'unsaved' })
end

T['guard: with nohidden, :quit on unsaved text is refused as always'] = function()
  opened(TWO, TWO_AFTER)
  child.o.hidden = false
  child.api.nvim_buf_set_lines(0, 0, 1, false, { 'unsaved' })
  eq(pcall(child.cmd, 'quit'), false)
  eq({ tabs(), known(), child.lua_get('wins().count') }, { 2, 1, 3 })
end

T['closing the only tab by a window leaves an empty one'] = function()
  opened(TWO, TWO_AFTER)
  child.cmd('tabonly')
  child.cmd('quit')
  eq({ tabs(), child.fn.winnr('$'), child.fn.bufname(), known(), notes() }, { 1, 1, '', 0, {} })
end

T['closing one of two reviews leaves the other'] = function()
  local top = repo(TWO, TWO_AFTER)
  local ids = { session(top), session(top) }
  child.fn.chdir(top)
  for _, id in ipairs(ids) do child.cmd('AgentReview open ' .. id) end
  child.cmd('quit')
  eq({ tabs(), known(), child.o.scrollopt }, { 2, 1, 'ver,jump,hor' })
  child.cmd('tabnext 2')
  eq({ look('panel').name, look('new').diff, child.lua_get('wins().count') },
    { 'agent-review://' .. ids[1] .. '/files', true, 3 })
  press('b.lua', '<CR>')
  eq({ look('new').name, notes() }, { top .. '/b.lua', {} })
  child.cmd('AgentReview close')
  eq_gone(top)
end

T['a review in a tab that is not the current one is closed with it'] = function()
  local top = opened(TWO, TWO_AFTER)
  child.cmd('tabfirst')
  child.cmd('tabclose 2')
  eq_gone(top)
end

T['other tabs and other windows of the tab do not matter'] = function()
  opened(TWO, TWO_AFTER)
  child.cmd('tabnew | quit')
  child.cmd('tabnext 2 | botright split | quit')
  eq({ tabs(), known(), child.lua_get('wins().count') }, { 2, 1, 3 })
end

T['another file in a diff window takes it out of the review'] = MiniTest.new_set({
  parametrize = { { 'new' }, { 'old' } },
})
T['another file in a diff window takes it out of the review']['in'] = function(name)
  local top = opened(TWO, TWO_AFTER)
  H.write(top .. '/other.txt', 'one\ntwo\nthree\n')
  go(name)
  child.cmd('edit other.txt')
  eq({ look('new').diff, look('old').diff, look(name).bar, tabs() }, { false, false, '', 2 })
  -- Nothing is coloured by the file that is hidden now.
  eq({ diff_of('new'), diff_of('old') }, { { '', '', '' }, { '', '', '' } })
  press('a.lua', '<CR>')
  eq({ look('new').diff, look('old').diff, look('new').name }, { true, true, top .. '/a.lua' })
  eq({ look('new').bar, vim.startswith(look('old').bar, 'old · HEAD'), diff_of('new') },
    { 'new · working tree', true, { '', 'DiffText', '' } })
end

T['a window that went back to the file of the review is in it again'] = function()
  local top = opened(TWO, TWO_AFTER)
  H.write(top .. '/other.txt', 'x\n')
  child.cmd('edit other.txt')
  child.cmd('buffer ' .. top .. '/a.lua')
  eq({ look('new').diff, look('old').diff, look('new').bar, diff_of('old') },
    { true, true, 'new · working tree', { '', 'DiffText', '' } })
  -- The same for a file that another window shows too.
  child.cmd('tabnew other.txt | tabprevious')
  child.cmd('buffer other.txt')
  eq({ look('new').diff, look('old').diff }, { false, false })
  child.cmd('buffer ' .. top .. '/a.lua')
  eq({ look('new').diff, look('old').diff }, { true, true })
  child.cmd('edit other.txt')
  child.type_keys('<C-o>')
  eq({ look('new').diff, look('new').bar }, { true, 'new · working tree' })
  go('old')
  local name = look('old').name
  child.cmd('edit other.txt')
  child.cmd('buffer ' .. name)
  eq({ look('old').diff, look('new').diff, vim.startswith(look('old').bar, 'old · HEAD') }, { true, true, true })
end

T['both windows out, and one back, is no diff'] = function()
  local top = opened(TWO, TWO_AFTER)
  H.write(top .. '/other.txt', 'x\n')
  go('old')
  child.cmd('edit other.txt')
  go('new')
  child.cmd('edit other.txt')
  child.cmd('buffer ' .. top .. '/a.lua')
  eq({ look('new').diff, look('old').diff }, { false, false })
  press('a.lua', '<CR>')
  eq({ look('new').diff, look('old').diff }, { true, true })
end

T['a diff of the user in a window that is out of the review stays'] = function()
  local top = opened(TWO, TWO_AFTER)
  H.write(top .. '/other.txt', 'x\n')
  for _, name in ipairs({ 'old', 'new' }) do
    go(name)
    child.cmd('edit ' .. (name == 'old' and 'other.txt' or 'b.lua'))
  end
  child.cmd('botright new | diffthis')
  go('panel')
  eq(child.lua('return #vim.tbl_filter(function(w) return vim.wo[w].diff end, vim.api.nvim_tabpage_list_wins(0))'), 1)
end

T['going from window to window leaves the folds as they are'] = function()
  opened(TWO, TWO_AFTER)
  child.cmd('setlocal nofoldenable')
  go('panel')
  go('old')
  go('new')
  eq(child.wo.foldenable, false)
end

T['a key of the panel works on the line of the window it is pressed in'] = function()
  local top = opened(TWO, TWO_AFTER)
  go('panel')
  child.cmd('split | call search("b.lua")')
  child.type_keys('<CR>')
  eq(child.api.nvim_buf_get_name(0), top .. '/b.lua')
end

T['guard: a file that is saved, reloaded or looked at in another tab stays in the review'] = function()
  local top = opened(TWO, TWO_AFTER)
  child.cmd('edit')
  child.cmd('write')
  child.cmd('tabnew a.lua')
  child.cmd('edit other.txt')
  child.cmd('tabclose')
  child.cmd('tabnext 2')
  eq({ look('new').diff, look('old').diff, look('new').bar, look('new').name },
    { true, true, 'new · working tree', top .. '/a.lua' })
end

T['refresh puts the panel back in its window'] = function()
  opened(TWO, TWO_AFTER)
  local lines = panel()
  go('panel')
  child.cmd('enew')
  eq(panel(), { '' })
  child.cmd('AgentReview refresh')
  eq({ panel(), child.lua('return vim.wo[wins().panel].number') }, { lines, false })
  press('b.lua', '<CR>')
  eq(where(), 'new')
end

T['refresh puts a panel back that was wiped out of its window by hand'] = function()
  opened(TWO, TWO_AFTER)
  local lines = panel()
  go('panel')
  child.cmd('enew | bwipeout #')
  child.cmd('AgentReview refresh')
  eq({ panel(), notes() }, { lines, {} })
  eq(child.lua('return #require("agent_review.ui.layout").current().keys'), 10)
  press('b.lua', '<CR>')
  eq(where(), 'new')
end

T['a key that cannot be mapped is left out, and the others work'] = function()
  child.lua([[require('agent-review').setup({ keys = { panel = { refresh = { ('x'):rep(80), 'U' } } } })]])
  local top = repo(TWO, TWO_AFTER)
  session(top)
  child.fn.chdir(top)
  child.cmd('AgentReview open')
  local said = notes()
  eq({ #said, vim.startswith(said[1], 'agent-review: keys.panel.refresh: ') }, { 1, true })
  H.write(top .. '/c.lua', '')
  press('b.lua', 'U')
  eq(panel()[1], 'Working tree · 3 files')
  -- The review knows which are mapped.
  eq(child.lua([[
    return vim.tbl_map(function(key) return key.lhs end, require('agent_review.ui.layout').current().keys)
  ]]), { '<CR>', 'U', '<Tab>', '<S-Tab>', 'S', 'F', '=', '\\e', 'q', '?' })
end

T['only keys whose action is built are mapped'] = function()
  opened(TWO, TWO_AFTER)
  eq(child.lua([[
    local out = {}
    for _, map in ipairs(vim.api.nvim_buf_get_keymap(vim.api.nvim_win_get_buf(wins().panel), 'n')) do
      table.insert(out, map.lhs)
    end
    table.sort(out)
    return out
  ]]), { '<CR>', '<S-Tab>', '<Tab>', '=', '?', 'F', 'R', 'S', '\\e', 'q' })
  -- The start of another mapping does not hold one back.
  child.cmd('nnoremap qq x')
  eq(child.lua([[return vim.api.nvim_win_call(wins().panel, function()
    return vim.fn.maparg('q', 'n', false, true).nowait
  end)]]), 1)
  -- And on no other buffer.
  eq(child.lua('return #vim.api.nvim_buf_get_keymap(vim.api.nvim_win_get_buf(wins().old), "n")'), 0)
end

-- 'wrap' in the old side and in the new side of the review in this tab.
local function wraps() return child.lua('local w = wins() return { vim.wo[w.old].wrap, vim.wo[w.new].wrap }') end

-- 'wrap' of the file at `path` in a window that never showed it.
local function fresh_wrap(path)
  child.cmd('tabnew')
  child.cmd('buffer ' .. path)
  return child.wo.wrap
end

-- Waits until the review's tab is gone: a closed side closes it a moment later.
local function closed()
  eq(child.lua('return vim.wait(1000, function() return #vim.api.nvim_list_tabpages() == 1 end)'), true)
end

-- The 'wrap' of the windows of the sides for files that come into them
-- later: the key sets that of the file shown only.
local function window_wraps()
  return child.lua([[local w = wins() return {
    vim.api.nvim_get_option_value('wrap', { win = w.old, scope = 'global' }),
    vim.api.nvim_get_option_value('wrap', { win = w.new, scope = 'global' }),
  }]])
end

T['the wrap key wraps both sides, and unwraps both'] = function()
  opened(TWO, TWO_AFTER)
  eq(wraps(), { false, false })
  local before = window_wraps()
  go('new')
  child.type_keys('\\w')
  eq({ wraps(), look('old').diff, look('new').diff }, { { true, true }, true, true })
  go('old')
  child.type_keys('\\w')
  eq({ wraps(), look('old').diff, look('new').diff, notes() }, { { false, false }, true, true, {} })
  eq(window_wraps(), before)
end

T['the wrap key unwraps a side wrapped by hand, and the other'] = function()
  opened(TWO, TWO_AFTER)
  go('old')
  child.cmd('setlocal wrap')
  child.type_keys('\\w')
  eq(wraps(), { false, false })
end

T['the next file keeps the choice of the wrap key'] = function()
  local top = opened(TWO, TWO_AFTER)
  go('new')
  child.type_keys('\\w', '\\]')
  eq({ look('new').name, wraps(), look('old').diff, look('new').diff }, { top .. '/b.lua', { true, true }, true, true })
end

T['a side that comes back keeps the choice of the wrap key'] = function()
  local top = opened(TWO, TWO_AFTER)
  go('new')
  child.type_keys('\\w')
  child.cmd('edit ' .. top .. '/other.txt')
  child.cmd('buffer #')
  eq({ look('new').name, wraps(), look('old').diff, look('new').diff }, { top .. '/a.lua', { true, true }, true, true })
end

-- How a.lua leaves the review after the wrap key, and where its 'wrap' is
-- read after: in a window that never showed it, or in the window the way
-- leaves it in.
local LEAVE = {
  ['the next file'] = function() child.type_keys('\\]') press('b.lua', 'q') end,
  ['q in the panel'] = function() press('b.lua', 'q') end,
  [':edit in the new side'] = function(top) child.cmd('edit ' .. top .. '/other.txt') press('b.lua', 'q') end,
  [':close of the new side'] = function() child.cmd('close') closed() end,
  ['a split of the new side, then :edit in it'] = function(top)
    child.cmd('split')
    child.cmd('edit ' .. top .. '/other.txt')
    press('b.lua', 'q')
  end,
  [':edit in the new side, then a split of it'] = function(top)
    child.cmd('edit ' .. top .. '/other.txt')
    child.cmd('botright split ' .. top .. '/a.lua')
    return child.wo.wrap
  end,
  ['a split of the new side, then the next file'] = function()
    child.cmd('split')
    local win = child.api.nvim_get_current_win()
    press('b.lua', '<CR>')
    return child.lua('return vim.wo[...].wrap', { win })
  end,
  [':edit in the old side, then q'] = function(top)
    go('old')
    child.cmd('edit ' .. top .. '/other.txt')
    press('b.lua', 'q')
  end,
  [':edit in the old side, then the next file'] = function(top)
    go('old')
    child.cmd('edit ' .. top .. '/other.txt')
    go('new')
    child.type_keys('\\]')
    press('b.lua', 'q')
  end,
  [':diffoff in the new side'] = function() child.cmd('diffoff') press('b.lua', 'q') end,
  -- The diff is turned off from an autocommand there, where Neovim fires no
  -- OptionSet.
  ['a split of the new side, then :edit in the old side'] = function(top)
    child.cmd('split')
    local win = child.api.nvim_get_current_win()
    go('old')
    child.cmd('edit ' .. top .. '/other.txt')
    return child.lua('return vim.wo[...].wrap', { win })
  end,
}
local WAYS = {}
for way in pairs(LEAVE) do
  for _, before in ipairs({ 'nowrap in a window', 'first seen, wrap', 'first seen, nowrap' }) do
    table.insert(WAYS, { way, before })
  end
end
table.sort(WAYS, function(a, b) return a[1] .. a[2] < b[1] .. b[2] end)

T['a file leaves the review with the wrap it had'] = MiniTest.new_set({ parametrize = WAYS })
T['a file leaves the review with the wrap it had']['by'] = function(way, before)
  local top = repo(TWO, TWO_AFTER)
  session(top)
  child.fn.chdir(top)
  if before == 'nowrap in a window' then child.cmd('edit a.lua | setlocal nowrap | enew') end
  if before == 'first seen, nowrap' then child.o.wrap = false end
  child.cmd('AgentReview open')
  go('new')
  child.type_keys('\\w')
  eq(wraps(), { true, true })
  local seen = LEAVE[way](top)
  if seen == nil then seen = fresh_wrap(top .. '/a.lua') end
  eq(seen, before == 'first seen, wrap')
end

T['the wrap key, pressed while the sides show other files, leaves their wrap alone'] = MiniTest.new_set({
  parametrize = { { 'the other side shows another file' }, { 'the side pressed in comes back' } },
})
T['the wrap key, pressed while the sides show other files, leaves their wrap alone']['when'] = function(when)
  local top = repo(TWO, TWO_AFTER)
  session(top)
  H.write(top .. '/other.txt', 'other\n')
  child.fn.chdir(top)
  child.cmd('edit a.lua | setlocal nowrap | edit other.txt | setlocal nowrap | enew')
  child.cmd('AgentReview open')
  local path
  if when == 'the other side shows another file' then
    -- The key in the old side, while the new side shows the user's other.txt.
    go('new')
    child.cmd('edit ' .. top .. '/other.txt')
    go('old')
    -- Out of diff mode, the side shows its own 'wrap': the key turns it on.
    child.cmd('setlocal nowrap')
    child.type_keys('\\w')
    go('new')
    child.cmd('buffer #')
    path = top .. '/other.txt'
  else
    -- The key in the new side, while the old side shows another file; then
    -- the old side comes back and the diff is joined again.
    go('old')
    child.cmd('edit ' .. top .. '/other.txt')
    go('new')
    child.type_keys('\\w')
    go('old')
    child.cmd('buffer #')
    eq({ wraps(), look('old').diff, look('new').diff }, { { true, true }, true, true })
    path = top .. '/a.lua'
  end
  press('b.lua', 'q')
  eq(fresh_wrap(path), false)
end

T["a window of the review's tab that was never in diff mode keeps its wrap"] = function()
  local top = opened(TWO, TWO_AFTER)
  child.cmd('botright split ' .. top .. '/other.txt')
  child.cmd('setlocal wrap')
  child.cmd('diffoff')
  child.cmd('set nodiff')
  eq({ child.wo.diff, child.wo.wrap }, { false, true })
end

T['with followwrap, the review leaves wrap alone until the key'] = function()
  local top = repo(TWO, TWO_AFTER)
  session(top)
  child.fn.chdir(top)
  child.o.diffopt = child.o.diffopt .. ',followwrap'
  child.cmd('edit a.lua | setlocal wrap | enew')
  child.cmd('AgentReview open')
  eq(look('new').diff, true)
  eq(wraps()[2], true)
  press('b.lua', '<CR>')
  press('b.lua', 'q')
  eq(fresh_wrap(top .. '/a.lua'), true)
end

T['a diff in another tab keeps the wrap set in it'] = function()
  local top = opened(TWO, TWO_AFTER)
  go('new')
  child.type_keys('\\w')
  child.cmd('tabnew')
  H.write(top .. '/x.txt', 'one\n')
  H.write(top .. '/y.txt', 'two\n')
  child.cmd('edit ' .. top .. '/x.txt | setlocal nowrap | diffthis')
  child.cmd('vsplit ' .. top .. '/y.txt | setlocal nowrap | diffthis')
  child.cmd('setlocal wrap | diffoff')
  eq({ child.wo.diff, child.wo.wrap }, { false, true })
end

T['the wrap setting starts a review wrapped'] = function()
  local top = repo(TWO, TWO_AFTER)
  session(top)
  child.fn.chdir(top)
  child.lua('require("agent-review").setup({ wrap = true })')
  child.cmd('edit a.lua | setlocal nowrap | enew')
  child.cmd('AgentReview open')
  eq({ wraps(), look('new').diff }, { { true, true }, true })
  go('new')
  child.type_keys('\\]')
  eq({ look('new').name, wraps() }, { top .. '/b.lua', { true, true } })
  child.type_keys('\\w')
  eq(wraps(), { false, false })
  press('b.lua', 'q')
  eq({ fresh_wrap(top .. '/a.lua'), notes() }, { false, {} })
end

-- A file with a long changed line (3), a long added line (after 5) and a
-- long deleted line (8): before and after.
local function long_file(changes)
  local lines = {}
  for n = 1, 40 do lines[n] = 'line ' .. n end
  for n, text in pairs(changes) do lines[n] = text end
  return table.concat(vim.tbl_filter(function(line) return line ~= false end, lines), '\n') .. '\n'
end
local LONG = { ['a.txt'] = long_file({ [3] = ('old words '):rep(12), [8] = ('deleted line here '):rep(8) }) }
local LONG_AFTER = { ['a.txt'] = long_file({ [3] = ('new longer words '):rep(14), [8] = false })
  :gsub('line 5\n', 'line 5\n' .. ('added line that is long '):rep(7) .. '\n') }
-- The lines under the changed, the added and the deleted line: old, new.
local UNDER = { { 4, 4 }, { 6, 7 }, { 9, 9 } }

-- The screen rows of the old and the new line of each of `pairs`, from the
-- top of both sides, in the review of this tab.
local function rows(pairs)
  return child.lua([[
    local w = wins()
    for _, win in ipairs({ w.old, w.new }) do vim.api.nvim_win_call(win, function() vim.cmd('normal! gg') end) end
    vim.cmd('redraw')
    local out = {}
    for _, p in ipairs(...) do
      table.insert(out, { vim.fn.screenpos(w.old, p[1], 1).row, vim.fn.screenpos(w.new, p[2], 1).row })
    end
    return out
  ]], { pairs or UNDER })
end

-- Whether each pair of `rows` stands on one screen row.
local function level_rows(list)
  for _, pair in ipairs(list) do
    if pair[1] ~= pair[2] or pair[1] == 0 then return false end
  end
  return true
end

-- Waits until the sides are level, as padding put after a redraw comes a
-- moment later; fails after a second.
local function wait_level()
  for _ = 1, 50 do
    if level_rows(rows()) then return end
    child.lua('vim.wait(20)')
  end
  eq(rows(), 'level')
end

-- The number of padding marks in the buffer the expression `buf` gives.
local function padding(buf)
  return child.lua([[
    local n, buf = 0, ]] .. buf .. [[
    for name, ns in pairs(vim.api.nvim_get_namespaces()) do
      if name:find('^agent_review_level:') then n = n + #vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, {}) end
    end
    return n
  ]])
end

-- A review of the long file, in a screen that shows the lines of UNDER.
local function opened_long()
  child.o.columns, child.o.lines = 110, 60
  never_stacked()
  return opened(LONG, LONG_AFTER)
end

T['the sides stand level under long changed, added and deleted lines'] = function()
  opened_long()
  local before = rows()
  eq(level_rows(before), true)
  go('new')
  child.type_keys('\\w')
  eq({ level_rows(rows()), notes() }, { true, {} })
end

T['sides wrapped by hand stand level'] = function()
  opened_long()
  child.cmd('windo setlocal wrap')
  wait_level()
  -- An option that draws the lines, set for all windows from the panel.
  local before = padding('vim.api.nvim_win_get_buf(wins().old)')
  go('panel')
  child.cmd('set showbreak=>>>>>>')
  wait_level()
  eq(padding('vim.api.nvim_win_get_buf(wins().old)') > 0, before > 0)
end

T['an edit in the new side keeps the sides level'] = function()
  opened_long()
  go('new')
  child.type_keys('\\w')
  child.api.nvim_win_set_cursor(0, { 2, 0 })
  child.type_keys('A', (' more'):rep(30), '<Esc>')
  wait_level()
  eq(level_rows(rows({ { 3, 3 } })), true)
end

T['a change of width keeps the sides level'] = function()
  opened_long()
  go('new')
  child.type_keys('\\w')
  go('old')
  child.cmd('vertical resize -12')
  wait_level()
  -- From the panel, which comes first among the windows that changed.
  go('panel')
  child.cmd('vertical resize 50')
  wait_level()
end

T['a comment on one side keeps the sides level'] = function()
  opened_long()
  go('new')
  child.type_keys('\\w')
  go('old')
  child.api.nvim_win_set_cursor(0, { 2, 0 })
  child.type_keys('\\c', 'hello', '<Esc>', ':w<CR>')
  wait_level()
  -- The draft's sign made the old side's text narrower than the new side's.
  eq(child.lua('local w = wins() return vim.fn.getwininfo(w.old)[1].textoff > vim.fn.getwininfo(w.new)[1].textoff'), true)
end

T['two reviews stay level in both tabs'] = function()
  child.o.columns, child.o.lines = 110, 60
  never_stacked()
  local top = repo(LONG, LONG_AFTER)
  local ids = { session(top), session(top) }
  child.fn.chdir(top)
  for _, id in ipairs(ids) do
    child.cmd('AgentReview open ' .. id)
    go('new')
    child.type_keys('\\w')
  end
  eq(level_rows(rows()), true)
  child.cmd('tabprevious')
  eq({ look('panel').name, level_rows(rows()) }, { 'agent-review://' .. ids[1] .. '/files', true })
end

T['the padding is shown nowhere else and left nowhere'] = function()
  local top = opened_long()
  go('new')
  child.type_keys('\\w')
  local tab = child.api.nvim_get_current_tabpage()
  -- In a window of another tab, the user's file takes as many rows as it has lines.
  child.cmd('tabnew')
  child.cmd('buffer ' .. top .. '/a.txt | setlocal nowrap')
  eq(child.lua('return vim.api.nvim_win_text_height(0, {}).all'), child.fn.line('$'))
  child.api.nvim_set_current_tabpage(tab)
  eq(level_rows(rows()), true)
  -- Another file in the new side: none left in the old side.
  go('new')
  eq(padding('vim.api.nvim_win_get_buf(wins().old)') > 0, true)
  child.cmd('edit ' .. top .. '/other.txt')
  eq(padding('vim.api.nvim_win_get_buf(wins().old)'), 0)
  child.cmd('buffer #')
  eq(level_rows(rows()), true)
  -- The key off: none in either side.
  child.type_keys('\\w')
  eq({ padding('vim.api.nvim_win_get_buf(wins().old)'), padding('vim.api.nvim_win_get_buf(wins().new)') }, { 0, 0 })
end

T['the next file leaves no padding in the first'] = function()
  local top = repo(LONG, vim.tbl_extend('force', LONG_AFTER, { ['b.txt'] = 'b\n' }))
  session(top)
  child.o.columns, child.o.lines = 110, 60
  child.fn.chdir(top)
  child.cmd('AgentReview open')
  go('new')
  child.type_keys('\\w')
  local old_buf = child.lua('return vim.api.nvim_win_get_buf(wins().old)')
  eq(padding(old_buf) > 0, true)
  child.type_keys('\\]')
  eq({ look('new').name, padding(old_buf), padding('vim.fn.bufnr("' .. top .. '/a.txt")') }, { top .. '/b.txt', 0, 0 })
end

T['an added file pads nothing'] = function()
  local top = opened(TWO, vim.tbl_extend('force', TWO_AFTER, { ['c.txt'] = ('added file line '):rep(10) .. '\nshort\n' }))
  press('c.txt', '<CR>')
  go('new')
  child.type_keys('\\w')
  child.lua('vim.wait(50)')
  -- The new side alone wraps, and nothing pads it.
  eq({ look('new').name, hidden(), child.lua('return vim.wo[wins().new].wrap'),
    padding('vim.api.nvim_win_get_buf(wins().new)'), notes(), child.v.errmsg }, { top .. '/c.txt', 'old', true, 0, {}, '' })
end

T['nothing pads while the sides do not wrap'] = function()
  opened_long()
  child.lua('vim.wait(50)')
  eq({ padding('vim.api.nvim_win_get_buf(wins().old)'), padding('vim.api.nvim_win_get_buf(wins().new)') }, { 0, 0 })
end

-- The review in `dir`, its windows found by its own handles, not by their
-- place: each one's screen column and width, whether the cursor is in the
-- new side (where M.open leaves it), and the lines of the panel.
local function placed(dir)
  return child.lua([[
    local r = require('agent_review.ui.layout').find(...)
    local out = {}
    for _, name in ipairs({ 'panel', 'old', 'new' }) do
      local win = r[name .. '_win']
      out[name] = { col = vim.fn.win_screenpos(win)[2], width = vim.api.nvim_win_get_width(win) }
    end
    out.in_new = vim.api.nvim_get_current_win() == r.new_win
    out.panel_lines = vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(r.panel_win), 0, -1, false)
    return out
  ]], { dir })
end

T['panel_side right: the old side, the new side, then the panel, panel_width wide whatever winwidth is'] = function()
  child.o.columns = 160
  -- The window that is current while the widths are set is kept this wide.
  child.o.winwidth = 40
  never_stacked({ panel_side = 'right' })
  -- The code before warned of a setting it did not know.
  notes()
  local top, id = opened(TWO, TWO_AFTER)
  local p = placed(dir_of(top, id))
  eq({ p.old.col < p.new.col, p.new.col < p.panel.col, p.panel.width, math.abs(p.old.width - p.new.width) <= 1, p.in_new },
    { true, true, 32, true, true })
  local lines = table.concat(p.panel_lines, '\n')
  eq({ lines:find('a.lua', 1, true) ~= nil, lines:find('b.lua', 1, true) ~= nil }, { true, true })
end

T['panel_side is read when the tab is made, also when it is made again after a window closed'] = function()
  child.o.columns = 160
  never_stacked()
  local top, id = opened(TWO, TWO_AFTER)
  local dir = dir_of(top, id)
  never_stacked({ panel_side = 'right' })
  notes()
  -- The tab that is there stays as it was made.
  child.cmd('AgentReview open')
  local p = placed(dir)
  eq({ tabs(), p.panel.col < p.old.col, p.old.col < p.new.col }, { 2, true, true })
  -- Cancel at the close question makes the tab again.
  child.lua([[
    local before = vim.fn.confirm
    vim.fn.confirm = function(msg, ...)
      if type(msg) == 'string' and msg:find('is not finished', 1, true) then return 3 end
      return before(msg, ...)
    end
  ]])
  go('old')
  child.cmd('quit')
  eq(child.lua([[
    local dir = ...
    return vim.wait(2000, function()
      local r = require('agent_review.ui.layout').find(dir)
      return r ~= nil and vim.api.nvim_tabpage_is_valid(r.tab) and #vim.api.nvim_tabpage_list_wins(r.tab) == 3
    end)
  ]], { dir }), true)
  p = placed(dir)
  eq({ tabs(), p.old.col < p.new.col, p.new.col < p.panel.col, p.panel.width, p.in_new }, { 2, true, true, 32, true })
end


-- A file with one side (#38): the side with no file is not shown, and the
-- other side's bar says why.

-- The windows of the review's tab that are no floats.
local function split_wins() return child.lua([[return #vim.tbl_filter(function(win)
  return vim.api.nvim_win_get_config(win).relative == ''
end, vim.api.nvim_tabpage_list_wins(0))]]) end

-- The width of the panel and of each side shown, nil for a hidden one.
local function widths()
  return child.lua([[
    local w = wins()
    return { w.panel and vim.api.nvim_win_get_width(w.panel) or vim.NIL, w.old and vim.api.nvim_win_get_width(w.old) or vim.NIL,
      w.new and vim.api.nvim_win_get_width(w.new) or vim.NIL }
  ]])
end

-- A modified, an added, a deleted and a modified file, in the panel's order.
local FOUR = { ['a.lua'] = 'a\n', ['c.lua'] = 'c\n', ['d.lua'] = 'd\n' }
local FOUR_AFTER = { ['a.lua'] = 'A\n', ['b.lua'] = 'b\n', ['c.lua'] = false, ['d.lua'] = 'D\n' }

T['a review whose first file is added opens with its new side alone, the panel kept'] = function()
  child.o.columns = 120
  opened({}, { ['a.txt'] = 'new\n' })
  eq({ split_wins(), hidden(), widths(), look('new').diff, look('new').bar, where() },
    { 2, 'old', { 32, vim.NIL, 87 }, true, 'new · working tree · added', 'new' })
end

T['a deleted file shows its old side alone, also after a refresh'] = function()
  local top = opened({ ['gone.lua'] = 'was\n' }, { ['gone.lua'] = false })
  child.cmd('AgentReview refresh')
  eq({ hidden(), split_wins(), look('old').lines, vim.endswith(look('old').bar, ' · deleted'), notes(), child.v.errmsg },
    { 'new', 2, { 'was' }, true, {}, '' })
  eq(look('panel').lines[4], 'D gone.lua')
  eq(top ~= nil, true)
end

T['next file through an added, a deleted and a modified file closes and opens a side, asking nothing'] = function()
  child.o.columns = 120
  never_stacked()
  local top, id = opened(FOUR, FOUR_AFTER)
  local seen = { { split_wins(), hidden() } }
  for _ = 1, 3 do
    child.type_keys('\\]')
    table.insert(seen, { split_wins(), hidden() })
  end
  eq(seen, { { 3, false }, { 2, 'old' }, { 2, 'new' }, { 3, false } })
  eq({ look('new').name:match('[^/]*$'), widths(), look('old').diff, look('new').diff, tabs(), notes() },
    { 'd.lua', { 32, 43, 43 }, true, true, 2, {} })
  -- The new side came back right of the old side; back to the added file
  -- and to a.lua, the old side comes back left of the new.
  local p = placed(dir_of(top, id))
  eq({ p.panel.col < p.old.col, p.old.col < p.new.col }, { true, true })
  for _ = 1, 3 do child.type_keys('\\[') end
  p = placed(dir_of(top, id))
  eq({ look('new').name:match('[^/]*$'), p.panel.col < p.old.col, p.old.col < p.new.col, p.old.width, p.new.width },
    { 'a.lua', true, true, 43, 43 })
end

T['panel_side right: a side opened again goes back left of the new side'] = function()
  child.o.columns = 120
  never_stacked({ panel_side = 'right' })
  notes()
  local top, id = opened(FOUR, FOUR_AFTER)
  child.type_keys('\\]')
  -- The added file: its new side alone, the panel still on the right.
  eq({ hidden(), split_wins(), widths() }, { 'old', 2, { 32, vim.NIL, 87 } })
  -- Back to a.lua: the old side comes back left of the new.
  child.type_keys('\\[')
  local p = placed(dir_of(top, id))
  eq({ p.old.col < p.new.col, p.new.col < p.panel.col, p.old.width, p.new.width }, { true, true, 43, 43 })
  for _ = 1, 3 do child.type_keys('\\]') end
  p = placed(dir_of(top, id))
  eq({ p.old.col < p.new.col, p.new.col < p.panel.col, p.panel.width, p.old.width, p.new.width }, { true, true, 32, 43, 43 })
end

T['the cursor in the old side goes to the new side when the old one is hidden'] = function()
  opened(FOUR, FOUR_AFTER)
  go('old')
  child.type_keys('\\]')
  eq({ hidden(), where() }, { 'old', 'new' })
end

T['another file put in a side shown alone takes it out of diff mode, and its own file puts it back'] = function()
  local top = opened({ ['a.lua'] = 'a\n' }, { ['a.lua'] = 'A\n', ['b.txt'] = 'new\n' })
  child.type_keys('\\]')
  go('new')
  -- Another file in the side shown alone shows no diff mode; the side's
  -- own file back, diff mode and the bar are back.
  child.cmd('edit ' .. top .. '/a.lua')
  eq({ hidden(), child.wo.diff }, { 'old', false })
  child.cmd('buffer #')
  eq({ child.wo.diff, look('new').bar }, { true, 'new · working tree · added' })
end

T['Enter on a deleted file puts the cursor in its old side'] = function()
  opened(FOUR, FOUR_AFTER)
  press('c.lua', '<CR>')
  eq({ hidden(), where() }, { 'new', 'old' })
end

T['guard: a comment on the old side shows again in the window the old side gets back'] = function()
  local top = repo(FOUR, FOUR_AFTER)
  local id = session(top)
  local at = require('agent_review.anchor').capture({ 'a' }, 1, 1)
  assert(require('agent_review.store').add(dir_of(top, id), {
    kind = 'change', body = 'Why?', side = 'old', path = 'a.lua',
    line = at.line, line_end = at.line_end, anchor = at.anchor, fingerprint = at.fingerprint,
  }))
  child.o.columns = 120
  child.fn.chdir(top)
  child.cmd('AgentReview open')
  child.type_keys('\\]')
  child.type_keys('\\[')
  eq(hidden(), false)
  -- Read from the screen: a namespace kept to the closed window would draw nothing.
  local row = child.lua([[
    vim.cmd('redraw')
    local win = wins().old
    local row, left = vim.fn.screenpos(win, 1, 1).row, vim.fn.win_screenpos(win)[2]
    local text = ''
    for col = left, left + vim.api.nvim_win_get_width(win) - 1 do text = text .. vim.fn.screenstring(row, col) end
    return text
  ]])
  eq(row:find('C1 change · draft', 1, true) ~= nil, true)
end

T[':q in a side shown alone asks the close question, and Cancel opens the review again as it was'] = function()
  child.lua([[
    _G.asked = 0
    local before = vim.fn.confirm
    vim.fn.confirm = function(msg, ...)
      if type(msg) == 'string' and msg:find('is not finished', 1, true) then
        _G.asked = _G.asked + 1
        return 3
      end
      return before(msg, ...)
    end
  ]])
  opened({ ['gone.lua'] = 'was\n' }, { ['gone.lua'] = false })
  go('old')
  child.cmd('quit')
  eq(child.lua('return vim.wait(1000, function() return _G.asked == 1 and require("agent_review.ui.layout").current() ~= nil end)'), true)
  eq({ tabs(), split_wins(), hidden(), vim.endswith(look('old').bar, ' · deleted'), look('old').lines },
    { 2, 2, 'new', true, { 'was' } })
end

T['the wrap key wraps a new side shown alone, and the file keeps its own wrap after'] = function()
  local top = opened({}, { ['a.txt'] = ('long line '):rep(20) .. '\n' })
  go('new')
  child.type_keys('\\w')
  eq({ hidden(), child.lua('return vim.wo[wins().new].wrap') }, { 'old', true })
  child.type_keys('\\w')
  eq(child.lua('return vim.wo[wins().new].wrap'), false)
  child.cmd('AgentReview close')
  eq(fresh_wrap(top .. '/a.txt'), true)
end

T['a repository with no commits shows each file\'s new side alone'] = function()
  local top = H.repo()
  H.write(top .. '/a.txt', 'one\n')
  assert(require('agent_review.session').create(top, { mode = 'worktree', files = {} }))
  child.fn.chdir(top)
  child.cmd('AgentReview open')
  eq({ notes(), hidden(), split_wins(), look('new').bar }, { {}, 'old', 2, 'new · working tree · no commits yet' })
end

T['guard: an added file gone from disk has both sides empty, and both are shown'] = function()
  local top = opened(TWO, vim.tbl_extend('force', TWO_AFTER, { ['c.txt'] = 'x\n' }))
  vim.uv.fs_unlink(top .. '/c.txt')
  press('c.txt', '<CR>')
  eq({ hidden(), split_wins(), look('old').bar, look('new').bar }, { false, 3, 'old · no such file', 'new · not on disk' })
end

T['nohidden: unsaved text in a new side shown alone keeps it, and its window, when Neovim refuses the next file'] = function()
  child.o.hidden = false
  local top = opened({ ['gone.lua'] = 'was\n' }, { ['gone.lua'] = false, ['new.lua'] = 'is\n' })
  press('new.lua', '<CR>')
  go('new')
  child.type_keys('Ax<Esc>')
  press('gone.lua', '<CR>')
  eq({ notes(), hidden(), split_wins(), look('new').name, look('new').diff, look('new').bar },
    { { 'agent-review: new.lua has unsaved text; save it first' }, 'old', 2, top .. '/new.lua', true,
      'new · working tree · added' })
  child.cmd('bufdo! set nomodified')
end

T['a comment window over the new side moves onto the old side when the file is deleted'] = function()
  local top = opened(TWO, TWO_AFTER)
  go('new')
  child.type_keys('\\c', 'why')
  vim.uv.fs_unlink(top .. '/a.lua')
  child.cmd('AgentReview refresh')
  eq(child.lua([[
    local float = vim.api.nvim_get_current_win()
    local c = vim.api.nvim_win_get_config(float)
    return { c.relative, c.win == wins().old, require('agent_review.ui.layout').current().hidden, vim.fn.mode() }
  ]]), { 'win', true, 'new', 'i' })
end

-- The windows laid out again (#7), in a Neovim wide enough for the two sides
-- beside each other.

-- A review opened at 240 columns and 40 rows: each side is 103 wide.
local function opened_wide(before, after)
  child.o.columns, child.o.lines = 240, 40
  local top, id = opened(before or TWO, after or TWO_AFTER)
  eq(widths(), { 32, 103, 103 })
  return top, id
end

-- Sets the widths of the panel and the old side, as by hand.
local function by_hand()
  child.lua('vim.api.nvim_win_set_width(wins().panel, 50) vim.api.nvim_win_set_width(wins().old, 60)')
  eq(widths()[1] == 50 and widths()[2] == 60, true)
end

-- Opens a window 10 rows high below the review's, and returns it; the cursor
-- goes back to the new side.
local function other_window()
  child.cmd('botright 10new')
  local win = child.api.nvim_get_current_win()
  go('new')
  return win
end

T['a resize gives the panel its width and makes the sides equal'] = function()
  opened_wide()
  child.o.columns = 194
  eq(widths(), { 32, 80, 80 })
  child.o.columns = 60
  child.o.columns = 240
  eq({ widths(), notes(), child.v.errmsg }, { { 32, 103, 103 }, {}, '' })
end

T['a resize while another tab is open is made up for on the way back'] = function()
  opened_wide()
  child.cmd('tabnew')
  child.o.columns = 200
  child.cmd('tabprevious')
  eq(widths(), { 32, 83, 83 })
end

T['the layout key lays the windows out again, from a side and from the panel'] = function()
  opened_wide()
  local win = other_window()
  by_hand()
  child.type_keys('\\=')
  -- Without the key, Neovim waits for a motion here.
  eq(child.api.nvim_get_mode(), { mode = 'n', blocking = false })
  -- The window below keeps its height.
  eq({ widths(), where(), child.api.nvim_win_get_height(win) }, { { 32, 103, 103 }, 'new', 10 })
  by_hand()
  go('panel')
  -- The current window is kept this wide.
  child.o.winwidth = 40
  child.type_keys('=')
  eq(child.api.nvim_get_mode(), { mode = 'n', blocking = false })
  eq({ widths(), where() }, { { 32, 103, 103 }, 'panel' })
end

T['a resize with the panel on the right keeps it there, and makes the sides equal'] = function()
  child.lua('require("agent-review").setup({ panel_side = "right" })')
  notes()
  local top, id = opened_wide()
  child.o.columns = 200
  local p = placed(dir_of(top, id))
  eq({ p.old.col < p.new.col, p.new.col < p.panel.col, widths() }, { true, true, { 32, 83, 83 } })
end

T['a resize while the command-line window is open is made up for once it closes'] = function()
  opened_wide()
  child.type_keys('q:')
  eq(child.fn.getcmdwintype(), ':')
  child.o.columns = 200
  eq(child.v.errmsg, '')
  child.cmd('quit')
  child.lua('vim.wait(20)')
  eq({ child.fn.getcmdwintype(), widths(), child.v.errmsg }, { '', { 32, 83, 83 }, '' })
end

if vim.fn.has('nvim-0.13') == 1 then
  T['a resize while the cursor is in the command-line window is made up for once it leaves it'] = function()
    opened_wide()
    child.type_keys('q:')
    child.o.columns = 200
    eq(child.v.errmsg, '')
    -- Back to the review, with the command-line window left open.
    child.cmd('wincmd k')
    child.lua('vim.wait(20)')
    eq({ child.fn.getcmdwintype(), child.fn.win_gettype(), widths() }, { ':', '', { 32, 83, 83 } })
  end

  T['with the command-line window left open in another window, the layout key lays the windows out again'] = function()
    opened_wide()
    child.type_keys('q:')
    child.cmd('wincmd p')
    by_hand()
    eq({ child.fn.getcmdwintype(), child.fn.win_gettype() }, { ':', '' })
    child.type_keys('\\=')
    eq(child.api.nvim_get_mode(), { mode = 'n', blocking = false })
    eq({ widths(), child.v.errmsg }, { { 32, 103, 103 }, '' })
  end
end

T['a file shown alone takes the width after a resize, and the next one has equal sides'] = function()
  opened_wide(FOUR, FOUR_AFTER)
  child.type_keys('\\]')
  child.lua('vim.api.nvim_win_set_width(wins().panel, 70)')
  child.o.columns = 200
  eq({ hidden(), widths(), child.v.errmsg }, { 'old', { 32, vim.NIL, 167 }, '' })
  for _ = 1, 2 do child.type_keys('\\]') end
  eq({ hidden(), widths() }, { false, { 32, 83, 83 } })
end

T['guard: a change of height alone keeps the widths set by hand'] = function()
  opened_wide()
  by_hand()
  local before = widths()
  child.o.lines = 30
  eq(widths(), before)
end

T['a window split off a side stays as it was between the two, and they are made equal'] = function()
  opened_wide()
  -- Wide enough for three beside each other.
  child.o.columns = 400
  -- Left of the new side, as 'nosplitright' has it.
  child.cmd('vsplit')
  local win = child.api.nvim_get_current_win()
  go('new')
  by_hand()
  local between = child.api.nvim_win_get_width(win)
  child.type_keys('\\=')
  local w = widths()
  eq({ w[1], math.abs(w[2] - w[3]) <= 1, child.api.nvim_win_get_width(win) }, { 32, true, between })
end

T['sides moved by hand are put back by the layout key and by a resize'] = function()
  opened_wide()
  child.cmd('wincmd J')
  eq(widths(), { 32, 207, 240 })
  child.type_keys('\\=')
  eq(widths(), { 32, 103, 103 })
  child.cmd('wincmd J')
  child.o.columns = 200
  eq({ widths(), where() }, { { 32, 83, 83 }, 'new' })
  -- The same where they are to be stacked.
  child.o.columns = 193
  child.cmd('wincmd J')
  child.type_keys('\\=')
  eq({ widths(), where() }, { { 32, 160, 160 }, 'new' })
  -- The new side on top.
  child.cmd('wincmd x')
  child.type_keys('\\=')
  eq({ widths(), child.lua('local w = wins() return vim.fn.win_screenpos(w.old)[1] < vim.fn.win_screenpos(w.new)[1]') },
    { { 32, 160, 160 }, true })
  child.o.columns = 240
  child.cmd('wincmd x')
  child.type_keys('\\=')
  eq({ widths(), child.lua('local w = wins() return vim.fn.win_screenpos(w.old)[2] < vim.fn.win_screenpos(w.new)[2]') },
    { { 32, 103, 103 }, true })
end

T['guard: a resize while the close question waits, the panel closed, gives no error'] = function()
  opened_wide()
  child.lua([[
    local before = vim.fn.confirm
    vim.fn.confirm = function(msg, ...)
      if type(msg) == 'string' and msg:find('is not finished', 1, true) then
        _G.asked = true
        vim.o.columns = 200
        return 3
      end
      return before(msg, ...)
    end
  ]])
  go('panel')
  child.cmd('quit')
  eq(child.lua('return vim.wait(1000, function() return _G.asked and require("agent_review.ui.layout").current() ~= nil end)'), true)
  eq({ widths(), child.v.errmsg }, { { 32, 83, 83 }, '' })
end

T['guard: another window in the tab keeps its height over a resize'] = function()
  opened_wide()
  local win = other_window()
  child.o.columns = 200
  eq(child.api.nvim_win_get_height(win), 10)
end

-- The sides one above the other, when either would have fewer columns than
-- stack_sides_when_columns_below beside the other (#7).

-- Each window of the review: its first row and column, its width and its
-- height; nil for a hidden side.
local function boxes()
  return child.lua([[
    local out = {}
    for name, win in pairs(wins()) do
      if name ~= 'count' then
        local at = vim.api.nvim_win_get_position(win)
        out[name] = { row = at[1], col = at[2], width = vim.api.nvim_win_get_width(win), height = vim.api.nvim_win_get_height(win) }
      end
    end
    return out
  ]])
end

-- 'stacked', the old side on top, or 'beside', the old side first; nil
-- otherwise, and when the sides are not equal.
local function stand()
  local b = boxes()
  if b.old.col == b.new.col and b.new.row == b.old.row + b.old.height + 1 and b.old.width == b.new.width
    and math.abs(b.old.height - b.new.height) <= 1
    and (not b.panel or b.panel.height == b.old.height + b.new.height + 1) then
    return 'stacked'
  end
  if b.old.row == b.new.row and b.new.col == b.old.col + b.old.width + 1 and b.old.height == b.new.height
    and math.abs(b.old.width - b.new.width) <= 1 then
    return 'beside'
  end
end

-- 300 lines, two of them changed, four deleted (100 to 103) and three added
-- (after 150).
local MANY = { ['a.txt'] = numbered() }
local MANY_AFTER = { ['a.txt'] = (numbered({ [50] = 'fifty', [250] = 'other' })
  :gsub('line 100\n.*line 103\n', ''):gsub('line 150\n', 'line 150\nadded\nadded\nadded\n')) }

T['a review in a Neovim too narrow for both sides opens with the old side on top'] = function()
  child.o.columns, child.o.lines = 160, 40
  opened(TWO, TWO_AFTER)
  eq({ stand(), widths(), where(), boxes().panel.col }, { 'stacked', { 32, 127, 127 }, 'new', 0 })
end

T['each side has 80 columns beside the other, or they are stacked'] = function()
  opened_wide()
  local seen = {}
  for _, columns in ipairs({ 194, 193, 194 }) do
    child.o.columns = columns
    table.insert(seen, { stand(), widths()[2] })
  end
  eq(seen, { { 'beside', 80 }, { 'stacked', 160 }, { 'beside', 80 } })
end

T['stack_sides_when_columns_below sets the columns each side needs, and 0 never stacks'] = function()
  opened_wide()
  child.lua('require("agent-review").setup({ stack_sides_when_columns_below = 104 })')
  child.type_keys('\\=')
  eq(stand(), 'stacked')
  never_stacked()
  child.o.columns = 60
  eq({ stand(), widths()[1] }, { 'beside', 32 })
end

T['the old side opens above, and the new side below, for a file with both'] = function()
  child.o.columns, child.o.lines = 160, 40
  opened(FOUR, FOUR_AFTER)
  child.type_keys('\\]')
  eq({ hidden(), boxes().new.height }, { 'old', boxes().panel.height })
  child.type_keys('\\[')
  eq({ hidden(), stand(), where() }, { false, 'stacked', 'new' })
  -- The deleted file, and the one after it.
  for _ = 1, 2 do child.type_keys('\\]') end
  eq({ hidden(), boxes().old.height }, { 'new', boxes().panel.height })
  child.type_keys('\\]')
  eq({ hidden(), stand(), where() }, { false, 'stacked', 'old' })
end

T['the sides are stacked left of a panel on the right'] = function()
  child.o.columns, child.o.lines = 160, 40
  child.lua('require("agent-review").setup({ panel_side = "right" })')
  opened(TWO, TWO_AFTER)
  eq({ stand(), boxes().old.col, boxes().panel.col, boxes().panel.width }, { 'stacked', 0, 128, 32 })
  -- Also once the new side was moved by hand below all, as wide as Neovim.
  child.cmd('wincmd J')
  child.type_keys('\\=')
  eq({ stand(), boxes().panel.col }, { 'stacked', 128 })
  child.o.columns = 240
  eq({ stand(), boxes().old.col, boxes().panel.col }, { 'beside', 0, 208 })
end

-- The rows of each side that show one line of the diff, counted from the top
-- of the side, for the lines both sides show: true when all are the same.
local function level()
  return child.lua([[
    vim.cmd('redraw')
    local w, seen = wins(), 0
    for line = 1, 300 do
      local old = vim.fn.screenpos(w.old, line, 1).row
      -- A deleted line has no row on the new side.
      local there = line < 100 and line or line > 150 and line - 1 or line > 103 and line - 4
      local new = there and vim.fn.screenpos(w.new, there, 1).row or 0
      if old > 0 and new > 0 and vim.api.nvim_win_call(w.old, function() return vim.fn.foldclosed(line) end) == -1 then
        seen = seen + 1
        old = old - vim.api.nvim_win_get_position(w.old)[1]
        new = new - vim.api.nvim_win_get_position(w.new)[1]
        if old ~= new then return ('line %d: %d and %d'):format(line, old, new) end
      end
    end
    return seen > 0
  ]])
end

T['matching lines stay level when the sides are stacked and put back'] = function()
  opened_wide(MANY, MANY_AFTER)
  for _, folds in ipairs({ 'closed', 'open' }) do
    if folds == 'open' then child.cmd('windo silent! %foldopen!') end
    for _, side in ipairs({ 'old', 'new', 'panel' }) do
      for _, at in ipairs({ '46Gzz', '98Gzb', '106Gzz', '108Gzt', '104Gzb', '145Gzt', '152Gzb', '155Gzz', '158Gzb', '167Gzb', '255Gzb' }) do
        child.o.columns = 240
        go(side == 'panel' and 'new' or side)
        child.type_keys(at)
        go(side)
        local seen = { folds, side, at, level() }
        for _, columns in ipairs({ 160, 240 }) do
          child.o.columns = columns
          table.insert(seen, stand())
          table.insert(seen, level())
        end
        eq(seen, { folds, side, at, true, 'stacked', true, 'beside', true })
      end
    end
  end
end

T['stacked sides that wrap long lines stay level'] = function()
  child.o.columns, child.o.lines = 110, 80
  opened(LONG, LONG_AFTER)
  go('new')
  child.type_keys('\\w')
  local function apart()
    local out = {}
    for _, pair in ipairs(rows()) do table.insert(out, pair[2] - pair[1]) end
    return out
  end
  local far = boxes().new.row - boxes().old.row
  eq({ stand(), apart(), padding('vim.api.nvim_win_get_buf(wins().old)') > 0 }, { 'stacked', { far, far, far }, true })
end

T['stacking and back keeps the windows, the cursor, an opened fold and a selection'] = function()
  opened_wide(MANY, MANY_AFTER)
  child.type_keys('10G', 'zo', '50G', 'Vjj')
  local function now()
    return child.lua([[
      local w = wins()
      return { w.old, w.new, vim.fn.mode(), vim.fn.line('v'), vim.fn.line('.'), vim.fn.foldclosed(10), vim.fn.foldclosed(200) ~= -1 }
    ]])
  end
  local before = now()
  eq({ before[3], before[4], before[5], before[6], before[7] }, { 'V', 50, 52, -1, true })
  child.o.columns = 160
  eq({ stand(), now() }, { 'stacked', before })
  child.o.columns = 240
  eq({ stand(), now() }, { 'beside', before })
end

T['text typed while the sides are stacked is one undo'] = function()
  opened_wide()
  child.type_keys('gg', 'Aab')
  child.o.columns = 160
  eq(child.fn.mode(), 'i')
  child.type_keys('cd', '<Esc>')
  eq({ stand(), child.api.nvim_get_current_line() }, { 'stacked', 'oneabcd' })
  child.type_keys('u')
  eq(child.api.nvim_get_current_line(), 'one')
end

T['a comment being typed stays, over its line, when the sides are stacked and put back'] = function()
  opened_wide(MANY, MANY_AFTER)
  child.type_keys('50G', 'zz', '\\c', 'half a')
  local function at()
    child.lua('vim.wait(20) vim.cmd("redraw")')
    return child.lua([[
      local win, w = vim.api.nvim_get_current_win(), wins()
      local line, pos = vim.fn.screenpos(w.new, 50, 1), vim.api.nvim_win_get_position(win)
      return { vim.api.nvim_get_mode().mode, vim.api.nvim_get_current_line(), pos[1] - line.row,
        pos[2] > vim.api.nvim_win_get_position(w.new)[2] }
    ]])
  end
  local before = at()
  eq({ before[1], before[2], before[4] }, { 'i', 'half a', true })
  child.o.columns = 160
  eq({ stand(), at() }, { 'stacked', before })
  child.o.columns = 240
  eq({ stand(), at() }, { 'beside', before })
end

-- What opens a window of the user's beside or below the review's, and the
-- size it has: its width, or its height.
local OTHERS = { { 'botright 10new', 'height', 10 }, { 'botright 60vnew', 'width', 60 } }

T["the user's window"] = MiniTest.new_set({ parametrize = OTHERS })

-- Opens that window; returns a function that gives its size, and whether it
-- has the options that fix a size.
local function users_window(command, what)
  child.cmd(command)
  local win = child.api.nvim_get_current_win()
  go('new')
  return function()
    return child.lua([[
      local win, what = ...
      return { vim.api['nvim_win_get_' .. what](win), vim.wo[win].winfixwidth, vim.wo[win].winfixheight }
    ]], { win, what })
  end
end

T["the user's window"]['keeps its size when the sides are stacked and put back'] = function(command, what, size)
  opened_wide()
  child.o.columns = 300
  local now = users_window(command, what)
  for _, least in ipairs({ 1000, 0 }) do
    child.lua('require("agent-review").setup({ stack_sides_when_columns_below = ... })', { least })
    child.type_keys('\\=')
    eq({ boxes().old.col == boxes().new.col, now() }, { least == 1000, { size, false, false } })
  end
end

T["the user's window"]['keeps its size when a side is hidden and shown again'] = function(command, what, size)
  opened_wide(FOUR, FOUR_AFTER)
  child.lua('require("agent-review").setup({ stack_sides_when_columns_below = 1000 })')
  child.type_keys('\\=')
  local now = users_window(command, what)
  for _, keys in ipairs({ '\\]', '\\]', '\\]', '\\[' }) do
    child.type_keys(keys)
    eq({ keys, hidden(), now() }, { keys, hidden(), { size, false, false } })
  end
end

T['a change of height makes stacked sides equal again, and stacks them once there is room'] = function()
  child.o.columns, child.o.lines = 160, 40
  opened(TWO, TWO_AFTER)
  child.lua('vim.api.nvim_win_set_height(wins().old, 5)')
  child.o.lines = 50
  eq(stand(), 'stacked')
  -- Too low for two sides, each with its bar and a line of text.
  child.o.columns = 240
  child.o.lines = 6
  child.o.columns = 160
  eq({ stand(), child.v.errmsg }, { 'beside', '' })
  child.o.lines = 40
  eq({ stand(), notes() }, { 'stacked', {} })
end

T['the sides are stacked with two rows for each, not with fewer'] = function()
  child.o.columns, child.o.lines = 160, 7
  opened(TWO, TWO_AFTER)
  eq(stand(), 'beside')
  child.o.lines = 8
  eq({ stand(), boxes().old.height, boxes().new.height, child.v.errmsg }, { 'stacked', 2, 2, '' })
end

T['the sides stay beside each other when winminheight leaves no room to stack them'] = function()
  child.o.columns, child.o.lines = 160, 30
  child.o.winheight = 15
  child.o.winminheight = 15
  opened(FOUR, FOUR_AFTER)
  eq({ stand(), child.v.errmsg }, { 'beside', '' })
  -- Also when a side opens again.
  child.type_keys('\\]')
  child.type_keys('\\[')
  eq({ stand(), notes(), child.v.errmsg }, { 'beside', {}, '' })
end

T['a side that opens again is as high as the other, whatever winheight is'] = function()
  child.o.columns, child.o.lines, child.o.winheight = 160, 40, 25
  opened(FOUR, FOUR_AFTER)
  child.type_keys('\\]')
  child.type_keys('\\[')
  eq(stand(), 'stacked')
end

T['a change of height alone keeps the width set for the panel'] = function()
  child.o.columns, child.o.lines = 160, 40
  opened(FOUR, FOUR_AFTER)
  child.lua('vim.api.nvim_win_set_width(wins().panel, 60)')
  child.o.lines = 30
  eq({ stand(), widths()[1] }, { 'stacked', 60 })
  child.type_keys('\\]')
  child.o.lines = 40
  eq({ hidden(), widths()[1] }, { 'old', 60 })
  -- Nor is it made up for later.
  child.cmd('tabnew')
  child.cmd('tabprevious')
  eq(widths()[1], 60)
end

T['guard: widths set by hand after a change of height stay over another tab'] = function()
  opened_wide()
  child.o.lines = 30
  -- Leaves the sides too few columns to stand beside each other.
  child.lua('vim.api.nvim_win_set_width(wins().panel, 90)')
  local before = widths()
  child.cmd('tabnew')
  child.cmd('tabprevious')
  eq({ widths(), before[1] }, { before, 90 })
end

T['guard: a review opens in a Neovim 6 rows high'] = function()
  child.o.columns, child.o.lines = 160, 6
  opened(TWO, TWO_AFTER)
  eq({ stand(), where(), child.v.errmsg }, { 'beside', 'new', '' })
end

T['sides that do not scroll together are not scrolled by a resize'] = function()
  opened_wide(MANY, MANY_AFTER)
  child.cmd('windo set noscrollbind nocursorbind nofoldenable')
  go('old')
  child.type_keys('gg')
  go('new')
  child.type_keys('200G', 'zt')
  child.o.columns = 160
  local tops = child.lua('vim.cmd("redraw") return { vim.fn.line("w0", wins().old), vim.fn.line("w0", wins().new) > 100 }')
  eq({ stand(), tops }, { 'stacked', { 1, true } })
end

-- The file panel hidden while it would leave either side fewer columns than
-- hide_files_panel.when_sides_columns_below (#7).
T['hide_files_panel'] = MiniTest.new_set()

-- Opens a review 40 rows high and `columns` wide, with the settings `more`.
local function opened_hiding(columns, before, after, more)
  child.lua('require("agent-review").setup(...)', { more or vim.empty_dict() })
  child.o.columns, child.o.lines = columns, 40
  return opened(before or TWO, after or TWO_AFTER)
end
local function panel_there() return child.lua('return wins().panel ~= nil') end

T['hide_files_panel']['hides the panel when a side would have fewer than 40 columns, and shows it again'] = function()
  opened_hiding(240)
  local seen = {}
  for _, columns in ipairs({ 73, 72, 73, 240 }) do
    child.o.columns = columns
    table.insert(seen, { stand(), widths() })
  end
  eq(seen, { { 'stacked', { 32, 40, 40 } }, { 'stacked', { vim.NIL, 72, 72 } }, { 'stacked', { 32, 40, 40 } },
    { 'beside', { 32, 103, 103 } } })
  eq({ tabs(), notes(), child.v.errmsg }, { 2, {}, '' })
end

T['hide_files_panel']['when_sides_columns_below sets the columns, and off keeps the panel'] = function()
  opened_hiding(160, nil, nil, { hide_files_panel = { when_sides_columns_below = 128 } })
  eq(widths(), { vim.NIL, 160, 160 })
  child.lua('require("agent-review").setup({ hide_files_panel = { enabled = false, when_sides_columns_below = 128 } })')
  child.type_keys('\\=')
  eq(widths(), { 32, 127, 127 })
end

T['hide_files_panel']['shows the panel as it was'] = MiniTest.new_set({ parametrize = { { 'left' }, { 'right' } } })
T['hide_files_panel']['shows the panel as it was']['on the'] = function(side)
  opened_hiding(100, FOUR, FOUR_AFTER, { panel_side = side })
  local function now()
    return child.lua([[
      local win = wins().panel
      local options = {}
      for name, info in pairs(vim.api.nvim_get_all_options_info()) do
        if info.scope == 'win' then options[name] = vim.wo[win][name] end
      end
      return { options, vim.api.nvim_win_get_cursor(win), #vim.api.nvim_buf_get_keymap(vim.api.nvim_win_get_buf(win), 'n') }
    ]])
  end
  local before, at = now(), boxes().panel
  child.o.columns = 60
  eq(panel_there(), false)
  child.o.columns = 100
  eq({ stand(), boxes().panel, where() }, { 'stacked', at, 'new' })
  eq(now(), before)
  -- Another panel_side is for the next review.
  child.lua('require("agent-review").setup({ panel_side = ... })', { side == 'left' and 'right' or 'left' })
  child.o.columns = 60
  child.o.columns = 100
  eq(boxes().panel, at)
end

T['hide_files_panel']['opens a review with the panel hidden, and hides it after a resize in another tab'] = function()
  opened_hiding(60)
  eq({ stand(), widths(), where() }, { 'stacked', { vim.NIL, 60, 60 }, 'new' })
  child.o.columns = 240
  eq(panel_there(), true)
  child.cmd('tabnew')
  child.o.columns = 60
  child.cmd('tabprevious')
  eq({ stand(), widths() }, { 'stacked', { vim.NIL, 60, 60 } })
end

T['hide_files_panel']['puts the cursor back in the side it came from, where the keys work'] = function()
  opened_hiding(240)
  go('old')
  go('panel')
  child.type_keys('V')
  child.o.columns = 60
  eq({ where(), child.fn.mode(), panel_there() }, { 'old', 'n', false })
  child.type_keys('\\]')
  eq({ child.api.nvim_get_mode(), look('new').name:match('[^/]*$') }, { { mode = 'n', blocking = false }, 'b.lua' })
end

T['hide_files_panel']['does not show the panel for a file shown alone'] = MiniTest.new_set({
  parametrize = { { 60, {} }, { 100, { stack_sides_when_columns_below = 0 } } },
})
T['hide_files_panel']['does not show the panel for a file shown alone']['at'] = function(columns, more)
  opened_hiding(columns, FOUR, FOUR_AFTER, more)
  local seen = { { hidden(), panel_there() } }
  for _ = 1, 3 do
    child.type_keys('\\]', '\\=')
    table.insert(seen, { hidden(), panel_there() })
  end
  eq(seen, { { false, false }, { 'old', false }, { 'new', false }, { false, false } })
end

T['hide_files_panel']['shows the panel while there is no file to show'] = function()
  local top = opened_hiding(60)
  H.write(top .. '/a.lua', TWO['a.lua'])
  H.write(top .. '/b.lua', TWO['b.lua'])
  child.cmd('AgentReview refresh')
  eq(panel_there(), true)
  eq(panel()[4], 'No changes')
  H.write(top .. '/a.lua', 'other\n')
  child.cmd('AgentReview refresh')
  eq({ panel_there(), look('new').lines }, { false, { 'other' } })
  -- Shown from the panel, once a reply brought the file into the list.
  H.write(top .. '/a.lua', TWO['a.lua'])
  child.cmd('AgentReview refresh')
  H.write(top .. '/a.lua', 'again\n')
  child.lua([[
    local r = require('agent_review.ui.layout').current()
    r.rows = require('agent_review.git').changed_files(r.top, r.session.mode, r.session.base_commit)
  ]])
  go('panel')
  child.type_keys('<Tab>')
  eq({ panel_there(), where(), notes() }, { false, 'new', {} })
end

T['hide_files_panel']['asks nothing, and Cancel after a side closed opens the review with the panel hidden'] = function()
  child.lua([[
    _G.asked = 0
    -- Leave open, once it was asked more than it may be: or a review that
    -- asks each time it opens would go on for ever.
    vim.fn.confirm = function() _G.asked = _G.asked + 1 return _G.asked > 2 and 2 or 3 end
  ]])
  opened_hiding(240)
  child.o.columns = 60
  child.lua('vim.wait(20)')
  eq({ child.lua_get('_G.asked'), tabs(), panel_there() }, { 0, 2, false })
  go('old')
  child.cmd('quit')
  eq(child.lua('return vim.wait(1000, function() return _G.asked == 1 and require("agent_review.ui.layout").current() ~= nil end)'), true)
  eq({ stand(), panel_there(), child.v.errmsg }, { 'stacked', false, '' })
end

T['hide_files_panel']['keeps a comment being typed, and the height of a window below'] = function()
  opened_hiding(240, MANY, MANY_AFTER)
  local now = users_window('botright 7new', 'height')
  child.type_keys('50G', '\\c', 'half a')
  for _, columns in ipairs({ 60, 240 }) do
    child.o.columns = columns
    eq({ panel_there(), child.fn.mode(), child.api.nvim_get_current_line(), now() },
      { columns == 240, 'i', 'half a', { 7, false, false } })
  end
end

T['hide_files_panel']['moves the help window off the panel'] = function()
  opened_hiding(240)
  go('panel')
  child.type_keys('?')
  child.o.columns = 60
  eq(child.lua('return vim.api.nvim_win_get_config(0).win == wins().new'), true)
  child.type_keys('q')
  child.lua('vim.wait(20)')
  eq({ split_wins(), child.lua('return vim.api.nvim_win_get_config(0).relative'), child.v.errmsg }, { 2, '', '' })
end

T['hide_files_panel']['shows the panel although its buffer is gone'] = MiniTest.new_set({
  parametrize = { { 'bdelete' }, { 'bunload' }, { 'bwipeout' } },
})
T['hide_files_panel']['shows the panel although its buffer is gone']['after'] = function(command)
  opened_hiding(100)
  local lines = look('panel').lines
  child.o.columns = 60
  child.lua('vim.cmd(... .. "! " .. require("agent_review.ui.layout").current().panel_buf)', { command })
  child.o.columns = 100
  eq({ look('panel').lines, widths()[1], child.v.errmsg }, { lines, 32, '' })
  press('b.lua', '<CR>')
  eq({ where(), look('new').name:match('[^/]*$') }, { 'new', 'b.lua' })
end

T['hide_files_panel']['keeps the window of the panel with a file of the user in it'] = function()
  local top = opened_hiding(240)
  go('panel')
  child.cmd('edit ' .. top .. '/b.lua')
  child.o.columns = 60
  eq({ widths()[1], look('panel').name }, { 32, top .. '/b.lua' })
end

T['hide_files_panel']['survives an autocommand of the user that fails as the panel opens'] = function()
  opened_hiding(60)
  child.cmd("autocmd BufWinEnter * throw 'mine'")
  child.lua('require("agent-review").setup({ hide_files_panel = { enabled = false } })')
  pcall(child.type_keys, '\\=')
  child.cmd('autocmd! BufWinEnter *')
  eq({ widths(), split_wins() }, { { 32, 27, 27 }, 3 })
end

T['hide_files_panel']['a review that opens read-only says why, as its panel cannot'] = function()
  child.o.columns, child.o.lines = 60, 40
  local top = repo(TWO, TWO_AFTER)
  local id = session(top)
  H.write(dir_of(top, id) .. '/events.jsonl', '{"type":"finish","seq":1}\n')
  child.fn.chdir(top)
  child.cmd('AgentReview open')
  eq({ panel_there(), notes() }, { false, { 'agent-review: read-only: finished' } })
  child.cmd('AgentReview close')
  -- Cut to the space of the last line, so that no prompt comes up.
  H.write(dir_of(top, id) .. '/events.jsonl', '')
  H.write(dir_of(top, id) .. '/nvim.lock', 'no lock')
  child.cmd('AgentReview open')
  local said = notes()
  eq({ #said, vim.startswith(said[1], 'agent-review: read-only: '), vim.endswith(said[1], '…'),
    vim.fn.strdisplaywidth(said[1]) == child.v.echospace }, { 1, true, true, true })
  child.cmd('AgentReview close')
  H.write(dir_of(top, id) .. '/events.jsonl', '{"type":"finish","seq":1}\n')
  -- With the panel, which says it, there is no message.
  child.o.columns = 240
  child.cmd('AgentReview open')
  eq({ panel()[3], notes() }, { 'Read-only: finished', {} })
end

T['hide_files_panel']['a review that a refresh finds finished says so, as its panel cannot'] = function()
  local top, id = opened_hiding(60)
  H.write(dir_of(top, id) .. '/events.jsonl', '{"type":"finish","seq":1}\n')
  child.cmd('AgentReview refresh')
  eq(notes(), { 'agent-review: this review is finished' })
  -- With the panel, which says it, there is no message.
  H.write(dir_of(top, id) .. '/events.jsonl', '')
  child.o.columns = 240
  child.cmd('AgentReview refresh')
  eq({ panel()[3], notes() }, { '', {} })
  H.write(dir_of(top, id) .. '/events.jsonl', '{"type":"finish","seq":1}\n')
  child.cmd('AgentReview refresh')
  eq({ panel()[3], notes() }, { 'Read-only: finished', {} })
end

T['hide_files_panel']['a read-only review and the notice of its version are one message'] = function()
  child.o.columns, child.o.lines = 60, 40
  local top, id = started_by('99.0.0')
  H.write(dir_of(top, id) .. '/events.jsonl', '{"type":"finish","seq":1}\n')
  child.fn.chdir(top)
  child.cmd('AgentReview open')
  local own = child.lua('return require("agent_review.version").version')
  eq(notes(), { ('agent-review: read-only: finished; the agent runs 99.0.0, this Neovim %s: update the plugin in Neovim'):format(own) })
end

T['hide_files_panel']['keeps the windows of the user over each hide and show'] = MiniTest.new_set({
  parametrize = { { 'left', 240, 30 }, { 'right', 240, 30 }, { 'left', 60, 10 }, { 'right', 60, 10 } },
})
T['hide_files_panel']['keeps the windows of the user over each hide and show']['panel on the'] = function(side, columns, size)
  opened_hiding(columns, nil, nil, { panel_side = side })
  local now = users_window(('botright %dvnew'):format(size), 'width')
  for _ = 1, 2 do
    for _, least in ipairs({ 1000, 1 }) do
      child.lua('require("agent-review").setup({ hide_files_panel = { when_sides_columns_below = ... } })', { least })
      child.type_keys('\\=')
      eq({ panel_there(), now() }, { least == 1, { size, false, false } })
    end
  end
  eq({ stand(), widths()[1] }, { columns == 240 and 'beside' or 'stacked', 32 })
end

T['hide_files_panel']['shows the panel on the file that is open by then'] = function()
  opened_hiding(60, FOUR, FOUR_AFTER)
  child.type_keys('\\]')
  child.o.columns = 240
  eq(child.lua('return vim.api.nvim_win_call(wins().panel, vim.api.nvim_get_current_line)'), 'A b.lua')
end

T['hide_files_panel']['shows the panel in a window of its own when the user split it'] = function()
  opened_hiding(240)
  go('panel')
  child.cmd('belowright split')
  local copy = child.api.nvim_get_current_win()
  go('new')
  child.o.columns = 60
  child.o.columns = 240
  eq({ child.lua('return wins().panel ~= ...', { copy }), split_wins(), widths()[1] }, { true, 4, 32 })
end

T['hide_files_panel']['hides the panel that a refresh puts back in its window'] = function()
  opened_hiding(240)
  go('panel')
  child.cmd('enew')
  go('new')
  child.o.columns = 60
  eq(panel_there(), true)
  child.cmd('AgentReview refresh')
  eq({ stand(), widths() }, { 'stacked', { vim.NIL, 60, 60 } })
end

T['hide_files_panel']['shows the panel once there are the rows for it, also beside a file shown alone'] = function()
  opened_hiding(240, FOUR, FOUR_AFTER)
  child.type_keys('\\]')
  child.o.lines = 6
  child.o.columns = 73
  eq({ hidden(), panel_there() }, { 'old', false })
  child.o.lines = 40
  eq({ hidden(), panel_there() }, { 'old', true })
end

T['hide_files_panel']['a comment in the old side stays over its line when the panel is hidden'] = function()
  opened_hiding(100, MANY, MANY_AFTER)
  go('old')
  child.type_keys('50G', '\\c', 'half a')
  local function column()
    child.lua('vim.wait(20) vim.cmd("redraw")')
    return child.lua('return vim.api.nvim_win_get_position(0)[2] - vim.api.nvim_win_get_position(wins().old)[2]')
  end
  local before = column()
  child.o.columns = 72
  eq({ panel_there(), child.fn.mode(), column() }, { false, 'i', before })
end

T['hide_files_panel']['guard: off, widths set by hand stay when a first file comes'] = function()
  child.lua('require("agent-review").setup({ hide_files_panel = { enabled = false } })')
  opened_wide(TWO, { ['a.lua'] = TWO['a.lua'], ['b.lua'] = TWO['b.lua'] })
  by_hand()
  local before = widths()
  H.write(child.fn.getcwd() .. '/a.lua', 'other\n')
  child.cmd('AgentReview refresh')
  eq({ widths(), look('new').lines }, { before, { 'other' } })
end

T['hide_files_panel']['guard: off, the panel stays at any width'] = function()
  child.lua('require("agent-review").setup({ hide_files_panel = { enabled = false } })')
  notes()
  child.o.columns, child.o.lines = 60, 40
  opened(TWO, TWO_AFTER)
  eq(widths()[1], 32)
end

-- The key that shows and hides the file panel, whatever room there is (#7).
T['the panel key'] = MiniTest.new_set()

-- Presses the key; returns whether the panel is there, and the window the
-- cursor is in. Without the key, Neovim would wait for more.
local function panel_key()
  child.type_keys('\\e')
  eq(child.api.nvim_get_mode(), { mode = 'n', blocking = false })
  return { panel_there(), where() }
end
local HIDING = { parametrize = { { true }, { false } } }
local function set_hiding(on)
  child.lua('require("agent-review").setup({ hide_files_panel = { enabled = ... } })', { on })
end

T['the panel key']['hides the panel, and shows it with the cursor on the open file'] = MiniTest.new_set(HIDING)
T['the panel key']['hides the panel, and shows it with the cursor on the open file']['hiding by itself'] = function(on)
  set_hiding(on)
  opened_wide(FOUR, FOUR_AFTER)
  eq({ panel_key(), stand(), widths() }, { { false, 'new' }, 'beside', { vim.NIL, 120, 119 } })
  child.type_keys('\\]', '\\]', '\\]')
  eq({ panel_key(), stand(), widths() }, { { true, 'panel' }, 'beside', { 32, 103, 103 } })
  eq(child.api.nvim_get_current_line(), 'M d.lua')
  -- From the panel, back to the side it was entered from.
  go('old')
  go('panel')
  eq({ panel_key(), tabs(), notes(), child.v.errmsg }, { { false, 'old' }, 2, {}, '' })
end

T['the panel key']['what it hid stays hidden until it is pressed again'] = MiniTest.new_set(HIDING)
T['the panel key']['what it hid stays hidden until it is pressed again']['hiding by itself'] = function(on)
  set_hiding(on)
  local top = opened_wide(FOUR, FOUR_AFTER)
  eq(panel_key(), { false, 'new' })
  local steps = {
    { 'narrower', function() child.o.columns = 200 end }, { 'narrow', function() child.o.columns = 60 end },
    { 'wide', function() child.o.columns = 240 end }, { 'lower', function() child.o.lines = 30 end },
    { 'layout key', function() child.type_keys('\\=') end }, { 'next file', function() child.type_keys('\\]') end },
    { 'refresh', function() child.cmd('AgentReview refresh') end },
    { 'another tab', function() child.cmd('tabnew') child.o.columns = 250 child.cmd('tabprevious') end },
    { 'no file', function()
      for path, text in pairs(FOUR) do H.write(top .. '/' .. path, text) end
      vim.uv.fs_unlink(top .. '/b.lua')
      child.cmd('AgentReview refresh')
    end },
    { 'a file again', function() H.write(top .. '/a.lua', 'other\n') child.cmd('AgentReview refresh') end },
  }
  for _, step in ipairs(steps) do
    step[2]()
    eq({ step[1], panel_there(), child.v.errmsg }, { step[1], false, '' })
  end
  eq(panel_key(), { true, 'panel' })
  -- The key hides it no more: there is room.
  child.o.columns = 200
  eq(panel_there(), true)
end

T['the panel key']['a panel hidden for want of room comes back by itself, one the key hid does not'] = function()
  opened_hiding(60)
  child.o.columns = 240
  eq(panel_there(), true)
  child.o.columns = 60
  eq({ panel_there(), panel_key(), panel_key() }, { false, { true, 'panel' }, { false, 'new' } })
  child.o.columns = 240
  eq(panel_there(), false)
  eq(panel_key(), { true, 'panel' })
end

T['the panel key']['a panel it showed is hidden again for want of room, at the next width or by the layout key'] = function()
  opened_hiding(60)
  eq({ panel_key(), widths() }, { { true, 'panel' }, { 32, 27, 27 } })
  -- Not by a change of height, nor by a file picked in it.
  child.o.lines = 30
  press('b.lua', '<CR>')
  eq({ panel_there(), where() }, { true, 'new' })
  child.o.columns = 59
  eq({ panel_there(), where() }, { false, 'new' })
  child.o.columns = 240
  eq(panel_there(), true)
  child.o.columns = 60
  eq(panel_key(), { true, 'panel' })
  child.type_keys('=')
  eq({ panel_there(), where() }, { false, 'new' })
  child.o.columns = 240
  eq(panel_there(), true)
end

T['the panel key']['a panel it showed stays when the sides go beside each other for want of rows'] = function()
  opened_hiding(60)
  eq(panel_key(), { true, 'panel' })
  child.lua('require("agent-review").setup({ stack_sides_when_columns_below = 0 })')
  child.o.lines = 30
  eq({ stand(), panel_there() }, { 'beside', true })
end

T['the panel key']['puts stacked sides beside each other where the panel took the room for it'] = function()
  opened_hiding(170)
  eq({ stand(), panel_key(), stand(), panel_key(), stand() },
    { 'stacked', { false, 'new' }, 'beside', { true, 'panel' }, 'stacked' })
end

T['the panel key']['works with no file to show'] = function()
  opened_hiding(240, TWO, { ['a.lua'] = TWO['a.lua'] })
  eq({ panel()[4], panel_key(), panel_key() }, { 'No changes', { false, 'new' }, { true, 'panel' } })
end

T['the panel key']['Cancel after a side closed opens the review with the panel still hidden'] = function()
  child.lua('_G.asked = 0 vim.fn.confirm = function() _G.asked = _G.asked + 1 return _G.asked > 2 and 2 or 3 end')
  opened_wide()
  eq(panel_key(), { false, 'new' })
  child.cmd('quit')
  eq(child.lua('return vim.wait(1000, function() return _G.asked == 1 and require("agent_review.ui.layout").current() ~= nil end)'), true)
  child.lua('vim.wait(20)')
  eq({ stand(), panel_there(), child.lua_get('_G.asked') }, { 'beside', false, 1 })
  child.o.columns = 200
  eq({ panel_there(), panel_key() }, { false, { true, 'panel' } })
end

T['the panel key']['hides the window of the panel with a file of the user in it'] = function()
  local top = opened_wide()
  go('panel')
  child.cmd('edit ' .. top .. '/b.lua')
  child.api.nvim_buf_set_lines(0, 0, -1, false, { 'not saved' })
  go('new')
  eq(panel_key(), { false, 'new' })
  eq(child.lua('return vim.api.nvim_buf_get_lines(vim.fn.bufnr(...), 0, -1, false)', { top .. '/b.lua' }), { 'not saved' })
  eq({ panel_key(), panel()[1] }, { { true, 'panel' }, 'Working tree · 2 files' })
end

T['the panel key']['says so when there is no room, and changes nothing'] = function()
  opened_hiding(60)
  local before = { stand(), widths() }
  child.o.winwidth = 45
  child.o.winminwidth = 45
  eq({ panel_key(), notes() }, { { false, 'new' }, { 'agent-review: there is no room for the file panel' } })
  eq({ stand(), widths() }, before)
  -- It was not the key that hid it.
  child.o.winminwidth = 1
  child.o.columns = 240
  eq(panel_there(), true)
  -- One that the key did hide stays hidden.
  eq(panel_key(), { false, 'new' })
  child.o.columns = 60
  child.o.winminwidth = 45
  eq(panel_key()[1], false)
  child.o.winminwidth = 1
  child.o.columns = 240
  eq(panel_there(), false)
end

T['the panel key']['a panel hidden for want of room comes back when a change of height makes it'] = function()
  opened_hiding(240)
  child.o.lines = 7
  child.o.columns = 110
  eq({ stand(), panel_there() }, { 'beside', false })
  child.o.lines = 40
  eq({ stand(), panel_there() }, { 'stacked', true })
end

T['the panel key']['from Insert mode, the panel opens in Normal mode'] = function()
  opened_hiding(60)
  child.type_keys('i', '<C-o>\\e')
  child.lua('vim.wait(20)')
  eq({ where(), child.fn.mode(1), child.v.errmsg }, { 'panel', 'n', '' })
end

if vim.fn.has('nvim-0.13') == 1 then
  T['the panel key']['with the command-line window left open in another window, hides the panel'] = function()
    opened_wide()
    child.type_keys('q:')
    child.cmd('wincmd p')
    eq({ child.fn.getcmdwintype(), child.fn.win_gettype() }, { ':', '' })
    eq({ panel_key(), child.v.errmsg }, { { false, 'new' }, '' })
  end
end


T['incompatible'] = MiniTest.new_set()

-- Sets `fields` in the session.json of the review `id` of `top`; returns the
-- review's folder.
local function change_session(top, id, fields)
  local path = ('%s/.agent-review/%s/session.json'):format(top, id)
  H.write(path, vim.json.encode(vim.tbl_extend('force', vim.json.decode(H.read(path)), fields)))
  return vim.fs.dirname(path)
end

-- Opens the newest review of `top`: the dialogs the child showed, its
-- messages, its tabs, and whether the review in `dir` got a lock.
local function opened(top, dir)
  child.lua([[
    _G.dialogs = {}
    -- The words, with the lines the dialog breaks them into joined again.
    vim.fn.confirm = function(msg, buttons) table.insert(_G.dialogs, { (msg:gsub('\n(.)', ' %1')), buttons }) return 1 end
  ]])
  child.fn.chdir(top)
  child.cmd('AgentReview open')
  return { child.lua_get('_G.dialogs'), notes(), tabs(), vim.uv.fs_stat(dir .. '/nvim.lock') ~= nil }
end

-- What a dialog of `text` gives confirm(): question.confirm ends it in a line
-- break.
local function dialog(text) return { 'agent-review: ' .. text .. '\n', '&OK' } end

-- Format number 2 is the next one after VERSION in session.lua, so that a
-- check off by one takes it as its own: raise it with VERSION.
T['incompatible']['a review too new is refused: update the plugin'] = function()
  local top, id = started_by('99.0.0')
  local own = child.lua('return require("agent_review.version").version')
  eq(opened(top, change_session(top, id, { version = 2 })), { { dialog(
    ('update the plugin in Neovim, restart Neovim and start a new review: 99.0.0 started this one, '
      .. 'and this Neovim has %s'):format(own)) }, {}, 1, false })
end

T['incompatible']['a review of a tool too old is refused: update the agent'] = function()
  local own = child.lua('return require("agent_review.version").version')
  for _, old in ipairs({ '0.0.1', '0.1.0-dev.3', '0.1.0-dev.3+abc' }) do
    local top, id = started_by(old)
    eq(opened(top, change_session(top, id, {})), { { dialog(
      ("update the agent's plugin (README, Updating) and start a new review: %s started this one, "
        .. 'and this Neovim has %s'):format(old, own)) }, {}, 1, false })
  end
end

T['incompatible']['a review of a tool too old whose log is damaged is refused'] = function()
  local top, id = started_by('0.1.0-dev.3')
  local dir = change_session(top, id, {})
  H.write(dir .. '/events.jsonl', 'no event\n')
  local said = opened(top, dir)
  local text = said[1][1] and said[1][1][1] or ''
  eq({ #said[1], text:find("update the agent's plugin", 1, true) ~= nil, said[3] }, { 1, true, 1 })
end

-- One review a case: two started in the same second clash (AGENTS.md).
for _, version in ipairs({ '0.1.0-dev.4', 'garbage' }) do
  T['incompatible']['guard: a review of tool ' .. version .. ' opens'] = function()
    local top, id = started_by(version)
    eq(opened(top, change_session(top, id, {}))[3], 2)
  end
end

T['incompatible']['guard: a review that is over opens read-only whatever tool started it'] = function()
  local top, id = started_by('0.1.0-dev.3')
  local dir = change_session(top, id, {})
  assert(require('agent_review.events').append(dir, { type = 'finish' }))
  eq(opened(top, dir)[3], 2)
  eq(child.lua('return require("agent_review.ui.layout").current().read_only'), 'finished')
end

-- nvim -c 'AgentReview open', as the OPEN line runs it.
T['incompatible']['at startup, the refusal is a dialog too'] = function()
  local top, id = started_by('0.1.0-dev.3')
  change_session(top, id, {})
  child.restart({ '--cmd', 'set runtimepath^=' .. vim.fn.fnameescape(H.root), '--cmd',
    'lua _G.dialogs = {} vim.fn.confirm = function(msg) table.insert(_G.dialogs, msg) return 1 end',
    '-c', 'AgentReview open ' .. id .. ' ' .. vim.fn.fnameescape(top) })
  eq(vim.wait(2000, function() return #child.lua_get('_G.dialogs') > 0 end, 20), true)
  local said = child.lua_get('_G.dialogs')
  eq({ #said, said[1]:find("update the agent's plugin", 1, true) ~= nil, tabs() }, { 1, true, 1 })
end

-- On Neovim 0.11 and later confirm() runs scheduled work while it waits; a
-- plain vim.wait does on 0.10 too, as a stand-in for the user's reading.
T['incompatible']['a second refusal while the dialog is open asks nothing inside it'] = function()
  local top, id = started_by('0.1.0-dev.3')
  change_session(top, id, {})
  child.fn.chdir(top)
  child.lua([[
    _G.depth, _G.deepest, _G.asked = 0, 0, 0
    vim.fn.confirm = function()
      _G.asked, _G.depth = _G.asked + 1, _G.depth + 1
      _G.deepest = math.max(_G.deepest, _G.depth)
      vim.wait(300)
      _G.depth = _G.depth - 1
      return 1
    end
    local command = require('agent_review.command')
    vim.schedule(function() command.run({ 'open' }) end)
    vim.schedule(function() command.run({ 'open' }) end)
  ]])
  eq(vim.wait(3000, function() return child.lua_get('_G.asked') > 0 and child.lua_get('_G.depth') == 0 end, 20), true)
  vim.uv.sleep(400)
  eq({ child.lua_get('_G.deepest'), child.lua_get('_G.asked'), tabs() }, { 1, 1, 1 })
end

T['incompatible']['guard: a review that a newer one replaced opens read-only whatever tool started it'] = function()
  local top, id = started_by('0.1.0-dev.3')
  local dir = change_session(top, id, {})
  H.write(dir .. '/closed', '{}')
  eq(opened(top, dir)[3], 2)
  eq(child.lua('return require("agent_review.ui.layout").current().read_only'), 'replaced by a newer review')
end

-- noice.nvim shows a dialog in a box as wide as the screen, 76 columns inside
-- at 80, and cuts each line at its edge.
T['incompatible']['the dialog breaks its words into lines that fit the screen'] = function()
  local top, id = started_by('0.1.0-dev.3+a-build-name-that-makes-it-long')
  local dir = change_session(top, id, {})
  child.o.columns = 80
  child.lua([[
    _G.raw = nil
    vim.fn.confirm = function(msg) _G.raw = msg return 1 end
  ]])
  child.fn.chdir(top)
  child.cmd('AgentReview open')
  local lines = vim.split(child.lua('return _G.raw or ""'), '\n', { trimempty = true })
  local widths = vim.tbl_map(function(line) return vim.fn.strdisplaywidth(line) <= 72 end, lines)
  eq({ #lines > 1, widths, table.concat(lines, ' '):find('and this Neovim has ', 1, true) ~= nil },
    { true, vim.tbl_map(function() return true end, lines), true })
  eq(vim.uv.fs_stat(dir .. '/nvim.lock'), nil)
end

T['incompatible']['guard: one too new that names no tool is refused as before'] = function()
  local top, id = started_by('99.0.0')
  local said = opened(top, change_session(top, id, { version = 99, tool = 5 }))
  eq({ said[1], said[2][1]:find('was written by a newer agent-review', 1, true) ~= nil, said[3] }, { {}, true, 1 })
end

return T
