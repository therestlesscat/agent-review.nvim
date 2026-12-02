-- The line :AgentReview open shows while a review loads
-- (lua/agent_review/ui/spinner.lua), in a Neovim of its own. The command is
-- typed as keys, as a user types it, and git's listing of the changed files
-- is made slow, so that the test reads the screen while the review loads:
-- the child answers only while it waits in a wait that runs other work.
local H = dofile('tests/helpers.lua')
local eq = MiniTest.expect.equality

local child = MiniTest.new_child_neovim()

-- The text of the loading line, after its mark.
local LOADING = 'agent-review: opening the newest open review'
local MARKS = { '|', '/', '-', '\\' }

-- Whether `s` is the loading line: a mark, a space and its text.
local function is_loading(s)
  return vim.tbl_contains(MARKS, s:sub(1, 1)) and s:sub(2, 2 + #'agent-review: op') == ' agent-review: op'
end

-- Starts the child with the plugin, and `args` after.
local function start(args)
  child.restart(vim.list_extend({ '--cmd', 'set runtimepath^=' .. vim.fn.fnameescape(H.root) }, args or {}))
  child.lua([[
    -- git diff --numstat, the longest step of the listing, takes 0.6 s more.
    local system = vim.system
    vim.system = function(cmd, opts, on_exit)
      if vim.tbl_contains(cmd, '--numstat') then
        cmd = vim.list_extend({ 'sh', '-c', 'sleep 0.6; exec "$0" "$@"' }, cmd)
      end
      return system(cmd, opts, on_exit)
    end
  ]])
end

-- Keeps what is notified, instead of showing it.
local function keep_notes()
  child.lua([[
    _G.notes = {}
    vim.notify = function(msg) table.insert(_G.notes, msg) end
  ]])
end
local function notes() return child.lua('local n = _G.notes _G.notes = {} return n') end

local T = MiniTest.new_set({ hooks = { pre_case = start, post_once = child.stop } })

-- The last row of the screen, without the spaces after it.
local function row()
  return child.lua([[
    local s = {}
    for c = 1, vim.o.columns do s[c] = vim.fn.screenstring(vim.o.lines, c) end
    return (table.concat(s):gsub('%s+$', ''))
  ]])
end
local function tabs() return child.fn.tabpagenr('$') end

-- Waits up to 5 seconds for `fn` to give true, asking the child every 20 ms;
-- returns its last value. A request waits while the child holds its main
-- loop, so the time is counted here.
local function until_(fn)
  local stop = vim.uv.now() + 5000
  local got
  repeat
    got = fn()
    if got then return got end
    vim.uv.sleep(20)
    vim.uv.update_time()
  until vim.uv.now() > stop
  return got
end

-- What the screen holds when the loading line is first seen: its row and
-- the number of tabs, asked at once. nil when it is not seen in 5 seconds.
local function loading_seen()
  return until_(function()
    local got = child.lua([[
      local s = {}
      for c = 1, vim.o.columns do s[c] = vim.fn.screenstring(vim.o.lines, c) end
      return { row = (table.concat(s):gsub('%s+$', '')), tabs = vim.fn.tabpagenr('$') }
    ]])
    return is_loading(got.row) and got or nil
  end)
end

-- A repository with a changed file and a review of it, the child in its
-- folder. `tool` is the version of the tool that started the review.
local function review(tool)
  local top = H.repo()
  H.write(top .. '/a.lua', 'one\n')
  H.commit_all(top)
  H.write(top .. '/a.lua', 'two\n')
  local git = require('agent_review.git')
  local id = assert(require('agent_review.session').create(top, {
    mode = 'worktree', base_commit = git.base_commit(top, 'worktree'), files = {},
    tool = tool and { version = tool, path = H.tool } or nil,
  }))
  child.fn.chdir(top)
  return top, id
end

local function type_open() child.api.nvim_input(':AgentReview open\r') end
local function opened() return until_(function() return tabs() == 2 end) end

T['the line shows at once, while only the user\'s tab is there'] = function()
  review()
  type_open()
  local seen = loading_seen()
  eq(seen and { seen.row:sub(3), seen.tabs } or 'not seen', { LOADING, 1 })
  eq(opened(), true)
end

T['the mark turns while git lists the files'] = function()
  review()
  type_open()
  local first = loading_seen()
  eq(first ~= nil, true)
  local other = until_(function()
    local now = row()
    return is_loading(now) and now ~= first.row and tabs() == 1 and now or nil
  end)
  eq(other and { other:sub(3), first.row:sub(3) } or 'no other mark', { LOADING, LOADING })
  eq(opened(), true)
end

T['once the tab shows, the line is gone and the mark is stopped'] = function()
  review()
  type_open()
  eq(opened(), true)
  eq(row(), '')
  child.lua([[vim.api.nvim_echo({ { 'after' } }, false, {})]])
  vim.uv.sleep(300)
  eq(row(), 'after')
end

T['guard: the mark is not drawn again once the line is cleared'] = function()
  review()
  -- The first file's sides take 0.4 s more, so that turns of the mark are
  -- due while the rest of the open holds the main loop.
  child.lua([[
    local system = vim.system
    vim.system = function(cmd, opts, on_exit)
      if vim.tbl_contains(cmd, 'cat-file') then
        cmd = vim.list_extend({ 'sh', '-c', 'sleep 0.4; exec "$0" "$@"' }, cmd)
      end
      return system(cmd, opts, on_exit)
    end
  ]])
  type_open()
  eq(opened(), true)
  vim.uv.sleep(300)
  eq(row(), '')
end

T['guard: a refusal leaves no loading line'] = function()
  review()
  keep_notes()
  -- The review's old side is a commit that is not there.
  local dir = vim.fn.glob(child.fn.getcwd() .. '/.agent-review/*')
  local data = vim.json.decode(H.read(dir .. '/session.json'))
  data.base_commit = string.rep('1', 40)
  H.write(dir .. '/session.json', vim.json.encode(data))
  type_open()
  local said = until_(function()
    local n = child.lua('return _G.notes')
    return #n > 0 and n or nil
  end)
  eq(said ~= nil and vim.startswith(said[1], 'agent-review: '), true)
  vim.uv.sleep(300)
  eq({ is_loading(row()), tabs() }, { false, 1 })
end

T['guard: a message given after the listing is not cleared'] = function()
  review()
  child.lua([[
    local marks = require('agent_review.ui.marks')
    local colours = marks.colours
    marks.colours = function(...)
      vim.api.nvim_echo({ { 'said during the open' } }, true, {})
      return colours(...)
    end
  ]])
  type_open()
  eq(opened(), true)
  eq(row(), 'said during the open')
end

T['guard: the version notice is shown after the line'] = function()
  review('99.0.0')
  -- Wide enough for the whole notice.
  child.o.columns = 120
  type_open()
  eq(opened(), true)
  local own = child.lua('return require("agent_review.version").version')
  eq(row(), ('agent-review: the agent runs 99.0.0, this Neovim %s: update the plugin in Neovim'):format(own))
end

T['a remote open of the same review while it loads is refused, and makes no second tab'] = function()
  local top, id = review()
  keep_notes()
  type_open()
  eq(loading_seen() ~= nil, true)
  eq(child.lua('return require("agent_review.command").remote(...)', { id, top }), 'not opened')
  eq(opened(), true)
  vim.uv.sleep(100)
  eq({ tabs(), notes() }, { 2, { 'agent-review: the review is being opened' } })
end

T['the line is drawn before git runs, and cut to what an echo can show'] = function()
  review()
  child.o.columns = 40
  child.lua([[
    _G.echoes = {}
    local echo = vim.api.nvim_echo
    vim.api.nvim_echo = function(chunks, ...)
      table.insert(_G.echoes, chunks[1] and chunks[1][1] or '')
      return echo(chunks, ...)
    end
    local system = vim.system
    vim.system = function(cmd, ...)
      if cmd[1] == 'git' or vim.tbl_contains(cmd, 'git') then table.insert(_G.echoes, 'GIT') end
      return system(cmd, ...)
    end
  ]])
  type_open()
  eq(opened(), true)
  local echoes = child.lua('return _G.echoes')
  -- At once: before the first git command.
  eq(echoes[1] and is_loading(echoes[1]), true)
  local space = child.v.echospace
  local drawn = vim.tbl_filter(is_loading, echoes)
  for _, s in ipairs(drawn) do eq({ s:sub(3), vim.fn.strchars(s) }, { LOADING:sub(1, space - 2), space }) end
end

T['after the listing throws, the review can be opened again'] = function()
  review()
  keep_notes()
  child.lua([[
    local git = require('agent_review.git')
    local changed_files = git.changed_files
    git.changed_files = function(...)
      git.changed_files = changed_files
      error('the listing broke', 0)
    end
  ]])
  type_open()
  eq(until_(function() return #child.lua('return _G.notes') > 0 end), true)
  eq(notes(), { 'agent-review: the listing broke' })
  type_open()
  eq(opened(), true)
  eq(notes(), {})
end

T['a message given while git lists the files stays, and the mark stops'] = function()
  review()
  type_open()
  eq(loading_seen() ~= nil, true)
  child.lua([[vim.notify('another plugin says hello', vim.log.levels.WARN)]])
  eq(opened(), true)
  eq(row(), 'another plugin says hello')
end

T['Ctrl-C while git lists the files stops the open'] = function()
  review()
  keep_notes()
  type_open()
  eq(loading_seen() ~= nil, true)
  child.api.nvim_input('<C-c>')
  local said = until_(function()
    local n = child.lua('return _G.notes')
    return #n > 0 and n or nil
  end)
  eq(said, { 'agent-review: git was killed by signal 9' })
  vim.uv.sleep(300)
  eq({ tabs(), is_loading(row()) }, { 1, false })
end

T['guard: at startup (nvim -c) the review opens with no loading line'] = function()
  local top = H.repo()
  H.write(top .. '/a.lua', 'one\n')
  H.commit_all(top)
  H.write(top .. '/a.lua', 'two\n')
  local git = require('agent_review.git')
  assert(require('agent_review.session').create(top, {
    mode = 'worktree', base_commit = git.base_commit(top, 'worktree'), files = {},
  }))
  start({
    '--cmd', 'cd ' .. vim.fn.fnameescape(top),
    '--cmd', [[lua _G.echoes = {} local e = vim.api.nvim_echo vim.api.nvim_echo = function(c, ...) table.insert(_G.echoes, c[1] and c[1][1] or '') return e(c, ...) end]],
    '-c', 'AgentReview open',
  })
  eq(tabs(), 2)
  eq(vim.tbl_filter(is_loading, child.lua('return _G.echoes')), {})
end

T['guard: the version notice is given when the first file cannot be shown'] = function()
  review('99.0.0')
  keep_notes()
  child.lua([[require('agent_review.ui.layout').show = function() return nil, 'a.lua: cannot be shown' end]])
  type_open()
  eq(opened(), true)
  vim.uv.sleep(100)
  local own = child.lua('return require("agent_review.version").version')
  eq(notes(), {
    ('agent-review: the agent runs 99.0.0, this Neovim %s: update the plugin in Neovim'):format(own),
    'agent-review: a.lua: cannot be shown',
  })
end

return T
