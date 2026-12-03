local M = {}
local bindings = require('terms.bindings')

M.defaults = {
  shell = nil,
  picker = 'auto',
  keys = {
    n = { hide = { '<Esc>', 'q' }, next = 'tn', prev = 'tp' },
    t = { hide = '<Esc>', normal = '<C-q>' },
  },
  manager = {
    keys = {
      down = { 'j', '<Down>' }, up = { 'k', '<Up>' }, close = { 'q', '<Esc>' },
      open = '<CR>', new = 'a', rename = 'r', details = 'i', terminate = 'd',
      restart = 's', confirm = 'y', cancel = 'n',
    },
  },
  picker_keys = {
    cancel = '<Esc>', new = '<C-a>', rename = '<C-r>', terminate = '<C-x>', restart = '<C-s>',
  },
  window = {
    width = 0.80,
    height = 0.65,
    border = 'rounded',
    backdrop = { enabled = true, blend = 40 },
  },
}

M.options = vim.deepcopy(M.defaults)

function M.validate(opts)
  local options = vim.tbl_deep_extend('force', vim.deepcopy(M.defaults), opts or {})
  assert(type(options.keys) == 'table', 'terms: keys must be a table')
  for mode, actions in pairs(options.keys) do
    assert(M.defaults.keys[mode], 'terms: keys supports n/t action tables')
    bindings.validate(actions, M.defaults.keys[mode], 'terms: keys.' .. mode)
  end
  assert(type(options.manager) == 'table', 'terms: manager must be a table')
  bindings.validate(options.manager.keys, M.defaults.manager.keys, 'terms: manager.keys')
  bindings.validate(options.picker_keys, M.defaults.picker_keys, 'terms: picker_keys')
  for _, key in ipairs({ 'width', 'height' }) do
    local value = options.window[key]
    assert(type(value) == 'number' and value > 0 and value <= 1,
      'terms: window.' .. key .. ' must be a fraction in (0, 1]')
  end
  assert(type(options.window.backdrop.enabled) == 'boolean', 'terms: backdrop.enabled must be boolean')
  local blend = options.window.backdrop.blend
  assert(type(blend) == 'number' and blend >= 0 and blend <= 100,
    'terms: backdrop.blend must be between 0 and 100')
  assert(vim.tbl_contains({ 'auto', 'snacks', 'builtin' }, options.picker),
    'terms: picker must be auto, snacks, or builtin')
  if options.shell ~= nil then
    assert(type(options.shell) == 'string' or (type(options.shell) == 'table'
      and vim.islist(options.shell) and #options.shell > 0), 'terms: shell must be an executable or argv list')
    if type(options.shell) == 'table' then
      for _, arg in ipairs(options.shell) do assert(type(arg) == 'string', 'terms: shell arguments must be strings') end
    end
  end
  return options
end

function M.setup(opts)
  M.options = M.validate(opts)
  return M.options
end

function M.shell(override)
  local shell = override or M.options.shell
  if shell == nil then
    local candidates = vim.fn.has('win32') == 1
      and { 'pwsh.exe', 'powershell.exe', 'cmd.exe' }
      or { vim.env.SHELL or '', '/bin/sh' }
    for _, candidate in ipairs(candidates) do
      if candidate ~= '' and vim.fn.executable(candidate) == 1 then
        shell = vim.fn.exepath(candidate)
        break
      end
    end
  end
  local argv = type(shell) == 'string' and { shell } or vim.deepcopy(shell)
  if not argv or not argv[1] or vim.fn.executable(argv[1]) ~= 1 then
    return nil, 'Shell is not executable: ' .. tostring(argv and argv[1] or 'auto detection failed')
  end
  return argv
end

function M.path(path)
  return vim.fs.normalize(vim.uv.fs_realpath(path) or vim.fn.fnamemodify(path, ':p'))
end

function M.project(cwd)
  local root = M.path(vim.fs.root(cwd, '.git') or cwd)
  local key = vim.fn.has('win32') == 1 and root:lower() or root
  return key, root
end

return M
