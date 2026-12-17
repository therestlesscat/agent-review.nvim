-- What changed, asked of git. The command-line tool and the plugin both use
-- this module, so the two always agree on the file list.
--
-- Every call runs as `git -C <top folder>`, so paths are relative to the
-- top folder whichever subfolder the caller started in, and with options
-- that keep the user's git configuration from changing the form of the
-- output parsed here. Which untracked files are ignored does follow the
-- user's ignore files, on purpose.
--
-- Nothing here writes to the index or stores an object, with two
-- exceptions that `git status` shares: a clean filter the user configured,
-- such as git-lfs's, runs when git reads a file from the working tree and
-- may write what it does; and a partial clone fetches an object git needs
-- but does not have.
--
-- `git diff <commit>` on its own rewrites .git/index when it meets a file
-- whose time changed but whose content did not, and GIT_OPTIONAL_LOCKS=0
-- does not stop that. diff.autoRefreshIndex=false does, and changed_files
-- then drops those files itself.
local files = require('agent_review.files')
local process_env = require('agent_review.process_env')

local M = {}

-- Variables that point git at another repository, index or object store,
-- or change how it reads a path or the form of its output. Set by a git
-- hook or a `rebase -x` step the tool may run under, they would override
-- `-C top`.
local DROPPED_ENV = {
  'GIT_DIR', 'GIT_WORK_TREE', 'GIT_INDEX_FILE', 'GIT_OBJECT_DIRECTORY',
  'GIT_ALTERNATE_OBJECT_DIRECTORIES', 'GIT_COMMON_DIR', 'GIT_NAMESPACE',
  'GIT_PRINT_SHA1_ELLIPSIS', 'GIT_LITERAL_PATHSPECS',
}

local function git_env()
  local env = vim.fn.environ()
  for _, name in ipairs(DROPPED_ENV) do env[name] = nil end
  env.GIT_OPTIONAL_LOCKS = '0'
  return process_env.exact(env)
end

local function git_cmd(top, args)
  local cmd = {
    'git', '--no-pager', '-c', 'core.quotepath=false',
    '-c', 'diff.autoRefreshIndex=false', '-C', top,
  }
  return vim.list_extend(cmd, args)
end

-- Why a git command gave nothing, when the user pressed Ctrl-C.
local STOPPED = 'stopped by Ctrl-C'

-- Waits for `job` and returns its result. `wait`, when given, waits first, as
-- the spinner of :AgentReview open does: wait(ended) returns once ended() is
-- true, or returns true when Ctrl-C ended it. The job is then killed, and the
-- result is nil, also when the job had just ended.
local function result(job, wait, ended)
  local stopped = wait and wait(ended)
  if stopped and not job:is_closing() then job:kill(9) end
  local res = job:wait()
  if not stopped then return res end
end

-- Runs git in `top` with `args`. Returns stdout as bytes, or nil, the
-- error text and the exit code (-1 when git could not start or was killed).
-- Output is read as bytes, not text, so file contents keep their line
-- endings.
-- `wait` is as for result(); when Ctrl-C ended it, the error is STOPPED.
local function git(top, args, wait)
  local done = false
  local ok, job = pcall(vim.system, git_cmd(top, args), { env = git_env(), clear_env = true },
    wait and function() done = true end or nil)
  if not ok then
    local msg = tostring(job)
    if msg:find('ENOENT', 1, true) then return nil, 'git not found on PATH', -1 end
    return nil, 'could not start git: ' .. msg, -1
  end
  local res = result(job, wait, function() return done end)
  if not res then return nil, STOPPED, -1 end
  -- vim.system reports a process killed by a signal with code 0.
  if res.signal and res.signal ~= 0 then
    return nil, 'git was killed by signal ' .. res.signal, -1
  end
  if res.code ~= 0 then return nil, vim.trim(res.stderr or ''), res.code end
  return res.stdout or ''
end

-- What `git --version` prints, or nil and the reason. Run with no -C: a
-- folder of Neovim's that was deleted does not make git look broken.
function M.version()
  local ok, job = pcall(vim.system, { 'git', '--version' }, { env = git_env(), clear_env = true })
  if not ok then
    local msg = tostring(job)
    if msg:find('ENOENT', 1, true) then return nil, 'git not found on PATH' end
    return nil, 'could not start git: ' .. msg
  end
  local res = job:wait()
  -- vim.system reports a process killed by a signal with code 0.
  if res.signal and res.signal ~= 0 then return nil, 'git --version was killed by signal ' .. res.signal end
  if res.code ~= 0 then
    local said = vim.trim(res.stderr or '')
    return nil, ('git --version failed with code %d%s'):format(res.code, said ~= '' and ': ' .. said or '')
  end
  return res.stdout or ''
end

-- The options every diff gets, so no diff driver, textconv filter, color
-- setting or ignored submodule changes its output.
local DIFF = { '--no-color', '--no-ext-diff', '--no-textconv', '--ignore-submodules=none' }

local function diff_args(mode, tree, format)
  local args = { 'diff' }
  vim.list_extend(args, DIFF)
  vim.list_extend(args, format)
  if mode == 'staged' then table.insert(args, '--cached') end
  vim.list_extend(args, { tree, '--' })
  return args
end

-- Splits -z output into its fields.
local function fields(out)
  local list = vim.split(out, '\0', { plain = true })
  if list[#list] == '' then table.remove(list) end
  return list
end

-- Splits file contents into lines, as Neovim reads a file: a final newline
-- ends the last line rather than starting an empty one. Carriage returns
-- are kept; showing a CRLF file is the UI's business. The second value is
-- true when the last line has no newline, which the list does not show.
local function lines(text)
  if text == '' then return {} end
  local list = vim.split(text, '\n', { plain = true })
  if list[#list] ~= '' then return list, true end
  table.remove(list)
  return list
end

-- Whether git tracks `path`, or something inside it. The case of letters
-- does not count: on some disks another case is the same file. Returns nil
-- and the reason when git cannot say.
function M.tracks(top, path)
  local out, err = git(top, { '--icase-pathspecs', 'ls-files', '-z', '--', path })
  if not out then return nil, err end
  return out ~= ''
end

-- The repository's top folder, as git names it, for a folder anywhere
-- inside it. Otherwise returns nil and why: git's own message (outside any
-- repository, a repository owned by another user, a linked worktree whose
-- repository has moved), or why git could not run. git's message is not
-- matched, so it may be in the user's language.
function M.toplevel(dir)
  local out, err, code = git(dir, { 'rev-parse', '--show-toplevel' })
  if code == -1 then return nil, err end
  -- git ends the path with one newline; any space or newline before it is
  -- part of the folder's name.
  local top = out and out:gsub('\n$', '') or ''
  if top == '' then
    return nil, ('git cannot use %s: %s'):format(dir, err ~= nil and err ~= '' and err or 'no top folder')
  end
  return top
end

-- The id of git's empty tree, the old side of a repository with no commits.
-- Asked of git so that repositories using SHA-256 work too.
-- Returns nil and git's message if git fails.
function M.empty_tree(top, wait)
  local out, err = git(top, { 'hash-object', '-t', 'tree', '/dev/null' }, wait)
  if not out then return nil, err end
  return vim.trim(out)
end

-- The commit `ref` names; nil when there is none, and nil and git's
-- message when git fails.
local function commit_of(top, ref)
  -- A name starting with '-' would be read as an option.
  if ref:sub(1, 1) == '-' then return nil end
  local out, err, code = git(top, { 'rev-parse', '--verify', '--quiet', ref .. '^{commit}' })
  if out then return vim.trim(out) end
  -- --verify --quiet fails silently for a name that is not a commit: exit
  -- 1, or 128 for a reflog entry past the end (main@{99}).
  if code == 1 or err == '' then return nil end
  return nil, err
end

-- The frozen commit of the old side: HEAD for the worktree and staged
-- modes, the merge-base of `ref` and HEAD for branch mode. In a repository
-- with no commits the worktree and staged modes return nil (the empty tree
-- stands in); branch mode needs a commit, so it returns nil and a reason.
-- When git fails, every mode returns nil and git's message.
function M.base_commit(top, mode, ref)
  local head, err = commit_of(top, 'HEAD')
  if err then return nil, err end
  -- HEAD names nothing in a repository with no commits; a branch pointing
  -- at an object that is missing is a broken repository, not an empty one.
  -- (A branch file holding no valid id reads as no branch to git too.)
  if not head then
    local named, named_err, named_code = git(top, { 'rev-parse', '--verify', '--quiet', 'HEAD' })
    if named then return nil, 'HEAD does not name a commit in this repository' end
    if named_code ~= 1 then
      return nil, named_err ~= '' and named_err or ('git rev-parse failed, exit %d'):format(named_code)
    end
  end
  if mode ~= 'branch' then return head end
  if not head then return nil, 'the repository has no commits yet' end
  local other
  other, err = commit_of(top, ref)
  if err then return nil, err end
  if not other then return nil, ("no commit named '%s'"):format(ref) end
  local out, err, code = git(top, { 'merge-base', other, head })
  if not out then
    if code == 1 then return nil, ("'%s' and HEAD have no common history"):format(ref) end
    return nil, err
  end
  return vim.trim(out)
end

local STATUS = { A = 'added', M = 'modified', D = 'deleted', R = 'renamed', T = 'modified', U = 'modified' }
local SUBMODULE = '160000'

-- git's binary test: a NUL byte in the first 8,000 bytes.
local FIRST_BYTES = 8000
local function has_nul(head) return head:sub(1, FIRST_BYTES):find('\0', 1, true) ~= nil end

-- Whether the file at `path` looks binary. Only a regular file is opened:
-- git stores a symlink as the text of its target, and opening a FIFO or a
-- device could block.
local function looks_binary(path)
  local stat = vim.uv.fs_lstat(path)
  if not stat or stat.type ~= 'file' then return false end
  local f = io.open(path, 'rb')
  if not f then return false end
  local head = f:read(FIRST_BYTES) or ''
  f:close()
  return has_nul(head)
end

-- Whether the blob `spec` (such as 'HEAD:a.txt' or ':0:a.txt') looks
-- binary. git is stopped once the first bytes have arrived, so a large blob
-- is never read whole. A blob that does not exist is not binary. Returns nil
-- and STOPPED when Ctrl-C ended `wait`.
local function blob_looks_binary(top, spec, wait)
  local head, done, job = '', false, nil
  local ok
  ok, job = pcall(vim.system, git_cmd(top, { 'cat-file', 'blob', spec }), {
    env = git_env(),
    clear_env = true,
    stdout = function(_, data)
      if not data or #head >= FIRST_BYTES then return end
      head = head .. data
      if #head >= FIRST_BYTES then job:kill('sigterm') end
    end,
  }, wait and function() done = true end or nil)
  if not ok then return false end
  if not result(job, wait, function() return done end) then return nil, STOPPED end
  return has_nul(head)
end

-- git does not hash the working tree's side of a diff, so every modified
-- file on disk comes with no id for its new side: the rows in `suspects`.
-- Without the index refresh, a file whose time changed but whose content
-- did not is among them. --numstat (`counts`) has already compared each by
-- git's own rules, line-ending conversion included: git 2.43 leaves an
-- unchanged file out, and 2.17 to 2.25 print "0 0". Either way the row is
-- removed from `by_path`; a real edit always changes at least one line.
--
-- A binary file's counts are '-', which cannot tell. Such a file is removed
-- only when its bytes on disk are exactly the old side's: the review shows
-- those two byte sequences, so then there is nothing to show. Its hash is
-- taken without the clean filters (--no-filters) and without writing the
-- object (no -w). Through the filters, a file whose line endings the index
-- keeps as CRLF could hash to an LF old side and hide a real change. A row
-- that cannot be hashed stays: an empty diff is the safe mistake. Returns
-- STOPPED when Ctrl-C ended the hashing, as `wait` tells, else nil.
local function drop_unchanged(top, suspects, counts, by_path, wait)
  local files = {}
  for _, s in ipairs(suspects) do
    local c = counts[s.row.path]
    if not c or (c.added == '0' and c.deleted == '0') then
      by_path[s.row.path] = nil
    elseif c.added == '-' then
      -- Only a regular file is hashed: opening a FIFO could block.
      local stat = vim.uv.fs_lstat(top .. '/' .. s.row.path)
      if stat and stat.type == 'file' then table.insert(files, s) end
    end
  end
  -- They go to git in batches, so the command line stays short.
  for first = 1, #files, 200 do
    local batch = { unpack(files, first, math.min(first + 199, #files)) }
    local args = { 'hash-object', '--no-filters', '--' }
    for _, s in ipairs(batch) do table.insert(args, s.row.path) end
    local out, err = git(top, args, wait)
    if err == STOPPED then return err end
    local ids = out and vim.split(vim.trim(out), '\n', { plain = true }) or {}
    for k, s in ipairs(batch) do
      if ids[k] == s.old_id then by_path[s.row.path] = nil end
    end
  end
end

-- The changed files of a review in `mode` ('worktree', 'staged' or
-- 'branch'), against the commit `base` (nil in a repository with no
-- commits). Returns rows sorted by path:
--   path      relative to the top folder, on the new side
--   old_path  the path before a rename, else nil
--   status    'added', 'modified', 'deleted' or 'renamed'
--   binary    true when git calls the file binary and either side has a
--             NUL byte in its first 8,000 bytes: an attribute such as
--             `-diff` cannot hide a text file, though one that forces the
--             diff on (`diff`) still shows a binary file as text
--   note      'submodule', 'nested repository' or, in staged mode,
--             'merge conflict' for rows shown without a diff, else nil
-- Returns nil and git's message if git fails.
function M.changed_files(top, mode, base, wait)
  local tree, err = base, nil
  if not tree then
    tree, err = M.empty_tree(top, wait)
    if not tree then return nil, err end
  end

  -- --raw gives the status, the file modes and the full ids; the mode tells
  -- a submodule.
  local raw
  raw, err = git(top, diff_args(mode, tree, { '--raw', '-z', '--no-abbrev', '--find-renames' }), wait)
  if not raw then return nil, err end
  -- --numstat prints '-' for the line counts of a binary file.
  local numstat
  numstat, err = git(top, diff_args(mode, tree, { '--numstat', '-z', '--find-renames' }), wait)
  if not numstat then return nil, err end

  local by_path, order, suspects = {}, {}, {}
  local function add(row)
    if not by_path[row.path] then table.insert(order, row.path) end
    by_path[row.path] = row
  end

  -- --raw -z: ":<old mode> <new mode> <old id> <new id> <status>" NUL
  -- <path> NUL, and for a rename a second path, the new one.
  local f = fields(raw)
  local i = 1
  while i <= #f do
    local old_mode, new_mode, old_id, new_id, letter =
      f[i]:match('^:(%d+) (%d+) (%x+) (%x+) (%a)')
    if not letter then return nil, 'unexpected output from git diff --raw: ' .. f[i] end
    local row = { status = STATUS[letter] or 'modified', binary = false }
    if letter == 'R' or letter == 'C' then
      row.old_path, row.path = f[i + 1], f[i + 2]
      i = i + 3
    else
      row.path = f[i + 1]
      i = i + 2
    end
    if old_mode == SUBMODULE or new_mode == SUBMODULE then
      row.note = 'submodule'
    elseif letter == 'U' and mode == 'staged' then
      -- An unmerged file has no staged copy, so no new side to show.
      row.note = 'merge conflict'
    elseif letter == 'M' and mode ~= 'staged' and old_mode == new_mode
      and new_id:match('^0+$') then
      table.insert(suspects, { row = row, old_id = old_id })
    end
    add(row)
  end

  -- Whether a row's new or old side looks binary, by git's own test on the
  -- contents. Asked only of rows git called binary: an attribute such as
  -- `-diff` makes git call a text file binary, which would hide its edit.
  local function either_side_binary(row)
    if row.status ~= 'deleted' then
      if mode == 'staged' then
        local binary, stopped = blob_looks_binary(top, ':0:' .. row.path, wait)
        if binary or stopped then return binary, stopped end
      elseif looks_binary(top .. '/' .. row.path) then
        return true
      end
    end
    if row.status == 'added' or not base then return false end
    return blob_looks_binary(top, base .. ':' .. (row.old_path or row.path), wait)
  end

  -- --numstat -z: "<added>\t<deleted>\t<path>" NUL, and for a rename
  -- "<added>\t<deleted>\t" NUL <old path> NUL <new path> NUL. The counts
  -- of a binary file are '-'.
  local counts = {}
  f = fields(numstat)
  i = 1
  while i <= #f do
    local added, deleted, path = f[i]:match('^([%d-]+)\t([%d-]+)\t(.*)$')
    if path == '' then
      path = f[i + 2]
      i = i + 3
    else
      i = i + 1
    end
    if path then counts[path] = { added = added, deleted = deleted } end
  end

  err = drop_unchanged(top, suspects, counts, by_path, wait)
  if err then return nil, err end
  for path, c in pairs(counts) do
    local row = by_path[path]
    if c.added == '-' and row and not row.note then
      row.binary, err = either_side_binary(row)
      if err then return nil, err end
    end
  end

  -- Untracked files, in the modes whose new side is the disk. Ignored ones
  -- never appear: --exclude-standard applies .gitignore files,
  -- .git/info/exclude and the user's global excludes file. The sessions'
  -- own folder is left out too, whatever its .gitignore holds.
  if mode ~= 'staged' then
    local others
    others, err = git(top, {
      'ls-files', '--others', '--exclude-standard', '--exclude=/.agent-review/', '-z',
    }, wait)
    if not others then return nil, err end
    for _, path in ipairs(fields(others)) do
      local nested = path:sub(-1) == '/'
      if nested then path = path:sub(1, -2) end
      local tracked = by_path[path]
      if tracked and tracked.status == 'deleted' then
        -- Removed from the index but still on disk (git rm --cached): one
        -- row, the old side from the base commit, the new side from disk.
        tracked.status = 'modified'
        tracked.binary = tracked.binary or looks_binary(top .. '/' .. path)
      elseif not tracked then
        add({
          path = path,
          status = 'added',
          binary = not nested and looks_binary(top .. '/' .. path),
          note = nested and 'nested repository' or nil,
        })
      end
    end
  end

  table.sort(order)
  local list = {}
  -- by_path no longer holds a row drop_unchanged removed.
  for _, path in ipairs(order) do table.insert(list, by_path[path]) end
  return list
end

-- The lines of `path` in the commit `base`, the old side, and true when the
-- last one has no newline. A repository with no commits (base nil) has no
-- lines. Returns nil and git's message when it fails: an added file, which
-- the commit does not hold, is not asked for.
function M.old_lines(top, base, path)
  if not base then return {} end
  local out, err = git(top, { 'cat-file', 'blob', base .. ':' .. path })
  if not out then return nil, err end
  return lines(out)
end

-- The lines of the staged copy of `path`, the new side in staged mode, and
-- true when the last one has no newline. Returns nil and git's message when
-- there is none: the index does not hold the file, or holds it in a conflict
-- or as a submodule.
function M.staged_lines(top, path)
  -- ':0:' names stage 0 explicitly: a path such as '1:notes.txt' after a
  -- bare ':' would be read as stage 1 of 'notes.txt'.
  local out, err = git(top, { 'cat-file', 'blob', ':0:' .. path })
  if not out then return nil, err end
  return lines(out)
end

-- The full path of the index file of the repository `top`: in a linked
-- worktree it is not .git/index. git gives it from the folder it ran in, the
-- top folder (`--path-format=absolute` needs git 2.31). Returns nil and
-- git's message when it fails.
function M.index_path(top)
  local out, err = git(top, { 'rev-parse', '--git-path', 'index' })
  if not out then return nil, err end
  local path = out:gsub('\n$', '')
  if path:sub(1, 1) ~= '/' then path = top .. '/' .. path end
  return path
end

-- The lines of the file `path` on disk, the new side in the other modes. Only
-- a regular file is read, and no link in its place; the folders before it may
-- be links or '..', so the caller checks the path. Returns nil and the reason
-- when it cannot be read.
function M.disk_lines(top, path)
  local full = top .. '/' .. path
  local text, err = files.read(full)
  if not text then return nil, err or (full .. ' is missing') end
  return (lines(text))
end

return M
