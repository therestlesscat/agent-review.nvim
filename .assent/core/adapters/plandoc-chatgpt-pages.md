# Adapter: the plan doc in ChatGPT Pages

In Codex, a plan is a ChatGPT Page (`rule.plandoc`): the page is the plan. Where the core names a Claude Doc's tab, revision, comment or export, the same is done by the page's own means; where a page has no such means, say so to the owner and ask how they want it done.

- A new plan is a new page, its title the issue's number and name; a new plan for an issue that already has a page is a new page linked from the old one's byline (`rule.newroottab`). Chat gets a short line, and the page's link once the round's review is dealt with, whatever a tool asks (`rule.planreview`).
- The byline holds the date; a line under it names each round and what prompted it (`rule.editinplace`).
- Each round is one write, after the owner's last read: read the page as it stands and every answer the owner gave on it, and change only the parts that change, carrying each answer over. Every round is kept, by the page's history or, without one, by a copy of the page as the owner left it.
- When the owner says they responded, in any words, read the page and every answer they gave before anything else (`rule.readall`), and answer each comment where the owner can see it beside the comment.
- The Final is a page or a section of its own, named Final (`rule.finaltab`), cleaned as `rule.cleanfinal` says. An agent's report is kept beside the plan (`rule.savereport`). In Codex the report is the agent's last message, in the agent's own session record under `$CODEX_HOME/sessions` (`~/.codex/sessions` where that is not set), which also counts the tokens it used; a script copies it into the file, so it is never retyped or shortened, and the record is never read into context.
