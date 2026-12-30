// OpenCode's plugin of agent-review: the review skill, the command
// /agent-review:review that starts it, and the agent-review tool on the PATH
// of the commands the agent runs. Claude Code and Codex get the same from
// .claude-plugin/; OpenCode loads this file, as package.json's entry, from
// the copy it installed. @opencode/plugin is not a dependency in
// package.json: OpenCode supplies it to the plugins it loads.
import { Plugin, Skill } from "@opencode/plugin"
import { readFileSync } from "node:fs"
import { dirname, join } from "node:path"
import { fileURLToPath } from "node:url"

// This copy of agent-review, of which this file is opencode/plugin.js.
const root = join(dirname(fileURLToPath(import.meta.url)), "..")
const bin = join(root, "bin")
const skillFile = join(root, "skills", "review", "SKILL.md")

// The skill's text after its header, and the header's description.
function readSkill() {
  const text = readFileSync(skillFile, "utf8")
  const header = text.match(/^---\n([\s\S]*?)\n---\n/)
  if (!header) return { body: text, description: undefined }
  const description = header[1].match(/^description:\s*(.*)$/m)
  return { body: text.slice(header[0].length), description: description ? description[1].trim() : undefined }
}

// `path` with this copy's bin/ last, as Claude Code puts a plugin's bin/: an
// agent-review the user has earlier on the PATH is the one that runs. Once.
function withBin(path) {
  const folders = path ? path.split(":") : []
  return folders.includes(bin) ? path : [...folders, bin].join(":")
}

export default Plugin.define({
  id: "agent-review",
  async setup(ctx) {
    // OpenCode gives no PATH for a command that runs on a remote machine or in
    // a sandbox: one set here would take the place of the PATH it has there.
    await ctx.shell.hook("create.before", (event) => {
      if (event.env.PATH !== undefined) event.env.PATH = withBin(event.env.PATH)
    })

    // Hidden from the agent: a review starts only when the user asks for it.
    await ctx.skill.transform((editor) => {
      const { body, description } = readSkill()
      const id = Skill.ID.make("agent-review")
      editor.add({
        id,
        name: Skill.Name.make("agent-review"),
        description,
        path: Skill.Info.fields.path.make(skillFile),
        content: body,
      })
      editor.update(id, (skill) => {
        skill.autoinvoke = false
      })
    })

    // What the user types after the command is passed on as it is: the skill
    // takes --staged or --base <ref> from it, as Codex does from the message.
    await ctx.command.transform((editor) => {
      editor.add({
        name: "agent-review:review",
        description: "Open a review of your changes in Neovim [--staged | --base <ref>]",
        execute: async ({ sessionID, prompt }) => {
          const options = (prompt?.text ?? "").trim()
          await ctx.session.prompt({
            sessionID,
            text: `Load the skill agent-review with your skill tool and follow it. The user's options: ${options || "none"}`,
          })
        },
      })
    })
  },
})
