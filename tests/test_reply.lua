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

T['load: the reply to a comment'] = function()
  local dir = dir_with('{"version":1,"comment":"C1","verdict":"fixed","body":"done","location":null}')
  eq({ R().load(dir, 'C1') }, { { version = 1, comment = 'C1', verdict = 'fixed', body = 'done' } })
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

return T
