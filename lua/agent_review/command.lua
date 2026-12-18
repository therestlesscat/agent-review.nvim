-- The command :AgentReview.
local config = require('agent_review.config')
local git = require('agent_review.git')
local layout = require('agent_review.ui.layout')
local question = require('agent_review.ui.question')
local session = require('agent_review.session')
local sides = require('agent_review.ui.sides')
local spinner = require('agent_review.ui.spinner')

local M = {}

-- The modes `mode(1)` reports while a command typed after <C-o>, from
-- Insert or Replace mode, or after <C-\><C-o>, from Terminal mode, runs.
-- Neovim then goes back to Insert mode in the window the command left the
-- cursor in.
local PENDING = { niI = true, niR = true, niV = true, ntT = true }

local USAGE = 'use :AgentReview open [id] [repository], :AgentReview send, :AgentReview finish, :AgentReview close, :AgentReview refresh or :AgentReview comments'

-- What the words `args` after :AgentReview ask for: the `action`, the `id` and
-- `repo` of open, and whether a ! `force`s it. Returns nil and the reason for
-- anything else.
function M.parse(args, bang)
  local action = args[1]
  if not action then return nil, USAGE end
  -- As the user writes it, :AgentReview open!; Neovim gives the command a !
  -- only right after its name.
  if action == 'open!' then action, bang = 'open', true end
  if action ~= 'open' and action ~= 'close' and action ~= 'refresh' and action ~= 'comments' and action ~= 'send'
    and action ~= 'finish' then
    return nil, ("there is no '%s': %s"):format(sides.printable(action), USAGE)
  end
  local out = { action = action, force = bang or false }
  if action ~= 'open' then
    if bang then return nil, 'only open takes a !' end
    if args[2] then return nil, action .. ' takes no more words' end
    return out
  end
  local n = 2
  if args[n] and session.is_id(args[n]) then
    out.id = args[n]
    n = n + 1
  end
  out.repo = args[n]
  if args[n + 1] then
    return nil, 'open takes an id and a repository; a space in its path is written "\\ "'
  end
  return out
end

-- Opens the review `id` of the repository at `repo`, or the newest one of the
-- repository of the current folder, whatever its state: a finished one opens
-- read-only. Returns true, or nil and the reason.
local function open(id, repo, force, quiet, wait)
  -- Full, so that a ~ is a home folder.
  local top, err = git.toplevel(repo and vim.fn.fnamemodify(repo, ':p') or vim.fn.getcwd())
  if not top then return nil, err end
  local dir
  dir, err = session.resolve(top, id)
  if not dir then return nil, err end
  return layout.open(top, dir, force, quiet, wait)
end

-- Set while the refusal's dialog waits for a key: on Neovim 0.11 and later
-- confirm() runs scheduled callbacks while it waits, and a second refusal
-- would ask inside the first.
local asking = false
-- The refusal that waits for Normal mode, if any: a newer one takes its place,
-- and an open that succeeds drops it.
local waiting

-- Whether keys the user types may answer a dialog unread: in any mode but
-- Normal, or with a key sequence pending.
local function typing()
  local mode = vim.api.nvim_get_mode()
  return (mode.mode ~= 'n' and mode.mode ~= 'nt') or mode.blocking
end

-- `text` broken at spaces into lines of at most the screen's width less 8:
-- noice.nvim shows a dialog in a box as wide as the screen and cuts each line
-- at its edge, where plain Neovim wraps it. A longer word keeps a line of its
-- own.
local function fit(text)
  local width, lines, line = math.max(20, vim.o.columns - 8), {}, nil
  for word in text:gmatch('%S+') do
    if line and vim.fn.strdisplaywidth(line .. ' ' .. word) <= width then
      line = line .. ' ' .. word
    else
      if line then table.insert(lines, line) end
      line = word
    end
  end
  table.insert(lines, line)
  return table.concat(lines, '\n')
end

local function drop()
  waiting = nil
  pcall(vim.api.nvim_del_augroup_by_name, 'agent_review_refused')
end

-- Says in a dialog why the review was refused, as a message can be cut or
-- drawn over. At once when the user asked for the review (`now`). For an
-- agent's start, only in Normal mode: Enter or o typed in a terminal or a file
-- would answer it unread. It then waits for a change of mode and looks again
-- once that change has run its course, as a mapping or an autocommand may go
-- on to Insert or Terminal mode.
local function refuse(why, now)
  local function show()
    if asking then return end
    asking = true
    local ok, err = pcall(question.confirm, fit('agent-review: ' .. why), '&OK', 1)
    asking = false
    if not ok then error(err, 0) end
  end
  drop()
  if now then return show() end
  local this = {}
  waiting = this
  local function try()
    if waiting ~= this then return end
    if not typing() then
      drop()
      return show()
    end
    vim.api.nvim_create_autocmd('ModeChanged', {
      group = vim.api.nvim_create_augroup('agent_review_refused', { clear = true }),
      once = true,
      callback = function() vim.schedule(try) end,
    })
  end
  try()
end

local function run(args, bang)
  local words, err = M.parse(args, bang)
  if not words then return nil, err end
  if words.action == 'open' then
    -- At startup (nvim -c), as before: a wait that draws would also run the
    -- work Neovim's start has queued, in the middle of the open.
    if vim.v.vim_did_enter == 0 then return open(words.id, words.repo, words.force) end
    local tab = vim.api.nvim_get_current_tabpage()
    local pending, win = PENDING[vim.fn.mode(1)], vim.api.nvim_get_current_win()
    local loading = spinner.start(('agent-review: opening %s'):format(
      words.id and 'review ' .. words.id or 'the newest review'), 100)
    local called, ok, why, refused = pcall(open, words.id, words.repo, words.force, true, loading.wait)
    loading.stop()
    if not called then error(ok, 0) end
    -- Run through <C-o> or <C-\><C-o>, with the cursor moved into the
    -- review, Neovim would go back to Insert mode in the review's side: it is
    -- read in Normal mode. Not otherwise: a cursor that stayed keeps the mode
    -- it was typed in, and :stopinsert also clears the last line, with a
    -- message given during the open.
    if ok and pending and vim.api.nvim_get_current_win() ~= win then vim.cmd.stopinsert() end
    if ok then drop() end
    -- After the line is cleared, so that it stays; only for a tab this open
    -- made, as the notice of one that was open already was given.
    local review = layout.current()
    if review and review.tab ~= tab and review.notice then
      vim.notify('agent-review: ' .. review.notice, vim.log.levels.WARN)
      review.notice = nil
    end
    return ok, why, refused
  end
  local review = layout.current()
  if not review then return nil, 'no review in this tab' end
  if words.action == 'refresh' then return layout.refresh(review) end
  if words.action == 'comments' then return layout.comments(review) end
  -- Send and Finish say what they did, and why not.
  if words.action == 'send' then
    layout.send(review)
    return true
  end
  if words.action == 'finish' then
    layout.finish(review)
    return true
  end
  layout.close(review)
  return true
end

-- Opens the review `id` of the repository `top` in a tab of its own, for an
-- agent that runs in a terminal of this Neovim, and leaves the cursor where it
-- was: the user may be typing. Returns 'OPENED', or why not. Nothing is opened
-- while text is being typed in a file or on the command line, or when the
-- setting agent_terminal.open is off.
function M.remote(id, top)
  -- Turned off, the review is left to the OPEN line that start prints.
  if not config.get('agent_terminal.open') then return 'not opened: agent_terminal.open is off' end
  local mode = vim.api.nvim_get_mode().mode
  if mode ~= 'n' and mode ~= 'nt' and mode ~= 't' then return 'busy: mode ' .. mode end
  -- Its mode is n, but Neovim makes no tab there and changes none (E11).
  if vim.fn.getcmdwintype() ~= '' then return 'busy: command-line window' end
  -- Going back to the tab takes the cursor back to its window.
  local tab = vim.api.nvim_get_current_tabpage()
  -- The version notice joins the one message below.
  local ok, opened, err, refused = pcall(open, id, top, false, true)
  if not ok then err = opened end
  local review = layout.find(session.resolve(top, id) or '')
  if vim.api.nvim_tabpage_is_valid(tab) then vim.api.nvim_set_current_tabpage(tab) end
  local dir = review and review.dir
  local notice = review and review.notice
  local why = err and sides.printable(tostring(err):match('^[^\n]*'))
  local level = why and vim.log.levels.ERROR or notice and vim.log.levels.WARN or vim.log.levels.INFO
  -- What to say now, and the review it points at: where the review is, with
  -- its tab number as it is now, or why there is none. Nothing once the
  -- review is gone.
  local function message()
    if not dir then return why and 'agent-review: ' .. why end
    local now = layout.find(dir)
    if not now then return end
    local function joined(ready)
      local parts = { ready }
      if why then table.insert(parts, 1, why) end
      if notice then table.insert(parts, notice) end
      return 'agent-review: ' .. table.concat(parts, '; ')
    end
    local number = vim.api.nvim_tabpage_get_number(now.tab)
    local text = joined(('the review is ready in tab %d (:AgentReview open goes there)'):format(number))
    -- Within the space a message has on the last line, where a longer one
    -- causes the prompt. A notice asks the user to act: it keeps the whole.
    if not notice and vim.fn.strdisplaywidth(text) > vim.v.echospace then
      text = joined(('review in tab %d'):format(number))
    end
    return text, now
  end
  -- Shown once this request has answered, so a prompt the message causes
  -- cannot hold the answer. One message: a message shown after an error goes
  -- on a line of its own, and two lines are the hit-enter prompt.
  vim.schedule(function()
    if refused then return refuse(why) end
    if review then drop() end
    -- A newer start replaces what an older one has still to say.
    local group = vim.api.nvim_create_augroup('agent_review_ready', { clear = true })
    local text = message()
    if not text then return end
    vim.notify(text, level)
    -- In Terminal mode, Neovim draws its mode message over the last line at
    -- its next redraw: said again when Terminal mode ends.
    if vim.api.nvim_get_mode().mode ~= 't' or not vim.o.showmode then return end
    vim.api.nvim_create_autocmd('ModeChanged', {
      group = group,
      callback = function()
        -- <C-\><C-o> runs one command, which may be typed on the command
        -- line, and goes back to Terminal mode, unless the command leaves the
        -- terminal's window.
        local mode = vim.v.event.new_mode
        if mode == 't' or mode == 'ntT' or mode:sub(1, 1) == 'c' then return end
        -- Not inside the autocommand: an error there gets Neovim's line
        -- naming it, and two lines are the hit-enter prompt.
        vim.schedule(function()
          local again, now = message()
          if again and not (now and now.tab == vim.api.nvim_get_current_tabpage()) then vim.notify(again, level) end
        end)
        return true
      end,
    })
  end)
  if refused then return 'REFUSED ' .. why end
  if not review then return 'not opened' end
  return 'OPENED'
end

-- Does what :AgentReview was asked for, and says why when it could not: the
-- first line, as git may have more to say than a message should hold.
function M.run(args, bang)
  local called, ok, err, refused = pcall(run, args, bang)
  if called and ok then return end
  local message = tostring(called and err or ok):match('^[^\n]*')
  if called and refused then return refuse(sides.printable(message), true) end
  vim.notify('agent-review: ' .. sides.printable(message), vim.log.levels.ERROR)
end

return M
