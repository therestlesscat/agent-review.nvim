# The loop: from an issue to a commit

Every change goes through these steps, in this order. Each step's rules come
first, numbered and short; under some, "Where these come from" keeps the case
a rule was learned from in this repository. Read the rules; read a background
when a rule's edge is unclear.

This loop was taken whole from the owner's sd-webui-forge-model-manager on
2026-11-26, where most of its rules were learned. Where its rules and this
repository's earlier ones disagreed, its rules were kept; what only this
repository needs was added.

**The plan doc** is a Claude Doc when the work is in Claude Code, and a
ChatGPT Page when it is in Codex (2.5). Every rule or background below that
names the plan doc or a Claude Doc means either. Where one names a tab, a
revision or an export, that is how a Claude Doc does it; a ChatGPT Page does
the same by its own means.

The rest - the code, its tests, the facts learned the hard way - is in
`AGENTS.md`; the five Neovims it is tested on are named in the README. A change to the loop is made here, never in memory
(9.4).

## The loop

1. **Take the issue** - search first; read the open issues on the same path.
2. **Write the plan** - in a plan doc: where, before and after, the
   alternatives, the checks, the commits; the questions last.
3. **Plan review** - a fresh agent reads each round before it goes to the
   owner.
4. **The owner's round** - read the doc and every thread; one write a round;
   back to 3 until the questions are answered.
   *Gate:* the owner's yes to post it and to start building, asked in one
   message once the answers are applied and the Final tab written.
5. **Post, then build** - the Final on its issue first; then one commit at a
   time.
6. **Prepare the commit** - the suite on all five Neovims, the version, the
   message, staged by path.
7. **Build review** - a fresh agent for each commit reads it against the plan
   as posted.
8. **The owner's review in localpr** - the owner types `/localpr:review`;
   every comment answered.
   *Gate:* the owner's yes. Commit, tag when it carries a version, and back to
   5 for the next commit.
9. **After the last commit** - push only when asked; before `/clear`, the
   session's learnings are proposed.

## 1. Take the issue

- **1.1** Every change has an issue before its plan is posted; work a check turned up gets one too. Repo maintenance - the agents' own files, as this file's move - needs none. The v1 build's commits are planned on issue #1.
- **1.2** Before drafting an issue, search every issue's title and body, and the history's "Fixes #N" and "Refs #N", unpushed commits included. A finding goes on the issue that already holds it.
- **1.3** Before a plan's first draft, read the open issues on the same path, its "Related issues" first. An issue whose gain another open issue takes is planned with it, each part's gain weighed with the agreed follow-ups done; the smallest change is tried on a prototype before a larger one is designed.
- **1.4** Issues grouped together still come one at a time: each planned, built and committed on its own. Two in one plan only when that is clearly faster, saying why.
- **1.5** An issue asked for in the middle of a task is filed at once, with no plan. Only the half that is new; the issue holding the rest is named; a word with two meanings goes under "To decide" and is asked. No text is shown for approval first; the reply gives the link and the reading taken. An ask that names keys or a feature the code already has is checked against the code first, and when it reads as already done, its reading is asked before it is filed.
- **1.6** A new issue gets a type (`bug`, `enhancement` or `code-refactor`) and an area. `next` (the next release's work, about ten issues, bug fixes mixed with changes a user sees) or `backlog` (the shortlist for the weeks after) goes on only when the owner places it; an issue with neither waits for later. Issues planned together are sub-issues of one parent issue. A label is created on GitHub when it is first needed.
- **1.7** An issue lets someone take it up without redoing the work: what the user sees; why, with the code by file, function and line; every case seen, by the shape of its data; how to see it, with a made-up example; what a fix touches; what is not yet known. Its text follows 5.4. Before a draft is shown, each section is checked to be there, and what was seen is told apart from what was counted or read from code.
- **1.8** An issue that does not reproduce, or works again with no commit shown to fix it, is not closed: it gets a comment - what was tested, on which Neovim and which agent, what would settle it - and the labels `investigate` and `low-priority`.
- **1.9** An ask that can be read more than one way is taken in one reading, and the reply says which.

## 2. Write the plan

- **2.1** No code change unless asked. Suggest improvements only when invited. Ask before changing anything, and say what you are about to change.
- **2.2** No change without an approved plan. "Start on X" asks for a plan, not code; an issue's own "What" is not one.
- **2.3** A plan says where each thing lives and how it is stored; what each change does, function by function, before and after; the alternatives, pros and cons side by side; what is old and what this work makes new; what it costs (the supported Neovim versions, both agents - Claude Code and Codex - and review sessions or comments already saved on disk); how it is tested, each check failing on the old code first; the commits in build order; the version of each, once versioning exists.
- **2.4** A plan that adds a setting says what changing it does to work under way: a review already open, a reply being waited on.
- **2.5** A plan is a doc the owner can comment on - a Claude Doc when the work is in Claude Code, a ChatGPT Page when it is in Codex - and the doc is the plan. Chat gets a short line and the link; a comment is answered in its own thread.
- **2.6** What before where: a part's job in plain words, its code name after or in a closing "Code:" line. A "Words this plan uses" table when more than a few codebase terms; actions named as the user meets them ("press `<leader>c` on a visual selection"), not by the function they call; a mechanism told as a short story - what happens, the moment it goes wrong, how likely; tests as situations - today, after, new or a guard - with "fails first" and "guard" said once; each part opens with an italic "In short:" line or two, the part in plain words, written in the same write as the part and left out of the Final tab; file:line only where it helps look something up.
- **2.7** The usual headings - Words this plan uses, What and why, the change, what it costs, tests, version and not in this issue, Questions - each kept short. Cut repetition, never data.
- **2.8** A change to how something decides (a flow, a branch, a fallback, a race) gets a diagram of the old logic and the new, drawn in the first draft, never asked about. The Final tab carries it as mermaid.
- **2.9** A plan that adds UI - a window, a buffer, a float, a sign, virtual text, a keymap or a command - says what it shows, what each line or row holds, what each key does, and what is shown while work is running and after it ends; with a mock-up.
- **2.10** Every suggestion - an option recommended, an idea for scope, a question's recommendation - gets a for and against table of its own, and how complex the change is, lines of code one measure, not the measure: files and shared modules touched, new state or storage (a setting, a file format), new moving parts (a watcher, a job, a server), what else runs through the code, the tests, both agents. A proposal names what a new thing contains and why it exists, before its costs.
- **2.11** Questions are design decisions, numbered, each with a recommendation, each standing on its own: its terms and why they matter explained first, with a concrete case of what goes wrong. What only presents the plan - a diagram, a table, a mock-up - and costs minutes is put in the draft, not asked, and the round's line says so.
- **2.12** Dropping something the owner asked for is asked as a removal: named, said to be the owner's ask, keep or drop. Size is shown as cost, never as the reason. A yes to the larger choice is not that answer.
- **2.13** Scope is the owner's: asked about a shared part, show the code shape before changing anything. A behaviour change found inside a refactor becomes its own issue unless the owner folds it in.
- **2.14** A plan stays on its own finding. Anything beyond it, from a reviewer or a side agent, goes to the owner as a question of its own, with its cost, before it enters the plan.
- **2.15** "Unchanged" in a plan means byte for byte: code the plan calls unchanged is not moved into shared helpers while building.
- **2.16** A plan that moves an existing function's steps into a shared helper names the checks covering each moved path, and adds a guard, run on the old code, for a path none covers. Each moved step is broken against the suites as they stood before the change, not the change's own.
- **2.17** A plan that removes a function, a command or a setting searches `AGENTS.md`, this file and the memory notes for it.
- **2.18** The plan lists its commits, 200 to 400 lines each with tests, in build order: part, files, checks, size, version, what it needs built first. Each is a part that works on its own. Over about 600, the plan says why it cannot be cut further, and the owner decides. A size counts each check with its setup; tests are about 70 % of a part, and estimates here have run low (background below).
- **2.19** A planned check is read against the rules of what it drives before the plan goes out, so it is not one that cannot run.
- **2.20** A new plan for an issue that already has a plan doc is a new root tab in that doc, after the old root and linked from its byline.
- **2.21** A waived plan doc moves the plan into the chat, written as the doc would hold it. It waives nothing else: choices asked, a fresh review, an explicit yes, a build review against it. A waived doc does not mean the work should be done as fast as possible.
- **2.22** A bug fix's plan proposes a live check in a running Neovim, before and after: the failure seen with the old code, gone with the new. A plan that would skip it asks that as a question, with a recommendation. A live check writes only what the owner names, and can make its own case where none exists.
- **2.23** Every suggestion of a new issue - a plan question, a reply, a finding - says how complex folding it in would be, in the first draft. A follow-up that is researched and cheap is offered for folding, with its cost (2.14), rather than filed.
- **2.24** Before offering readings of a rule, trace how the value it reads is built, from the code and the data, and have a fresh agent derive the readings from the code, not from yours.
- **2.25** A plan that says which existing checks a change breaks has run the whole suite on its prototype, not one test file.
- **2.26** A baseline for a measurement is taken on an untouched copy of the code before the change, never on the prototype with its switches off.
- **2.27** An open question the issue lists as not yet known is answered in the plan's first draft. When the answer is a limit the user will see, the plan asks whether to remove it, with its cost; it does not only document it.

### Where these come from

- **2.18 Commit sizes here.** Tests were about 70 % of a part (950 of 1,311 lines in 4d and 4e, 414 of 599 in 6a), and estimates ran low: 420 became 642, 550 became 669, 430 became 599. Commit 7, planned at 550 lines, landed as 4,384 in ten commits; its part 7d became 1,166 against 600 (729 of them tests), and 7f 669 against 350. Commit 9 went the other way: planned at 960 lines, it landed as 734 (475 of them tests), its parts 13, 300, 189 and 232 against 30, 300, 280 and 350. Commit 10, planned at 1,470 lines in four parts (300, 320, 550, 300), landed as 1,674 (365, 328, 668, 313), 1,150 of them tests. Commit 11, planned at about 320, 400 and 520 lines, landed as 308, 214 and 426 (184, 123 and 204 of them tests), with a 35-line license commit after it. Commit 12, planned at about 280 and 480 lines, landed as 322 (all of it tests) and 578 (170 of them tests; the help page 401 against about 380). Issue #5, planned at 170 to 220 lines, landed as 130 (97 of them tests). Issue #9, planned at 250 to 350 lines, landed as 278 (194 of them tests), with a 1-line WORKFLOW.md commit after it. Issue #11, planned at about 240, 130 and 500 lines, landed as 174, 170 and 517 (110, 117 and 323 of them tests). Issue #10, planned at 310 to 390 and 330 to 420 lines, landed as 342 and 322 (253 and 188 of them tests). Issue #14, planned at about 420 lines (350 to 550), landed as 432 (328 of them tests). Issue #12, planned at 250 to 330, 340 to 440 and 330 to 430 lines, landed as 378, 490 and 452 (267, 311 and 269 of them tests); its fourth commit, planned at 20 to 40 for #8 alone, was planned again at 170 to 230 with #17 folded in and landed as 158 (111 of them tests). Issue #2, planned at 35 to 50 lines (30 to 40 before its plan review), landed as 40 (34 of them tests). Issue #4, planned at 100 to 160 lines, landed as 168 (136 of them tests), with a guard case added after its build review. Issue #21, planned at 300 to 380 lines, landed as 402 (188 of them tests), with a 5-line WORKFLOW.md commit after it. The settings of #23, #24 to #29, planned at 150 to 200, 180 to 240, 100 to 150, 130 to 160, 100 to 150 and 180 to 250 lines, landed as 190, 149, 129, 149, 128 and 318 (115, 94, 95, 66, 74 and 224 of them tests); #29 grew by three cases its build review asked for.
- **2.26 A baseline.** On 2026-12-01, a "baseline" run on #10's prototype, which already held the reset, showed an older bug (files leaving the review `nowrap`) that an untouched copy of HEAD did not have.
- **2.27 A limit only documented.** Round 1 of #10's plan measured that wrapped sides drift apart and only said so in the help page; the owner commented: "i assume that this issue is handled here". The padding that fixes it became a round 2 question and a second commit.
- **2.5, 2.21 Codex and the plan doc.** Until 2026-11-26 this repository's AGENTS.md sent every plan made in Codex down the waived-doc path, as Codex cannot write Claude Docs. The loop taken from sd-webui-forge-model-manager plans in a ChatGPT Page there, and its rule was kept.

## 3. Plan review

- **3.1** Every plan round is read by a fresh agent before it goes to the owner: handed the doc, pointed at the code, `AGENTS.md` and this file, never the conversation or the author's conclusions. It looks for what the plan assumes without saying.
- **3.2** Two or more when one would take over about 7 minutes (A.1), asked first with the cost (A.2). Each gets the doc exported to one file, the files and functions to read, about 30 tool calls, a numbered list for its report, and the contract between the halves.
- **3.3** What it finds is surveyed and dealt with in the round's one write; the message to the owner names it, and the agent's cost.
- **3.4** A reviewer's fix is read for what it newly allows before it enters the plan. Before code that cleans up, look for not making the thing. When fixes start stacking on fixes, step back and look for the simpler model that removes the need for them.
- **3.5** A design question that comes up while building, its facts not yet run or read whole, gets one research agent first, then one round.
- **3.6** A condition a reviewer puts on a fix ("this still needs X") goes into the plan with the fix, or the plan says why not and the owner is told.
- **3.7** One review a round, as 7.6 says for a commit: its fixes go to the owner, not back to a reviewer.
- **3.8** A review's findings are sorted before they enter a plan. Everyday faults go in. A rare timing case, or one only a hand-made file reaches, goes on the plan's list of what it does not do, unless its fix is a line or two with no new state; the round says which went where.
- **3.9** A plan review is asked to build the change in a scratch copy and to try the plan's cases there, with probes of its own. Running whole test files with a new value as the default is asked only when the plan claims nothing else depends on the old behaviour.

### Where these come from

- **3.8 Sorting findings.** On 2026-11-26, commit 9's plan took in every finding of two plan reviews, and grew from 4 parts and about 1,070 lines to 5 parts, about 1,430 lines and 28 checks, mostly for rare cases; the owner had it trimmed back.
- **3.9 A prototype in the plan review.** On 2026-12-03 and 04, every plan review built its change in a scratch copy. #28's probe found the panel opening 40 columns wide under `winwidth=40`; #29's found that a finish that throws left the review held in that Neovim, its lock kept, until it quit. #28's runs of 14 test files with the new value as the default found only test helpers that find windows by position.

## 4. The owner's round

- **4.1** A proposal needs an explicit yes. Moving on to something else is not one.
- **4.2** When the owner says they responded, in any words - "yes to all", or "comment" alone - read the doc since your last read and every comment thread before doing anything, and compare it with what they said in chat. Other sessions may have answered comments or edited sections. A revision that jumped past your own writes means someone wrote - the owner or another session - and is read before going on.
- **4.3** The doc is edited in place - not struck, boxed or put in a tab; the doc's version history keeps every round. A round's edits go in one write, after the owner's last read: the doc is read since the last revision and its comments listed just before it, only the changed blocks are replaced - never a whole tab - and every answer the owner typed in the doc is carried over. A line under the byline names each round and what prompted it. A round that changes a decision rewords every stale question and draft line in the same write. The plan ends with its questions, numbered, each with its recommendation and, once given, its answer beside it.
- **4.4** Answered questions are not a yes to build. The answers go into the doc in one write, the Final tab is written, then one message asks to post it and to start building.
- **4.5** Anything found later that changes the plan goes back as a plan. A rule changed while building goes to the owner when it is found, before building goes on; with the owner away (5.12), it is listed at the end as a question.
- **4.6** "A" or "Y" on a question with no lettered options, or "AR" on any, means its recommendation; on a question with lettered options a letter means that option; "ar all" answers every open question, the chat's included, as recommended. Short answers in a row ("y y n", "ar ar") go by question order; one "y" to two numbered questions answers the first, so say so and ask the second alone. Say the reading in one line and go on.

## 5. Post, then build

- **5.1** An approved plan goes on its issue as a comment: the doc as it stands, every answer applied, in markdown with its headings, tables and code kept. Its text is written first in a tab of the doc named Final - the questions as a Decided list, no rounds line - read there, and posted only on the owner's yes. A second comment gets a tab too; a round of changes is never a tab.
- **5.2** The Final tab's export is cleaned: the byline's name goes, its date stays; "Recommended" becomes "Chosen"; a line pointing at a question goes. Nothing the owner said goes in - no answers, no quotes of comments or chat. The text is taken from the doc's export, not retyped; the ask says it was checked for personal information. An open question is resolved into the plan as a decision; one whose answer would change the text goes back to the owner. Before the Final is asked for, each check, break and table line is read against the Decided list; a line a decision made stale is reworded in the same write.
- **5.3** No code before the comment is up. A yes to build is no leave to skip the post: unanswered, it is asked again.
- **5.4** Public text - an issue, a comment, a commit message, a changelog line, test data - holds no personal information: no one's name, email, account or user name. An example is made up. An edit is no removal: GitHub shows an issue's edits. A path starts inside the repository; never a drive, a home or a user folder. A fixture's sources have neutral names.
- **5.5** Issues it depends on are created first and named at its top; follow-ups go under "Not in this issue". Two issues in one plan get one comment, on the first.
- **5.6** Posted with `gh.exe issue comment <N> --repo therestlesscat/agent-review.nvim --body-file <file>`. A doc tab posted as an issue is renamed "#N title". The posting account is confirmed as therestlesscat first.
- **5.7** One commit at a time (or, grouped, 7.8): built, the suite run (6.1), its checks proven on the code before it, and committed on the owner's yes before the next is started.
- **5.8** An approved check is never weakened or replaced in code; it changes only by going back with a question. A check rewritten to observe the same thing another way needs no question: it is named in the commit ask and in the issue comment of changes made while building. A check that would test something else, or less, still goes to the owner.
- **5.9** A case of the same fault found while building is this issue's: a plan round and a commit, not a follow-up issue. A problem found along the way is said to be new (this work's, with its commit) or older: this work's is fixed here; an older one becomes its own issue unless the owner folds it in, or the fix removes it anyway.
- **5.10** A round found while building - a review's fixes, a redesign - is planned as commits too. Nothing is stacked into one unsplittable commit.
- **5.11** A change to the plan found while building goes in a second comment saying what changed, never an edit of the first. A second comment for build details is offered, not assumed, with its text already written in its tab, so the yes covers the text.
- **5.12** Told "I'm away, proceed": build, review and live-check; a commit waits for the owner's localpr review, so the work stops at the first prepared commit. Posting, filing and pushing wait. Every departure from the plan is listed at the end as a numbered question, never among the fixes.
- **5.13** Asked whether the found issues are finished, answer about the plan's agreed items first; a new finding comes after, as a question of its own.
- **5.14** A live check the plan names runs before the localpr review, also one written as the owner's: what depends on the owner's own setup (a plugin such as noice) is run by the agent in tmux under their configuration, its state and cache folders in the scratchpad.
- **5.15** Each case a live check's report lists as not covered is run, said why it cannot be, or asked about, in the same report. A planned live check runs before the last commit is asked for.
- **5.16** Public comments stay factual - what was done, where it is - with no thanks and no pleasantries.
- **5.17** Steps for the owner's own check are numbered: the setup as commands to paste, or named as the agent's where it runs them, one action a step with what it shows, the files and keys by name, then the teardown. A step that needs a workaround says why, and whether the owner chose it; the steps say when the state the check needs is gone.
- **5.18** A plan posted on its issue says its checks as planned, never as done; a second comment reports a check once it has run.
- **5.19** The parts of an approved plan are built in the same session, from the same doc: no new doc or session for the rest of a plan. When a change is decided, go to building; findings beyond it go on a list, put to the owner with the commit they belong to (2.14, 2.23, 5.9), not into a new part or plan.

### Where these come from

- **5.2 A stale line in a Final.** #12's posted plan kept check 6's "two buttons, Leave open the default" after Decided 2 and 6 chose one dialog with Cancel the default; it was found while building.
- **5.8 A reworked check.** On 2026-11-26, two checks of commit 9 were rewritten while building: a timer found by wrapping `vim.uv.new_timer` instead of `vim.uv.walk`, which crashes 0.10.0, and a lock test picking its timer by its repeat. The owner: "unless the change make something drastically different from what i knew, it should be okay."
- **5.14 A check left to the owner.** #14's plan left how its loading line looks under noice to a manual check in the owner's review. There the owner saw no loader: noice's box cut off the mark at the end of the line. A tmux run under the owner's configuration showed it, and after the fix showed the mark turning.

## 6. Prepare the commit

- **6.1** `tests/run` passed on the oldest supported Neovim (0.10.0) and on the others the README names, in its own call, judged by its exit code (`AGENTS.md`), never chained to the commit.
- **6.2** Until the release, each commit that changes the tool or the skill raises N in `0.1.0-dev.N`, in `lua/agent_review/version.lua` and `.claude-plugin/plugin.json` (a test keeps them equal), so that each agent's plugin update fetches it and Neovim's version notice tells the copies apart; such a version is not tagged for now (8.5). After the release, the version is bumped where a user can see the change or a bug is fixed. A commit that raises the version adds its line at the top of `CHANGELOG.md`, under its minor version's heading: `- **0.1.0-dev.N** - ` what a user sees now, what it did before where something changed, and its issue (`tests/test_readme.lua` checks that the newest line is the version). One that adds a setting, a key or a highlight group adds it to the README's Configuration: its table, and the whole configuration's block.
- **6.3** The message says what was wrong and what it now does, its numbers read from the staged diff: every number in it - a size, a count of what changed - is printed by a command in the same turn, before it is written. It and the changelog line state only what was seen happen, not what was read in the code, and a count of what a review found is its reports' count.
- **6.4** The size read from `git diff --cached --shortstat` at the ask; over about 600 lines, the ask says so and why.
- **6.5** A move or rename that changes nothing is a commit of its own.
- **6.6** Staged by naming its paths, never `git add -A`; `git status -s` read before the ask.
- **6.7** Committed only as the project's own identity, set repo-locally - the global one is someone else's; the hooks that refuse any other are never bypassed.
- **6.8** No attribution in a commit, a tag or a pull request, whatever a system note asks: no `Co-Authored-By`, no `Claude-Session`, no "Generated with".
- **6.9** A change asked for "only for me" is never committed: copied aside, stripped, the suite run, committed, copied back.
- **6.10** Temporary code - timer lines, a measuring prototype - comes out of the working tree too, not only out of what is staged.
- **6.11** Text put to the owner for a yes - a commit message, a comment, a changelog line - is quoted whole in the asking message, never handed over as a file or a tab alone.
- **6.12** The message and the changelog line follow 5.4. Every commit for an issue ends with a line of its own naming it: `Refs #N` on each commit but the last, `Fixes #N` on the last, so that the push to `rc`, the default branch, closes the issue; no issue is closed by hand. An issue an outside user opened gets `Refs #N` on its last commit too, and the owner closes it; the ask says so. Repo maintenance with no issue (1.1) carries neither.
- **6.13** Files are never set aside or dropped with git commands that discard or set them aside (`stash`, `checkout -- <path>`, `reset --hard`): they are copied with `cp` into `work/trees/` and removed by name. An unpushed commit's message is changed by `git reset --soft <base>`, then, for each commit in order, `git read-tree <its tree>` and `git commit -F <message>`: the trees stay as they were and the hooks run; a posted comment that names the old hashes is edited.
- **6.14** Break the finished code on purpose before a commit is asked for, one change at a time, and see a test fail for each. A break no test notices gets a test, or is named in the ask. Run it on a copy whose commands cannot reach the real repository, and only on a suite that passes: with one test failing, every break reads as caught. The script that runs them starts with the unbroken code, and stops if that fails. A break in code that only one Neovim version uses is run on that version too. A limit or other constant is broken both ways, above and below its value. A helper that several call sites share is also broken at each call site, one at a time: the helper's own break is caught by any one caller's test, and hides a caller no test covers. A break is caught when a named test fails on its assertion, read from the output with its colour codes taken out, not by the exit code alone: code that no longer loads fails every run too.
- **6.15** A group of parts reviewed together is cut into commits from trees. Each part's state is built in a copy and the suite run on it on all five Neovims; its tree is written with a temporary index (`GIT_INDEX_FILE`), and each is committed with `git read-tree <tree>` and `git commit`, so the hooks run. The Windows drive shows every file as executable: each file's mode is taken from the base commit. A part's tree can also be made from the finished code, by a script that takes the later parts out; its suite passing on all five Neovims shows the cut is whole.
- **6.16** Those trees, and the break scripts, go in `work/trees/`, which is git-ignored, not in the scratchpad.

### Where these come from

- **6.13 A stash.** One `git stash`, run to drop a test file, held the whole staged group, which came back identical only by luck. The rule names the commands that discard or set files aside, not every `reset`: `git reset --keep <new tip>` refuses when the working tree would be overwritten.
- **6.16 The scratchpad is cleared.** A reboot clears `/tmp`, and on 2026-11-26 took the trees of two parts of commit 8.

## 7. Build review

- **7.1** Once the suite passes, with the commit prepared (step 6), a fresh agent reads the staged diff - version, changelog and message included - against the plan as posted (the Final tab and any later comment on its issue), never the conversation: what the plan calls unchanged, what it names as a check, a rule it keeps. A waived doc's fix is read against the plan as agreed in chat.
- **7.2** Two or more reviewers, split by area, by halves or by question (for example "against the plan" and "what it reads and writes"), by A.1's measure; under it, one, and the ask says why. Each split agent is given what 3.2 lists. Asked first, with the cost (A.2).
- **7.3** A new agent for each commit, never one resumed from the commit before.
- **7.4** The reviewer runs breaks in a scratch copy as well as reading.
- **7.5** What it finds is surveyed and fixed in the same commit; the commit is asked for with what it found and what it cost.
- **7.6** One review round - its one or several agents (7.2) - per plan round and per commit (or, grouped, per group: 7.8). Its fixes are not sent back to a reviewer: what changed after the review, which no agent has read, is named in the ask, and the owner reads it there or in localpr.
- **7.7** The owner may waive the build review of each commit for one fresh review of all of them at the end, which reads each commit against what it changed; its fixes are one more commit, reviewed in localpr like the rest.
- **7.8** For a long change, the owner is asked whether to group the reviews: parts built about three at a time, each with its tests and breaks, one build review of the group, the owner's localpr review of the group, then its commits on one yes, cut from trees (6.15).
- **7.9** A reviewer that runs tests gets a copy with `deps/` already in it, so it needs no network. A copy links it (`ln -s <repo>/deps deps`): one that skips `.git` also drops `deps/mini.test/.git`, and `tests/run` then tries to fetch mini.test again, fails, and runs no test. A copy of the staged change is made with `git checkout-index -a --prefix=<copy>/`. `git apply`, run in a folder inside the repository, skips every path outside that folder and still exits 0; it says `Skipped patch` only under `-v`. Copies that link one `deps/` run `tests/run` one at a time: each run checks mini.test out (`git -C deps/mini.test checkout`), and a second run at the same moment fails with exit 128 on `deps/mini.test/.git/index.lock` (seen 2026-12-04).

### Where these come from

- **7.6 Review after review.** This repository's AGENTS.md sent a fix made after a build review back through a fresh review, until a round changed no code. The owner, of what it did here (2026-11-26): "it was keep doing agent review after another where agent suggest something, it make the change and then send it back to agent again, i think one time it went around 4 times before i stopped it". Of that rule, only its last line was kept, in 7.6: the ask names what no agent has read.
- **7.9 A copy made with `git apply`.** On 2026-12-02, #2's build reviewer was handed a copy under `work/trees/` with the staged diff applied by `git apply`; every file stayed as at HEAD. The reviewer found it with `cmp`; the author's breaks had run on another copy, made with `cp`.

## 8. The owner's review in localpr

- **8.1** Once the change is prepared and its build review and any planned live check are done, the owner reviews it uncommitted in localpr, before the commit.
- **8.2** Its `--check` is run first and read against `git diff --cached --shortstat`: on a tree already committed it shows 0 files. Then the owner is asked to type `/localpr:review`: the skill cannot be loaded by the agent, and the page is never started for them. That message quotes the proposed commit message whole (6.11), so the owner's yes after the review answers both; the yes still has to say they reviewed it.
- **8.3** Each comment gets a reply on the page; a fix goes back through the suite; the ask names what the review changed.
- **8.4** A finished review with no comments is not the commit's yes; a page that stopped without Finish review is no review.
- **8.5** Committed only on the owner's yes, and tagged when it carries a release version (6.2). The next commit goes back to building in step 5; the plan is posted once.
- **8.6** Since commit 11c (2026-11-27), agent-review.nvim replaces localpr in this step; the rules stay the same. The agent runs `bin/agent-review start --staged` from the repository, reads its `FILES` count against `git diff --cached --shortstat`, and gives the owner the `OPEN` line with the commit message quoted whole (6.11); then it waits in the background and answers each batch as the skill says. Finish ends the review (8.4). A review still open from an earlier commit is named by its id and what it reviewed, and the owner is asked whether to replace it (`start --replace`) or continue it: closing its tab does not end it (#9). A commit made before its review is finished leaves that review open: its wait is stopped, and the reply names the review by its id and what it reviewed. The next `start` closes it when it holds no draft and no unanswered comment and no Neovim has it; otherwise it asks. A final comment that says to commit is the owner's yes; in Claude Code, the permission check refuses a commit asked for only in `final.md` (2026-12-01), so the agent says so and asks for the yes in chat, quoting the comment.

## 9. After the last commit

- **9.1** Pushed only when asked: a push publishes. A push is never inferred from "commit", and never forced. The local branch `dev` goes to the remote branch `rc` (`git push origin dev:rc`); `dev` is never pushed as itself, and nothing is pushed to `main`. Before a push, the commits to go (`git log origin/rc..dev`) are listed with author and committer, naming commits from earlier sessions.
- **9.2** A release is the owner's, after their own time with the plugin; it is not proposed as the next step.
- **9.3** Before `/clear`, the session's learnings are proposed, and nothing is written until the owner's yes. Gather what went wrong and how it was found, what the owner corrected, decided or asked for in their words, facts about the code or environment written nowhere, and the numbers behind each, counted from the source (if a number cannot be checked now, say so). Check what `AGENTS.md`, this file, the README and the memory notes already hold: an entry that covers an item is updated, and a recorded fact shown wrong is corrected or removed. Sort each item into this file (a lesson of the loop), `AGENTS.md` (how the code works, and lessons any agent here needs), the README's References (something learned from another project), memory (the owner's preferences outside the loop, and facts about this machine), or neither. Propose one line per item - its destination, its section, its text - each file item through the four counts in `AGENTS.md`; write on the yes, and prepare the commit as in step 6. In Claude Code the `/learnings` skill runs these steps; in Codex they are followed from here.
- **9.4** A change to the loop - a new rule, a correction, a lesson - goes into this file, never into memory: memory is one machine's and one agent's, and Codex and other sessions never see it.

## A. Agents in the loop

- **A.1** A survey, an analysis or a review is split across agents when one would take over about 7 minutes and the parts read mostly different things in about equal shares; under that it runs as one, and the message says why. One agent's time is judged from past runs of the kind (background below). Agents side by side are waited on for the slowest, and each pays the start and any reading the others do too.
- **A.2** Before starting or resuming two or more agents for one step, say what each does, why it needs an agent of its own, and each one's projected token cost; the owner's yes covers that step alone. A projection is taken from what agents of the kind cost before.
- **A.3** Agents at once each get a folder of their own under the scratchpad, so one agent's files never break another's runs.
- **A.4** An agent's report is saved whole the moment it arrives; a summary goes beside it, never in its place. It is kept in `work/agent-reports/`, named `<date>-<what it is>.md` - git-ignored, because a report can quote the owner's code and conversation - and added to its doc as a tab of its own. In Claude Code the report is the input of the agent's last `SubagentHandback` call in its transcript; a script copies it into the file, so it is never retyped or shortened, and the transcript is never read into context.
- **A.5** A security review is briefed as a defensive one: each weakness by its class and place, no steps of an attack.
- **A.6** A reviewer's brief says: every command under a time limit, and stop only processes it started, by process id. A tmux server it starts is started with `-L <name> -f /dev/null` and stopped with `kill-server`.
- **A.7** A reviewer's claim is run before it is acted on, or offered to the owner as an option.

### Where these come from

- **A.1 Timings measured here.** On 2026-11-24 and 25, 32 reviews: plan reviews 2 to 7 minutes and 76 to 157 k tokens; build reviews 1 to 6 minutes and 62 to 135 k; short re-reviews 40 to 130 s and 63 to 85 k. A build review that ran a command which waits took 13 minutes, so such a review is split by the size of its runs, not of its diff. Commit 7, on 2026-11-25: a plan review took 7 minutes and 165 k; build reviews of 1,000 to 2,300 lines of diff took 9 to 17 minutes and 139 to 188 k each. Commit 8, on 2026-11-25 and 26: build reviews of 700 to 1,040 changed lines took 5 to 7 minutes and 106 to 121 k each; short re-reviews 35 s to 9 minutes and 51 to 98 k. Commit 9, on 2026-11-26: plan reviews 10 and 6 minutes, 177 and 150 k; build reviews of about 500 and 230 lines of diff, 7 and 6 minutes, 111 and 112 k each. Commit 10, on 2026-11-26: a plan review took 8 minutes and 162 k; build reviews of about 620 and 900 lines of diff took 5 and 15 minutes and 116 and 151 k, against a projection of 7 to 9 minutes and 110 to 140 k each. Commit 11, on 2026-11-27: plan reviews 6 minutes and 133 k, 6 minutes and 140 k; build reviews of 308, 214 and 426 lines of diff, 5, 7 and 6 minutes and 99, 103 and 125 k; a 35-line license commit, 2.5 minutes and 76 k. Commit 12, on 2026-11-28: a plan review took 7 minutes and 124 k; build reviews of 322 and 578 lines of diff took 18 and 7 minutes and 131 and 156 k. The first reran the author's ten breaks and ran nine of its own, on a test file of about 7 s a run. Issue #5, on 2026-11-29: a plan review took 6 minutes and 112 k; a build review of 130 lines of diff, 9 minutes and 103 k. Issue #9, on 2026-11-29 to 12-01: a plan review took 6 minutes and 120 k; a build review of 238 lines of diff, 11 minutes and 144 k, with 40 tool calls and 17 breaks of its own. Issue #11, on 2026-11-30 and 12-01: plan reviews 5 minutes and 136 k, 5 minutes and 141 k; build reviews of 174, 170 and 517 lines of diff, 4.4, 6.1 and 8.1 minutes and 104, 99 and 147 k. Issue #10, on 2026-12-01: plan reviews 7.3 minutes and 137 k, 7.1 minutes and 142 k; build reviews of 280 and 317 lines of diff, each running breaks of its own, 12.2 and 12.7 minutes and 144 and 133 k. Issue #14, on 2026-12-01: a plan review took 9.8 minutes and 140 k; a build review of about 400 lines of diff, running breaks of its own, 15.3 minutes and 124 k. Issue #12, on 2026-12-01 and 02: plan reviews 7.4 minutes and 157 k, 9.1 minutes and 161 k; a plan review of its fourth commit, 5.2 minutes and 118 k; build reviews of 378, 490, 452 and 158 lines of diff, each running breaks of its own, 7.0, 7.8, 11.3 and 6.0 minutes and 126, 163, 145 and 104 k. Issue #2, on 2026-12-02: a plan review took 5.8 minutes and 102 k; a build review of 34 lines of diff, running breaks of its own, 8.0 minutes and 90 k. Issue #4, on 2026-12-02: a plan review took 7.7 minutes and 123 k; a build review of 155 lines of diff, running breaks of its own, 14.5 minutes and 116 k. Issues #21 and #24 to #29, on 2026-12-03 and 04: plan reviews that built the change and probed it, 3.3 to 3.7 minutes and 104 to 117 k (#21, #24, #25, #26, #27 round 1); those that also ran their own breaks or whole test files with the new value as the default, 7.7 to 15.6 minutes and 125 to 159 k (#27 round 2, #28, #29). Build reviews of 129 to 402 lines of diff, each running breaks of its own: 3.8 to 10.1 minutes and 97 to 127 k. For other work, the model measured on an earlier project: about 76 s to start, 3.7 s per turn, and 6.5 s per 1,000 tokens it writes, thinking included.
- **A.6 A pattern kill.** One reviewer ran `pkill -f` on a pattern after its own command hung. On 2026-12-02 a plan reviewer's probe server, started without `-f /dev/null`, loaded the owner's tmux configuration, which restored copies of their sessions; killing the probe's own session left the server running for an hour, until the next build reviewer noticed it.
