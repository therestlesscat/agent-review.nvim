-- The help page, doc/agent-review.txt: that :help reads it, and that it names
-- every command, key, setting, highlight group and command of the tool that
-- the code has. The names are read from the code, so one added later cannot
-- be left out of the page. And that its step 1 of a review names each
-- agent's way to ask for it, and its step 2 both ways to open it.
local H = dofile('tests/helpers.lua')
local eq = MiniTest.expect.equality

local child = MiniTest.new_child_neovim()

local T = MiniTest.new_set({ hooks = { post_once = function() child.stop() end } })

local PAGE = H.root .. '/doc/agent-review.txt'

-- The tag of each section of the page.
local SECTIONS = {
  'agent-review', 'agent-review-install', 'agent-review-usage', ':AgentReview', 'agent-review-keys',
  'agent-review-settings', 'agent-review-highlights', 'agent-review-tool', 'agent-review-files',
  'agent-review-limits',
}

-- A copy of doc/ in a folder of its own, with its tags made by :helptags in
-- the child, first on the runtime path of a child started without the
-- repository on it: a working folder loaded as a plugin may hold a doc/tags
-- of its own, which :help would read first. Returns the tags, as a set, or
-- the error of :helptags.
local function tagged()
  local copy = H.tmpdir()
  H.write(copy .. '/doc/agent-review.txt', H.read(PAGE))
  child.restart()
  child.o.runtimepath = copy .. ',' .. child.o.runtimepath
  local ok, err = pcall(child.cmd, 'helptags ' .. vim.fn.fnameescape(copy .. '/doc'))
  if not ok then return nil, err end
  local tags = {}
  for line in H.read(copy .. '/doc/tags'):gmatch('[^\n]+') do tags[line:match('^[^\t]+')] = true end
  return tags
end

-- A local table of the function `fn`, by its name.
local function upvalue(fn, name)
  for n = 1, math.huge do
    local found, value = debug.getupvalue(fn, n)
    if not found then error(('no upvalue %s'):format(name), 2) end
    if found == name then return value end
  end
end

T[':helptags makes the tags of the page, with no error'] = function()
  local tags, err = tagged()
  eq(err, nil)
  for _, tag in ipairs(SECTIONS) do eq({ tag, tags[tag] }, { tag, true }) end
end

T[':help agent-review opens the page'] = function()
  tagged()
  -- The copy, and no other.
  local pages = child.api.nvim_get_runtime_file('doc/agent-review.txt', true)
  eq({ #pages, pages[1]:find(H.root, 1, true) }, { 1, nil })
  child.cmd('help agent-review')
  eq({ child.fn.expand('%:t'), child.bo.filetype }, { 'agent-review.txt', 'help' })
end

T['every link on the page leads to a tag of the page or of Neovim'] = function()
  local tags = assert(tagged())
  -- The tags of every help file on the runtime path, Neovim's own among them.
  for _, file in ipairs(child.api.nvim_get_runtime_file('doc/tags', true)) do
    for line in H.read(file):gmatch('[^\n]+') do tags[line:match('^[^\t]+')] = true end
  end
  local dangling = {}
  for link in H.read(PAGE):gmatch('|([^|%s]+)|') do
    if not tags[link] then table.insert(dangling, link) end
  end
  eq(dangling, {})
end

T['no line is wider than 78 columns, and the page ends with its modeline'] = function()
  local lines = vim.split(H.read(PAGE), '\n', { plain = true })
  if lines[#lines] == '' then table.remove(lines) end
  for n, line in ipairs(lines) do
    eq({ n, vim.fn.strdisplaywidth(line) <= 78 }, { n, true })
  end
  eq(lines[#lines]:match('vim:.*ft=help') ~= nil, true)
end

-- Every name below must be on the page. A name the code has and the page
-- does not is shown with what it is, so a failure says what to add.
T['the page names every command, key, setting and highlight group, and the tool'] = function()
  local tags = assert(tagged())
  local page = H.read(PAGE)
  local missing = {}
  local function need(what, ok) if not ok then table.insert(missing, what) end end

  -- The subcommands, from what parse says to a word it does not know; it
  -- leaves out open!, which is open with a !.
  local _, usage = require('agent_review.command').parse({ 'nothing' })
  local subcommands = { 'open!' }
  for name in usage:gmatch(':AgentReview (%l+)') do table.insert(subcommands, name) end
  eq(#subcommands > 1, true)
  for _, name in ipairs(subcommands) do need('tag :AgentReview-' .. name, tags[':AgentReview-' .. name]) end

  -- The keys: a line with the action's name, as setup() takes it, and its
  -- default key, each a word of its own.
  local config = require('agent_review.config')
  local actions = upvalue(config.keys, 'ACTIONS')
  eq(#actions > 0, true)
  for _, action in ipairs(actions) do
    local name = ('keys.%s.%s'):format(action[1], action[2])
    -- A list of keys has its first on the action's line, and each other on
    -- a line of its own below it.
    local defaults = type(action[3]) == 'table' and action[3] or { action[3] }
    local page_lines = vim.split(page, '\n', { plain = true })
    local found = false
    for n, line in ipairs(page_lines) do
      local words = {}
      for word in line:gmatch('%S+') do words[word] = true end
      local all = (words[name] and words[defaults[1]]) or false
      for i = 2, #defaults do all = all and vim.trim(page_lines[n + i - 1] or '') == defaults[i] end
      found = found or all
    end
    need(('lines with %s and %s'):format(name, table.concat(defaults, ', ')), found)
  end

  -- The settings, and keys, which config.get does not read.
  local settings = { 'keys' }
  for name in pairs(upvalue(config.get, 'OTHERS')) do table.insert(settings, name) end
  eq(#settings > 1, true)
  for _, name in ipairs(settings) do need('tag agent-review.' .. name, tags['agent-review.' .. name]) end

  -- The highlight groups: every AgentReview and a capital letter in the
  -- plugin's code. One is a literal inside a function, which no table holds.
  local groups = {}
  for _, file in ipairs(vim.fn.globpath(H.root .. '/lua/agent_review', '**/*.lua', false, true)) do
    for name in H.read(file):gmatch('AgentReview%u%w*') do groups[name] = true end
  end
  eq(vim.tbl_count(groups) > 0, true)
  for name in pairs(groups) do need('tag hl-' .. name, tags['hl-' .. name]) end

  -- The tool: each command of its usage has its tag, and each of its options
  -- is in the command's part of the page, from its line to the next
  -- command's; an option alone on a usage line (--version) has its part and
  -- its tag.
  local parts, command = {}, nil
  for line in page:gmatch('[^\n]+') do
    local name = line:match('^agent%-review (%S+)')
    if name or line:find('^====') then command = name end
    if command then parts[command] = (parts[command] or '') .. line .. '\n' end
  end
  local options = {}
  for line in require('agent_review.cli').usage:gmatch('[^\n]+') do
    local first = line:match('agent%-review (%S+)')
    if first then
      command = first:match('^%l+$')
      -- --version is no command, but has a part and a tag of its own.
      if not command then
        need('the tool\'s ' .. first, parts[first] ~= nil)
        local tag = 'agent-review-tool-' .. first:gsub('^%-%-', '')
        need('tag ' .. tag, tags[tag])
      end
    end
    if command then
      options[command] = options[command] or {}
      for option in line:gmatch('%-%-[%w-]+') do options[command][option] = true end
    end
  end
  eq(vim.tbl_count(options) > 0, true)
  for name, taken in pairs(options) do
    need('tag agent-review-tool-' .. name, tags['agent-review-tool-' .. name])
    for option in pairs(taken) do
      need(('%s in the part on %s'):format(option, name), (parts[name] or ''):find(option, 1, true) ~= nil)
    end
  end

  table.sort(missing)
  eq(missing, {})
end

T['step 1 of a review, step by step, names the command of each agent'] = function()
  local text = H.read(PAGE)
  local from = assert(text:find('*agent-review-usage*', 1, true))
  local one = assert(text:find('\n1%. ', from))
  local step = text:sub(one, assert(text:find('\n2%. ', one))):gsub('%s+', ' ')
  for _, part in ipairs({
    '`/agent-review:review` in Claude Code or OpenCode',
    '`$agent-review:review` in Codex',
  }) do
    eq({ part, step:find(part, 1, true) ~= nil }, { part, true })
  end
end

T['step 2 of a review, step by step, gives :AgentReview open as the other way'] = function()
  local text = H.read(PAGE)
  local from = assert(text:find('*agent-review-usage*', 1, true))
  local two = assert(text:find('\n2%. ', from))
  local three = assert(text:find('\n3%. ', two))
  eq(text:sub(two, three):find('`:AgentReview open`', 1, true) ~= nil, true)
  -- And the whole command, for a Neovim open in another folder (#6).
  eq(text:sub(two, three):find('%f[:]:AgentReview open %d+%-%d+ /path/to/project') ~= nil, true)
  eq(text:sub(two, three):gsub('%s+', ' '):find('Press `:` before you paste it', 1, true) ~= nil, true)
  -- The line start prints it on, in the list of them and in the setting
  -- that leaves the opening to the user.
  eq(text:find('\n        COMMAND <command> ', 1, true) ~= nil, true)
  local at = assert(text:find('*agent-review.agent_terminal.open*', 1, true))
  local setting = text:sub(at, assert(text:find('\n====', at, true))):gsub('%s+', ' ')
  eq(setting:find('type the command of the `COMMAND` line', 1, true) ~= nil, true)
end

return T
