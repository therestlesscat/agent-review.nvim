-- Defines :AgentReview. Nothing else is loaded until the command is used.
if vim.g.loaded_agent_review then return end
vim.g.loaded_agent_review = true

vim.api.nvim_create_user_command('AgentReview', function()
  local too_old = require('agent_review.version').check_nvim('this Neovim')
  if too_old then
    vim.notify(too_old, vim.log.levels.ERROR)
    return
  end
  -- Sessions do not exist yet, so there is never one to open.
  vim.notify('agent-review: no review session to open', vim.log.levels.WARN)
end, { nargs = '*', bang = true, desc = 'Review what a coding agent changed' })
