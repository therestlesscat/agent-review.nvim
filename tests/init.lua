-- Start-up file of the Neovim that runs the tests (tests/run): mini.test,
-- and the plugin's own folder so tests can require its modules. Commands
-- and child Neovims under test get the plugin by their own means.
vim.opt.runtimepath:prepend(vim.fn.getcwd() .. '/deps/mini.test')
vim.opt.runtimepath:prepend(vim.fn.getcwd())
require('mini.test').setup()
