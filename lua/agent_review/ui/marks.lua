-- The marks of a review's threads in a buffer: a bar in the sign column on
-- each line of a thread, and a short note at the end of its first line. Each
-- review draws in a namespace of its own, kept to its two diff windows where
-- Neovim allows it.
local M = {}

-- The colour of each state of a thread.
local GROUPS = {
  draft = 'AgentReviewDraft',
  waiting = 'AgentReviewWaiting',
  fixed = 'AgentReviewDone',
  answered = 'AgentReviewDone',
  refused = 'AgentReviewRefused',
  ['anchor-lost'] = 'AgentReviewRefused',
}

local DEFAULTS = {
  AgentReviewDraft = 'DiagnosticHint',
  AgentReviewWaiting = 'DiagnosticWarn',
  AgentReviewDone = 'DiagnosticOk',
  AgentReviewRefused = 'DiagnosticError',
}

-- Links the colours to Neovim's own, unless the user set them.
function M.colours()
  for group, link in pairs(DEFAULTS) do vim.api.nvim_set_hl(0, group, { link = link, default = true }) end
end

-- The namespace of the review in the folder `dir`: one per review, so that two
-- reviews of one repository each show their own threads.
function M.namespace(dir) return vim.api.nvim_create_namespace('agent_review_marks:' .. dir) end

-- Keeps the namespace `ns` to the windows `wins`. The functions for it are
-- Neovim's private ones: nvim__win_add_ns in 0.10, nvim__ns_set from 0.11.
-- Without either, the marks show in every window.
function M.scope(ns, wins)
  if vim.api.nvim__ns_set then
    pcall(vim.api.nvim__ns_set, ns, { wins = wins })
  elseif vim.api.nvim__win_add_ns then
    for _, win in ipairs(wins) do pcall(vim.api.nvim__win_add_ns, win, ns) end
  end
end

-- Each thread has two kinds of mark. One holds its place: it starts at its
-- first line and ends at the start of the line after its last, so that a line
-- deleted, emptied or typed again at either end leaves it telling the
-- thread's lines. It shows nothing: Neovim would draw a bar on that line after
-- too, and before 0.12 it still draws a mark whose lines were all deleted.
-- The bars, and the note on the first, are marks of one line each, drawn
-- again with the place at each draw; Neovim hides those when their line is
-- deleted, and 0.10 hides only those from other windows.

-- Whether the mark `details` (from nvim_buf_get_extmark_by_id) at `row`,
-- `col` still spans something. One whose lines were deleted has its end at
-- its start (0.12 also calls it invalid).
function M.whole(row, col, details)
  return details.end_row > row or (details.end_row == row and details.end_col > col)
end

-- Where the thread whose marks are `entry` (as M.draw records them) is in
-- `buf`: its first and last line, counted from 1; nil when its place is gone
-- or does not look whole.
function M.lines(buf, ns, entry)
  local mark = vim.api.nvim_buf_get_extmark_by_id(buf, ns, entry.at, { details = true })
  if not mark[1] or not M.whole(mark[1], mark[2], mark[3]) then return nil end
  -- It ends at the start of the line after the thread, unless a line was
  -- joined to the thread's last: then it ends inside that one.
  local d = mark[3]
  return mark[1] + 1, d.end_col == 0 and d.end_row or d.end_row + 1
end

-- 0.10 hides a mark from other windows only when it says so.
local SCOPED = vim.api.nvim__win_add_ns ~= nil and vim.api.nvim__ns_set == nil

-- Takes the marks `entry` off `buf`.
local function drop(buf, ns, entry)
  pcall(vim.api.nvim_buf_del_extmark, buf, ns, entry.at)
  for _, bar in ipairs(entry.bars) do pcall(vim.api.nvim_buf_del_extmark, buf, ns, bar) end
end

-- Draws the threads `items` in `buf`, in the namespace `ns`. Each item has the
-- thread's `id`, `kind` and `state`, and its lines, `line` to `line_end`.
-- `record` holds the marks drawn there before, by thread id, and is brought up
-- to date. With `keep`, a place that is there and whole stays where it is, as
-- edits moved it: only its look and its bars change. Marks of threads not in
-- `items` go.
function M.draw(buf, ns, items, record, keep)
  local wanted = {}
  for _, item in ipairs(items) do wanted[item.id] = true end
  for id, entry in pairs(record) do
    if not wanted[id] then
      drop(buf, ns, entry)
      record[id] = nil
    end
  end
  local count = vim.api.nvim_buf_line_count(buf)
  for _, item in ipairs(items) do
    local entry = record[item.id]
    local first, last
    if keep and entry then
      first, last = M.lines(buf, ns, entry)
      -- Not whole: left as it is, to be found by its text when the file is
      -- saved.
      if not first then goto next end
    end
    first, last = first or item.line, math.min(last or item.line_end, count)
    if first > count then
      if entry then drop(buf, ns, entry) end
      record[item.id] = nil
      goto next
    end
    do
      local group = GROUPS[item.state] or 'AgentReviewRefused'
      if entry then
        for _, bar in ipairs(entry.bars) do pcall(vim.api.nvim_buf_del_extmark, buf, ns, bar) end
      end
      local at = vim.api.nvim_buf_set_extmark(buf, ns, first - 1, 0, {
        id = entry and entry.at, end_row = last, end_col = 0, invalidate = true,
      })
      local bars = {}
      for line = first, last do
        local opts = { sign_text = '▍', sign_hl_group = group, invalidate = true, scoped = SCOPED or nil }
        if line == first then
          opts.virt_text = { { ('%s %s · %s'):format(item.id, item.kind, item.state), group } }
          opts.virt_text_pos = 'eol'
        end
        table.insert(bars, vim.api.nvim_buf_set_extmark(buf, ns, line - 1, 0, opts))
      end
      record[item.id] = { at = at, bars = bars }
    end
    ::next::
  end
end

-- Takes every mark of `ns` off `buf`.
function M.clear(buf, ns)
  if vim.api.nvim_buf_is_valid(buf) then vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1) end
end

return M
