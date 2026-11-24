-- The agent's replies, replies/<comment id>.json in the folder of a session.
local files = require('agent_review.files')

local M = {}

local VERSION = 1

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
  return reply
end

return M
