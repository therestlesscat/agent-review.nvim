-- What a review looks at on a timer: whether a file or a folder changed, by
-- its time, size and inode. File-system events are not used: on a Windows
-- drive under WSL none arrive. Nothing here holds the state of a review.
local M = {}

-- The time, size and inode of the file or folder at `path`, as one value
-- that compares equal while it is unchanged; nil when it is not there.
function M.signature(path)
  local stat = vim.uv.fs_stat(path)
  if not stat then return nil end
  return { stat.mtime.sec, stat.mtime.nsec, stat.size, stat.ino }
end

-- Calls `fn` every `every` milliseconds, scheduled: it may call git, which
-- Neovim does not allow in a timer's own callback. Returns a handle whose
-- stop() ends it.
function M.start(every, fn)
  local timer = vim.uv.new_timer()
  timer:start(every, every, vim.schedule_wrap(fn))
  return {
    stop = function()
      if not timer:is_closing() then
        timer:stop()
        timer:close()
      end
    end,
  }
end

return M
