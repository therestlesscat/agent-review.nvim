-- The agent-review command-line tool. bin/agent-review runs this file as a
-- script with `nvim --clean -l`, with no runtime plugin loaded; it can also
-- be loaded as a module, which only defines the functions below.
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
       agent-review wait [--session <id>] [--timeout <seconds>]
                         [--during <batch>] [--repo <path>]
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

-- The copy of the tool this file belongs to: its version, and the path of
-- its bin/agent-review, which this file is <plugin>/lua/agent_review/cli.lua
-- of. The agent's plugin and the user's Neovim plugin can be two copies at
-- two versions, and in Codex the plugin's bin/ is not on PATH: the commands
-- printed for the agent name this copy by its path, unless PATH finds it.
local function this_tool()
  local here = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h:h')
  local path = here .. '/bin/agent-review'
  path = vim.uv.fs_realpath(path) or path
  -- By name then, as its user's permission rule for `agent-review` does not
  -- match the path. Left out otherwise, also when PATH finds another copy.
  local named = vim.fn.exepath('agent-review')
  local on_path = named ~= '' and vim.uv.fs_realpath(named) == path
  return { version = require('agent_review.version').version, path = path, on_path = on_path or nil }
end

-- Prints how to open the review `id` of the repository `top`, from any folder:
-- OPEN, a command for a shell, which starts a Neovim, and COMMAND, the same
-- for the command line of a Neovim already open. A space, a tab and a
-- backslash in a word of a command take a backslash; a line break cannot be in
-- one, so such a repository is left out.
local function say_open(id, top)
  local words = 'AgentReview open ' .. id
  if not top:find('[\r\n]') then words = words .. ' ' .. top:gsub('[ \t\\]', '\\%0') end
  say('OPEN %s', 'nvim -c ' .. require('agent_review.batch').quoted(words))
  say('COMMAND %s', ':' .. words)
end

-- Asks the Neovim at `address` for its mode, over a socket of its own: a
-- Neovim waiting at a prompt answers that (an api-fast call) but not the
-- --remote-expr below. Returns the mode table; false when it never answered
-- within `ms`; nil when it could not be reached or answered with an error.
local function mode_of(address, ms)
  local kind = (address:find('[/\\]') or not address:find(':%d+$')) and 'pipe' or 'tcp'
  local answer
  local unpack = vim.mpack.Unpacker()
  local ok, chan = pcall(vim.fn.sockconnect, kind, address, {
    on_data = function(_, data)
      -- The unpacker keeps the start of a message cut between two pieces of
      -- data, so each piece is given to it alone, from its first byte.
      local piece, pos = table.concat(data, '\n'), 1
      while answer == nil and pos <= #piece do
        local read, msg, after = pcall(unpack, piece, pos)
        if not read or not after or after <= pos then break end
        pos = after
        if type(msg) == 'table' and msg[1] == 1 and msg[2] == 1 then answer = msg end
      end
    end,
  })
  if not ok or chan == 0 then return nil end
  vim.fn.chansend(chan, vim.mpack.encode({ 0, 1, 'nvim_get_mode', {} }))
  vim.wait(ms, function() return answer ~= nil end, 10)
  pcall(vim.fn.chanclose, chan)
  if not answer then return false end
  return type(answer[4]) == 'table' and answer[4] or nil
end

-- Asks the Neovim at `address`, the one the agent runs in, to open the review
-- `id` of the repository `top`, within 5 seconds. Returns the line to print:
-- OPENED, or REFUSED and why when its plugin does not work with this tool; nil
-- when it did not open it for another reason.
local function open_in(address, id, top)
  local limit, started = 5000, vim.uv.hrtime()
  local mode = mode_of(address, limit)
  -- At a prompt (hit-enter, more, a dialog) its mode starts with r. Other
  -- blocking states, such as a key of a mapping still pending, end by
  -- themselves, and the request below is answered then.
  if not mode or (mode.blocking and tostring(mode.mode):sub(1, 1) == 'r') then return nil end
  local left = limit - math.floor((vim.uv.hrtime() - started) / 1e6)
  if left <= 0 then return nil end
  local function literal(text) return "'" .. text:gsub("'", "''") .. "'" end
  local nvim = vim.env.AGENT_REVIEW_NVIM
  if nvim == nil or nvim == '' then nvim = vim.v.progpath end
  local ok, job = pcall(vim.system, {
    nvim, '--clean', '--headless', '--server', address, '--remote-expr',
    ("v:lua.require'agent_review.command'.remote(%s, %s)"):format(literal(id), literal(top)),
  }, { text = true })
  if not ok then return nil end
  -- A Neovim that never answers ignores the TERM of the option timeout; this
  -- one ends it with KILL.
  local res = job:wait(left)
  local answer = res.code == 0 and res.stdout or ''
  if answer == 'OPENED' or answer:find('^REFUSED %C+$') then return answer end
end

-- The MODE line of a review of `mode`, against `ref` when it is a branch,
-- whose old side is the commit `base`. An agent can write session.json, so a
-- control character in `ref` is written out, as in the batch text: a line
-- break must not add a line of its own.
local function mode_line(mode, ref, base)
  if mode == 'branch' then
    ref = tostring(ref):gsub('%c', function(c) return ('\\x%02X'):format(c:byte()) end)
    return ('MODE branch (base %s, merge-base %s)'):format(ref, base:sub(1, 7))
  end
  return 'MODE ' .. mode
end

-- The number of drafts of the session in `dir`, and the ids of the comments
-- of its pending batches that have no reply yet. Returns nil and the reason
-- when its comments or batches cannot be read.
local function summary(dir)
  local comments, err = require('agent_review.store').load(dir)
  if not comments then return nil, err end
  local pending
  pending, err = require('agent_review.batch').pending(dir)
  if not pending then return nil, err end
  local drafts = 0
  for _, comment in ipairs(comments.comments) do
    if comment.state == 'draft' then drafts = drafts + 1 end
  end
  local unanswered = {}
  for _, batch in ipairs(pending) do vim.list_extend(unanswered, batch.ids) end
  return drafts, unanswered
end

-- What start tells the agent when a review may hold the user's comments: to
-- ask the user, and what --replace would close. Written to be safe when
-- followed to the letter.
local ASK_ONE = "ask the user whether to replace it: start --replace closes such a review and starts a new one. "
  .. "Do not delete its folder: it may hold the user's comments."
local ASK_ALL = "ask the user whether to replace them: start --replace closes this review and every open one, "
  .. "and starts a new one. Do not delete its folder: it may hold the user's comments."

-- The command that waits on the review `id` of the repository `top`, from any
-- folder, run with this copy of the tool.
local function next_command(id, top)
  local batch = require('agent_review.batch')
  return ('%s wait --session %s --repo %s'):format(batch.tool_command({ tool = this_tool() }), id, batch.quoted(top))
end

-- Prints what the agent needs to know of the open review in `dir` of the
-- repository `top`: its id, its mode, its drafts and unanswered comments, and
-- how to open it and wait on it. A line whose file cannot be read is left out,
-- and the reasons are returned.
local function open_block(dir, id, top)
  local reasons = {}
  say('OPEN SESSION %s', id)
  local data, err = require('agent_review.session').load(dir)
  if data then
    say('%s', mode_line(data.mode, data.base_ref, data.base_commit or ''))
  else
    table.insert(reasons, err)
  end
  local drafts, unanswered = summary(dir)
  if drafts then
    say('DRAFTS %d', drafts)
    say('UNANSWERED %s', unanswered[1] and table.concat(unanswered, ' ') or 'none')
  else
    table.insert(reasons, unanswered)
  end
  say_open(id, top)
  say('NEXT %s', next_command(id, top))
  return reasons
end

-- How long a lock still counts as held after it was last renewed. Its holder
-- renews it once it is a minute old: a wait each second, a Neovim every 30
-- seconds, so a live holder's lock is at most about 90 seconds old.
local HELD_SECONDS = 150

-- Whether the Neovim lock at `path` is held: there, not given up, and renewed
-- lately. Its process id is not read: in a sandbox, process ids are the
-- sandbox's own. A lock that cannot be read holds nothing, as it stops
-- nothing else.
local function held(path)
  local owner = require('agent_review.files').lock_owner(path)
  return owner ~= nil and not owner.released and os.time() - owner.time < HELD_SECONDS
end

-- Whether replacing the open review in `dir` loses nothing: no draft, no
-- comment waiting for a reply or left marked sent by a Send cut short, and no
-- Neovim holding its lock. The agent's wait holds nothing the user wrote, so
-- its lock is not read. False when any of it cannot be read.
local function idle(dir)
  if not require('agent_review.session').load(dir) then return false end
  local drafts, unanswered = summary(dir)
  if not drafts or drafts > 0 or #unanswered > 0 then return false end
  local sent = require('agent_review.batch').sent_in(dir)
  local data = require('agent_review.store').load(dir)
  if not sent or not data then return false end
  for _, comment in ipairs(data.comments) do
    if comment.state == 'sent' and not vim.list_contains(sent, comment.batch) then return false end
  end
  return not held(dir .. '/nvim.lock')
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
  -- state is unknown, which may be open. An open review that loses nothing
  -- by it is closed without asking, and named after NEXT.
  local replaces, unknown, damaged, found_open, emptied = {}, {}, {}, 0, {}
  for _, s in ipairs(states) do
    if s.state == 'open' and not opts['--replace'] then
      if idle(s.dir) then
        table.insert(emptied, s.id)
      else
        vim.list_extend(damaged, open_block(s.dir, s.id, top))
        found_open = found_open + 1
      end
    end
    if not s.state then table.insert(unknown, s.error) end
    if not s.state or s.state == 'open' then table.insert(replaces, s.dir) end
  end
  if not opts['--replace'] and (found_open > 0 or unknown[1]) then
    for _, message in ipairs(damaged) do fail(message) end
    for _, message in ipairs(unknown) do fail(message) end
    -- --replace closes every open review too, which the sentence says when
    -- there is another to close, named or not.
    local open = found_open + #emptied
    if (damaged[1] or unknown[1]) and open + #unknown > 1 and open > 0 then
      fail(ASK_ALL)
    elseif damaged[1] or unknown[1] then
      fail(ASK_ONE)
    end
    return found_open > 0 and 3 or 1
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
    tool = this_tool(), replaces = replaces,
  })
  if not id then return fail(err) end

  say('SESSION %s', id)
  say('%s', mode_line(mode, ref, base))
  say('FILES %d', #rows)
  local nvim = vim.env.NVIM
  local answer = nvim and nvim ~= '' and open_in(nvim, id, top)
  if answer == 'OPENED' then
    say('OPENED')
  elseif answer then
    say('REFUSED %s', (answer:gsub('^REFUSED ', '')))
  else
    say_open(id, top)
  end
  say('NEXT %s', next_command(id, top))
  for _, old in ipairs(emptied) do say('CLOSED %s', old) end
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
  local opts, err = parse(args, {
    ['--session'] = 'value', ['--timeout'] = 'value', ['--during'] = 'value', ['--repo'] = 'value',
  })
  if not opts then return bad_usage(err) end
  local timeout = opts['--timeout'] or '600'
  if not timeout:find('^%d+$') or tonumber(timeout) > 9999999 then
    return bad_usage('wait: --timeout is a whole number of seconds, 9999999 at most')
  end
  local during = opts['--during']
  if during and not during:find('^[1-9]%d*$') then return bad_usage('wait: --during is the number of a batch') end
  local top
  top, err = require('agent_review.git').toplevel(opts['--repo'] or '.')
  if not top then return fail(err) end
  local dir
  dir, err = require('agent_review.session').resolve(top, opts['--session'])
  if not dir then return fail(err) end
  local lines, code
  lines, err, code = require('agent_review.wait').run(dir, tonumber(timeout), tonumber(during))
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
  -- For an agent with no wait running while it handles a batch, as Codex.
  if session.state(dir) == 'finished' then
    for _, event in ipairs(require('agent_review.events').read(dir) or {}) do
      if event.type == 'finish' then
        for _, line in ipairs(require('agent_review.wait').finish_lines('FINISHED', event, dir)) do say('%s', line) end
        break
      end
    end
  end
  return 0
end

-- When the owner of the lock file at `path` was last seen, or released it.
-- Whether its process runs is not said: in a sandbox that cannot be told.
-- Returns nil and the reason when the lock cannot be read.
local function last_seen(path)
  local owner, err = require('agent_review.files').lock_owner(path)
  if err then return nil, err end
  if not owner then return 'never' end
  return ('%s %d seconds ago'):format(owner.released and 'released' or 'seen', math.max(0, os.time() - owner.time))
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
  local data, state, drafts, unanswered, nvim, wait
  data, err = session.load(dir)
  if not data then return fail(err) end
  state, err = session.state(dir)
  if not state then return fail(err) end
  drafts, unanswered = summary(dir)
  if not drafts then return fail(unanswered) end
  nvim, err = last_seen(dir .. '/nvim.lock')
  if not nvim then return fail(err) end
  wait, err = last_seen(dir .. '/wait.lock')
  if not wait then return fail(err) end

  say('SESSION %s', vim.fs.basename(dir))
  say('MODE %s', data.mode)
  say('STATE %s', state)
  say('DRAFTS %d', drafts)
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
