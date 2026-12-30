-- OpenCode's plugin (opencode/plugin.js), run under Node against a stand-in
-- for OpenCode: what it adds when OpenCode loads it. The stand-in records
-- what the plugin asks of OpenCode; that OpenCode still accepts it is seen
-- only in a run of OpenCode itself. Skipped when node is not on PATH.
local H = dofile('tests/helpers.lua')
local eq = MiniTest.expect.equality

-- @opencode/plugin as OpenCode supplies it, reduced to what the plugin
-- uses: define returns the plugin, and the makers return what they are given.
local STAND_IN = [[
export const Plugin = { define: (plugin) => plugin }
const maker = { make: (value) => value }
export const Skill = { ID: maker, Name: maker, Info: { fields: { path: maker } } }
]]

-- Loads the plugin, runs its setup with a context that records what it adds,
-- then runs what the test asks for, and prints the record as JSON. Its
-- argument is the plugin's file; its standard input, what to run.
local DRIVER = [[
import { readFileSync } from "node:fs"
import { pathToFileURL } from "node:url"
const plugin = (await import(pathToFileURL(process.argv[2]).href)).default
const run = JSON.parse(readFileSync(0, "utf8"))
const record = { id: plugin.id, hooks: [], skills: [], commands: [], prompts: [], envs: [] }
const hooks = [], commands = []
const ctx = {
  shell: { hook: async (name, fn) => { record.hooks.push(name); hooks.push(fn) } },
  skill: {
    transform: async (fn) => {
      const skills = new Map()
      fn({
        add: (skill) => skills.set(skill.id, { ...skill }),
        update: (id, change) => change(skills.get(id)),
        get: (id) => skills.get(id),
        list: () => [...skills.values()],
        remove: (id) => skills.delete(id),
      })
      record.skills.push(...skills.values())
    },
  },
  command: {
    transform: async (fn) => fn({
      add: (command) => {
        commands.push(command)
        record.commands.push({ name: command.name, description: command.description })
      },
    }),
  },
  session: { prompt: async (input) => { record.prompts.push(input); return {} } },
}
await plugin.setup(ctx)
for (const env of run.envs ?? []) {
  for (const hook of hooks) hook({ command: "true", cwd: "/", timeout: 1000, shell: "sh", env })
  record.envs.push(env)
}
// A string is what was typed after the command; anything else, no prompt.
for (const text of run.commands ?? []) {
  const prompt = typeof text === "string" ? { text, files: [], agents: [] } : undefined
  for (const command of commands) await command.execute({ sessionID: "ses_1", prompt, delivery: "steer" })
}
process.stdout.write(JSON.stringify(record))
]]

-- A copy of the plugin laid out as OpenCode installs it, the stand-in beside
-- it in node_modules, its SKILL.md the text `skill` when given. Returns the
-- copy's folder, its links resolved: Node gives the plugin its file's real
-- path, and a temporary folder can be reached through a link.
local function install(skill)
  local root = assert(vim.uv.fs_realpath(H.tmpdir())) .. '/agent-review'
  for _, path in ipairs({ 'package.json', 'opencode/plugin.js', 'skills/review/SKILL.md', 'bin/agent-review' }) do
    H.write(root .. '/' .. path, H.read(H.root .. '/' .. path), path:match('^bin/'))
  end
  if skill then H.write(root .. '/skills/review/SKILL.md', skill) end
  H.write(root .. '/node_modules/@opencode/plugin/package.json',
    '{ "name": "@opencode/plugin", "type": "module", "exports": "./index.js" }\n')
  H.write(root .. '/node_modules/@opencode/plugin/index.js', STAND_IN)
  H.write(root .. '/driver.mjs', DRIVER)
  return root
end

-- Runs the plugin of the copy `root` and returns what it added. `run` says
-- what to run after setup: `envs`, the environments the shell hook is given;
-- `commands`, what is typed after the command. `path` is Node's own PATH.
local function load(root, run, path)
  -- By its full path: the PATH given is Node's own, and may not hold it.
  local res = H.run({ vim.fn.exepath('node'), root .. '/driver.mjs', root .. '/opencode/plugin.js' }, {
    env = H.env({ PATH = path or vim.env.PATH }),
    stdin = vim.json.encode(run or {}),
  })
  eq({ res.code, res.stderr }, { 0, '' })
  return vim.json.decode(res.stdout)
end

-- Why the cases cannot run here, or nil: no node, or one older than 14.8,
-- which reads neither the plugin's ?? and ?. nor the driver's top-level await.
local unable
local function why_not()
  if unable ~= nil then return unable or nil end
  unable = false
  if vim.fn.executable('node') == 0 then
    unable = 'no node on PATH'
  else
    local out = vim.system({ vim.fn.exepath('node'), '--version' }, { text = true }):wait(10000).stdout or ''
    local major, minor = out:match('^v(%d+)%.(%d+)')
    major, minor = tonumber(major), tonumber(minor)
    if not major or major < 14 or (major == 14 and minor < 8) then
      unable = 'node ' .. vim.trim(out) .. ' is older than 14.8'
    end
  end
  return unable or nil
end

local T = MiniTest.new_set({
  hooks = {
    pre_case = function()
      local reason = why_not()
      if reason then MiniTest.skip(reason) end
    end,
  },
})

T['the plugin adds the skill, hidden from the agent, with its text and its file'] = function()
  local root = install()
  local record = load(root)
  eq(record.id, 'agent-review')
  eq(#record.skills, 1)
  local skill = record.skills[1]
  eq({ skill.id, skill.name, skill.autoinvoke }, { 'agent-review', 'agent-review', false })
  -- The text after the header, and the header's description.
  local text = H.read(root .. '/skills/review/SKILL.md')
  local header, body = text:match('^%-%-%-\n(.-)\n%-%-%-\n(.*)$')
  eq(skill.content, body)
  eq(skill.content:match('^\n# Review in Neovim\n') ~= nil, true)
  eq(skill.description, header:match('\ndescription: ([^\n]+)') or header:match('^description: ([^\n]+)'))
  -- The file's own path, so the agent is told the copy's folder.
  eq(skill.path, root .. '/skills/review/SKILL.md')
end

T['a skill file with no header is given whole, with no description'] = function()
  local text = '# Review in Neovim\n\nNo header here.\n'
  local skill = load(install(text)).skills[1]
  eq({ skill.content, skill.description, skill.autoinvoke }, { text, nil, false })
end

T["the plugin puts its bin/ last on the PATH of each command, once"] = function()
  local root = install()
  local bin = root .. '/bin'
  local record = load(root, {
    envs = { { PATH = '/usr/local/bin:/usr/bin' }, { HOME = '/home/me' }, { PATH = '/usr/bin:' .. bin } },
  }, '/opt/node/bin:/bin')
  eq(record.hooks, { 'create.before' })
  -- After the folders already there; never twice. A command with no PATH runs
  -- on another machine, which has a PATH of its own: it is given none.
  eq(record.envs[1].PATH, '/usr/local/bin:/usr/bin:' .. bin)
  eq(record.envs[2], { HOME = '/home/me' })
  eq(record.envs[3].PATH, '/usr/bin:' .. bin)
end

T['/agent-review:review sends one message that loads the skill with the options typed'] = function()
  local record = load(install(), { commands = { '  --staged ', '', '--base main', vim.empty_dict() } })
  eq(record.commands, {
    { name = 'agent-review:review', description = 'Open a review of your changes in Neovim [--staged | --base <ref>]' },
  })
  local start = "Load the skill agent-review with your skill tool and follow it. The user's options: "
  eq(record.prompts, {
    { sessionID = 'ses_1', text = start .. '--staged' },
    { sessionID = 'ses_1', text = start .. 'none' },
    { sessionID = 'ses_1', text = start .. '--base main' },
    { sessionID = 'ses_1', text = start .. 'none' },
  })
end

return T
