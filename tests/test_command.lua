-- The words of :AgentReview (lua/agent_review/command.lua).
local eq = MiniTest.expect.equality

local ID = '20261121-101530'

local T = MiniTest.new_set()

local function parse(...)
  return { require('agent_review.command').parse(...) }
end

T['open takes an id, a repository, both or neither'] = function()
  eq(parse({ 'open' }), { { action = 'open', force = false } })
  eq(parse({ 'open', ID }), { { action = 'open', id = ID, force = false } })
  eq(parse({ 'open', ID .. '-2' }), { { action = 'open', id = ID .. '-2', force = false } })
  eq(parse({ 'open', '/a b' }), { { action = 'open', repo = '/a b', force = false } })
  eq(parse({ 'open', ID, '/a b' }), { { action = 'open', id = ID, repo = '/a b', force = false } })
  -- Not the form of an id, so a repository.
  eq(parse({ 'open', ID .. '-x' }), { { action = 'open', repo = ID .. '-x', force = false } })
end

T['open! takes the review over, written either way'] = function()
  eq(parse({ 'open', ID }, true), { { action = 'open', id = ID, force = true } })
  eq(parse({ 'open!', ID }), { { action = 'open', id = ID, force = true } })
  eq(parse({ 'open!' }, true), { { action = 'open', force = true } })
  eq(parse({ 'close!' }), { nil, "there is no 'close!': " .. 'use :AgentReview open [id] [repository], :AgentReview send, :AgentReview finish, :AgentReview close, :AgentReview refresh or :AgentReview comments' })
end

T['close and refresh'] = function()
  eq(parse({ 'close' }, false), { { action = 'close', force = false } })
  eq(parse({ 'refresh' }), { { action = 'refresh', force = false } })
  eq(parse({ 'comments' }), { { action = 'comments', force = false } })
  eq(parse({ 'send' }), { { action = 'send', force = false } })
  eq(parse({ 'send', 'x' }), { nil, 'send takes no more words' })
  eq(parse({ 'finish' }), { { action = 'finish', force = false } })
  eq(parse({ 'finish!' }), { nil, "there is no 'finish!': " .. 'use :AgentReview open [id] [repository], :AgentReview send, :AgentReview finish, :AgentReview close, :AgentReview refresh or :AgentReview comments' })
  eq(parse({ 'comments', 'x' }), { nil, 'comments takes no more words' })
end

T['anything else is refused'] = function()
  local usage = 'use :AgentReview open [id] [repository], :AgentReview send, :AgentReview finish, :AgentReview close, :AgentReview refresh or :AgentReview comments'
  eq(parse({}), { nil, usage })
  eq(parse({}, true), { nil, usage })
  eq(parse({ 'opne' }), { nil, "there is no 'opne': " .. usage })
  eq(parse({ 'a\nb' }), { nil, "there is no 'a^Jb': " .. usage })
  eq(parse({ 'close' }, true), { nil, 'only open takes a !' })
  eq(parse({ 'refresh' }, true), { nil, 'only open takes a !' })
  eq(parse({ 'close', 'x' }), { nil, 'close takes no more words' })
  eq(parse({ 'open', ID, '/a', 'b' }), { nil, 'open takes an id and a repository; a space in its path is written "\\ "' })
  eq(parse({ 'open', '/a', 'b' }), { nil, 'open takes an id and a repository; a space in its path is written "\\ "' })
end

-- How Neovim cuts the words is not ours, but the paths that can be given
-- depend on it.
T['guard: a space, a tab and a backslash are written with a backslash before them'] = function()
  local words
  vim.api.nvim_create_user_command('AgentReviewWords', function(cmd) words = cmd.fargs end, { nargs = '*', bang = true })
  MiniTest.finally(function() vim.api.nvim_del_user_command('AgentReviewWords') end)
  vim.cmd([[AgentReviewWords open /a\ b|c"d%#\\e\	f'g]])
  eq(words, { 'open', '/a b|c"d%#\\e\tf\'g' })
end

return T
