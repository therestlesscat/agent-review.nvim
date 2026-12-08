-- The version of agent-review, and the check for the oldest Neovim it runs
-- on. Used by both the plugin and the command-line tool, so this file must
-- itself load on any Neovim, however old.
local M = {}

-- Nothing is tagged before v1 is done; "-dev" marks an untagged build.
M.version = '0.1.0-dev.38'

-- Returns nil when the running Neovim is 0.10 or later. Otherwise returns
-- the reason it is not enough, naming it as `name`.
function M.check_nvim(name)
  local v = vim.version()
  if v.major > 0 or v.minor >= 10 then return nil end
  return ('agent-review needs Neovim 0.10 or later, but %s is %d.%d.%d'):format(name, v.major, v.minor, v.patch)
end

-- What the user should know when the review `data` (its session.json) was
-- started by a copy of the tool at another version than this Neovim's
-- plugin: both versions, and which side to update. nil when they are the
-- same, or when the review does not say which tool started it. The version is
-- parsed strictly: on Neovim 0.10.0 the plain parse throws on a text it cannot
-- read, where the strict one returns nil, and an agent can write
-- session.json.
function M.notice(data)
  -- Here, not at the top: this file must load alone (see above).
  local sides = require('agent_review.ui.sides')
  local tool = type(data) == 'table' and data.tool or nil
  local theirs = type(tool) == 'table' and tool.version or nil
  if type(theirs) ~= 'string' then return nil end
  local own = require('agent_review.version').version
  local a, b = vim.version.parse(theirs, { strict = true }), vim.version.parse(own, { strict = true })
  local order = a and b and vim.version.cmp(a, b)
  if order == 0 then return nil end
  local what = order == 1 and 'update the plugin in Neovim'
    or order == -1 and "update the agent's plugin (README, Updating)"
    or 'update the older one (README, Updating)'
  return ('the agent runs %s, this Neovim %s: %s'):format(sides.printable(theirs), own, what)
end

return M
