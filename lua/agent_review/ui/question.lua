-- The questions the plugin asks with Neovim's confirm().
local M = {}

-- Asks `msg` with `buttons`, `default` chosen by Enter, as confirm() does, and
-- returns the number of the button pressed, or 0 for Esc. The message ends in
-- a line break, so that noice.nvim draws it apart from its buttons. Called
-- from Lua, confirm() throws on Ctrl-C where Esc returns 0: Ctrl-C answers 0
-- too. Any other error is raised again. confirm() is looked up at each call,
-- as tests replace it.
function M.confirm(msg, buttons, default)
  local ok, choice = pcall(vim.fn.confirm, msg .. '\n', buttons, default)
  if ok then return choice end
  if choice == 'Keyboard interrupt' then return 0 end
  error(choice, 0)
end

return M
