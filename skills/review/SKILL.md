---
description: Open a review of the changes you made in the user's Neovim, side by side, and act on the comments the user sends back. Only when the user asks for it.
argument-hint: "[--staged | --base <ref>]"
disable-model-invocation: true
---

# Review in Neovim

The user reads your changes in Neovim, comments on lines, and sends the
comments to you in batches. You change the code or answer each comment, until
the user finishes the review. This skill is written for Claude Code, for
Codex and for OpenCode; where they differ, a step names each.

## 1. Start the review

Run `agent-review start`, with `--staged` or `--base <ref>` if the user asked
for one, and nothing else from their words. Quote a ref for the shell.

Run it as it is, with nothing else on its command line and its values written
out, not in shell variables or `$(...)`: what it prints says what happened, and
a rule the user set to allow the tool may not cover it otherwise.

- Claude Code: the user's options are `$ARGUMENTS`, and the tool is
  `agent-review`, on your PATH.
- Codex: take the options from the user's message. The tool is
  `bin/agent-review` two folders above the folder of this file, run by its
  full path. If you do not know that folder, it is the one file matching
  `${CODEX_HOME:-$HOME/.codex}/plugins/cache/agent-review/agent-review/*/bin/agent-review`.
- OpenCode: the user's options are in the message that asked you to load
  this skill, and the tool is `agent-review`, on your PATH.

Every later command comes from what the tool prints, and is run in the same
way: the `NEXT` line and the batch file name the tool as `agent-review`, or by
its path when your PATH did not find it. Keep the name they use. If that name is
not found, because another agent started the review, or that path no longer
exists, because the plugin was updated during the review, run the same command
with the tool of this step.

## 2. Read what it printed

Act on the lines it printed; its exit code says nothing more.

- A line that starts with `SESSION`: a new review. Go to step 3. A `CLOSED`
  line after `NEXT` names, by its id, an earlier review that held nothing to
  send or answer and that no Neovim had open; this start closed it. Tell the
  user in one line.
- `NO CHANGES`: tell the user there is nothing to review, and stop.
- A line that starts with `OPEN SESSION`: a review is still open. Tell the
  user its `MODE`, its `DRAFTS` (comments not sent yet) and its `UNANSWERED`
  comments, and ask: continue it, or replace it. Replacing closes it and
  every other open or unreadable review, and their drafts can no longer be
  sent. A review that cannot be read is named on standard error: say so in
  the question. When several reviews are open, each has a block of its own:
  name each, and ask which to continue. Never choose for the user. To
  continue, give them its `OPEN` and `COMMAND` lines as in step 3; when several
  reviews are open, leave out `:AgentReview open` with no id, as it opens the
  newest review, which may be another, and give the `COMMAND` line for any
  Neovim already open. Then wait with its `NEXT` line. To replace,
  run `agent-review start --replace` with the tool of step 1 and the same
  options.
- None of these: it failed. Show the user the error. If it names a review
  that cannot be read, ask the user whether to replace it, as the message
  says. Delete nothing.

## 3. Give the user the review

Give the user the `OPEN` line exactly as printed, as a command for them to run
in a terminal. Then give them the other ways, as choices, not further steps:
or, in a Neovim already open in a folder of the repository under review,
`:AgentReview open` opens it; in one open in another folder, the `COMMAND` line
does, pasted after the user presses `:`, as it goes into their file as text
otherwise. Each command stands on a line of its own, after the words that say
where to type it, so that it can be copied as it is; the first is the `OPEN`
line as printed, without the word `OPEN`, and the last is the `COMMAND` line as
printed, without the word `COMMAND`. Put each command between backticks, and do
not indent it: an indented one is not highlighted. The message looks like this,
without the fence around it:

```text
Open it with this in a terminal:

`nvim -c 'AgentReview open <id> <repository>'`

Or, in a Neovim already open in this repository, run:

`:AgentReview open`

Or, in a Neovim open in another folder, press : first, then paste:

`:AgentReview open <id> <repository>`
```

If the tool printed `OPENED` instead, the review opened in the user's own
Neovim: say so.

If it printed `REFUSED`, the review is not open: your copy of the tool and the
one in the user's Neovim do not work together. Tell the user what the line
says, and stop: do not wait on this review, and leave the update to the user.

Never run the `OPEN` line yourself. It starts a Neovim you cannot see, which
takes the review, and the user's own Neovim then opens it read-only.

## 4. Wait for a batch

Run the command of the `NEXT` line with a time limit added:

- Claude Code and OpenCode: add `--timeout 3600`, and run it as a background
  command. Do not check on it: you are told when it ends.
- Codex: add `--timeout 600`, run it as a normal command, and check on it until
  it ends. If the user interrupts you, the wait ends and nothing is lost: run
  it again when the user asks.

Keep one wait running at a time. The last step of every batch file is this
same step, not another wait beside this one.

## 5. When the wait ends

Act on its first line:

- `EVENT batch`: read the batch file on the `FILE` line.
  - Claude Code and OpenCode: before you handle the batch, run the `NEXT`
    command as a background command with `--during <n> --timeout 3600`, where
    `<n>` is the number after `EVENT batch`. Do not check on it. It ends if the
    user finishes the review while you work; otherwise it goes on as the wait
    of step 4 once every comment has a reply. If it answers that it does not
    know `--during`, go on without it.
  - Handle the batch as its file says. With `AGAIN`, part of the batch already
    has replies: reply only to the comments on the `COMMENTS` line.
  - Then go back to step 4, unless that wait still runs.
- `FINISHED`, from that wait or after a reply: the user finished the review
  while you worked. If you have acted on the final comment already, there is
  nothing to do. Otherwise:
  - With a `FILE` line, read that file now, but act on it only at
    `EVENT finish`. Where it takes back a comment that has no reply yet, undo
    what you began for that comment and reply `refused`, saying so.
  - Reply to every other comment of the batch: a reply is taken after the
    finish too, whatever a file says.
  - Then go back to step 4, unless that wait still runs. A batch that comes
    now was sent with the finish: handle it as its file says, and start no
    wait with `--during` for it.
- `EVENT none`: the time limit passed. Go back to step 4; while you still
  handle a batch, run the command with `--during` again instead.
- `EVENT superseded`: another wait took over. If you started it yourself, go on
  with that one; otherwise stop, and tell the user another agent took the
  review over.
- `EVENT closed`: the review was replaced by a newer one. If the `CLOSED`
  line of your own latest start named this review, go on with the new
  review's wait. Otherwise stop, and tell the user.
- `EVENT finish`: the user finished the review. With a `FILE` line, read
  that file: it holds the user's final comment, and says what to do with it.
  Then say in a few lines what you did, and stop. If you have acted on it
  already, do not act on it again.
- Exit 1: show the user the error, and stop.
- It ended with no event line: it was interrupted. Run step 4 again only when
  the user asks.

When a wait with `--during` ends with `EVENT superseded`, `EVENT closed` or an
error while you handle a batch, first reply to every comment of the batch.

## 6. When the user says the review was sent

If no wait of yours is running, or only one with `--during`, run the `NEXT`
command with `--timeout 0`: it looks once and ends.

## 7. Codex, in a staged review

The batch file asks you to stage the changes made for its comments. In Codex's
sandbox that needs the user's approval: ask for it. If it is not given, say so
in the reply to each comment whose change is not staged.
