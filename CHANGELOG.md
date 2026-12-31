# Changelog

Every version of agent-review, newest first. A release is tagged on `main`, the default branch (`v0.1.42`). Between releases, `rc` holds development builds: each change to the Neovim plugin, the `agent-review` tool or the skill raises the last number of the version there (`0.1.43`, `0.1.44`, ...), so that the copies in Neovim, Claude Code, Codex and OpenCode, each updated on its own, can be told apart, and a release takes the version `rc` has then. The last number counts builds: before 0.1.42, development builds were 0.1.0-dev.1 to 0.1.0-dev.41. A change that only touches tests or documentation keeps its version and is not listed here.

## 0.16 - Files staged in part

*30 December 2026*

In a review of staged changes, the agent is told to stage its own changes and no others.

- **0.16.71** - In a review of staged changes, the agent is told to stage only the changes made for the comments, and to say in its reply when a file holds other changes that are not staged. Before, it was told to `git add` each file it changed, which also staged what you had kept out of it with `git add -p` (#70).

## 0.15 - Round the files

*29 December 2026*

The next and previous file keys go round at either end of a review's files.

- **0.15.70** - After the last file of a review, the next file key goes on to the first, and before the first, the previous file key to the last, in the sides and in the file panel. A count goes on round too: in a review of three files, `2<Tab>` on the second shows the first. Before, the keys stayed on the last or the first file, and a count stopped there. The messages "this is the last file" and "this is the first file" are gone (#68).

## 0.14 - OpenCode's remote machines

*29 December 2026*

A command that OpenCode runs on a remote machine finds that machine's programs.

- **0.14.69** - In OpenCode, a command that runs on a remote machine (`opencode machine`, behind OpenCode's flag `machines`) keeps that machine's own `PATH`. Before, the plugin gave it the `PATH` of the computer OpenCode's server runs on, with a folder that is only on that computer added (#49).

## 0.13 - Comments handled by their words

*27 December 2026*

The agent goes by the words of a comment, also when they do not fit the type it was sent as.

- **0.13.68** - A question whose words ask for a change, such as a follow-up "Make it 100, please", is handled as a change: the agent changes the code and replies `fixed`. A change request whose words only ask something is answered, with `answered`. Where the words leave it open, as "Shouldn't this be 100?" does, the type decides. Before, the agent was told not to change code for a question, and `reply` refused `fixed` for a question and `answered` for a change request. Both plugins need the update: the one in Neovim tells the agent this, and in an older copy of the agent's, `reply` still refuses those two (#64).

## 0.12 - Going from file to file

*25 December 2026*

Going from one file of a review to another no longer stops Neovim for up to a second.

- **0.12.67** - Neovim's bracket matcher, which highlights the partner of the bracket under the cursor, may search for 30 ms in the sides of a review, or for the user's own limit when that is lower. Before, it searched for up to 300 ms, several times as a file was shown, and Neovim stopped for up to a second at a long markdown file with the cursor on a bracket. A bracket whose partner takes longer to find is not highlighted there. In a review of staged changes, a file gone back to is shown without asking git for it again, unless git's index changed since: on a Windows drive under WSL that took 20 to 40 ms each time. The refresh key still asks (#66).

## 0.11 - Reloads that an autocommand breaks off

*25 December 2026*

An open review shows the agent's change also when an autocommand fails while Neovim reads the file again.

- **0.11.66** - When an autocommand fails while a changed file is read again, by Neovim 0.13's own file watcher or by any plugin, an open review shows the agent's text at once, or within a second. Before, the new side kept the old text with two empty lines after it, and `:w` wrote that over the agent's change. When one fails as a review opens, `:w` writes the file, where it was refused with E13, both sides have their colours, and a review that the agent's `start` opens shows its file. After one that uses Vimscript's `:throw`, `:w` is still refused, and the colours can be missing (#63).

## 0.10 - Replies still being written

*24 December 2026*

An open review shows a reply that was being written when it looked for replies.

- **0.10.65** - A reply that the agent's `reply` was still writing when the open review looked for replies is shown at the review's next look. Before, on a Linux disk, such a reply now and then stayed unshown, its comment at `waiting`, until another reply arrived (#62).

## 0.9 - Neovim 0.13

*22 December 2026*

The review works on Neovim 0.13.0 as on the Neovims before it.

- **0.9.64** - On Neovim 0.13, the help window and every list of keys name `\` and `|` as before, such as `\f`; before, they showed `<Bslash>f` and `<Bar>`. With the command-line window left open in another window, a reply from the agent is shown, `:AgentReview open` opens the review, the agent's `start` opens it in this Neovim, the keys that hide or show the file panel and lay the windows out again work, and a resize is laid out once the cursor leaves that window. Before, a reply and a resize waited until that window was closed, `:AgentReview open` was refused, `start` opened nothing in this Neovim, and the keys did nothing. On 0.13, `:AgentReview open` typed in Ex mode opens the review; before, it was refused. With `followwrap` in `'diffopt'`, a file keeps its `'wrap'` on 0.13 once the review shows another file or closes; before, it lost it. The `agent-review` tool starts Neovim with none of its runtime plugins, on every version; before, on 0.13 each command printed an error from Neovim's file watcher, with a stack trace, where Neovim's state folder could not be made. Known limits names Neovim 0.13's `W12` question, which comes by itself when the agent changes a file with unsaved changes (#61).

## 0.8 - Comments that outlast their files

*21 December 2026*

The comments of an open review are kept when its files are deleted, and a mistake in a field that can be left out hides no comment.

- **0.8.63** - A wrong value in a field that a comment or a reply can do without, as in a file written by hand, is left out when the file is read, and the rest is shown: the files a reply names, a comment's batch, and the comment a follow-up belongs to. Before, it stopped the thread window with a Lua error, or the comment was not shown. A follow-up to a comment that is not there is now a comment of its own; before, Send sent it though it was not shown. A review in a copy of its repository opens read-only and says where it was started. Before, comments could be sent there, and the agent's replies to them were refused (#43).
- **0.8.62** - When `comments.json` is deleted while its review is open, the review writes it back at the next save, Send or Finish, or when it is left, and says so. Before, Send said `no drafts to send` with drafts on screen, and the review had no comments once it was opened again. When the whole folder of the review is deleted, as by `git clean -fdx`, the text of the unsent drafts goes to the unnamed register at Send and when the review is left: `""p` pastes it. Before, the drafts were lost. As a guard against a power cut, each save now waits until the disk has the data, which takes a few milliseconds (#43).

## 0.7 - Opening a review from any Neovim

*20 December 2026*

A review can be opened in a Neovim that is open in any folder, with a command the agent gives.

- **0.7.61** - The agent also gives the whole command for a Neovim already open in another folder, `:AgentReview open <id> <repository>`, which `agent-review start` prints on a new `COMMAND` line. When several reviews are open, it gives that command for the one you continue. Before, the agent gave only the `nvim -c` line for a terminal and `:AgentReview open`, which looks in the repository of Neovim's own folder. Each command is asked for between backticks, so that Claude Code highlights it; before, the skill's example was indented, and a command copied with its indentation was not highlighted (#6).

## 0.6 - Commands an allow rule covers

*20 December 2026*

The agent is told to run the tool's commands in a form that a permission rule for `agent-review` covers.

- **0.6.60** - The skill and the batch file tell the agent to run each of their commands as a command of its own, with its values written out. Before, an agent could put the repository and the session in shell variables, which Claude Code's rule `Bash(agent-review:*)` does not cover, so that a reply was not let through by the rule (#59).

## 0.5 - Questions that fit the screen

*19 December 2026*

A question's text is broken into lines that fit the screen and stops at 10 lines, so that its buttons stay visible.

- **0.5.59** - The questions of Finish and Send break a long list of drafts or files into lines that fit the screen, and stop at 10 lines with `…`. A path wider than the screen is broken too. Before, under noice.nvim, the list was cut at the edge of the dialog, and with a longer one the buttons were cut off too; plain Neovim showed a list taller than the screen page by page before it showed the buttons (#58).

## 0.4 - Finishing while the agent still works

*19 December 2026*

A review can be finished while the agent is still working on a batch: the agent reads the final comment before it goes on, not only once the whole batch is done.

- **0.4.58** - Closing the tab of a finished review that has comments with no reply yet says how many: `1 unanswered; :AgentReview open <id>`, with the command that opens the review again where it fits on one line and works. Finish at the question a close asks says so too. Before, the tab closed without a word, and a reply that came later was easy to miss. `agent-review status` says `NVIM released` of a review that Neovim gave up, as when its tab closed; before, it said `seen`, as of one still open (#57).
- **0.4.57** - When you finish a review while the agent is still working on a batch, Claude Code learns of it between two of its steps: it reads your final comment before it goes on, leaves out what that comment takes back, replies to the rest, and then does what the final comment asks. Codex, and an agent with no wait running, learn of it at their next reply. Before, the agent read the final comment only once it had handled the whole batch. The tool has a new option for it, `wait --during <batch>` (#56).

## 0.3 - Copies that say when they do not work together

*17 December 2026*

A review is refused, in a dialog that says which copy to update, when the tool the agent runs and the plugin in Neovim do not work together.

- **0.3.56** - A review whose tool and Neovim plugin do not work together is no longer opened: a dialog says which side to update and to start a new review, and the agent's `start` prints `REFUSED` with the same words. Before, a newer tool's review was refused with an error that began with the file's path, and an older tool's review opened and could fail partway through. The dialog waits while you type, until Neovim is back in Normal mode. A review that is over still opens read-only, and the tools before 0.1.0-dev.4, which lose the final comment, are refused (#37).

## 0.2 - Reviews that follow Neovim's width

*17 December 2026*

A review's windows are laid out again when Neovim gets wider or narrower, and in a narrow one the old side stands above the new one.

- **0.2.55** - The setting `stack_sides_below` of 0.2.52 is now `stack_sides_when_columns_below`, which says what its number counts; the old name is no longer a setting (#7).
- **0.2.54** - `<localleader>e`, in either side and in the file panel, shows or hides the file panel at any width (`keys.diff.toggle_panel`, `keys.panel.toggle_panel`). Shown, the cursor goes into it, on the open file. Hidden with the key, it stays hidden until the key is pressed again; a panel hidden for want of room comes back by itself, as before (#7).
- **0.2.53** - The file panel is hidden while it would leave either side fewer than 40 columns, and comes back when there is room; with the other defaults, that is in a Neovim under 73 columns wide. Two new settings, in the group `hide_files_panel`: `when_sides_columns_below` sets the number, and `enabled = false` keeps the panel at any width, as before. A review that opens read-only with its panel hidden says why in a message (#7).
- **0.2.52** - In a Neovim where either side of a review would have fewer than 80 columns beside the other, the old side stands above the new one, each with all the columns; with more, they go back beside each other. With a file panel 32 columns wide, that is below 194 columns. A new setting, `stack_sides_below`, sets the number; `0` keeps the sides beside each other, as before (#7).
- **0.2.51** - When Neovim's width changes, a review's file panel gets its width, `panel_width`, again, and the old and new side are made equally wide, also when the change came while another tab was open. `<localleader>=` in either side, and `=` in the file panel, do the same at any time. `panel_width` is read each time, so a new value shows in a review that is open. Before, the new side took the whole change: going from 240 columns to 60 and back left the sides 25 and 181 columns wide (#7).

## 0.1 - The first version

*27 November - 16 December 2026*

Review what Claude Code, Codex or OpenCode changed, side by side in Neovim, and have the agent answer each comment: change the code, or reply. 0.1.42 is the first release; the lines below it are the development builds that led to it.

- **0.1.50** - Ctrl-C while `:AgentReview open` lists the changed files always stops it, and the message says `stopped by Ctrl-C`. Before, a Ctrl-C was lost when it came just as a git command ended, or while git compared or read a changed binary file, and the review opened anyway; otherwise the message was `git was killed by signal 9` (#31).
- **0.1.49** - The commands the agent is given during a review, to wait, reply and check the status, name the tool `agent-review` when the agent's PATH finds it, as in Claude Code and OpenCode. A Claude Code rule that allows `agent-review` now matches them; before, they named it by its full path, and the user was asked to approve every wait (#51).
- **0.1.48** - A file under review shows its text when it has a swap file and the configuration has a `BufReadPre` autocommand, and when such an autocommand fails. Before, its new side was empty and read-only. And when a `BufReadPre`, `BufReadPost` or `FileType` autocommand fails as a file that the agent changed is read again, the file shows its new text; before, it kept the old text, with empty lines at its end (#54).
- **0.1.47** - A comment that was sent stays on its line while the agent changes that line, or adds lines beside a blank one. Before, its mark went, and the panel counted it as lost, until the reply came (#53).
- **0.1.46** - When a file under review is read again, as after the agent changed it, the new side keeps its folds, those the user opened by hand included, and its wrapping. Before, a configuration that sets them for a file type, such as one that turns on treesitter folds, replaced the folds of unchanged lines with folds of the code, which could hide a changed line (#53).
- **0.1.45** - In the old and new sides, `<localleader>fc` finishes the review at once with the final comment `commit`, and `<localleader>ff` with none: no question, no window. Both finish nothing while drafts are left, and name them. `<localleader>fd` finishes as `<localleader>f` does, with no wait; `<localleader>f` now waits Neovim's `'timeoutlen'` for the longer keys (#52).
- **0.1.44** - The review skill acts on the lines `agent-review start` prints, not on its exit code, and has the agent run the command alone: a Claude Code rule that allows `agent-review` matches it, where before the agent added an echo of `$?` and the user was asked to approve every start (#45).
- **0.1.43** - OpenCode: `opencode plugin add` installs the skill, the command `/agent-review:review` and the `agent-review` tool, and the skill and the text after each batch tell OpenCode to wait in the background (#48).
- **0.1.42** - The first release, on the `main` branch and tagged `v0.1.42`, after 0.1.0-dev.41: its last number counts builds. Installs that follow the default branch get releases; development builds stay on `rc` (README, Install) (#41).
- **0.1.0-dev.41** - A review whose `comments.json` is gone after a Send says so when it opens, and takes no new comment until the file is back; Finish and `agent-review status` say so too, so the review cannot be finished, and `start` no longer closes it without asking. Before, its next comment took the id `C1` again: the old reply showed under it, and the agent was never asked to answer it. The commands a batch gives the agent name the tool from `session.json` only when its path ends in `/bin/agent-review`; otherwise they name `agent-review` (#42).
- **0.1.0-dev.40** - `:checkhealth agent-review` also tells of the repository Neovim's folder is in: how many reviews it holds, the newest one's state, and whether a copy at another version started it, with the version notice's words; a newest review that cannot be read is named with the reason. Outside a repository, or with no git, it says so in one line (#40).
- **0.1.0-dev.39** - `:checkhealth agent-review` shows a page: the versions of Neovim, agent-review and git (2.22 or later; 2.17 to 2.21 with a warning), whether the file panel can show icons, and what the settings were warned of, a key clash included before its window is made. Before, Neovim found no page (#40).
- **0.1.0-dev.38** - Nothing a user sees changes: the version notice moved from the review's layout code to `version.lua`, for the health page (#40).
- **0.1.0-dev.37** - `:AgentReview open` typed after `<C-o>` in Insert or Replace mode, or after `<C-\><C-o>` in a terminal, leaves you in Normal mode in the review, and the version notice, when there is one, shows. Before, Neovim went back to Insert mode in the review's new side: the next key typed went into the file, and `-- INSERT --` drew over the notice. An open that fails, or one that leaves the cursor where it was, still goes back to the mode it was typed in (#39).
- **0.1.0-dev.36** - When `start` opens a review while you type in the agent's terminal (Terminal mode), the message that says where the review is, or why it did not open, shows again once you leave Terminal mode. Before, Neovim's `-- TERMINAL --` drew over the message that says where the review is at once, and it was seen only in `:messages`, unless a plugin such as noice draws the messages (#36).
- **0.1.0-dev.35** - A file that is on one side only shows that side alone, the whole width beside the file panel, and its bar says why: `new · working tree · added`, `old · HEAD 1a2b3c4 · deleted`, `· no commits yet` or `· not on disk`. Before, the other side was a blank window, labelled `old · no such file` or `new · deleted`, and took half the width. Moving to a file with two sides shows both again; a comment, thread or help window open on a side that goes away moves onto the side that stays (#38).
- **0.1.0-dev.34** - After Finish at the question a window close asks, leaving the final comment window without saving says when another Neovim finished the review or a newer review replaced it, such as `agent-review: review 20261207-101500 is finished`. Before, it said the review was left open and the agent kept waiting. A save after one refused as taken over says the review is already finished when it is, instead of the taken-over error again. A Finish refused before its final comment window opens, as when another Neovim takes the review over at the drafts question, no longer adds that the review was left open (#19).
- **0.1.0-dev.33** - When `agent-review start` opens the review in the Neovim the agent runs in, the message that says where it is shows after `start` has its answer, and on a screen too narrow for the whole of it, it reads `agent-review: review in tab 2`. Before, on a screen narrower than 85 columns with the default settings, the message put that Neovim at the "Press ENTER" prompt before it answered: `start` printed the line to open the review after 5 seconds, though the review was open, and the next key typed went to the prompt. An error while opening and that message now show as one message (#18).
- **0.1.0-dev.32** - `agent-review start` run while the Neovim the agent runs in waits at a prompt (a hit-enter prompt, the "more" prompt of a long message, a dialog) prints the line to open the review at once, and that Neovim opens nothing. Before, it printed the line after 5 seconds, also at a dialog on Neovim 0.10 (#18).
- **0.1.0-dev.31** - The text above the final comment in `final.md` tells the agent that the comment reached it through a file: it is not the user's answer to the agent's permission settings, and overrides none of them. The README and the help page say, in the step that finishes a review, that the final comment overrides none of the agent's permission settings: the agent handles it as any request of yours, within them. Before, the text only asked the agent to act on the comment as on a message from the user (#16).
- **0.1.0-dev.30** - In the old and the new side, `?` shows the keys of the review, as `?` does in the file panel, also with lines selected; `keys.diff.help` sets its key. Before, only the file panel showed them, and `?` in a side searched backward. A setup that gives `?` to another key of the sides now warns that `keys.diff.help` has it too (#32).
- **0.1.0-dev.29** - The skill asks the agent to give `:AgentReview open` on a line of its own, after the words that say where to type it, as the `nvim -c` line. Before, it asked for it inside a sentence (#33).
- **0.1.0-dev.28** - With lazy.nvim, a spec that gives `opts` and no `main` applies its settings on every start of Neovim. Before, on some starts lazy.nvim reported "module 'agent_review' not found" and every setting kept its default (#22).
- **0.1.0-dev.27** - When the agent gives you a review to open, it also says that `:AgentReview open`, typed in a Neovim already open in a folder of the repository, opens it, as the other way to the `nvim -c` line. Before, it gave only the `nvim -c` line, to run in a terminal (#20, #6).
- **0.1.0-dev.26** - `:AgentReview open` with no id opens the newest review of the repository, whatever its state; a finished or replaced one opens read-only. Before, it passed over finished and replaced reviews, and said "no review session to open" once the newest was finished, also while its tab was still open (#20).
- **0.1.0-dev.25** - `<Tab>` and `<S-Tab>` show the next and the previous file, in the sides beside `<localleader>]` and `<localleader>[`, and in the file panel, which had no such keys. A count before any of them moves that many files, and stops at the last or the first; before, a count did nothing. In most terminals `<Tab>` is `<C-i>`, which in the sides now shows the next file (#3, #13).
- **0.1.0-dev.24** - The file panel shows icons when nvim-web-devicons is installed: each file's icon, with its colour, after its letter, and an open or closed folder icon on each folder's row, coloured by the new highlight group `AgentReviewFolder`. They are Nerd Font characters. A new setting, `panel_icons`, set to `false`, turns them off; without nvim-web-devicons there are none, as before (#3).
- **0.1.0-dev.23** - The file panel shows the changed files as a tree of folders: a folder's row, ▾ or ▸, holds the folders and files in it, a folder that holds one folder and no file is joined with it on one row, and in each folder its folders come first. `<CR>` on a folder's row closes it or opens it again; a closed folder shows its files' threads counted, and stays closed while the rows around it change. A file's row holds its name without its folder. Next and previous file, and the first file a review opens, follow the panel's order, and a step into a closed folder opens it. Before, the panel listed every file with its full path, in git's order (#3).
- **0.1.0-dev.22** - The file panel follows the file shown: when another file is shown, by the next or previous file key, `<CR>`, or a refresh that takes the open file off the list, the panel's cursor goes to its row, and a list longer than the panel scrolls to it. Before, the cursor was put there only when the review opened, and the highlighted row could be off screen. A redraw of the panel, such as after a reply or a refresh, keeps the cursor on the row of the same file, where before it kept its line number (#3).
- **0.1.0-dev.21** - A new setting, `final_comment`: set to `false`, Finish no longer opens the final comment window; once the drafts question, if drafts are left, is answered, the review is finished at once, with no final comment, as when the window is saved empty. So does Finish at the close and quit questions. The default, `true`, opens the window as before (#29).
- **0.1.0-dev.20** - A new setting, `panel_side`: set to `'right'`, a review's tab has the old side, the new side, then the file panel, from left to right; the panel keeps its width, `panel_width`. The default, `'left'`, puts the panel first, as before (#28).
- **0.1.0-dev.19** - A new setting, `agent_terminal = { open = false }`, the first of a group for an agent that runs in a terminal inside Neovim: set so, `agent-review start` run there no longer opens the review in that Neovim by itself, in a new tab; it prints the `OPEN` line, as for an agent outside Neovim, and that Neovim shows nothing. The default, `true`, opens it as before (#27).
- **0.1.0-dev.18** - A new setting, `ask_on_send`: set to `false`, Send no longer asks "<path> holds drafts and has unsaved changes."; it saves those files, then sends, and Finish's Send them does the same. A file that cannot be saved, or that Neovim is told not to save, still sends nothing. The default, `true`, asks as before (#26).
- **0.1.0-dev.17** - A new setting, `ask_on_discard`: set to `false`, `q` in a comment window or the final comment window no longer asks "Throw away this comment?", and `d` in a thread window no longer asks "Delete C<n>?". The window closes, or the draft is deleted, at once, and the text goes to the unnamed register, with a message saying so; the final comment window finishes nothing, as when it is left. The default, `true`, asks as before (#25).
- **0.1.0-dev.16** - A new setting, `ask_on_close`: set to `false`, closing a review's tab or quitting Neovim no longer asks whether to finish a review that is not finished. The review is left open, as Leave open leaves it, and the agent keeps waiting; a close says so in a message, "review <id> was left open; the agent keeps waiting". The default, `true`, asks as before (#24).
- **0.1.0-dev.15** - Finish pressed in a review that is already finished says "this review is already finished", as a message; when a final comment had been typed, it warns "your final comment was not sent; this review is already finished". Before, it said "this review is finished; it was not finished", as an error, also when another Neovim had finished the review first. A Finish that runs after a window of the review's tab closed no longer adds "review <id> was left open" for a review found finished at the save (#4).
- **0.1.0-dev.14** - When the agent starts a review from a terminal of your Neovim while the command-line window (`q:`, or Ctrl-F on a command line) is open there, its request to open the review is refused as busy before anything is tried; `start` prints the line that opens the review, as it did. Before, the request tried to open it and ended with an E11 error, which Neovim did not show (#2).
- **0.1.0-dev.13** - Under noice.nvim, a question is drawn apart from its buttons; it was drawn inside its first button. Ctrl-C at a question answers Cancel, as Esc does: at the drafts question it cancels Finish, at the question about unsaved files it cancels the Send, and at "Delete C<n>?" and "Throw away this comment?" it keeps the draft and the text. Before, at the drafts question, it ended Finish with an E5108 error and a stack trace (#8, #17).
- **0.1.0-dev.12** - Quitting Neovim (`:qa`, `:qa!`, `:wqa`, `:xa`) with a review open asks the close question of each review this Neovim can write, the current tab's first. Leave open goes on to the next, and after the last one, Neovim quits; Cancel keeps Neovim running and says "Neovim did not quit", and a `:wqa` or `:xa` stopped this way has written nothing; Finish keeps Neovim running and finishes the review, and its message ends "quit again". While a final comment window is open, a quit is refused and nothing is asked. Before, Neovim quit and the agent kept waiting (#12).
- **0.1.0-dev.11** - Closing a window of a review's tab with a Neovim command (`:q`, `:close`, `:only`, `:tabclose`) asks the close question once the window is gone. Cancel opens the review again where its tab was, at the file that was shown; Leave open closes the tab; Finish closes the tab and finishes the review, and says when it was left open after all, and that the text typed is in the unnamed register. Before, the tab closed and the agent kept waiting (#12).
- **0.1.0-dev.10** - `q` in the file panel and `:AgentReview close` ask first, for a review this Neovim can write: "Review <id> is not finished: the agent keeps waiting for it." Finish finishes it and then closes the tab, Leave open closes the tab, and Cancel, Enter, Esc and Ctrl-C keep it. A review that is finished, replaced, or open in another Neovim closes without asking. Before, the tab closed and the agent kept waiting for a finish that never came (#12).
- **0.1.0-dev.9** - After `:AgentReview open`, the message area says "agent-review: opening review <id>" at once, with a mark that turns while git lists the changed files, until the review's tab is shown or the open is refused. Before, the screen did not change until the tab appeared. A second open of the same review, asked from an agent's terminal meanwhile, is refused. At startup (`nvim -c`) the review opens as before, with no line (#14).
- **0.1.0-dev.8** - While both sides wrap long lines, blank lines go under the shorter side of each pair of lines, so that the two stand on the same screen rows. Before, a changed line that wrapped onto more rows in one side than the other left every line under it apart from its partner. The sides are still apart while the window's top line is a long added or deleted line, and while a line is typed in Insert mode (#10).
- **0.1.0-dev.7** - `<localleader>w`, in either side, turns wrapping of long lines on or off in both sides at once, for every file shown after it until the review's tab closes; the setting `wrap = true` starts every review wrapped. Before, the sides never wrapped: diff mode turned `'wrap'` off at each file. Each file leaves the review with the `'wrap'` it had before it, unless `'diffopt'` holds `followwrap` (#10).
- **0.1.0-dev.6** - Finish no longer asks "Finish the review?": it asks about drafts left, as before, then opens a window for a final comment to the agent. `:w` or `<C-s>` there finishes the review, with what the window holds as the final comment, or with none when it holds nothing; `q` cancels, asking first when something is typed; leaving the window finishes nothing and puts what was typed in the unnamed register. Before, there was no way to send the agent a closing comment (#11).
- **0.1.0-dev.5** - Nothing a user sees changes: Finish's steps were split, for the final comment window of 0.1.0-dev.6 (#11).
- **0.1.0-dev.4** - A finish can carry a final comment: the agent's `wait` prints a `FILE` line after `EVENT finish`, and the agent reads it and does what it says. Nothing in Neovim writes a final comment until 0.1.0-dev.6 (#11).
- **0.1.0-dev.3** - `agent-review start` closes an earlier open review that would lose nothing by being replaced - no draft, no comment without a reply, and no Neovim that has it open - and names it on a `CLOSED` line. Before, a review the agent had started and then committed past made the next start stop and ask about a review with nothing in it (#9).
- **0.1.0-dev.2** - The first time a review shows a file, each side's cursor goes to its own first change; a file you come back to keeps the cursor where it was. Before, both cursors were on line 1, which in a long file could sit inside the fold above a change thousands of lines down (#5).
- **0.1.0-dev.1** - The first version that installs as a plugin in Claude Code and Codex, with one skill: `/agent-review:review` in Claude Code, `$agent-review:review` in Codex. The agent starts a review of the working tree, the staged changes or a branch, and Neovim shows it in a tab of its own: the changed files, and the old and new side of each in diff mode. A comment on a line or a range is a change request or a question; drafts go to the agent as one batch, and its reply shows with each comment, in a thread where a follow-up can be written. Finish ends the review. `:AgentReview` opens, sends, finishes, closes and refreshes a review and lists its comments, and `setup()` takes the keys and three settings (#1).
