-- What :AgentReview open shows while a review loads: a line in the message
-- area with a mark that turns. The mark moves only while the caller waits
-- with wait(): the rest of the loading holds Neovim's main loop.
local M = {}

local FRAMES = { '|', '/', '-', '\\' }
-- vim.system waits as long by default.
local LONGEST = 2 ^ 31 - 1

-- All messages kept so far, to tell whether anything was said since.
local function history() return vim.api.nvim_exec2('messages', { output = true }).output end

-- Shows `text` with the mark, at once, and turns the mark every `every`
-- milliseconds while wait() waits, until a message is given. Returns a
-- handle: wait(done) waits until done() is true, or until Ctrl-C, when it
-- returns true; stop() ends it and clears the line, unless a message was
-- given meanwhile.
function M.start(text, every)
  local said = history()
  local n = 1
  local timer = vim.uv.new_timer()
  local function draw()
    -- The mark first: a narrow window that cuts the line, such as noice's,
    -- still shows it. One row, as wide as an echo can be without waiting
    -- for Enter.
    local line = ('%s %s'):format(FRAMES[n], text)
    vim.api.nvim_echo({ { vim.fn.strcharpart(line, 0, math.max(vim.v.echospace, 1)) } }, false, {})
    vim.cmd('redraw')
  end
  draw()
  timer:start(every, every, vim.schedule_wrap(function()
    -- A message given meanwhile stays on the screen.
    if timer:is_closing() or history() ~= said then return end
    n = n % #FRAMES + 1
    draw()
  end))
  return {
    -- True when Ctrl-C ended the wait.
    wait = function(done)
      local _, why = vim.wait(LONGEST, done, 20)
      return why == -2
    end,
    stop = function()
      if timer:is_closing() then return end
      timer:stop()
      timer:close()
      if history() == said then vim.api.nvim_echo({ { '' } }, false, {}) end
    end,
  }
end

return M
