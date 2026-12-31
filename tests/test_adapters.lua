-- The agent's side: the Claude Code plugin files, OpenCode's package.json,
-- the skill the three agents read, and Codex's policy file. Each is checked
-- against the tool it drives, and the skill for the two ways it gives the
-- user to open a review. OpenCode's plugin itself is run in
-- tests/test_opencode.lua.
local H = dofile('tests/helpers.lua')
local eq = MiniTest.expect.equality

local T = MiniTest.new_set()

local SKILL = H.root .. '/skills/review/SKILL.md'
local POLICY = H.root .. '/skills/review/agents/openai.yaml'
local PLUGIN = H.root .. '/.claude-plugin/plugin.json'
local MARKETPLACE = H.root .. '/.claude-plugin/marketplace.json'
local PACKAGE = H.root .. '/package.json'

local function read_json(path) return vim.json.decode(H.read(path)) end

-- The fields of the header of a Markdown file between its first two --- lines.
local function frontmatter(text)
  local head = text:match('^%-%-%-\n(.-)\n%-%-%-\n')
  assert(head, 'no frontmatter')
  local fields = {}
  for line in head:gmatch('[^\n]+') do
    local key, value = line:match('^([%w_-]+):%s*(.-)%s*$')
    if key then fields[key] = value end
  end
  return fields
end

-- What Claude Code's validator may say of the plugin, by its words or its
-- code.
local ALLOWED = {
  -- This repository's CLAUDE.md is for working on the repository.
  'CLAUDE.md at the plugin root is not loaded as project context',
  -- A check of Claude Code's plugin catalog, which matters only for a
  -- submission: the icon comes later.
  'ICON_MISSING',
  -- The tool is in bin/ so that Claude Code puts it on the PATH of the
  -- commands it runs, as the skill expects. claude.ai's plugin catalog
  -- refuses such a plugin; the plugin is not published there. The warning
  -- has no code, so it is matched by its words.
  'claude.ai refuses a plugin with files in its bin/ folder',
}

-- Everything the validator's report says is wrong, wherever it is: its
-- warnings, its errors and the findings of its catalog checks, each as its
-- code and its words.
local function findings(report, out)
  out = out or {}
  if type(report) ~= 'table' then return out end
  for key, value in pairs(report) do
    if (key == 'warnings' or key == 'errors' or key == 'findings') and type(value) == 'table' then
      for _, item in ipairs(value) do
        local function text(value) return type(value) == 'string' and value or '' end
        table.insert(out, type(item) == 'table' and (text(item.code) .. ' ' .. text(item.message)) or tostring(item))
      end
    else
      findings(value, out)
    end
  end
  return out
end

-- The folder validated is tests/run's copy of the working tree. The validator
-- reads every folder under the one it is given, and on a slow disk a working
-- copy's own folders (work/, deps/) take it past H.run's 10 seconds.
T["Claude Code's validator passes the plugin and its marketplace"] = function()
  if vim.fn.executable('claude') == 0 then MiniTest.skip('no claude on PATH') end
  local home, root = H.tmpdir(), H.root
  -- Each target is named by its place in the repository, not by the copy's
  -- temporary folder.
  for _, target in ipairs({ '.', '.claude-plugin/plugin.json', '.claude-plugin/marketplace.json' }) do
    local res = H.run({ 'claude', 'plugin', 'validate', '--json', target == '.' and root or root .. '/' .. target }, {
      env = H.env({ HOME = home, XDG_CONFIG_HOME = home .. '/.config' }),
    })
    eq({ target, res.code }, { target, 0 })
    local report = vim.json.decode(res.stdout)
    for _, warning in ipairs(findings(report)) do
      local allowed = false
      for _, part in ipairs(ALLOWED) do allowed = allowed or warning:find(part, 1, true) ~= nil end
      eq({ target, warning, allowed }, { target, warning, true })
    end
  end
end

T['the skill is started by the user only, in the three agents'] = function()
  local fields = frontmatter(H.read(SKILL))
  eq(fields.description ~= nil and #fields.description > 0, true)
  eq(fields['argument-hint'], '"[--staged | --base <ref>]"')
  eq(fields['disable-model-invocation'], 'true')
  -- Codex reads its own file for this; OpenCode's plugin sets the skill's
  -- autoinvoke off (tests/test_opencode.lua).
  eq(H.read(POLICY):match('\npolicy:\n%s+allow_implicit_invocation: false\n') ~= nil
    or H.read(POLICY):match('^policy:\n%s+allow_implicit_invocation: false\n') ~= nil, true)
end

T['the manifests carry the version, the author, the license and the owner'] = function()
  local plugin, marketplace = read_json(PLUGIN), read_json(MARKETPLACE)
  eq(plugin.name, 'agent-review')
  eq(plugin.version, dofile(H.root .. '/lua/agent_review/version.lua').version)
  eq(plugin.author, { name = 'therestlesscat' })
  eq(plugin.license, 'MIT')
  eq(H.read(H.root .. '/LICENSE'):match('^MIT License\n\nCopyright %(c%) %d+ therestlesscat\n') ~= nil, true)
  eq({ marketplace.name, marketplace.owner }, { 'agent-review', { name = 'agent-review.nvim' } })
  eq(#marketplace.plugins, 1)
  eq({ marketplace.plugins[1].name, marketplace.plugins[1].source }, { 'agent-review', './' })
end

-- OpenCode installs the plugin as an npm package from git: package.json names
-- its entry, and its files are what an install copies. The tool needs bin/
-- and lua/ (bin/agent-review runs lua/agent_review/cli.lua); the plugin, its
-- own folder and the skill's.
T["OpenCode's package.json carries the version, the entry and the files the plugin needs"] = function()
  local package = read_json(PACKAGE)
  eq({ package.name, package.license, package.type }, { 'agent-review', 'MIT', 'module' })
  eq(package.version, dofile(H.root .. '/lua/agent_review/version.lua').version)
  eq(package.exports, { ['.'] = './opencode/plugin.js' })
  eq(vim.uv.fs_stat(H.root .. '/opencode/plugin.js') ~= nil, true)
  -- These and no more: an install copies only them (tests, docs and plugin/
  -- stay out), and each is there.
  eq(package.files, { 'bin/', 'lua/', 'skills/', 'opencode/', 'LICENSE' })
  for _, path in ipairs(package.files) do
    eq({ path, vim.uv.fs_stat(H.root .. '/' .. path) ~= nil }, { path, true })
  end
end

-- The options each command of the tool takes, read from its usage text.
local function usage()
  local options, command = {}, nil
  for line in require('agent_review.cli').usage:gmatch('[^\n]+') do
    -- A line of its own starts a command; agent-review --version is none.
    local first = line:match('agent%-review (%S+)')
    if first then command = first:match('^%l+$') end
    if command then
      options[command] = options[command] or {}
      for option in line:gmatch('%-%-[%w-]+') do options[command][option] = true end
    end
  end
  return options
end

-- The commands in `text` that call the tool, by its name or its path, quoted
-- or not, with their options; a line ending in \ goes on on the next.
local function commands_in(text)
  text = text:gsub('\\\n', ' ')
  local found = {}
  for tool, rest in text:gmatch("([%w/._'\"${}:*-]*agent%-review['\"]?)%s+(%l[^\n`]*)") do
    local bare = tool:gsub('[\'"]', '')
    if bare == 'agent-review' or bare:find('bin/agent%-review$') then
      local name = rest:match('^(%l+)')
      local options = {}
      for option in (rest:match('^(.-)<<') or rest):gmatch('%-%-[%w-]+') do table.insert(options, option) end
      table.insert(found, { name = name, options = options, line = rest })
    end
  end
  return found
end

-- The text of a batch of each mode, as an agent gets it.
local function batch_texts()
  local texts = {}
  for _, mode in ipairs({ 'worktree', 'staged', 'branch' }) do
    local session = {
      version = 1, id = '20261127-101530', repo = '/home/me/project', mode = mode, base_ref = 'main',
      base_commit = ('1a2b3c4d'):rep(5), head_commit = ('1a2b3c4d'):rep(5), files = {},
      tool = { version = '0.1.0', path = '/home/me/.claude/plugins/cache/agent-review/agent-review/0.1.0/bin/agent-review' },
    }
    local comment = {
      id = 'C1', kind = 'change', side = 'new', path = 'a.txt', line = 1, line_end = 1,
      anchor = { before = {}, lines = { 'one' }, after = {} }, body = 'Why?', state = 'draft',
    }
    texts[mode] = assert(require('agent_review.batch').render(1, { comment }, session, {}, '0123456789abcdef'))
  end
  return texts
end

T['every command the skill and the batch text name is one the tool has'] = function()
  local options = usage()
  local texts = batch_texts()
  texts.skill = H.read(SKILL)
  for where, text in pairs(texts) do
    local found = commands_in(text)
    eq({ where, #found > 0 }, { where, true })
    for _, command in ipairs(found) do
      eq({ where, command.line, options[command.name] ~= nil }, { where, command.line, true })
      for _, option in ipairs(command.options) do
        eq({ where, command.line, option, options[command.name][option] }, { where, command.line, option, true })
      end
    end
  end
  -- An option the skill names in a code span of its own is one some command
  -- takes.
  local any = {}
  for _, taken in pairs(options) do
    for option in pairs(taken) do any[option] = true end
  end
  for span in texts.skill:gmatch('`([^`\n]+)`') do
    local option = span:match('^(%-%-[%w-]+)')
    if option then eq({ span, any[option] }, { span, true }) end
  end
end

-- The keywords the skill acts on: each starts a line the tool prints.
local KEYWORDS = {
  'NO CHANGES', 'OPEN SESSION', 'MODE', 'DRAFTS', 'UNANSWERED', 'OPEN', 'OPENED', 'REFUSED', 'NEXT', 'SESSION',
  'EVENT batch', 'FILE', 'COMMENTS', 'AGAIN', 'EVENT none', 'EVENT superseded', 'EVENT closed', 'EVENT finish',
  'CLOSED', 'FINISHED', 'COMMAND',
}

-- The source of what the tool prints, cli.lua and wait.lua, without the
-- texts it compares with rather than prints (stdout == 'OPENED').
local function sources()
  local all = {}
  for _, name in ipairs({ 'cli.lua', 'wait.lua' }) do
    local text = H.read(H.root .. '/lua/agent_review/' .. name)
    table.insert(all, (text:gsub("[=~]=%s*(['\"])[^'\"\n]*%1", '')))
  end
  return table.concat(all, '\n')
end

T['every keyword the skill acts on is one the tool prints'] = function()
  local skill, source = H.read(SKILL), sources()
  local known = {}
  for _, keyword in ipairs(KEYWORDS) do
    known[keyword] = true
    eq({ keyword, skill:find('`' .. keyword .. '`', 1, true) ~= nil }, { keyword, true })
    -- The start of a string the tool prints, followed by its end, a space and
    -- its end, or a format: OPEN is not found in 'OPEN SESSION %s'.
    local printed = source:find("['\"]" .. vim.pesc(keyword) .. " ?['\"%%]") ~= nil
    eq({ keyword, printed }, { keyword, true })
  end
  -- A code span that starts with a capital is a keyword the test knows.
  for span in skill:gmatch('`([^`\n]+)`') do
    if span:match('^%u') then eq({ span, known[span] }, { span, true }) end
  end
end

-- The text of the skill's step `n`, from its heading to the next one, with
-- each run of white space one space, or as it is when `raw` is set.
local function step(skill, n, raw)
  local from = skill:find('\n## ' .. n .. '%. ')
  if not from then error(('the skill has no step %d'):format(n), 2) end
  local to = skill:find('\n## ', from + 1) or #skill + 1
  local text = skill:sub(from, to - 1)
  return raw and text or (text:gsub('%s+', ' '))
end

T['the skill gives :AgentReview open as the other way to open a review'] = function()
  local skill = H.read(SKILL)
  -- One span, so the command with no id: in a Neovim open in the repository
  -- it opens the newest review, which start has just made.
  eq(step(skill, 3):find('`:AgentReview open` opens it', 1, true) ~= nil, true)
  -- On one line: the scans of the skill's code spans read a span only within
  -- a line, and one broken across lines pairs the wrong backticks after it.
  eq(step(skill, 3, true):find('`:AgentReview open`', 1, true) ~= nil, true)
  -- Each command on a line of its own, so it can be copied whole (#33): the
  -- sentence that asks for it, and the example's three lines.
  eq(step(skill, 3):find('Each command stands on a line of its own', 1, true) ~= nil, true)
  -- The printed line, not the example's placeholders: it escapes the path.
  eq(step(skill, 3):find('the first is the `OPEN` line as printed, without the word `OPEN`', 1, true) ~= nil, true)
  -- Between backticks and not indented: Claude Code shows an indented
  -- command in the color of the text around it (#6).
  eq(step(skill, 3):find('Put each command between backticks, and do not indent it', 1, true) ~= nil, true)
  eq(step(skill, 3, true):find('\n`:AgentReview open`\n', 1, true) ~= nil, true)
  -- In a fence, the backticks would show and nothing be highlighted.
  eq(step(skill, 3):find('The message looks like this, without the fence around it:', 1, true) ~= nil, true)
  eq(step(skill, 3, true):find("\n`nvim -c 'AgentReview open <id> <repository>'`\n", 1, true) ~= nil, true)
  -- With several reviews open, the newest may be another than the one the
  -- user continues.
  eq(step(skill, 2):find('when several reviews are open, leave out `:AgentReview open` with no id', 1, true) ~= nil, true)
end

T['the skill gives the COMMAND line for a Neovim open in another folder (#6)'] = function()
  local skill = H.read(SKILL)
  eq(step(skill, 3):find('in one open in another folder, the `COMMAND` line does', 1, true) ~= nil, true)
  eq(step(skill, 3):find('the last is the `COMMAND` line as printed, without the word `COMMAND`', 1, true) ~= nil, true)
  eq(step(skill, 3, true):find('\n`:AgentReview open <id> <repository>`\n', 1, true) ~= nil, true)
  -- Pasted in Normal mode, the command goes into the user's file as text.
  eq(step(skill, 3):find('press : first, then paste:', 1, true) ~= nil, true)
  eq(step(skill, 3):find('pasted after the user presses `:`,', 1, true) ~= nil, true)
  -- Also for a review the user continues, and the only one of the two when
  -- several are open.
  eq(step(skill, 2):find('give them its `OPEN` and `COMMAND` lines as in step 3', 1, true) ~= nil, true)
  eq(step(skill, 2):find('give the `COMMAND` line for any Neovim already open', 1, true) ~= nil, true)
end

T['the skill tells OpenCode where the options and the tool are, and to wait in the background'] = function()
  local skill = H.read(SKILL)
  eq(skill:gsub('%s+', ' '):find('This skill is written for Claude Code, for Codex and for OpenCode;', 1, true) ~= nil, true)
  eq(step(skill, 1):find("- OpenCode: the user's options are in the message that asked you to load this skill, and the tool is `agent-review`, on your PATH.", 1, true) ~= nil, true)
  eq(step(skill, 4):find('- Claude Code and OpenCode: add `--timeout 3600`, and run it as a background command. Do not check on it: you are told when it ends.', 1, true) ~= nil, true)
end

T['the skill acts on what start prints, not on its exit code (#45)'] = function()
  local skill = H.read(SKILL)
  -- Claude Code shows no exit code for a command that exits 0, so an agent
  -- told to read one appended an echo of $?, and an allow rule for the tool
  -- no longer matched its command line.
  eq({ step(skill, 2):match('[Ee]xit %d'), step(skill, 2):match('[Ee]xit code %d') }, {})
  -- Nor does the skill bring the echo back.
  eq(skill:find('$?', 1, true), nil)
  eq(step(skill, 2):find('Act on the lines it printed; its exit code says nothing more.', 1, true) ~= nil, true)
  for _, case in ipairs({ '- A line that starts with `SESSION`:', '- `NO CHANGES`:',
    '- A line that starts with `OPEN SESSION`:', '- None of these: it failed.' }) do
    eq({ case, step(skill, 2):find(case, 1, true) ~= nil }, { case, true })
  end
  eq(step(skill, 1):find('Run it as it is, with nothing else on its command line and its values written out, '
    .. 'not in shell variables or `$(...)`: what it prints says what happened, '
    .. 'and a rule the user set to allow the tool may not cover it otherwise.', 1, true) ~= nil, true)
  eq(step(skill, 1):find('Every later command comes from what the tool prints, and is run in the same way:', 1, true) ~= nil, true)
end

T['the skill has Codex stage what the batch file says, and names no command that stages a whole file (#70)'] = function()
  local skill = H.read(SKILL)
  eq(step(skill, 7):find("The batch file asks you to stage the changes made for its comments. In Codex's sandbox that "
    .. "needs the user's approval: ask for it. If it is not given, say so in the reply to each comment whose change is not staged.", 1, true) ~= nil, true)
  eq(skill:find('git add', 1, true), nil)
end

T['the skill has an agent that waits in the background hear of a finish while it works (#56)'] = function()
  local five = step(H.read(SKILL), 5)
  local before = five:find('before you handle the batch, run the `NEXT` command as a background command with '
    .. '`--during <n> --timeout 3600`, where `<n>` is the number after `EVENT batch`.', 1, true)
  local handle = five:find('Handle the batch as its file says.', 1, true)
  local back = five:find('Then go back to step 4, unless that wait still runs.', 1, true)
  -- In the order they are done: an agent that reads them in another starts
  -- two waits.
  eq({ before ~= nil, handle ~= nil, back ~= nil }, { true, true, true })
  eq({ before < handle, handle < back }, { true, true })
  -- After FINISHED too.
  eq(select(2, five:gsub('Then go back to step 4, unless that wait still runs%.', '')), 2)
  for _, text in ipairs({
    'If it answers that it does not know `--during`, go on without it.',
    'read that file now, but act on it only at `EVENT finish`.',
    'undo what you began for that comment and reply `refused`, saying so.',
    'a reply is taken after the finish too, whatever a file says.',
    'A batch that comes now was sent with the finish: handle it as its file says, and start no wait with `--during`',
    'If you have acted on it already, do not act on it again.',
    'while you still handle a batch, run the command with `--during` again instead.',
    'If you have acted on the final comment already, there is nothing to do.',
    'ends with `EVENT superseded`, `EVENT closed` or an error while you handle a batch, first reply to every comment',
  }) do
    eq({ text, five:find(text, 1, true) ~= nil }, { text, true })
  end
  eq(step(H.read(SKILL), 6):find('If no wait of yours is running, or only one with `--during`,', 1, true) ~= nil, true)
end

return T
