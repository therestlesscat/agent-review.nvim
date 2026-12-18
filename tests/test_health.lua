-- The health page, :checkhealth agent-review (lua/agent-review/health.lua).
local H = dofile('tests/helpers.lua')
local eq = MiniTest.expect.equality

local child = MiniTest.new_child_neovim()

local T = MiniTest.new_set({
  hooks = {
    pre_case = function()
      child.restart({ '--cmd', 'set runtimepath^=' .. vim.fn.fnameescape(H.root) })
      -- Every message is counted, and still shown.
      child.lua([[
        _G.notes = {}
        local notify = vim.notify
        vim.notify = function(msg, ...)
          table.insert(_G.notes, msg)
          return notify(msg, ...)
        end
      ]])
    end,
    post_once = child.stop,
  },
})

-- The rows of the page, each as `STATUS words`, or as its words alone for an
-- INFO row, which has no status. 0.12 puts a mark before the status, 0.10
-- none.
local function page()
  child.cmd('checkhealth agent-review')
  local rows = {}
  for _, line in ipairs(child.api.nvim_buf_get_lines(0, 0, -1, false)) do
    if vim.startswith(line, '- ') then
      table.insert(rows, (line:sub(3):gsub('^[\128-\255]+%s*', '')))
    end
  end
  return rows
end

-- The row of the page that starts with `start`, or nil.
local function row(start)
  for _, r in ipairs(page()) do
    if vim.startswith(r, start) then return r end
  end
end

-- A git first on the child's PATH that prints `version` for --version and
-- hands every other call to the real git.
local function fake_git(version)
  local dir = H.tmpdir()
  H.write(dir .. '/git', ('#!/bin/sh\nfor last; do :; done\n'
    .. 'if [ "$last" = "--version" ]; then printf "%%s\\n" %s; exit 0; fi\nexec %s "$@"\n')
    :format(vim.fn.shellescape(version), vim.fn.shellescape(vim.fn.exepath('git'))), true)
  child.lua('vim.env.PATH = ... .. ":" .. vim.env.PATH', { dir })
end

-- An nvim-web-devicons module of the child's, holding `text`.
local function devicons(text)
  local dir = H.tmpdir()
  H.write(dir .. '/lua/nvim-web-devicons.lua', text)
  child.lua('vim.opt.runtimepath:prepend(...)', { dir })
end

T['the page is found, and names the versions of Neovim and agent-review'] = function()
  local rows = page()
  local v = child.lua('local v = vim.version() return ("%d.%d.%d"):format(v.major, v.minor, v.patch)')
  local own = child.lua('return require("agent_review.version").version')
  eq({ rows[1], rows[2] }, { ('OK Neovim %s (0.10 or later needed)'):format(v), 'OK agent-review ' .. own })
end

-- As tests/test_plugin.lua fakes one. The page stops at that row.
T['on a Neovim older than 0.10, one row'] = function()
  child.lua('vim.version = function() return { major = 0, minor = 9, patch = 5 } end')
  eq(page(), { 'ERROR agent-review needs Neovim 0.10 or later, but this Neovim is 0.9.5' })
end

T['git found'] = function()
  local out = vim.trim(vim.fn.system({ 'git', '--version' }))
  local number = out:match('%d+%.%d+%.?%d*'):gsub('%.$', '')
  eq(row('OK git'), ('OK git %s (2.22 or later needed)'):format(number))
end

T['git, by what --version prints'] = MiniTest.new_set({
  parametrize = {
    { 'git version 2.21.0', 'WARNING git 2.21.0: 2.22 or later is supported; with 2.17 to 2.21 a nested '
      .. 'repository with no commits shows its files one by one' },
    { 'git version 2.17.0', 'WARNING git 2.17.0: 2.22 or later is supported; with 2.17 to 2.21 a nested '
      .. 'repository with no commits shows its files one by one' },
    { 'git version 2.16.6', 'ERROR git 2.16.6: 2.22 or later needed' },
    { 'git version 2.22.0', 'OK git 2.22.0 (2.22 or later needed)' },
    { 'git version 2.39.3 (Apple Git-146)', 'OK git 2.39.3 (2.22 or later needed)' },
    { 'git version 2.43.0.windows.1', 'OK git 2.43.0 (2.22 or later needed)' },
    { 'git version 2.45', 'OK git 2.45 (2.22 or later needed)' },
    { 'no version here', 'ERROR git --version printed no version: no version here' },
  },
})
T['git, by what --version prints']['gives'] = function(printed, expected)
  fake_git(printed)
  eq(page()[3], expected)
end

-- A git whose --version fails says how.
T['git, when --version fails'] = MiniTest.new_set({
  parametrize = {
    { 'exit 3', 'ERROR git --version failed with code 3' },
    { 'echo broken >&2; exit 3', 'ERROR git --version failed with code 3: broken' },
    { 'kill -9 $$', 'ERROR git --version was killed by signal 9' },
  },
})
T['git, when --version fails']['gives'] = function(script, expected)
  local dir = H.tmpdir()
  H.write(dir .. '/git', '#!/bin/sh\n' .. script .. '\n', true)
  child.lua('vim.env.PATH = ... .. ":" .. vim.env.PATH', { dir })
  eq(page()[3], expected)
end

T['git not on PATH'] = function()
  child.lua('vim.env.PATH = ...', { H.tmpdir() })
  eq(page()[3], 'ERROR git not found on PATH')
end

T['icons'] = MiniTest.new_set()

T['icons']['off'] = function()
  child.lua('require("agent-review").setup({ panel_icons = false })')
  eq(page()[4], 'panel_icons is off: the file panel shows no icons')
end

T['icons']['on, with no nvim-web-devicons'] = function()
  eq(page()[4], 'WARNING nvim-web-devicons not found: the file panel shows no icons')
end

T['icons']['on, with nvim-web-devicons, whose get_icon is never called'] = function()
  devicons('return { get_icon = function() _G.called = true end }')
  eq({ page()[4], child.lua_get('_G.called') }, { 'OK nvim-web-devicons found: the file panel shows icons', vim.NIL })
end

T['icons']['on, with an nvim-web-devicons that has no get_icon'] = function()
  devicons('return {}')
  eq(page()[4], 'WARNING nvim-web-devicons not found: the file panel shows no icons')
end

-- A file that returns nothing gives true from require.
T['icons']['on, with an nvim-web-devicons that is no table'] = function()
  devicons('')
  eq(page()[4], 'WARNING nvim-web-devicons not found: the file panel shows no icons')
end

T['settings'] = MiniTest.new_set()

T['settings']['none set'] = function()
  eq(page()[5], 'OK settings: no warnings')
end

T['settings']['a setting there is not, and a key clash, each a row, and no message'] = function()
  child.lua([[
    vim.g.maplocalleader = ','
    require('agent-review').setup({ panel_icon = true, keys = { diff = { send = ',f' } } })
  ]])
  -- Outside a repository, the next row is the one line about it.
  child.fn.chdir(H.tmpdir())
  local before = #child.lua_get('_G.notes')
  local rows = page()
  eq({ rows[5], rows[6], vim.startswith(rows[7] or '', 'no repository to check: ') }, {
    'WARNING keys.diff.send and keys.diff.finish are both ,f; keys.diff.send keeps it',
    'WARNING there is no setting panel_icon',
    true,
  })
  eq(#child.lua_get('_G.notes'), before)
end

T['settings']['a key clash in each other window'] = MiniTest.new_set({
  parametrize = {
    { 'panel', 'send', 'WARNING keys.panel.send and keys.panel.close are both q; keys.panel.send keeps it' },
    { 'input', 'save', 'WARNING keys.input.save and keys.input.cancel are both q; keys.input.save keeps it' },
    { 'thread', 'reply', 'WARNING keys.thread.reply and keys.thread.close are both q; keys.thread.reply keeps it' },
  },
})
T['settings']['a key clash in each other window']['gives'] = function(where, action, expected)
  child.lua('require("agent-review").setup({ keys = { [...] = { [select(2, ...)] = "q" } } })', { where, action })
  eq(page()[5], expected)
end

T['settings']['a setting with a line break in its name shows it as ^J'] = function()
  child.lua('require("agent-review").setup({ ["a\\nb"] = 1 })')
  eq(page()[5], 'WARNING there is no setting a^Jb')
end

T['settings']['a second setup() clears what the first was warned of'] = function()
  child.lua('require("agent-review").setup({ panel_icon = true }) require("agent-review").setup({})')
  eq(page()[5], 'OK settings: no warnings')
end

-- plugin/agent_review.lua loads nothing until the command is used; setup()
-- keeps what it warned of without loading more.
T['guard: setup() with nothing to warn of loads no other module'] = function()
  child.lua('require("agent-review").setup({ panel_width = 30 })')
  eq(child.lua([[return vim.tbl_filter(function(name) return name:find('^agent_review%.') ~= nil end,
    vim.tbl_keys(package.loaded))]]), { 'agent_review.config' })
end

-- The page counts no clash as told: its window still tells it, once.
T['guard: a clash the page showed is still told when its window is made'] = function()
  child.lua([[
    vim.g.maplocalleader = ','
    require('agent-review').setup({ keys = { diff = { send = ',f' } } })
  ]])
  page()
  child.lua('_G.notes = {} require("agent_review.config").keys("diff") require("agent_review.config").keys("diff")')
  eq(child.lua_get('_G.notes'), { 'agent-review: keys.diff.send and keys.diff.finish are both ,f; keys.diff.send keeps it' })
end


T['the repository'] = MiniTest.new_set()

-- The rows of the part about the repository, after the five about Neovim.
local function repository_rows()
  return vim.list_slice(page(), 6)
end

-- A repository with a commit, the child's folder; and `n` reviews of it,
-- each started by a tool at `tool` when given. Returns the folder and the
-- newest review's id.
local function reviews(n, tool)
  local top = H.repo()
  H.write(top .. '/a.txt', 'one\n')
  H.commit_all(top)
  local session, id = require('agent_review.session'), nil
  for _ = 1, n do
    id = assert(session.create(top, {
      mode = 'worktree', base_commit = vim.trim(H.git(top, 'rev-parse', 'HEAD')), files = {},
      tool = tool and { version = tool, path = H.tool } or nil,
    }))
  end
  child.fn.chdir(top)
  return top, id
end

-- The name, size and time of every file under `dir`, of the folder itself,
-- and of .git/index.
local function snapshot(top)
  local list = {}
  for _, path in ipairs({ top .. '/.git/index', top .. '/.agent-review' }) do
    local st = vim.uv.fs_stat(path)
    table.insert(list, { path, st.size, st.mtime.sec, st.mtime.nsec })
  end
  for name, kind in vim.fs.dir(top .. '/.agent-review', { depth = 10 }) do
    local st = vim.uv.fs_stat(top .. '/.agent-review/' .. name)
    table.insert(list, { name, kind, st.size, st.mtime.sec, st.mtime.nsec })
  end
  table.sort(list, function(a, b) return a[1] < b[1] end)
  return list
end

T['the repository']['outside a git repository'] = function()
  child.fn.chdir(H.tmpdir())
  local rows = repository_rows()
  eq({ #rows, (rows[1] or ''):match('^no repository to check: .*not a git repository') ~= nil }, { 1, true })
end

T['the repository']['with no reviews, and .agent-review/ still not there after'] = function()
  local top = reviews(0)
  eq(repository_rows(), { 'no reviews yet' })
  eq(vim.uv.fs_stat(top .. '/.agent-review'), nil)
end

T['the repository']['one review, open, started by this version'] = function()
  local own = require('agent_review.version').version
  local _, id = reviews(1, own)
  eq(repository_rows(), { ('OK 1 review; the newest, %s, is open'):format(id),
    'OK the newest review was started by this version' })
end

T['the repository']['two reviews, the newest finished'] = function()
  local own = require('agent_review.version').version
  local top, id = reviews(2, own)
  assert(require('agent_review.events').append(top .. '/.agent-review/' .. id, { type = 'finish' }))
  eq(repository_rows()[1], ('OK 2 reviews; the newest, %s, is finished'):format(id))
end

T['the repository']['the newest started by another version'] = function()
  reviews(1, '0.1.0-dev.4')
  local own = child.lua('return require("agent_review.version").version')
  eq(repository_rows()[2], ("WARNING the newest review: the agent runs 0.1.0-dev.4, this Neovim %s: update the "
    .. "agent's plugin (README, Updating)"):format(own))
end

T['the repository']['the newest does not say which version started it'] = function()
  reviews(1)
  eq(repository_rows()[2], 'the newest review does not say which version started it')
end

T['the repository']['the newest cannot be read: a warning, and no OK row'] = function()
  local top, id = reviews(2, require('agent_review.version').version)
  H.write(top .. '/.agent-review/' .. id .. '/session.json', '{')
  local rows = repository_rows()
  eq({ #rows, (rows[1] or ''):match('^WARNING the newest review, ' .. vim.pesc(id) .. ', cannot be read: .*session%.json') ~= nil },
    { 1, true })
end

T['the repository']['git older than 2.17: one line, and no other row'] = function()
  reviews(1)
  fake_git('git version 2.16.6')
  eq(repository_rows(), { 'git is needed to check this repository' })
end

T['the repository']['.agent-review that is no folder: a warning'] = function()
  local top = reviews(0)
  H.write(top .. '/.agent-review', 'x')
  eq(repository_rows(), { ('WARNING %s/.agent-review is not a folder'):format(top) })
end

-- An error from reading the review's state, not from its session.json.
T['the repository']['the newest with a damaged event log cannot be read'] = function()
  local top, id = reviews(1, require('agent_review.version').version)
  H.write(top .. '/.agent-review/' .. id .. '/events.jsonl', 'x\n')
  local rows = repository_rows()
  eq({ #rows, (rows[1] or ''):match('^WARNING the newest review, ' .. vim.pesc(id) .. ', cannot be read: .*events%.jsonl') ~= nil },
    { 1, true })
end

T['the repository']['git not on PATH: one line, and no other row'] = function()
  reviews(1)
  child.lua('vim.env.PATH = ...', { H.tmpdir() })
  eq(repository_rows(), { 'git is needed to check this repository' })
end

T['the repository']['guard: the page writes nothing and shows no message'] = function()
  local top, id = reviews(2, require('agent_review.version').version)
  assert(require('agent_review.events').append(top .. '/.agent-review/' .. id, { type = 'finish' }))
  local before = snapshot(top)
  vim.uv.sleep(20)
  child.lua('_G.notes = {}')
  page()
  eq({ snapshot(top), child.lua_get('_G.notes') }, { before, {} })
end


T['the repository']['the newest does not open: the words of the refusal'] = function()
  local top, id = reviews(1, '0.1.0-dev.3')
  local start = ('WARNING the newest review, %s, does not open: '):format(id)
  eq(vim.startswith(repository_rows()[1], start .. "update the agent's plugin"), true)
  local path = top .. '/.agent-review/' .. id .. '/session.json'
  H.write(path, vim.json.encode(vim.tbl_extend('force', vim.json.decode(H.read(path)), { version = 99 })))
  eq(vim.startswith(repository_rows()[1], start .. 'update the plugin in Neovim'), true)
end

return T
