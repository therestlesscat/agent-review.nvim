-- :AgentReview comments: every thread of a review in the quickfix list
-- (lua/agent_review/ui/layout.lua), in a Neovim of its own.
local H = dofile('tests/helpers.lua')
local eq = MiniTest.expect.equality

local anchor = require('agent_review.anchor')
local store = require('agent_review.store')

local child = MiniTest.new_child_neovim()

local T = MiniTest.new_set({
  hooks = {
    pre_case = function()
      child.restart({ '--cmd', 'set runtimepath^=' .. vim.fn.fnameescape(H.root) })
      child.lua([[
        _G.notes = {}
        vim.notify = function(msg) table.insert(_G.notes, msg) end
      ]])
    end,
    post_once = child.stop,
  },
})

local function notes() return child.lua('local n = _G.notes _G.notes = {} return n') end

local FILE = 'local a = 1\nlocal b = 2\nlocal c = 3\nlocal d = 4\n'
local LINES = vim.split(FILE, '\n', { trimempty = true })
local NOW = vim.list_extend(vim.deepcopy(LINES), { '-- end' })

-- Adds a comment on line `line` of `lines`; sent unless `fields.draft`.
local function comment(dir, lines, line, fields)
  local at = anchor.capture(lines, line, line)
  local draft = fields.draft
  fields.draft = nil
  local id = assert(store.add(dir, vim.tbl_extend('force', {
    kind = 'change', body = 'Why?\nMore.', side = 'new', path = 'a.lua',
    line = at.line, line_end = at.line_end, anchor = at.anchor, fingerprint = at.fingerprint,
  }, fields)))
  if not draft then assert(store.mark_sent(dir, { id }, 1)) end
  return id
end

-- A repository with a.lua and b.lua changed, and a session in `mode`;
-- returns its top folder and the session's folder.
local function repo(mode)
  local top = H.repo()
  H.write(top .. '/a.lua', FILE)
  H.write(top .. '/b.lua', 'one\ntwo\n')
  H.commit_all(top)
  H.write(top .. '/a.lua', FILE .. '-- end\n')
  H.write(top .. '/b.lua', 'other\n')
  if mode == 'staged' then H.git(top, 'add', '-A') end
  local id = assert(require('agent_review.session').create(top, {
    mode = mode or 'worktree', base_commit = require('agent_review.git').base_commit(top, mode or 'worktree'), files = {},
  }))
  return top, top .. '/.agent-review/' .. id
end

local function open(top)
  child.fn.chdir(top)
  child.cmd('AgentReview open')
  eq(notes(), {})
end

-- The quickfix list: for each entry, its file (from the top folder, or ''),
-- line and text.
local function list(top)
  return child.lua([[
    local top = ...
    return vim.tbl_map(function(e)
      local name = e.bufnr > 0 and vim.api.nvim_buf_get_name(e.bufnr):sub(#top + 2) or ''
      return { name, e.lnum, e.text }
    end, vim.fn.getqflist())
  ]], { top })
end

T['every thread is listed in order of file and line: a draft, a sent one, a lost one, the old side'] = function()
  local top, dir = repo()
  comment(dir, NOW, 3, {})
  comment(dir, NOW, 1, { draft = true, kind = 'question', body = 'And?' })
  comment(dir, LINES, 2, { side = 'old', draft = true, body = 'Old?' })
  -- b.lua no longer has its line: the thread is lost.
  comment(dir, { 'one', 'two' }, 2, { path = 'b.lua', body = 'Lost?' })
  assert(require('agent_review.reply').write(dir, { comment = 'C1', verdict = 'fixed', body = 'Done.', files = {} }))
  open(top)
  child.cmd('AgentReview comments')
  eq(list(top), {
    { 'a.lua', 1, 'C2 question · draft: And?' },
    { '', 0, 'a.lua:2 · old side · C3 change · draft: Old?' },
    { 'a.lua', 3, 'C1 change · fixed: Why?' },
    { 'b.lua', 2, 'C4 change · waiting · lost: Lost?' },
  })
  eq(notes(), { 'agent-review: 4 comments in the quickfix list' })
  -- The new side one jumps to its line.
  child.cmd('cc 3')
  eq({ child.api.nvim_buf_get_name(0), child.api.nvim_win_get_cursor(0)[1] }, { top .. '/a.lua', 3 })
end

T['threads on one line are listed oldest first'] = function()
  local top, dir = repo()
  for n = 1, 5 do comment(dir, NOW, n % 2 == 0 and 2 or 4, { draft = true, body = 'B' .. n }) end
  open(top)
  child.cmd('AgentReview comments')
  eq(vim.tbl_map(function(e) return e[3] end, list(top)), {
    'C2 change · draft: B2', 'C4 change · draft: B4',
    'C1 change · draft: B1', 'C3 change · draft: B3', 'C5 change · draft: B5',
  })
end

T['in a staged review a new side entry does not jump'] = function()
  local top, dir = repo('staged')
  comment(dir, NOW, 3, {})
  open(top)
  child.cmd('AgentReview comments')
  eq(list(top), { { '', 0, 'a.lua:3 · staged · C1 change · waiting: Why?' } })
end

return T
