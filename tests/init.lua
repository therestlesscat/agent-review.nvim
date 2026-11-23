-- Start-up file of the Neovim that runs the tests (tests/run). It loads only
-- mini.test; the plugin is loaded by the child Neovims and tools under test.
vim.opt.runtimepath:prepend(vim.fn.getcwd() .. '/deps/mini.test')
require('mini.test').setup()
