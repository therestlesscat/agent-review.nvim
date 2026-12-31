-- The agent's replies (lua/agent_review/reply.lua).
local H = dofile('tests/helpers.lua')
local eq = MiniTest.expect.equality

local function R() return require('agent_review.reply') end

local T = MiniTest.new_set()

-- A session folder with `text` as the reply to C1.
local function dir_with(text)
  local dir = H.tmpdir()
  H.write(dir .. '/replies/C1.json', text)
  return dir
end

-- The location of the lines `first` to `last` of a file that holds `text`.
local function located(path, first, last, text)
  local lines = vim.split((text:gsub('\n$', '')), '\n', { plain = true })
  return { path = path, line = first, line_end = last, fingerprint = require('agent_review.anchor').fingerprint(lines) }
end

T['load: the reply to a comment'] = function()
  local dir = dir_with('{"version":1,"comment":"C1","verdict":"fixed","body":"done","location":null}')
  eq({ R().load(dir, 'C1') }, { { version = 1, comment = 'C1', verdict = 'fixed', body = 'done', files = {} } })
end

T['load: no reply is nil without an error'] = function()
  eq({ R().load(H.tmpdir(), 'C1') }, {})
  eq({ R().load(dir_with('x'), 'C2') }, {})
end

T['load: a reply that cannot be shown is an error that names it'] = function()
  for _, text in ipairs({
    '', '[]', '{"version":2,"verdict":"fixed","body":"x"}', '{"version":1}', '{"version":1,"verdict":"fixed"}',
    '{"version":1,"body":"x"}', '{"version":1,"verdict":3,"body":"x"}', '{"version":1,"verdict":"fixed","body":{}}',
  }) do
    local dir = dir_with(text)
    local reply, err = R().load(dir, 'C1')
    eq({ text, reply, type(err) }, { text, nil, 'string' })
    eq({ text, vim.startswith(err, dir .. '/replies/C1.json ') }, { text, true })
  end
end

T['load: nothing is read through a link'] = function()
  local good = '{"version":1,"verdict":"fixed","body":"x"}'
  local other, dir = dir_with(good), H.tmpdir()
  vim.uv.fs_symlink(other .. '/replies', dir .. '/replies')
  eq({ R().load(dir, 'C1') }, { nil, dir .. '/replies is not a folder' })
  dir = dir_with(good)
  vim.uv.fs_symlink(other .. '/replies/C1.json', dir .. '/replies/C2.json')
  eq({ R().load(dir, 'C2') }, { nil, dir .. '/replies/C2.json is not a regular file' })
end

-- The top folder of a project with a few files, and links that lead out of
-- it, to nothing, and to themselves. `top` is the real path.
local function project()
  local top, other = vim.uv.fs_realpath(H.tmpdir()), vim.uv.fs_realpath(H.tmpdir())
  H.write(top .. '/a.lua', '1\n2\n3\n')
  H.write(top .. '/lua/x.lua', '1\n2\n3\n4')
  H.write(top .. '/a:b.lua', '1\n')
  H.write(top .. '/empty.lua', '')
  H.write(other .. '/out.lua', '1\n')
  for name, target in pairs({
    link = top .. '/lua', ['link.lua'] = top .. '/a.lua', out = other, nothing = top .. '/not-there',
    loop = top .. '/loop',
  }) do
    assert(vim.uv.fs_symlink(target, top .. '/' .. name))
  end
  return top, other
end

-- check on a change, C3, that was fixed; `args` adds to and replaces what the
-- agent gives.
local function check(top, args, mode, kind, to)
  local given = { verdict = kind == 'question' and 'answered' or 'fixed', text = 'Done.', files = {} }
  return R().check(top, mode or 'worktree', { id = 'C3', kind = kind or 'change', in_reply_to = to },
    vim.tbl_extend('force', given, args))
end

T['check'] = MiniTest.new_set()

T['check']['each verdict with each kind'] = MiniTest.new_set({ parametrize = { { 'first' }, { 'follow-up' } } })
T['check']['each verdict with each kind']['of a comment'] = function(which)
  for _, kind in ipairs({ 'change', 'question' }) do
    for verdict, accepted in pairs({
      fixed = true, answered = true, refused = true, ['anchor-lost'] = true, done = false, Fixed = false, [''] = false,
    }) do
      local reply, err = check('/', { verdict = verdict }, nil, kind, which == 'follow-up' and 'C1' or nil)
      if accepted then
        eq({ kind, verdict, err, reply }, { kind, verdict, nil,
          { comment = 'C3', verdict = verdict, body = 'Done.', files = {} } })
      else
        eq({ kind, verdict, reply, err },
          { kind, verdict, nil, 'C3 takes the verdict fixed, answered, refused or anchor-lost' })
      end
    end
  end
end

T['check']['no text, or only white space, is refused'] = function()
  for _, text in ipairs({ '', ' ', '\n', ' \t\r\n\v\f\n' }) do
    eq({ text, check('/', { text = text }) }, { text, nil, 'the reply has no text; it comes on standard input' })
  end
end

T['check']['only the white space at the end of the text goes'] = function()
  for text, body in pairs({
    ['Done.\n'] = 'Done.', ['  a\n\n\tb \r\nc\r\n \n'] = '  a\n\n\tb \r\nc', ['\n\na'] = '\n\na',
    ['a\0b\0\n'] = 'a\0b\0', ['caf\195\169\255 \n'] = 'caf\195\169\255',
    [('x\n'):rep(50000)] = ('x\n'):rep(49999) .. 'x',
  }) do
    eq(check('/', { text = text }).body, body)
  end
end

T['check']['--file is stored from the top folder'] = function()
  local top = project()
  local linked = H.tmpdir() .. '/linked'
  assert(vim.uv.fs_symlink(top, linked))
  for path, stored in pairs({
    ['a.lua'] = 'a.lua', ['lua/x.lua'] = 'lua/x.lua', [top .. '/lua/x.lua'] = 'lua/x.lua',
    ['link/x.lua'] = 'lua/x.lua', [linked .. '/lua/x.lua'] = 'lua/x.lua', ['lua/../a.lua'] = 'a.lua',
    ['./a.lua'] = 'a.lua', ['lua//x.lua'] = 'lua/x.lua', ['lua/./x.lua'] = 'lua/x.lua', ['lua/'] = 'lua',
    ['lua/.'] = 'lua', ['//' .. top .. '//a.lua'] = 'a.lua',
    -- Not there any more, or not yet.
    ['gone.lua'] = 'gone.lua', ['gone/./a.lua'] = 'gone/a.lua', ['lua/gone/more/a.lua'] = 'lua/gone/more/a.lua',
    ['link/gone/a.lua'] = 'lua/gone/a.lua', [linked .. '/gone/a.lua'] = 'gone/a.lua',
    -- A folder that a file of the same name replaced.
    ['a.lua/gone/b.lua'] = 'a.lua/gone/b.lua',
    -- A link is itself the changed file, wherever it leads.
    ['link.lua'] = 'link.lua', ['link'] = 'link', ['link/'] = 'link', ['nothing'] = 'nothing', ['loop'] = 'loop',
    ['out'] = 'out',
    ['a:b.lua'] = 'a:b.lua', ['a\nb.lua'] = 'a\nb.lua', ['./-x.lua'] = '-x.lua', [' a '] = ' a ',
    ['..a/b..'] = '..a/b..', ['...'] = '...',
  }) do
    local reply, err = check(top, { files = { path } })
    eq({ path, err, reply and reply.files }, { path, nil, { stored } })
  end
  eq(check(top, { files = { 'gone.lua', './a.lua', 'gone.lua' } }).files, { 'gone.lua', 'a.lua', 'gone.lua' })
  -- The same when the top folder is given through a link.
  for _, path in ipairs({ 'lua/x.lua', top .. '/lua/x.lua', linked .. '/lua/x.lua' }) do
    eq({ path, check(linked, { files = { path } }).files }, { path, { 'lua/x.lua' } })
  end
end

T['check']['--file outside the repository is refused'] = function()
  local top, other = project()
  for _, path in ipairs({
    '../x', '/etc/hosts', '/x', 'lua/../../x', 'out/x.lua', 'out/gone/x.lua', other .. '/x', top .. '/', top,
    top .. '-x/a.lua', vim.fs.dirname(top) .. '/gone/a.lua',
  }) do
    eq({ path, check(top, { files = { 'a.lua', path } }) }, { path, nil,
      ('--file %s is outside the repository; name it in the text instead'):format(path) })
  end
end

T['check']['a path that does not say where it is, is refused'] = function()
  local top = project()
  for _, path in ipairs({
    '', '.', './', './/.', '/', '/.', '..', 'lua/..', 'lua/../', 'lua/../.', top .. '/..', 'gone/..', 'gone/../a.lua',
    'gone/../../x', 'lua/gone/../x.lua', top .. '/gone/../a.lua', 'a.lua/../b.lua', 'nothing/x.lua', 'nothing/../a.lua',
    'nothing/gone/x.lua', 'loop/x.lua', 'lua/../loop/gone/x.lua',
  }) do
    local say = 'give the path from the top of the repository'
    eq({ path, check(top, { files = { path } }) }, { path, nil, ('--file %s: %s'):format(path, say) })
    -- '/' and '' before the colon are paths too.
    if path ~= '' then
      eq({ path, check(top, { at = path .. ':1' }) }, { path, nil, ('--at %s:1: %s'):format(path, say) })
    end
  end
end

T['check']['a folder that cannot be looked into is kept as it is'] = function()
  if vim.uv.getuid() == 0 then MiniTest.skip('root may look into every folder') end
  local top, other = project()
  for _, dir in ipairs({ top, other }) do
    H.write(dir .. '/shut/in/a.lua', '1\n')
    vim.fn.setfperm(dir .. '/shut', 'rw-------')
    MiniTest.finally(function() vim.fn.setfperm(dir .. '/shut', 'rwx------') end)
  end
  eq(check(top, { files = { 'shut/in/a.lua' } }).files, { 'shut/in/a.lua' })
  for _, path in ipairs({ other .. '/shut/in/a.lua', 'out/shut/in/a.lua' }) do
    eq({ path, check(top, { files = { path } }) }, { path, nil,
      ('--file %s is outside the repository; name it in the text instead'):format(path) })
  end
  eq({ check(top, { files = { 'shut/in/../a.lua' } }) },
    { nil, '--file shut/in/../a.lua: give the path from the top of the repository' })
  local reply, err = check(top, { at = 'shut/in/a.lua:1' })
  eq({ reply, vim.startswith(err, '--at shut/in/a.lua:1: EACCES') }, { nil, true })
end

T['check']['the top folder may be the root of the disk'] = function()
  eq(check('/', { files = { '/etc/hosts', 'etc/hosts', '/x' } }).files, { 'etc/hosts', 'etc/hosts', 'x' })
end

T['check']['--at is stored as lines of a file'] = function()
  local top = project()
  H.write(top .. '/odd.lua', '\239\187\1911\r\n2\0\n3')
  for at, place in pairs({
    ['a.lua:1'] = { 'a.lua', 1, 1 }, ['a.lua:3'] = { 'a.lua', 3, 3 }, ['a.lua:1-3'] = { 'a.lua', 1, 3 },
    ['a.lua:2-2'] = { 'a.lua', 2, 2 }, ['a.lua:02'] = { 'a.lua', 2, 2 },
    -- The last line has no newline.
    ['lua/x.lua:4'] = { 'lua/x.lua', 4, 4 }, ['link/x.lua:3-4'] = { 'lua/x.lua', 3, 4 },
    [top .. '/lua/x.lua:1'] = { 'lua/x.lua', 1, 1 }, ['a:b.lua:1'] = { 'a:b.lua', 1, 1 },
    ['a:b.lua:1-1'] = { 'a:b.lua', 1, 1 }, ['odd.lua:2'] = { 'odd.lua', 2, 2 },
  }) do
    for _, case in ipairs({ { 'worktree', 'change' }, { 'branch', 'change' }, { 'worktree', 'question' } }) do
      local reply, err = check(top, { at = at }, case[1], case[2])
      eq({ at, err, reply and reply.location },
        { at, nil, located(place[1], place[2], place[3], H.read(top .. '/' .. place[1])) })
    end
  end
  eq(check(top, { at = 'a.lua:1', verdict = 'refused' }).location.line, 1)
end

T['check']['--at of another form is refused'] = function()
  local top = project()
  for _, at in ipairs({
    'a.lua', 'a.lua:', ':3', 'a.lua:5-', 'a.lua:-5', 'a.lua:1-2-3', 'a.lua:x', 'a.lua:1,2', 'a.lua:1:', 'a.lua:1.0',
    'a.lua:+1', 'a.lua: 1', 'a.lua:1 ', 'a.lua:0x1', 'a.lua:0', 'a.lua:00', 'a.lua:0-2', 'a.lua:3-2', '', ':', '1',
  }) do
    eq({ at, check(top, { at = at }) }, { at, nil, ('--at %s: it is <path>:<line> or <path>:<first>-<last>, '
      .. 'and the lines count from 1'):format(at) })
  end
end

T['check']['--at past the end is refused'] = function()
  local top = project()
  local huge = ('9'):rep(20)
  for at, count in pairs({
    ['a.lua:4'] = 3, ['a.lua:1-4'] = 3, ['a.lua:5-9'] = 3, ['lua/x.lua:5'] = 4, ['empty.lua:1'] = 0,
    ['a.lua:' .. huge] = 3, ['a.lua:1-' .. huge] = 3, ['a.lua:' .. ('9'):rep(400)] = 3,
  }) do
    eq({ at, check(top, { at = at }) }, { at, nil, ('--at %s: the file has %d lines'):format(at, count) })
  end
end

T['check']['--at on what is not a regular file is refused'] = function()
  local top = project()
  vim.system({ 'mkfifo', top .. '/fifo' }):wait()
  eq({ check(top, { at = 'gone.lua:1' }) }, { nil, ('--at gone.lua:1: %s/gone.lua is missing'):format(top) })
  for _, path in ipairs({ 'lua', 'link.lua', 'link', 'nothing', 'out', 'fifo' }) do
    eq({ path, check(top, { at = path .. ':1' }) },
      { path, nil, ('--at %s:1: %s/%s is not a regular file'):format(path, top, path) })
  end
  local reply, err = check(top, { at = 'a.lua/x:1' })
  eq({ reply, vim.startswith(err, '--at a.lua/x:1: ') }, { nil, true })
end

T['check']['--at outside the repository is refused'] = function()
  local top, other = project()
  for _, path in ipairs({ '/etc/hosts', '../x.lua', 'out/out.lua', other .. '/out.lua' }) do
    eq({ path, check(top, { at = path .. ':1' }) },
      { path, nil, ('--at %s:1 is outside the repository; leave it out'):format(path) })
  end
end

T['check']['--at with anchor-lost is refused, whatever it says'] = function()
  local top = project()
  for _, at in ipairs({ 'a.lua:1', 'gone.lua:1', 'x', '' }) do
    eq({ at, check(top, { verdict = 'anchor-lost', at = at }) },
      { at, nil, 'anchor-lost says that the lines were not found; leave --at out' })
  end
  eq(check(top, { verdict = 'anchor-lost', files = { 'a.lua' } }).files, { 'a.lua' })
end

T['check']['--at in a staged review is on the staged copy'] = function()
  local top = H.repo()
  for _, name in ipairs({ 'short.lua', 'long.lua', 'gone.lua', '1:x.lua' }) do
    H.write(top .. '/' .. name, '1\n2\n3\n')
  end
  vim.uv.fs_symlink('a\nb', top .. '/link.lua')
  H.git(top, 'add', '-A')
  H.write(top .. '/short.lua', '1\n')
  H.write(top .. '/long.lua', '1\n2\n3\n4\n')
  H.write(top .. '/new.lua', '1\n')
  vim.fn.delete(top .. '/gone.lua')
  for _, path in ipairs({ 'short.lua', 'long.lua', 'gone.lua', '1:x.lua', top .. '/long.lua' }) do
    local reply, err = check(top, { at = path .. ':3' }, 'staged')
    eq({ path, err, reply and reply.location },
      { path, nil, located(vim.fs.basename(path), 3, 3, '1\n2\n3\n') })
    eq({ path, check(top, { at = path .. ':4' }, 'staged') },
      { path, nil, ('--at %s:4: the staged copy has 3 lines'):format(path) })
  end
  for _, path in ipairs({ 'new.lua', 'none.lua', './new.lua' }) do
    eq({ path, check(top, { at = path .. ':1' }, 'staged') }, { path, nil, ('--at %s:1: git has no staged copy of it; '
      .. 'stage only the change made for this comment, or leave --at out'):format(path) })
  end
  -- The same checks of the path and the form come first.
  eq({ check(top, { at = '../x:1' }, 'staged') }, { nil, '--at ../x:1 is outside the repository; leave it out' })
  -- The other modes go by the file on disk.
  eq(check(top, { at = 'long.lua:4' }).location, located('long.lua', 4, 4, '1\n2\n3\n4\n'))
  eq(check(top, { at = 'new.lua:1' }, 'branch').location.line, 1)
end

T['check']['--at in a staged review on a file in a conflict is refused'] = function()
  local top = H.repo()
  H.write(top .. '/c.lua', 'base\n')
  local base = H.commit_all(top)
  H.git(top, 'checkout', '-q', '-b', 'side', base)
  H.write(top .. '/c.lua', 'side\n')
  H.commit_all(top)
  H.git(top, 'checkout', '-q', 'main')
  H.write(top .. '/c.lua', 'main\n')
  H.commit_all(top)
  vim.system({ 'git', '-C', top, '-c', 'user.name=Test',
    '-c', 'user.email=test@example.invalid', 'merge', '-q', 'side' }):wait()
  eq(vim.startswith(H.git(top, 'status', '--porcelain', 'c.lua'), 'UU'), true)
  eq({ check(top, { at = 'c.lua:1' }, 'staged') }, { nil, '--at c.lua:1: git has no staged copy of it; '
    .. 'stage only the change made for this comment, or leave --at out' })
end

T['check']['nothing is written'] = function()
  local top = project()
  local before = H.ls(top)
  assert(check(top, { files = { 'gone/a.lua' }, at = 'a.lua:1' }))
  eq(H.ls(top), before)
end

T['write'] = MiniTest.new_set()

local function reply_to(fields)
  return vim.tbl_extend('force', { comment = 'C3', verdict = 'fixed', body = 'Done.', files = {} }, fields or {})
end

T['write']['the file holds the reply'] = function()
  local dir = H.tmpdir()
  local before = os.time()
  eq({ R().write(dir, reply_to({
    body = ' a\0\r\n"b"\255', files = { 'lua/x.lua', 'b.lua' }, location = { path = 'lua/x.lua', line = 41, line_end = 47 },
  })) }, { true })
  eq(H.ls(dir), { 'replies' })
  eq(H.ls(dir .. '/replies'), { 'C3.json' })
  local text = H.read(dir .. '/replies/C3.json')
  eq(text:sub(-2), '}\n')
  local data = vim.json.decode(text)
  local at = data.at
  eq({ at >= os.date('!%Y-%m-%dT%H:%M:%SZ', before), at <= os.date('!%Y-%m-%dT%H:%M:%SZ') }, { true, true })
  eq(data, {
    version = 1, comment = 'C3', verdict = 'fixed', body = ' a\0\r\n"b"\255', files = { 'lua/x.lua', 'b.lua' },
    location = { path = 'lua/x.lua', line = 41, line_end = 47 }, at = at,
  })
end

T['write']['no files is an empty list, and no location is null'] = function()
  local dir = H.tmpdir()
  assert(R().write(dir, reply_to()))
  local text = H.read(dir .. '/replies/C3.json')
  for _, part in ipairs({ '"files":[]', '"location":null' }) do
    eq({ part, text:find(part, 1, true) ~= nil }, { part, true })
  end
end

T['write']['a second reply replaces the first, of that comment alone'] = function()
  local dir = H.tmpdir()
  assert(R().write(dir, reply_to({ files = { 'a.lua' } })))
  assert(R().write(dir, reply_to({ comment = 'C30', body = 'Other.' })))
  assert(R().write(dir, reply_to({ verdict = 'refused', body = 'No.' })))
  local reply = R().load(dir, 'C3')
  eq({ reply.verdict, reply.body, reply.files }, { 'refused', 'No.', {} })
  eq(R().load(dir, 'C30').body, 'Other.')
  eq(H.ls(dir .. '/replies'), { 'C3.json', 'C30.json' })
end

T['write']['nothing is written through a link'] = function()
  local dir, other = H.tmpdir(), H.tmpdir()
  H.write(other .. '/file', 'keep')
  vim.uv.fs_symlink(other, dir .. '/replies')
  eq({ R().write(dir, reply_to()) }, { nil, dir .. '/replies is not a folder' })
  eq(H.ls(other), { 'file' })
  dir = H.tmpdir()
  H.write(dir .. '/replies', 'x')
  eq({ R().write(dir, reply_to()) }, { nil, dir .. '/replies is not a folder' })
  dir = H.tmpdir()
  vim.fn.mkdir(dir .. '/replies')
  vim.uv.fs_symlink(other .. '/file', dir .. '/replies/C3.json')
  eq({ R().write(dir, reply_to()) }, { true })
  eq(vim.uv.fs_lstat(dir .. '/replies/C3.json').type, 'file')
  eq(H.read(other .. '/file'), 'keep')
end

T['write']['a folder that may not be written is an error, and the earlier reply stays'] = function()
  local dir = H.tmpdir()
  assert(R().write(dir, reply_to()))
  vim.fn.setfperm(dir .. '/replies', 'r-x------')
  MiniTest.finally(function() vim.fn.setfperm(dir .. '/replies', 'rwx------') end)
  if vim.uv.getuid() == 0 then MiniTest.skip('root may write any folder') end
  local ok, err = R().write(dir, reply_to({ body = 'New.' }))
  eq({ ok, type(err) }, { nil, 'string' })
  eq(R().load(dir, 'C3').body, 'Done.')
  eq(H.ls(dir .. '/replies'), { 'C3.json' })
  -- No folder of the session.
  ok, err = R().write(dir .. '/none', reply_to())
  eq({ ok, vim.startswith(err, 'ENOENT') }, { nil, true })
end

T['write']['what is written can be read, and its comment is no longer pending'] = function()
  local dir, top = H.tmpdir(), project()
  local batch = require('agent_review.batch')
  H.write(dir .. '/batches/1.json',
    '{"version":1,"comments":[{"id":"C3","kind":"change"},{"id":"C4","kind":"question"}]}')
  assert(require('agent_review.events').append(dir, { type = 'batch', n = 1 }))
  local reply = check(top, { text = 'One.\n\nTwo.\n', files = { './a.lua' }, at = 'a.lua:2-3' })
  assert(R().write(dir, reply))
  local read = R().load(dir, 'C3')
  read.at = nil
  eq(read, {
    version = 1, comment = 'C3', verdict = 'fixed', body = 'One.\n\nTwo.', files = { 'a.lua' },
    location = located('a.lua', 2, 3, '1\n2\n3\n'),
  })
  eq(batch.pending(dir), { { n = 1, ids = { 'C4' }, again = true } })
  -- Neovim follows its location, in the file it counted.
  local anchor = require('agent_review.anchor')
  local comment = vim.tbl_extend('force', anchor.capture({ 'x' }, 1, 1), { path = 'b.lua', side = 'new' })
  local function placed(lines)
    return anchor.place(comment, R().load(dir, 'C3'), function(path) return path == 'a.lua' and lines or { 'x' } end)
  end
  local fields = placed({ '1', '2', '3' })
  eq({ fields.path, fields.line, fields.line_end }, { 'a.lua', 2, 3 })
  eq(placed({ '0', '1', '2', '3' }), {})
end

T['the command'] = MiniTest.new_set()

-- A repository with a session, in which a change, C1, and a question, C2,
-- were sent, and a draft, C3, was not. Returns its top folder, the folder of
-- the session and its id. `top` may be a repository; `args` go to start.
local function reviewed(top, ...)
  local store, batch = require('agent_review.store'), require('agent_review.batch')
  top = top or H.repo()
  H.write(top .. '/a.txt', '1\n2\n3\n')
  H.write(top .. '/b.txt', '1\n')
  H.git(top, 'add', '-A')
  local id = H.run({ H.tool, 'start', ... }, { cwd = top }).stdout:match('^SESSION (%S+)\n')
  local dir = top .. '/.agent-review/' .. id
  for _, kind in ipairs({ 'change', 'question', 'change' }) do
    assert(store.add(dir, {
      kind = kind, side = 'new', path = 'a.txt', line = 1, line_end = 1,
      anchor = { before = {}, lines = { '1' }, after = {} }, body = 'Why?',
    }))
  end
  local session = assert(require('agent_review.session').load(dir))
  assert(batch.write(dir, 1, vim.list_slice(store.load(dir).comments, 1, 2), session))
  assert(store.mark_sent(dir, { 'C1', 'C2' }, 1))
  assert(require('agent_review.events').append(dir, { type = 'batch', n = 1 }))
  return top, dir, id
end

-- Runs reply in `top` with the list `args`, and `text`, or 'Done.', as its
-- input; returns its exit code, its output and its error text.
local function reply(top, args, text)
  local res = H.run(vim.list_extend({ H.tool, 'reply' }, args), { cwd = top, stdin = text or 'Done.\n' })
  return res.code, res.stdout, res.stderr
end

local function replies(dir) return vim.uv.fs_lstat(dir .. '/replies') and H.ls(dir .. '/replies') or {} end

T['the command']['records the reply, wherever the id stands'] = function()
  local top, dir, id = reviewed()
  for n, args in ipairs({
    { 'C1', '--session', id, '--verdict', 'fixed' }, { '--session', id, 'C1', '--verdict', 'fixed' },
    { '--session', id, '--verdict', 'fixed', 'C1' },
  }) do
    eq({ n, reply(top, args, 'Done ' .. n .. '.\n') }, { n, 0, 'REPLIED C1 fixed\n', '' })
    eq({ R().load(dir, 'C1').body, replies(dir) }, { 'Done ' .. n .. '.', { 'C1.json' } })
  end
  eq({ reply(top, { 'C2', '--session', id, '--verdict', 'refused' }) }, { 0, 'REPLIED C2 refused\n', '' })
  eq(require('agent_review.batch').pending(dir), {})
end

T['the command']['--file, given twice, and --at are recorded, from any folder'] = function()
  local top, dir, id = reviewed()
  local args = {
    'C1', '--repo', top, '--session', id, '--verdict', 'fixed', '--file', 'b.txt', '--at', 'a.txt:2-3',
    '--file', top .. '/a.txt',
  }
  eq({ reply(H.tmpdir(), args) }, { 0, 'REPLIED C1 fixed\n', '' })
  local data = R().load(dir, 'C1')
  eq({ data.files, data.location }, { { 'b.txt', 'a.txt' }, located('a.txt', 2, 3, H.read(top .. '/a.txt')) })
end

T['the command']['--at goes by the mode of the session'] = function()
  local top, dir, id = reviewed(nil, '--staged')
  H.write(top .. '/a.txt', '1\n2\n3\n4\n')
  local args = { 'C1', '--session', id, '--verdict', 'fixed' }
  eq({ reply(top, vim.list_extend({ '--at', 'a.txt:4' }, args)) },
    { 1, '', 'agent-review: --at a.txt:4: the staged copy has 3 lines\n' })
  eq(replies(dir), {})
  eq((reply(top, vim.list_extend({ '--at', 'a.txt:3' }, args))), 0)
end

T['the command']['a refused reply writes nothing, and an earlier one stays'] = function()
  local top, dir, id = reviewed()
  local function refused(more, text, message)
    local args = vim.list_extend({ 'C1', '--session', id }, more)
    eq({ reply(top, args, text) }, { 1, '', 'agent-review: ' .. message .. '\n' })
  end
  local function all()
    refused({ '--verdict', 'done' }, nil, 'C1 takes the verdict fixed, answered, refused or anchor-lost')
    refused({ '--verdict', 'fixed' }, ' \n', 'the reply has no text; it comes on standard input')
    refused({ '--verdict', 'fixed', '--file', 'a.txt', '--file', '../x' }, nil,
      '--file ../x is outside the repository; name it in the text instead')
    refused({ '--verdict', 'fixed', '--at', 'a.txt:4' }, nil, '--at a.txt:4: the file has 3 lines')
  end
  all()
  eq(replies(dir), {})
  eq((reply(top, { 'C1', '--session', id, '--verdict', 'fixed' })), 0)
  local before = H.read(dir .. '/replies/C1.json')
  all()
  eq({ H.read(dir .. '/replies/C1.json'), replies(dir) }, { before, { 'C1.json' } })
end

T['the command']['a question that starts a thread takes fixed, and a change takes answered'] = function()
  local top, dir, id = reviewed()
  eq({ reply(top, { 'C2', '--session', id, '--verdict', 'fixed', '--file', 'a.txt' }) }, { 0, 'REPLIED C2 fixed\n', '' })
  eq({ reply(top, { 'C1', '--session', id, '--verdict', 'answered' }) }, { 0, 'REPLIED C1 answered\n', '' })
  local function stored(name)
    local data = vim.json.decode(H.read(dir .. '/replies/' .. name .. '.json'))
    return { data.verdict, data.files }
  end
  eq({ stored('C2'), stored('C1') }, { { 'fixed', { 'a.txt' } }, { 'answered', {} } })
end

T['the command']['a comment that was not sent is refused'] = function()
  local top, dir, id = reviewed()
  for _, comment in ipairs({ 'C3', 'C9', 'c1', '../x', 'C1/../C1' }) do
    eq({ reply(top, { comment, '--session', id, '--verdict', 'fixed' }) },
      { 1, '', ('agent-review: no comment %s was sent in this review\n'):format(comment) })
  end
  -- That is said before the text is looked at.
  eq({ reply(top, { 'C9', '--session', id, '--verdict', 'fixed' }, '') },
    { 1, '', 'agent-review: no comment C9 was sent in this review\n' })
  eq(replies(dir), {})
end

T['the command']['bad arguments exit 1 with the usage'] = function()
  local top, dir, id = reviewed()
  for message, args in pairs({
    ['needs a comment id'] = { '--session', id, '--verdict', 'fixed' },
    ["unknown argument 'C2'"] = { 'C1', '--session', id, 'C2', '--verdict', 'fixed' },
    ["unknown argument ''"] = { '', '--session', id, '--verdict', 'fixed' },
    ['needs --session'] = { 'C1', '--verdict', 'fixed' },
    ['needs --verdict'] = { 'C1', '--session', id },
    ["unknown argument '--body'"] = { 'C1', '--session', id, '--verdict', 'fixed', '--body', 'x' },
    ["unknown argument '-'"] = { '-', '--session', id, '--verdict', 'fixed' },
    ['--file needs a value'] = { 'C1', '--session', id, '--verdict', 'fixed', '--file', '-x.lua' },
    ['--at needs a value'] = { 'C1', '--session', id, '--verdict', 'fixed', '--at' },
    ['--at is given twice'] = { 'C1', '--session', id, '--verdict', 'fixed', '--at', 'a.txt:1', '--at', 'b.txt:1' },
    ['--verdict is given twice'] = { 'C1', '--session', id, '--verdict', 'fixed', '--verdict', 'refused' },
    ['--session is given twice'] = { 'C1', '--session', id, '--verdict', 'fixed', '--session', id },
    ['--repo is given twice'] = { 'C1', '--session', id, '--verdict', 'fixed', '--repo', '.', '--repo', '.' },
  }) do
    local code, out, err = reply(top, args)
    eq({ message, code, out, vim.startswith(err, ('agent-review: reply: %s\nusage: agent-review'):format(message)) },
      { message, 1, '', true })
    eq({ err:find('\n       agent-review reply <comment id> --session <id> ', 1, true) ~= nil }, { true })
  end
  eq(replies(dir), {})
end

T['the command']['a session that is not there, and no repository, are errors'] = function()
  local top = reviewed()
  eq({ reply(top, { 'C1', '--session', '20200101-000000', '--verdict', 'fixed' }) },
    { 1, '', "agent-review: no review session '20200101-000000' in " .. top .. '\n' })
  local code, out, err = reply(H.tmpdir(), { 'C1', '--session', '20200101-000000', '--verdict', 'fixed' })
  eq({ code, out, vim.startswith(err, 'agent-review: git cannot use .: ') }, { 1, '', true })
end

T['the command']['a damaged file is an error that names it'] = function()
  local top, dir, id = reviewed()
  local args = { 'C1', '--session', id, '--verdict', 'fixed' }
  local batch = H.read(dir .. '/batches/1.json')
  H.write(dir .. '/batches/1.json', 'x')
  eq({ reply(top, args) },
    { 1, '', 'agent-review: ' .. dir .. '/batches/1.json is damaged: not a JSON object with a version\n' })
  H.write(dir .. '/batches/1.json', batch)
  H.write(dir .. '/events.jsonl', 'x\n')
  eq({ reply(top, args) }, { 1, '', 'agent-review: ' .. dir .. '/events.jsonl is damaged: line 1 is not an event\n' })
  eq(replies(dir), {})
end

T['the command']['session.json is needed for --at alone'] = function()
  local top, dir, id = reviewed()
  H.write(dir .. '/session.json', '{"version":99}')
  local args = { 'C1', '--session', id, '--verdict', 'fixed' }
  local code, out, err = reply(top, vim.list_extend({ '--at', 'a.txt:1' }, args))
  eq({ code, out, vim.startswith(err, 'agent-review: ' .. dir .. '/session.json was written by a newer ') },
    { 1, '', true })
  eq(replies(dir), {})
  eq({ reply(top, args) }, { 0, 'REPLIED C1 fixed\n', '' })
end

T['the command']['a reply to a finished review says so, with the final comment\'s file when there is one'] =
  MiniTest.new_set({ parametrize = { { true }, { false } } })
T['the command']['a reply to a finished review says so, with the final comment\'s file when there is one']['final'] = function(final)
  local top, dir, id = reviewed()
  eq({ reply(top, { 'C1', '--session', id, '--verdict', 'fixed' }) }, { 0, 'REPLIED C1 fixed\n', '' })
  assert(require('agent_review.send').finish(dir, assert(require('agent_review.session').load(dir)), 'drop', nil,
    final and 'commit' or nil))
  local told = 'FINISHED\n' .. (final and 'FILE ' .. dir .. '/final.md\n' or '')
  eq({ reply(top, { 'C2', '--session', id, '--verdict', 'answered' }) }, { 0, 'REPLIED C2 answered\n' .. told, '' })
  eq(replies(dir), { 'C1.json', 'C2.json' })
end

T['the command']['FINISHED, then wait: the batch the finish sent comes before the finish'] = function()
  local top, dir, id = reviewed()
  assert(require('agent_review.send').finish(dir, assert(require('agent_review.session').load(dir)), 'send', nil, 'commit'))
  local function wait() return H.run({ H.tool, 'wait', '--session', id, '--timeout', '0' }, { cwd = top }).stdout end
  local told = 'FINISHED\nFILE ' .. dir .. '/final.md\n'
  eq({ reply(top, { 'C1', '--session', id, '--verdict', 'fixed' }) }, { 0, 'REPLIED C1 fixed\n' .. told, '' })
  reply(top, { 'C2', '--session', id, '--verdict', 'answered' })
  eq(wait(), 'EVENT batch 2\nFILE ' .. dir .. '/batches/2.md\nCOMMENTS C3\n')
  reply(top, { 'C3', '--session', id, '--verdict', 'fixed' })
  eq(wait(), 'EVENT finish\nFILE ' .. dir .. '/final.md\n')
end

T['the command']['guard: a replaced review takes a reply'] = function()
  local top, dir, id = reviewed()
  assert(require('agent_review.events').append(dir, { type = 'finish' }))
  assert(require('agent_review.session').close(dir))
  eq({ reply(top, { 'C2', '--session', id, '--verdict', 'answered' }) }, { 0, 'REPLIED C2 answered\n', '' })
end

T['the command']['a reply that cannot be written is an error'] = function()
  local top, dir, id = reviewed()
  H.write(dir .. '/replies', 'x')
  eq({ reply(top, { 'C1', '--session', id, '--verdict', 'fixed' }) },
    { 1, '', 'agent-review: ' .. dir .. '/replies is not a folder\n' })
end

T['the command']['the text arrives whole'] = function()
  local top, dir, id = reviewed()
  local line = '\tcaf\195\169 \255 $x `y` \\n \'"\r\n'
  local text = line:rep(math.ceil(100000 / #line))
  local body = text:sub(1, -3)
  local args = { 'C1', '--session', id, '--verdict', 'fixed' }
  eq((reply(top, args, text)), 0)
  eq(R().load(dir, 'C1').body == body, true)
  H.write(dir .. '/replies/C1.json', 'x')
  local script = ('"$0" "$@" <<\'END\'\n%sEND\n'):format(text)
  local res = H.run(vim.list_extend({ 'sh', '-c', script, H.tool, 'reply' }, args), { cwd = top })
  eq({ res.code, res.stdout, res.stderr }, { 0, 'REPLIED C1 fixed\n', '' })
  eq(R().load(dir, 'C1').body == body, true)
end

T['the command']['no input, and one that cannot be read, are refused'] = function()
  local top, dir, id = reviewed()
  for from, message in pairs({
    ['</dev/null'] = '^agent%-review: the reply has no text; it comes on standard input\n$',
    ['<&-'] = '^agent%-review: the text of the reply comes on standard input: [^\n]+\n$',
    ['</'] = '^agent%-review: the text of the reply comes on standard input: [^\n]+\n$',
  }) do
    local script = '"$0" reply C1 --session "$1" --verdict fixed ' .. from
    local res = H.run({ 'sh', '-c', script, H.tool, id }, { cwd = top })
    eq({ from, res.code, res.stdout, res.stderr:find(message) ~= nil }, { from, 1, '', true })
  end
  eq(replies(dir), {})
end

T['the command']['a terminal as input is refused at once'] = function()
  local top, dir, id = reviewed()
  local out = ''
  local job = vim.fn.jobstart({ H.tool, 'reply', 'C1', '--session', id, '--verdict', 'fixed' }, {
    cwd = top, env = H.env(), clear_env = true, pty = true, width = 200, height = 50,
    on_stdout = function(_, data) out = out .. table.concat(data, '\n') end,
  })
  local code = vim.fn.jobwait({ job }, 10000)[1]
  if code == -1 then vim.fn.jobstop(job) end
  eq({ code, vim.trim((out:gsub('\r', ''))) }, { 1, 'agent-review: the text of the reply comes on standard input' })
  eq(replies(dir), {})
end

T['the command']['a signal while the text arrives leaves no half reply'] = function()
  local top, dir, id = reviewed()
  for _, name in ipairs({ 'sigterm', 'sighup', 'sigint' }) do
    local process = vim.system({ H.tool, 'reply', 'C1', '--session', id, '--verdict', 'fixed' }, {
      cwd = top, stdin = true, text = true, clear_env = true, timeout = 10000,
      env = require('agent_review.process_env').exact(H.env()),
    })
    process:write('Half a sent')
    vim.wait(400) -- until it reads
    process:kill(name)
    vim.wait(50)
    process:write(nil)
    local res = process:wait()
    eq({ name, res.code ~= 0 or res.signal ~= 0, res.stdout, replies(dir) }, { name, true, '', {} })
  end
end

T['the command']['the reply example of a batch runs as printed, from any folder'] = function()
  local top = vim.uv.fs_realpath(H.tmpdir()) .. "/it's a"
  assert(vim.uv.fs_rename(H.repo(), top))
  for _, mode in ipairs({ 'worktree', 'staged' }) do
    local _, dir = reviewed(top, '--replace', mode == 'staged' and '--staged' or nil)
    local example = H.read(dir .. '/batches/1.md'):match('\n```sh\n(%S+ reply .-\n)```\n')
    -- The tool the review was started with, by its path.
    eq(vim.startswith(example, "'" .. H.tool .. "' reply "), true)
    for blank, value in pairs({
      ['<id>'] = 'C1', ['<verdict>'] = 'fixed', ['<path you changed>'] = 'a.txt',
      ['<path>:<first>-<last>'] = 'a.txt:2-3',
    }) do
      local from, to = example:find(blank, 1, true)
      example = example:sub(1, from - 1) .. value .. example:sub(to + 1)
    end
    eq(example:find('<[a-z]'), nil)
    local res = H.run({ 'sh', '-c', example },
      { cwd = H.tmpdir(), env = H.env({ PATH = H.root .. '/bin:' .. vim.env.PATH }) })
    eq({ mode, res.code, res.stdout, res.stderr }, { mode, 0, 'REPLIED C1 fixed\n', '' })
    local data = R().load(dir, 'C1')
    eq({ data.body, data.files, data.location },
      { 'What you did, or the answer.', { 'a.txt' }, located('a.txt', 2, 3, H.read(top .. '/a.txt')) })
  end
end

T['load gives a list of names, whatever a file written by hand holds in files'] = MiniTest.new_set({
  parametrize = { { '"a.lua"', {} }, { '3', {} }, { '[{}, true, "a.lua"]', { 'a.lua' } }, { '{"a": "a.lua"}', {} } },
})
T['load gives a list of names, whatever a file written by hand holds in files']['as'] = function(files, names)
  local dir = H.tmpdir()
  H.write(dir .. '/replies/C1.json', '{"version":1,"verdict":"fixed","body":"Done.","files":' .. files .. '}')
  eq(assert(require('agent_review.reply').load(dir, 'C1')).files, names)
end

return T
