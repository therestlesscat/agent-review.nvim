-- Collecting changes (lua/agent_review/git.lua): the three review modes,
-- renames, binaries, untracked and ignored files, nested repositories,
-- submodules and repositories with no commits.
local H = dofile('tests/helpers.lua')
local eq = MiniTest.expect.equality

local function G() return require('agent_review.git') end

local T = MiniTest.new_set()

-- The rows of changed_files as short strings, sorted:
-- "M path", "R new <- old", with " [binary]" or " [<note>]" after.
local letters = { added = 'A', modified = 'M', deleted = 'D', renamed = 'R' }
local function rows(top, mode, base)
  local out = {}
  for _, row in ipairs(assert(G().changed_files(top, mode, base))) do
    local s = (letters[row.status] or row.status) .. ' ' .. row.path
    if row.old_path then s = s .. ' <- ' .. row.old_path end
    if row.binary then s = s .. ' [binary]' end
    if row.note then s = s .. ' [' .. row.note .. ']' end
    table.insert(out, s)
  end
  table.sort(out)
  return out
end

local function head(top) return assert(G().base_commit(top, 'worktree')) end

T['working tree: a staged change, an unstaged change and an untracked file'] = function()
  local top = H.repo()
  H.write(top .. '/staged.txt', 'one\n')
  H.write(top .. '/unstaged.txt', 'one\n')
  H.commit_all(top)
  H.write(top .. '/staged.txt', 'two\n')
  H.git(top, 'add', 'staged.txt')
  H.write(top .. '/unstaged.txt', 'two\n')
  H.write(top .. '/new.txt', 'new\n')
  eq(rows(top, 'worktree', head(top)), { 'A new.txt', 'M staged.txt', 'M unstaged.txt' })
end

T['a wait given to the listing waits for each of its three commands'] = function()
  local top = H.repo()
  H.write(top .. '/tracked.txt', 'one\n')
  H.commit_all(top)
  H.write(top .. '/tracked.txt', 'two\n')
  H.write(top .. '/new.txt', 'new\n')
  local base = head(top)
  local calls = 0
  local function wait(done)
    calls = calls + 1
    vim.wait(5000, done, 10)
  end
  eq(G().changed_files(top, 'worktree', base, wait), G().changed_files(top, 'worktree', base))
  -- git diff --raw, git diff --numstat, git ls-files --others.
  eq(calls, 3)
end

T['Ctrl-C stops a git command that still runs'] = function()
  local top = H.repo()
  H.write(top .. '/a.txt', 'one\n')
  H.commit_all(top)
  local base = head(top)
  local system, job = vim.system, nil
  MiniTest.finally(function() vim.system = system end)
  vim.system = function(_, ...)
    job = system({ 'sleep', '5' }, ...)
    return job
  end
  -- As after Ctrl-C: the wait returns true at once.
  eq({ G().changed_files(top, 'worktree', base, function() return true end) }, { nil, 'stopped by Ctrl-C' })
  eq(job:wait().signal, 9)
end

-- Each git command of the listing, by a word of its own: in a worktree review
-- with a changed binary file and a deleted one, a staged review of the same,
-- and a repository with no commits, which asks for the empty tree.
T['Ctrl-C as a git command ends'] = MiniTest.new_set({ parametrize = {
  { 'worktree', '--raw' }, { 'worktree', '--numstat' }, { 'worktree', 'hash-object' },
  { 'worktree', ':gone.bin' }, { 'worktree', '--others' }, { 'staged', ':0:a.bin' },
  { 'no commits', '/dev/null' },
} })
T['Ctrl-C as a git command ends']['stops the listing there'] = function(how, word)
  local top = H.repo()
  local base
  H.write(top .. '/a.bin', 'a\0b')
  H.write(top .. '/gone.bin', 'g\0')
  if how ~= 'no commits' then
    H.commit_all(top)
    base = head(top)
    H.write(top .. '/a.bin', 'a\0c')
    vim.fn.delete(top .. '/gone.bin')
  end
  if how == 'staged' then H.git(top, 'add', '-A') end
  local system, last = vim.system, nil
  MiniTest.finally(function() vim.system = system end)
  vim.system = function(cmd, ...)
    last = table.concat(cmd, ' ')
    return system(cmd, ...)
  end
  -- git has ended when the wait returns true: there is nothing to stop.
  local function wait(done)
    vim.wait(5000, done, 10)
    return last:find(word, 1, true) ~= nil
  end
  eq({ G().changed_files(top, how == 'staged' and how or 'worktree', base, wait) }, { nil, 'stopped by Ctrl-C' })
  -- No command after it.
  eq(last:find(word, 1, true) ~= nil, true)
end

T['guard: a changed binary file that cannot be hashed stays in the listing'] = function()
  local top = H.repo()
  H.write(top .. '/a.bin', 'a\0b')
  H.commit_all(top)
  H.write(top .. '/a.bin', 'a\0c')
  local base, system = head(top), vim.system
  MiniTest.finally(function() vim.system = system end)
  vim.system = function(cmd, ...)
    return system(vim.tbl_contains(cmd, 'hash-object') and { 'false' } or cmd, ...)
  end
  eq(rows(top, 'worktree', base), { 'M a.bin [binary]' })
end

T['rows come back sorted by path, tracked and untracked together'] = function()
  local top = H.repo()
  H.write(top .. '/m.txt', 'm\n')
  H.write(top .. '/sub/b.txt', 'b\n')
  H.commit_all(top)
  H.write(top .. '/m.txt', 'changed\n')
  H.write(top .. '/sub/b.txt', 'changed\n')
  H.write(top .. '/z.txt', 'new\n')
  H.write(top .. '/a.txt', 'new\n')
  H.write(top .. '/sub/a.txt', 'new\n')
  local paths = vim.tbl_map(function(row) return row.path end,
    assert(G().changed_files(top, 'worktree', head(top))))
  eq(paths, { 'a.txt', 'm.txt', 'sub/a.txt', 'sub/b.txt', 'z.txt' })
end

T['staged mode: only the staged file, its new side the staged copy'] = function()
  local top = H.repo()
  H.write(top .. '/staged.txt', 'one\n')
  H.write(top .. '/unstaged.txt', 'one\n')
  H.commit_all(top)
  H.write(top .. '/staged.txt', 'two\n')
  H.git(top, 'add', 'staged.txt')
  H.write(top .. '/staged.txt', 'three, not staged\n')
  H.write(top .. '/unstaged.txt', 'two\n')
  H.write(top .. '/new.txt', 'new\n')
  local base = head(top)
  eq(rows(top, 'staged', base), { 'M staged.txt' })
  eq(G().staged_lines(top, 'staged.txt'), { 'two' })
  eq(G().old_lines(top, base, 'staged.txt'), { 'one' })
end

T['branch mode: the merge-base is the old side'] = function()
  local top = H.repo()
  H.write(top .. '/a.txt', 'base\n')
  local fork = H.commit_all(top, 'fork point')
  H.git(top, 'checkout', '-q', '-b', 'feature')
  H.write(top .. '/a.txt', 'feature\n')
  H.commit_all(top, 'on feature')
  H.git(top, 'checkout', '-q', 'main')
  H.write(top .. '/main-only.txt', 'later on main\n')
  H.commit_all(top, 'on main after the fork')
  H.git(top, 'checkout', '-q', 'feature')
  H.write(top .. '/wip.txt', 'not committed\n')

  local base = assert(G().base_commit(top, 'branch', 'main'))
  eq(base, fork)
  -- The commit on main after the branch point does not show.
  eq(rows(top, 'branch', base), { 'A wip.txt', 'M a.txt' })
  eq(G().old_lines(top, base, 'a.txt'), { 'base' })
end

T['branch mode: a base that does not exist is named'] = function()
  local top = H.repo()
  H.write(top .. '/a.txt', 'a\n')
  H.commit_all(top)
  local base, err = G().base_commit(top, 'branch', 'no-such-branch')
  eq(base, nil)
  eq(err, "no commit named 'no-such-branch'")
  -- git fails on a reflog entry past the end without a message, exit 128.
  eq({ G().base_commit(top, 'branch', 'main@{99}') }, { nil, "no commit named 'main@{99}'" })
end

T['branch mode: a base with no common history is refused'] = function()
  local top = H.repo()
  H.write(top .. '/a.txt', 'a\n')
  H.commit_all(top)
  H.git(top, 'checkout', '-q', '--orphan', 'other')
  H.write(top .. '/b.txt', 'b\n')
  H.commit_all(top)
  H.git(top, 'checkout', '-q', 'main')
  local base, err = G().base_commit(top, 'branch', 'other')
  eq(base, nil)
  eq(err, "'other' and HEAD have no common history")
end

T['branch mode: a repository with no commits is refused'] = function()
  local top = H.repo()
  H.write(top .. '/a.txt', 'a\n')
  H.git(top, 'add', 'a.txt')
  local base, err = G().base_commit(top, 'branch', 'main')
  eq(base, nil)
  eq(err, 'the repository has no commits yet')
end

T['a staged rename shows its old path'] = function()
  local top = H.repo()
  -- A user who turned rename detection off must still see the rename.
  H.write(vim.env.XDG_CONFIG_HOME .. '/git/config', '[diff]\n\trenames = false\n')
  H.write(top .. '/old.txt', 'kept\n')
  H.commit_all(top)
  H.git(top, 'mv', 'old.txt', 'new.txt')
  local base = head(top)
  eq(rows(top, 'worktree', base), { 'R new.txt <- old.txt' })
  eq(rows(top, 'staged', base), { 'R new.txt <- old.txt' })
  eq(G().old_lines(top, base, 'old.txt'), { 'kept' })
end

T['an unstaged mv shows as deleted plus untracked'] = function()
  local top = H.repo()
  H.write(top .. '/old.txt', 'kept\n')
  H.commit_all(top)
  vim.uv.fs_rename(top .. '/old.txt', top .. '/new.txt')
  eq(rows(top, 'worktree', head(top)), { 'A new.txt', 'D old.txt' })
end

T['a deleted file has an empty new side'] = function()
  local top = H.repo()
  H.write(top .. '/gone.txt', 'was here\n')
  H.write(top .. '/staged-gone.txt', 'was here\n')
  H.commit_all(top)
  vim.uv.fs_unlink(top .. '/gone.txt')
  H.git(top, 'rm', '-q', 'staged-gone.txt')
  local base = head(top)
  eq(rows(top, 'worktree', base), { 'D gone.txt', 'D staged-gone.txt' })
  eq(rows(top, 'staged', base), { 'D staged-gone.txt' })
  local staged, err = G().staged_lines(top, 'staged-gone.txt')
  eq({ staged, type(err), err ~= '' }, { nil, 'string', true })
end

T['a tracked and an untracked binary are both listed as binary'] = function()
  local top = H.repo()
  H.write(top .. '/tracked.bin', 'a\0b')
  H.commit_all(top)
  H.write(top .. '/tracked.bin', 'a\0c')
  H.write(top .. '/untracked.bin', 'x\0y')
  H.write(top .. '/text.txt', 'plain\n')
  eq(rows(top, 'worktree', head(top)), {
    'A text.txt', 'A untracked.bin [binary]', 'M tracked.bin [binary]',
  })
end

T['a nested repository is one row'] = function()
  local top = H.repo()
  H.write(top .. '/a.txt', 'a\n')
  H.commit_all(top)
  H.git(top, 'init', '-q', 'nested')
  H.write(top .. '/nested/inside.txt', 'inside\n')
  eq(rows(top, 'worktree', head(top)), { 'A nested [nested repository]' })
end

T['guard: a nested repository with commits is one row'] = function()
  local top = H.repo()
  H.write(top .. '/a.txt', 'a\n')
  H.commit_all(top)
  H.git(top, 'init', '-q', 'nested')
  H.write(top .. '/nested/inside.txt', 'inside\n')
  H.commit_all(top .. '/nested')
  eq(rows(top, 'worktree', head(top)), { 'A nested [nested repository]' })
end

T['a changed submodule is one row'] = function()
  local top = H.repo()
  local other = vim.uv.fs_realpath(H.tmpdir())
  H.git(other, 'init', '-q')
  H.write(other .. '/lib.txt', 'v1\n')
  H.commit_all(other)
  H.git(top, 'submodule', '--quiet', 'add', other, 'sub')
  H.commit_all(top, 'add the submodule')
  H.write(top .. '/sub/lib.txt', 'v2\n')
  H.commit_all(top .. '/sub', 'move the submodule on')
  eq(rows(top, 'worktree', head(top)), { 'M sub [submodule]' })
end

T['a newly added submodule is one row'] = function()
  local top = H.repo()
  H.write(top .. '/a.txt', 'a\n')
  H.commit_all(top)
  local other = vim.uv.fs_realpath(H.tmpdir())
  H.git(other, 'init', '-q')
  H.write(other .. '/lib.txt', 'v1\n')
  H.commit_all(other)
  H.git(top, 'submodule', '--quiet', 'add', other, 'sub')
  local base = head(top)
  eq(rows(top, 'worktree', base), { 'A .gitmodules', 'A sub [submodule]' })
  eq(rows(top, 'staged', base), { 'A .gitmodules', 'A sub [submodule]' })
end

T['guard: a removed submodule is one row'] = function()
  local top = H.repo()
  local other = vim.uv.fs_realpath(H.tmpdir())
  H.git(other, 'init', '-q')
  H.write(other .. '/lib.txt', 'v1\n')
  H.commit_all(other)
  H.git(top, 'submodule', '--quiet', 'add', other, 'sub')
  local base = H.commit_all(top, 'add the submodule')
  H.git(top, 'rm', '-q', 'sub')
  eq(rows(top, 'worktree', base), { 'D sub [submodule]', 'M .gitmodules' })
  eq(rows(top, 'staged', base), { 'D sub [submodule]', 'M .gitmodules' })
end

T['a file removed from the index but still on disk is one modified row'] = function()
  local top = H.repo()
  H.write(top .. '/kept.txt', 'on disk\n')
  H.commit_all(top)
  H.git(top, 'rm', '-q', '--cached', 'kept.txt')
  local base = head(top)
  eq(rows(top, 'worktree', base), { 'M kept.txt' })
  eq(rows(top, 'staged', base), { 'D kept.txt' })
end

T['a repository with no commits: every file added'] = function()
  local top = H.repo()
  H.write(top .. '/staged.txt', 'staged\n')
  H.git(top, 'add', 'staged.txt')
  H.write(top .. '/untracked.txt', 'untracked\n')
  local base, err = G().base_commit(top, 'worktree')
  eq({ base, err }, {})
  eq(rows(top, 'worktree', nil), { 'A staged.txt', 'A untracked.txt' })
  eq(rows(top, 'staged', nil), { 'A staged.txt' })
  eq(G().old_lines(top, nil, 'staged.txt'), {})
  eq(G().empty_tree(top), '4b825dc642cb6eb9a060e54bf8d69288fbee4904')
end

T['a SHA-256 repository with no commits: the empty tree is asked of git'] = function()
  H.repo() -- only for the isolated git environment
  local probe = vim.system({ 'git', 'init', '-q', '--object-format=sha256', H.tmpdir() }):wait()
  if probe.code ~= 0 then MiniTest.skip('this git cannot make SHA-256 repositories') end
  local top = H.repo({ '--object-format=sha256' })
  H.write(top .. '/a.txt', 'a\n')
  H.git(top, 'add', 'a.txt')
  eq(#G().empty_tree(top), 64)
  eq(rows(top, 'worktree', nil), { 'A a.txt' })
end

T['guard: untracked files the repository ignores do not appear'] = function()
  local top = H.repo()
  H.write(top .. '/.gitignore', '.env\n')
  H.commit_all(top)
  H.write(top .. '/.env', 'SECRET=1\n')
  H.write(top .. '/sub/.env', 'SECRET=2\n')
  H.write(top .. '/other.txt', 'shown\n')
  -- Nothing is listed as skipped either: one value comes back, and its rows
  -- carry nothing but the other file.
  local result = { G().changed_files(top, 'worktree', head(top)) }
  eq(#result, 1)
  eq(result[1], { { path = 'other.txt', status = 'added', binary = false } })
end

T['guard: the user\'s global ignore file is followed too'] = function()
  local top = H.repo()
  H.write(top .. '/a.txt', 'a\n')
  H.commit_all(top)
  H.write(vim.env.XDG_CONFIG_HOME .. '/git/ignore', '*.tmp\n')
  H.write(top .. '/scratch.tmp', 'ignored globally\n')
  H.write(top .. '/b.txt', 'shown\n')
  eq(rows(top, 'worktree', head(top)), { 'A b.txt' })
end

T['a .env that no pattern ignores is shown, tracked or untracked'] = function()
  local top = H.repo()
  H.write(top .. '/.env', 'A=1\n')
  H.commit_all(top)
  H.write(top .. '/.env', 'A=2\n')
  H.write(top .. '/sub/.env', 'B=1\n')
  eq(rows(top, 'worktree', head(top)), { 'A sub/.env', 'M .env' })
end

T['guard: a tracked file matching an ignore pattern is shown'] = function()
  local top = H.repo()
  H.write(top .. '/.gitignore', '*.log\n')
  H.write(top .. '/keep.log', 'one\n')
  H.git(top, 'add', '.gitignore')
  H.git(top, 'add', '-f', 'keep.log')
  H.git(top, 'commit', '-q', '-m', 'force-add a log')
  H.write(top .. '/keep.log', 'two\n')
  eq(rows(top, 'worktree', head(top)), { 'M keep.log' })
end

T['the same results from a subfolder'] = function()
  local top = H.repo()
  H.write(top .. '/sub/deeper/a.txt', 'a\n')
  H.write(top .. '/b.txt', 'b\n')
  H.commit_all(top)
  H.write(top .. '/b.txt', 'changed\n')
  H.write(top .. '/sub/new.txt', 'new\n')
  eq(G().toplevel(top .. '/sub/deeper'), top)
  eq(rows(G().toplevel(top .. '/sub/deeper'), 'worktree', head(top)), { 'A sub/new.txt', 'M b.txt' })
end

T['outside a repository there is no top folder'] = function()
  H.repo() -- only for the isolated git environment
  local dir = vim.uv.fs_realpath(H.tmpdir())
  local top, err = G().toplevel(dir)
  eq(top, nil)
  -- git's own message follows, in the user's language.
  eq(vim.startswith(err, 'git cannot use ' .. dir .. ': '), true)
  eq(#err > #('git cannot use ' .. dir .. ': '), true)
end

T['paths with a space and a non-ASCII character survive'] = function()
  local top = H.repo()
  H.write(top .. '/with space.txt', 'one\n')
  H.write(top .. '/café.txt', 'one\n')
  H.commit_all(top)
  H.write(top .. '/with space.txt', 'two\n')
  H.write(top .. '/café.txt', 'two\n')
  H.write(top .. '/new ünïcode.txt', 'new\n')
  local base = head(top)
  eq(rows(top, 'worktree', base), { 'A new ünïcode.txt', 'M café.txt', 'M with space.txt' })
  eq(G().old_lines(top, base, 'café.txt'), { 'one' })
end

T['collecting changes writes nothing to git, even with a stat-dirty file'] = function()
  local top = H.repo()
  H.write(top .. '/a.txt', 'a\n')
  H.write(top .. '/c.txt', 'c\n')
  H.write(top .. '/d.bin', 'x\0y')
  H.commit_all(top)
  -- A file whose time changed but whose content did not ("stat-dirty") is
  -- what makes `git diff <commit>` refresh the index on its own.
  local later = os.time() + 5
  vim.uv.fs_utime(top .. '/a.txt', later, later)
  -- A changed binary is hashed; its new content must not be stored.
  H.write(top .. '/c.txt', 'changed\n')
  H.write(top .. '/d.bin', 'x\0z')
  H.write(top .. '/b.txt', 'untracked\n')
  -- Every path under .git, with its size and modification time.
  local function snapshot()
    local list = {}
    for name in vim.fs.dir(top .. '/.git', { depth = math.huge }) do
      local stat = assert(vim.uv.fs_lstat(top .. '/.git/' .. name))
      table.insert(list, ('%s %d %d.%09d'):format(name, stat.size, stat.mtime.sec, stat.mtime.nsec))
    end
    table.sort(list)
    return list
  end
  local before = snapshot()
  eq(rows(top, 'worktree', head(top)), { 'A b.txt', 'M c.txt', 'M d.bin [binary]' })
  eq(rows(top, 'staged', head(top)), {})
  eq(snapshot(), before)
end

T['guard: a change of the executable bit alone is listed'] = function()
  local top = H.repo()
  H.write(top .. '/run.sh', 'echo\n')
  H.commit_all(top)
  vim.fn.setfperm(top .. '/run.sh', 'rwxr-xr-x')
  local later = os.time() + 5
  vim.uv.fs_utime(top .. '/run.sh', later, later)
  eq(rows(top, 'worktree', head(top)), { 'M run.sh' })
end

T['guard: a file or symlink whose time changed but content did not is not listed'] = function()
  -- git 2.43 leaves such a file out of --numstat, and 2.17 to 2.25 print
  -- "0 0" for it: only a run on an older git covers the second form.
  local top = H.repo()
  H.write(top .. '/a.txt', 'a\n')
  H.write(top .. '/same.txt', 'same\n')
  H.write(top .. '/same.bin', 'x\0y')
  vim.uv.fs_symlink('a.txt', top .. '/link')
  local base = H.commit_all(top)
  local later = os.time() + 5
  vim.uv.fs_utime(top .. '/same.txt', later, later)
  vim.uv.fs_utime(top .. '/same.bin', later, later)
  vim.uv.fs_lutime(top .. '/link', later, later)
  H.write(top .. '/a.txt', 'changed\n')
  eq(rows(top, 'worktree', base), { 'M a.txt' })
  eq(rows(top, 'branch', base), { 'M a.txt' })
end

T['a CRLF file under core.autocrlf whose time changed is not listed'] = function()
  -- git keeps the CRLF of a file committed with it, so git status calls the
  -- file unchanged; hashing it through the autocrlf filter would not.
  local top = H.repo()
  H.write(top .. '/crlf.txt', 'one\r\ntwo\r\n')
  local base = H.commit_all(top)
  H.git(top, 'config', 'core.autocrlf', 'true')
  local later = os.time() + 5
  vim.uv.fs_utime(top .. '/crlf.txt', later, later)
  eq(rows(top, 'worktree', base), {})
end

T['a binary-marked file whose bytes differ from the base is listed when its time changed after staging'] = function()
  -- HEAD holds LF line endings; the index and the disk hold CRLF. git sees
  -- the change, but the autocrlf filter turns the disk copy back into
  -- HEAD's content, so a hash taken through the filter matched HEAD.
  local top = H.repo()
  H.write(top .. '/.git/info/attributes', '*.txt -diff\n')
  H.write(top .. '/f.txt', 'one\ntwo\n')
  local base = H.commit_all(top)
  H.write(top .. '/f.txt', 'one\r\ntwo\r\n')
  H.git(top, '-c', 'core.autocrlf=false', 'add', 'f.txt')
  H.git(top, 'config', 'core.autocrlf', 'true')
  local later = os.time() + 5
  vim.uv.fs_utime(top .. '/f.txt', later, later)
  eq(rows(top, 'worktree', base), { 'M f.txt' })
end

T['guard: a tracked file replaced by a FIFO is git\'s error, not a hang'] = function()
  -- git lists the FIFO as modified, then refuses to read it.
  local top = H.repo()
  H.write(top .. '/a.txt', 'a\n')
  H.commit_all(top)
  vim.uv.fs_unlink(top .. '/a.txt')
  vim.system({ 'mkfifo', top .. '/a.txt' }):wait()
  local list, err = G().changed_files(top, 'worktree', head(top))
  eq(list, nil)
  eq(err:find('a.txt', 1, true) ~= nil, true)
end

T['a text file the repository marks -diff is not binary'] = function()
  -- The attribute only turns git's diff off; the review still shows the file.
  local top = H.repo()
  H.write(top .. '/.git/info/attributes', '*.txt -diff\n')
  H.write(top .. '/edited.txt', 'one\n')
  H.write(top .. '/staged.txt', 'one\n')
  H.write(top .. '/gone.txt', 'one\n')
  H.write(top .. '/data.txt', 'a\0b')
  H.write(top .. '/was-binary.txt', 'a\0b')
  local base = H.commit_all(top)
  H.write(top .. '/edited.txt', 'two\n')
  H.write(top .. '/staged.txt', 'two\n')
  H.git(top, 'add', 'staged.txt')
  vim.uv.fs_unlink(top .. '/gone.txt')
  H.write(top .. '/data.txt', 'a\0c')
  H.write(top .. '/was-binary.txt', 'text now\n')
  H.git(top, 'add', 'was-binary.txt')
  H.write(top .. '/new.txt', 'new\n')
  H.write(top .. '/new-data.txt', 'a\0b')
  H.git(top, 'add', 'new.txt', 'new-data.txt')
  eq(rows(top, 'worktree', base), {
    'A new-data.txt [binary]', 'A new.txt', 'D gone.txt', 'M data.txt [binary]',
    'M edited.txt', 'M staged.txt', 'M was-binary.txt [binary]',
  })
  -- In staged mode the new side is read from the staged copy, not the disk.
  H.write(top .. '/new-data.txt', 'text on disk\n')
  eq(rows(top, 'staged', base), {
    'A new-data.txt [binary]', 'A new.txt', 'M staged.txt', 'M was-binary.txt [binary]',
  })
end

T['guard: a binary deletion is binary, from its old side'] = function()
  local top = H.repo()
  H.write(top .. '/data.bin', 'a\0b')
  H.write(top .. '/kept.bin', 'a\0b')
  local base = H.commit_all(top)
  vim.uv.fs_unlink(top .. '/data.bin')
  H.git(top, 'rm', '-q', '--cached', 'kept.bin')
  eq(rows(top, 'worktree', base), { 'D data.bin [binary]', 'M kept.bin [binary]' })
  eq(rows(top, 'staged', base), { 'D kept.bin [binary]' })
end

T['staged mode: a file with a merge conflict is a row with a note'] = function()
  local top = H.repo()
  H.write(top .. '/c.txt', 'base\n')
  H.commit_all(top)
  H.git(top, 'checkout', '-q', '-b', 'other')
  H.write(top .. '/c.txt', 'other\n')
  H.commit_all(top)
  H.git(top, 'checkout', '-q', 'main')
  H.write(top .. '/c.txt', 'mine\n')
  local base = H.commit_all(top)
  local merge = vim.system({ 'git', '-C', top, '-c', 'user.name=Test',
    '-c', 'user.email=test@example.invalid', 'merge', '-q', 'other' }):wait()
  eq(merge.code, 1)
  -- The staged copy does not exist, so there is no new side to show.
  eq(rows(top, 'staged', base), { 'M c.txt [merge conflict]' })
  -- The working tree's new side is the file on disk, conflict markers and all.
  eq(rows(top, 'worktree', base), { 'M c.txt' })
end

-- Inputs that broke the first version of git.lua (build review of commit 2).

T['an untracked symlink to a FIFO is listed without opening it'] = function()
  local top = H.repo()
  H.write(top .. '/a.txt', 'a\n')
  H.commit_all(top)
  H.write(top .. '/.gitignore', '.fifo\n')
  vim.system({ 'mkfifo', top .. '/.fifo' }):wait()
  vim.uv.fs_symlink('.fifo', top .. '/link')
  eq(rows(top, 'worktree', head(top)), { 'A .gitignore', 'A link' })
end

T['an untracked symlink to a binary file is not binary'] = function()
  -- git stores a symlink as the text of its target path.
  local top = H.repo()
  H.write(top .. '/a.txt', 'a\n')
  H.commit_all(top)
  H.write(top .. '/data.bin', 'x\0y')
  H.git(top, 'add', 'data.bin')
  vim.uv.fs_symlink('data.bin', top .. '/link')
  eq(rows(top, 'worktree', head(top)), { 'A data.bin [binary]', 'A link' })
end

T['a path that looks like an index stage is read as a path'] = function()
  local top = H.repo()
  H.write(top .. '/1:notes.txt', 'one\n')
  H.commit_all(top)
  H.write(top .. '/1:notes.txt', 'two\n')
  H.git(top, 'add', '1:notes.txt')
  eq(G().staged_lines(top, '1:notes.txt'), { 'two' })
  eq(G().old_lines(top, head(top), '1:notes.txt'), { 'one' })
end

T['old_lines: a path or a commit that is not there is an error'] = function()
  local top = H.repo()
  H.write(top .. '/a.txt', 'one\n')
  H.write(top .. '/empty.txt', '')
  local base = H.commit_all(top)
  eq({ G().old_lines(top, base, 'empty.txt') }, { {} })
  for _, from in ipairs({ { base, 'none.txt' }, { ('0'):rep(40), 'a.txt' } }) do
    local list, err = G().old_lines(top, from[1], from[2])
    eq({ list, vim.startswith(err, 'fatal: ') }, { nil, true })
  end
end

T['guard: old_lines: without a base commit there are no lines'] = function()
  local top = H.repo()
  eq({ G().old_lines(top, nil, 'a.txt') }, { {} })
end

T['old_lines and staged_lines tell a last line with no line end'] = function()
  local top = H.repo()
  H.write(top .. '/open.txt', 'one\ntwo')
  H.write(top .. '/ended.txt', 'one\ntwo\n')
  local base = H.commit_all(top)
  eq({ G().old_lines(top, base, 'open.txt') }, { { 'one', 'two' }, true })
  eq({ G().staged_lines(top, 'open.txt') }, { { 'one', 'two' }, true })
  eq({ G().old_lines(top, base, 'ended.txt') }, { { 'one', 'two' } })
  eq({ G().staged_lines(top, 'ended.txt') }, { { 'one', 'two' } })
end

T['staged_lines: a file with no staged copy is an error, an empty one has no lines'] = function()
  local top = H.repo()
  H.write(top .. '/empty.txt', '')
  H.write(top .. '/c.txt', 'base\n')
  local base = H.commit_all(top)
  eq({ G().staged_lines(top, 'empty.txt') }, { {} })
  H.write(top .. '/untracked.txt', 'x\n')

  local other = vim.uv.fs_realpath(H.tmpdir())
  H.git(other, 'init', '-q')
  H.write(other .. '/a.txt', 'a\n')
  H.commit_all(other)
  H.git(top, 'submodule', '--quiet', 'add', other, 'sub')

  H.git(top, 'checkout', '-q', '-b', 'side', base)
  H.write(top .. '/c.txt', 'side\n')
  H.git(top, 'commit', '-q', '-a', '-m', 'side')
  H.git(top, 'checkout', '-q', 'main')
  H.write(top .. '/c.txt', 'main\n')
  H.git(top, 'commit', '-q', '-a', '-m', 'main')
  vim.system({ 'git', '-C', top, '-c', 'user.name=Test',
    '-c', 'user.email=test@example.invalid', 'merge', '-q', 'side' }):wait()
  eq(vim.startswith(H.git(top, 'status', '--porcelain', 'c.txt'), 'UU'), true)
  eq(vim.startswith(H.git(top, 'ls-files', '-s', 'sub'), '160000'), true)

  for _, path in ipairs({ 'untracked.txt', 'c.txt', 'sub', 'none.txt' }) do
    local list, err = G().staged_lines(top, path)
    eq({ path, list, type(err), err ~= '' }, { path, nil, 'string', true })
  end
end

T['disk_lines: the lines of a file on disk'] = function()
  local top = H.tmpdir()
  for text, list in pairs({
    ['a\nb\n'] = { 'a', 'b' }, ['a\nb'] = { 'a', 'b' }, ['a\n\n'] = { 'a', '' }, ['a\r\nb\0'] = { 'a\r', 'b\0' },
    ['\n'] = { '' }, [''] = {},
  }) do
    H.write(top .. '/sub/a.txt', text)
    eq({ text, G().disk_lines(top, 'sub/a.txt') }, { text, list })
  end
end

T['disk_lines: no file, and what is not a regular file, are errors'] = function()
  local top = H.tmpdir()
  H.write(top .. '/a.txt', 'a\n')
  vim.fn.mkdir(top .. '/folder')
  vim.uv.fs_symlink(top .. '/a.txt', top .. '/link')
  vim.system({ 'mkfifo', top .. '/fifo' }):wait()
  eq({ G().disk_lines(top, 'none.txt') }, { nil, top .. '/none.txt is missing' })
  for _, name in ipairs({ 'folder', 'link', 'fifo' }) do
    eq({ name, G().disk_lines(top, name) }, { name, nil, ('%s/%s is not a regular file'):format(top, name) })
  end
  local list, err = G().disk_lines(top, 'a.txt/b')
  eq({ list, type(err) }, { nil, 'string' })
end

T['tracks finds what git tracks under a path'] = function()
  local cases = {
    committed = function(top)
      H.write(top .. '/.agent-review/x/f', 'x')
      H.git(top, 'add', '-f', '.')
      H.git(top, 'commit', '-q', '-m', 'x')
    end,
    added = function(top)
      H.write(top .. '/.agent-review/x/f', 'x')
      H.git(top, 'add', '-f', '.')
    end,
    ['deleted from the disk'] = function(top)
      H.write(top .. '/.agent-review/f', 'x')
      H.git(top, 'add', '-f', '.')
      vim.fn.delete(top .. '/.agent-review', 'rf')
    end,
    ['a file'] = function(top)
      H.write(top .. '/.agent-review', 'x')
      H.git(top, 'add', '-f', '.')
    end,
    ['a link'] = function(top)
      vim.uv.fs_symlink('/', top .. '/.agent-review')
      H.git(top, 'add', '-f', '.')
    end,
    ['a submodule'] = function(top)
      local other = H.repo()
      H.write(other .. '/f', 'x')
      H.commit_all(other)
      H.git(top, 'submodule', '--quiet', 'add', other, '.agent-review')
    end,
    -- The same folder on a disk that ignores the case of letters.
    ['another case'] = function(top)
      H.write(top .. '/.Agent-REVIEW/f', 'x')
      H.git(top, 'add', '-f', '.')
    end,
  }
  local saved = vim.env.GIT_LITERAL_PATHSPECS
  MiniTest.finally(function() vim.env.GIT_LITERAL_PATHSPECS = saved end)
  for name, make in pairs(cases) do
    local top = H.repo()
    make(top)
    for _, literal in ipairs({ '0', '1' }) do
      vim.env.GIT_LITERAL_PATHSPECS = literal
      eq({ name, literal, G().tracks(top, '.agent-review') }, { name, literal, true })
    end
    vim.env.GIT_LITERAL_PATHSPECS = saved
  end
end

T['guard: tracks finds nothing where git tracks nothing under the path'] = function()
  local top = H.repo()
  eq({ G().tracks(top, '.agent-review') }, { false })
  -- A folder of ours, with the names of others beside it.
  H.write(top .. '/.agent-review/.gitignore', '*\n')
  H.write(top .. '/.agent-review/x/f', 'x')
  H.write(top .. '/.agent-review2/f', 'x')
  H.write(top .. '/d/.agent-review/f', 'x')
  H.commit_all(top)
  eq(H.git(top, 'ls-files'), '.agent-review2/f\nd/.agent-review/f\n')
  eq({ G().tracks(top, '.agent-review') }, { false })
end

T['tracks gives git\'s reason when git cannot say'] = function()
  H.repo()
  local answer, err = G().tracks(H.tmpdir(), '.agent-review')
  eq(answer, nil)
  eq(err ~= nil and err ~= '', true)
end

T['GIT_DIR, GIT_WORK_TREE and GIT_INDEX_FILE from outside do not redirect git'] = function()
  local top = H.repo()
  H.write(top .. '/a.txt', 'a\n')
  H.commit_all(top)
  H.write(top .. '/a.txt', 'changed\n')
  local other = vim.uv.fs_realpath(H.tmpdir())
  H.git(other, 'init', '-q')
  H.write(other .. '/elsewhere.txt', 'x\n')
  H.commit_all(other)
  local base = head(top)
  local names = { 'GIT_DIR', 'GIT_WORK_TREE', 'GIT_INDEX_FILE' }
  local saved = {}
  for _, name in ipairs(names) do saved[name] = vim.env[name] or false end
  MiniTest.finally(function()
    for _, name in ipairs(names) do vim.env[name] = saved[name] or nil end
  end)
  vim.env.GIT_DIR = other .. '/.git'
  vim.env.GIT_WORK_TREE = other
  vim.env.GIT_INDEX_FILE = other .. '/no-such-index'
  eq(rows(top, 'worktree', base), { 'M a.txt' })
  eq(rows(top, 'staged', base), {})
end

T['git refusing a repository gives git\'s reason'] = function()
  local top = H.repo()
  local saved = vim.env.GIT_TEST_ASSUME_DIFFERENT_OWNER
  MiniTest.finally(function() vim.env.GIT_TEST_ASSUME_DIFFERENT_OWNER = saved end)
  -- git's own test switch: it treats the repository as owned by another user.
  vim.env.GIT_TEST_ASSUME_DIFFERENT_OWNER = '1'
  local probe = vim.system({ 'git', '-C', top, 'rev-parse' }):wait()
  if probe.code == 0 then MiniTest.skip('this git has no ownership check (new in 2.35.2)') end
  local found, err = G().toplevel(top)
  eq(found, nil)
  -- git's wording changed over versions, so only the form is checked: our
  -- prefix, then a message of git's.
  local prefix = 'git cannot use ' .. top .. ': '
  eq(vim.startswith(err, prefix), true)
  eq(#err > #prefix and not vim.endswith(err, ': no top folder'), true)
end

T['a link to a repository that has moved gives git\'s reason'] = function()
  H.repo() -- only for the isolated git environment
  local dir = vim.uv.fs_realpath(H.tmpdir())
  -- A linked worktree's .git file, its main repository gone.
  H.write(dir .. '/.git', 'gitdir: ' .. dir .. '/moved-away\n')
  local found, err = G().toplevel(dir)
  eq(found, nil)
  -- git's wording changed over versions: 2.43 names the link's target,
  -- 2.56 the .git file. So no wording is checked: our prefix, then git's
  -- message, which names a path inside the folder.
  local prefix = 'git cannot use ' .. dir .. ': '
  eq(vim.startswith(err, prefix), true)
  local message = err:sub(#prefix + 1)
  eq(message ~= '' and message ~= 'no top folder', true)
  eq(message:find(dir .. '/', 1, true) ~= nil, true)
  -- And the message is git's own: what this git says in that folder.
  local said = vim.system({ 'git', '-C', dir, 'rev-parse', '--show-toplevel' }):wait()
  eq(err, prefix .. vim.trim(said.stderr))
end

T['a HEAD naming a commit that does not exist is an error, not "no commits"'] = function()
  local top = H.repo()
  H.write(top .. '/a.txt', 'a\n')
  local id = H.commit_all(top)
  -- The commit's object is lost; the branch still names it.
  vim.uv.fs_unlink(top .. '/.git/objects/' .. id:sub(1, 2) .. '/' .. id:sub(3))
  local base, err = G().base_commit(top, 'worktree')
  eq(base, nil)
  eq(type(err) == 'string' and err ~= '', true)
end

T['git gets the user\'s environment, with no locks and no GIT_DIR'] = function()
  local top = H.repo()
  H.write(top .. '/gone.bin', 'a\0b')
  local base = H.commit_all(top)
  vim.uv.fs_unlink(top .. '/gone.bin')
  -- A git that notes three variables each subcommand got.
  local bin, notes = H.tmpdir(), H.tmpdir()
  H.write(bin .. '/git', table.concat({
    '#!/bin/sh',
    'for name in rev-parse diff cat-file; do',
    '  case " $* " in *" $name "*)',
    [[    printf '%s\n' "$HOME" "$GIT_OPTIONAL_LOCKS" "${GIT_DIR-unset}" > "]] .. notes .. [[/$name" ;;]],
    '  esac',
    'done',
    'exec "' .. vim.fn.exepath('git') .. '" "$@"',
  }, '\n') .. '\n', true)
  -- The parent's own values must not be what the checks below find.
  local set = { PATH = bin .. ':' .. vim.env.PATH, GIT_DIR = H.tmpdir(), GIT_OPTIONAL_LOCKS = '1' }
  local saved = {}
  for name in pairs(set) do saved[name] = vim.env[name] or false end
  MiniTest.finally(function()
    for name in pairs(set) do vim.env[name] = saved[name] or nil end
  end)
  for name, value in pairs(set) do vim.env[name] = value end
  eq(head(top), base)
  -- A deleted binary file: its old side is read with cat-file.
  eq(rows(top, 'worktree', base), { 'D gone.bin [binary]' })
  eq(H.ls(notes), { 'cat-file', 'diff', 'rev-parse' })
  for _, name in ipairs(H.ls(notes)) do
    local f = assert(io.open(notes .. '/' .. name))
    local got = f:read('a')
    f:close()
    eq({ name, got }, { name, vim.env.HOME .. '\n0\nunset\n' })
  end
end

T['a git killed while telling no commits from a lost one is an error'] = function()
  local top = H.repo()
  local bin = H.tmpdir()
  -- Only the second question about HEAD is killed; the rest is real git.
  H.write(bin .. '/git', table.concat({
    '#!/bin/sh',
    'case "$*" in *"--verify --quiet HEAD") kill -9 $$ ;; esac',
    'exec "' .. vim.fn.exepath('git') .. '" "$@"',
  }, '\n') .. '\n', true)
  local path = vim.env.PATH
  MiniTest.finally(function() vim.env.PATH = path end)
  vim.env.PATH = bin .. ':' .. path
  eq({ G().base_commit(top, 'worktree') }, { nil, 'git was killed by signal 9' })
end

T['a git killed by a signal is an error, not its partial output'] = function()
  local top = H.repo()
  local bin = H.tmpdir()
  H.write(bin .. '/git', '#!/bin/sh\nprintf partial\nkill -9 $$\n', true)
  local path = vim.env.PATH
  MiniTest.finally(function() vim.env.PATH = path end)
  vim.env.PATH = bin .. ':' .. path
  eq({ G().toplevel(top) }, { nil, 'git was killed by signal 9' })
end

T['guard: a git that cannot be started is an error message'] = function()
  local top = H.repo()
  local bin = H.tmpdir()
  H.write(bin .. '/git', '#!/bin/sh\n') -- not executable
  local path = vim.env.PATH
  MiniTest.finally(function() vim.env.PATH = path end)
  vim.env.PATH = bin
  local list, err = G().changed_files(top, 'worktree', nil)
  eq(list, nil)
  eq(vim.startswith(err, 'could not start git: '), true)
end

T['a missing git is an error message, not a crash'] = function()
  local top = H.repo()
  local path = vim.env.PATH
  MiniTest.finally(function() vim.env.PATH = path end)
  vim.env.PATH = H.tmpdir()
  local list, err = G().changed_files(top, 'worktree', nil)
  eq(list, nil)
  eq(err, 'git not found on PATH')
  eq({ G().toplevel(top) }, { nil, 'git not found on PATH' })
  eq({ G().base_commit(top, 'worktree') }, { nil, 'git not found on PATH' })
  eq({ G().base_commit(top, 'branch', 'main') }, { nil, 'git not found on PATH' })
end

T['abbreviated ids in git\'s output do not break the parsing'] = function()
  local top = H.repo()
  H.write(top .. '/old.txt', 'kept\n')
  H.commit_all(top)
  H.git(top, 'mv', 'old.txt', 'new.txt')
  local saved = vim.env.GIT_PRINT_SHA1_ELLIPSIS
  MiniTest.finally(function() vim.env.GIT_PRINT_SHA1_ELLIPSIS = saved end)
  vim.env.GIT_PRINT_SHA1_ELLIPSIS = 'yes'
  eq(rows(top, 'worktree', head(top)), { 'R new.txt <- old.txt' })
end

T['untracked files of the top .agent-review folder are left out, tracked ones are not'] = function()
  local top = H.repo()
  H.write(top .. '/.agent-review/tracked.txt', 'one\n')
  local base = H.commit_all(top)
  H.write(top .. '/.agent-review/tracked.txt', 'two\n')
  H.write(top .. '/.agent-review/new.txt', 'n\n')
  H.write(top .. '/sub/.agent-review/new.txt', 'n\n')
  local expected = { 'A sub/.agent-review/new.txt', 'M .agent-review/tracked.txt' }
  eq(rows(top, 'worktree', base), expected)
  eq(rows(top, 'branch', base), expected)
end

T['a top folder whose name ends in a space or a newline is not another one'] = function()
  local parent = H.repo()
  for _, name in ipairs({ 'r', 'r ', 'r\n', 'r\n\n' }) do
    local top = parent .. '/' .. name
    vim.fn.mkdir(top)
    H.git(top, 'init', '-q')
    eq(G().toplevel(top), top)
  end
end

T['a changed submodule shows even when the user ignores submodules'] = function()
  local top = H.repo()
  local other = vim.uv.fs_realpath(H.tmpdir())
  H.git(other, 'init', '-q')
  H.write(other .. '/lib.txt', 'v1\n')
  H.commit_all(other)
  H.git(top, 'submodule', '--quiet', 'add', other, 'sub')
  H.commit_all(top, 'add the submodule')
  H.write(top .. '/sub/lib.txt', 'v2\n')
  H.commit_all(top .. '/sub', 'move the submodule on')
  H.write(vim.env.XDG_CONFIG_HOME .. '/git/config', '[diff]\n\tignoreSubmodules = all\n')
  eq(rows(top, 'worktree', head(top)), { 'M sub [submodule]' })
end

return T
