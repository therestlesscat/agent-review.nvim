# Working on agent-review.nvim

A Neovim plugin, with a small command-line companion and per-agent adapters,
for reviewing what a CLI coding agent (Claude Code, Codex) changed: the
working tree, the staged changes, or a branch, shown side by side in Neovim.
The reviewer comments on a line or a range of lines, and the agent answers
the question or changes the code.

This file is the working agreement: how a change moves from a question to a
commit, and where other agents review the work on the way. It is read by
Codex directly; `CLAUDE.md` only imports it (`@AGENTS.md`) and holds nothing
of its own, so the two can never drift apart.

**Every item added to this file is checked first, on four counts.**

- **Verified:** its facts and numbers are read from the source (the diff, a
  run, a file), not remembered.
- **Required:** an agent working here would get something wrong without it.
- **Adding value:** the code, its comments and git history do not already
  say it.
- **Not a duplicate:** searched for in every AGENTS.md and the README. An
  entry that covers it is updated instead.

A proposed item says how it passed each.

## The loop, in order

Each step is described in detail below. In short:

1. **Understand the ask.** If it is ambiguous, say which reading was taken.
2. **Plan.** A plan is written as a Claude Doc. Nothing is built without one.
3. **Plan review.** A fresh agent reads each round of the plan before the
   owner does.
4. **Rounds with the owner.** The doc is edited in place, one write per
   round, and every open choice is a numbered question with a
   recommendation.
5. **Approval.** The answers are written into the doc. The plan is written
   into a "Final" tab, and on the owner's yes it goes on its GitHub issue.
   Then the owner is asked whether to start building. Code starts only on an
   explicit yes.
6. **Build**, one commit-sized part at a time, in the order the plan gives.
7. **Tests** pass, run in a call of their own.
8. **Build review.** One or more fresh agents read the staged diff against
   the plan. What they find is fixed in the same commit.
9. **Owner review in localpr** (`/localpr:review`). Each comment gets a
   reply, and each fix goes back through the tests.
10. **Commit**, only on the owner's yes. Then the next part begins at step 6.
11. **Learnings**, before `/clear`. Proposed first, and written only on a yes.

Each approved plan gets a GitHub issue ("An approved plan goes on its issue"
below).

## Asking, and changing

- **Do not make code changes unless asked.** Suggest improvements only when
  invited. Before changing anything, ask, and say what is about to change.
- **A proposal needs an explicit yes.** "Go ahead?" answered by moving on to
  something else is not a yes.
- **No change without an approved plan. This is a hard rule.** "Start on X"
  asks for a plan, not for code. A plan is not a list of steps. It says:
  - where each thing lives and how it is stored;
  - what each change does, function by function, before and after;
  - the alternatives, with their pros and cons side by side;
  - what is old, and what this work makes new;
  - what it costs: supported Neovim versions, both agents (Claude Code and
    Codex), and review sessions or comments already saved on disk;
  - how it is tested, each check failing on the old code first;
  - the commits it lands as, in build order ("Commits" below);
  - for a new setting, what changing it does to a review already open.

  Each choice goes to the owner as a numbered question with a
  recommendation. Anything found later that changes the plan goes back as a
  plan round, not into the code.
- **Answered questions are not the yes to build.** The answers go into the
  doc in one write. Then the owner is asked, in one message, to start
  building.
- **A plan is a Claude Doc, and the doc is the plan.** It is written there
  for the owner to read and comment on. Whenever the owner says they
  responded in it, in any words ("yes to all" included), read the doc and
  every comment thread since the last read before doing anything, and
  compare it with what they said in chat. Other sessions may have answered
  comments or edited sections.
- **Work in Codex always takes the waived-doc path below.** Codex cannot
  write Claude Docs, so its plans are written in the conversation.
- **A waived plan doc moves the plan into the chat. It waives nothing
  else.** The plan is written in the conversation as the doc would hold it:
  where things live, before and after, the alternatives side by side, the
  checks, the version. Each choice is a numbered question with a
  recommendation. A fresh agent still reads it, code still starts only on an
  explicit yes, and the build is still read against it before the commit. A
  waived doc does not mean the work should be done as fast as possible.
- **A plan doc says what before it says where.** It is technical, but not
  overdone:
  - What a part does comes first, in plain words. Its code name comes after,
    or in a closing "Code:" line.
  - When a plan uses more than a few of the codebase's own terms, it opens
    with a "Words this plan uses" table.
  - An action is named as the user meets it ("press `<leader>c` on a visual
    selection"), not by the function it calls.
  - A mechanism is told as a short story: what happens, the moment it goes
    wrong, and how likely that is.
  - Tests are described as situations, each marked as new or as a guard.
  - `file:line` stays only where it helps someone look something up.
  - Each part opens with an italic "*In short:*" line or two. The owner reads
    those first, and the full text where they are not enough. They are
    written in the same write as the part.
- **A plan that adds UI says what it shows and what each control does.** In
  this project that means windows, buffers, floats, signs, virtual text,
  keymaps and commands. Give a mock-up, what each line or row holds, what
  each key does, and what is shown while work is running and after it ends.
- **A suggestion argues both sides, and says how big a change it is.** Every
  suggestion in a plan gets a table of its own: the points for it in one
  column, the points against in the other. A suggestion here means an option
  recommended, an idea for scope, or a question's recommendation. Its size
  is judged by more than lines of code:
  - the files and shared modules it touches;
  - new state or storage, such as a setting or a file format;
  - new moving parts, such as a watcher, a job or a server;
  - what else runs through the code it changes;
  - the tests it needs;
  - both agents.
- **A recommendation that drops something the owner asked for is asked as a
  removal.** The question names the dropped part, says the owner asked for
  it, and asks keep or drop. A yes to the larger choice is not that answer.
  Size is shown as a cost, never as the reason to drop it.
- **A plan doc is edited in place, and each round of changes is one
  write.**
  - The doc always holds the plan as it stands. What a round changes is
    changed where it stands, not struck through, boxed or moved to a tab.
    The doc's version history keeps every round.
  - A round's edits go in one update, made after the owner's last read.
  - A line under the byline names each round and what prompted it.
  - The plan always ends with its questions, numbered, each with its
    recommendation and, once given, its answer beside it.
  - A round that changes a decision rewords, in the same write, every
    question and line that the change makes stale.
- **An approved plan goes on its issue.** The plan is posted as the doc
  stands with every answer applied: as a comment on its GitHub issue when the
  work already has one, and otherwise as the body of a new issue. It is
  markdown, with its headings, tables and code kept. The text is first
  written into a tab of its own named "Final", with the questions as a
  "Decided" list and no rounds line. The owner reads it there and says yes
  before it is posted. A change found while building goes in a new comment,
  never in an edit of what was posted first. The repository is public, so
  the post holds no personal information.
- **Scope is the owner's.** A behaviour change found inside a refactor
  becomes its own piece of work unless the owner folds it in.
- **A plan stays on its own finding.** Something a reviewer or a side agent
  raises beyond the plan goes to the owner as a question of its own, with
  its cost, before it enters the plan. The other side of this: another case
  of the same fault, found while building, belongs to this plan and not to a
  follow-up.
- **A review's findings are sorted before they enter a plan.** Everyday
  faults go in. A rare timing case, or one only a hand-made file reaches,
  goes on the plan's list of what it does not do, unless its fix is a line
  or two with no new state; the round says which went where. On 2026-11-26,
  commit 9's plan took in every finding of two plan reviews, and grew from 4
  parts and about 1,070 lines to 5 parts, about 1,430 lines and 28 checks,
  mostly for rare cases; the owner had it trimmed back.
- **A reviewer's fix is read for what it newly allows before it enters the
  plan.** A fix can open a new fault. When fixes start stacking on fixes,
  step back and look for the simpler model that removes the need for them.
  A condition the reviewer puts on a fix ("this still needs X") goes into the
  plan with it, or the plan says why not and the owner is told. A part
  rewritten after its review is read by a fresh agent before the owner is
  asked about it.
- **"Unchanged" in a plan means byte for byte.** Code the plan calls
  unchanged is not moved into shared helpers while building.
- **A plan that moves existing steps into a shared helper names the checks
  that already cover each path it moves.** For a path no check covers, it
  adds a guard and runs that guard on the old code first.
- **An approved check is never weakened or replaced in code.** A check in an
  approved plan changes only by going back to the owner with a question,
  like any other part of the plan. A planned check is read against what it
  drives before the plan goes out, so it is not one that cannot run. A check
  rewritten to observe the same thing another way needs no question (the
  owner, 2026-11-26): it is named in the commit ask and in the issue comment
  of changes made while building. A check that would test something else, or
  less, still goes to the owner.

## Agents: plan review, build review and side work

- **A plan round is read by a fresh agent before it goes to the owner.**
  The agent is handed the doc and pointed at the code and the AGENTS.md
  files. It is never handed the conversation or the plan author's
  conclusions. It looks for what the plan assumes without saying so. What it
  finds is weighed and dealt with in the round's one write. The message to
  the owner names the findings and the agent's cost.
- **A build is read against its plan by a fresh agent before the commit.**
  Once the tests pass, the agent is handed the plan as approved and the
  staged diff, never the conversation. It reads each against the other:
  - what the plan calls unchanged;
  - what it names as a check;
  - a rule it keeps.

  What it finds is fixed in the same commit, and the commit is asked for
  with what was found and the review's cost. A fix whose plan doc was waived
  is read against the plan as agreed in chat.
- **A fix made after a build review goes back through a review.** A short
  fresh review reads it before the commit is asked for. The rounds stop when
  one changes no code. It is not needed when the changes since are only in
  tests and comments, or are the fix that the reviewer ran. The commit ask
  then says what no agent has read.
- **A reviewer's claim is run before it is acted on, or offered to the owner
  as an option.**
- **A reviewer that runs tests gets a copy with `deps/` already in it,** so
  it needs no network. A copy links it (`ln -s <repo>/deps deps`): one that
  skips `.git` also drops `deps/mini.test/.git`, and `tests/run` then tries
  to fetch mini.test again, fails, and runs no test.
- **Two or more reviewers are the default where that is faster.** A review
  is split when one agent would take over about 7 minutes and the parts read
  mostly different things, in about equal shares. A split can be by area, by
  half, or by question (for example "against the plan" and "what it reads
  and writes"). For a build review, two halves or about 500 lines of diff is
  the measure. Below that, one agent runs, and the message says so and why.
  Each split agent is given:
  - the plan exported to one file;
  - the files and functions to read;
  - a budget of about 30 tool calls;
  - a numbered list for its report;
  - the contract between the halves, so a seam is read from both sides.
- **How long an agent takes is estimated from past runs.** Measured here on
  2026-11-24 and 25, 32 reviews: plan reviews 2 to 7 minutes and 76 to 157 k
  tokens; build reviews 1 to 6 minutes and 62 to 135 k; short re-reviews 40
  to 130 s and 63 to 85 k. A build review that ran a command which waits took
  13 minutes, so such a review is split, by the size of its runs and not of
  its diff. Commit 7, on 2026-11-25: a plan review took 7 minutes and 165 k;
  build reviews of 1,000 to 2,300 lines of diff took 9 to 17 minutes and 139
  to 188 k each. Commit 8, on 2026-11-25 and 26: build reviews of 700 to
  1,040 changed lines took 5 to 7 minutes and 106 to 121 k each; short
  re-reviews 35 s to 9 minutes and 51 to 98 k. Commit 9, on 2026-11-26:
  plan reviews 10 and 6 minutes, 177 and 150 k; build reviews of about 500
  and 230 lines of diff, 7 and 6 minutes, 111 and 112 k each. For other work,
  the model measured on an earlier project:
  - about 76 s to start;
  - 3.7 s per turn;
  - 6.5 s per 1,000 tokens it writes, thinking included.

  Agents side by side are waited on for the slowest, and each pays the start
  and any reading the others do too.
- **Two agents or more: ask first, with the reason and the cost.** Before
  starting or resuming two or more agents for one step, say:
  - what each will do;
  - why it needs an agent of its own rather than this session;
  - each one's projected token cost, taken from past runs of the kind.

  Start them on the owner's yes, which covers that step alone.
- **Agents running at once each get a folder of their own** under
  `work/trees/`, so one agent's files never break another's runs.
- **A reviewer's brief says: every command under a time limit, and stop only
  processes you started, by process id.** One ran `pkill -f` on a pattern
  after its own command hung.
- **An agent's report is saved whole the moment it arrives.** A subagent's
  report is its final message, and the session's own context is later
  summarised, so a report kept only in context is eventually lost. It goes in
  `work/agent-reports/`, named `<date>-<what it is>.md`; that folder is
  git-ignored, because a report can quote the owner's code and conversation.
  A summary goes beside a report, never in its place.
- **A security review is briefed as a defensive one:** each weakness by its
  class and place, with no attack steps.

## Commits

- **A change lands as commits of 200 to 400 lines, tests included, each a
  part that works on its own.**
  - The plan lists the commits in build order: each part, its files, its
    checks, its rough size, and what it needs built first.
  - Each part is built, its tests pass, and its checks are proven on the code
    before it. It is committed on the owner's yes before the next part
    starts.
  - A part over about 600 lines says in the plan why it cannot be cut
    further, and the owner decides.
  - A commit's size is read from the staged diff when the commit is asked
    for, not from the plan. Over about 600, the ask says so and why.
  - Tests are about 70 % of a part (950 of 1,311 lines in 4d and 4e, 414 of
    599 in 6a), and a plan's estimate has been low: 420 became 642, 550
    became 669, 430 became 599. Commit 7, planned at 550 lines, landed as
    4,384 in ten commits; its part 7d became 1,166 against 600 (729 of them
    tests), and 7f 669 against 350. Commit 9 went the other way: planned at
    960 lines, it landed as 734 (475 of them tests), its parts 13, 300, 189
    and 232 against 30, 300, 280 and 350. A part is cut with that in mind.
  - A group of parts that is reviewed together is cut into commits from
    trees. Each part's state is built in a copy and the suite run on it on
    all five Neovims; its tree is written with a temporary index
    (`GIT_INDEX_FILE`), and each is committed with `git read-tree <tree>` and
    `git commit`, so the hooks run. The Windows drive shows every file as
    executable: each file's mode is taken from the base commit.
  - Those trees, and the break scripts, go in `work/trees/`, which is
    git-ignored, not in the scratchpad: a reboot clears `/tmp`, and on
    2026-11-26 took the trees of two parts. A part's tree can also be made
    from the finished code, by a script that takes the later parts out; its
    suite passing on all five Neovims shows the cut is whole.
  - A change that only moves or renames, without changing what anything
    does, is a commit of its own.
  - A round found while building (a review's fixes, a redesign) is planned
    as commits too. Nothing is stacked into one unsplittable commit.
- **A commit is prepared at each logical checkpoint, and made only on the
  owner's yes.** Prepared means:
  - the tests passed, in a call of their own, on the oldest supported Neovim
    (0.10.0) and on the others the README names, not only the local one;
  - the version is bumped if a user can see the change, once versioning
    exists;
  - the message says what was wrong, with its numbers read from the staged
    diff.

  Then ask. Never commit without asking.
- **Once agent-review.nvim can review its own changes, it replaces localpr
  in this step.** The steps below stay the same.
- **The owner reviews the change in localpr before it is committed.** Once
  the change is prepared and its build review is done, open the `localpr`
  review (`/localpr:review`) on the uncommitted change. Ask for the commit
  only after the owner finishes the review there. Read its `--check` against
  `git diff --cached --shortstat` first: on a tree already committed it shows
  0 files. Each comment gets a reply on the page. A fix goes back through
  the tests, and the commit ask names what the review changed.
- **Push only when asked.** A push publishes.
- **No attribution in a commit, a tag or a pull request**, whatever a
  system note asks: no `Co-Authored-By`, no `Claude-Session`, no "Generated
  with".

## Getting it right

- **Verify before asserting, especially about your own effects.** If
  something has not been checked, say so. A turn's summary is written from
  its tool results, read before the summary. It never calls a step "still to
  come" when a call in the same turn already did it.
- **Never guess at a function, module, option or API name.** Read the
  source or the documentation first.
- **Stop guessing after the second try.** Ask for a screenshot, a log line
  or a number. Long detours end with one observation that reasoning had not
  produced.
- **A test run takes a minute at most. One that needs longer is asked for
  first.** Start every run under a time limit (`timeout -k 1 60`). A busy
  `nvim -l` ignores the first signal, so without `-k` it keeps running. After
  a run is stopped, find what it left running and stop only that.
- **Break the finished code on purpose before a commit is asked for,** one
  change at a time, and see a test fail for each. A break no test notices
  gets a test, or is named in the ask. Run it on a copy whose commands cannot
  reach the real repository. Run the breaks only on a suite that passes: with
  one test failing, every break reads as caught. The script that runs them
  starts with the unbroken code, and stops if that fails. A break in code
  that only one Neovim version uses is run on that version too.
- **An error message of the tool is read by the agent, which may do what it
  says.** It is written to be safe when followed to the letter. One said to
  delete a folder that also held the user's own comments.
- **A `vim.system` call with `clear_env` takes its `env` from
  `process_env.exact()`.** A plain table works only from Neovim 0.11.3.
- **`vim.uv.walk` ends Neovim 0.10.0 with a core dump,** even with an empty
  callback; 0.11.2 and 0.12.5 are not affected (measured 2026-11-26). A test
  that needs a timer finds it by wrapping `vim.uv.new_timer` before the code
  makes one, as `tests/test_lock.lua` and `tests/test_watch.lua` do.
- **In a headless test Neovim, `:checktime` on a changed file under
  `noautoread` shows nothing:** no W11 question, no message, no reload, and
  `child.is_blocked()` stays false. It does fire `FileChangedShell`, so a
  test that must tell whether Neovim checked a file counts that event.
- **A `vim.system` call that may wait on another process is ended with
  `SystemObj:wait(ms)`, not the `timeout` option.** The option sends TERM,
  which a Neovim that never answers ignores; `wait(ms)` sends KILL
  (`lua/vim/_system.lua`, 0.10 and 0.11).
- **A window-local option set in a review window follows its buffer** into
  the user's next window, also after the review closes: Neovim gives a buffer
  the options it last had. They are taken off (`diffoff`, an empty bar)
  before a buffer leaves a review window.
- **The repository is never tidied with git commands that rewrite the work
  tree or the index** (`stash`, `checkout --`, `reset`): the file that was
  made is deleted. One `git stash`, run to drop a test file, held the whole
  staged group, which came back identical only by luck.
- **In a mini.test `pre_case` hook, `H.tmpdir()` and `H.repo()` are removed
  when the hook ends** (`MiniTest.finally` runs then). They are made in the
  case; `tests/test_keys.lua` and `tests/test_lock.lua` wrap each case for
  it.
- **In Lua, `ok, err = a and f()` keeps one value and drops the error.** Call
  `f()` by itself.
- **A suite run is judged by the exit code of `tests/run`.** Each test file
  prints its own `Fails (0)` line, so grepping for those hid a test file that
  failed to load.
- **A child Neovim answers requests while it waits in `vim.wait`,** so a test
  can read its state halfway through a command that waits. Such a test waits
  for the command's effect, such as a message, not for a fixed time.
  `vim.system():wait()` also waits through `vim.wait`, so a test that wraps
  `vim.wait` filters for its own call.
- **To run keys with nothing scheduled running between them, a test uses a
  macro (`@q`).** `nvim_input` hands the keys over in turn, and callbacks put
  off with `vim.schedule` run between them, so a bug that needs them to wait
  does not show.
- **Leave nothing running.** Kill any server, watcher, headless Neovim or
  background job you start, in the turn you use it.

## Learning from other projects

- **Every project, document or piece of code something is learned from is
  listed under "References" at the bottom of the README.** The entry says
  what the source is, what was learned from it, its link and its license.
  It is added in the same change that uses what was learned.
- **Code is never copied from another project.** This includes small
  snippets. Ideas and behaviour are studied, and the code is written fresh.

## Learnings, before `/clear`

Before a session is cleared, propose what it learned, and write nothing
until the owner says yes. In Claude Code, the `/learnings` skill runs these
steps. In Codex, they are followed from here.

1. **Gather what this session learned:**
   - what went wrong, and how it was found;
   - what the owner corrected, decided or asked for, in their words;
   - facts about the code or environment that are written nowhere;
   - the numbers behind each, counted from the source. If a number cannot be
     checked now, say so.
2. **Check what is already recorded:** the AGENTS.md files, the README, and
   the memory notes. An entry that already covers an item is updated, not
   repeated. A recorded fact this session showed to be wrong is corrected or
   removed.
3. **Sort each item into one place:**
   - **AGENTS.md** for how the code works and lessons any agent here needs.
     The repository is public, so this holds no personal data.
   - **Memory** for the owner's preferences and decisions, and for facts
     about this machine.
   - **Neither** when it mattered only to this session, or the code or git
     history already says it.
4. **Propose, and stop.** Give one line per item: its destination, its
   section, and the text to add. Each AGENTS.md item passes the four counts
   at the top of this file and says how. Wait for an explicit yes. Moving on
   to something else is not a yes.
5. **On yes**, write the entries as approved and prepare the commit as in
   "Commits".
