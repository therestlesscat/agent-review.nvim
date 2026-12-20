-- The README's configuration and the changelog: that the README shows every
-- setting at its default, every key with its default and what it does, and
-- every highlight group with its link, as the code has them; that step 1 of
-- a review, step by step, names each agent's way to ask for it, and step 2
-- both ways to open it; and that the changelog's newest line is the version.
-- All are read from the code, so one added later cannot be left out.
local H = dofile('tests/helpers.lua')
local eq = MiniTest.expect.equality

local T = MiniTest.new_set()

local README = H.root .. '/README.md'
local CHANGELOG = H.root .. '/CHANGELOG.md'

-- A local table of the function `fn`, by its name.
local function upvalue(fn, name)
  for n = 1, math.huge do
    local found, value = debug.getupvalue(fn, n)
    if not found then error(('no upvalue %s'):format(name), 2) end
    if found == name then return value end
  end
end

local function lines(path) return vim.split(H.read(path), '\n', { plain = true }) end

-- The text of the ```lua block that follows the paragraph starting with
-- `marker` in the README, blank lines between them allowed. Fails when no
-- line or two lines start with the marker, or no ```lua block follows it.
local function block(marker)
  local all, at = lines(README), {}
  for n, line in ipairs(all) do
    if vim.startswith(line, marker) then table.insert(at, n) end
  end
  if #at ~= 1 then error(('the README has %d lines starting %q, not one'):format(#at, marker), 2) end
  local n = at[1] + 1
  while all[n] and all[n] ~= '' do n = n + 1 end
  while all[n] == '' do n = n + 1 end
  if all[n] ~= '```lua' then error(('no ```lua block after %q'):format(marker), 2) end
  local out = {}
  for m = n + 1, #all do
    if all[m] == '```' then return table.concat(out, '\n') end
    table.insert(out, all[m])
  end
  error(('the block after %q does not end'):format(marker), 2)
end

-- Runs `text` as Lua with nothing in reach but `env`, and returns what it
-- returns.
local function run(text, env)
  local chunk = assert(loadstring(text))
  setfenv(chunk, env)
  return chunk()
end

-- The cells of each row of the README's tables, without their spaces.
local function rows()
  local out = {}
  for _, line in ipairs(lines(README)) do
    if line:find('^|') then
      local cells = {}
      for cell in line:gmatch('|([^|]*)') do table.insert(cells, vim.trim(cell)) end
      table.insert(out, cells)
    end
  end
  return out
end

T['the README\'s whole configuration holds every setting and key at its default, and nothing else'] = function()
  local got
  run(block('**The whole configuration.**'), {
    require = function(name)
      eq(name, 'agent-review')
      return { setup = function(opts) got = opts end }
    end,
  })
  local config = require('agent_review.config')
  local want = { keys = {} }
  -- A setting of a group, such as agent_terminal.open, is in its group's table.
  for name, other in pairs(upvalue(config.get, 'OTHERS')) do
    local group, inner = name:match('^(.-)%.(.*)$')
    if group then
      want[group] = want[group] or {}
      want[group][inner] = other.default
    else
      want[name] = other.default
    end
  end
  eq(vim.tbl_count(want) > 1, true)
  for _, action in ipairs(upvalue(config.keys, 'ACTIONS')) do
    want.keys[action[1]] = want.keys[action[1]] or {}
    want.keys[action[1]][action[2]] = action[3]
  end
  eq(got, want)
end

T['each key of the README\'s whole configuration says what it does'] = function()
  -- The comment on a key's line, or the comment lines right above it, by the
  -- window the key is in.
  local said, where, above = {}, nil, {}
  for line in (block('**The whole configuration.**') .. '\n'):gmatch('([^\n]*)\n') do
    local comment = line:match('^%s*%-%-%s?(.*)$')
    if comment then
      table.insert(above, comment)
    else
      local group = line:match('^    (%l+) = {$')
      if group then where = group end
      -- A key, or a list of keys.
      local name, after = line:match("^      ([%w_]+) = '[^']*',(.*)$")
      if not name then name, after = line:match("^      ([%w_]+) = { [^}]* },(.*)$") end
      if name and where then
        local own = after:match('^%s*%-%-%s?(.*)$')
        said[('keys.%s.%s'):format(where, name)] = own or table.concat(above, ' ')
      end
      above = {}
    end
  end
  local missing = {}
  for _, action in ipairs(upvalue(require('agent_review.config').keys, 'ACTIONS')) do
    local name = ('keys.%s.%s'):format(action[1], action[2])
    if not vim.startswith(said[name] or '', action[5]) then
      table.insert(missing, ('%s: %s, not %s'):format(name, action[5], tostring(said[name])))
    end
  end
  table.sort(missing)
  eq(missing, {})
end

T['the README has a row for every key, in order, with its default and what it does, and for no other'] = function()
  local actions = upvalue(require('agent_review.config').keys, 'ACTIONS')
  eq(#actions > 0, true)
  local table_rows, missing, known, order = {}, {}, {}, {}
  for _, cells in ipairs(rows()) do
    local name = (cells[1] or ''):match('^`(keys%.[^`]+)`$')
    if name then
      table_rows[name] = cells
      table.insert(order, name)
    end
  end
  for _, action in ipairs(actions) do
    local name, desc = ('keys.%s.%s'):format(action[1], action[2]), action[5]
    -- A list of keys is each in its own code span: `a`, `b`.
    local default = table.concat(type(action[3]) == 'table' and action[3] or { action[3] }, '`, `')
    known[name] = true
    local cells = table_rows[name]
    if not (cells and cells[2] == '`' .. default .. '`' and vim.startswith(cells[3] or '', desc)) then
      table.insert(missing, ('%s | `%s` | %s'):format(name, default, desc))
    end
  end
  for name in pairs(table_rows) do
    if not known[name] then table.insert(missing, 'no such key: ' .. name) end
  end
  table.sort(missing)
  eq(missing, {})
  -- In the order of ACTIONS: the README says that of two actions set to one
  -- key, the one lower in the table keeps it.
  eq(order, vim.tbl_map(function(action) return ('keys.%s.%s'):format(action[1], action[2]) end, actions))
end

T['the README names every highlight group with the group it links to'] = function()
  -- Every AgentReview and a capital letter in the plugin's code, as the help
  -- page's test finds them.
  local groups = {}
  for _, file in ipairs(vim.fn.globpath(H.root .. '/lua/agent_review', '**/*.lua', false, true)) do
    for name in H.read(file):gmatch('AgentReview%u%w*') do groups[name] = true end
  end
  eq(vim.tbl_count(groups) > 0, true)
  local links = vim.deepcopy(upvalue(require('agent_review.ui.marks').colours, 'DEFAULTS'))
  -- And those ui/layout.lua sets.
  for name, link in H.read(H.root .. '/lua/agent_review/ui/layout.lua')
    :gmatch("nvim_set_hl%(0, '(AgentReview%w+)', { link = '(%w+)'") do
    links[name] = link
  end
  local shown = {}
  for _, cells in ipairs(rows()) do
    local group, link = (cells[1] or ''):match('^`(AgentReview%w+)`$'), (cells[2] or ''):match('^`(%w+)`$')
    if group then shown[group] = link end
  end
  local missing = {}
  for name in pairs(groups) do
    if not links[name] or shown[name] ~= links[name] then
      table.insert(missing, ('%s links to %s; the README says %s'):format(name, tostring(links[name]),
        tostring(shown[name])))
    end
  end
  table.sort(missing)
  eq(missing, {})
end

T['the changelog\'s newest line is the version'] = function()
  local first
  for _, line in ipairs(lines(CHANGELOG)) do
    first = line:match('^%- %*%*([^*]+)%*%*')
    if first then break end
  end
  eq(first, require('agent_review.version').version)
end

T['step 1 of a review, step by step, names the command of each agent'] = function()
  local text = H.read(README)
  local from = assert(text:find('### A review, step by step', 1, true))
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
  local text = H.read(README)
  local from = assert(text:find('### A review, step by step', 1, true))
  local two = assert(text:find('\n2%. ', from))
  local three = assert(text:find('\n3%. ', two))
  eq(text:sub(two, three):find('`:AgentReview open`', 1, true) ~= nil, true)
  -- And the whole command, for a Neovim open in another folder (#6).
  eq(text:sub(two, three):find('%f[:]:AgentReview open %d+%-%d+ /path/to/project') ~= nil, true)
  eq(text:sub(two, three):gsub('%s+', ' '):find('Press `:` before you paste it', 1, true) ~= nil, true)
end

return T
