# Local workflow

Core: 0.10.0, the copy in `core/WORKFLOW.md` beside this file, with its changelog `core/CHANGES.md`.

This file holds this project's own rules and the values of the core's settings and adapters. The copy of the core is replaced whole with each new core version and never edited: a change to the loop is made here ([rule.loopchange](core/WORKFLOW.md#rule.loopchange)). A rule of this project's own opens with its key, `localrule.<number>.<name>`, as [rule.keys](core/WORKFLOW.md#rule.keys) says, under the step it belongs to; where it learned from a case, a "Where these come from" under the step's rules keeps the case.

## Settings

The values a tool reads are in `settings.json` beside this file, and this machine's own in `settings.local.json`, which git ignores; the lines below say which, and why where it matters. The rest are written here. A setting still to be written is asked of the owner when a step first needs it, never guessed, and the answer is written into its line.

- Full test run ([adapter.testrun](core/WORKFLOW.md#adapter.testrun)): in `settings.json`, `adapters.testrun`: `tests/run`, 60 s, which runs the suite on one Neovim, the one on PATH. This line replaces the adapter's one command: `tests/run` alone is a run on one Neovim, not the full test run. The full test run is `tests/run` passed on the six Neovims the README names, each judged by its own exit code (`AGENTS.md`): the oldest supported (0.10.0), 0.10.4, 0.11.2, 0.11.3, 0.12.5, and "latest", the newest Neovim release. Before a release, "latest" is checked against Neovim's newest release on GitHub; a newer one replaces it in the runs and in the README's list. The six run one after another in one call: a loop that runs each under its own time limit and prints each Neovim's version and exit code, the call's own limit covering all six (about 6 minutes), or run in the background. Runs sent as separate calls in one message run at once, share `deps/mini.test` and the machine, and a slow one passes the suite's minute (0.11.3 stopped at 1215 of 1219 cases, exit 124, #20, 2026-12-05).
- Owner's review ([adapter.review](core/WORKFLOW.md#adapter.review)): agent-review.nvim's own review, since commit 11c (2026-11-27). The agent runs `bin/agent-review start --staged` from the repository, reads its `FILES` count against `git diff --cached --shortstat`, and gives the owner the `OPEN` line with the commit message quoted whole ([rule.quotewhole](core/WORKFLOW.md#rule.quotewhole)); then it waits in the background and answers each batch as the skill says. Finish ends the review ([rule.finishnotyes](core/WORKFLOW.md#rule.finishnotyes)). A review still open from an earlier commit is named by its id and what it reviewed, and the owner is asked whether to replace it (`start --replace`) or continue it: closing its tab does not end it (#9). A commit made before its review is finished leaves that review open: its wait is stopped, and the reply names the review by its id and what it reviewed ([localrule.10.reviewopen](#localrule.10.reviewopen)).
- Plan doc ([rule.plandoc](core/WORKFLOW.md#rule.plandoc)): in `settings.json`, `adapters.plandoc`, one for each agent.
- Commands ([setting.commands](core/WORKFLOW.md#setting.commands)): plain `git` and `gh`, unless `settings.json` names others in `commands`; this machine's own spellings in `settings.local.json`.
- Live check ([adapter.livecheck](core/WORKFLOW.md#adapter.livecheck)): in a running Neovim, before and after: the failure seen with the old code, gone with the new. What depends on the owner's own setup (a plugin such as noice) is run by the agent in tmux under their configuration, its state and cache folders in the scratchpad. A live check of the plugin's own code runs in a Neovim started after the change: the agent starts it, or reads the start time of the process its `nvim.lock` names before reading the result. A Neovim started before keeps the code it loaded.
- Labels ([setting.labels](core/WORKFLOW.md#setting.labels)): a new issue's type is `bug`, `enhancement` or `code-refactor`, and it gets an area; `next` marks the next release's work and `backlog` the shortlist for the weeks after; an issue that does not reproduce gets `investigate` and `low-priority`.
- Platforms ([setting.platforms](core/WORKFLOW.md#setting.platforms)): the supported Neovim versions, as the README names them - 0.10.0, 0.10.4, 0.11.2, 0.11.3, 0.12.5 and the newest release - and the three agents: Claude Code, Codex and OpenCode.
- Commit size ([setting.commitsize](core/WORKFLOW.md#setting.commitsize)): 200 to 400 lines each, with tests; over about 600, the plan says why it cannot be cut further, and the owner decides.
- Repository ([setting.repository](core/WORKFLOW.md#setting.repository)): `therestlesscat/agent-review.nvim`; the posting account is `therestlesscat`.
- Versioning ([setting.versioning](core/WORKFLOW.md#setting.versioning)): each commit that changes the Neovim plugin's code, the tool or the skill raises the last number of the version (`0.1.N`), in `lua/agent_review/version.lua`, `.claude-plugin/plugin.json` and `package.json` (a test keeps them equal), so that each agent's plugin update fetches it and Neovim's version notice tells the copies apart. A commit that changes only documentation or tests raises none. A release takes the version `rc` holds then; only a release's version is tagged ([rule.commitonyes](core/WORKFLOW.md#rule.commitonyes)), `v<version>` on `main`, when the owner asks for it ([rule.release](core/WORKFLOW.md#rule.release), [rule.push](core/WORKFLOW.md#rule.push)), with a GitHub release whose notes are the minor version's opening, the release's changelog line and a link to `CHANGELOG.md`. The changelog line is [localrule.9.changelog](#localrule.9.changelog)'s.
- Work folder ([setting.workfolder](core/WORKFLOW.md#setting.workfolder)): `work/`: files set aside, trees and break scripts in `work/trees/`, agents' reports in `work/agent-reports/`, both git-ignored.
- Branches ([setting.branches](core/WORKFLOW.md#setting.branches)): the local branch `dev` goes to the remote branch `rc` (`git push origin dev:rc`); `dev` is never pushed as itself. Nothing is pushed to `main` unless the owner asks for that push in their own words: at a release, `dev` goes to `main` (`git push origin dev:main`). Before a push, the commits to go (`git log origin/rc..dev`) are listed with author and committer. `main` is the default branch: its push closes each issue a commit names with `Fixes #N`, at the release that holds its fix; a push to `rc` closes none. Still to be written: whether tags go with a push, and the branch an outside pull request's base is changed to.

## 1. Take the issue

- <a id="localrule.1.agentsmd"></a>**localrule.1.agentsmd:** The rest - the code, its tests, the facts learned the hard way - is in `AGENTS.md`; the Neovims it is tested on are named in the README: five set versions and the newest release ([setting.platforms](core/WORKFLOW.md#setting.platforms)).
- <a id="localrule.3.testedon"></a>**localrule.3.testedon:** The version a comment on an issue that does not reproduce names ([rule.noreproduce](core/WORKFLOW.md#rule.noreproduce)) is the Neovim and the agent it was tested on.

## 2. Write the plan

- <a id="localrule.4.neovimui"></a>**localrule.4.neovimui:** UI in a plan ([rule.mockup](core/WORKFLOW.md#rule.mockup)) is a window, a buffer, a float, a sign, virtual text, a keymap or a command; an action is named as the user meets it ([rule.plainwords](core/WORKFLOW.md#rule.plainwords)), such as "press `<leader>c` on a visual selection".
- <a id="localrule.5.saveddata"></a>**localrule.5.saveddata:** The data already stored that a plan's costs name ([rule.plancontents](core/WORKFLOW.md#rule.plancontents)) is the review sessions and comments already saved on disk.
- <a id="localrule.11.guardsfirst"></a>**localrule.11.guardsfirst:** When a plan has a prototype or a probe, each case it calls a guard is run on the code before the change before the plan is posted ([rule.checkcanrun](core/WORKFLOW.md#rule.checkcanrun)): one that fails there is a failing-first case.
- <a id="localrule.14.keynumber"></a>**localrule.14.keynumber:** A local rule's number is its place in the order added, never its step ([rule.keys](core/WORKFLOW.md#rule.keys)): `check-keys` refuses a number used twice. Proposed for core: reverse-ponytail#42.

### Where these come from

- **[rule.commitsize](core/WORKFLOW.md#rule.commitsize): commit sizes here, after the core's.** The core's background lists them up to issue #18; these came after. Issue #19, planned at 110 to 150 lines (150 to 200 after its plan review), landed as 218 (185 of them tests); its build review added two cases. Issue #38, planned at 450 to 600 lines (500 to 650 after its plan review), landed as 490 (292 of them tests). Issue #36, planned in chat at 115 to 150 lines and posted at 130 to 170, landed as 263 (200 of them tests): five cases more than planned, two of them for a gap its build review found. Issue #39, planned in chat at 80 to 120 lines, landed as 128 (110 of them tests); its build review added a condition and two guard cases. Issue #40, planned at 55 to 70, 330 to 430 and 240 to 330 lines (25 to 40, 300 to 400 and 230 to 320 before its plan review), landed as 57, 375 and 204 (4, 219 and 131 of them tests); its second and third commits grew by cases their build reviews asked for. Issue #42, planned at 110 to 160 lines with saves flushed to the disk, landed as 82 (47 of them tests) once that part was dropped. Issue #41, planned at about 30, 50 and 20 lines, landed as 58, 53 (1 of them tests) and 26, the third planned again in chat at 30 to 50. Issue #47, planned at 60 to 100 lines, landed as 107 with the short usage the owner's review added, and a 23-line follow-up for `vim.pack`'s forms. The loop's move to reverse-ponytail, planned at about +60 to +70 lines and about −238 ±12, landed as +46 −10 and +32 −279; the second grew by a References entry and three fixes its build review asked for.
- **[localrule.11.guardsfirst](#localrule.11.guardsfirst): a guard that failed first.** #39's plan, posted on 2026-12-07, listed its version-notice case as a guard. On the code before the change it failed, because `-- INSERT --` drew over the notice, which the plan had measured for another message. It was renamed while building and reported in a second comment.

## 3. Plan review

## 4. The owner's round

## 5. Post, then build

- <a id="localrule.6.checkkeys"></a>**localrule.6.checkkeys:** Steps for the owner's own check ([rule.ownercheck](core/WORKFLOW.md#rule.ownercheck)) name the keys as well as the files.
- <a id="localrule.12.helperrewrite"></a>**localrule.12.helperrewrite:** A shared test helper changed to read the same thing another way ([rule.approvedcheck](core/WORKFLOW.md#rule.approvedcheck)) rewrites every case that uses it: the plan, the ask and the issue comment say so, with the files it reaches.
- <a id="localrule.15.nofinal"></a>**localrule.15.nofinal:** Repo maintenance with no issue ([rule.issuefirst](core/WORKFLOW.md#rule.issuefirst)) has no Final tab and nothing posted ([rule.finaltab](core/WORKFLOW.md#rule.finaltab)): the yes to build is asked once the answers are in the doc, and the build review reads the plan doc as answered. Proposed for core: reverse-ponytail#43.

## 6. Prepare the commit

- <a id="localrule.7.windowsmodes"></a>**localrule.7.windowsmodes:** The Windows drive shows every file as executable: a tree cut for a commit ([rule.cuttrees](core/WORKFLOW.md#rule.cuttrees)) takes each file's mode from the base commit.
- <a id="localrule.9.changelog"></a>**localrule.9.changelog:** A commit that raises the version ([rule.version](core/WORKFLOW.md#rule.version), [setting.versioning](core/WORKFLOW.md#setting.versioning)) adds its line at the top of `CHANGELOG.md`, under its minor version's heading: `- **0.1.N** - ` what a user sees now, what it did before where something changed, and its issue (`tests/test_readme.lua` checks that the newest line is the version). One that adds a setting, a key or a highlight group adds it to the README's Configuration: its table, and the whole configuration's block.
- <a id="localrule.13.breaktime"></a>**localrule.13.breaktime:** The message that starts a break script ([rule.breaks](core/WORKFLOW.md#rule.breaks)) says how long it should take.

### Where these come from

- **[adapter.testrun](core/WORKFLOW.md#adapter.testrun), [rule.testrun](core/WORKFLOW.md#rule.testrun): one call for the five runs.** On 2026-12-07, during #39, the five runs were sent as calls in one message; after the session's learnings had judged that the rule only needed following, two were sent together again. Every run passed both times: runs side by side can cause false failures, never a false pass.

## 7. Build review

- <a id="localrule.8.offlinedeps"></a>**localrule.8.offlinedeps:** A reviewer's copy ([rule.offlinecopy](core/WORKFLOW.md#rule.offlinecopy)) has `deps/` in it. A copy links it (`ln -s <repo>/deps deps`): one that skips `.git` also drops `deps/mini.test/.git`, and `tests/run` then tries to fetch mini.test again, fails, and runs no test. Copies that link one `deps/` run `tests/run` one at a time: each run checks mini.test out (`git -C deps/mini.test checkout`), and a second run at the same moment fails with exit 128 on `deps/mini.test/.git/index.lock` (seen 2026-12-04).

## 8. The owner's review

- <a id="localrule.10.reviewopen"></a>**localrule.10.reviewopen:** A review left open from an earlier commit ([adapter.review](core/WORKFLOW.md#adapter.review)): the next `start` closes it when it holds no draft and no unanswered comment and no Neovim has it; otherwise it asks.

## 9. After the last commit

### Where these come from

- **[setting.branches](core/WORKFLOW.md#setting.branches): pushing to `main`.** On 2026-12-08, when `main` was made the default branch, the owner: "never push to main unless i ask".
- **[rule.questions](core/WORKFLOW.md#rule.questions), [setting.branches](core/WORKFLOW.md#setting.branches): a push asked bare.** On 2026-12-07 the push to `rc` was asked twice with no recommendation; "ar all" left it open both times, and the owner asked "did we ever push changes to rc before?"

## A. Agents in the loop

### Where these come from

- **[rule.splitagents](core/WORKFLOW.md#rule.splitagents): timings measured here, after the core's.** The core's background lists them up to issues #30 and #18; these came after. Issue #19, on 2026-12-07: a plan review that built the change, 6.3 minutes and 130 k; a build review of 184 lines of diff, running breaks of its own, 8.9 minutes and 120 k. Issue #38, on 2026-12-07: a plan review that built the change, 7.2 minutes and 155 k; a build review of 490 lines of diff, running breaks of its own, 16.7 minutes and 166 k. Issue #36, on 2026-12-07, on the short path with no plan review: a build review of 232 lines of diff, running breaks of its own, 10.4 minutes and 107 k. Issue #39, on 2026-12-07, on the short path with no plan review: a build review of 109 lines of diff, running breaks of its own, 9.6 minutes and 109 k. Issue #40, on 2026-12-07: a plan review that built the change, 6.6 minutes and 146 k; build reviews of 57, 327 and 166 lines of diff, each running breaks of its own, 7.5, 4.7 and 5.4 minutes and 93, 117 and 116 k. The loop's move to reverse-ponytail, on 2026-12-09: a plan review that built a scratch copy, ran `check-keys` on it and read reverse-ponytail's ledger, 9.3 minutes and 241 k; one build review of two documentation commits, 46 and 311 lines of diff, running breaks of its own, 8.5 minutes and 196 k, against a projection of 100 to 130 k.
