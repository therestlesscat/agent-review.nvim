-- The agent's replies, replies/<comment id>.json in the folder of a session.
local anchor = require('agent_review.anchor')
local files = require('agent_review.files')
local git = require('agent_review.git')

local M = {}

local VERSION = 1

-- The verdicts a reply to each kind of comment can have, and how they are
-- named to the agent.
local VERDICTS = {
  change = { fixed = true, refused = true, ['anchor-lost'] = true, names = 'fixed, refused or anchor-lost' },
  question = { answered = true, refused = true, ['anchor-lost'] = true, names = 'answered, refused or anchor-lost' },
}

-- The reply to the comment `id` of the session in `dir`. Returns nil when
-- there is none, and nil and the reason when it cannot be read.
function M.load(dir, id)
  local ok, err = files.real_dir(dir .. '/replies')
  if not ok then return nil, err end
  local path = ('%s/replies/%s.json'):format(dir, id)
  local reply
  reply, err = files.read_json(path, VERSION)
  if not reply then return nil, err end
  if type(reply.verdict) ~= 'string' or type(reply.body) ~= 'string' then
    return nil, path .. ' is damaged: no verdict or no text'
  end
  -- A reply written by hand may hold anything here. What reads a reply finds a
  -- list of names, without asking.
  local names = vim.islist(reply.files) and reply.files or {}
  reply.files = vim.tbl_filter(function(name) return type(name) == 'string' end, names)
  return reply
end

-- `path`, which is absolute or from the top folder `top`, as a path from the
-- real top folder. Links in the folders before its last part are followed, as
-- far as those folders exist and can be looked into; the last part may be a
-- link that is itself meant. Nothing needs to be there. Returns nil and what
-- to say for a path that leads out of the repository (`outside`) or does not
-- say where it leads.
function M.from_top(top, path, outside)
  local unclear = ': give the path from the top of the repository'
  local function parts_of(text)
    return vim.tbl_filter(function(part) return part ~= '' and part ~= '.' end, vim.split(text, '/', { plain = true }))
  end
  local folders = parts_of(path)
  local last = table.remove(folders)
  if not last or last == '..' then return nil, unclear end
  if path:sub(1, 1) ~= '/' then folders = vim.list_extend(parts_of(top), folders) end

  local rest, real = { last }, nil
  while true do
    local folder = '/' .. table.concat(folders, '/')
    real = vim.uv.fs_realpath(folder)
    if real then break end
    -- A link to nothing or to itself.
    if vim.uv.fs_lstat(folder) then return nil, unclear end
    -- Where '..' leads from a folder that is not there is not known.
    if folders[#folders] == '..' then return nil, unclear end
    table.insert(rest, 1, table.remove(folders))
  end

  local whole = real:gsub('/$', '') .. '/' .. table.concat(rest, '/')
  local root = vim.uv.fs_realpath(top):gsub('/$', '') .. '/'
  if not vim.startswith(whole, root) then return nil, ' is outside the repository; ' .. outside end
  return whole:sub(#root + 1)
end

-- The location that `at`, the value of --at, names in the repository `top`:
-- lines of the new side in this `mode`, and the fingerprint of the file they
-- were counted in. Returns nil and the reason when it names none.
local function location(top, mode, at)
  local function bad(what) return nil, ('--at %s%s'):format(at, what) end
  local path, first, last = at:match('^(.+):(%d+)%-(%d+)$')
  if not path then
    path, first = at:match('^(.+):(%d+)$')
    last = first
  end
  local line, line_end = tonumber(first), tonumber(last)
  if not path or line < 1 or line > line_end then
    return bad(': it is <path>:<line> or <path>:<first>-<last>, and the lines count from 1')
  end
  local err
  path, err = M.from_top(top, path, 'leave it out')
  if not path then return bad(err) end

  local lines
  if mode == 'staged' then
    lines = git.staged_lines(top, path)
    if not lines then
      return bad(': git has no staged copy of it; stage it if you changed it for this comment, else leave --at out')
    end
  else
    lines, err = git.disk_lines(top, path)
    if not lines then return bad(': ' .. err) end
  end
  if line_end > #lines then return bad((': the file has %d lines'):format(#lines)) end
  return { path = path, line = line, line_end = line_end, fingerprint = anchor.fingerprint(lines) }
end

-- The reply to `comment`, as it was sent, in the repository `top`. `given` is
-- what the agent gave: `verdict`, `text`, `files` (a list of paths) and `at`.
-- `mode` is the session's, and needed for `at` only. Returns nil and the
-- reason, which the agent reads, when it is refused.
function M.check(top, mode, comment, given)
  local verdicts = VERDICTS[comment.kind]
  if verdicts[given.verdict] ~= true then
    return nil, ('%s is a %s: its verdict is %s'):format(comment.id, comment.kind, verdicts.names)
  end
  -- Without the white space at its end: a heredoc adds a newline.
  local body = given.text:match('^(.*%S)')
  if not body then return nil, 'the reply has no text; it comes on standard input' end
  local reply = { comment = comment.id, verdict = given.verdict, body = body, files = {} }
  for i, path in ipairs(given.files) do
    local err
    reply.files[i], err = M.from_top(top, path, 'name it in the text instead')
    if err then return nil, ('--file %s%s'):format(path, err) end
  end
  if given.at then
    if given.verdict == 'anchor-lost' then
      return nil, 'anchor-lost says that the lines were not found; leave --at out'
    end
    local err
    reply.location, err = location(top, mode, given.at)
    if err then return nil, err end
  end
  return reply
end

-- Writes `reply`, as check returns it, in the folder of a session, in place
-- of an earlier one to the same comment. Returns true, or nil and the reason.
function M.write(dir, reply)
  local root = dir .. '/replies'
  local ok, err, name = vim.uv.fs_mkdir(root, 493) -- 0755
  if not ok and name ~= 'EEXIST' then return nil, err end
  ok, err = files.real_dir(root)
  if not ok then return nil, err or (root .. ' was removed') end
  return files.write_atomic(('%s/%s.json'):format(root, reply.comment), vim.json.encode({
    version = VERSION,
    comment = reply.comment,
    verdict = reply.verdict,
    body = reply.body,
    files = reply.files,
    location = reply.location or vim.NIL,
    at = os.date('!%Y-%m-%dT%H:%M:%SZ'),
  }) .. '\n')
end

return M
