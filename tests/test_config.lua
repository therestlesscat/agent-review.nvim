-- The settings (lua/agent_review/config.lua).
local H = dofile('tests/helpers.lua')
local eq = MiniTest.expect.equality

local child = MiniTest.new_child_neovim()

local T = MiniTest.new_set({
  hooks = {
    pre_case = function()
      child.restart({ '--cmd', 'set runtimepath^=' .. vim.fn.fnameescape(H.root) })
      child.lua([[
        _G.notes = {}
        vim.notify = function(msg, level)
          assert(level == vim.log.levels.WARN)
          vim.list_extend(_G.notes, vim.split(msg, '\n'))
        end
        vim.g.maplocalleader = ','
      ]])
    end,
    post_once = child.stop,
  },
})

-- Calls setup with the Lua text `opts` and returns the lines of its warnings.
local function setup(opts)
  return child.lua('_G.notes = {} require("agent-review").setup(' .. opts .. ') return _G.notes')
end

-- The keys of the windows `where`: the action of each, as "lhs modes".
local function keys(where)
  local out = {}
  for _, key in ipairs(child.lua('return require("agent_review.config").keys(...)', { where })) do
    out[key.action] = out[key.action] or {}
    table.insert(out[key.action], key.lhs .. ' ' .. table.concat(key.modes))
  end
  return out
end

local function notes() return child.lua_get('_G.notes') end

local function get(name) return child.lua('return require("agent_review.config").get(...)', { name }) end

local DIFF = {
  change = { ',c nx' }, question = { ',q nx' }, thread = { ',t n' }, next_comment = { ',n n' },
  prev_comment = { ',p n' }, next_file = { ',] n', '<Tab> n' }, prev_file = { ',[ n', '<S-Tab> n' }, send = { ',s n' },
  finish = { ',f n', ',fd n' }, finish_commit = { ',fc n' }, finish_now = { ',ff n' }, wrap = { ',w n' },
  layout = { ',= n' }, toggle_panel = { ',e n' }, help = { '? nx' },
}
local INPUT = { save = { '<C-S> ni' }, toggle_kind = { '<Tab> n' }, cancel = { 'q n' } }

local function but(all, changes)
  local out = vim.tbl_extend('force', all, changes)
  for action, value in pairs(changes) do
    if value == vim.NIL then out[action] = nil end
  end
  return out
end

T['without setup the defaults apply'] = function()
  eq(keys('diff'), DIFF)
  eq(keys('panel'), {
    open = { '<CR> n' }, refresh = { 'R n' }, next_file = { '<Tab> n' }, prev_file = { '<S-Tab> n' }, send = { 'S n' },
    finish = { 'F n' }, layout = { '= n' }, toggle_panel = { ',e n' }, close = { 'q n' }, help = { '? n' },
  })
  eq(keys('input'), INPUT)
  eq(keys('thread'), { reply = { 'r n' }, edit = { 'e n' }, delete = { 'd n' }, close = { 'q n' } })
  eq({ get('panel_width'), notes() }, { 32, {} })
end

T['the keys come in the order of the list, with what they do'] = function()
  local list = child.lua('return require("agent_review.config").keys("thread")')
  eq(list[1], { action = 'reply', lhs = 'r', modes = { 'n' }, desc = 'Write a follow-up' })
  eq(vim.tbl_map(function(key) return key.action end, list), { 'reply', 'edit', 'delete', 'close' })
end

T['setting one key leaves the others'] = function()
  eq(setup('{ keys = { diff = { send = "<leader>rs" } } }'), {})
  eq(keys('diff'), but(DIFF, { send = { '\\rs n' } }))
  eq(keys('input'), INPUT)
end

-- Neovim 0.13 names them <Bslash> and <Bar>.
T['a backslash and a bar are named as they are typed'] = function()
  eq(setup([[{ keys = { panel = { close = { "|", "<Bslash>x", "<Bar>\\y", "<M-\\>" } } } }]]), {})
  eq(keys('panel').close, { '| n', '\\x n', '|\\y n', '<M-Bslash> n' })
end

T['a list gives two keys, and the same key twice is one'] = function()
  eq(setup('{ keys = { input = { save = { "ZZ", "<c-s>", "<C-s>" } } } }'), {})
  eq(keys('input'), but(INPUT, { save = { 'ZZ ni', '<C-S> ni' } }))
  eq(notes(), {})
end

T['false gives an action no key'] = function()
  eq(setup('{ keys = { diff = { send = false } } }'), {})
  eq(keys('diff'), but(DIFF, { send = vim.NIL }))
end

T['a value of another kind warns, and the default stays'] = MiniTest.new_set({
  parametrize = { { '5' }, { '""' }, { '{}' }, { 'true' }, { '{ "a", "" }' }, { '{ "a", 5 }' }, { '{ x = "a" }' },
    { '{ "a", x = "b" }' }, { '"a\\0b"' } },
})
T['a value of another kind warns, and the default stays']['in'] = function(value)
  eq(setup('{ keys = { diff = { send = ' .. value .. ', finish = "Z" } } }'),
    { 'agent-review: keys.diff.send must be a key, a list of keys or false' })
  eq(keys('diff'), but(DIFF, { finish = { 'Z n' } }))
end

T['a group that is not a table warns'] = function()
  eq(setup('{ keys = { diff = false, input = { cancel = "Q" } } }'),
    { 'agent-review: keys.diff must be a table' })
  eq({ keys('diff'), keys('input') }, { DIFF, but(INPUT, { cancel = { 'Q n' } }) })
  eq(setup('{ keys = "x" }'), { 'agent-review: keys must be a table' })
  eq(setup('5'), { 'agent-review: the settings must be a table' })
  eq(keys('diff'), DIFF)
end

T['unknown names warn, all in one message'] = function()
  child.lua('_G.calls = 0 local n = vim.notify vim.notify = function(...) _G.calls = _G.calls + 1 n(...) end')
  eq(setup([[{
    keys = { diff = { nxt_file = "x", send = "Z" }, pannel = {}, [1] = "x" },
    comment_display = "eol", panel_widht = 20, [1] = "x",
  }]]), {
    'agent-review: there is no setting 1',
    'agent-review: there is no setting comment_display',
    'agent-review: there is no setting keys.1',
    'agent-review: there is no setting keys.diff.nxt_file',
    'agent-review: there is no setting keys.pannel',
    'agent-review: there is no setting panel_widht',
  })
  eq(child.lua_get('_G.calls'), 1)
  eq(keys('diff'), but(DIFF, { send = { 'Z n' } }))
end

T['a name with a line break stays on its line'] = function()
  eq(setup('{ ["a\\nb"] = 1 }'), { 'agent-review: there is no setting a^Jb' })
end

T['of two actions on one key, the one that was set keeps it'] = function()
  -- send is before finish in the list, which is at its default and keeps
  -- its other key.
  eq(setup('{ keys = { diff = { send = "<localleader>f" } } }'), {})
  eq(keys('diff'), but(DIFF, { send = { ',f n' }, finish = { ',fd n' } }))
  eq(notes(), { 'agent-review: keys.diff.send and keys.diff.finish are both ,f; keys.diff.send keeps it' })
  -- And after it.
  setup('{ keys = { diff = { finish = "<localleader>s" } } }')
  eq(keys('diff'), but(DIFF, { finish = { ',s n' }, send = vim.NIL }))
  eq(notes(), { 'agent-review: keys.diff.send and keys.diff.finish are both ,s; keys.diff.finish keeps it' })
end

T['of two actions that were both set to one key, the later one keeps it'] = function()
  setup('{ keys = { diff = { finish = "Z", send = { "Z", "X" } } } }')
  eq(keys('diff'), but(DIFF, { finish = { 'Z n' }, send = { 'X n' } }))
  eq(notes(), { 'agent-review: keys.diff.send and keys.diff.finish are both Z; keys.diff.finish keeps it' })
end

T['a clash counts in the modes that both have'] = function()
  setup('{ keys = { input = { toggle_kind = "<C-s>" } } }')
  eq(keys('input'), but(INPUT, { toggle_kind = { '<C-S> n' }, save = { '<C-S> i' } }))
  eq(#notes(), 1)
end

T['guard: the same key in two kinds of windows is no clash, nor is the start of another'] = function()
  setup('{ keys = { diff = { send = "q", finish = "qq" }, panel = { close = "q" } } }')
  eq(keys('diff'), but(DIFF, { send = { 'q n' }, finish = { 'qq n' } }))
  eq({ keys('panel').close, notes() }, { { 'q n' }, {} })
end

T['the ways to write one key are one key'] = MiniTest.new_set({
  parametrize = { { '<C-s>' }, { '<c-s>' }, { '<C-S>' }, { '<LocalLeader>s', ',s' } },
})
T['the ways to write one key are one key']['as'] = function(lhs, shown)
  setup(('{ keys = { diff = { send = %q, finish = %q } } }'):format(lhs, shown or '<C-s>'))
  eq(keys('diff').send, nil)
  eq(#notes(), 1)
end

T['clashes are told in the order of their names'] = function()
  setup('{ keys = { diff = { finish = "Z", send = "Z", prev_file = "Y", next_file = "Y", thread = "X", change = "X" } } }')
  keys('diff')
  eq(notes(), {
    'agent-review: keys.diff.change and keys.diff.thread are both X; keys.diff.thread keeps it',
    'agent-review: keys.diff.next_file and keys.diff.prev_file are both Y; keys.diff.prev_file keeps it',
    'agent-review: keys.diff.send and keys.diff.finish are both Z; keys.diff.finish keeps it',
  })
end

T['a clash is warned about once, until the next setup'] = function()
  setup('{ keys = { diff = { finish = "Z", send = "Z" } } }')
  keys('diff')
  keys('diff')
  eq(#notes(), 1)
  setup('{ keys = { diff = { finish = "Z", send = "Z" } } }')
  keys('diff')
  eq(#notes(), 1)
end

T['the local leader is read when the keys are asked for'] = function()
  eq(setup('{ keys = { diff = { send = "<localleader>z" } } }'), {})
  child.g.maplocalleader = ' '
  eq(keys('diff').send, { '<Space>z n' })
  eq(keys('diff').change, { '<Space>c nx' })
  -- It may make a clash of its own.
  setup('{ keys = { diff = { send = "xc" } } }')
  child.g.maplocalleader = 'x'
  eq({ keys('diff').send, keys('diff').change, #notes() }, { { 'xc n' }, { 'xc x' }, 1 })
end

T['what keys gives can be mapped, and is the key that was set'] = function()
  for _, lhs in ipairs({ '<lt>x', '|', '<Space>\\', '<C-Space>', '<M-x>', 'é', '<F5>', '<S-Tab>', 'р',
    'À', '<M-р>', '—x' }) do
    setup(('{ keys = { panel = { close = %q } } }'):format(lhs))
    local got = child.lua([[
      local key = vim.tbl_filter(function(k) return k.action == 'close' end,
        require('agent_review.config').keys('panel'))[1]
      vim.keymap.set('n', ..., 'x')
      local want = vim.fn.maparg(..., 'n', false, true).lhsraw
      vim.keymap.del('n', ...)
      vim.keymap.set('n', key.lhs, 'x')
      local raw = vim.fn.maparg(key.lhs, 'n', false, true).lhsraw
      vim.keymap.del('n', key.lhs)
      return { raw, want }
    ]], { lhs })
    eq({ lhs, got[1] }, { lhs, got[2] })
  end
end

T['a second setup starts again from the defaults'] = function()
  setup('{ keys = { diff = { send = "Z" } }, panel_width = 50 }')
  eq(setup('{ keys = { diff = { finish = "X" } } }'), {})
  eq(keys('diff'), but(DIFF, { finish = { 'X n' } }))
  eq(get('panel_width'), 32)
  eq(setup(''), {})
  eq(keys('diff'), DIFF)
end

T['panel_width is a whole number of 10 or more'] = function()
  eq({ setup('{ panel_width = 10 }'), get('panel_width') }, { {}, 10 })
  for _, value in ipairs({ '9', '20.5', '"30"', 'false', '1/0', '0/0' }) do
    eq({ value, setup('{ panel_width = ' .. value .. ' }') },
      { value, { 'agent-review: panel_width must be a whole number of 10 or more' } })
    eq(get('panel_width'), 32)
  end
end

T['stack_sides_when_columns_below is a whole number of 0 or more'] = function()
  eq(setup('{ stack_sides_when_columns_below = 1 }'), {})
  eq({ setup('{}'), get('stack_sides_when_columns_below') }, { {}, 80 })
  for _, value in ipairs({ 0, 1, 120 }) do
    eq({ setup('{ stack_sides_when_columns_below = ' .. value .. ' }'), get('stack_sides_when_columns_below') }, { {}, value })
  end
  for _, value in ipairs({ '-1', '1.5', '"80"', 'false', '1/0', '0/0' }) do
    eq({ value, setup('{ stack_sides_when_columns_below = ' .. value .. ' }') },
      { value, { 'agent-review: stack_sides_when_columns_below must be a whole number of 0 or more' } })
    eq(get('stack_sides_when_columns_below'), 80)
  end
end

T["panel_side is 'left' or 'right'"] = function()
  eq({ setup('{}'), get('panel_side') }, { {}, 'left' })
  eq({ setup('{ panel_side = "right" }'), get('panel_side') }, { {}, 'right' })
  eq({ setup('{ panel_side = "left" }'), get('panel_side') }, { {}, 'left' })
  for _, value in ipairs({ '"Right"', '"top"', '1', 'true' }) do
    eq({ value, setup('{ panel_side = ' .. value .. ' }') },
      { value, { "agent-review: panel_side must be 'left' or 'right'" } })
    eq(get('panel_side'), 'left')
  end
end

T['float_max_height is a whole number of 3 or more'] = function()
  eq({ setup('{}'), get('float_max_height') }, { {}, 12 })
  eq({ setup('{ float_max_height = 3 }'), get('float_max_height') }, { {}, 3 })
  for _, value in ipairs({ '2', '4.5', '"8"', 'true', '1/0', '0/0' }) do
    eq({ value, setup('{ float_max_height = ' .. value .. ' }') },
      { value, { 'agent-review: float_max_height must be a whole number of 3 or more' } })
    eq(get('float_max_height'), 12)
  end
end

T['poll_interval_ms is a whole number of 100 or more'] = function()
  eq({ setup('{}'), get('poll_interval_ms') }, { {}, 1000 })
  eq({ setup('{ poll_interval_ms = 100 }'), get('poll_interval_ms') }, { {}, 100 })
  for _, value in ipairs({ '50', '1.5', '"x"', '1/0' }) do
    eq({ value, setup('{ poll_interval_ms = ' .. value .. ' }') },
      { value, { 'agent-review: poll_interval_ms must be a whole number of 100 or more' } })
    eq(get('poll_interval_ms'), 1000)
  end
end

T['wrap is true or false'] = function()
  eq({ setup('{}'), get('wrap') }, { {}, false })
  eq({ setup('{ wrap = true }'), get('wrap') }, { {}, true })
  eq({ setup('{ wrap = false }'), get('wrap') }, { {}, false })
  for _, value in ipairs({ '"yes"', '1', '{}' }) do
    eq({ value, setup('{ wrap = ' .. value .. ' }') }, { value, { 'agent-review: wrap must be true or false' } })
    eq(get('wrap'), false)
  end
end

T['ask_on_close is true or false'] = function()
  eq({ setup('{}'), get('ask_on_close') }, { {}, true })
  eq({ setup('{ ask_on_close = false }'), get('ask_on_close') }, { {}, false })
  eq({ setup('{ ask_on_close = true }'), get('ask_on_close') }, { {}, true })
  for _, value in ipairs({ '"no"', '0', '{}' }) do
    eq({ value, setup('{ ask_on_close = ' .. value .. ' }') },
      { value, { 'agent-review: ask_on_close must be true or false' } })
    eq(get('ask_on_close'), true)
  end
end

T['ask_on_discard is true or false'] = function()
  eq({ setup('{}'), get('ask_on_discard') }, { {}, true })
  eq({ setup('{ ask_on_discard = false }'), get('ask_on_discard') }, { {}, false })
  eq({ setup('{ ask_on_discard = true }'), get('ask_on_discard') }, { {}, true })
  for _, value in ipairs({ '"no"', '0', '{}' }) do
    eq({ value, setup('{ ask_on_discard = ' .. value .. ' }') },
      { value, { 'agent-review: ask_on_discard must be true or false' } })
    eq(get('ask_on_discard'), true)
  end
end

T['ask_on_send is true or false'] = function()
  eq({ setup('{}'), get('ask_on_send') }, { {}, true })
  eq({ setup('{ ask_on_send = false }'), get('ask_on_send') }, { {}, false })
  eq({ setup('{ ask_on_send = true }'), get('ask_on_send') }, { {}, true })
  for _, value in ipairs({ '"no"', '0', '{}' }) do
    eq({ value, setup('{ ask_on_send = ' .. value .. ' }') },
      { value, { 'agent-review: ask_on_send must be true or false' } })
    eq(get('ask_on_send'), true)
  end
end

T['final_comment is true or false'] = function()
  eq({ setup('{}'), get('final_comment') }, { {}, true })
  eq({ setup('{ final_comment = false }'), get('final_comment') }, { {}, false })
  eq({ setup('{ final_comment = true }'), get('final_comment') }, { {}, true })
  for _, value in ipairs({ '"no"', '0', '{}' }) do
    eq({ value, setup('{ final_comment = ' .. value .. ' }') },
      { value, { 'agent-review: final_comment must be true or false' } })
    eq(get('final_comment'), true)
  end
end

T['a key set for next or previous file takes the place of both defaults'] = function()
  eq(setup('{ keys = { diff = { next_file = "X" }, panel = { prev_file = { "Y", "Z" } } } }'), {})
  eq({ keys('diff').next_file, keys('diff').prev_file }, { { 'X n' }, { ',[ n', '<S-Tab> n' } })
  eq({ keys('panel').next_file, keys('panel').prev_file }, { { '<Tab> n' }, { 'Y n', 'Z n' } })
end

T['panel_icons is true or false'] = function()
  eq({ setup('{}'), get('panel_icons') }, { {}, true })
  eq({ setup('{ panel_icons = false }'), get('panel_icons') }, { {}, false })
  eq({ setup('{ panel_icons = true }'), get('panel_icons') }, { {}, true })
  for _, value in ipairs({ '"no"', '0', '{}' }) do
    eq({ value, setup('{ panel_icons = ' .. value .. ' }') },
      { value, { 'agent-review: panel_icons must be true or false' } })
    eq(get('panel_icons'), true)
  end
end

T['hide_files_panel.enabled is true or false, and when_sides_columns_below a whole number of 1 or more'] = function()
  eq(setup('{ hide_files_panel = { enabled = true, when_sides_columns_below = 1 } }'), {})
  eq({ get('hide_files_panel.enabled'), get('hide_files_panel.when_sides_columns_below') }, { true, 1 })
  eq({ setup('{ hide_files_panel = { enabled = false } }'), get('hide_files_panel.enabled') }, { {}, false })
  eq({ setup('{}'), get('hide_files_panel.enabled'), get('hide_files_panel.when_sides_columns_below') }, { {}, true, 40 })
  for _, value in ipairs({ '"no"', '1', '{}' }) do
    eq({ value, setup('{ hide_files_panel = { enabled = ' .. value .. ' } }'), get('hide_files_panel.enabled') },
      { value, { 'agent-review: hide_files_panel.enabled must be true or false' }, true })
  end
  for _, value in ipairs({ '0', '1.5', '"40"', 'true', '1/0' }) do
    eq({ value, setup('{ hide_files_panel = { when_sides_columns_below = ' .. value .. ' } }'), get('hide_files_panel.when_sides_columns_below') },
      { value, { 'agent-review: hide_files_panel.when_sides_columns_below must be a whole number of 1 or more' }, 40 })
  end
end

T['agent_terminal.open is true or false'] = function()
  eq({ setup('{}'), get('agent_terminal.open') }, { {}, true })
  eq({ setup('{ agent_terminal = { open = false } }'), get('agent_terminal.open') }, { {}, false })
  eq({ setup('{ agent_terminal = { open = true } }'), get('agent_terminal.open') }, { {}, true })
  for _, value in ipairs({ '"no"', '1', '{}' }) do
    eq({ value, setup('{ agent_terminal = { open = ' .. value .. ' } }') },
      { value, { 'agent-review: agent_terminal.open must be true or false' } })
    eq(get('agent_terminal.open'), true)
  end
end

T['a group that is not a table, a name not in it, or a full name given flat warns'] = function()
  -- In two calls: one table cannot hold agent_terminal twice.
  eq(setup('{ agent_terminal = "x", panel_width = 40 }'), { 'agent-review: agent_terminal must be a table' })
  eq({ get('agent_terminal.open'), get('panel_width') }, { true, 40 })
  -- One message, its lines sorted.
  child.lua('_G.calls = 0 local n = vim.notify vim.notify = function(...) _G.calls = _G.calls + 1 n(...) end')
  eq(setup('{ agent_terminal = { opne = false, [true] = 1 }, ["agent_terminal.open"] = false, panel_width = 40 }'), {
    'agent-review: there is no setting agent_terminal.open',
    'agent-review: there is no setting agent_terminal.opne',
    'agent-review: there is no setting agent_terminal.true',
  })
  eq(child.lua_get('_G.calls'), 1)
  eq({ get('agent_terminal.open'), get('panel_width') }, { true, 40 })
end

T['a table given to setup can change afterwards'] = function()
  child.lua([[
    local list = { 'Z' }
    require('agent-review').setup({ keys = { diff = { send = list } } })
    list[1] = 5
  ]])
  eq(keys('diff').send, { 'Z n' })
end

-- lazy.nvim, given `opts` and no `main`, calls setup() on the first module
-- under lua/ whose letters are the plugin's (#22), in an order that changes
-- from start to start. Each module that fits must give the same setup().
-- lua/agent-review.lua and the folder of the health page, lua/agent-review/,
-- are one module name.
T['every module lazy.nvim can guess gives the same setup()'] = function()
  local names, seen = {}, {}
  for entry in vim.fs.dir(H.root .. '/lua') do
    local name = entry:gsub('%.lua$', '')
    if name:lower():gsub('[^a-z]', '') == 'agentreview' and not seen[name] then
      seen[name] = true
      table.insert(names, name)
    end
  end
  table.sort(names)
  eq(names, { 'agent-review', 'agent_review' })
  for _, name in ipairs(names) do
    eq(child.lua([[
      local ok, mod = pcall(require, ...)
      if not ok then return mod end
      return mod.setup == require('agent_review.config').setup
    ]], { name }), true)
  end
  eq(child.lua("return require('agent_review') == require('agent-review')"), true)
end

return T
