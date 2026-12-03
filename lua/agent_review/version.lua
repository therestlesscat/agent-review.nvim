-- The version of agent-review, and the check for the oldest Neovim it runs
-- on. Used by both the plugin and the command-line tool, so this file must
-- itself load on any Neovim, however old.
local M = {}

-- Nothing is tagged before v1 is done; "-dev" marks an untagged build.
M.version = '0.1.0-dev.17'

-- Returns nil when the running Neovim is 0.10 or later. Otherwise returns
-- the reason it is not enough, naming it as `name`.
function M.check_nvim(name)
  local v = vim.version()
  if v.major > 0 or v.minor >= 10 then return nil end
  return ('agent-review needs Neovim 0.10 or later, but %s is %d.%d.%d'):format(name, v.major, v.minor, v.patch)
end

return M
