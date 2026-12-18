-- :checkhealth agent-review: what this Neovim has that a review needs, and
-- the reviews of the repository its folder is in. It only reads: it writes
-- nothing and shows no message. The one thing it may load is
-- nvim-web-devicons, as the file panel does.
local M = {}

-- Before Neovim 0.10 these are named report_start, report_ok and so on.
local function report(name)
  return vim.health[name] or vim.health['report_' .. name]
end

-- The git the README asks for, and the oldest that was run and works with
-- one difference.
local SUPPORTED, WORKS = { 2, 22, 0 }, { 2, 17, 0 }

-- The row of the git this Neovim runs. Returns whether git can be used.
local function git_row()
  local printable = require('agent_review.ui.sides').printable
  local out, err = require('agent_review.git').version()
  if not out then
    report('error')(printable(err))
    return false
  end
  -- The first N.N or N.N.N: git 2.43.0.windows.1 is 2.43.0.
  local number = (out:match('%d+%.%d+%.?%d*') or ''):gsub('%.$', '')
  local version = number ~= '' and vim.version.parse(number)
  if not version then
    report('error')('git --version printed no version: ' .. printable(vim.trim(out)))
    return false
  end
  if not vim.version.lt(version, SUPPORTED) then
    report('ok')(('git %s (2.22 or later needed)'):format(number))
  elseif not vim.version.lt(version, WORKS) then
    report('warn')(('git %s: 2.22 or later is supported; with 2.17 to 2.21 a nested repository with no commits '
      .. 'shows its files one by one'):format(number))
  else
    report('error')(('git %s: 2.22 or later needed'):format(number))
    return false
  end
  return true
end

-- The row of the icons of the file panel: the panel's own test, and no
-- get_icon, whose first call sets nvim-web-devicons up with no options.
local function icons_row()
  if not require('agent_review.config').get('panel_icons') then
    report('info')('panel_icons is off: the file panel shows no icons')
    return
  end
  local loaded, devicons = pcall(require, 'nvim-web-devicons')
  if loaded and type(devicons) == 'table' and type(devicons.get_icon) == 'function' then
    report('ok')('nvim-web-devicons found: the file panel shows icons')
  else
    report('warn')('nvim-web-devicons not found: the file panel shows no icons')
  end
end

-- The part about the repository Neovim's folder is in: how many reviews,
-- the newest one's state, and which version started it. `git_ok` is whether
-- the git row found a git to use.
local function repository_part(git_ok)
  local printable = require('agent_review.ui.sides').printable
  if not git_ok then
    report('start')('This repository')
    report('info')('git is needed to check this repository')
    return
  end
  local top, err = require('agent_review.git').toplevel(vim.fn.getcwd())
  if not top then
    report('start')('This repository')
    report('info')('no repository to check: ' .. printable(tostring(err):match('^[^\n]*')))
    return
  end
  report('start')('This repository: ' .. printable(top))
  local session = require('agent_review.session')
  local list
  list, err = session.states(top)
  if not list then
    report('warn')(printable(err))
    return
  end
  local newest = list[1]
  if not newest then
    report('info')('no reviews yet')
    return
  end
  local data, why = nil, newest.error
  local refusal
  if not why then
    local newer
    data, why, newer = session.load(newest.dir)
    refusal = session.refusal(newest.dir, data, newer)
  end
  if refusal then
    report('warn')(('the newest review, %s, does not open: %s'):format(newest.id, refusal))
    return
  end
  if not data then
    report('warn')(('the newest review, %s, cannot be read: %s'):format(newest.id, printable(why)))
    return
  end
  report('ok')(('%d %s; the newest, %s, is %s'):format(#list, #list == 1 and 'review' or 'reviews', newest.id,
    newest.state))
  local tool = type(data.tool) == 'table' and data.tool or {}
  if type(tool.version) ~= 'string' then
    report('info')('the newest review does not say which version started it')
    return
  end
  local notice = require('agent_review.version').notice(data)
  if notice then
    report('warn')('the newest review: ' .. notice)
  else
    report('ok')('the newest review was started by this version')
  end
end

function M.check()
  report('start')('agent-review')
  local version = require('agent_review.version')
  -- An older Neovim gets this row alone: nothing else is loaded.
  local too_old = version.check_nvim('this Neovim')
  if too_old then
    report('error')(too_old)
    return
  end
  local v = vim.version()
  report('ok')(('Neovim %d.%d.%d (0.10 or later needed)'):format(v.major, v.minor, v.patch))
  report('ok')('agent-review ' .. version.version)
  local git_ok = git_row()
  icons_row()
  local problems = require('agent_review.config').problems()
  if #problems == 0 then report('ok')('settings: no warnings') end
  for _, problem in ipairs(problems) do report('warn')(problem) end
  repository_part(git_ok)
end

return M
