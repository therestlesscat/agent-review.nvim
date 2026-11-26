-- The agent-review command-line tool. bin/agent-review runs this file as a
-- script with `nvim --clean -l`; it can also be loaded as a module, which
-- only defines the functions below.
--
-- Output: every line on standard output starts with a keyword (VERSION, ...)
-- that an agent can read without guessing. Errors go to standard error,
-- with exit code 1. `start` also exits 2 when there is nothing to review,
-- and 3 when another review is open; `wait` exits 130 on Ctrl-C, or 1 from
-- Neovim 0.12, which ends it by itself. `status` exits 0 whatever it finds to
-- say. `reply` takes its text from standard input.
local M = {}

M.usage = [=[
usage: agent-review start [--staged | --base <ref>] [--replace] [--repo <path>]
       agent-review list [--repo <path>]
       agent-review wait [--session <id>] [--timeout <seconds>] [--repo <path>]
       agent-review reply <comment id> --session <id> --verdict <verdict>
                          [--file <path>]... [--at <path>:<line>[-<line>]]
                          [--repo <path>]
                          (the text of the reply on standard input)
       agent-review status [--session <id>] [--repo <path>]
       agent-review --version
]=]

-- Ends the process with `code`. `:cquit` is used rather than os.exit(),
-- because os.exit() leaves Neovim's server socket file behind, while
-- `:cquit` removes it.
function M.exit(code)
  io.stdout:flush()
  io.stderr:flush()
  vim.cmd('cquit ' .. code)
end

local function fail(message)
  io.stderr:write('agent-review: ', message, '\n')
  return 1
end

local function bad_usage(message)
  fail(message)
  io.stderr:write(M.usage)
  return 1
end

local function say(format, ...) io.stdout:write(format:format(...), '\n') end

-- The options in `args` from the second on. `known` maps each option to
-- 'value' when the next argument is its value, to 'list' when it can also be
-- repeated, or to 'flag'. `plain` names the one argument that is not an
-- option, when the command takes one; it is `plain` in the result. Returns
-- nil and the reason for anything else.
local function parse(args, known, plain)
  local opts = {}
  local i = 2
  while i <= #args do
    local arg = args[i]
    local kind = known[arg]
    if not kind and plain and not opts.plain and arg ~= '' and arg:sub(1, 1) ~= '-' then
      opts.plain = arg
    elseif not kind then
      return nil, ("%s: unknown argument '%s'"):format(args[1], arg)
    elseif opts[arg] and kind ~= 'list' then
      return nil, ('%s: %s is given twice'):format(args[1], arg)
    elseif kind == 'flag' then
      opts[arg] = true
    else
      i = i + 1
      local value = args[i]
      -- A value that looks like an option is a forgotten value.
      if not value or value == '' or value:sub(1, 1) == '-' then
        return nil, ('%s: %s needs a value'):format(args[1], arg)
      end
      if kind == 'list' then
        opts[arg] = vim.list_extend(opts[arg] or {}, { value })
      else
        opts[arg] = value
      end
    end
    i = i + 1
  end
  if plain and not opts.plain then return nil, ('%s: needs a %s'):format(args[1], plain) end
  return opts
end

local commands = {}

-- The command that opens the review `id` of the repository `top` in Neovim,
-- from any folder. A space, a tab and a backslash in a word of a command take a
-- backslash; a line break cannot be in one, so such a repository is left out.
local function open_command(id, top)
  local words = 'AgentReview open ' .. id
  if not top:find('[\r\n]') then words = words .. ' ' .. top:gsub('[ \t\\]', '\\%0') end
  return 'nvim -c ' .. require('agent_review.batch').quoted(words)
end

-- Asks the Neovim at `address`, the one the agent runs in, to open the review
-- `id` of the repository `top`, within 5 seconds. Returns true when it did.
local function open_in(address, id, top)
  local function literal(text) return "'" .. text:gsub("'", "''") .. "'" end
  local nvim = vim.env.AGENT_REVIEW_NVIM
  if nvim == nil or nvim == '' then nvim = vim.v.progpath end
  local ok, job = pcall(vim.system, {
    nvim, '--clean', '--headless', '--server', address, '--remote-expr',
    ("v:lua.require'agent_review.command'.remote(%s, %s)"):format(literal(id), literal(top)),
  }, { text = true })
  if not ok then return false end
  -- A Neovim that never answers ignores the TERM of the option timeout; this
  -- one ends it with KILL.
  local res = job:wait(5000)
  return res.code == 0 and res.stdout == 'OPENED'
end

commands.start = function(args)
  local opts, err = parse(args, {
    ['--staged'] = 'flag', ['--base'] = 'value', ['--replace'] = 'flag', ['--repo'] = 'value',
  })
  if not opts then return bad_usage(err) end
  local ref = opts['--base']
  if opts['--staged'] and ref then
    return bad_usage('start: --staged and --base cannot be used together')
  end
  local mode = opts['--staged'] and 'staged' or ref and 'branch' or 'worktree'

  local git, session = require('agent_review.git'), require('agent_review.session')
  local top
  top, err = git.toplevel(opts['--repo'] or '.')
  if not top then return fail(err) end

  local states
  states, err = session.states(top)
  if not states then return fail(err) end
  -- The folders that --replace closes: the open reviews, and those whose
  -- state is unknown, which may be open.
  local replaces, unknown, found_open = {}, {}, false
  for _, s in ipairs(states) do
    if s.state == 'open' and not opts['--replace'] then
      say('OPEN SESSION %s', s.id)
      found_open = true
    end
    if not s.state then table.insert(unknown, s.error) end
    if not s.state or s.state == 'open' then table.insert(replaces, s.dir) end
  end
  if found_open then return 3 end
  if unknown[1] and not opts['--replace'] then
    for _, message in ipairs(unknown) do fail(message) end
    return fail('start --replace closes such a review and starts a new one; '
      .. 'its folder in .agent-review can be removed too')
  end

  -- The commit ids are nil in a repository with no commits.
  local base, head
  head, err = git.base_commit(top, 'worktree')
  if err then return fail(err) end
  base, err = git.base_commit(top, mode, ref)
  if err then return fail(err) end
  local rows
  rows, err = git.changed_files(top, mode, base)
  if not rows then return fail(err) end
  if #rows == 0 then
    say('NO CHANGES')
    return 2
  end

  local id
  id, err = session.create(top, {
    mode = mode, base_ref = ref, base_commit = base, head_commit = head, files = rows,
    replaces = replaces,
  })
  if not id then return fail(err) end

  say('SESSION %s', id)
  if mode == 'branch' then
    say('MODE branch (base %s, merge-base %s)', ref, base:sub(1, 7))
  else
    say('MODE %s', mode)
  end
  say('FILES %d', #rows)
  local nvim = vim.env.NVIM
  if nvim and nvim ~= '' and open_in(nvim, id, top) then
    say('OPENED')
  else
    say('OPEN %s', open_command(id, top))
  end
  -- From another folder, the command would not find the session.
  local repo = opts['--repo'] and ' --repo ' .. require('agent_review.batch').quoted(top) or ''
  say('NEXT agent-review wait --session %s%s', id, repo)
  return 0
end

commands.list = function(args)
  local opts, err = parse(args, { ['--repo'] = 'value' })
  if not opts then return bad_usage(err) end
  local top
  top, err = require('agent_review.git').toplevel(opts['--repo'] or '.')
  if not top then return fail(err) end
  local code = 0
  local list
  list, err = require('agent_review.session').list(top)
  if not list then return fail(err) end
  for _, s in ipairs(list) do
    if s.error then
      code = fail(s.error)
    else
      say('SESSION %s MODE %s STATE %s COMMENTS %d', s.id, s.mode, s.state, s.comments)
    end
  end
  if #list == 0 then say('NO SESSIONS') end
  return code
end

commands.wait = function(args)
  local opts, err = parse(args, { ['--session'] = 'value', ['--timeout'] = 'value', ['--repo'] = 'value' })
  if not opts then return bad_usage(err) end
  local timeout = opts['--timeout'] or '600'
  if not timeout:find('^%d+$') or tonumber(timeout) > 9999999 then
    return bad_usage('wait: --timeout is a whole number of seconds, 9999999 at most')
  end
  local top
  top, err = require('agent_review.git').toplevel(opts['--repo'] or '.')
  if not top then return fail(err) end
  local dir
  dir, err = require('agent_review.session').resolve(top, opts['--session'])
  if not dir then return fail(err) end
  local lines, code
  lines, err, code = require('agent_review.wait').run(dir, tonumber(timeout))
  if err then return fail(err) end
  for _, line in ipairs(lines or {}) do say('%s', line) end
  return code or 0
end

-- All of standard input, or nil and the reason. A terminal is refused: the
-- command would wait for somebody to type.
local function input()
  local what = 'the text of the reply comes on standard input'
  if vim.uv.guess_handle(0) == 'tty' then return nil, what end
  local text, err = io.stdin:read('*a')
  if not text then return nil, what .. ': ' .. err end
  -- A signal that came while it was read ends the process here, or half a
  -- text would pass for the reply.
  vim.wait(20, function() return false end)
  return text
end

commands.reply = function(args)
  local opts, err = parse(args, {
    ['--session'] = 'value', ['--verdict'] = 'value', ['--file'] = 'list', ['--at'] = 'value', ['--repo'] = 'value',
  }, 'comment id')
  if not opts then return bad_usage(err) end
  for _, option in ipairs({ '--session', '--verdict' }) do
    if not opts[option] then return bad_usage('reply: needs ' .. option) end
  end
  local top
  top, err = require('agent_review.git').toplevel(opts['--repo'] or '.')
  if not top then return fail(err) end
  local session, reply = require('agent_review.session'), require('agent_review.reply')
  local dir
  dir, err = session.resolve(top, opts['--session'])
  if not dir then return fail(err) end
  local comment
  comment, err = require('agent_review.batch').find(dir, opts.plain)
  if not comment then return fail(err) end
  local text
  text, err = input()
  if not text then return fail(err) end
  -- Nothing else needs session.json.
  local mode
  if opts['--at'] then
    local data
    data, err = session.load(dir)
    if not data then return fail(err) end
    mode = data.mode
  end
  local answer
  answer, err = reply.check(top, mode, comment, {
    verdict = opts['--verdict'], text = text, files = opts['--file'] or {}, at = opts['--at'],
  })
  if not answer then return fail(err) end
  local ok
  ok, err = reply.write(dir, answer)
  if not ok then return fail(err) end
  say('REPLIED %s %s', answer.comment, answer.verdict)
  return 0
end

-- When the owner of the lock file at `path` was last seen. Whether its process
-- runs is not said: in a sandbox that cannot be told. Returns nil and the
-- reason when the lock cannot be read.
local function last_seen(path)
  local owner, err = require('agent_review.files').lock_owner(path)
  if err then return nil, err end
  if not owner then return 'never' end
  return ('seen %d seconds ago'):format(math.max(0, os.time() - owner.time))
end

commands.status = function(args)
  local opts, err = parse(args, { ['--session'] = 'value', ['--repo'] = 'value' })
  if not opts then return bad_usage(err) end
  local top
  top, err = require('agent_review.git').toplevel(opts['--repo'] or '.')
  if not top then return fail(err) end
  local session = require('agent_review.session')
  local dir
  dir, err = session.resolve(top, opts['--session'])
  if not dir then return fail(err) end

  -- All of it is read before any of it is said.
  local data, state, comments, pending, nvim, wait
  data, err = session.load(dir)
  if not data then return fail(err) end
  state, err = session.state(dir)
  if not state then return fail(err) end
  comments, err = require('agent_review.store').load(dir)
  if not comments then return fail(err) end
  pending, err = require('agent_review.batch').pending(dir)
  if not pending then return fail(err) end
  nvim, err = last_seen(dir .. '/nvim.lock')
  if not nvim then return fail(err) end
  wait, err = last_seen(dir .. '/wait.lock')
  if not wait then return fail(err) end

  local drafts = vim.tbl_filter(function(comment) return comment.state == 'draft' end, comments.comments)
  local unanswered = {}
  for _, batch in ipairs(pending) do vim.list_extend(unanswered, batch.ids) end
  say('SESSION %s', vim.fs.basename(dir))
  say('MODE %s', data.mode)
  say('STATE %s', state)
  say('DRAFTS %d', #drafts)
  say('UNANSWERED %s', unanswered[1] and table.concat(unanswered, ' ') or 'none')
  say('NVIM %s', nvim)
  say('WAIT %s', wait)
  return 0
end

-- Runs the command in `args` (args[1] is the command) and returns the exit
-- code.
function M.main(args)
  local command = args[1]
  if command == '--version' then
    say('VERSION %s', require('agent_review.version').version)
    return 0
  elseif commands[command] then
    return commands[command](args)
  elseif command == nil then
    io.stderr:write(M.usage)
    return 1
  end
  return bad_usage(("unknown command '%s'"):format(command))
end

-- What `nvim -l` runs. The order matters: messages off, then the module path,
-- then the version check, and only then anything that needs 0.10.
local function run_script(this_file)
  -- `-l` sets 'verbose' to 1, which would mix Neovim's messages into the
  -- output.
  vim.o.verbose = 0
  -- Under --clean the plugin is not on the runtimepath, so its modules
  -- cannot be required until it is added. This file is
  -- <plugin>/lua/agent_review/cli.lua.
  vim.opt.runtimepath:prepend(vim.fn.fnamemodify(this_file, ':h:h:h'))

  local nvim = vim.env.AGENT_REVIEW_NVIM
  if nvim == nil or nvim == '' then nvim = vim.v.progpath end
  local too_old = require('agent_review.version').check_nvim(nvim)
  if too_old then
    io.stderr:write('agent-review: ', too_old, '\n',
      'agent-review: set AGENT_REVIEW_NVIM to the path of a newer Neovim\n')
    M.exit(1)
  end

  local ok, result = xpcall(M.main, debug.traceback, _G.arg)
  if not ok then
    io.stderr:write('agent-review: internal error: ', tostring(result), '\n')
    M.exit(1)
  end
  M.exit(result)
end

-- Run as a script when `nvim -l` was given this file; loaded as a module
-- otherwise (then arg[0] is the script that loaded it, or there is none).
local this_file = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p')
if _G.arg and _G.arg[0] and vim.fn.fnamemodify(_G.arg[0], ':p') == this_file then
  -- arg[0] stays this file for the whole run, so a later
  -- require('agent_review.cli') would run the tool again; registering the
  -- module first makes that require return it.
  package.loaded['agent_review.cli'] = M
  run_script(this_file)
end

return M
