-- Defines :AgentReview. Nothing else is loaded until the command is used.
if vim.g.loaded_agent_review then return end
vim.g.loaded_agent_review = true

vim.api.nvim_create_user_command('AgentReview', function(cmd)
  local too_old = require('agent_review.version').check_nvim('this Neovim')
  if too_old then
    vim.notify(too_old, vim.log.levels.ERROR)
    return
  end
  require('agent_review.command').run(cmd.fargs, cmd.bang)
end, { nargs = '*', bang = true, desc = 'Review what a coding agent changed' })
