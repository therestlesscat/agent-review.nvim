-- The questions the plugin asks with Neovim's confirm().
local M = {}

-- The most lines a question's text takes: with more, noice.nvim's box or plain
-- Neovim's -- More -- prompt leaves the buttons off a screen of 24 rows.
local MOST_LINES = 10

-- `text` broken at spaces into lines of at most the screen's width less 8:
-- noice.nvim shows a dialog in a box as wide as the screen and cuts each line
-- at its edge, the buttons with it, where plain Neovim wraps it. A longer word
-- is broken too. Past MOST_LINES the rest is left out, with "…" for it.
-- Measured with nvim_strwidth: strdisplaywidth() counts the current window's
-- 'showbreak' and columns, and in a window a few columns wide no part of a
-- word would fit, so that breaking it never ended.
local function fit(text)
  local width, lines, line = math.max(20, vim.o.columns - 8), {}, nil
  for word in text:gmatch('%S+') do
    if line and vim.api.nvim_strwidth(line .. ' ' .. word) <= width then
      line = line .. ' ' .. word
    else
      if line then table.insert(lines, line) end
      while vim.api.nvim_strwidth(word) > width do
        local n = width
        while vim.api.nvim_strwidth(vim.fn.strcharpart(word, 0, n)) > width do n = n - 1 end
        table.insert(lines, vim.fn.strcharpart(word, 0, n))
        word = vim.fn.strcharpart(word, n)
      end
      line = word
    end
  end
  table.insert(lines, line)
  if #lines > MOST_LINES then
    lines = vim.list_slice(lines, 1, MOST_LINES)
    lines[MOST_LINES] = lines[MOST_LINES] .. ' …'
  end
  return table.concat(lines, '\n')
end

-- Asks `msg` with `buttons`, `default` chosen by Enter, as confirm() does, and
-- returns the number of the button pressed, or 0 for Esc. The message ends in
-- a line break, so that noice.nvim draws it apart from its buttons. Called
-- from Lua, confirm() throws on Ctrl-C where Esc returns 0: Ctrl-C answers 0
-- too. Any other error is raised again. confirm() is looked up at each call,
-- as tests replace it.
function M.confirm(msg, buttons, default)
  local ok, choice = pcall(vim.fn.confirm, fit(msg) .. '\n', buttons, default)
  if ok then return choice end
  if choice == 'Keyboard interrupt' then return 0 end
  error(choice, 0)
end

return M
