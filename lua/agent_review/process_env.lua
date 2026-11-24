-- The environment of a command run with vim.system's `clear_env`, which
-- gives the command the variables passed to it and no others.
local M = {}

-- Returns what `env` must be in vim.system, together with
-- `clear_env = true`, for the command to get exactly the variables in
-- `vars`, a table of names to string values.
--
-- Before 0.11.3, Neovim passed that field on as it was to uv.spawn, which
-- reads a list of "NAME=value" strings and finds none in a table of names:
-- the command got an empty environment. From 0.11.3 on it makes that list
-- itself, and a list given to it comes out as variables named "1", "2"...
-- A development build from before the change counts as 0.11.3 or later by
-- its version number, and still gives an empty environment.
--
-- This can go, with `vars` passed as it is, once 0.11.3 is the oldest
-- Neovim supported.
function M.exact(vars)
  if vim.fn.has('nvim-0.11.3') == 1 then return vars end
  local names = vim.tbl_keys(vars)
  return vim.tbl_map(function(name) return name .. '=' .. vars[name] end, names)
end

return M
