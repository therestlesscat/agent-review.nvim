-- The version of agent-review, and the check for the oldest Neovim it runs
-- on. Used by both the plugin and the command-line tool, so this file must
-- itself load on any Neovim, however old.
local M = {}

-- A release is tagged v<version> on main; a version on rc that no tag names
-- is a development build.
M.version = '0.12.67'

-- Returns nil when the running Neovim is 0.10 or later. Otherwise returns
-- the reason it is not enough, naming it as `name`.
function M.check_nvim(name)
  local v = vim.version()
  if v.major > 0 or v.minor >= 10 then return nil end
  return ('agent-review needs Neovim 0.10 or later, but %s is %d.%d.%d'):format(name, v.major, v.minor, v.patch)
end

-- The oldest tool this plugin works with. It is set to the version of the
-- change when a tool before it could not work with what this plugin writes.
-- 0.1.0-dev.4 is the first that hands the agent the final comment.
M.OLDEST_TOOL = '0.1.0-dev.4'

local function parse(v) return vim.version.parse((v:gsub('%+.*$', '')), { strict = true }) end

-- What the user should know when the review `data` (its session.json) was
-- started by a copy of the tool at another version than this Neovim's
-- plugin: both versions, and which side to update. nil when they are the
-- same, or when the review does not say which tool started it. The version is
-- parsed strictly: on Neovim 0.10.0 the plain parse throws on a text it cannot
-- read, where the strict one returns nil, and an agent can write
-- session.json. A build after a + is left out first: it says nothing of the
-- order, and the strict parse reads none after a version with no -label.
function M.notice(data)
  -- Here, not at the top: this file must load alone (see above).
  local sides = require('agent_review.ui.sides')
  local tool = type(data) == 'table' and data.tool or nil
  local theirs = type(tool) == 'table' and tool.version or nil
  if type(theirs) ~= 'string' then return nil end
  local own = require('agent_review.version').version
  local a, b = parse(theirs), parse(own)
  local order = a and b and vim.version.cmp(a, b)
  if order == 0 then return nil end
  local what = order == 1 and 'update the plugin in Neovim'
    or order == -1 and "update the agent's plugin (README, Updating)"
    or 'update the older one (README, Updating)'
  return ('the agent runs %s, this Neovim %s: %s'):format(sides.printable(theirs), own, what)
end

-- Why this Neovim does not open the review whose session.json is `data`:
-- `newer` when its format is too new for this plugin, or else when the tool
-- that started it is older than OLDEST_TOOL. What to do comes first, as a
-- message may be cut. nil when neither is so, or the review does not say
-- which tool started it.
function M.refusal(data, newer)
  local tool = type(data.tool) == 'table' and data.tool.version or nil
  if type(tool) ~= 'string' then return nil end
  local theirs = parse(tool)
  if not newer and not (theirs and vim.version.lt(theirs, parse(M.OLDEST_TOOL))) then return nil end
  return ('%s and start a new review: %s started this one, and this Neovim has %s'):format(
    newer and 'update the plugin in Neovim, restart Neovim' or "update the agent's plugin (README, Updating)",
    require('agent_review.ui.sides').printable(tool), M.version)
end

return M
