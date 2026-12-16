-- Start-up file of the Neovim that runs the tests (tests/run): mini.test,
-- and the plugin's own folder so tests can require its modules. Commands
-- and child Neovims under test get the plugin by their own means.
vim.opt.runtimepath:prepend(vim.fn.getcwd() .. '/deps/mini.test')
vim.opt.runtimepath:prepend(vim.fn.getcwd())
require('mini.test').setup()

-- tests/run splits a file's cases over several Neovims: this one runs every
-- `shares`-th case, from case `share` on. At its end it writes the names of
-- the cases it ran and of those that failed, and the first share those of all
-- the file's cases, which tests/run compares. A case with a note asks for the
-- output to be shown.
local part = vim.env.AGENT_REVIEW_TEST_PART
local share, shares = tonumber(vim.env.AGENT_REVIEW_TEST_SHARE), tonumber(vim.env.AGENT_REVIEW_TEST_SHARES)
local all, name_of = {}, {}
MiniTest.config.collect.filter_cases = function(case)
  local args = #case.args > 0 and ' ' .. vim.inspect(case.args) or ''
  name_of[case] = (table.concat(case.desc, ' | ') .. args):gsub('%c', ' ')
  table.insert(all, name_of[case])
  return (#all - share) % shares == 0
end
vim.api.nvim_create_autocmd('VimLeavePre', {
  callback = function()
    -- tests/run takes a Neovim that wrote nothing for one that ended early.
    if #all == 0 then return end
    local ran, failed = {}, {}
    for _, case in ipairs(MiniTest.current.all_cases or {}) do
      local state = case.exec and case.exec.state or ''
      if state:find('^Pass') or state:find('^Fail') then table.insert(ran, name_of[case]) end
      if state:find('^Fail') then table.insert(failed, name_of[case]) end
      if state:find('notes') then vim.fn.writefile({}, part .. '.show') end
    end
    if share == 1 then vim.fn.writefile(all, part .. '.has') end
    vim.fn.writefile(failed, part .. '.failed')
    vim.fn.writefile(ran, part .. '.ran')
  end,
})
