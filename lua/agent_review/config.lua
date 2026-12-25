-- The settings: what setup() was given, and the defaults.
local M = {}

-- Every action that can have a key, with its default key or list of keys,
-- its modes and what it does, by the windows it works in. The order counts: of two actions set to
-- one key, the later one keeps it.
local ACTIONS = {
  { 'diff', 'change', '<localleader>c', { 'n', 'x' }, 'New change request' },
  { 'diff', 'question', '<localleader>q', { 'n', 'x' }, 'New question' },
  { 'diff', 'thread', '<localleader>t', { 'n' }, 'Open the thread under the cursor' },
  { 'diff', 'next_comment', '<localleader>n', { 'n' }, 'Next comment in this file' },
  { 'diff', 'prev_comment', '<localleader>p', { 'n' }, 'Previous comment in this file' },
  { 'diff', 'next_file', { '<localleader>]', '<Tab>' }, { 'n' }, 'Next file' },
  { 'diff', 'prev_file', { '<localleader>[', '<S-Tab>' }, { 'n' }, 'Previous file' },
  { 'diff', 'send', '<localleader>s', { 'n' }, 'Send all drafts' },
  { 'diff', 'finish', { '<localleader>f', '<localleader>fd' }, { 'n' }, 'Finish the review' },
  { 'diff', 'finish_commit', '<localleader>fc', { 'n' }, 'Finish at once, with the final comment "commit"' },
  { 'diff', 'finish_now', '<localleader>ff', { 'n' }, 'Finish at once, with no final comment' },
  { 'diff', 'wrap', '<localleader>w', { 'n' }, 'Turn line wrapping on or off in both sides' },
  { 'diff', 'layout', '<localleader>=', { 'n' }, 'Lay the windows out again' },
  { 'diff', 'toggle_panel', '<localleader>e', { 'n' }, 'Show or hide the file panel' },
  { 'diff', 'help', '?', { 'n', 'x' }, 'Show these keys' },
  { 'panel', 'open', '<CR>', { 'n' }, 'Open a file, or toggle a folder' },
  { 'panel', 'refresh', 'R', { 'n' }, 'Refresh the file list' },
  { 'panel', 'next_file', '<Tab>', { 'n' }, 'Next file' },
  { 'panel', 'prev_file', '<S-Tab>', { 'n' }, 'Previous file' },
  { 'panel', 'send', 'S', { 'n' }, 'Send all drafts' },
  { 'panel', 'finish', 'F', { 'n' }, 'Finish the review' },
  { 'panel', 'layout', '=', { 'n' }, 'Lay the windows out again' },
  { 'panel', 'toggle_panel', '<localleader>e', { 'n' }, 'Show or hide the file panel' },
  { 'panel', 'close', 'q', { 'n' }, 'Close the review tab' },
  { 'panel', 'help', '?', { 'n' }, 'Show these keys' },
  { 'input', 'save', '<C-s>', { 'n', 'i' }, 'Save the comment as a draft' },
  { 'input', 'toggle_kind', '<Tab>', { 'n' }, 'Switch between change request and question' },
  { 'input', 'cancel', 'q', { 'n' }, 'Cancel' },
  { 'thread', 'reply', 'r', { 'n' }, 'Write a follow-up' },
  { 'thread', 'edit', 'e', { 'n' }, 'Edit a draft' },
  { 'thread', 'delete', 'd', { 'n' }, 'Delete a draft' },
  { 'thread', 'close', 'q', { 'n' }, 'Close the window' },
}

-- Of the settings that are not keys: the default, whether a value will do, and
-- what it must be.
local OTHERS = {
  panel_width = {
    default = 32,
    ok = function(n) return type(n) == 'number' and n >= 10 and n < math.huge and n == math.floor(n) end,
    must = 'a whole number of 10 or more',
  },
  -- Which side of the review's tab the file panel is on.
  panel_side = {
    default = 'left',
    ok = function(v) return v == 'left' or v == 'right' end,
    must = "'left' or 'right'",
  },
  -- The sides stand one above the other when either would have fewer columns
  -- than this beside the other. 0 never stacks them.
  stack_sides_when_columns_below = {
    default = 80,
    ok = function(n) return type(n) == 'number' and n >= 0 and n < math.huge and n == math.floor(n) end,
    must = 'a whole number of 0 or more',
  },
  -- In the group hide_files_panel: whether the file panel is hidden while it
  -- would leave either side fewer columns than when_sides_columns_below.
  ['hide_files_panel.enabled'] = {
    default = true,
    ok = function(v) return type(v) == 'boolean' end,
    must = 'true or false',
  },
  ['hide_files_panel.when_sides_columns_below'] = {
    default = 40,
    ok = function(n) return type(n) == 'number' and n >= 1 and n < math.huge and n == math.floor(n) end,
    must = 'a whole number of 1 or more',
  },
  -- Whether the file panel shows icons, when nvim-web-devicons is installed.
  panel_icons = {
    default = true,
    ok = function(v) return type(v) == 'boolean' end,
    must = 'true or false',
  },
  float_max_height = {
    default = 12,
    ok = function(n) return type(n) == 'number' and n >= 3 and n < math.huge and n == math.floor(n) end,
    must = 'a whole number of 3 or more',
  },
  -- Whether a review starts with long lines wrapped in both sides.
  wrap = {
    default = false,
    ok = function(v) return type(v) == 'boolean' end,
    must = 'true or false',
  },
  -- How often a review looks for new replies, and for files whose reload an
  -- error cut short, in milliseconds.
  poll_interval_ms = {
    default = 1000,
    ok = function(n) return type(n) == 'number' and n >= 100 and n < math.huge and n == math.floor(n) end,
    must = 'a whole number of 100 or more',
  },
  -- Whether closing a review's tab, or quitting Neovim, asks whether to
  -- finish a review that is not finished. false leaves it open unasked.
  ask_on_close = {
    default = true,
    ok = function(v) return type(v) == 'boolean' end,
    must = 'true or false',
  },
  -- Whether cancelling a comment with text typed, or deleting a draft, asks
  -- first. false does it at once, and puts the text in the unnamed register.
  ask_on_discard = {
    default = true,
    ok = function(v) return type(v) == 'boolean' end,
    must = 'true or false',
  },
  -- Whether Send asks before it saves the files that hold drafts and have
  -- unsaved changes. false saves them unasked.
  ask_on_send = {
    default = true,
    ok = function(v) return type(v) == 'boolean' end,
    must = 'true or false',
  },
  -- Whether Finish opens the final comment window. false finishes at once,
  -- with no final comment, once the drafts question is answered.
  final_comment = {
    default = true,
    ok = function(v) return type(v) == 'boolean' end,
    must = 'true or false',
  },
  -- In the group agent_terminal, for an agent that runs in a terminal inside
  -- this Neovim: whether agent-review start opens the review here by itself.
  -- false leaves it to the OPEN and COMMAND lines that start prints.
  ['agent_terminal.open'] = {
    default = true,
    ok = function(v) return type(v) == 'boolean' end,
    must = 'true or false',
  },
}

-- The groups of settings, such as agent_terminal: a name before a dot in
-- OTHERS. setup() takes the settings of one as a table of their own.
local GROUPS = {}
for name in pairs(OTHERS) do
  local group = name:match('^(.-)%.')
  if group then GROUPS[group] = true end
end

-- What was set: the keys of an action by its name, such as diff.send, and the
-- values of the other settings. `warned` holds the clashes already told of;
-- `told` what the last setup() warned of, for the health page.
local keys, values, warned, told = {}, {}, {}, {}

local function warn(messages)
  if #messages == 0 then return end
  for n, message in ipairs(messages) do
    messages[n] = 'agent-review: ' .. require('agent_review.ui.sides').printable(message)
  end
  vim.notify(table.concat(messages, '\n'), vim.log.levels.WARN)
end

-- `key` as Neovim writes it, so that two ways to write one come out equal.
-- nvim_replace_termcodes writes a byte 0x80, as some letters have, as three,
-- and keytrans does not know them inside a letter.
local function normalised(key)
  local raw = vim.api.nvim_replace_termcodes(key, true, true, true):gsub('\128\254X', '\128')
  -- Neovim 0.13 writes \ and | as <Bslash> and <Bar>: they are written as
  -- before, as they show in the help window and every list of keys.
  return (vim.fn.keytrans(raw):gsub('<Bslash>', '\\'):gsub('<Bar>', '|'))
end

-- The keys in `value`, the setting of an action: a list, which is empty for
-- false; nil when it is none of what it may be.
local function key_list(value)
  if value == false then return {} end
  if type(value) == 'string' then value = { value } end
  if type(value) ~= 'table' or #value == 0 or not vim.islist(value) then return nil end
  for _, key in ipairs(value) do
    -- A NUL byte makes nvim_replace_termcodes run for ever.
    if type(key) ~= 'string' or key == '' or key:find('%z') then return nil end
  end
  return vim.deepcopy(value)
end

-- Reads `given`, the table of keys in the settings, and adds what is wrong
-- with it to `messages`.
local function read_keys(given, messages)
  if type(given) ~= 'table' then
    table.insert(messages, 'keys must be a table')
    return
  end
  local known = {}
  for _, action in ipairs(ACTIONS) do
    local where, name = action[1], action[2]
    known[where] = known[where] or {}
    known[where][name] = true
    local group = given[where]
    local value = type(group) == 'table' and group[name]
    if type(group) == 'table' and value ~= nil then
      keys[where .. '.' .. name] = key_list(value)
      if not key_list(value) then
        table.insert(messages, ('keys.%s.%s must be a key, a list of keys or false'):format(where, name))
      end
    end
  end
  for where, group in pairs(given) do
    if not known[where] then
      table.insert(messages, 'there is no setting keys.' .. tostring(where))
    elseif type(group) ~= 'table' then
      table.insert(messages, ('keys.%s must be a table'):format(where))
    else
      for name in pairs(group) do
        if not known[where][name] then
          table.insert(messages, ('there is no setting keys.%s.%s'):format(where, tostring(name)))
        end
      end
    end
  end
end

-- Takes the settings in `opts`, and the defaults for all others. A setting
-- that cannot be used keeps its default, and is warned about.
function M.setup(opts)
  keys, values, warned, told = {}, {}, {}, {}
  local messages = {}
  if opts ~= nil and type(opts) ~= 'table' then
    table.insert(messages, 'the settings must be a table')
    opts = nil
  end
  -- Takes `value` for the setting `name`, its full name, or says what is
  -- wrong with it.
  local function take(name, value)
    local other = type(name) == 'string' and OTHERS[name]
    if not other then
      table.insert(messages, 'there is no setting ' .. tostring(name))
    elseif other.ok(value) then
      values[name] = value
    else
      table.insert(messages, ('%s must be %s'):format(name, other.must))
    end
  end
  for name, value in pairs(opts or {}) do
    if name == 'keys' then
      read_keys(value, messages)
    elseif GROUPS[name] then
      if type(value) ~= 'table' then
        table.insert(messages, name .. ' must be a table')
      else
        for inner, v in pairs(value) do take(name .. '.' .. tostring(inner), v) end
      end
    elseif type(name) == 'string' and name:find('.', 1, true) then
      -- A setting of a group is given in its group's table only.
      table.insert(messages, 'there is no setting ' .. name)
    else
      take(name, value)
    end
  end
  table.sort(messages)
  -- Before warn, which writes its prefix into the list.
  told = vim.list_extend({}, messages)
  warn(messages)
end

-- The value of the setting `name`, which is not a key.
function M.get(name)
  if values[name] ~= nil then return values[name] end
  return OTHERS[name].default
end

-- The keys of the windows `where` ('diff', 'panel', 'input' or 'thread'), in
-- the order of the list: the `action`, the key as `lhs`, its `modes` and
-- `desc`, what it does. An action has as many of them as it has keys. The
-- local leader is read now, so a key may differ from call to call. Two keys
-- that clash are warned of once; with `quiet`, they are returned as well,
-- sorted, and neither warned of nor counted as told.
function M.keys(where, quiet)
  -- The row that takes a key in a mode so far, by that mode and key.
  local taken, rows, messages = {}, {}, {}
  for _, action in ipairs(ACTIONS) do
    local _, name, default, modes, desc = unpack(action)
    local set = action[1] == where and keys[where .. '.' .. name]
    local mine = {}
    -- A default is a key or a list of keys.
    local defaults = type(default) == 'table' and default or { default }
    for _, key in ipairs(action[1] == where and (set or defaults) or {}) do
      local lhs = normalised(key)
      local row = { action = name, lhs = lhs, modes = {}, desc = desc }
      for _, mode in ipairs(mine[lhs] and {} or modes) do
        local other = taken[mode .. lhs]
        -- No two defaults are equal, so one of the two was set.
        local keeps = not other or set ~= nil
        if other then
          local full, other_full = ('keys.%s.%s'):format(where, name), ('keys.%s.%s'):format(where, other.action)
          messages[('%s and %s are both %s; %s keeps it'):format(other_full, full, lhs, keeps and full or other_full)] = true
        end
        if keeps then
          if other then
            other.modes = vim.tbl_filter(function(m) return m ~= mode end, other.modes)
          end
          taken[mode .. lhs] = row
          table.insert(row.modes, mode)
        end
      end
      mine[lhs] = true
      table.insert(rows, row)
    end
  end
  local kept = vim.tbl_filter(function(row) return #row.modes > 0 end, rows)
  if quiet then
    local clashes = vim.tbl_keys(messages)
    table.sort(clashes)
    return kept, clashes
  end
  local new = vim.tbl_filter(function(message) return not warned[message] end, vim.tbl_keys(messages))
  for _, message in ipairs(new) do warned[message] = true end
  table.sort(new)
  warn(new)
  return kept
end

-- What the health page tells of the settings: what the last setup() warned
-- of, and the keys that clash in any window, whether or not that window was
-- made yet. Sorted, each once, without the agent-review: prefix. Warns of
-- nothing.
function M.problems()
  local printable = require('agent_review.ui.sides').printable
  local list, seen = {}, {}
  local function add(message)
    if not seen[message] then
      seen[message] = true
      table.insert(list, message)
    end
  end
  for _, message in ipairs(told) do add(printable(message)) end
  for _, where in ipairs({ 'diff', 'panel', 'input', 'thread' }) do
    local _, clashes = M.keys(where, true)
    for _, message in ipairs(clashes) do add(printable(message)) end
  end
  table.sort(list)
  return list
end

return M
