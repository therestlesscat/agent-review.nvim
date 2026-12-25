-- What a review looks at on a timer: whether a file or a folder changed, by
-- its time, size and inode, and which files in a folder are still being
-- written. File-system events are not used: on a Windows drive under WSL none
-- arrive. Nothing here holds the state of a review.
local M = {}

-- The time, size and inode of the file or folder at `path`, as one value
-- that compares equal while it is unchanged; nil when it is not there.
function M.signature(path)
  local stat = vim.uv.fs_stat(path)
  if not stat then return nil end
  return { stat.mtime.sec, stat.mtime.nsec, stat.size, stat.ino }
end

-- The names of the temporary files in the folder at `path`, as one text, empty
-- when there is none. Each is a file being written (files.write_atomic), or
-- what a process that ended halfway left behind. An empty folder gives '.': it
-- was just made for the first of its files. Taken after the folder's signature
-- and before its files are read, it misses no write in between.
function M.unfinished(path)
  local names, empty = {}, true
  -- Not vim.fs.dir, which reads a `$NAME` in the path as a variable.
  local handle = vim.uv.fs_scandir(path)
  for name in function() return handle and vim.uv.fs_scandir_next(handle) end do
    empty = false
    if vim.endswith(name, '.tmp') then table.insert(names, name) end
  end
  if handle and empty then return '.' end
  table.sort(names)
  return table.concat(names, '\n')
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
