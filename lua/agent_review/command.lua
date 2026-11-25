-- The command :AgentReview.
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

return M
