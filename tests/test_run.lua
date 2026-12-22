-- tests/run itself, on a folder of its own with two small test files.
local H = dofile('tests/helpers.lua')
local eq = MiniTest.expect.equality

local T = MiniTest.new_set()

-- A test file of 20 cases. Each writes its number to the log, then runs
-- `body`, Lua code that can read the number as `i`.
local function twenty(body)
  return ([[
    local T = MiniTest.new_set()
    for i = 1, 20 do
      T['case ' .. i] = function()
        vim.fn.writefile({ i }, vim.env.LOG, 'a')
        %s
      end
    end
    return T
  ]]):format(body or '')
end

-- Runs tests/run in a folder with two test files: tests/test_small.lua, the
-- text `small`, and one of the same name in tests/e2e/, with a single case
-- that passes. Only the first is run, unless `all` is set, or `files` names
-- those to run, for which `<top>` is the folder. `init` is added to
-- the folder's tests/init.lua, and `before` is called with the folder first.
-- Returns the exit code, what was printed without its colours, and the log.
local function run(small, opts)
  opts = opts or {}
  local top = H.tmpdir()
  H.write(top .. '/tests/run', H.read(H.root .. '/tests/run'), true)
  H.write(top .. '/tests/init.lua', H.read(H.root .. '/tests/init.lua') .. (opts.init or ''))
  H.write(top .. '/tests/test_small.lua', small)
  H.write(top .. '/tests/e2e/test_small.lua',
    'local T = MiniTest.new_set() T["good"] = function() end return T')
  for _, path in ipairs({ '.git/x', '.agent-review/x', '.claude/x', 'work/x', '.kept/x', '-x' }) do
    H.write(top .. '/' .. path, '')
  end
  assert(vim.uv.fs_symlink(vim.env.AGENT_REVIEW_TEST_DEPS or H.root .. '/deps', top .. '/deps'))
  if opts.before then opts.before(top) end
  local log = H.tmpdir() .. '/log'
  H.write(log, '')
  -- Its temporary folder goes in this run's own, which is removed also when
  -- this run is stopped halfway through the case.
  local words = { top .. '/tests/run' }
  for _, file in ipairs(opts.files or (opts.all and {} or { 'tests/test_small.lua' })) do
    table.insert(words, (file:gsub('^<top>', top)))
  end
  local res = H.run(words,
    { env = H.env({ TMPDIR = vim.fs.dirname(H.root), LOG = log }) })
  local out = (res.stdout .. res.stderr):gsub('\27%[[0-9;]*m', '')
  return res.code, out, vim.fn.readfile(log)
end

local function has(text, part) return text:find(part, 1, true) ~= nil end

T['every case of every file runs once, and only their number is printed'] = function()
  local code, out, log = run(twenty(), { all = true })
  table.sort(log, function(a, b) return tonumber(a) < tonumber(b) end)
  eq({ code, out, log },
    { 0, 'tests/run: 21 cases, 0 failed\n', vim.tbl_map(tostring, vim.fn.range(1, 20)) })
end

T['several files named: every case of each runs'] = function()
  local code, out, log = run(twenty(), { files = { 'tests/test_small.lua', '<top>/tests/e2e/test_small.lua' } })
  eq({ code, out, #log }, { 0, 'tests/run: 21 cases, 0 failed\n', 20 })
end

T['several files named, the last one missing: it is named, and the run ends with 1'] = function()
  -- Named in the copy, not in the folder itself.
  local code, out = run(twenty(), { files = { 'tests/test_small.lua', '<top>/tests/test_missing.lua' } })
  eq({ code, has(out, 'cannot open tests/test_missing.lua') }, { 1, true })
end

T['guard: an empty name runs the whole suite'] = function()
  local code, out = run(twenty(), { files = { '' } })
  eq({ code, out }, { 0, 'tests/run: 21 cases, 0 failed\n' })
end

T['the suite runs on a copy, without the folders that are not part of it'] = function()
  local _, _, log = run([[
    local T = MiniTest.new_set()
    T['names'] = function() vim.fn.writefile(vim.fn.sort(vim.fn.readdir('.')), vim.env.LOG) end
    return T
  ]])
  eq(log, { '-x', '.kept', 'deps', 'tests' })
end

T['a case that fails: its output is shown, and the run ends with 1'] = function()
  local code, out, log = run(twenty('MiniTest.expect.equality(i == 13, false)'))
  eq({ code, #log }, { 1, 20 })
  eq({ select(2, out:gsub('FAIL in', '')), has(out, 'FAIL in tests/test_small.lua | case 13') }, { 1, true })
  eq(vim.endswith(out, 'tests/run: 20 cases, 1 failed\n'), true)
end

T['a case skipped with a note: the note is shown, and the run passes'] = function()
  local code, out = run(twenty('if i == 5 then MiniTest.skip("no such program here") end'))
  eq({ code, has(out, 'no such program here') }, { 0, true })
  eq(vim.endswith(out, 'tests/run: 20 cases, 0 failed\n'), true)
end

T['a file that does not load: the error is shown, and the run ends with 1'] = function()
  local code, out = run('nonsense', { all = true })
  eq({ code, has(out, 'tests/test_small.lua:1:') }, { 1, true })
end

-- Run with the other file, whose case still runs and passes. From Neovim
-- 0.13, os.exit() ends Neovim as :qall does: the cases it ran are written,
-- and the one it was in is named as not run.
local early = 'tests/run: tests/test_small.lua: share 1 of 8 ended early, or the file has no case\n'
for name, small in vim.spairs({
  ['ends while it loads'] = { 'os.exit(0)', early },
  ['quits while it loads'] = { 'vim.cmd("qall!")', early },
  ['ends Neovim in its only case'] = {
    'local T = MiniTest.new_set() T["only"] = function() os.exit(0) end return T',
    vim.fn.has('nvim-0.13') == 1 and 'tests/run: did not run: tests/test_small.lua | only\n' or early,
  },
  ['has no case'] = { 'return MiniTest.new_set()', early },
}) do
  T['a file that ' .. name .. ' fails the run, with no error of its own'] = function()
    local code, out = run(small[1], { all = true })
    eq({ code, has(out, small[2]) }, { 1, true })
  end
end

T['a Neovim that quits in one of its cases: the cases it did not run are named'] = function()
  local code, out = run(twenty('if i == 12 then vim.cmd("qall!") end'))
  eq({ code, out }, { 1, 'tests/run: did not run: tests/test_small.lua | case 12\n'
    .. 'tests/run: did not run: tests/test_small.lua | case 20\ntests/run: 18 cases, 0 failed\n' })
end

-- The second Neovim takes other cases than its own: 2, 10 and 18. The last one
-- is what happens when a file makes its cases in another order each time, as
-- from pairs(): the number of cases is right.
for name, case in vim.spairs({
  ['cases that no Neovim takes'] = { 'shares = 100', { 10, 18 }, {} },
  ['cases that two Neovims take'] = { 'shares = 4', {}, { 14, 6 } },
  ['cases lost, and as many run twice'] = { 'share = 3', { 10, 18, 2 }, { 11, 19, 3 } },
}) do
  T[name .. ': they are named, and the run ends with 1'] = function()
    local code, out = run(twenty(), { init = 'if share == 2 then ' .. case[1] .. ' end' })
    local want = ''
    for _, i in ipairs(case[2]) do want = want .. 'tests/run: did not run: tests/test_small.lua | case ' .. i .. '\n' end
    for _, i in ipairs(case[3]) do want = want .. 'tests/run: ran twice: tests/test_small.lua | case ' .. i .. '\n' end
    eq({ code, out }, { 1, want .. ('tests/run: %d cases, 0 failed\n'):format(20 - #case[2] + #case[3]) })
  end
end

T['a file that cannot be copied stops the run'] = function()
  if vim.uv.getuid() == 0 then MiniTest.skip('root may read any file') end
  local code, out = run(twenty(), {
    all = true,
    before = function(top) vim.fn.setfperm(top .. '/tests/test_small.lua', '-w-------') end,
  })
  eq({ code ~= 0, has(out, 'cases, ') }, { true, false })
end

return T
