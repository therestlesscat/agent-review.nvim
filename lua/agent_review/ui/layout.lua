-- The review tab: the file panel, and the two sides of the open file in
-- Neovim's own diff mode.
local anchor = require('agent_review.anchor')
local comments = require('agent_review.ui.comments')
local config = require('agent_review.config')
local files = require('agent_review.files')
local git = require('agent_review.git')
local keys = require('agent_review.ui.keys')
local marks = require('agent_review.ui.marks')
local panel = require('agent_review.ui.panel')
local question = require('agent_review.ui.question')
local reply = require('agent_review.reply')
local send = require('agent_review.send')
local session = require('agent_review.session')
local sides = require('agent_review.ui.sides')
local store = require('agent_review.store')
local thread = require('agent_review.ui.thread')
local threads = require('agent_review.ui.threads')
local watch = require('agent_review.ui.watch')

local M = {}

local MARKS = vim.api.nvim_create_namespace('agent_review_panel')
-- The colours of the panel's icons, apart from the open file's mark.
local ICONS = vim.api.nvim_create_namespace('agent_review_panel_icons')

-- The reviews that are open in this Neovim, by their tab page. A review is:
--   top, dir, id       its repository, its folder and the name of that
--   session            session.json
--   rows, row          the changed files, and the open one
--   read_only          why it cannot be written; nil when it can
--   token, timer       the token of its lock while it has it; the timer that
--                      looks at the lock and the session once a minute
--   keys               what is mapped in the panel (rows of config.keys)
--   panel_buf          the buffer of the panel
--   panel_win, old_win, new_win
--   panel_side         the side of the tab the panel is on, as when it was made
--   panel_hidden       whether the review closed the panel's window, for want
--                      of room or by its key
--   panel_off          whether the panel was hidden with its key, and stays so
--                      until the key is pressed again
--   old_buf, new_buf   what the two sides show; old_label, new_label their bars
--   items              the item of each line of the panel: a row, or a folder
--                      (panel.lines)
--   icon               the icon of a file by its path in the panel, when it
--                      shows icons (icon_of), set at each draw
--   open_line          the line of the open row in the panel, or of the closed
--                      folder that holds it
--   closed             the folders of the panel that are closed, by
--                      panel.folder_key, each as { section, folder }; kept
--                      while the tab is open
--   laid               Neovim's columns and lines when its windows were last
--                      laid out
--   bufs, olds         its other buffers by name, and the old sides read
--   threads            its comments as threads (threads.build), read again
--                      after each write of comments.json
--   places             where each thread is now, by its id (threads.place);
--                      `followed` when only a diff tells it (follow_lost)
--   texts              by path, the lines of the new side `places` was found in
--   counts             the threads counted, for the panel (threads.counts)
--   known              whether comments.json held comments when last read
--   data, data_token   what it held then, to write it again should it go missing,
--                      and the lock's token at the time: what was read before
--                      another Neovim had the review is out of date
--   original           the repository it was started in, when this is a copy of it
--   ns                 the namespace of its marks
--   marks              by buffer, the marks drawn there: the `side` and `path`
--                      it shows, and the marks of each thread by its id (`ids`)
--   new_own            whether the new side is the user's own file
--   holding, held      the autocommand that keeps that side's options over a
--                      reload of its file, and the options while it runs
--   reloads            by buffer, the autocommand that has a file mended when its
--                      reload fails (mend_file)
--   empty              by side, the label of the side shown when it has nothing
--                      in it, which takes no comments
--   poll               the timer that looks for new replies (watch.start)
--   replies_at         the signature of the replies folder when last looked at
--   writing            the temporary files in it then (watch.unfinished)
--   seen               the replies as the last look read them: only a look
--                      changes it, so a reply another read took in first is
--                      still new to the next look
--   finish_closes      whether a Finish under way, or done, closes the tab
--                      itself: its message says what is unanswered
--   looks, looking     how many looks ran, and whether one is at work
--   index, index_at    in a staged review, the path of git's index, and its
--                      signature when last looked at
--   news               in a staged review, by path, the staged copy as M.show
--                      last read it (`side`), and the index's signature then (`at`)
--   limited            the new side whose bracket matcher is limited: its buffer,
--                      the limit, and what it `was`
local reviews = {}

-- 'scrollopt' as it was before the first review opened: diff mode changes
-- that global option, and Neovim does not always put it back.
local scrollopt

local function say(message) vim.notify('agent-review: ' .. message, vim.log.levels.ERROR) end

local function tell(message) vim.notify('agent-review: ' .. message, vim.log.levels.INFO) end

-- Says what the repair of a Send cut short did, as send.repair returns it, or
-- why it could not be done.
local function tell_repair(repaired, err)
  if not repaired then return say(err) end
  if repaired.finished then
    tell(('batch %d had not reached the agent; it is sent now'):format(repaired.finished))
  elseif repaired.unsent then
    tell(('%s %s marked sent in a batch that was never handed over; %s again'):format(
      table.concat(repaired.unsent, ' '), #repaired.unsent == 1 and 'was' or 'were',
      #repaired.unsent == 1 and 'it is a draft' or 'they are drafts'))
  end
end

-- The review in the folder `dir` that is open, or nil.
function M.find(dir)
  for tab, review in pairs(reviews) do
    if review.dir == dir and vim.api.nvim_tabpage_is_valid(tab) then return review end
  end
end

-- The review of the current tab, or nil.
function M.current() return reviews[vim.api.nvim_get_current_tabpage()] end

-- The folders of the reviews whose file list is being read, by open.
local opening = {}

-- The reviews being finished after a window of their tab closed, by folder:
-- their tab is gone, and they stay loaded, with their lock, until their
-- final comment window closes.
local finishing = {}

-- Whether the folder of `review` still holds the review: session.json is written
-- once, and never replaced.
local function in_place(review) return vim.uv.fs_stat(review.dir .. '/session.json') ~= nil end

-- Why `review` cannot be written by its state, or by where it is; nil when it
-- can.
local function over(review)
  if not in_place(review) then return 'gone, its folder was deleted' end
  local state, err = session.state(review.dir)
  if state == 'closed' then return 'replaced by a newer review' end
  if state == 'finished' then return 'finished' end
  if review.original then return 'a copy from ' .. sides.printable(vim.fn.fnamemodify(review.original, ':~')) end
  return not state and err or nil
end

local function lock_path(review) return review.dir .. '/nvim.lock' end

-- Whether `review` still has its lock, and who has it as lock_owner says, or
-- why that cannot be told. A lock that is missing for a moment, as on a
-- Windows drive while another replaces it, still counts as its own.
function M.owns(review)
  local owner, err = files.lock_owner(lock_path(review))
  if err then return false, nil, err end
  return review.token ~= nil and (not owner or owner.token == review.token), owner
end

-- Why another Neovim that has the lock keeps `review` from being written; nil
-- when none does.
local function held(owner)
  if owner and not owner.released and owner.alive and owner.pid ~= vim.uv.os_getpid() then
    return ('open in another Neovim (process %d)'):format(owner.pid)
  end
end

-- Takes the lock of `review`, which does not have it, if it is free, or
-- whatever holds it when `force` is set, and says in `review.read_only` why it cannot be written, if so.
local function claim(review, force)
  -- Not at each look: the original may be on a drive that is slow to answer.
  review.original = session.original(review.dir, review.session)
  review.read_only = over(review)
  if review.read_only then return end
  review.token = nil
  local _, owner, err = M.owns(review)
  if not force then
    review.read_only = err or held(owner)
    if review.read_only then return end
  end
  local address = vim.v.servername ~= '' and vim.v.servername or nil
  review.token, err = files.take_lock(lock_path(review), address)
  review.read_only = err
  -- A Send this review's last owner left cut short.
  if review.token then
    tell_repair(send.repair(review.dir, function()
      if M.owns(review) then return true end
      return nil, 'taken over by another Neovim'
    end))
  end
end

-- Looks again whether `review` can be written: whether it is over, and who
-- has its lock. It takes no lock. Returns whether that changed, and why the
-- review turned read-only when it newly did: news to tell.
local function look(review)
  local before, could = review.read_only, review.read_only == nil
  local why = over(review)
  local mine, owner, err = M.owns(review)
  if why then
    review.read_only = why
  elseif mine then
    review.read_only = nil
  elseif review.token then
    review.read_only = err or ('taken over by another Neovim%s'):format(owner and (' (process %d)'):format(owner.pid) or '')
    review.token = nil
  else
    -- Who keeps it out may have changed; one that left keeps the reason.
    review.read_only = err or held(owner) or review.read_only
  end
  return review.read_only ~= before, could and review.read_only or nil
end

-- The loaded buffer of the file at the full path `full`, or nil.
local function loaded_buf(full)
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buf) and vim.api.nvim_buf_get_name(buf) == full then return buf end
  end
end

-- The lines of the new side of the file at `path` in `review`, as the review
-- would show them, or nil when it has none: the user's buffer when it is
-- loaded, the file on disk, the staged copy, where a link leads. A file no
-- longer in the list is read the same way. A path read from a buffer with
-- unsaved text is put in `unsaved`, when given.
local function new_lines(review, path, unsaved)
  -- Not through a folder that is a link out of the repository.
  if not reply.from_top(review.top, path, '') then return nil end
  local row
  for _, each in ipairs(review.rows) do
    if each.path == path then row = each end
  end
  local side = sides.new(review.top, review.session, row or { path = path, status = 'modified' })
  if not side or side.kind == 'empty' then return nil end
  if side.kind == 'text' then return side.lines end
  local buf = loaded_buf(side.path)
  if buf then
    if unsaved and vim.bo[buf].modified then unsaved[path] = true end
    return vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  end
  return (git.disk_lines(review.top, path))
end

-- A reader of the new sides of `review` for one placing, as threads.place
-- takes it: each file is read once, however many threads it has.
local function reader(review, unsaved)
  local read = {}
  return function(path)
    if read[path] == nil then read[path] = new_lines(review, path, unsaved) or false end
    return read[path] or nil
  end
end

-- Reads the comments of `review` and the replies to them into
-- `review.threads`. What cannot be read is said; comments that cannot be read
-- count as none, and so does a reply.
local function load_threads(review)
  -- Missing for a moment, as on a Windows drive while another Neovim replaces
  -- it: the threads read before stand, and a write waits for the file, or puts
  -- it back.
  if review.known and not vim.uv.fs_stat(review.dir .. '/comments.json') then return end
  local data, err = store.load(review.dir)
  if data then
    review.known, review.data, review.data_token = #data.comments > 0, data, review.token
  else
    say(err)
    data = { comments = {} }
  end
  local replies, unread, why = {}, {}, nil
  for _, comment in ipairs(data.comments) do
    if comment.state == 'sent' then
      local answer, reason = reply.load(review.dir, comment.id)
      replies[comment.id] = answer
      if reason then
        table.insert(unread, comment.id)
        why = why or reason
      end
    end
  end
  if #unread > 0 then
    say(('the replies to %s cannot be read: %s'):format(table.concat(unread, ', '), why))
  end
  review.threads = threads.build(data.comments, replies)
  -- For the thread window: the reply to each comment, and those unread.
  review.replies, review.unread = replies, {}
  for _, id in ipairs(unread) do review.unread[id] = true end
end

-- Whether comments.json, which held comments, is missing for longer than a
-- write of another Neovim takes on a Windows drive. Not waited for when the
-- whole folder is gone.
local function gone(review)
  local path = review.dir .. '/comments.json'
  return review.known and not vim.uv.fs_stat(path)
    and not (in_place(review) and vim.wait(500, function() return vim.uv.fs_stat(path) ~= nil end, 50))
end

-- Writes comments.json again from what `review` last read, when it has gone
-- missing: this review may hold the only copy of its drafts. Only while this
-- Neovim has the lock it had at that read, as no other wrote the file since.
-- Called before Send and Finish read the drafts, which would find none, and
-- before the lock is given up. Returns whether the file is there, or was never
-- needed; false for a review that is read-only, whose file is not looked at.
local function bring_back(review)
  if review.read_only then return false end
  if not gone(review) then return true end
  if not in_place(review) then return false end
  if review.data_token ~= review.token or not M.owns(review) then return false end
  if not store.restore(review.dir, review.data) then return false end
  tell('wrote comments.json back, it was missing')
  return true
end

-- What to say when the folder of `review` is gone, as after `git clean -fdx`, and
-- the number of its drafts; nil when it is there. Nothing can be written back,
-- so the text of the drafts goes to the unnamed register. Not of a review that
-- another Neovim has: the drafts are that one's.
local function folder_gone(review)
  if in_place(review) then return nil end
  local out = {}
  for _, thread in ipairs(review.token and review.threads or {}) do
    for _, c in ipairs(thread.comments) do
      if c.state == 'draft' then table.insert(out, ('%s:%d\n%s\n'):format(sides.printable(c.path), c.line, c.body)) end
    end
  end
  if not out[1] then return 'the folder of the review is gone', 0 end
  comments.keep_too(table.concat(out, '\n'))
  -- With 'clipboard' set, a plain p pastes another register. The keys stand early:
  -- noice cuts the end of a message, at 80 columns after 30 characters.
  return ('folder gone; ""p pastes %d %s'):format(#out, #out == 1 and 'draft' or 'drafts'), #out
end

-- Whether `review` may write now: not over a comments.json that is missing
-- while it held comments, and only while this Neovim has the review's lock,
-- asked at this moment. Returns true, or nil and why not.
local function may_write(review)
  -- On a Windows drive the file is missing for a moment while another Neovim
  -- replaces it; a write then would put a list of one comment over all.
  local missing = gone(review)
  -- After the wait: another Neovim may have taken the review over in it.
  if not M.owns(review) then
    local _, news = look(review)
    return nil, 'this review is ' .. (news or review.read_only or 'read-only')
  end
  if missing then return nil, review.dir .. '/comments.json is missing' end
  return true
end

-- Writes the comments of `review` by calling `write`, a function of store:
-- not over a comments.json that is missing while it held comments, and only
-- while this Neovim has the review's lock, asked just before the write. Then
-- reads them again. Returns true, or nil after saying why not.
local function store_write(review, write)
  if review.read_only then return nil end
  bring_back(review)
  local ok, err = may_write(review)
  if not ok then
    say(err .. '; nothing was written')
    return nil
  end
  ok, err = write()
  if not ok then
    say(err)
    return nil
  end
  load_threads(review)
  return true
end

-- Whether the place `at` of a thread leaves it where its mark in the new side
-- of `path` is: lost, or in that file. A reply can move a thread to another.
local function stays(at, path) return not at or (at.side == 'new' and at.path == path) end

-- Reads the places of the threads in the user's buffers with unsaved text
-- from their marks, which follow what is typed. A mark that does not look
-- whole keeps the place found by its text, and so does a thread that a reply
-- moved to another file.
local function from_marks(review)
  for buf, record in pairs(review.marks) do
    if record.side == 'new' and vim.api.nvim_buf_is_valid(buf) and vim.bo[buf].modified then
      for id, mark in pairs(record.ids) do
        local first, last = marks.lines(buf, review.ns, mark)
        local at = review.places[id]
        if first and stays(at, record.path) then
          review.places[id] = {
            side = 'new', path = record.path, line = first, line_end = last, followed = at and at.followed or nil,
          }
        end
      end
      review.texts[record.path] = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    end
  end
  review.counts = threads.counts(review.threads, review.places)
end

-- Whether `buf` holds more than the one empty line of a file that was not read.
local function has_text(buf) return not vim.deep_equal(vim.api.nvim_buf_get_lines(buf, 0, -1, false), { '' }) end

-- Reads the file of `buf`, the user's own buffer, again, after an error that an
-- autocommand raised kept Neovim from reading it: under pcall, Neovim treats an
-- error as one that ends the command (#54). `silent!` keeps it from that, and
-- `unsilent` keeps the messages that the autocommands show. Only after such an
-- error: under `silent!`, an autocommand that catches the error of a command of
-- its own does not see it. `as` is what to give :edit, such as an encoding.
local function read_again(buf, as)
  if vim.fn.filereadable(vim.api.nvim_buf_get_name(buf)) == 0 then return end
  local shortmess = vim.o.shortmess
  -- Neovim told of a swap file at the first read: it does not ask about it now.
  vim.o.shortmess = shortmess .. 'A'
  pcall(vim.api.nvim_buf_call, buf, function()
    local view = vim.fn.winsaveview()
    local ok = pcall(vim.cmd, 'silent! unsilent edit! ' .. (as or ''))
    -- Vimscript's :throw ends the read all the same: then with no autocommands.
    -- With no error, an autocommand may show the file with no text, as a picture.
    if not ok and not has_text(buf) then pcall(vim.cmd, 'noautocmd edit! ' .. (as or '')) end
    vim.fn.winrestview(view)
  end)
  vim.o.shortmess = shortmess
end

-- By buffer, what `state` gave when `mend` last looked at it.
local noted = {}

local function state(buf)
  return { tick = vim.api.nvim_buf_get_changedtick(buf), count = vim.api.nvim_buf_line_count(buf), readonly = vim.bo[buf].readonly }
end

-- Whether `buf` is as a reload cut short leaves it, with two empty lines at its
-- end, or empty and read-only, and is not what its file holds. nil when the file
-- cannot be read.
local function differs(buf)
  local last = vim.api.nvim_buf_get_lines(buf, -3, -1, false)
  if last[1] ~= '' or last[#last] ~= '' or #last == 1 and not vim.bo[buf].readonly then return false end
  local ok, disk = pcall(vim.fn.readfile, vim.api.nvim_buf_get_name(buf))
  if not ok then return nil end
  return not vim.deep_equal(#disk > 0 and disk or { '' }, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
end

-- Reads the file of `buf` again when an error of an autocommand cut its reload
-- short, whoever began it: the review, Neovim's own file watcher (from 0.13), or
-- any Lua code that runs :checktime. Neovim then puts the old text back with two
-- empty lines after it, or leaves an empty file empty and read-only. It fires no
-- event after that, and takes the file as read: no :checktime finds the change
-- again, and :w writes the old text over it (#63). What tells it is that Neovim
-- counts no change: there are more lines, and the changedtick is the same. An
-- empty file has no more, and turned read-only. A buffer not seen before is told
-- by its file alone. Returns whether it was read again.
local function mend(buf)
  local was, now = noted[buf], state(buf)
  local cut = not was
  if was and was.tick == now.tick then
    cut = now.count > was.count or now.readonly and not was.readonly and not vim.bo[buf].modified and not has_text(buf)
  end
  if cut then cut = differs(buf) end
  if not cut then
    -- One whose file cannot be read now is tried again at a later look.
    noted[buf] = cut == false and now or was or now
    return false
  end
  -- As Neovim's own reload: in the encoding and with the line ends it has, and
  -- not listed when it was not.
  local bo = vim.bo[buf]
  local listed = bo.buflisted
  read_again(buf, (bo.fileencoding ~= '' and '++enc=' .. bo.fileencoding .. ' ' or '') .. '++ff=' .. bo.fileformat)
  -- Refused, as while a mapping waits for a key: tried again at a later look.
  if not vim.api.nvim_buf_is_valid(buf) or vim.api.nvim_buf_get_changedtick(buf) == now.tick then return false end
  bo.buflisted = listed
  if was and was.readonly then bo.readonly = true end
  noted[buf] = state(buf)
  return true
end

-- Whether Neovim reloads `buf` without a question: it has 'autoread', and no
-- unsaved text. Not vim.bo: it reads nil when the buffer has no value of its own.
local function autoreads(buf) return not vim.bo[buf].modified and vim.fn.getbufvar(buf, '&autoread') == 1 end

-- Has Neovim check whether the file of `buf` changed on disk, and reload it
-- as the user's options and autocommands say.
local function checktime(buf)
  if autoreads(buf) then mend(buf) else noted[buf] = state(buf) end
  if pcall(vim.cmd, 'checktime ' .. buf) or not vim.api.nvim_buf_is_valid(buf) then return end
  mend(buf)
end

-- Reloads `buf`, the user's buffer of a file with no unsaved text, when the
-- file on disk changed, as Neovim does with 'autoread'. A user who set
-- 'noautoread' is not asked from a timer: nothing is run, and 'noautoread'
-- is returned, for the warning. A file that is gone is not checked: Neovim
-- would print E211, which pcall does not catch.
local function reload(buf)
  if not vim.uv.fs_stat(vim.api.nvim_buf_get_name(buf)) then return nil end
  -- Not vim.bo: it reads nil when the buffer has no value of its own.
  if vim.fn.getbufvar(buf, '&autoread') ~= 1 then return 'noautoread' end
  checktime(buf)
end

-- Puts each thread of `list` that `places` has as lost on the lines that took
-- the place of its own, in the file as `read` gives it: the agent changes the
-- lines a comment is on, and their text finds them no more. Such a place is
-- `followed`, and is never written, so a change undone finds the comment's own
-- lines again. Not a comment that was never sent: it is sent with its own
-- lines, and Send says they are lost. Then keeps the files `places` is for, to
-- follow the next change from.
local function follow_lost(review, list, places, read)
  local follow = {}
  for _, thread in ipairs(list) do
    local at = review.places[thread.id]
    local was = at and at.side == 'new' and review.texts[at.path]
    if was and places[thread.id] == false and thread.first.state ~= 'draft' then
      follow[at.path] = follow[at.path] or anchor.follow(was, read(at.path) or {})
      local first, last = follow[at.path](at.line, at.line_end)
      if first then
        places[thread.id] = { side = 'new', path = at.path, line = first, line_end = last, followed = true }
      end
    end
  end
  for _, at in pairs(places) do
    if at and at.side == 'new' then review.texts[at.path] = read(at.path) end
  end
end

-- Places each thread of `review` in its file as it is now, and writes where
-- they moved, but for those in a buffer with unsaved text: those are written
-- when the file is saved. A thread with a mark in unsaved text that its text
-- no longer finds keeps its place: the mark follows what is typed, and one
-- that broke is found by its text when the file is saved. From a look
-- (`from_look`), a buffer is reloaded as `reload` does, which asks nothing.
local function place(review, from_look)
  -- A loaded buffer may be older than its file: the reviewer had it open
  -- while the agent changed it.
  local checked = {}
  for _, thread in ipairs(review.threads) do
    local path = thread.first.side == 'new' and thread.first.path
    if path and not checked[path] then
      checked[path] = true
      local buf = loaded_buf(review.top .. '/' .. path)
      if buf and not vim.bo[buf].modified then
        if from_look then reload(buf) else checktime(buf) end
      end
    end
  end
  local held = {}
  for buf, record in pairs(review.marks) do
    if record.side == 'new' and vim.api.nvim_buf_is_valid(buf) and vim.bo[buf].modified then
      for id in pairs(record.ids) do held[id] = review.places[id] end
    end
  end
  local unsaved = {}
  local read = reader(review, unsaved)
  local places, moves = threads.place(review.threads, read)
  for id, at in pairs(held) do
    if places[id] == false then places[id] = at end
  end
  follow_lost(review, review.threads, places, read)
  review.places = places
  -- Only a thread placed in the user's unsaved text waits for the save; one
  -- placed in the staged copy, or where a link leads, does not.
  for id, fields in pairs(moves) do
    if unsaved[fields.path] then moves[id] = nil end
  end
  if next(moves) and not review.read_only then
    store_write(review, function() return store.move(review.dir, moves) end)
  end
  review.counts = threads.counts(review.threads, review.places)
end

-- Reads the comments of `review` again and places them.
local function reread(review)
  load_threads(review)
  place(review)
end

-- Whether a review that is open has the buffer `buf`.
local function owned(buf)
  for _, review in pairs(reviews) do
    if review.panel_buf == buf or vim.tbl_contains(vim.tbl_values(review.bufs), buf) then return true end
  end
  return false
end

-- A new buffer that is no file, named `name`. Returns nil and the reason when
-- a review has one of that name: one of another repository that was started
-- in the same second. Another one is what a restored session left, and goes.
local function scratch(name)
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_get_name(buf) == name then
      if owned(buf) then return nil, 'there is a buffer ' .. sides.printable(name) .. ' already' end
      vim.api.nvim_buf_delete(buf, { force = true })
    end
  end
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_name(buf, name)
  return buf
end

local function set_lines(buf, lines)
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
end

-- The longest that Neovim's bracket matcher (matchparen) may search in a side of
-- a review, in milliseconds. Its own limit is 300, and it runs several times as a
-- file is shown: it searches the lines on screen, and the closed folds of a diff
-- count as such, so that can be the whole file.
local MATCHER_MS = 30

-- That limit, or `own`, the limit set already, when it is lower.
local function matcher_limit(own)
  return math.min(tonumber(own) or tonumber(vim.g.matchparen_timeout) or 300, MATCHER_MS)
end

-- Gives the new side the limit back that it had before the review showed it.
local function free_matcher(review)
  local held = review.limited
  review.limited = nil
  -- Not when something else set it since.
  if held and vim.api.nvim_buf_is_valid(held.buf) and vim.b[held.buf].matchparen_timeout == held.limit then
    vim.b[held.buf].matchparen_timeout = held.was
  end
end

-- Limits the bracket matcher in `buf`, the new side, which may be the user's own
-- file, while the review shows it.
local function limit_matcher(review, buf)
  free_matcher(review)
  if not vim.api.nvim_buf_is_valid(buf) then return end
  local was = vim.b[buf].matchparen_timeout
  review.limited = { buf = buf, was = was, limit = matcher_limit(was) }
  vim.b[buf].matchparen_timeout = review.limited.limit
end

-- The buffer of `side`, which is no file, for the file at `path`: `place` is
-- 'old', 'staged' or 'new'.
local function text_buf(review, place, path, side)
  local name = ('agent-review://%s/%s/%s'):format(review.id, place, path)
  local buf, err = review.bufs[name], nil
  if not buf or not vim.api.nvim_buf_is_valid(buf) then
    buf, err = scratch(name)
    if not buf then return nil, err end
    review.bufs[name] = buf
  end
  -- :bdelete makes it a file, and :edit empties it.
  vim.bo[buf].buftype = 'nofile'
  vim.b[buf].matchparen_timeout = matcher_limit()
  -- The same text is not written again: Neovim would parse and compare it anew,
  -- and match brackets once more.
  local text = side.lines or {}
  if not vim.deep_equal(vim.api.nvim_buf_get_lines(buf, 0, -1, false), text) then set_lines(buf, text) end
  -- Also when nothing was written: a new buffer holds one empty line already.
  vim.bo[buf].modifiable = false
  -- From the path and the lines alone; no modeline is read.
  local filetype, on_detect = vim.filetype.match({ buf = buf, filename = path })
  if filetype and vim.bo[buf].filetype ~= filetype then
    if on_detect then on_detect(buf) end
    -- Not vim.bo: while another process has the review opened, it keeps an error
    -- of an autocommand for the next call, whatever that is.
    if not pcall(vim.fn.setbufvar, buf, '&filetype', filetype) then
      -- The error kept the autocommands after it from running, such as the one
      -- that sets the syntax: once more, as read_again does.
      pcall(vim.cmd, ('silent! unsilent call setbufvar(%d, "&filetype", %s)'):format(buf, vim.fn.string(filetype)))
    end
  end
  return buf
end

-- The user's own buffer of the file at `path`, read. It is read whatever the
-- error: one of an autocommand, or a swap file, which Neovim does not ask
-- about here.
local function file_buf(path)
  local buf = vim.fn.bufadd(path)
  local ok, err = pcall(vim.fn.bufload, buf)
  if not ok and tostring(err):find('E325:', 1, true) then
    say(sides.printable(vim.fs.basename(path)) .. ' has a swap file: another Neovim has it open, or left unsaved text')
  end
  -- Also when the text is there: Neovim takes it for a file that was not read
  -- well, and refuses :w (E13).
  if not ok then read_again(buf) end
  vim.bo[buf].buflisted = true
  return buf
end

-- Whether the cursor is in the command-line window: the user is typing a
-- command there. Before Neovim 0.13 it cannot leave that window, and Neovim
-- makes no tab and changes no window while it is open (E11). From 0.13 the
-- window can stay open while the user works in others.
function M.in_cmdwin() return vim.fn.win_gettype() == 'command' end

-- Whether diff mode leaves 'wrap' alone, as 'diffopt' can ask.
-- Read from the text: on Neovim 0.13, vim.opt.diffopt:get() gives a table by
-- name, where it gave a list.
local function follows_wrap() return vim.tbl_contains(vim.split(vim.o.diffopt, ','), 'followwrap') end

-- Puts back diff mode's 'nowrap' in each window of `wins` that is still in
-- diff mode. :diffoff turns 'wrap' on again, when it was on before
-- :diffthis, only if 'wrap' is off then: a 'wrap' the review set would stay,
-- and go with the user's file to the next window that shows it.
local function unwrap(wins)
  if follows_wrap() then return end
  for _, win in ipairs(wins) do
    if vim.api.nvim_win_is_valid(win) and vim.wo[win].diff then vim.wo[win][0].wrap = false end
  end
end

-- Runs the diff command `command` in `win`. Turning diff mode off in a tab
-- takes the sideways scrolling from the diffs in others, so that is kept.
local function diff(win, command)
  if command == 'diffoff' then
    unwrap({ win })
  elseif command == 'diffoff!' then
    unwrap(vim.api.nvim_tabpage_list_wins(vim.api.nvim_win_get_tabpage(win)))
  end
  local before = vim.go.scrollopt
  vim.api.nvim_win_call(win, function() vim.cmd(command) end)
  if command ~= 'diffthis' then vim.go.scrollopt = before end
end

local function set_bar(win, label)
  vim.wo[win][0].winbar = label:gsub('%%', '%%%%')
end

-- The windows of the sides that are shown: both, or the one that has the
-- file when the other side is hidden (`review.hidden`, 'old' or 'new').
local function side_wins(review)
  local wins = {}
  for _, side in ipairs({ 'old', 'new' }) do
    if review.hidden ~= side and vim.api.nvim_win_is_valid(review[side .. '_win']) then
      table.insert(wins, review[side .. '_win'])
    end
  end
  return wins
end

-- The window the cursor goes to in a shown file: the new side, or the old
-- side when the new one is hidden.
local function main_win(review)
  return review.hidden == 'new' and review.old_win or review.new_win
end

-- Whether a mark must say it is kept to its namespace's windows: on 0.10,
-- as in marks.lua.
local SCOPED = vim.api.nvim__win_add_ns ~= nil and vim.api.nvim__ns_set == nil

-- The rows of the diff window `win` in the order Neovim lines them up with
-- the other side's: a line's number, or false for a filler row.
local function diff_rows(win)
  return vim.api.nvim_win_call(win, function()
    local rows, last = {}, vim.fn.line('$')
    for line = 1, last + 1 do
      for _ = 1, vim.fn.diff_filler(line) do table.insert(rows, false) end
      if line <= last then table.insert(rows, line) end
    end
    return rows
  end)
end

-- The screen rows the line `line` takes in `win`: without the filler rows
-- above it, but with another plugin's virtual lines. A line in a closed fold,
-- which both sides fold alike, counts as one.
local function line_rows(win, line)
  return vim.api.nvim_win_call(win, function()
    if vim.fn.foldclosed(line) ~= -1 then return 1 end
    local height = vim.api.nvim_win_text_height(win, { start_row = line - 1, end_row = line - 1 })
    return height.all - vim.fn.diff_filler(line)
  end)
end

-- Keeps the sides of `review` level while both wrap: under each line that
-- takes fewer screen rows than its partner, as many blank virtual lines as
-- it is short; for a filler row, under the line before it. Neovim lines the
-- sides up by lines and filler rows only. The padding of the last call goes
-- first, from every buffer it was put in.
local function level(review)
  local ns = review.level_ns
  for _, win in ipairs({ review.old_win, review.new_win }) do
    if vim.api.nvim_win_is_valid(win) then review.level_bufs[vim.api.nvim_win_get_buf(win)] = true end
  end
  for buf in pairs(review.level_bufs) do
    if vim.api.nvim_buf_is_valid(buf) then vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1) end
  end
  review.level_bufs = {}
  local wins = { review.old_win, review.new_win }
  for _, win in ipairs(wins) do
    if not (vim.api.nvim_win_is_valid(win) and vim.wo[win].diff and vim.wo[win].wrap) then return end
  end
  if vim.api.nvim_win_get_buf(review.old_win) ~= review.old_buf
    or vim.api.nvim_win_get_buf(review.new_win) ~= review.new_buf
    or review.empty.old or review.empty.new then
    return
  end
  local sides = { diff_rows(review.old_win), diff_rows(review.new_win) }
  if #sides[1] ~= #sides[2] then return end
  -- The rows to add under each line of each side: line 0 is above line 1.
  local pad, before = { {}, {} }, { 0, 0 }
  for k = 1, #sides[1] do
    local rows = {}
    for s = 1, 2 do
      -- A filler row takes one.
      rows[s] = sides[s][k] and line_rows(wins[s], sides[s][k]) or 1
    end
    if rows[1] ~= rows[2] then
      local s = rows[1] < rows[2] and 1 or 2
      local under = sides[s][k] or before[s]
      pad[s][under] = (pad[s][under] or 0) + math.abs(rows[1] - rows[2])
    end
    for s = 1, 2 do before[s] = sides[s][k] or before[s] end
  end
  for s = 1, 2 do
    local buf = vim.api.nvim_win_get_buf(wins[s])
    review.level_bufs[buf] = true
    for under, count in pairs(pad[s]) do
      local blank = {}
      for _ = 1, count do table.insert(blank, { { '', '' } }) end
      vim.api.nvim_buf_set_extmark(buf, ns, math.max(under, 1) - 1, 0,
        { virt_lines = blank, virt_lines_above = under == 0 or nil, scoped = SCOPED or nil })
    end
  end
end

-- Runs level once, after Neovim's next redraw, however many asked before
-- it: a sign column that just appeared has its width by then.
local function level_soon(review)
  if review.level_pending then return end
  review.level_pending = true
  vim.schedule(function()
    review.level_pending = false
    if reviews[review.tab] == review then level(review) end
  end)
end

-- The rows of config.keys for the windows `where` whose action is in `actions`.
local function built(where, actions)
  return vim.tbl_filter(function(key) return actions[key.action] ~= nil end, config.keys(where))
end

-- Shows the file `by` rows on from the open one, among those that can be
-- shown, in the order the panel draws them. The cursor stays on its side.
-- After the last file comes the first, and before the first the last.
local function step(review, by)
  if not review then return end
  local rows = panel.order(review.rows)
  if #rows == 0 then return end
  -- 0 when the open file has left the list, or none was shown yet.
  local at = 0
  for n, row in ipairs(rows) do
    if review.row and row.path == review.row.path then at = n end
  end
  -- From no place in the list, next goes to the first file, and previous
  -- to the last.
  local to = ((at == 0 and by < 0 and 1 or at) + by - 1) % #rows + 1
  -- A count, or the open file alone, leads back to it.
  if to == at then return end
  local ok, err = M.show(review, rows[to])
  if not ok then say(err) end
end

-- Moves the cursor to the mark `by` marks on from it, in the side of the
-- review of this tab that it is in.
local function step_mark(by)
  local review = M.current()
  local buf = vim.api.nvim_get_current_buf()
  local record = review and review.marks[buf]
  local rows = {}
  for _, entry in pairs(record and record.ids or {}) do
    -- Not a thread whose lines were deleted: 0.12 hides its marks.
    local first = marks.lines(buf, review.ns, entry)
    if first then table.insert(rows, first) end
  end
  table.sort(rows, by > 0 and function(a, b) return a < b end or function(a, b) return a > b end)
  local line = vim.api.nvim_win_get_cursor(0)[1]
  for _, row in ipairs(rows) do
    if (by > 0 and row > line) or (by < 0 and row < line) then
      return vim.api.nvim_win_set_cursor(0, { row, 0 })
    end
  end
  say(by > 0 and 'no comment below' or 'no comment above')
end

-- Open the comment window and the thread window: below, as they save
-- through draw.
local write_comment, show_thread

-- Shows the keys of the panel and of the sides over the current window; below.
local show_help

-- Gives the review's windows their widths, and shows or hides the panel;
-- below.
local lay_out, toggle_panel

-- What the keys of the diff windows do, in the review of the current tab.
local DIFF_ACTIONS = {
  change = function() write_comment('change') end,
  question = function() write_comment('question') end,
  thread = function() show_thread() end,
  -- A count before the key moves that many files.
  next_file = function() step(M.current(), vim.v.count1) end,
  prev_file = function() step(M.current(), -vim.v.count1) end,
  next_comment = function() step_mark(1) end,
  prev_comment = function() step_mark(-1) end,
  send = function()
    local review = M.current()
    if review then M.send(review) end
  end,
  finish = function()
    local review = M.current()
    if review then M.finish(review) end
  end,
  finish_commit = function()
    local review = M.current()
    if review then M.finish(review, nil, nil, { text = 'commit' }) end
  end,
  finish_now = function()
    local review = M.current()
    if review then M.finish(review, nil, nil, {}) end
  end,
  -- What the side under the cursor shows decides: both sides wrap, or both
  -- stop. The choice holds for the files shown after it. A side out of diff
  -- mode, which shows another file or will be joined again, is left to join:
  -- there :diffthis would keep the choice as the file's own 'wrap'.
  wrap = function()
    local review = M.current()
    if not review then return end
    review.wrap = not vim.wo.wrap
    for _, win in ipairs({ review.old_win, review.new_win }) do
      if vim.api.nvim_win_is_valid(win) and vim.wo[win].diff then vim.wo[win][0].wrap = review.wrap end
    end
    level(review)
  end,
  layout = function()
    local review = M.current()
    if review then lay_out(review) end
  end,
  toggle_panel = function()
    local review = M.current()
    if review then toggle_panel(review) end
  end,
  help = function()
    local review = M.current()
    if not review then return end
    -- Reached from Insert mode by <C-o>, also through a selection made
    -- there: the help is read in Normal mode.
    vim.cmd.stopinsert()
    show_help(review)
  end,
}

-- Puts the keys of the diff windows where the cursor is now, or takes them off.
local function sync_keys()
  local review, win = M.current(), vim.api.nvim_get_current_win()
  local buf = vim.api.nvim_get_current_buf()
  local there = review and (win == review.old_win and buf == review.old_buf
    or win == review.new_win and buf == review.new_buf)
  if there then keys.attach(buf, 'diff', DIFF_ACTIONS) else keys.detach() end
end

-- Writes the panel's lines again; below.
local render

-- What the keys of the panel do.
local ACTIONS = {
  open = function(review)
    local row = review.items[vim.api.nvim_win_get_cursor(0)[1]]
    if not row then return end
    -- A folder line opens every folder on it, or closes its last.
    if row.folder then
      local shut = false
      for _, path in ipairs(row.chain) do
        local key = panel.folder_key(row.section, path)
        if review.closed[key] then shut = true end
        review.closed[key] = nil
      end
      if not shut then
        review.closed[panel.folder_key(row.section, row.folder)] = { section = row.section, folder = row.folder }
      end
      return render(review)
    end
    local ok, err = M.show(review, row)
    if not ok then return say(err) end
    vim.api.nvim_set_current_win(main_win(review))
  end,
  refresh = function(review)
    local ok, err = M.refresh(review)
    if not ok then say(err) end
  end,
  next_file = function(review) step(review, vim.v.count1) end,
  prev_file = function(review) step(review, -vim.v.count1) end,
  close = function(review) M.close(review) end,
  send = function(review) M.send(review) end,
  finish = function(review) M.finish(review) end,
  layout = function(review) lay_out(review) end,
  toggle_panel = function(review) toggle_panel(review) end,
  help = function(review) show_help(review) end,
}

function show_help(review)
  keys.help(vim.api.nvim_get_current_win(), {
    { title = 'File panel', keys = review.keys },
    { title = 'Old and new side', keys = built('diff', DIFF_ACTIONS) },
  })
end

-- Maps the keys of the panel, and notes them in `review.keys`.
local function map_panel(review)
  review.keys = {}
  for _, key in ipairs(built('panel', ACTIONS)) do
    local ok, err = pcall(vim.keymap.set, key.modes, key.lhs, function() ACTIONS[key.action](review) end,
      { buffer = review.panel_buf, nowait = true, desc = key.desc })
    if ok then
      table.insert(review.keys, key)
    else
      say(('keys.panel.%s: %s'):format(key.action, sides.printable(tostring(err))))
    end
  end
end

-- Makes the buffer of the panel, with its keys. Returns true, or nil and the
-- reason.
local function make_panel(review)
  local err
  review.panel_buf, err = scratch(('agent-review://%s/files'):format(review.id))
  if not review.panel_buf then return nil, err end
  map_panel(review)
  return true
end

-- Puts the panel in its window, if it is not there; `new` is a window just
-- opened with it. Returns true when it put it there.
local function put_panel(review, new)
  if review.panel_hidden then return end
  if not new and vim.api.nvim_win_get_buf(review.panel_win) == review.panel_buf then return end
  vim.api.nvim_win_set_buf(review.panel_win, review.panel_buf)
  for name, value in pairs({
    number = false, relativenumber = false, signcolumn = 'no', foldcolumn = '0', foldenable = false, wrap = false,
    list = false, spell = false, statuscolumn = '', colorcolumn = '', cursorline = true, winfixwidth = true,
  }) do
    vim.wo[review.panel_win][0][name] = value
  end
  return true
end

-- Whether the panel's window is there and shows the panel: after the tab
-- closed, or with another buffer put in it, its cursor is not the panel's.
local function panel_shown(review)
  return review.panel_win ~= nil and vim.api.nvim_win_is_valid(review.panel_win)
    and vim.api.nvim_win_get_buf(review.panel_win) == review.panel_buf
end

-- What a line of the panel stands for, as one string: a file's path, or a
-- folder line's section, path and name.
local function item_key(item)
  return item.folder and table.concat({ item.section, item.folder, item.name }, '\0') or item.path
end

-- The icon of a file by its path, from nvim-web-devicons when the setting
-- panel_icons is on and it can be loaded; nil otherwise. The icon of a name it
-- does not know is its plain file icon; one it cannot give is none.
local function icon_of()
  if not config.get('panel_icons') then return nil end
  local loaded, devicons = pcall(require, 'nvim-web-devicons')
  if not loaded or type(devicons) ~= 'table' or type(devicons.get_icon) ~= 'function' then return nil end
  return function(path)
    local ok, icon, group = pcall(devicons.get_icon, path:match('[^/]*$'), nil, { default = true })
    if ok and type(icon) == 'string' and icon ~= '' then
      return icon, type(group) == 'string' and group or nil
    end
  end
end

-- Writes the panel's lines again. The panel's cursor stays on the file or
-- folder it was on, also when lines above it came or went; it is moved only
-- when that item's line is another, and keeps its column, so a sideways
-- scroll stays. An item gone leaves it on its line number.
function render(review)
  if not vim.api.nvim_buf_is_valid(review.panel_buf) then
    local ok, err = make_panel(review)
    if not ok then return say(err) end
  end
  local at, under
  if panel_shown(review) then
    at = vim.api.nvim_win_get_cursor(review.panel_win)
    under = review.items and review.items[at[1]]
  end
  review.icon = icon_of()
  local lines, items, open, icons = panel.lines(review)
  review.items, review.open_line = items, open
  set_lines(review.panel_buf, lines)
  vim.api.nvim_buf_clear_namespace(review.panel_buf, MARKS, 0, -1)
  vim.api.nvim_buf_clear_namespace(review.panel_buf, ICONS, 0, -1)
  if open then
    vim.api.nvim_buf_set_extmark(review.panel_buf, MARKS, open - 1, 0, { line_hl_group = 'AgentReviewOpenFile' })
  end
  for _, icon in ipairs(icons) do
    local line, from, to, group = unpack(icon)
    if group then
      vim.api.nvim_buf_set_extmark(review.panel_buf, ICONS, line - 1, from, { end_col = to, hl_group = group })
    end
  end
  if not under then return end
  local key = item_key(under)
  for line, item in pairs(items) do
    if item_key(item) == key and line ~= at[1] then
      vim.api.nvim_win_set_cursor(review.panel_win, { line, at[2] })
      return
    end
  end
end

-- Puts the panel's cursor on the line of the open file, which scrolls the
-- panel to it. Not while the panel's window shows something else.
local function follow(review)
  if review.open_line and panel_shown(review) then
    vim.api.nvim_win_set_cursor(review.panel_win, { review.open_line, 0 })
  end
end

-- Turns diff mode on in the sides that are shown. A side shown alone stays
-- in diff mode, as every side: it has nothing to compare, but it keeps the
-- review's 'nowrap' and its wrap key.
local function join(review)
  for _, win in ipairs(side_wins(review)) do
    local side = win == review.old_win and 'old' or 'new'
    diff(win, 'diffthis')
    -- :diffthis turns 'wrap' off; a choice made in the review holds.
    if review.wrap ~= nil then vim.wo[win][0].wrap = review.wrap end
    set_bar(win, review[side .. '_label'])
  end
  level(review)
end

-- The window of the side shown alone, and its buffer; nil when both are shown.
local function lone(review)
  if review.hidden == 'old' then return review.new_win, review.new_buf end
  if review.hidden == 'new' then return review.old_win, review.old_buf end
end

-- Keeps the review's marks and padding to the side windows there: on 0.11
-- and later, a closed window in the list makes Neovim refuse all of it.
local function scope(review)
  local wins = side_wins(review)
  marks.scope(review.ns, wins)
  marks.scope(review.level_ns, wins)
end

-- Runs `change`, which opens, closes or moves a side, while the tab's other
-- windows keep their size: Neovim evens them out otherwise. Returns what pcall
-- does.
local function keeping_sizes(review, change)
  local held = {}
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(review.tab)) do
    if vim.api.nvim_win_get_config(win).relative == '' and win ~= review.old_win and win ~= review.new_win then
      for _, name in ipairs({ 'winfixheight', 'winfixwidth' }) do
        if not vim.wo[win][name] then
          vim.wo[win][0][name] = true
          table.insert(held, { win, name })
        end
      end
    end
  end
  local ok, result = pcall(change)
  for _, one in ipairs(held) do
    if vim.api.nvim_win_is_valid(one[1]) then vim.wo[one[1]][0][one[2]] = false end
  end
  return ok, result
end

-- Closes the window `win` of `review`, whose place `other` takes. It is the
-- review's own close: the WinClosed watch lets it go. A comment, thread or
-- help window over it moves onto `other`; left, Neovim would draw it at the
-- top left of the screen.
local function close_own(review, win, other)
  for _, float in ipairs(vim.api.nvim_tabpage_list_wins(review.tab)) do
    local at = vim.api.nvim_win_get_config(float)
    if at.relative == 'win' and at.win == win then
      vim.api.nvim_win_set_config(float, { relative = 'win', win = other, row = at.row, col = at.col })
    end
  end
  review.hiding = win
  keeping_sizes(review, function() vim.api.nvim_win_close(win, true) end)
  review.hiding = nil
end

-- Closes the window of `side`, which has no file, so that the other side
-- takes its columns.
local function hide(review, side)
  local win = review[side .. '_win']
  local other = side == 'old' and review.new_win or review.old_win
  local current = vim.api.nvim_get_current_win()
  review.hidden = side
  -- Its diff mode is off already: put turned it off in every side. Its
  -- buffer, the review's own, takes no bar along: join sets it again.
  if vim.api.nvim_win_is_valid(win) then close_own(review, win, other) end
  -- Neovim puts the cursor in the window that takes the columns, the other
  -- side while the panel keeps 'winfixwidth'; without it, maybe the panel.
  if current == win and vim.api.nvim_win_is_valid(other) then vim.api.nvim_set_current_win(other) end
  scope(review)
end

-- Whether the sides are to stand one above the other when they have `area`
-- columns and `rows` rows between them. Side by side, the line between them
-- takes one of the columns. Stacked, it takes a row, and each side needs two:
-- for its bar and for text.
local function stacks(area, rows)
  return rows >= 5 and math.floor((area - 1) / 2) < config.get('stack_sides_when_columns_below')
end

-- How the two sides stand: 'stacked', 'beside', or nil when they were moved
-- by hand, as with <C-w>J; and the columns and rows they have between them.
local function stand(review)
  local old, new = review.old_win, review.new_win
  local at_old, at_new = vim.api.nvim_win_get_position(old), vim.api.nvim_win_get_position(new)
  local wide_old, wide_new = vim.api.nvim_win_get_width(old), vim.api.nvim_win_get_width(new)
  local high_old, high_new = vim.api.nvim_win_get_height(old), vim.api.nvim_win_get_height(new)
  if at_old[2] + wide_old < at_new[2] then return 'beside', wide_old + wide_new + 1, high_old end
  local stacked = at_old[2] == at_new[2] and wide_old == wide_new and at_old[1] < at_new[1]
  return stacked and 'stacked' or nil, math.min(wide_old, wide_new), high_old + high_new + 1
end

-- Moves the new side under the old one, or to its right. The window stays the
-- same one: win_splitmove() would end Visual mode, and part what is being
-- typed into two undos. Returns whether there was room.
local function move_side(review, under)
  -- Until Neovim 0.12, a move it refuses leaves an empty row behind.
  local _, area = stand(review)
  if not under and area < 2 * math.max(vim.o.winminwidth, 1) + 1 then return false end
  return (keeping_sizes(review, function()
    vim.api.nvim_win_set_config(review.new_win, { split = under and 'below' or 'right', win = review.old_win })
  end))
end

-- Makes the two sides equal. Each is sized by itself: a window of the user's
-- may stand between them.
local function even(review)
  local how, area, rows = stand(review)
  local set, both = vim.api.nvim_win_set_width, area - 1
  if how == 'stacked' then set, both = vim.api.nvim_win_set_height, rows - 1 end
  if not how then return end
  set(review.old_win, math.ceil(both / 2))
  set(review.new_win, math.floor(both / 2))
end

-- Scrolls the side without the cursor to the rows the other one shows. A
-- move scrolls each side by itself, and Neovim lines them up only at the
-- next scroll. Not when the user took 'scrollbind' off.
local function same_top(review)
  local from, to = review.new_win, review.old_win
  if vim.api.nvim_get_current_win() == to then from, to = to, from end
  for _, win in ipairs({ from, to }) do
    if not (vim.wo[win].diff and vim.wo[win].scrollbind) then return end
  end
  local shown, other = diff_rows(from), diff_rows(to)
  if #shown ~= #other then return end
  local view = vim.api.nvim_win_call(from, function()
    -- With the cursor in the panel, Neovim 0.12 has not worked out the top
    -- line yet.
    vim.fn.line('w0')
    return vim.fn.winsaveview()
  end)
  local at
  for k, line in ipairs(shown) do
    if line == view.topline then at = k - view.topfill end
  end
  local fill = 0
  while at and at + fill < #other and not other[at + fill] do fill = fill + 1 end
  if not (at and other[at + fill]) then return end
  vim.api.nvim_win_call(to, function() vim.fn.winrestview({ topline = other[at + fill], topfill = fill }) end)
end

-- Puts the comment and thread windows over the sides at their place again:
-- until Neovim 0.12, one stays where its side was. Later: Neovim is still
-- sizing the windows.
local function replace_floats(review)
  vim.schedule(function()
    if not vim.api.nvim_tabpage_is_valid(review.tab) then return end
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(review.tab)) do
      local at = vim.api.nvim_win_get_config(win)
      if at.relative == 'win' and (at.win == review.old_win or at.win == review.new_win) then
        vim.api.nvim_win_set_config(win, at)
      end
    end
  end)
end

-- Opens the window of the hidden side again, with `buf` in it, as a split of
-- the side shown alone: to its left for the old side, to its right for the
-- new; above and below it when the sides are to be stacked. The split halves
-- it, and the cursor stays where it is.
local function unhide(review, buf)
  local side, beside = review.hidden, (lone(review))
  local first = side == 'old'
  local function open(split)
    return keeping_sizes(review, function()
      return vim.api.nvim_open_win(buf, false, { split = split, win = beside })
    end)
  end
  local ok, win = false, nil
  if stacks(vim.api.nvim_win_get_width(beside), vim.api.nvim_win_get_height(beside)) then
    ok, win = open(first and 'above' or 'below')
  end
  if not ok then ok, win = open(first and 'left' or 'right') end
  if not ok then error(win, 0) end
  review[side .. '_win'] = win
  review.hidden = nil
  scope(review)
  -- 'winheight' and 'winwidth' may have given one side more.
  even(review)
end

-- Whether the panel leaves each side the columns that hide_files_panel asks for.
-- Always as for a file with two sides, whichever is shown, so that the panel
-- does not come and go from file to file. With no file to show it stays: it
-- alone says so.
local function panel_fits(review)
  if not config.get('hide_files_panel.enabled') or not review.row then return true end
  local area, rows
  if review.hidden then
    local win = lone(review)
    area, rows = vim.api.nvim_win_get_width(win), vim.api.nvim_win_get_height(win)
  else
    local _
    _, area, rows = stand(review)
  end
  if not review.panel_hidden then area = area + vim.api.nvim_win_get_width(review.panel_win) + 1 end
  local left = area - config.get('panel_width') - 1
  local each = stacks(left, rows) and left or math.floor((left - 1) / 2)
  return each >= config.get('hide_files_panel.when_sides_columns_below')
end

-- Closes the panel's window. The cursor, when it was there, goes back to the
-- side it came from.
local function hide_panel(review)
  local win, side = review.panel_win, main_win(review)
  local inside = vim.api.nvim_get_current_win() == win
  if inside then
    local before = vim.fn.win_getid(vim.fn.winnr('#'))
    if vim.list_contains(side_wins(review), before) then side = before end
  end
  review.panel_hidden = true
  close_own(review, win, side)
  if inside then vim.api.nvim_set_current_win(side) end
  -- Within a resize Neovim fires no WinEnter, which maps the keys.
  sync_keys()
end

-- Opens the panel again on its side of the tab, as high as both sides are
-- together: for that, stacked sides stand beside each other first, and
-- lay_out stacks them again. Without room, the panel stays hidden.
local function show_panel(review)
  -- In no window, its buffer may have been deleted or unloaded.
  if not vim.api.nvim_buf_is_loaded(review.panel_buf) then
    pcall(vim.api.nvim_buf_delete, review.panel_buf, { force = true })
    render(review)
  end
  if not review.hidden and stand(review) ~= 'beside' and not move_side(review, false) then return end
  local right = review.panel_side == 'right'
  local beside = review.hidden and lone(review) or review[right and 'new_win' or 'old_win']
  -- The user may have split the panel, and have it in a window still.
  local before = vim.fn.win_findbuf(review.panel_buf)
  -- At its width from the start: the columns of a later change would go to a
  -- window of the user's beside it.
  keeping_sizes(review, function()
    -- The side beside it gives these columns: when it has too few, the other
    -- side gives it some first, or a window of the user's would give what is
    -- missing. lay_out makes the sides equal again.
    local need = config.get('panel_width') + 2
    if not review.hidden and vim.api.nvim_win_get_width(beside) < need then
      local _, area = stand(review)
      vim.api.nvim_win_set_width(beside, math.max(math.min(need, area - 3), 1))
    end
    vim.api.nvim_open_win(review.panel_buf, false,
      { split = right and 'right' or 'left', win = beside, width = config.get('panel_width') })
  end)
  -- An autocommand may report an error although the window is there.
  for _, win in ipairs(vim.fn.win_findbuf(review.panel_buf)) do
    if not vim.list_contains(before, win) then
      review.panel_win, review.panel_hidden = win, nil
      put_panel(review, true)
      return follow(review)
    end
  end
end

-- Whether the windows of `review` can be laid out now. Not while another tab
-- is the current one: Neovim gives a tab its new size once it is. Nor while
-- the cursor is in the command-line window: a command is being typed, and
-- before Neovim 0.13, Neovim changes no window while that window is open.
-- What watches for a resize tries again after both. And not once a window
-- of the review was closed: the review is closing.
local function changeable(review)
  return vim.api.nvim_get_current_tabpage() == review.tab and not M.in_cmdwin()
    and #side_wins(review) == (review.hidden and 1 or 2)
    and (review.panel_hidden or vim.api.nvim_win_is_valid(review.panel_win))
end

-- Lays the windows of `review` out for the room there is now: the panel
-- `panel_width` wide, or hidden, and the two sides equal, the new one to the
-- right of the old one or under it. Only these windows are sized. `panel`,
-- when given, says whether the panel is shown, whatever room it leaves.
function lay_out(review, panel)
  if not changeable(review) then return end
  review.laid = { vim.o.columns, vim.o.lines }
  local function size_panel()
    if not review.panel_hidden then vim.api.nvim_win_set_width(review.panel_win, config.get('panel_width')) end
  end
  local was = review.panel_hidden
  if panel == nil then
    -- A file of the user's own in its window keeps it, but for the key.
    panel = not review.panel_off and (panel_fits(review) or not was and not panel_shown(review))
  end
  if was and panel then
    show_panel(review)
  elseif not was and not panel then
    hide_panel(review)
  end
  size_panel()
  if review.hidden then return end
  local moved = was ~= review.panel_hidden
  -- Twice at most: sides moved by hand show their room only once put back.
  for _ = 1, 2 do
    local how, area, rows = stand(review)
    local under = stacks(area, rows)
    if how == (under and 'stacked' or 'beside') or not move_side(review, under) then break end
    moved = true
    size_panel()
  end
  even(review)
  if moved then
    same_top(review)
    replace_floats(review)
  end
end

-- Shows the panel, with the cursor in it, or hides it, whatever room there is.
-- Hidden so, it stays hidden; shown so, it may be hidden for want of room at
-- the next layout.
function toggle_panel(review)
  if not changeable(review) then return end
  local show = review.panel_hidden == true
  lay_out(review, show)
  if show and review.panel_hidden then return say('there is no room for the file panel') end
  review.panel_off = not show or nil
  if not show then return end
  -- From Insert mode by <C-o>, Neovim would go back to it in the panel.
  vim.cmd.stopinsert()
  vim.api.nvim_set_current_win(review.panel_win)
end

-- Lays the windows of `review` out if Neovim's size changed since the last
-- time. A change of height alone keeps the widths set by hand: it matters
-- only to sides that are stacked, or now have the rows for it.
local function resized(review)
  local laid = review.laid
  if not changeable(review) or vim.deep_equal(laid, { vim.o.columns, vim.o.lines }) then return end
  if laid[1] ~= vim.o.columns then return lay_out(review) end
  review.laid = { vim.o.columns, vim.o.lines }
  if review.hidden then
    -- The rows may be enough now for sides that are stacked.
    if review.panel_hidden and panel_fits(review) then lay_out(review) end
    return
  end
  local how, area, rows = stand(review)
  if stacks(area, rows) ~= (how == 'stacked') then
    -- The panel stays when it is there.
    return lay_out(review, not review.panel_hidden or nil)
  end
  if how == 'stacked' then even(review) end
end

-- Turns diff mode off when one of the sides is another file, and on again
-- when both are back.
local function check_sides(review)
  -- A side shown alone: in diff mode while it shows its file.
  if review.hidden then
    local win, buf = lone(review)
    if not vim.api.nvim_win_is_valid(win) then return end
    local shown = vim.api.nvim_win_get_buf(win) == buf
    if shown and not vim.wo[win].diff then
      join(review)
    elseif not shown and vim.wo[win].diff then
      diff(win, 'diffoff')
    end
    return
  end
  if not (vim.api.nvim_win_is_valid(review.old_win) and vim.api.nvim_win_is_valid(review.new_win)) then return end
  local old_in = vim.api.nvim_win_get_buf(review.old_win) == review.old_buf
  local new_in = vim.api.nvim_win_get_buf(review.new_win) == review.new_buf
  local old_on, new_on = vim.wo[review.old_win].diff, vim.wo[review.new_win].diff
  if old_in and new_in then
    if not (old_on and new_on) then join(review) end
    return
  end
  -- In all windows: the file that is hidden now would still be compared.
  if old_on or new_on then diff(review.new_win, 'diffoff!') end
  level(review)
end

-- Puts `buf` in `win`. An autocommand may report an error although it is
-- there. Returns true, or nil and the reason.
local function put_buf(win, buf)
  local before = vim.api.nvim_win_get_buf(win)
  local _, err = pcall(vim.api.nvim_win_set_buf, win, buf)
  if vim.api.nvim_win_get_buf(win) == buf then return true end
  if not vim.bo[before].modified then return nil, tostring(err) end
  local name = vim.fs.basename(vim.api.nvim_buf_get_name(before))
  return nil, sides.printable(name) .. ' has unsaved text; save it first'
end

-- Puts both sides in their windows, or, when Neovim refuses one, leaves them
-- as they were. `alone` names the side to hide, which has no file: its
-- window closes once the other side is in, and opens again for a file with
-- two sides.
local function put(review, old_buf, old_label, new_buf, new_label, alone)
  local was = review.hidden
  if was and was ~= alone then unhide(review, was == 'old' and old_buf or new_buf) end
  local wins = side_wins(review)
  -- What leaves a window takes the options it has there along.
  diff(wins[1], 'diffoff!')
  for _, win in ipairs(wins) do set_bar(win, '') end
  local ok, err, before = true, nil, nil
  if review.hidden ~= 'new' then
    before = vim.api.nvim_win_get_buf(review.new_win)
    ok, err = put_buf(review.new_win, new_buf)
  end
  if ok and review.hidden ~= 'old' then
    ok, err = put_buf(review.old_win, old_buf)
    if not ok and before then put_buf(review.new_win, before) end
  end
  if ok then
    review.old_buf, review.old_label, review.new_buf, review.new_label = old_buf, old_label, new_buf, new_label
    if alone and alone ~= review.hidden then hide(review, alone) end
  elseif was and was ~= review.hidden then
    -- The side opened for this file goes again.
    hide(review, was)
  end
  check_sides(review)
  return ok, err
end

-- Takes diff mode and the bar off the current window, if it is no side of a
-- review but has them: Neovim gives a file the options that it last had in
-- another window. A split beside a side keeps them until another file comes
-- into it, as `event` tells.
local function tidy(event)
  local win, tab = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_tabpage()
  local bar = vim.wo[win].winbar
  if not (vim.startswith(bar, 'old · ') or vim.startswith(bar, 'new · ')) then return end
  for _, review in pairs(reviews) do
    if win == review.old_win or win == review.new_win then return end
  end
  if event == 'WinEnter' and reviews[tab] then return end
  diff(win, 'diffoff')
  set_bar(win, '')
end

-- The threads of `review` placed on `side` of `path`, as marks.draw takes
-- them.
local function items_on(review, side, path)
  local items = {}
  for _, thread in ipairs(review.threads) do
    local place = review.places[thread.id]
    if place and place.side == side and place.path == path then
      table.insert(items, {
        id = thread.id, kind = thread.first.kind, state = thread.state, line = place.line, line_end = place.line_end,
      })
    end
  end
  return items
end

-- Draws the marks of `review` in `buf`, which shows `side` of `path`. In the
-- user's own file (`own`) with unsaved text, a mark stays where edits moved it.
local function draw_buf(review, buf, side, path, own)
  if not (buf and vim.api.nvim_buf_is_valid(buf)) then return end
  local record = review.marks[buf]
  if not record or record.side ~= side or record.path ~= path then
    marks.clear(buf, review.ns)
    record = { side = side, path = path, ids = {} }
    review.marks[buf] = record
  end
  marks.draw(buf, review.ns, items_on(review, side, path), record.ids, own and vim.bo[buf].modified)
end

-- The user's buffer `buf` of the new side of a file, and the path of that
-- file, when `review` has marks in it; nil otherwise.
local function marked_file(review, buf)
  local record = review.marks[buf]
  if record and record.side == 'new' and vim.api.nvim_buf_is_valid(buf)
    and vim.api.nvim_buf_get_name(buf) == review.top .. '/' .. record.path then
    return record.path
  end
end

-- Draws the marks of the file shown, and of the user's files not shown.
local function draw(review)
  from_marks(review)
  local row = review.row
  if row then
    draw_buf(review, review.old_buf, 'old', row.old_path or row.path, false)
    draw_buf(review, review.new_buf, 'new', row.path, review.new_own)
  end
  -- And the user's files with marks that are not shown now: their threads
  -- may have moved too, and a save trusts the marks.
  for buf in pairs(review.marks) do
    local path = marked_file(review, buf)
    if path then draw_buf(review, buf, 'new', path, true) end
  end
  -- A draft's sign narrows its side.
  level_soon(review)
end

-- Adds `comment`, a draft, to `review`, and draws it. Returns true, or nil
-- after saying why not.
local function save_comment(review, comment)
  if review.read_only then
    say(('this review is %s; nothing was written'):format(review.read_only))
    return nil
  end
  local ok = store_write(review, function() return store.add(review.dir, comment) end)
  if ok then reread(review) end
  draw(review)
  render(review)
  return ok
end

-- The review's buffer for the comment window, the thread window or the
-- final comment window (`what`). Returns nil and the reason when it cannot be
-- made.
local function float_buf(review, what)
  local name = ('agent-review://%s/%s'):format(review.id, what)
  local buf = review.bufs[name]
  if buf and vim.api.nvim_buf_is_valid(buf) then return buf end
  local err
  buf, err = scratch(name)
  if not buf then return nil, err end
  review.bufs[name] = buf
  return buf
end

-- Opens the comment window for a comment of `kind` on the line under the
-- cursor, or on the lines selected, in the side of the review it is in.
write_comment = function(kind)
  local review = M.current()
  if not review then return end
  -- Entering a floating window ends visual mode, and only then sets '< and
  -- '>: the lines are read first.
  local first, last = vim.fn.line('v'), vim.fn.line('.')
  if first > last then first, last = last, first end
  if vim.fn.mode():find('^[vV\22]') then
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes('<Esc>', true, false, true), 'nx', false)
  end
  local win = vim.api.nvim_get_current_win()
  local side = win == review.old_win and 'old' or 'new'
  local row = review.row
  if not row then return say('no file is shown') end
  if review.empty[side] then return say('there is nothing to comment on: ' .. review.empty[side]) end
  if review.read_only then return say(('this review is %s; it takes no comments'):format(review.read_only)) end
  local buf, err = float_buf(review, 'comment')
  if not buf then return say(err) end
  local path = side == 'old' and (row.old_path or row.path) or row.path
  comments.input({
    buf = buf, win = win, side = side, first = first, last = last, kind = kind, path = path,
    save = function(_, comment)
      return save_comment(review, vim.tbl_extend('force', comment, { side = side, path = path }))
    end,
  })
end

-- Changes `fields` (kind and text) of the draft `id` of `review`, or removes
-- it when `fields` is nil, and draws again. Returns true, or nil after saying
-- why not.
local function change_draft(review, id, fields)
  if review.read_only then
    say(('this review is %s; nothing was written'):format(review.read_only))
    return nil
  end
  local ok = store_write(review, function()
    if fields then return store.update(review.dir, id, fields) end
    return store.remove(review.dir, id)
  end)
  if ok then reread(review) end
  draw(review)
  render(review)
  return ok
end

-- The threads of `review` whose place takes in line `line` of `side` of `path`.
local function threads_at(review, side, path, line)
  return vim.tbl_filter(function(t)
    local at = review.places[t.id]
    return at and at.side == side and at.path == path and at.line <= line and line <= at.line_end
  end, review.threads)
end

-- The thread of `state`, the thread window, that the comment `id` is in, or
-- the only one; nil after saying why not.
local function thread_of(state, id)
  for _, t in ipairs(state.list) do
    for _, c in ipairs(t.comments) do
      if c.id == id then return t end
    end
  end
  if #state.list == 1 then return state.list[1] end
  say('put the cursor on a comment of the thread first')
end

-- The draft that `e` and `d` work on: the comment `id` the cursor is in, or
-- the thread's only draft. Nil after saying why not.
local function draft_of(state, id, verb)
  local t = thread_of(state, id)
  if not t then return nil end
  for _, c in ipairs(t.comments) do
    if c.id == id then
      if c.state == 'draft' then return c end
      return say(verb == 'edit' and ('%s was sent; write a follow-up with r'):format(c.id)
        or ('%s was sent; it cannot be deleted'):format(c.id))
    end
  end
  local drafts = vim.tbl_filter(function(c) return c.state == 'draft' end, t.comments)
  if #drafts == 1 then return drafts[1] end
  say(#drafts == 0 and 'this thread has no draft' or 'put the cursor on the draft first')
end

-- Opens the thread window under the cursor's line, with the threads there.
show_thread = function()
  local review = M.current()
  if not review then return end
  if not review.row then return say('no file is shown') end
  local win = vim.api.nvim_get_current_win()
  local side = win == review.old_win and 'old' or 'new'
  local row = review.row
  local path = side == 'old' and (row.old_path or row.path) or row.path
  local line = vim.api.nvim_win_get_cursor(win)[1]
  local list = threads_at(review, side, path, line)
  if #list == 0 then return say('no comment on this line') end
  local buf, err = float_buf(review, 'thread')
  if not buf then return say(err) end
  local function refused()
    if review.read_only then
      say(('this review is %s; it takes no comments'):format(review.read_only))
      return true
    end
  end
  -- Opens the comment window on the place of the thread `t`.
  local function input(t, opts)
    local at = review.places[t.id]
    local cbuf, cerr = float_buf(review, 'comment')
    if not cbuf then return say(cerr) end
    vim.api.nvim_set_current_win(win)
    comments.input(vim.tbl_extend('force', {
      buf = cbuf, win = win, side = at.side, path = at.path, first = at.line, last = at.line_end,
    }, opts))
  end
  -- Under the last of their lines.
  local below = line
  for _, t in ipairs(list) do below = math.max(below, review.places[t.id].line_end) end
  -- The title of the threads `shown`: their ids, the side, and their lines,
  -- or the cursor's line when there are more.
  local function title(shown)
    local ids = table.concat(vim.tbl_map(function(t) return t.id end, shown), ', ')
    local at = review.places[shown[1].id]
    local lines = at.line == at.line_end and ('line %d'):format(at.line) or ('lines %d–%d'):format(at.line, at.line_end)
    if #shown > 1 then lines = ('line %d'):format(line) end
    return (' %s · %s side · %s '):format(ids, side, lines)
  end
  thread.open({
    buf = buf, win = win, side = side, path = path, line = below, list = list, read_only = review.read_only ~= nil,
    replies = review.replies or {}, unread = review.unread or {}, title = title,
    actions = {
      reply = function(_, id)
        if refused() then return end
        local t = thread_of(thread.current(), id)
        if not t then return end
        if t.first.state == 'draft' then return say(('%s is a draft; edit it with e'):format(t.first.id)) end
        input(t, {
          kind = t.first.kind, reply_to = t.first.id,
          save = function(_, comment)
            local at_now = review.places[t.id]
            return save_comment(review, vim.tbl_extend('force', comment, {
              side = at_now and at_now.side or side, path = at_now and at_now.path or path, in_reply_to = t.first.id,
            }))
          end,
        })
      end,
      edit = function(_, id)
        if refused() then return end
        local c = draft_of(thread.current(), id, 'edit')
        if not c then return end
        input(thread_of(thread.current(), c.id), {
          kind = c.kind, edit = c.id, text = vim.split(c.body, '\n'),
          save = function(_, comment) return change_draft(review, c.id, { kind = comment.kind, body = comment.body }) end,
        })
      end,
      delete = function(state, id)
        if refused() then return end
        local c = draft_of(state, id, 'delete')
        if not c then return end
        local ask = config.get('ask_on_discard')
        if ask and question.confirm(('Delete %s?'):format(c.id), '&Yes\n&No', 2) ~= 1 then return end
        if not change_draft(review, c.id, nil) then return end
        -- Unasked, its text is kept in the unnamed register.
        if not ask then
          comments.keep(c.body)
          vim.notify(('agent-review: %s was deleted; its text is in the unnamed register'):format(c.id),
            vim.log.levels.INFO)
        end
        thread.fill(state, threads_at(review, side, path, line))
      end,
    },
  })
end

-- Shows no file.
local function show_nothing(review)
  local old_buf, err = text_buf(review, 'old', '', {})
  if not old_buf then return nil, err end
  local new_buf
  new_buf, err = text_buf(review, 'new', '', {})
  if not new_buf then return nil, err end
  local ok
  ok, err = put(review, old_buf, 'old', new_buf, 'new')
  if ok then review.row = nil end
  render(review)
  -- The panel comes back to say that there is no file.
  if ok and review.panel_hidden then lay_out(review) end
  return ok, err
end

-- Puts the cursor of each side of `review` on its first change: on line 1
-- when the change starts there, which ]c from line 1 would skip. No jump is
-- left in the jump lists.
local function to_first_change(review)
  for _, win in ipairs(side_wins(review)) do
    vim.api.nvim_win_call(win, function()
      vim.fn.cursor(1, 1)
      if vim.fn.diff_hlID(1, 1) == 0 and vim.fn.diff_filler(1) == 0 then vim.cmd('keepjumps normal! ]c') end
    end)
  end
end

-- The window options diff mode sets that a FileType autocommand of the user may
-- set too.
local HELD = { 'foldmethod', 'foldlevel', 'foldenable', 'foldcolumn', 'wrap' }

-- The folds of diff mode in `win`, in order: the first and last line of each,
-- and whether it is closed.
local function diff_folds(win)
  return vim.api.nvim_win_call(win, function()
    local folds, inside = {}, false
    for line = 1, vim.fn.line('$') do
      local now = vim.fn.foldlevel(line) > 0
      if now and not inside then table.insert(folds, { first = line, closed = vim.fn.foldclosed(line) ~= -1 }) end
      if now then folds[#folds].last = line end
      inside = now
    end
    return folds
  end)
end

-- Opens the folds of both sides that were open in `was`, the old side's folds
-- before the new side's file was read again. The old side's lines are the same
-- ones still, so a fold there was open when it holds a line of an open one; the
-- new side has the same folds in the same order, unless the user folds one side
-- another way: then they are left closed.
local function reopen_folds(review, was)
  local old, new = diff_folds(review.old_win), diff_folds(review.new_win)
  if #old ~= #new then return end
  for n, fold in ipairs(old) do
    local open = vim.iter(was):any(function(w) return not w.closed and w.first <= fold.last and fold.first <= w.last end)
    for win, now in pairs({ [review.old_win] = fold, [review.new_win] = new[n] }) do
      if open and now.closed then vim.api.nvim_win_call(win, function() vim.cmd(now.first .. 'foldopen') end) end
    end
  end
end

-- Keeps the options of the new side while its file, `buf`, is read again, and
-- the folds that are open; puts back what changed. Neovim runs the FileType
-- autocommands after BufReadPost, so that waits until the reload is over.
local function hold(review, buf)
  local win = review.new_win
  local function shows() return vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win) == buf and vim.wo[win].diff end
  -- Whether the old side is there, in the current tab: in another one, Neovim
  -- reads the file in a window of its own, and the sides' folds stay.
  local function both()
    return vim.api.nvim_get_current_tabpage() == review.tab and vim.api.nvim_win_is_valid(review.old_win)
  end
  -- Held already: a second reload before the first was put right.
  if review.held or not shows() then return end
  review.held = {}
  for _, name in ipairs(HELD) do review.held[name] = vim.wo[win][name] end
  -- Read now: Neovim gives a 'foldlevel' set in one side to the other too, and
  -- 'foldmethod' set to diff closes the folds of both.
  local was = both() and diff_folds(review.old_win)
  vim.schedule(function()
    local held = review.held
    review.held = nil
    if not shows() then return end
    for _, name in ipairs(HELD) do
      if vim.wo[win][name] ~= held[name] then vim.wo[win][0][name] = held[name] end
    end
    if was and both() then reopen_folds(review, was) end
  end)
end

-- Lets go of the file held by hold_reloads.
local function release(review)
  if review.holding then pcall(vim.api.nvim_del_autocmd, review.holding) end
  review.holding = nil
end

-- Keeps the options of the new side over every later reload of its file, when
-- it is the user's own. Only for that buffer, and not while the review opens it:
-- that is no reload.
local function hold_reloads(review)
  release(review)
  if not review.new_own then return end
  review.holding = vim.api.nvim_create_autocmd('BufReadPre', {
    group = review.group, buffer = review.new_buf, callback = function(event) hold(review, event.buf) end,
  })
end

-- The new side of `row`. In a staged review it is the staged copy, which git is
-- asked for only when the index changed since it was last read: one call takes
-- 20 to 40 ms on a Windows drive under WSL.
local function new_side(review, row)
  -- Taken before git reads: a change in between is then read again.
  local at = review.index and watch.signature(review.index)
  local kept = review.news[row.path]
  if kept and vim.deep_equal(kept.at, at) then return kept.side end
  local side, err = sides.new(review.top, review.session, row)
  -- Not a deleted side, which `row` alone says: the list of files is asked for
  -- at the next look, after the index changed.
  if side and side.kind == 'text' and at then review.news[row.path] = { side = side, at = at } end
  return side, err
end

-- Shows `row`. The first time it shows a file, the cursor goes to its first
-- change; after that, it is where Neovim left it. Returns true, or nil and
-- the reason; the file that was open then stays.
function M.show(review, row)
  local shown, note = sides.shown(row)
  if not shown then return nil, ('%s: %s, not shown'):format(sides.printable(row.path), note) end
  -- The old side stays the same for a path, but a path can turn into a rename.
  local key = (row.old_path or '') .. '\0' .. row.path .. '\0' .. row.status
  local old, new, err
  old, err = review.olds[key], nil
  if not old then
    old, err = sides.old(review.top, review.session, row)
    if not old then return nil, err end
    review.olds[key] = old
  end
  new, err = new_side(review, row)
  if not new then return nil, err end

  local old_buf, new_buf
  old_buf, err = text_buf(review, 'old', row.old_path or row.path, old)
  if not old_buf then return nil, err end
  if new.kind == 'file' then
    release(review)
    new_buf = file_buf(new.path)
  else
    new_buf, err = text_buf(review, review.session.mode == 'staged' and 'staged' or 'new', row.path, new)
    if not new_buf then return nil, err end
  end
  -- A side with no file is not shown, unless neither side has one; the bar
  -- of the side shown says why.
  local alone, old_label, new_label = nil, old.label, new.label
  if old.kind == 'empty' and new.kind ~= 'empty' then
    alone, new_label = 'old', new.label .. ' · ' .. old.why
  elseif new.kind == 'empty' and old.kind ~= 'empty' then
    alone, old_label = 'new', old.label .. ' · ' .. new.why
  end
  -- Before it is in its window: the matcher runs as the cursor comes there.
  limit_matcher(review, new_buf)
  local ok
  ok, err = put(review, old_buf, old_label, new_buf, new_label, alone)
  if not ok then
    -- The file shown before stays.
    limit_matcher(review, review.new_buf)
    hold_reloads(review)
    return nil, err
  end
  local first = not review.row
  local moved = first or review.row.path ~= row.path
  review.row = row
  -- The folders that hold it open.
  if moved then
    for key, folder in pairs(review.closed) do
      if folder.section == 'shown' and vim.startswith(row.path, folder.folder) then review.closed[key] = nil end
    end
  end
  if not review.opened[row.path] then
    review.opened[row.path] = true
    to_first_change(review)
  end
  review.new_own = new.kind == 'file'
  hold_reloads(review)
  -- A side with nothing in it takes no comments: what it says instead.
  review.empty = { old = old.kind == 'empty' and old.label or nil, new = new.kind == 'empty' and new.label or nil }
  draw(review)
  render(review)
  if moved then follow(review) end
  -- The panel stayed while there was no file to show.
  if first and config.get('hide_files_panel.enabled') then lay_out(review) end
  return true
end

-- The first row that can be shown; nil when there is none.
local function first_shown(rows) return panel.order(rows)[1] end

-- Asks git again for the changed files and shows the open one as it is now,
-- or the first one when the open one has no changes any more. Returns true,
-- or nil and the reason.
function M.refresh(review)
  local rows, err = git.changed_files(review.top, review.session.mode, review.session.base_commit)
  if not rows then return nil, err end
  review.rows = rows
  -- Read again whatever the index's signature says.
  review.news = {}
  local _, news = look(review)
  -- The panel says it otherwise.
  if news and review.panel_hidden then say('this review is ' .. news) end
  reread(review)
  local row = first_shown(rows)
  for _, now in ipairs(rows) do
    if review.row and now.path == review.row.path and sides.shown(now) then row = now end
  end
  local before = review.row and review.row.path
  local ok
  if row then
    ok, err = M.show(review, row)
  else
    ok, err = show_nothing(review)
  end
  render(review)
  -- Back in its window, the panel may be one to hide.
  if put_panel(review) and config.get('hide_files_panel.enabled') then lay_out(review) end
  -- The panel's window may have held another buffer while the file was shown.
  if review.row and review.row.path ~= before then follow(review) end
  if not ok then return nil, err end
  -- A hidden new side has no file to check.
  if review.hidden ~= 'new' then checktime(vim.api.nvim_win_get_buf(review.new_win)) end
  return true
end

-- Fills the quickfix list with every thread of `review`, in order of file
-- and line, lost ones at their last place on record. A thread on the new side
-- jumps to its lines; one on the old side, or in a staged review, names its
-- path and line instead: the old version, and the index, are files only
-- while the review shows them. Returns true.
function M.comments(review)
  local list = {}
  for _, t in ipairs(review.threads) do
    local at = review.places[t.id]
    table.insert(list, { thread = t, at = at or t.first, lost = not at })
  end
  local function number(id) return tonumber(id:sub(2)) end
  table.sort(list, function(a, b)
    if a.at.path ~= b.at.path then return a.at.path < b.at.path end
    if a.at.line ~= b.at.line then return a.at.line < b.at.line end
    return number(a.thread.id) < number(b.thread.id)
  end)
  local items = {}
  for _, entry in ipairs(list) do
    local t, at = entry.thread, entry.at
    local text = ('%s %s · %s%s: %s'):format(t.id, t.first.kind, t.state, entry.lost and ' · lost' or '',
      vim.split(t.first.body, '\n')[1])
    if at.side == 'new' and review.session.mode ~= 'staged' then
      table.insert(items, {
        filename = review.top .. '/' .. at.path, lnum = at.line, end_lnum = at.line_end, text = sides.printable(text),
      })
    else
      local where = at.side == 'old' and 'old side' or 'staged'
      table.insert(items, { text = sides.printable(('%s:%d · %s · %s'):format(at.path, at.line, where, text)) })
    end
  end
  vim.fn.setqflist({}, ' ', { title = 'agent-review: comments', items = items })
  vim.notify(('agent-review: %d %s in the quickfix list'):format(#items, #items == 1 and 'comment' or 'comments'),
    vim.log.levels.INFO)
  return true
end

-- The drafts of `review` by thread, with the place of their thread: each
-- thread that holds a draft, as { thread, place, ids }.
local function drafts_of(review)
  local out = {}
  for _, thread in ipairs(review.threads) do
    local ids = {}
    for _, c in ipairs(thread.comments) do
      if c.state == 'draft' then table.insert(ids, c.id) end
    end
    if ids[1] then table.insert(out, { thread = thread, place = review.places[thread.id], ids = ids }) end
  end
  return out
end

-- The user's buffers with unsaved text that hold drafts of `review`, each
-- once, as { buf, path }. Only the new side of a working tree or branch review
-- is the user's file; the other sides are the plugin's own buffers.
local function unsaved_with_drafts(review)
  if review.session.mode == 'staged' then return {} end
  local out, seen = {}, {}
  for _, entry in ipairs(drafts_of(review)) do
    local at = entry.place
    if at and at.side == 'new' and not seen[at.path] then
      seen[at.path] = true
      local buf = loaded_buf(review.top .. '/' .. at.path)
      if buf and vim.bo[buf].modified then table.insert(out, { buf = buf, path = at.path }) end
    end
  end
  table.sort(out, function(a, b) return a.path < b.path end)
  return out
end

-- Neovim's own message in the error `err` of a command, without where it
-- came from.
local function vim_message(err)
  err = tostring(err)
  return err:match('Vim%(%a+%):([^\n]*)') or err:match('^[^\n]*')
end

-- Offers to save the files with unsaved text that hold drafts of `review`,
-- unless `ask_on_send` is off, and saves them. Returns true when there were
-- none, or all of them were saved; nil after saying why not, or when the
-- reviewer cancelled.
local function save_first(review)
  local list = unsaved_with_drafts(review)
  if #list == 0 then return true end
  local names = table.concat(vim.tbl_map(function(entry) return entry.path end, list), ', ')
  local asked = #list == 1 and ('%s holds drafts and has unsaved changes.'):format(names)
    or ('%d files with drafts have unsaved changes: %s'):format(#list, names)
  if config.get('ask_on_send') and question.confirm(sides.printable(asked), '&Save and send\n&Cancel', 1) ~= 1 then
    return nil
  end
  for _, entry in ipairs(list) do
    local ok, err = pcall(vim.api.nvim_buf_call, entry.buf, function() vim.cmd('write') end)
    if not ok then
      say(sides.printable(vim_message(err)))
      return nil
    end
    -- Neovim asks first when the file changed on disk, and a no is no error.
    if vim.bo[entry.buf].modified then
      say(sides.printable(entry.path) .. ' was not saved; nothing was sent')
      return nil
    end
  end
  return true
end

-- Whether the comment window is open with text not yet saved.
local function writing()
  local open = comments.current()
  return open ~= nil and not open.done
end

-- Sends the drafts of `review` as one batch, after offering to save the files
-- that hold them. Returns what send.send returns, or nil after saying why
-- not, or when the reviewer cancelled.
function M.send(review)
  local folder = folder_gone(review)
  if folder then return say(folder) end
  if review.read_only then return say(('this review is %s; nothing was sent'):format(review.read_only)) end
  if writing() then return say('save or close the comment window first') end
  if not save_first(review) then return nil end
  -- Without the file, Send would find no drafts and say that there are none.
  if not bring_back(review) then
    local _, why = may_write(review)
    return say((why or 'comments.json was missing') .. '; nothing was sent')
  end
  -- By each draft's own text: a follow-up is sent with that, also while its
  -- thread is followed.
  local lost, read = {}, reader(review)
  for _, thread in ipairs(review.threads) do
    for _, c in ipairs(thread.comments) do
      if c.state == 'draft' and not anchor.place(c, thread.reply, read) then table.insert(lost, c.id) end
    end
  end
  local result, err, repaired = send.send(review.dir, review.session, function()
    local ok, why = may_write(review)
    if ok then return true end
    return nil, why .. '; nothing more was sent'
  end)
  -- Marks may have been written, whatever came after them.
  if not review.read_only then reread(review) else load_threads(review) end
  draw(review)
  render(review)
  -- A repair before a failure stays done.
  if not result then
    if repaired then tell_repair(repaired) end
    return say(err)
  end
  if result.repaired then tell_repair(result.repaired) end
  if result.n then
    local line = ('batch %d sent: %s'):format(result.n, table.concat(result.ids, ' '))
    local sent_lost = vim.tbl_filter(function(id) return vim.list_contains(result.ids, id) end, lost)
    if #sent_lost == 1 then
      line = line .. (' (%s lost its lines; it is sent with the lines it was written on)'):format(sent_lost[1])
    elseif #sent_lost > 1 then
      line = line .. (' (%s lost their lines; they are sent with the lines they were written on)')
        :format(table.concat(sent_lost, ' '))
    end
    tell(line)
  end
  return result
end

-- Before `review` is finished: repairs a Send cut short, with `check` before
-- each write, and asks what to do with the drafts left: sent, after the
-- questions of Send, or dropped. Returns true and 'drop' when they are to be
-- dropped, true alone when there are none left; nil after saying why not, or
-- when the reviewer cancelled. With `now`, a Finish at once, it asks nothing:
-- drafts left are refused, so that a final comment such as commit never
-- follows comments the reviewer has not sent.
local function prepare(review, check, now)
  -- First, so the drafts asked about are those a repair leaves.
  local repaired, err = send.repair(review.dir, check)
  if repaired and next(repaired) then
    load_threads(review)
    draw(review)
    render(review)
  end
  tell_repair(repaired, err)
  if not repaired then return nil end
  local data
  data, err = store.load(review.dir)
  if not data then return say(err) end
  local ids = {}
  for _, c in ipairs(data.comments) do
    if c.state == 'draft' then table.insert(ids, c.id) end
  end
  local what
  if #ids > 0 and now then
    return say(('%d %s not sent: %s; not finished'):format(#ids, #ids == 1 and 'draft is' or 'drafts are',
      table.concat(ids, ' ')))
  end
  if #ids > 0 then
    local choice = question.confirm(('%d %s not sent: %s.'):format(#ids, #ids == 1 and 'draft is' or 'drafts are',
      table.concat(ids, ' ')), '&Send them\n&Drop them\n&Cancel', 3)
    if choice == 1 then
      if not M.send(review) then return nil end
    elseif choice == 2 then
      what = 'drop'
    else
      return nil
    end
  end
  return true, what
end

-- Says why Finish did not finish `review`: `why`, or that the review is
-- read-only and why, as an error. A review found finished already is told as
-- news, since nothing was lost; with the final comment `text` that did not
-- go, as a warning that says so.
local function not_finished(review, why, text)
  if review.read_only ~= 'finished' then
    return say(why or ('this review is %s; it was not finished'):format(review.read_only))
  end
  if text then
    return vim.notify('agent-review: your final comment was not sent; this review is already finished',
      vim.log.levels.WARN)
  end
  tell('this review is already finished')
end

-- How many comments of `review` have no reply, read afresh and without a
-- word about what cannot be read.
local function unanswered(review)
  local n = 0
  for _, c in ipairs((store.load(review.dir) or { comments = {} }).comments) do
    if c.state == 'sent' then
      local answer, unreadable = reply.load(review.dir, c.id)
      if not answer and not unreadable then n = n + 1 end
    end
  end
  return n
end

-- What to say of `n` comments of `review` without a reply as its tab closes:
-- a later reply has no window to show in, and the command opens the review
-- again. Nil outside its repository, where the command would not.
local function unanswered_text(review, n)
  if git.toplevel(vim.fn.getcwd()) ~= review.top then return nil end
  return ('%d unanswered; :AgentReview open %s'):format(n, review.id)
end

-- Says, once the tab of a finished `review` is closed, how many comments have no
-- reply, and how to see a later one when that fits on one line.
local function tell_unanswered(review)
  if review.read_only ~= 'finished' or review.finish_closes then return end
  local n = unanswered(review)
  if n == 0 then return end
  local text = unanswered_text(review, n)
  if not text or #'agent-review: ' + #text > vim.v.echospace then
    text = ('%d %s no reply yet'):format(n, n == 1 and 'comment has' or 'comments have')
  end
  tell(text)
end

-- Finishes `review`, its drafts dropped when `what` is 'drop', with `check`
-- before each write, and the final comment `text` when there is one; turns
-- it read-only and says how many comments still wait for a reply. Returns
-- true, or nil after saying why not.
local function complete(review, what, check, text)
  -- Why it was read-only may be out of date: another Neovim may have finished
  -- it since, or it may be writable again. As the 30-second look does, what
  -- changed is shown, and what was placed meanwhile is written.
  if review.read_only and look(review) then
    if not review.read_only then
      reread(review)
      draw(review)
    end
    render(review)
  end
  if review.read_only then return not_finished(review, nil, text) end
  bring_back(review)
  local result, err, repaired = send.finish(review.dir, review.session, what, check, text)
  -- Finished, the review is read-only now.
  if result then look(review) end
  load_threads(review)
  draw(review)
  render(review)
  if not result then
    if repaired then tell_repair(repaired) end
    return not_finished(review, err, text)
  end
  if result.repaired then tell_repair(result.repaired) end
  local left = unanswered(review)
  local line = 'the review is finished'
  if left > 0 then
    -- As long as the other, but for an id with a number at its end, so it
    -- brings up no new hit-enter prompt.
    local text = review.finish_closes and unanswered_text(review, left)
    line = text and 'finished; ' .. text
      or line .. ('; %d %s for a reply'):format(left, left == 1 and 'comment still waits' or 'comments still wait')
  end
  if text then line = line .. '; your final comment was sent' end
  -- A quit that Finish stopped.
  if review.then_say then line = line .. review.then_say end
  tell(line)
  return true
end

-- Finishes `review`, and turns it read-only, once the reviewer saves the
-- window it opens, with what is written there as the final comment for the
-- agent, if anything; with the setting final_comment off, no window opens,
-- and it finishes at once with no final comment. Drafts left are sent first,
-- after the questions of Send, or dropped with the finish, as the reviewer
-- chooses. Returns nil: with the window, nothing is finished yet when it
-- returns. `done(finished, kept)`, when given, is called once: when it stops
-- before the window opens, when the window closes, or, with no window, once
-- it has finished or failed, with whether the review was finished, and
-- whether the text typed there went to the unnamed register. With `quiet`,
-- leaving the window says nothing: `done` says it. With `now`, it finishes at
-- once, with `now.text` as the final comment, if any: no question, no window,
-- whatever final_comment says, and nothing finished while drafts are left.
function M.finish(review, done, quiet, now)
  local told = false
  local function stop(finished, kept)
    if done and not told then
      told = true
      done(finished, kept)
    end
  end
  if review.read_only then
    stop(false)
    return not_finished(review)
  end
  if writing() then
    stop(false)
    return say('save or close the comment window first')
  end
  local function check()
    local ok, why = may_write(review)
    if ok then return true end
    return nil, why .. '; it was not finished'
  end
  bring_back(review)
  -- A repair with nothing to do checks nothing: a review taken over is
  -- refused here, before the reviewer writes in the window.
  local ok, why = check()
  if not ok then
    stop(false)
    return not_finished(review, why)
  end
  -- An error in it, as from a question, is raised again once done() is
  -- told; Ctrl-C at its questions answers Cancel.
  local called, ready, what = pcall(prepare, review, check, now)
  if not called then
    stop(false)
    error(ready, 0)
  end
  if not ready then return stop(false) end
  if now or not config.get('final_comment') then
    -- As the window's save does with what is written. An error in it is
    -- raised again once done() is told, so that finish_after() still forgets
    -- a review whose tab is closed, and gives its lock up.
    local done_ok, finished = pcall(complete, review, what, check, now and now.text)
    stop(done_ok and finished == true, false)
    if not done_ok then error(finished, 0) end
    return nil
  end
  local buf, err = float_buf(review, 'final')
  if not buf then
    stop(false)
    return say(err)
  end
  review.final = comments.final({
    buf = buf, quiet = quiet,
    save = function(text) return complete(review, what, check, text) end,
    closed = function(finished, kept)
      review.final = nil
      stop(finished, kept)
    end,
  })
  return nil
end

-- Gives up the lock of `review`. The lock file stays, for `status`.
local function release(review)
  if not bring_back(review) then
    local folder, drafts = folder_gone(review)
    if folder and drafts > 0 then say(folder) end
  end
  if review.token then files.release_lock(lock_path(review), review.token) end
  review.token = nil
end

-- Removes what belonged to `review`, whose tab is closed.
local function forget(review)
  reviews[review.tab] = nil
  if finishing[review.dir] == review then finishing[review.dir] = nil end
  release(review)
  free_matcher(review)
  review.timer:close()
  if review.poll then review.poll.stop() end
  vim.api.nvim_del_augroup_by_id(review.group)
  sync_keys()
  for buf in pairs(review.marks) do marks.clear(buf, review.ns) end
  for buf in pairs(review.level_bufs) do
    if vim.api.nvim_buf_is_valid(buf) then vim.api.nvim_buf_clear_namespace(buf, review.level_ns, 0, -1) end
  end
  for _, buf in pairs(review.bufs) do pcall(vim.api.nvim_buf_delete, buf, { force = true }) end
  pcall(vim.api.nvim_buf_delete, review.panel_buf, { force = true })
  if not next(reviews) then
    vim.go.scrollopt = scrollopt
  else
    -- Neovim took the sideways scrolling from the other reviews.
    vim.opt_global.scrollopt:append('hor')
  end
end

-- Closes the tab of `review`, if it is still there. The user's buffers stay,
-- with unsaved text. Returns the empty tab it made when that tab was the only
-- one.
local function close_tab(review)
  if not vim.api.nvim_tabpage_is_valid(review.tab) then return nil end
  local made
  if #vim.api.nvim_list_tabpages() == 1 then
    vim.cmd('tabnew')
    made = vim.api.nvim_get_current_tabpage()
    -- For a close that goes on later, as one that stopped a quit.
    review.stand_in = made
  end
  -- With '!': 'nohidden' would refuse it while there is unsaved text. The
  -- text stays, in its buffer.
  vim.cmd(('%dtabclose!'):format(vim.api.nvim_tabpage_get_number(review.tab)))
  return made
end

-- Closes the tab of `review` and forgets it. Returns what close_tab returns.
local function shut(review)
  local made = close_tab(review)
  -- After the close: the command is for the folder of the tab shown then.
  tell_unanswered(review)
  forget(review)
  return made
end

-- Opens `review` again after a window of its tab closed: what is left of the
-- tab closes, and the review opens in a new tab at the place the old one had
-- in the tab line, at the file that was shown. Its lock is given up and taken
-- again; nothing runs in between.
local function reopen(review)
  local place, path = review.place, review.row and review.row.path
  local made = shut(review) or review.stand_in
  local ok, err = M.open(review.top, review.dir, nil, true, nil, { place = place, path = path, panel_off = review.panel_off })
  -- The tab that stood in for the review's, when it was the only one.
  if made and vim.api.nvim_tabpage_is_valid(made) and #vim.api.nvim_list_tabpages() > 1 then
    vim.cmd(('%dtabclose!'):format(vim.api.nvim_tabpage_get_number(made)))
  end
  if not ok then say(err) end
end

-- Finishes `review` after a window of its tab closed: the tab closes, and the
-- review stays loaded in `finishing`, with its lock, its 30-second timer and
-- its autocommands, until its final comment window closes. Its reply watch
-- stops: there is no window to draw a reply in.
local function finish_after(review)
  close_tab(review)
  if review.poll then review.poll.stop() end
  review.poll = nil
  reviews[review.tab] = nil
  finishing[review.dir] = review
  sync_keys()
  review.finish_closes = true
  M.finish(review, function(finished, kept)
    local register = kept and '; the final comment is in the unnamed register' or ''
    if not finished then
      -- Set when a refused finish has said why already.
      local before = review.read_only
      -- Another Neovim, or the agent, may have ended it meanwhile.
      look(review)
      local now = review.read_only
      -- Ended for the agent. A review taken over is still open: a look cannot
      -- tell whether that Neovim has let go since.
      local ended = now == 'finished' or now == 'replaced by a newer review'
      if ended and now ~= before then
        vim.notify(('agent-review: review %s is %s%s'):format(review.id, now, register),
          (now == 'finished' and not kept) and vim.log.levels.INFO or vim.log.levels.WARN)
      elseif before and now then
        if kept then vim.notify('agent-review: the final comment is in the unnamed register', vim.log.levels.WARN) end
      else
        vim.notify(('agent-review: review %s was left open; the agent keeps waiting%s'):format(review.id, register),
          vim.log.levels.WARN)
      end
    end
    forget(review)
  end, true)
end

-- The close question.
local UNFINISHED = 'Review %s is not finished: the agent keeps waiting for it.'

-- Asks whether to finish `review`: 1 Finish, 2 Leave open, 3 or 0 Cancel.
-- With `ask_on_close` off, nothing is asked, and the answer is Leave open.
local function ask(review)
  if not config.get('ask_on_close') then return 2 end
  -- On Neovim 0.11 and later, scheduled work runs while the question waits.
  review.asking = true
  local asked, choice = pcall(question.confirm, UNFINISHED:format(review.id), '&Finish\n&Leave open\n&Cancel', 3)
  review.asking = false
  -- Any error cancels, as Esc and Ctrl-C do: `asking` is always set back.
  return asked and choice or 0
end

-- Closes the tab of `review`. A review that can be written asks first:
-- Finish runs Finish and closes the tab once the review is finished, Leave
-- open closes it, Cancel (also Enter and Esc) keeps it. `after` is set when
-- a window of the tab is already gone: then Cancel opens the review again,
-- and Finish closes the tab and finishes the review without it.
function M.close(review, after)
  if reviews[review.tab] ~= review or review.asking then return end
  -- Being finished in its own window, the review is left as that window
  -- leaves it.
  if review.final and not review.final.done then return shut(review) end
  -- Answered already, by a quit that closed its tab to stop.
  local choice = review.answer
  review.answer = nil
  if not choice then
    look(review)
    if review.read_only then return shut(review) end
    if not config.get('ask_on_close') then
      vim.notify(('agent-review: review %s was left open; the agent keeps waiting'):format(review.id),
        vim.log.levels.INFO)
      return shut(review)
    end
    -- Before the question: after it, its message would ask for Enter.
    bring_back(review)
    choice = ask(review)
    if reviews[review.tab] ~= review then return end
  end
  if choice == 2 then return shut(review) end
  if after then return (choice == 1 and finish_after or reopen)(review) end
  if choice ~= 1 then return end
  review.finish_closes = true
  M.finish(review, function(finished)
    review.finish_closes = finished or nil
    if finished and reviews[review.tab] == review then shut(review) end
  end)
end

-- Looks at the lock and the session of every review, says what changed, and
-- renews the time of the locks that are still held. A timer does it every 30
-- seconds: a lock is renewed when it is a minute old, so `status` never sees
-- one much older while its Neovim runs.
function M.check()
  for _, review in pairs(reviews) do
    -- Asked whether to finish it, it is looked at once answered.
    if not review.asking then
      local changed, news = look(review)
      if news then say('this review is ' .. news) end
      -- It can write again: what it placed while it could not is written now.
      if changed and not review.read_only then
        reread(review)
        draw(review)
      end
      if changed then render(review) end
    end
    -- Also while asked: a question left up keeps the lock.
    if review.token then files.renew_lock(lock_path(review)) end
  end
  -- Being finished with no tab: only its lock, while it is its own.
  for _, review in pairs(finishing) do
    if M.owns(review) then files.renew_lock(lock_path(review)) end
  end
end

-- Leaving Neovim gives up every lock.
vim.api.nvim_create_autocmd('VimLeavePre', {
  group = vim.api.nvim_create_augroup('agent_review_leave', {}),
  callback = function()
    -- First: the save needs the lock.
    comments.leave()
    for _, review in pairs(reviews) do release(review) end
    for _, review in pairs(finishing) do release(review) end
  end,
})

-- The review whose tab holds the window `win`, or nil.
local function review_of(win)
  for _, review in pairs(reviews) do
    if win == review.panel_win or win == review.old_win or win == review.new_win then return review end
  end
end

-- Stops the quit typed in the window `win`: Neovim refuses a quit whose
-- window its autocommands closed. A plain window is split first, so a copy
-- of it stays; a floating window is closed. A window of a review closes the
-- review's tab instead, and the review goes on as after a window close, with
-- `answer` as its answer, or Leave open when it was not asked.
local function stop_quit(win, answer)
  local review = review_of(win)
  if review then
    review.answer = answer or 2
    return close_tab(review)
  end
  if vim.api.nvim_win_get_config(win).relative == '' then pcall(vim.cmd, 'split') end
  pcall(vim.api.nvim_win_close, win, true)
end

-- Before Neovim quits (:qa, :qa!, :wqa, :xa): asks about each review this
-- Neovim can write, the current tab's first, and stops the quit on Cancel or
-- Finish. Leave open goes on to the next; after the last, Neovim quits.
local function quitting()
  local win = vim.api.nvim_get_current_win()
  local open = comments.current()
  if open and open.final and not open.done then
    if open.win == win then comments.reshow(open) else stop_quit(win) end
    return vim.notify('agent-review: finish or leave the final comment window first; Neovim did not quit',
      vim.log.levels.WARN)
  end
  local current = reviews[vim.api.nvim_get_current_tabpage()]
  local list = {}
  for tab, review in pairs(reviews) do
    if vim.api.nvim_tabpage_is_valid(tab) and review ~= current then table.insert(list, review) end
  end
  table.sort(list, function(a, b)
    return vim.api.nvim_tabpage_get_number(a.tab) < vim.api.nvim_tabpage_get_number(b.tab)
  end)
  if current then table.insert(list, 1, current) end
  local mine = review_of(win)
  for _, review in ipairs(list) do
    if reviews[review.tab] == review and not review.asking then
      look(review)
      local choice = not review.read_only and ask(review) or 2
      if reviews[review.tab] == review and choice ~= 2 then
        -- The review of the window the quit was typed in goes on as after
        -- a window close; its own answer, when it was the one asked.
        stop_quit(win, review == mine and choice or nil)
        if choice == 1 then
          review.then_say = '; quit again'
          if review ~= mine then
            vim.schedule(function()
              if reviews[review.tab] ~= review then return end
              vim.api.nvim_set_current_tabpage(review.tab)
              review.finish_closes = true
              M.finish(review, function(finished)
                review.then_say = nil
                review.finish_closes = finished or nil
                if finished and reviews[review.tab] == review then shut(review) end
              end)
            end)
          end
        else
          vim.notify('agent-review: Neovim did not quit', vim.log.levels.WARN)
        end
        return
      end
    end
  end
end

-- Nested: closing a window there fires what closing it fires anywhere, as
-- the review's WinClosed and the comment window's WinLeave.
vim.api.nvim_create_autocmd('ExitPre', { group = 'agent_review_leave', nested = true, callback = quitting })

-- Draws the marks of `buf`, the user's own file at `path`, whether it is shown
-- or not, and the panel's counts.
local function redraw_file(review, buf, path)
  draw_buf(review, buf, 'new', path, true)
  review.counts = threads.counts(review.threads, review.places)
  render(review)
end

-- Writes where the threads with marks in `buf` are now, after the file was
-- saved as `written`. A mark that looks whole gives the lines; one that does
-- not, after an undo or a line typed again, is placed by its text instead,
-- and is lost when that finds nothing. Where a thread was followed to is kept,
-- not written. Only the file of the buffer, saved
-- whole, counts: `:w other.txt` leaves unsaved text, and `:saveas` makes the
-- buffer another file.
local function saved(review, buf, written)
  local path = marked_file(review, buf)
  if not path or vim.bo[buf].modified then return end
  if vim.fn.fnamemodify(written, ':p') ~= vim.api.nvim_buf_get_name(buf) then return end
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  review.texts[path] = lines
  local by_id = {}
  for _, thread in ipairs(review.threads) do by_id[thread.id] = thread end
  local moves = {}
  for id, mark in pairs(review.marks[buf].ids) do
    local thread = by_id[id]
    if thread then
      local first, last = marks.lines(buf, review.ns, mark)
      local followed = review.places[id] and review.places[id].followed
      local fields
      if first and followed then
        fields = { side = 'new', path = path, line = first, line_end = last }
      elseif first then
        fields = anchor.capture(lines, first, last)
        fields.path, fields.side = path, 'new'
      else
        fields = anchor.place(thread.first, nil, function(at) return at == path and lines or nil end)
        if fields and next(fields) == nil then
          fields = { path = thread.first.path, side = thread.first.side, line = thread.first.line, line_end = thread.first.line_end }
        end
      end
      if fields then
        review.places[id] = {
          side = fields.side, path = fields.path, line = fields.line, line_end = fields.line_end,
          followed = first and followed or nil,
        }
        if fields.anchor then
          for _, c in ipairs(thread.comments) do moves[c.id] = fields end
        end
      else
        review.places[id] = false
      end
    end
  end
  if next(moves) and not review.read_only then
    store_write(review, function() return store.move(review.dir, moves) end)
  end
  redraw_file(review, buf, path)
end

-- Places again the threads of `buf`, a file of the review that was read
-- again from disk: a reload leaves marks on the line numbers they had, and a
-- save after it would trust them.
local function reloaded(review, buf)
  local path = marked_file(review, buf)
  if not path then return end
  local list = vim.tbl_filter(function(thread)
    local place = review.places[thread.id]
    return (place and place.side == 'new' and place.path == path)
      or (thread.first.side == 'new' and thread.first.path == path)
  end, review.threads)
  local read = reader(review)
  local places, moves = threads.place(list, read)
  follow_lost(review, list, places, read)
  for id, place in pairs(places) do review.places[id] = place end
  if next(moves) and not review.read_only then
    store_write(review, function() return store.move(review.dir, moves) end)
  end
  redraw_file(review, buf, path)
end

-- Asks git again for the changed files of `review`, as after a reply or a
-- change of the index. The file shown stays shown: with the same status, as
-- it is, its staged copy read again in a staged review; with another one,
-- shown afresh; gone from the list, or no longer one that can be shown, as
-- it was. Unlike a refresh, it never shows another file.
local function update_rows(review)
  local rows, err = git.changed_files(review.top, review.session.mode, review.session.base_commit)
  if not rows then
    vim.notify('agent-review: ' .. sides.printable(err), vim.log.levels.WARN)
    return
  end
  review.rows = rows
  local shown = review.row
  local now
  for _, row in ipairs(rows) do
    if shown and row.path == shown.path then now = row end
  end
  if now and sides.shown(now) then
    if now.status ~= shown.status or now.old_path ~= shown.old_path then
      local ok, why = M.show(review, now)
      if not ok then vim.notify('agent-review: ' .. sides.printable(why), vim.log.levels.WARN) end
    else
      review.row = now
      if review.session.mode == 'staged' and vim.api.nvim_buf_is_valid(review.new_buf) then
        local new = sides.new(review.top, review.session, now)
        if new and new.kind == 'text'
          and not vim.deep_equal(new.lines, vim.api.nvim_buf_get_lines(review.new_buf, 0, -1, false)) then
          text_buf(review, 'staged', now.path, new)
          diff(review.new_win, 'diffupdate')
        end
      end
    end
  end
  render(review)
end

-- Fills an open thread window of `review` again: the same threads, by id,
-- that are still placed on the side and file it was opened on, with the
-- replies as read now. By id, so that a thread a reload moved off the line
-- it was opened under stays in it; it closes when none is left.
local function refill_thread(review)
  local state = thread.current()
  if not (state and vim.api.nvim_win_is_valid(state.win)) then return end
  local opts = state.opts
  if opts.win ~= review.old_win and opts.win ~= review.new_win then return end
  local ids = {}
  for _, t in ipairs(state.list) do ids[t.id] = true end
  local list = vim.tbl_filter(function(t)
    local at = review.places[t.id]
    return ids[t.id] and at and at.side == opts.side and at.path == opts.path
  end, review.threads)
  opts.replies, opts.unread = review.replies or {}, review.unread or {}
  thread.fill(state, list)
end

-- What a look does when the folder of replies changed: reads the comments
-- and replies again, and draws them when a reply is new or changed since the
-- last look read them. The file list is asked for again, unless the look
-- did that for the index already (`rows_done`).
local function replies_changed(review, rows_done)
  load_threads(review)
  local read, new = review.replies or {}, false
  for id, answer in pairs(read) do
    if not vim.deep_equal(answer, review.seen[id]) then new = true end
  end
  if not new then return end
  -- The files the new replies name, and the files of their --at. A reply
  -- can be written by hand: only text, and only inside the repository.
  local unsaved, left, done = {}, {}, {}
  for id, answer in pairs(read) do
    if not vim.deep_equal(answer, review.seen[id]) then
      local paths = type(answer.files) == 'table' and vim.deepcopy(answer.files) or {}
      if type(answer.location) == 'table' then table.insert(paths, answer.location.path) end
      for _, path in ipairs(paths) do
        local rel = type(path) == 'string' and reply.from_top(review.top, path, '') or nil
        local buf = rel and not done[rel] and loaded_buf(review.top .. '/' .. rel)
        if rel then done[rel] = true end
        if buf and vim.bo[buf].modified then
          table.insert(unsaved, rel)
        elseif buf and reload(buf) == 'noautoread' then
          table.insert(left, rel)
        end
      end
    end
  end
  local told = {}
  if #unsaved > 0 then
    table.insert(told, ('the agent changed %s, which %s unsaved text here; %s not reloaded'):format(
      table.concat(unsaved, ', '), #unsaved == 1 and 'has' or 'have', #unsaved == 1 and 'it was' or 'they were'))
  end
  if #left > 0 then
    table.insert(told, ('%s changed on disk; not reloaded (noautoread)'):format(table.concat(left, ', ')))
  end
  -- One line: two would bring up a hit-enter prompt, which takes a key.
  if #told > 0 then vim.notify('agent-review: ' .. sides.printable(table.concat(told, '; ')), vim.log.levels.WARN) end
  -- Before placing: its writes read the replies again.
  review.seen = read
  if not rows_done then update_rows(review) end
  place(review, true)
  draw(review)
  render(review)
  refill_thread(review)
end

-- What a look does when the index of a staged review changed: the file list
-- and the staged copy of the file shown, and the threads placed on them.
local function index_changed(review)
  update_rows(review)
  place(review, true)
  draw(review)
  render(review)
  refill_thread(review)
end

-- Mends `buf` when it holds a file of the repository of `review`, and places its
-- comments: an autocommand that fails can keep the review's own from running.
-- From then on it is mended at once, not at the next look, when the error comes
-- after BufReadPre: Neovim lets :w write the old text then. Only a loaded file
-- gets that autocommand: with any on BufReadPre, a file with a swap file that Lua
-- code loads opens empty.
local function mend_file(review, buf)
  if not vim.api.nvim_buf_is_loaded(buf) or vim.bo[buf].buftype ~= '' then return end
  if not vim.startswith(vim.api.nvim_buf_get_name(buf), review.top .. '/') then return end
  review.reloads[buf] = review.reloads[buf] or vim.api.nvim_create_autocmd('BufReadPre', {
    group = review.group, buffer = buf, callback = function() vim.schedule(function() mend_file(review, buf) end) end,
  })
  if not (autoreads(buf) and mend(buf)) then return end
  for _, each in pairs(reviews) do reloaded(each, buf) end
end

local function mend_files(review)
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do mend_file(review, buf) end
end

-- One look of the timer at `review`: whether the folder of replies, or the
-- index of a staged review, changed since the last, and if so the work on
-- it. Not while the review's tab is closed, the cursor is in the
-- command-line window (`M.in_cmdwin`), or another look is at work; the next
-- look tries again.
local function poll(review)
  -- While it is asked whether to finish it, a side may be gone.
  if reviews[review.tab] ~= review or review.looking or review.asking or M.in_cmdwin() then return end
  mend_files(review)
  review.looks = review.looks + 1
  local replies = review.dir .. '/replies'
  local now, writing = watch.signature(replies), review.writing
  local index = review.index and watch.signature(review.index)
  local replies_new = not vim.deep_equal(now, review.replies_at)
  -- The clock that sets the folder's time can stand still for milliseconds, so
  -- the rename that ends a write may leave the signature as it is: a write the
  -- last look met is told by its temporary file, which is then gone.
  if replies_new or writing ~= '' then writing = watch.unfinished(replies) end
  replies_new = replies_new or writing ~= review.writing
  local index_new = review.index ~= nil and not vim.deep_equal(index, review.index_at)
  if not (replies_new or index_new) then return end
  review.replies_at, review.writing, review.index_at = now, writing, index
  review.looking = true
  local ok, err = pcall(function()
    if index_new then index_changed(review) end
    if replies_new then replies_changed(review, index_new) end
  end)
  review.looking = false
  if not ok then vim.notify('agent-review: ' .. sides.printable(tostring(err)), vim.log.levels.WARN) end
end

-- Watches the windows of `review`.
local function watch_windows(review)
  vim.api.nvim_create_autocmd('WinClosed', { group = review.group, callback = function(event)
    local win = tonumber(event.match)
    if win ~= review.panel_win and win ~= review.old_win and win ~= review.new_win then return end
    -- A window the review closes itself: a side, or the panel.
    if win == review.hiding then return end
    if win ~= review.panel_win then
      -- Neovim turns diff mode off in the other side before that one closes,
      -- so 'nowrap' goes back in both now.
      if vim.api.nvim_tabpage_is_valid(review.tab) then unwrap(vim.api.nvim_tabpage_list_wins(review.tab)) end
      -- A file that was never shown elsewhere would take its bar along.
      set_bar(win, '')
    end
    -- Its place in the tab line, to open it again there: after :tabclose,
    -- the tab is gone by the time M.close runs.
    if vim.api.nvim_tabpage_is_valid(review.tab) then review.place = vim.api.nvim_tabpage_get_number(review.tab) end
    review.closing = true
    -- Closing the tab within the command that closed the window makes that
    -- command fail.
    vim.schedule(function() M.close(review, true) end)
  end })
  -- A :diffoff typed in a window of the review: Neovim turns 'diff' off
  -- before it turns 'wrap' back on, so diff mode's 'nowrap', put back now,
  -- lets it. The review's own run inside its autocommands, which fire no
  -- OptionSet: diff() puts 'nowrap' back for those.
  vim.api.nvim_create_autocmd('OptionSet', { group = review.group, pattern = 'diff', callback = function()
    local was = vim.v.option_old == true or vim.v.option_old == 1
    local off = vim.v.option_new == false or vim.v.option_new == 0
    if was and off and vim.api.nvim_get_current_tabpage() == review.tab and not follows_wrap() then
      vim.wo[0][0].wrap = false
    end
  end })
  -- What changes how many rows a line of a side takes: its text, the
  -- width of the side, and the options that draw it.
  vim.api.nvim_create_autocmd('DiffUpdated', { group = review.group, callback = function()
    if vim.api.nvim_get_current_tabpage() == review.tab then level_soon(review) end
  end })
  vim.api.nvim_create_autocmd('WinResized', { group = review.group, callback = function()
    -- Its pattern names only the first window that changed.
    for _, win in ipairs(vim.v.event.windows or {}) do
      if win == review.old_win or win == review.new_win then return level_soon(review) end
    end
  end })
  vim.api.nvim_create_autocmd('OptionSet', { group = review.group, pattern = {
    'wrap', 'linebreak', 'number', 'relativenumber', 'numberwidth', 'signcolumn', 'foldcolumn', 'statuscolumn',
    'breakindent', 'showbreak',
  }, callback = function()
    local win = vim.api.nvim_get_current_win()
    if win == review.old_win or win == review.new_win or vim.v.option_type == 'global' then level_soon(review) end
  end })
  local function again() resized(review) end
  vim.api.nvim_create_autocmd({ 'VimResized', 'TabEnter' }, { group = review.group, callback = again })
  vim.api.nvim_create_autocmd('CmdwinLeave', { group = review.group, callback = function() vim.schedule(again) end })
  -- From Neovim 0.13 the cursor can leave that window and leave it open.
  vim.api.nvim_create_autocmd('WinLeave', { group = review.group, callback = function()
    if M.in_cmdwin() then vim.schedule(again) end
  end })
  vim.api.nvim_create_autocmd('BufEnter', { group = review.group, callback = function()
    tidy('BufEnter')
    check_sides(review)
    -- Later: it may be a window that Neovim looks into for a moment, as
    -- when a side is put in from the panel.
    vim.schedule(sync_keys)
  end })
  vim.api.nvim_create_autocmd('WinEnter', { group = review.group, callback = function()
    tidy('WinEnter')
    sync_keys()
  end })
  vim.api.nvim_create_autocmd('WinLeave', { group = review.group, callback = keys.detach })
  vim.api.nvim_create_autocmd('BufWritePost', { group = review.group, callback = function(event)
    saved(review, event.buf, event.file)
    -- Its text is what the file holds now.
    if not vim.bo[event.buf].modified and vim.fn.fnamemodify(event.file, ':p') == vim.api.nvim_buf_get_name(event.buf) then
      noted[event.buf] = state(event.buf)
    end
  end })
  -- FileChangedShellPost is not watched as well: a reload by :checktime
  -- fires BufReadPost first, and would place everything twice.
  vim.api.nvim_create_autocmd('BufReadPost', { group = review.group, callback = function(event)
    reloaded(review, event.buf)
    -- Once the read is over: a file just loaded is looked after from now on.
    vim.schedule(function() mend_file(review, event.buf) end)
  end })
end

-- Makes the tab of `review` and its three windows, the file panel on the side
-- `panel_side` names: at `place` in the tab line when given, after the current
-- tab otherwise.
local function make_tab(review, place)
  vim.cmd(place and ('%dtabnew'):format(math.min(place - 1, #vim.api.nvim_list_tabpages())) or 'tabnew')
  review.tab = vim.api.nvim_get_current_tabpage()
  local empty = vim.api.nvim_get_current_buf()
  local wins = { vim.api.nvim_get_current_win() }
  vim.cmd('rightbelow vsplit')
  wins[2] = vim.api.nvim_get_current_win()
  vim.cmd('rightbelow vsplit')
  wins[3] = vim.api.nvim_get_current_win()
  review.panel_side = config.get('panel_side')
  if review.panel_side == 'right' then
    review.old_win, review.new_win, review.panel_win = wins[1], wins[2], wins[3]
  else
    review.panel_win, review.old_win, review.new_win = wins[1], wins[2], wins[3]
  end
  -- Neovim keeps the current window 'winwidth' wide: it is not to be the
  -- panel while the panel's width is set.
  vim.api.nvim_set_current_win(review.new_win)
  for _, win in ipairs({ review.panel_win, review.old_win, review.new_win }) do
    -- A floating window that the tab was opened from may have had colours.
    vim.wo[win].winhighlight = ''
  end
  put_panel(review)
  lay_out(review)
  return empty
end

-- Opens the review in the folder `dir` of the repository `top` in a tab of
-- its own, or goes to its tab. Returns true, or nil and the reason, with true
-- after it when its tool and this plugin do not work together. When the
-- review opens in a new tab, `review.notice` holds what version.notice says,
-- and why the review is read-only when the panel, which says it, is hidden;
-- unless `quiet` it is shown. `at`, when given, says where the new tab
-- goes in the tab line (`place`), the file it shows first (`path`), and
-- whether its panel is hidden as with the key (`panel_off`).
function M.open(top, dir, force, quiet, wait, at)
  -- A command is being typed there; and before Neovim 0.13, Neovim makes no
  -- tab and deletes no buffer while that window is open.
  if M.in_cmdwin() then return nil, 'close the command-line window first' end
  if finishing[dir] then return nil, 'the review is being finished' end
  for tab, review in pairs(reviews) do
    if not vim.api.nvim_tabpage_is_valid(tab) then
      -- One whose close is under way is left to that close: it asks first.
      if not (review.closing or review.asking) then forget(review) end
    elseif review.dir == dir then
      vim.api.nvim_set_current_tabpage(tab)
      -- From a tab that is read-only, as its panel says, open tries again.
      if not review.token then
        claim(review, force)
        if not review.read_only then
          reread(review)
          draw(review)
        end
        render(review)
      end
      -- It was said when the review opened.
      review.notice = nil
      return true
    end
  end
  local data, err, newer = session.load(dir)
  local refusal = session.refusal(dir, data, newer)
  if refusal then return nil, refusal, true end
  if not data then return nil, err end
  -- Before the file list is asked, and the comments and replies read: a file
  -- staged, or a reply that lands, in between is new to the first look.
  local replies_at, writing = watch.signature(dir .. '/replies'), watch.unfinished(dir .. '/replies')
  local index = data.mode == 'staged' and git.index_path(top) or nil
  local index_at = index and watch.signature(index)
  -- While `wait` waits, Neovim runs other work, such as a request to open
  -- this review from the agent's terminal.
  if opening[dir] then return nil, 'the review is being opened' end
  opening[dir] = true
  local called, rows
  called, rows, err = pcall(git.changed_files, top, data.mode, data.base_commit, wait)
  opening[dir] = nil
  if not called then error(rows, 0) end
  if not rows then return nil, err end
  local review = {
    top = top, dir = dir, id = vim.fs.basename(dir), session = data, rows = rows,
    keys = {}, items = {}, closed = {}, bufs = {}, olds = {}, news = {}, opened = {}, threads = {}, places = {}, texts = {}, marks = {}, empty = {},
    ns = marks.namespace(dir), reloads = {},
    -- Whether both sides wrap long lines: nil until the key or the setting
    -- says, so that nothing sets 'wrap' otherwise.
    wrap = config.get('wrap') or nil,
    -- The padding that keeps wrapped sides level, and the buffers it is in.
    level_ns = vim.api.nvim_create_namespace('agent_review_level:' .. dir), level_bufs = {},
    panel_off = at and at.panel_off,
  }
  local ok
  ok, err = make_panel(review)
  if not ok then return nil, err end

  if not next(reviews) then scrollopt = vim.go.scrollopt end
  local empty
  ok, empty = pcall(make_tab, review, at and at.place)
  if not ok then
    -- Not all of it may have been made.
    if review.tab then vim.cmd(('%dtabclose!'):format(vim.api.nvim_tabpage_get_number(review.tab))) end
    vim.api.nvim_buf_delete(review.panel_buf, { force = true })
    return nil, tostring(empty)
  end
  reviews[review.tab] = review
  marks.scope(review.ns, { review.old_win, review.new_win })
  marks.scope(review.level_ns, { review.old_win, review.new_win })
  marks.colours()
  claim(review, force)
  review.replies_at, review.writing, review.index, review.index_at = replies_at, writing, index, index_at
  review.group = vim.api.nvim_create_augroup('agent_review_' .. review.tab, {})
  -- Not what an earlier review saw: the text may have changed since.
  noted = {}
  mend_files(review)
  reread(review)
  review.seen = review.replies or {}
  review.looks = 0
  review.poll = watch.start(config.get('poll_interval_ms'), function() poll(review) end)
  review.timer = vim.uv.new_timer()
  review.timer:start(30000, 30000, vim.schedule_wrap(M.check))
  vim.api.nvim_set_hl(0, 'AgentReviewOpenFile', { link = 'Visual', default = true })
  vim.api.nvim_set_hl(0, 'AgentReviewFolder', { link = 'Directory', default = true })
  watch_windows(review)
  ok, err = show_nothing(review)
  local row = first_shown(rows)
  for _, r in ipairs(at and at.path and rows or {}) do
    if r.path == at.path and sides.shown(r) then row = r end
  end
  if ok and row then ok, err = M.show(review, row) end
  pcall(vim.api.nvim_buf_delete, empty, {})
  vim.api.nvim_set_current_win(main_win(review))
  review.notice = require('agent_review.version').notice(data)
  -- The panel says it otherwise. Cut to the space a message has on the last
  -- line, as a longer one brings up the hit-enter prompt, and in one message
  -- with the notice, as two would. A notice keeps the whole.
  if review.read_only and review.panel_hidden then
    local why, room = 'read-only: ' .. sides.printable(review.read_only), vim.v.echospace - #'agent-review: '
    if review.notice then
      why = why .. '; ' .. review.notice
    elseif vim.fn.strdisplaywidth(why) > room then
      why = vim.fn.strcharpart(why, 0, math.max(room - 1, 1)) .. '…'
    end
    review.notice = why
  end
  if review.notice and not quiet then vim.notify('agent-review: ' .. review.notice, vim.log.levels.WARN) end
  return ok, err
end

return M
