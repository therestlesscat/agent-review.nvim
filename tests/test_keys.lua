-- The keys of the review's windows (lua/agent_review/ui/keys.lua), and help.
local H = dofile('tests/helpers.lua')
local eq = MiniTest.expect.equality

local child = MiniTest.new_child_neovim()

local top

local T = MiniTest.new_set({
  hooks = {
    pre_case = function()
      child.restart({ '--cmd', 'set runtimepath^=' .. vim.fn.fnameescape(H.root) })
      -- Closing an open review asks whether to finish it.
      H.leave_open(child)
      child.lua([[
        _G.notes = {}
        vim.notify = function(msg) table.insert(_G.notes, msg) end
        vim.g.maplocalleader = ','
        function _G.wins()
          local w = vim.api.nvim_tabpage_list_wins(0)
          return { panel = w[1], old = w[2], new = w[3] }
        end
        -- The keys mapped in a buffer, as "mode lhs".
        function _G.mapped(buf)
          local out = {}
          for _, mode in ipairs({ 'n', 'x', 's', 'o', 'i' }) do
            for _, map in ipairs(vim.api.nvim_buf_get_keymap(buf, mode)) do
              table.insert(out, mode .. ' ' .. map.lhs)
            end
          end
          table.sort(out)
          return out
        end
      ]])
    end,
    post_once = child.stop,
  },
})

-- A repository with three changed text files and a binary one, and a session.
local function prepare()
  top = H.repo()
  for _, name in ipairs({ 'a', 'b', 'c' }) do H.write(top .. '/' .. name .. '.txt', 'old\n') end
  H.write(top .. '/b.png', 'x\0')
  H.commit_all(top)
  for _, name in ipairs({ 'a', 'b', 'c' }) do H.write(top .. '/' .. name .. '.txt', 'new\n') end
  H.write(top .. '/b.png', 'y\0')
  local base = require('agent_review.git').base_commit(top, 'worktree')
  assert(require('agent_review.session').create(top, { mode = 'worktree', base_commit = base, files = {} }))
  child.fn.chdir(top)
end

local function open() child.cmd('AgentReview open') end
local function go(name) child.lua('vim.api.nvim_set_current_win(wins()[...])', { name }) end
local function mapped(name)
  return child.lua([[
    local name = ...
    return mapped(name and vim.api.nvim_win_get_buf(wins()[name]) or 0)
  ]], { name })
end
local function setup(opts) child.lua('require("agent-review").setup(' .. opts .. ')') end
local function notes() return child.lua('local n = _G.notes _G.notes = {} return n') end
local function buf_of(path) return child.fn.bufnr(top .. '/' .. path) end
local function mapped_in(path) return child.lua('return mapped(...)', { buf_of(path) }) end
local function name_in(name)
  return child.lua('return vim.fs.basename(vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(wins()[...])))', { name })
end

local DIFF = {
  'n ,=', 'n ,[', 'n ,]', 'n ,c', 'n ,e', 'n ,f', 'n ,fc', 'n ,fd', 'n ,ff', 'n ,n', 'n ,p', 'n ,q', 'n ,s', 'n ,t', 'n ,w', 'n <S-Tab>', 'n <Tab>', 'n ?', 'x ,c', 'x ,q', 'x ?',
}

T['the keys are in the diff window the cursor is in, and nowhere else'] = function()
  open()
  eq({ mapped('new'), mapped('old') }, { DIFF, {} })
  go('old')
  eq({ mapped('new'), mapped('old') }, { {}, DIFF })
  go('panel')
  eq({ mapped('new'), mapped('old') }, { {}, {} })
  go('new')
  eq(mapped('new'), DIFF)
end

T['another tab on the same file has no keys'] = function()
  child.cmd('edit a.txt')
  open()
  eq(mapped('new'), DIFF)
  child.cmd('tabprevious')
  eq({ child.fn.bufname(), mapped() }, { 'a.txt', {} })
  child.cmd('tabnext')
  eq(mapped(), DIFF)
end

T['another window on the same file in the same tab has no keys'] = function()
  open()
  child.cmd('split')
  eq(mapped(), {})
  go('old')
  child.cmd('split')
  eq(mapped(), {})
end

T['a window that is entered next sees no keys on the file any more'] = function()
  child.lua([[vim.api.nvim_create_autocmd('WinEnter', { callback = function()
    if vim.fn.bufnr('a.txt') > 0 then _G.seen = mapped(vim.fn.bufnr('a.txt')) end
  end })]])
  open()
  eq(mapped('new'), DIFF)
  go('panel')
  eq(child.lua_get('_G.seen'), {})
end

T['closing takes the keys off'] = MiniTest.new_set({
  parametrize = { { 'AgentReview close' }, { 'quit' }, { 'tabclose' }, { 'tabonly | AgentReview close' } },
})
T['closing takes the keys off']['with'] = function(command)
  open()
  child.cmd(command)
  eq({ mapped_in('a.txt'), notes(), child.v.errmsg }, { {}, {}, '' })
end

T['another file in the window has no keys, and the file of the review gets them back'] = function()
  open()
  child.cmd('edit other.txt')
  eq({ mapped(), mapped_in('a.txt') }, { {}, {} })
  child.cmd('buffer ' .. top .. '/a.txt')
  eq(mapped(), DIFF)
  go('old')
  child.cmd('edit other.txt')
  eq(mapped(), {})
end

T['the next file gets the keys, and the last one loses them'] = function()
  open()
  child.type_keys(',]')
  eq({ name_in('new'), mapped('new'), mapped_in('a.txt') }, { 'b.txt', DIFF, {} })
end

T['a refresh from the panel that brings up another file maps nothing'] = function()
  open()
  go('panel')
  H.write(top .. '/a.txt', 'old\n')
  child.type_keys('R')
  eq({ name_in('new'), mapped('new'), mapped_in('a.txt') }, { 'b.txt', {}, {} })
  go('new')
  eq(mapped('new'), DIFF)
end

T['next and previous file go past what is not shown, and round at either end, with no message'] = function()
  H.write(top .. '/d.png', 'y\0')
  open()
  child.type_keys(',]')
  eq(name_in('new'), 'b.txt')
  child.type_keys(',]')
  eq({ name_in('new'), notes() }, { 'c.txt', {} })
  child.type_keys(',]')
  eq({ name_in('new'), notes() }, { 'a.txt', {} })
  child.type_keys(',[')
  eq({ name_in('new'), notes() }, { 'c.txt', {} })
  child.type_keys(',[', ',[')
  eq({ name_in('new'), notes() }, { 'a.txt', {} })
end

T['with one file, next and previous file say nothing, and the cursor stays'] = function()
  for _, name in ipairs({ 'a', 'c' }) do H.write(top .. '/' .. name .. '.txt', 'old\n') end
  H.write(top .. '/b.txt', 'new\ntwo\nthree\n')
  open()
  child.fn.cursor(3, 2)
  child.type_keys(',]')
  child.type_keys('4,[')
  eq({ name_in('new'), notes(), child.fn.getpos('.') }, { 'b.txt', {}, { 0, 3, 2, 0 } })
end

T['next file stays on the side the cursor is in'] = function()
  open()
  go('old')
  child.type_keys(',]')
  eq({ name_in('new'), child.lua('return vim.api.nvim_get_current_win() == wins().old'), mapped('old') },
    { 'b.txt', true, DIFF })
end

T['next file where there is none to show'] = function()
  for _, name in ipairs({ 'a', 'b', 'c' }) do H.write(top .. '/' .. name .. '.txt', 'old\n') end
  open()
  eq(child.api.nvim_buf_get_lines(0, 0, -1, false), { '' })
  child.type_keys(',]')
  child.type_keys(',[')
  eq({ notes(), child.v.errmsg }, { {}, '' })
  H.write(top .. '/c.txt', 'new\n')
  child.cmd('AgentReview refresh')
  eq(name_in('new'), 'c.txt')
end

T['next or previous file when none was shown yet'] = MiniTest.new_set({
  parametrize = { { ',]', 'a.txt' }, { ',[', 'c.txt' } },
})

T['next or previous file when none was shown yet']['goes to the first, or to the last'] = function(key, name)
  child.lua([[
    local sides = require('agent_review.ui.sides')
    local new = sides.new
    sides.new = function() sides.new = new return nil, 'not now' end
  ]])
  open()
  eq(notes(), { 'agent-review: not now' })
  child.type_keys(key)
  eq({ notes(), name_in('new'), child.v.errmsg }, { {}, name, '' })
end

T['an error of next file is told, also when it goes round'] = function()
  open()
  child.lua('require("agent_review.ui.layout").show = function() return nil, "no" end')
  child.type_keys(',]')
  eq(notes(), { 'agent-review: no' })
  child.type_keys(',[')
  eq(notes(), { 'agent-review: no' })
end

T['a setup while a key is mapped leaves neither key behind'] = function()
  open()
  setup('{ keys = { diff = { next_file = "Z", prev_file = false } } }')
  child.cmd('edit')
  eq(mapped('new'), DIFF)
  go('old')
  eq({ mapped('new'), mapped('old') }, { {}, { 'n ,=', 'n ,c', 'n ,e', 'n ,f', 'n ,fc', 'n ,fd', 'n ,ff', 'n ,n', 'n ,p', 'n ,q', 'n ,s', 'n ,t', 'n ,w', 'n ?', 'n Z', 'x ,c', 'x ,q', 'x ?' } })
  go('panel')
  eq({ mapped('new'), mapped('old') }, { {}, {} })
end

T['a change of the local leader while a key is mapped leaves neither key behind'] = function()
  open()
  child.g.maplocalleader = ';'
  go('old')
  eq({ mapped('new'), mapped('old') },
    { {}, { 'n ;=', 'n ;[', 'n ;]', 'n ;c', 'n ;e', 'n ;f', 'n ;fc', 'n ;fd', 'n ;ff', 'n ;n', 'n ;p', 'n ;q', 'n ;s', 'n ;t', 'n ;w', 'n <S-Tab>', 'n <Tab>', 'n ?', 'x ;c', 'x ;q', 'x ?' } })
end

T['a list of keys maps each, and a key that cannot be mapped is told of once'] = function()
  setup('{ keys = { diff = { next_file = { "Z", ("x"):rep(80), "Y" } } } }')
  open()
  eq(mapped('new'), { 'n ,=', 'n ,[', 'n ,c', 'n ,e', 'n ,f', 'n ,fc', 'n ,fd', 'n ,ff', 'n ,n', 'n ,p', 'n ,q', 'n ,s', 'n ,t', 'n ,w', 'n <S-Tab>', 'n ?', 'n Y', 'n Z', 'x ,c', 'x ,q', 'x ?' })
  local said = notes()
  eq({ #said, vim.startswith(said[1], 'agent-review: keys.diff.next_file: ') }, { 1, true })
  go('old')
  go('new')
  eq(notes(), {})
end

T['a mapping of the user comes back'] = function()
  child.cmd('edit a.txt')
  child.lua([[
    _G.hits = {}
    vim.keymap.set({ 'n', 'x' }, 'K', function() table.insert(_G.hits, 'K') end,
      { buffer = true, nowait = true, desc = 'mine' })
    vim.keymap.set('n', 'L', 'ix<Esc>', { buffer = true, silent = true })
  ]])
  setup('{ keys = { diff = { next_file = "K", prev_file = "L" } } }')
  local function maps()
    return child.lua([[return vim.api.nvim_buf_call(vim.fn.bufnr(...), function()
      local out = {}
      for _, at in ipairs({ { 'K', 'n' }, { 'K', 'x' }, { 'L', 'n' } }) do
        local map = vim.fn.maparg(at[1], at[2], false, true)
        table.insert(out, { map.buffer, map.desc, map.nowait, map.silent, map.rhs, type(map.callback), map.mode })
      end
      return out
    end)]], { top .. '/a.txt' })
  end
  local before = maps()
  open()
  eq(name_in('new'), 'a.txt')
  child.type_keys('K')
  eq({ name_in('new'), child.lua_get('_G.hits') }, { 'b.txt', {} })
  eq(maps(), before)
  child.cmd('AgentReview close')
  eq(maps(), before)
  child.cmd('buffer a.txt')
  child.type_keys('K', 'v', 'K', '<Esc>', 'L')
  eq({ child.lua_get('_G.hits'), child.api.nvim_get_current_line() }, { { 'K', 'K' }, 'xnew' })
end

T['guard: the mapping of the user in another mode stays while the key is mapped'] = function()
  child.cmd('edit a.txt')
  child.lua([[vim.keymap.set('x', 'K', 'y', { buffer = true })]])
  setup('{ keys = { diff = { next_file = "K" } } }')
  open()
  eq(mapped('new'), { 'n ,=', 'n ,[', 'n ,c', 'n ,e', 'n ,f', 'n ,fc', 'n ,fd', 'n ,ff', 'n ,n', 'n ,p', 'n ,q', 'n ,s', 'n ,t', 'n ,w', 'n <S-Tab>', 'n ?', 'n K', 'x ,c', 'x ,q', 'x ?', 'x K' })
  go('panel')
  eq(mapped('new'), { 'x K' })
end

T['a key that something else removed does not stop the rest'] = function()
  child.cmd('edit a.txt')
  child.lua([[vim.keymap.set('n', 'L', 'x', { buffer = true })]])
  setup('{ keys = { diff = { next_file = "K", prev_file = { "L", "M" } } } }')
  open()
  for _, lhs in ipairs({ 'K', 'L' }) do child.api.nvim_buf_del_keymap(0, 'n', lhs) end
  go('panel')
  eq({ mapped('new'), child.v.errmsg }, { { 'n L' }, '' })
end

T['a file that is wiped out unseen while it has the keys'] = function()
  child.cmd('edit a.txt')
  child.lua([[vim.keymap.set('n', 'K', 'x', { buffer = true })]])
  setup('{ keys = { diff = { next_file = "K" } } }')
  open()
  child.cmd('noautocmd edit other.txt | noautocmd bwipeout! a.txt')
  go('old')
  eq({ mapped('old'), child.v.errmsg, notes() },
    { { 'n ,=', 'n ,[', 'n ,c', 'n ,e', 'n ,f', 'n ,fc', 'n ,fd', 'n ,ff', 'n ,n', 'n ,p', 'n ,q', 'n ,s', 'n ,t', 'n ,w', 'n <S-Tab>', 'n ?', 'n K', 'x ,c', 'x ,q', 'x ?' }, '', {} })
end

T['a mapping of the user in visual mode comes back, and one buffer has the keys'] = function()
  child.cmd('edit a.txt')
  eq(child.lua([[
    local keys, a = require('agent_review.ui.keys'), vim.api.nvim_get_current_buf()
    local b = vim.api.nvim_create_buf(false, true)
    vim.keymap.set('x', 'K', 'y', { buffer = a })
    require('agent-review').setup({ keys = { diff = { change = 'K' } } })
    local function x() return vim.fn.maparg('K', 'x') end
    local out = {}
    keys.attach(a, 'diff', { change = function() end })
    table.insert(out, mapped(a))
    table.insert(out, vim.fn.maparg('K', 'x', false, true).desc)
    keys.attach(b, 'diff', { change = function() end })
    vim.list_extend(out, { mapped(a), x(), mapped(b) })
    keys.detach()
    vim.list_extend(out, { mapped(a), mapped(b) })
    return out
  ]]), { { 'n K', 'x K' }, 'New change request', { 'x K' }, 'y', { 'n K', 'x K' }, { 'x K' }, {} })
end

T['the keys stay when something looks into another window for a moment'] = MiniTest.new_set({
  parametrize = {
    { 'vim.fn.bufload(vim.fn.bufadd("c.txt"))' },
    { 'vim.api.nvim_win_set_buf(wins().panel, vim.api.nvim_create_buf(false, true))' },
    { 'vim.api.nvim_win_set_buf(vim.api.nvim_tabpage_list_wins(1)[1], vim.api.nvim_create_buf(false, true))' },
  },
})
T['the keys stay when something looks into another window for a moment']['by'] = function(code)
  open()
  child.lua(code)
  child.lua('vim.wait(20)')
  eq({ mapped('new'), child.v.errmsg }, { DIFF, '' })
end

T['the keys stay when the next file is refused'] = function()
  open()
  child.o.hidden = false
  child.api.nvim_buf_set_lines(0, 0, -1, false, { 'unsaved' })
  child.type_keys(',]')
  child.lua('vim.wait(20)')
  eq({ notes(), mapped('new') }, { { 'agent-review: a.txt has unsaved text; save it first' }, DIFF })
end

T['another tab gets no keys when something changes the windows of the review'] = function()
  child.cmd('edit a.txt')
  open()
  child.cmd('tabprevious')
  child.lua([[
    local win = vim.api.nvim_tabpage_list_wins(vim.api.nvim_list_tabpages()[2])[3]
    vim.api.nvim_win_set_buf(win, vim.fn.bufadd('b.txt'))
    vim.api.nvim_win_set_buf(win, vim.fn.bufadd('a.txt'))
    vim.wait(20)
  ]])
  eq({ child.fn.bufname(), mapped() }, { 'a.txt', {} })
end

T['a longer key that starts with one of the review works'] = function()
  setup('{ keys = { diff = { next_file = ",nf", prev_file = ",n", next_comment = false } } }')
  child.cmd('nnoremap ,nx :let g:hit = 1<CR>')
  open()
  child.type_keys(20, ',', 'n', 'f')
  eq({ name_in('new'), notes() }, { 'b.txt', {} })
  child.type_keys(20, ',', 'n', 'x')
  eq({ name_in('new'), child.g.hit }, { 'b.txt', 1 })
end

T['a mapping that was added while the keys are on stays'] = function()
  open()
  child.cmd([[lua vim.keymap.set('n', ',]', 'x', { buffer = 0 })]])
  go('panel')
  eq(mapped('new'), { 'n ,]' })
end

T['closing without events takes the keys off'] = function()
  open()
  child.cmd('noautocmd AgentReview close')
  eq(mapped_in('a.txt'), {})
end

T['a key pressed where there is no review any more does nothing'] = function()
  child.cmd('edit a.txt')
  open()
  child.cmd('noautocmd tabprevious')
  child.type_keys(',]')
  child.type_keys('?', '<Esc>', 'v', '?', '<Esc>')
  local floats = child.lua([[return #vim.tbl_filter(function(win)
    return vim.api.nvim_win_get_config(win).relative ~= ''
  end, vim.api.nvim_list_wins())]])
  eq({ notes(), child.v.errmsg, floats }, { {}, '', 0 })
end

T['help is over the panel, and an error on leaving it is none'] = function()
  open()
  go('panel')
  child.type_keys('?')
  eq(child.lua('return vim.api.nvim_win_get_config(0).win == wins().panel'), true)
  child.type_keys(':', '<C-f>')
  child.lua('vim.wait(20)')
  eq(child.v.errmsg, '')
end

T['guard: a global mapping on the same key is untouched'] = function()
  child.cmd('nnoremap K :let g:hit = 1<CR>')
  setup('{ keys = { diff = { next_file = "K" } } }')
  open()
  child.type_keys('K')
  eq({ name_in('new'), child.g.hit }, { 'b.txt', vim.NIL })
  go('panel')
  eq(child.fn.maparg('K', 'n'), ':let g:hit = 1<CR>')
end

T['two reviews each have their keys'] = function()
  open()
  local base = require('agent_review.git').base_commit(top, 'worktree')
  assert(require('agent_review.session').create(top, { mode = 'worktree', base_commit = base, files = {} }))
  open()
  eq({ child.fn.tabpagenr('$'), mapped('new') }, { 3, DIFF })
  child.type_keys(',]')
  eq(name_in('new'), 'b.txt')
  child.cmd('tabprevious')
  eq({ name_in('new'), mapped('new'), mapped_in('b.txt') }, { 'a.txt', DIFF, {} })
end

-- The help window: its lines and where the cursor is.
local function help()
  return child.lua([[
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
      if vim.api.nvim_win_get_config(win).relative ~= '' then
        local buf = vim.api.nvim_win_get_buf(win)
        return { vim.api.nvim_buf_get_lines(buf, 0, -1, false), win == vim.api.nvim_get_current_win(), vim.bo[buf].modifiable }
      end
    end
    return {}
  ]])
end

T['? lists the keys that are mapped'] = function()
  open()
  go('panel')
  child.type_keys('?')
  eq(help(), { {
    'File panel',
    '  <CR>     Open a file, or toggle a folder',
    '  R        Refresh the file list',
    '  <Tab>    Next file',
    '  <S-Tab>  Previous file',
    '  S        Send all drafts',
    '  F        Finish the review',
    '  =        Lay the windows out again',
    '  ,e       Show or hide the file panel',
    '  q        Close the review tab',
    '  ?        Show these keys',
    '',
    'Old and new side',
    '  ,c       New change request',
    '  ,q       New question',
    '  ,t       Open the thread under the cursor',
    '  ,n       Next comment in this file',
    '  ,p       Previous comment in this file',
    '  ,]       Next file',
    '  <Tab>    Next file',
    '  ,[       Previous file',
    '  <S-Tab>  Previous file',
    '  ,s       Send all drafts',
    '  ,f       Finish the review',
    '  ,fd      Finish the review',
    '  ,fc      Finish at once, with the final comment "commit"',
    '  ,ff      Finish at once, with no final comment',
    '  ,w       Turn line wrapping on or off in both sides',
    '  ,=       Lay the windows out again',
    '  ,e       Show or hide the file panel',
    '  ?        Show these keys',
  }, true, false })
end

T['? shows the keys as they are, and leaves out an action with none'] = function()
  setup('{ keys = { panel = { refresh = false, close = { "Q", "ZZ" } }, diff = { next_file = false } } }')
  open()
  -- Set since, so not mapped in the panel; the diff windows take it when they are entered next.
  setup('{ keys = { panel = { close = "X" }, diff = { prev_file = "<F2>" } } }')
  go('panel')
  child.type_keys('?')
  eq(help()[1], {
    'File panel',
    '  <CR>     Open a file, or toggle a folder',
    '  <Tab>    Next file',
    '  <S-Tab>  Previous file',
    '  S        Send all drafts',
    '  F        Finish the review',
    '  =        Lay the windows out again',
    '  ,e       Show or hide the file panel',
    '  Q        Close the review tab',
    '  ZZ       Close the review tab',
    '  ?        Show these keys',
    '',
    'Old and new side',
    '  ,c       New change request',
    '  ,q       New question',
    '  ,t       Open the thread under the cursor',
    '  ,n       Next comment in this file',
    '  ,p       Previous comment in this file',
    '  ,]       Next file',
    '  <Tab>    Next file',
    '  <F2>     Previous file',
    '  ,s       Send all drafts',
    '  ,f       Finish the review',
    '  ,fd      Finish the review',
    '  ,fc      Finish at once, with the final comment "commit"',
    '  ,ff      Finish at once, with no final comment',
    '  ,w       Turn line wrapping on or off in both sides',
    '  ,=       Lay the windows out again',
    '  ,e       Show or hide the file panel',
    '  ?        Show these keys',
  })
end

T['keys.panel.send = false leaves S unmapped and unlisted'] = function()
  setup('{ keys = { panel = { send = false } } }')
  open()
  go('panel')
  eq(child.fn.maparg('S', 'n', false, true), vim.empty_dict())
  child.type_keys('?')
  eq(vim.tbl_filter(function(line) return line:find('Send', 1, true) ~= nil end, help()[1]), { '  ,s       Send all drafts' })
end

T['q, ? and leaving close the help window'] = MiniTest.new_set({
  parametrize = { { 'q' }, { '?' }, { '<Esc>' }, { '<C-w>w' } },
})
T['q, ? and leaving close the help window']['with'] = function(keys)
  open()
  go('panel')
  child.type_keys('?')
  eq(#help()[1], 31)
  child.type_keys(keys)
  child.lua('vim.wait(20)')
  eq({ help(), child.fn.tabpagenr('$'), child.v.errmsg }, { {}, 2, '' })
  eq(child.lua([[return #vim.tbl_filter(function(buf)
    return vim.api.nvim_buf_get_name(buf) == '' and not vim.bo[buf].buflisted
  end, vim.api.nvim_list_bufs())]]), 0)
end

T['the help window fits a small screen'] = function()
  open()
  go('panel')
  child.o.lines = 8
  child.o.columns = 40
  child.type_keys('?')
  eq({ #help()[1], child.v.errmsg }, { 31, '' })
  eq({ child.api.nvim_win_get_height(0), child.api.nvim_win_get_width(0) }, { 3, 36 })
end

T['the foot of the panel says how to get help'] = function()
  open()
  local function foot()
    return child.lua('local l = vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(wins().panel), 0, -1, false) return l[#l]')
  end
  eq(foot(), '? help')
  child.cmd('AgentReview close')
  setup('{ keys = { panel = { help = "g?" } } }')
  open()
  eq(foot(), 'g? help')
end

T['<Tab> and <S-Tab> go to the next and previous file, in a side and in the panel'] = function()
  open()
  child.type_keys('<Tab>')
  eq(name_in('new'), 'b.txt')
  child.type_keys('<S-Tab>')
  eq(name_in('new'), 'a.txt')
  go('panel')
  child.type_keys('<Tab>')
  eq({ name_in('new'), child.lua('return vim.api.nvim_get_current_win() == wins().panel'), child.fn.getline('.') },
    { 'b.txt', true, 'M b.txt' })
  child.type_keys('<S-Tab>')
  eq(name_in('new'), 'a.txt')
  -- Round, with the cursor in the panel on the file shown.
  child.type_keys('<S-Tab>')
  eq({ name_in('new'), child.lua('return vim.api.nvim_get_current_win() == wins().panel'), child.fn.getline('.') },
    { 'c.txt', true, 'M c.txt' })
  child.type_keys('<Tab>')
  eq({ name_in('new'), child.fn.getline('.') }, { 'a.txt', 'M a.txt' })
end

T['a count moves that many files, past what is not shown, and goes on round past an end'] = function()
  open()
  -- b.png, between a.txt and b.txt, cannot be shown.
  child.type_keys('2,]')
  eq({ name_in('new'), notes() }, { 'c.txt', {} })
  child.type_keys('2,[')
  eq({ name_in('new'), notes() }, { 'a.txt', {} })
  child.type_keys('4<Tab>')
  eq({ name_in('new'), notes() }, { 'b.txt', {} })
  child.type_keys('2,]')
  eq({ name_in('new'), notes() }, { 'a.txt', {} })
  child.type_keys('2<S-Tab>')
  eq({ name_in('new'), notes() }, { 'b.txt', {} })
  -- More than once round.
  child.type_keys('8,[')
  eq({ name_in('new'), notes() }, { 'c.txt', {} })
  go('panel')
  child.type_keys('2<Tab>')
  eq({ name_in('new'), notes() }, { 'b.txt', {} })
  child.type_keys('2<S-Tab>')
  eq({ name_in('new'), notes() }, { 'c.txt', {} })
end

-- The help window's lines when opened from a side: as from the panel.
local SIDE_HELP_LINES = 31

T['? in a side shows the keys over that side, with or without a selection'] = MiniTest.new_set({
  parametrize = { { 'new', '' }, { 'old', '' }, { 'new', 'vjj' }, { 'old', 'vjj' } },
})
T['? in a side shows the keys over that side, with or without a selection']['in'] = function(side, select)
  H.write(top .. '/a.txt', 'new\n2\n3\n4\n5\n')
  open()
  go(side)
  child.type_keys('gg', select, '?')
  eq({ #help()[1], child.fn.mode(), child.v.errmsg }, { SIDE_HELP_LINES, 'n', '' })
  eq(child.lua('return vim.api.nvim_win_get_config(0).win == wins()[...]', { side }), true)
end

T['closing the help leaves the cursor at the selection, which gv selects again'] = function()
  H.write(top .. '/a.txt', 'new\ntwo\nthree\nfour\n')
  open()
  child.type_keys('gg', 'vjjl', '?', 'q')
  eq(child.lua('return vim.api.nvim_get_current_win() == wins().new'), true)
  eq({ child.api.nvim_win_get_cursor(0), mapped('new') }, { { 3, 1 }, DIFF })
  child.type_keys('gv')
  eq({ child.fn.mode(), child.fn.line('v'), child.fn.line('.') }, { 'v', 1, 3 })
end

T['<C-o>? in Insert mode in a side shows the keys in Normal mode'] = function()
  open()
  child.type_keys('i', '<C-o>?')
  eq({ #help()[1], child.fn.mode(1), child.v.errmsg }, { SIDE_HELP_LINES, 'n', '' })
  child.type_keys('q')
  eq({ child.lua('return vim.api.nvim_get_current_win() == wins().new'), child.fn.mode(1) }, { true, 'n' })
end

T['<C-o>v then ? in Insert mode in a side shows the keys in Normal mode'] = function()
  open()
  child.type_keys('i', '<C-o>v', '?')
  eq({ #help()[1], child.fn.mode(1), child.v.errmsg }, { SIDE_HELP_LINES, 'n', '' })
  child.type_keys('q')
  eq({ child.lua('return vim.api.nvim_get_current_win() == wins().new'), child.fn.mode(1) }, { true, 'n' })
end

T['guard: d? in a side still deletes back to a match'] = function()
  H.write(top .. '/a.txt', 'new\n2\n3\n4\n5\n')
  open()
  child.type_keys('G', 'd?3<CR>')
  eq({ help(), child.api.nvim_buf_get_lines(0, 0, -1, false) }, { {}, { 'new', '2', '5' } })
end

T['guard: keys.diff.help = false leaves ? to Neovim'] = function()
  H.write(top .. '/a.txt', 'new\n2\n3\n4\n5\n')
  setup('{ keys = { diff = { help = false } } }')
  open()
  child.type_keys('G', '?2<CR>')
  eq({ help(), child.fn.line('.') }, { {}, 2 })
  child.type_keys('G', 'v', '?3<CR>')
  eq({ help(), child.fn.mode(), child.fn.line('v'), child.fn.line('.') }, { {}, 'v', 5, 3 })
end

T['the help over the right-hand side is drawn whole on an 80-column screen'] = function()
  child.o.columns = 80
  open()
  child.type_keys('v', '?')
  -- Neovim draws a float that runs past the screen's edge further left.
  local rows = vim.tbl_map(function(row) return table.concat(row) end, child.get_screenshot().text)
  local foot = rows[3 + child.api.nvim_win_get_height(0) + 1]
  -- Both corners of the top and of the foot, the right ones in the last column.
  eq({ #help()[1], rows[3]:find('╭', 1, true) ~= nil, vim.endswith(rows[3], '╮'), foot:find('╰', 1, true) ~= nil,
    vim.endswith(foot, '╯') }, { SIDE_HELP_LINES, true, true, true, true })
end

-- Not in pre_case: what a hook makes is removed when the hook ends.
local function prepared(set)
  for name, case in pairs(set) do
    if type(case) == 'function' then
      set[name] = function(...)
        prepare()
        return case(...)
      end
    elseif type(case) == 'table' then
      prepared(case)
    end
  end
  return set
end

return prepared(T)
