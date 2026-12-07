-- What the two sides of a changed file show (lua/agent_review/ui/sides.lua).
local H = dofile('tests/helpers.lua')
local eq = MiniTest.expect.equality

local function S() return require('agent_review.ui.sides') end
local function G() return require('agent_review.git') end

local T = MiniTest.new_set()

-- The session in `mode` of the repository `top`, and its rows by path.
local function session(top, mode, ref)
  local base = G().base_commit(top, mode, ref)
  local rows = {}
  for _, row in ipairs(assert(G().changed_files(top, mode, base))) do rows[row.path] = row end
  return { mode = mode, base_commit = base, base_ref = ref }, rows
end

-- Both sides of the file at `path` in the session of `top`.
local function sides(top, path, mode, ref)
  local data, rows = session(top, mode or 'worktree', ref)
  return S().old(top, data, rows[path]), S().new(top, data, rows[path]), data.base_commit:sub(1, 7)
end

-- What the old side shows of a file that held `bytes`.
local function old_of(bytes)
  local top = H.repo()
  H.git(top, 'config', 'core.autocrlf', 'false')
  H.write(top .. '/a.txt', bytes)
  H.commit_all(top)
  H.write(top .. '/a.txt', 'something else\n')
  return (sides(top, 'a.txt'))
end

T['a modified file: the base commit, and the file on disk'] = function()
  local top = H.repo()
  H.write(top .. '/sub/a.txt', 'one\n')
  H.commit_all(top)
  H.write(top .. '/sub/a.txt', 'two\n')
  local old, new, base = sides(top, 'sub/a.txt')
  eq(old, { kind = 'text', lines = { 'one' }, crlf = false, label = 'old · HEAD ' .. base })
  eq(new, { kind = 'file', path = top .. '/sub/a.txt', label = 'new · working tree' })
end

T['an added and an untracked file have an empty old side'] = function()
  local top = H.repo()
  H.write(top .. '/a.txt', 'one\n')
  H.commit_all(top)
  H.write(top .. '/added.txt', 'new\n')
  H.git(top, 'add', 'added.txt')
  H.write(top .. '/untracked.txt', 'new\n')
  for _, path in ipairs({ 'added.txt', 'untracked.txt' }) do
    local old, new = sides(top, path)
    eq(old, { kind = 'empty', label = 'old · no such file', why = 'added' })
    eq(new, { kind = 'file', path = top .. '/' .. path, label = 'new · working tree' })
  end
end

T['a deleted file has an empty new side, in each mode'] = function()
  local top = H.repo()
  H.write(top .. '/a.txt', 'one\n')
  H.commit_all(top)
  H.git(top, 'rm', '-q', 'a.txt')
  for _, mode in ipairs({ 'worktree', 'staged', 'branch' }) do
    local old, new = sides(top, 'a.txt', mode, mode == 'branch' and 'main' or nil)
    eq({ old.kind, old.lines }, { 'text', { 'one' } })
    eq(new, { kind = 'empty', label = 'new · deleted', why = 'deleted' })
  end
end

T['a deleted file that is back on disk stays empty until the list is made again'] = function()
  local top = H.repo()
  H.write(top .. '/a.txt', 'one\n')
  H.commit_all(top)
  vim.uv.fs_unlink(top .. '/a.txt')
  local data, rows = session(top, 'worktree')
  H.write(top .. '/a.txt', 'back\n')
  eq(S().new(top, data, rows['a.txt']), { kind = 'empty', label = 'new · deleted', why = 'deleted' })
end

T['a renamed file shows its old path on the left'] = function()
  local top = H.repo()
  H.write(top .. '/old.txt', 'kept\n')
  H.commit_all(top)
  H.git(top, 'mv', 'old.txt', 'new.txt')
  local old, new, base = sides(top, 'new.txt')
  eq({ old.lines, old.label }, { { 'kept' }, 'old · HEAD ' .. base .. ' · old.txt' })
  eq(new.path, top .. '/new.txt')
end

T['staged mode shows the staged copy, not the disk'] = function()
  local top = H.repo()
  H.write(top .. '/a.txt', 'one\n')
  H.commit_all(top)
  H.write(top .. '/a.txt', 'two\n')
  H.git(top, 'add', 'a.txt')
  H.write(top .. '/a.txt', 'three\n')
  local old, new, base = sides(top, 'a.txt', 'staged')
  eq({ old.lines, old.label }, { { 'one' }, 'old · HEAD ' .. base })
  eq(new, { kind = 'text', lines = { 'two' }, crlf = false, label = 'new · staged' })
end

T['staged mode: a copy that git has no more is an error'] = function()
  local top = H.repo()
  H.write(top .. '/a.txt', 'one\n')
  H.commit_all(top)
  H.write(top .. '/b.txt', 'two\n')
  H.git(top, 'add', 'b.txt')
  local data, rows = session(top, 'staged')
  H.git(top, 'rm', '-q', '--cached', 'b.txt')
  local side, err = S().new(top, data, rows['b.txt'])
  eq({ side, vim.startswith(err, 'fatal: ') }, { nil, true })
end

T['branch mode names the base and the merge-base'] = function()
  local top = H.repo()
  H.write(top .. '/a.txt', 'one\n')
  local base = H.commit_all(top):sub(1, 7)
  H.git(top, 'checkout', '-q', '-b', 'side')
  H.write(top .. '/a.txt', 'two\n')
  H.commit_all(top)
  local old, new = sides(top, 'a.txt', 'branch', 'main')
  eq({ old.lines, old.label }, { { 'one' }, 'old · main, merge-base ' .. base })
  eq({ new.kind, new.label }, { 'file', 'new · working tree' })
end

T['a base without a name shows its commit alone'] = function()
  local top = H.repo()
  H.write(top .. '/a.txt', 'one\n')
  H.commit_all(top)
  H.write(top .. '/a.txt', 'two\n')
  local data, rows = session(top, 'branch', 'main')
  data.base_ref = nil
  eq(S().old(top, data, rows['a.txt']).label, 'old · merge-base ' .. data.base_commit:sub(1, 7))
end

T['a repository with no commits has an empty old side that says so'] = function()
  local top = H.repo()
  H.write(top .. '/a.txt', 'one\n')
  H.git(top, 'add', 'a.txt')
  for _, mode in ipairs({ 'worktree', 'staged' }) do
    local data, rows = session(top, mode)
    eq(S().old(top, data, rows['a.txt']), { kind = 'empty', label = 'old · no commits yet', why = 'no commits yet' })
    eq(S().new(top, data, rows['a.txt']).kind, mode == 'staged' and 'text' or 'file')
  end
end

T['a git that fails is an error, not an empty file'] = function()
  local top = H.repo()
  H.write(top .. '/a.txt', 'one\n')
  H.commit_all(top)
  H.write(top .. '/a.txt', 'two\n')
  local data, rows = session(top, 'worktree')
  data.base_commit = ('0'):rep(40)
  local side, err = S().old(top, data, rows['a.txt'])
  eq({ side, vim.startswith(err, 'fatal: ') }, { nil, true })
end

-- The reader of a file on disk is Neovim, so the old side has to come out as
-- Neovim reads the same bytes; every line would show as changed otherwise.
T['the old side of any line ends comes out as Neovim reads them'] = MiniTest.new_set({
  parametrize = {
    { 'a\r\nb\r\n', true }, { 'a\r\nb', true }, { 'a\r\nb\nc\r\n', false }, { 'a\r\nb\r\nc\n', false },
    { 'a\nb\n', false }, { 'a\nb', false }, { 'a\r', false }, { '\r\n', true }, { '\r\n\r\n', true },
    { 'a\r\nb\r', true }, { 'a\r\r\nb\r\n', true }, { '\239\187\191a\r\nb\r\n', true },
    { '\239\187\191a\nb\n', false }, { '\n', false }, { 'a\r\n\239\187\191b\r\n', true },
  },
})
T['the old side of any line ends comes out as Neovim reads them']['with'] = function(bytes, crlf)
  local side = old_of(bytes)
  eq(side.crlf, crlf)
  local path = H.tmpdir() .. '/read.txt'
  H.write(path, bytes)
  local buf = vim.fn.bufadd(path)
  MiniTest.finally(function() vim.api.nvim_buf_delete(buf, { force = true }) end)
  vim.fn.bufload(buf)
  eq(vim.bo[buf].fileformat, crlf and 'dos' or 'unix')
  eq(side.lines, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
end

T['guard: an empty old file has no lines'] = function()
  eq({ old_of('').lines, old_of('').crlf }, { {}, false })
end

T['guard: a NUL byte is kept'] = function()
  eq(old_of(('x'):rep(9000) .. 'a\0b\n').lines, { ('x'):rep(9000) .. 'a\0b' })
end

T['a symbolic link shows its target on both sides, and is not followed'] = function()
  local top = H.repo()
  local outside = H.tmpdir() .. '/secret.txt'
  H.write(outside, 'secret\n')
  vim.uv.fs_symlink('first', top .. '/link')
  H.commit_all(top)
  vim.uv.fs_unlink(top .. '/link')
  vim.uv.fs_symlink(outside, top .. '/link')
  local old, new = sides(top, 'link')
  eq(old.lines, { 'first' })
  eq(new, { kind = 'text', lines = { outside }, crlf = false, label = 'new · working tree' })
  H.git(top, 'add', 'link')
  old, new = sides(top, 'link', 'staged')
  eq({ old.lines, new.lines }, { { 'first' }, { outside } })
end

T['a link whose target has a line break shows it on two lines'] = function()
  local top = H.repo()
  H.write(top .. '/a.txt', 'one\n')
  H.commit_all(top)
  vim.uv.fs_symlink('a\nb', top .. '/link')
  local _, new = sides(top, 'link')
  eq(new.lines, { 'a', 'b' })
  -- A carriage return there is part of the name, not a line end.
  vim.uv.fs_symlink('a\r', top .. '/other')
  _, new = sides(top, 'other')
  eq({ new.lines, new.crlf }, { { 'a\r' }, false })
end

T['a file that went away since it was listed'] = function()
  local top = H.repo()
  H.write(top .. '/sub/a.txt', 'one\n')
  H.commit_all(top)
  H.write(top .. '/sub/a.txt', 'two\n')
  local data, rows = session(top, 'worktree')
  vim.uv.fs_unlink(top .. '/sub/a.txt')
  eq(S().new(top, data, rows['sub/a.txt']), { kind = 'empty', label = 'new · not on disk', why = 'not on disk' })
  -- The folder is a file now.
  vim.uv.fs_rmdir(top .. '/sub')
  H.write(top .. '/sub', 'x\n')
  eq(S().new(top, data, rows['sub/a.txt']), { kind = 'empty', label = 'new · not on disk', why = 'not on disk' })
end

T['a file that cannot be looked at is an error, not one that is gone'] = function()
  -- Registered before the repository's own removal, so it runs first: a
  -- folder left closed could not be removed.
  local closed
  MiniTest.finally(function()
    if closed then vim.fn.setfperm(closed, 'rwxr-xr-x') end
  end)
  local top = H.repo()
  H.write(top .. '/sub/a.txt', 'one\n')
  H.commit_all(top)
  H.write(top .. '/sub/a.txt', 'two\n')
  local data, rows = session(top, 'worktree')
  closed = top .. '/sub'
  vim.fn.setfperm(closed, '---------')
  local side, err = S().new(top, data, rows['sub/a.txt'])
  eq({ side, vim.startswith(err, 'EACCES') }, { nil, true })
end

T['something else than a file is refused and not opened'] = function()
  local top = H.repo()
  H.write(top .. '/a.txt', 'one\n')
  H.commit_all(top)
  H.write(top .. '/a.txt', 'two\n')
  local data, rows = session(top, 'worktree')
  vim.uv.fs_unlink(top .. '/a.txt')
  eq(vim.system({ 'mkfifo', top .. '/a.txt' }):wait().code, 0)
  eq({ S().new(top, data, rows['a.txt']) }, { nil, top .. '/a.txt is not a regular file' })
end

T['a row without a diff is not shown, and has a note'] = function()
  eq({ S().shown({ path = 'a', status = 'modified', binary = false }) }, { true })
  eq({ S().shown({ path = 'a', status = 'modified', binary = true }) }, { false, 'binary' })
  eq({ S().shown({ path = 'a', status = 'added', binary = false, note = 'nested repository' }) },
    { false, 'nested repository' })
end

T['control characters in a name are written out'] = function()
  eq(S().printable('a\nb\tc\127\0é%{x}'), 'a^Jb^Ic^?^@é%{x}')
  local top = H.repo()
  H.write(top .. '/o\nld.txt', 'kept\n')
  local base = H.commit_all(top)
  H.git(top, 'mv', 'o\nld.txt', 'new.txt')
  local data, rows = session(top, 'branch', 'main')
  data.base_ref = 'ma\nin'
  eq(S().old(top, data, rows['new.txt']).label,
    'old · ma^Jin, merge-base ' .. base:sub(1, 7) .. ' · o^Jld.txt')
end

return T
