-- Review sessions: one folder each, in .agent-review/ at the top of the
-- reviewed repository, named by its start time in UTC, so that the newest
-- can be told by its name whatever the time zone.
local events = require('agent_review.events')
local files = require('agent_review.files')
local git = require('agent_review.git')

local M = {}

-- The version of session.json, comments.json and closed. It is raised when a
-- plugin before the change could not work with a review that this tool starts,
-- whichever file, command or call the change is in: every plugin refuses to
-- open a review whose session.json has a newer one. The reverse, a tool that
-- could not work with this plugin, is OLDEST_TOOL in version.lua.
local VERSION = 1

local MODES = { worktree = true, staged = true, branch = true }

local function root(top) return top .. '/.agent-review' end

local function utc(time) return os.date('!%Y-%m-%dT%H:%M:%SZ', time) end

-- The start time and the number in a session id, such as 20261121-101530
-- and 1, or 2 for 20261121-101530-2; nil for anything else. A session is
-- only looked for under a name of this form, so an id cannot lead out of
-- .agent-review/.
local function parse_id(id)
  local stamp, rest = id:match('^(%d%d%d%d%d%d%d%d%-%d%d%d%d%d%d)(.*)$')
  if not stamp then return nil end
  if rest == '' then return stamp, 1 end
  local n = rest:match('^%-(%d+)$')
  if n then return stamp, tonumber(n) end
end

-- Whether `text` has the form of a session id.
function M.is_id(text) return parse_id(text) ~= nil end

local function newer(a, b)
  local a_stamp, a_n = parse_id(a)
  local b_stamp, b_n = parse_id(b)
  if a_stamp ~= b_stamp then return a_stamp > b_stamp end
  return a_n > b_n
end

-- Whether there is something at `path`, and its type; a symlink is one of
-- its own. Returns nil and the reason when that cannot be told.
local function type_at(path)
  local stat, err, name = vim.uv.fs_lstat(path)
  if stat then return stat.type end
  if name == 'ENOENT' then return 'nothing' end
  return nil, err
end

-- Whether `top` has an .agent-review/ folder. Returns nil and the reason
-- when something else is there, or git cannot say whether it tracks it. A
-- symlink is refused: what is read and written there must stay inside the
-- repository. A folder that git tracks is refused too: ours is not tracked,
-- and one that came with a clone or a branch could pass for a review of the
-- user. That reason names no tracked file, as a name can hold a line break,
-- and is written for the agent too.
local function has_root(top)
  local tracked, err = git.tracks(top, '.agent-review')
  if tracked == nil then return nil, err end
  if tracked then
    return nil, ('git tracks files in %s, so they may have come with the repository and not be a '
      .. 'review of yours. Ask the user: leave the branch that brings them, or take those files out of git and '
      .. 'off the disk. Reviews of the user may be in the same folder, so do not delete it whole.'):format(root(top))
  end
  local kind
  kind, err = type_at(root(top))
  if not kind then return nil, err end
  if kind == 'nothing' then return false end
  if kind ~= 'directory' then return nil, root(top) .. ' is not a folder' end
  return true
end

-- Makes .agent-review/ in `top`, with the .gitignore that keeps it and
-- itself out of git.
local function make_root(top)
  local dir = root(top)
  local ok, err, name = vim.uv.fs_mkdir(dir, 493) -- 0755
  if not ok and name ~= 'EEXIST' then return nil, err end
  ok, err = has_root(top)
  if not ok then return nil, err or (dir .. ' was removed') end
  if vim.uv.fs_lstat(dir .. '/.gitignore') then return true end
  return files.write_atomic(dir .. '/.gitignore', '*\n')
end

-- Makes a folder for a new session and returns its id. mkdir fails on a
-- folder that exists, so two sessions started in the same second get two.
local function make_dir(top, time)
  local stamp = os.date('!%Y%m%d-%H%M%S', time)
  local id, n = stamp, 1
  while true do
    local ok, err, name = vim.uv.fs_mkdir(root(top) .. '/' .. id, 493)
    if ok then return id end
    if name ~= 'EEXIST' then return nil, err end
    n = n + 1
    id = stamp .. '-' .. n
  end
end

-- Marks the session in `dir` as replaced by a newer one. Returns true, or
-- nil and the reason.
function M.close(dir)
  return files.write_atomic(dir .. '/closed', vim.json.encode({
    version = VERSION,
    at = utc(os.time()),
  }) .. '\n')
end

-- Creates a session in the repository `top` and returns its id, or nil and
-- the reason. `opts`: `mode`, `base_ref`, `base_commit`, `head_commit`,
-- `files` (the rows of git.changed_files), `tool` (the `version` and `path`
-- of the copy of the tool that starts it, when the tool does, and `on_path`,
-- true when its PATH finds that copy) and `replaces`, the folders of
-- the sessions it closes. They are closed last, and on a failure the new
-- session and those marks are removed again, so they stay open. Removing
-- needs no space on the disk.
function M.create(top, opts)
  local ok, err = make_root(top)
  if not ok then return nil, err end
  local time = os.time()
  local id
  id, err = make_dir(top, time)
  if not id then return nil, err end
  local dir = root(top) .. '/' .. id

  local marks = {}
  local function failed(reason)
    for _, mark in ipairs(marks) do vim.uv.fs_unlink(mark) end
    vim.uv.fs_unlink(dir .. '/session.json')
    vim.uv.fs_rmdir(dir)
    return nil, reason
  end
  local function or_null(value)
    if value == nil then return vim.NIL end
    return value
  end
  ok, err = files.write_atomic(dir .. '/session.json', vim.json.encode({
    version = VERSION,
    id = id,
    created = utc(time),
    repo = top,
    mode = opts.mode,
    base_ref = or_null(opts.base_ref),
    base_commit = or_null(opts.base_commit),
    head_commit = or_null(opts.head_commit),
    tool = opts.tool,
    files = opts.files,
  }) .. '\n')
  if not ok then return failed(err) end
  for _, old in ipairs(opts.replaces or {}) do
    local mark = old .. '/closed'
    local kind
    kind, err = type_at(mark)
    if not kind then return failed(err) end
    -- One that another start closed meanwhile is not this one's to undo.
    if kind == 'nothing' then
      ok, err = M.close(old)
      if not ok then return failed(err) end
      table.insert(marks, mark)
    end
  end
  return id
end

-- Whether `id` is a session of `top`: a real folder, not a link, with
-- something named session.json in it. One without is a start that was cut
-- short. Returns nil and the reason when that cannot be told.
local function is_session(top, id)
  if not parse_id(id) then return false end
  local dir = root(top) .. '/' .. id
  local kind, err = type_at(dir)
  if not kind then return nil, err end
  if kind ~= 'directory' then return false end
  kind, err = type_at(dir .. '/session.json')
  if not kind then return nil, err end
  return kind ~= 'nothing'
end

-- The sessions of the repository `top`, newest first: `id` and `dir`, and
-- an `error` when one cannot be looked into. Returns nil and the reason when
-- .agent-review/ cannot be read.
local function sessions(top)
  local list = {}
  local ok, err = has_root(top)
  if err then return nil, err end
  if not ok then return list end
  local handle
  handle, err = vim.uv.fs_scandir(root(top))
  if not handle then return nil, err end
  for id in function() return vim.uv.fs_scandir_next(handle) end do
    ok, err = is_session(top, id)
    if ok or err then
      table.insert(list, { id = id, dir = root(top) .. '/' .. id, error = err })
    end
  end
  table.sort(list, function(a, b) return newer(a.id, b.id) end)
  return list
end

-- The folder of the session `id` of the repository `top`, or of the newest
-- one when `id` is nil. Returns nil and the reason when there is none.
function M.resolve(top, id)
  local ok, err = has_root(top)
  if err then return nil, err end
  if not id then
    local list
    list, err = sessions(top)
    if not list then return nil, err end
    if not list[1] then return nil, 'no review session in ' .. top end
    if list[1].error then return nil, list[1].error end
    return list[1].dir
  end
  ok, err = is_session(top, id)
  if err then return nil, err end
  if not ok then return nil, ("no review session '%s' in %s"):format(id, top) end
  return root(top) .. '/' .. id
end

-- Whether `id` is the full id of a commit, in SHA-1 or SHA-256.
local function is_commit(id)
  return type(id) == 'string' and (#id == 40 or #id == 64) and id:find('^%x+$') ~= nil
end

-- The contents of session.json in `dir`, or nil and the reason. base_commit
-- goes into git commands, and an agent can write the file: one that is an
-- option could make git write somewhere. Of one that is too new, what it
-- holds is the third value, as read_json gives it.
function M.load(dir)
  local path = dir .. '/session.json'
  local session, err, newer = files.read_json(path, VERSION)
  if not session then return nil, err or (path .. ' is missing'), newer end
  if not MODES[session.mode] then return nil, path .. ' is damaged: no mode' end
  for _, field in ipairs({ 'base_commit', 'head_commit' }) do
    if session[field] ~= nil and not is_commit(session[field]) then
      return nil, ('%s is damaged: no valid %s'):format(path, field)
    end
  end
  if session.base_ref ~= nil and type(session.base_ref) ~= 'string' then
    return nil, path .. ' is damaged: no valid base_ref'
  end
  return session
end

-- The repository the review in `dir` was started in, as `data`, its
-- session.json, says, when that is another folder here that holds the review
-- too: `dir` is then in a copy of it, and the agent waits in the original. A
-- repository that is not here is not: an agent in a container names it by the
-- path it has there.
function M.original(dir, data)
  -- A path is cut at a NUL byte, and would name another folder.
  if type(data.repo) ~= 'string' or data.repo:find('%z') then return nil end
  local first = root(data.repo) .. '/' .. vim.fs.basename(dir)
  if not vim.uv.fs_stat(first .. '/session.json') then return nil end
  local own, there = vim.uv.fs_stat(dir), vim.uv.fs_stat(first)
  -- Not by path: on a Windows drive one folder has several, by letter case.
  if own and there and (own.ino ~= there.ino or own.dev ~= there.dev) then return data.repo end
end

-- Whether the event log in `dir` holds the finish event.
local function finished(dir)
  local list, _, err = events.read(dir)
  for _, event in ipairs(list or {}) do
    if event.type == 'finish' then return true end
  end
  if err then return nil, err end
  return false
end

-- The state of the session in `dir`: 'closed' when a newer session replaced
-- it, 'finished' by the reviewer, or 'open', however long nobody touched it.
-- Returns nil and the reason when its files cannot be read.
function M.state(dir)
  local closed, err = type_at(dir .. '/closed')
  if not closed then return nil, err end
  if closed ~= 'nothing' then return 'closed' end
  local done
  done, err = finished(dir)
  if err then return nil, err end
  if done then return 'finished' end
  local started
  started, err = vim.uv.fs_lstat(dir .. '/session.json')
  if not started then return nil, err end
  return 'open'
end

-- Why the review in `dir` is not opened, as version.refusal says it, given
-- what load returned of it. One that is over needs no agent, and opens
-- read-only whatever tool started it.
function M.refusal(dir, data, newer)
  local version = require('agent_review.version')
  if newer then return version.refusal(newer, true) end
  local why = data and version.refusal(data)
  -- Its state only then: reading it reads the whole event log.
  if not why then return nil end
  local state = M.state(dir)
  if state == 'finished' or state == 'closed' then return nil end
  return why
end

-- The sessions of the repository `top`, newest first: `id`, `dir` and
-- `state`, or an `error` in place of the state. Nothing is read of a
-- session but what decides its state, so one that is too new or too damaged
-- to show still has one. Returns nil and the reason when .agent-review/
-- cannot be read.
function M.states(top)
  local list, err = sessions(top)
  if not list then return nil, err end
  for _, row in ipairs(list) do
    if not row.error then row.state, row.error = M.state(row.dir) end
  end
  return list
end

-- The mode of the session in `dir` and the number of its comments, or nil
-- and the reason.
local function details(dir)
  local session, err = M.load(dir)
  if not session then return nil, err end
  local path = dir .. '/comments.json'
  local comments
  comments, err = files.read_json(path, VERSION)
  if err then return nil, err end
  if not comments then return session.mode, 0 end
  if not vim.islist(comments.comments) then return nil, path .. ' is damaged: no list of comments' end
  return session.mode, #comments.comments
end

-- The same as states, with the `mode` and the number of `comments` of each
-- session, or an `error` when they cannot be read.
function M.list(top)
  local list, err = M.states(top)
  if not list then return nil, err end
  for _, row in ipairs(list) do
    if not row.error then
      local mode, comments = details(row.dir)
      if mode then
        row.mode, row.comments = mode, comments
      else
        row.error = comments
      end
    end
  end
  return list
end

return M
