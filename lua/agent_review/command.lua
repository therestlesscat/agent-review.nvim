-- The command :AgentReview.
local git = require('agent_review.git')
local layout = require('agent_review.ui.layout')
local session = require('agent_review.session')
local sides = require('agent_review.ui.sides')

local M = {}

local USAGE = 'use :AgentReview open [id] [repository], :AgentReview close or :AgentReview refresh'

-- What the words `args` after :AgentReview ask for: the `action`, the `id` and
-- `repo` of open, and whether a ! `force`s it. Returns nil and the reason for
-- anything else.
function M.parse(args, bang)
  local action = args[1]
  if not action then return nil, USAGE end
  -- As the user writes it, :AgentReview open!; Neovim gives the command a !
  -- only right after its name.
  if action == 'open!' then action, bang = 'open', true end
  if action ~= 'open' and action ~= 'close' and action ~= 'refresh' then
    return nil, ("there is no '%s': %s"):format(sides.printable(action), USAGE)
  end
  local out = { action = action, force = bang or false }
  if action ~= 'open' then
    if bang then return nil, 'only open takes a !' end
    if args[2] then return nil, action .. ' takes no more words' end
    return out
  end
  local n = 2
  if args[n] and session.is_id(args[n]) then
    out.id = args[n]
    n = n + 1
  end
  out.repo = args[n]
  if args[n + 1] then
    return nil, 'open takes an id and a repository; a space in its path is written "\\ "'
  end
  return out
end

-- Opens the review `id` of the repository at `repo`, or the newest open one of
-- the repository of the current folder. Returns true, or nil and the reason.
local function open(id, repo, force)
  -- Full, so that a ~ is a home folder.
  local top, err = git.toplevel(repo and vim.fn.fnamemodify(repo, ':p') or vim.fn.getcwd())
  if not top then return nil, err end
  local dir
  if id then dir, err = session.resolve(top, id) else dir, err = session.newest_open(top) end
  if not dir then return nil, err end
  return layout.open(top, dir, force)
end

local function run(args, bang)
  local words, err = M.parse(args, bang)
  if not words then return nil, err end
  if words.action == 'open' then return open(words.id, words.repo, words.force) end
  local review = layout.current()
  if not review then return nil, 'no review in this tab' end
  if words.action == 'refresh' then return layout.refresh(review) end
  layout.close(review)
  return true
end

-- Does what :AgentReview was asked for, and says why when it could not: the
-- first line, as git may have more to say than a message should hold.
function M.run(args, bang)
  local called, ok, err = pcall(run, args, bang)
  if called and ok then return end
  local message = tostring(called and err or ok):match('^[^\n]*')
  vim.notify('agent-review: ' .. sides.printable(message), vim.log.levels.ERROR)
end

return M
