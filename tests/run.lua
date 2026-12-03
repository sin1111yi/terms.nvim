-- Run from any directory:
-- nvim --headless -u NONE -i NONE -n -l local/terms.nvim/tests/run.lua
local plugin = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h')
vim.opt.rtp:prepend(plugin)
-- NUI is loaded by lazy.nvim in normal use; tests also accept another checkout.
vim.opt.rtp:prepend(vim.env.TERMS_NUI_PATH or (vim.fn.stdpath('data') .. '/lazy/nui.nvim'))
local core = require('terms')
local view = require('terms.view')
local config = require('terms.config')
local root = vim.fn.tempname()
vim.fn.mkdir(root, 'p')
local is_windows = vim.fn.has('win32') == 1
local child = is_windows and { 'powershell.exe', '-NoLogo', '-NoProfile', '-NonInteractive', '-Command',
  "Write-Output 'terms-ready'; Start-Sleep -Seconds 120" }
  or { '/bin/sh', '-c', 'echo terms-ready; sleep 120' }
local a, b = root .. '/project A', root .. '/project B'
vim.fn.mkdir(a .. '/.git', 'p')
vim.fn.mkdir(a .. '/src', 'p')
vim.fn.mkdir(b, 'p')
vim.fn.chdir(a)
vim.o.columns, vim.o.lines = 120, 40
local editor = vim.api.nvim_get_current_win()
local editor_buf = vim.api.nvim_get_current_buf()
vim.api.nvim_buf_set_lines(editor_buf, 0, -1, false, { 'unsaved editor text' })
local notices = {}
vim.notify = function(msg, level) notices[#notices + 1] = { msg, level } end
local select = vim.ui.select
local passed, failed = 0, 0
local failures = {}

local function check(name, fn)
  local ok, err = xpcall(fn, debug.traceback)
  if ok then passed = passed + 1
  else failed = failed + 1; failures[#failures + 1] = 'FAIL ' .. name .. '\n' .. tostring(err) end
end

local function running(term)
  return term.job and vim.fn.jobwait({ term.job }, 0)[1] == -1
end

local function windows()
  local count = 0
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    if vim.w[win].terms_role then count = count + 1 end
  end
  return count
end

local function terminate(id, answer)
  core.kill(id)
  local manager = require('terms.manager').current
  assert(manager and manager.pending == id, 'termination must ask for its specific target')
  local key = answer == 2 and 'n' or 'y'
  vim.api.nvim_buf_call(manager.buf, function()
    vim.fn.maparg(key, 'n', false, true).callback()
  end)
  manager.close(true)
end

check('OS shell detection and explicit override validation', function()
  core.setup()
  local argv = assert(config.shell())
  assert(vim.fn.executable(argv[1]) == 1)
  local invalid, err = config.shell({ root .. '/missing-shell' })
  assert(not invalid and err:find('not executable', 1, true))
  assert(not pcall(core.setup, { window = { width = 80 } }))
end)

check('real default shell survives hiding and reopening', function()
  core.setup()
  local term = assert(core.new())
  assert(running(term))
  local job, buf = term.job, term.buf
  core.hide()
  assert(not view.visible and windows() == 0)
  assert(vim.api.nvim_get_current_win() == editor)
  assert(running(term))
  core.show(term.id)
  assert(term.job == job and term.buf == buf and running(term))
  terminate(term.id)
  assert(#core.list() == 0 and windows() == 0)
end)

local first, second, third
check('multiple independent terminals preserve project and creation cwd', function()
  core.setup({ shell = child })
  first = assert(core.new({ name = 'server' }))
  vim.fn.chdir(a .. '/src')
  second = assert(core.new({ name = 'build' }))
  third = assert(core.new({ name = 'tests' }))
  assert(#core.list() == 3 and first.job ~= second.job and second.job ~= third.job)
  assert(config.path(first.cwd) == config.path(a))
  assert(config.path(second.cwd) == config.path(a .. '/src'))
  assert(running(first) and running(second) and running(third))
  assert(not vim.bo[first.buf].buflisted and vim.bo[first.buf].buftype == 'terminal')
end)

check('multiple processes share one NUI terminal and independent title', function()
  assert(windows() == 3, 'expected one terminal, one title and one backdrop regardless of process count')
  local focusable, titles = 0, 0
  for win, info in pairs(view.windows) do
    local card = vim.api.nvim_win_get_config(win)
    assert(info.popup and info.popup.winid == win, 'every window must be owned by NUI')
    assert(info.role ~= 'layer' and info.role ~= 'mask', 'stacking must not create background cards')
    if info.role == 'active' then
      assert(not card.title and not card.footer, 'terminal borders must not display titles or bottom hints')
    elseif info.role == 'title' then
      titles = titles + 1
      local parent = vim.api.nvim_win_get_config(info.parent)
      assert(card.height == 1 and card.row == parent.row - 1 and card.col == parent.col)
      assert(card.width == parent.width + 2 and card.zindex > parent.zindex)
      assert(vim.bo[info.buf].filetype == 'terms_title')
      local text = table.concat(vim.api.nvim_buf_get_lines(info.buf, 0, -1, false))
      assert(text ~= '' and not text:find('Esc hide', 1, true))
    end
    if card.focusable then
      focusable = focusable + 1
      assert(info.role == 'active')
    end
  end
  assert(focusable == 1 and titles == 1)
  assert(vim.api.nvim_win_get_buf(view.active_win) == third.buf)
  local previous = vim.api.nvim_buf_call(third.buf, function()
    local map = vim.fn.maparg('tp', 'n', false, true)
    assert(map.buffer == 1)
    return map.callback
  end)
  previous(); assert(vim.api.nvim_win_get_buf(view.active_win) == second.buf)
  local following = vim.api.nvim_buf_call(second.buf, function()
    local map = vim.fn.maparg('tn', 'n', false, true)
    assert(map.buffer == 1)
    return map.callback
  end)
  following(); assert(vim.api.nvim_win_get_buf(view.active_win) == third.buf)
end)

check('Esc unmounts NUI windows and leaves all processes alive', function()
  vim.api.nvim_buf_call(third.buf, function()
    local normal = vim.fn.maparg('<C-q>', 't', false, true)
    assert(normal.buffer == 1 and normal.rhs == '<C-\\><C-n>')
    local map = vim.fn.maparg('<Esc>', 't', false, true)
    assert(map.buffer == 1 and type(map.callback) == 'function')
    map.callback()
  end)
  assert(windows() == 0 and not view.visible)
  assert(running(first) and running(second) and running(third))
  assert(vim.api.nvim_win_is_valid(editor))
  assert(vim.api.nvim_buf_get_lines(editor_buf, 0, -1, false)[1] == 'unsaved editor text')
end)

check('optional backdrop never exposes inactive terminal buffers', function()
  core.setup({ shell = child })
  core.show(third.id)
  assert(windows() == 3)
  core.setup({ shell = child, window = { backdrop = { enabled = false } } })
  assert(windows() == 2)
  assert(#vim.fn.win_findbuf(first.buf) == 0 and #vim.fn.win_findbuf(second.buf) == 0)
  core.setup({ shell = child, window = { backdrop = { enabled = true } } })
  assert(windows() == 3)
end)

check('percentage sizes clamp to small screens and recenter on resize', function()
  core.setup({ shell = child })
  vim.o.columns, vim.o.lines = 70, 18
  vim.api.nvim_exec_autocmds('VimResized', {})
  local cfg = vim.api.nvim_win_get_config(view.active_win)
  assert(cfg.col >= 0 and cfg.row >= 0)
  assert(cfg.col + cfg.width + 2 <= vim.o.columns)
  assert(cfg.row + cfg.height + 2 <= vim.o.lines)
  vim.o.columns, vim.o.lines = 120, 40
  vim.api.nvim_exec_autocmds('VimResized', {})
  cfg = vim.api.nvim_win_get_config(view.active_win)
  assert(cfg.width == math.floor(120 * 0.8))
end)

check('closing a window externally unmounts all related NUI popups', function()
  vim.api.nvim_win_close(view.active_win, true)
  assert(vim.wait(1000, function() return windows() == 0 end))
  assert(running(first) and running(second))
  core.show(first.id)
  local title_win, title_buf
  for win, info in pairs(view.windows) do
    if info.role == 'title' and info.parent == view.active_win then title_win, title_buf = win, info.buf end
  end
  assert(title_win)
  vim.api.nvim_win_close(title_win, true)
  assert(vim.wait(1000, function() return windows() == 0 end))
  assert(not vim.api.nvim_buf_is_valid(title_buf) and running(first))
  core.show(first.id)
end)

check('project switch hides overlays and remembers each active terminal', function()
  vim.fn.chdir(b)
  assert(not view.visible and #core.list() == 0)
  local other = assert(core.new({ name = 'other project' }))
  assert(other.id == 1 and #core.list() == 1)
  vim.fn.chdir(a)
  assert(not view.visible and #core.list() == 3)
  core.show()
  assert(vim.api.nvim_win_get_buf(view.active_win) == first.buf)
  assert(running(other))
end)

check('builtin picker cancel restores the terminal and selection opens the target', function()
  core.setup({ shell = child, picker = 'builtin' })
  vim.ui.select = function(items, _, cb) assert(#items == 4); cb(nil) end
  core.pick()
  assert(view.visible and vim.api.nvim_win_get_buf(view.active_win) == first.buf)
  vim.ui.select = function(items, _, cb) cb(items[3], 3) end
  core.pick()
  assert(vim.api.nvim_win_get_buf(view.active_win) == second.buf)
  vim.ui.select = select
end)

check('rename changes the title without replacing the process', function()
  local input = vim.ui.input
  vim.ui.input = function(_, cb) cb('renamed build') end
  local job = second.job
  core.rename(second.id)
  vim.ui.input = input
  assert(second.name == 'renamed build' and second.job == job)
end)

check('termination cancellation preserves processes; confirmation removes only one', function()
  terminate(second.id, 2)
  assert(running(second) and #core.list() == 3)
  terminate(second.id, 1)
  assert(not vim.api.nvim_buf_is_valid(second.buf) and #core.list() == 2)
  assert(running(first) and running(third))
end)

check('exited shells retain output and support explicit restart', function()
  core.setup({ shell = is_windows and { 'cmd.exe', '/d', '/c', 'echo completed-output' }
    or { '/bin/sh', '-c', 'echo completed-output' } })
  local term = assert(core.new())
  assert(vim.wait(5000, function() return term.status == 'exited' end))
  assert(term.exit_code == 0 and vim.api.nvim_buf_is_valid(term.buf))
  assert(vim.api.nvim_buf_line_count(term.buf) > 0)
  local oldbuf = term.buf
  core.setup({ shell = child })
  core.restart(term.id)
  assert(term.buf ~= oldbuf and running(term))
  assert(not vim.api.nvim_buf_is_valid(oldbuf))
end)

check('failed shell creation leaves no windows or terminal entry', function()
  core.hide()
  local count = #core.list()
  local term = core.new({ shell = { root .. '/invalid.exe' } })
  assert(term == nil and windows() == 0 and #core.list() == count)
end)

check('terminal buffers replaced by another buffer do not leave a backdrop', function()
  core.show(first.id)
  vim.api.nvim_win_set_buf(view.active_win, editor_buf)
  assert(vim.wait(1000, function() return windows() == 0 end))
  assert(running(first))
end)

local function manager_key(manager, key)
  local action = vim.api.nvim_buf_call(manager.buf, function()
    return vim.fn.maparg(key, 'n', false, true).callback
  end)
  assert(type(action) == 'function', 'manager key is not mapped: ' .. key)
  action()
end

check('tn/tp are terminal-local and old navigation/termination shortcuts are removed', function()
  core.show(first.id)
  vim.api.nvim_buf_call(first.buf, function()
    for _, key in ipairs({ 'tn', 'tp' }) do assert(vim.fn.maparg(key, 'n', false, true).buffer == 1) end
    for _, key in ipairs({ 'h', 'l', 'tx', '<leader>tx', 'xx', 'nn', 'pp' }) do
      assert(vim.tbl_isempty(vim.fn.maparg(key, 'n', false, true)))
    end
  end)
  vim.api.nvim_buf_call(editor_buf, function()
    for _, key in ipairs({ 'tn', 'tp', 'tx', 'xx' }) do assert(vim.tbl_isempty(vim.fn.maparg(key, 'n', false, true))) end
  end)
  assert(running(first))
end)

check('termination Ex command and completion entry have been removed', function()
  dofile(plugin .. '/plugin/terms.lua')
  local before = #core.list()
  vim.cmd('Terms kill')
  assert(#core.list() == before and require('terms.manager').current == nil)
  assert(not vim.tbl_contains(vim.fn.getcompletion('Terms k', 'cmdline'), 'kill'))
end)

check('manager confirmation pins the selected terminal and Escape cancels safely', function()
  core.show(first.id)
  local manager = core.kill(first.id)
  assert(manager.pending == first.id and not view.visible)
  assert(manager.popup.winid == manager.win)
  local border = table.concat(vim.api.nvim_buf_get_lines(manager.popup.border.bufnr, 0, -1, false), '\n')
  assert(border:find('<CR>', 1, true))
  manager_key(manager, 'j')
  assert(manager.pending == first.id and manager.selected == first.id)
  manager_key(manager, '<Esc>')
  assert(manager.pending == nil and running(first))
  assert(vim.api.nvim_win_is_valid(manager.win))
  manager_key(manager, 'q')
  assert(require('terms.manager').current == nil)
  assert(view.visible and vim.api.nvim_win_get_buf(view.active_win) == first.buf)
end)

check('manager d requests confirmation and Enter terminates only its target', function()
  local disposable = assert(core.new({ name = 'disposable' }))
  local manager = core.manage()
  local count = #core.list()
  manager_key(manager, 'd')
  assert(manager.pending == disposable.id and running(disposable))
  manager_key(manager, '<CR>')
  assert(manager.pending == nil and #core.list() == count - 1)
  assert(not vim.api.nvim_buf_is_valid(disposable.buf))
  assert(manager.message:find(tostring(disposable.id), 1, true))
  assert(running(first) and running(third))
  manager.close(true)
end)

check('manager uses Wokamark-style navigation, details and d to close', function()
  local manager = core.manage()
  assert(vim.api.nvim_buf_call(manager.buf, function()
    return vim.tbl_isempty(vim.fn.maparg('xx', 'n', false, true))
  end))
  manager_key(manager, 'i')
  assert(manager.details)
  local text = table.concat(vim.api.nvim_buf_get_lines(manager.buf, 0, -1, false), '\n')
  assert(text:find('Launch directory', 1, true) and text:find('i details', 1, true))
  manager_key(manager, 'q')
  assert(require('terms.manager').current == nil)
end)

check('manager add creates a terminal and open restores the selected shell', function()
  local before = #core.list()
  local manager = core.manage()
  manager_key(manager, 'a')
  assert(#core.list() == before + 1 and require('terms.manager').current == nil)
  manager = core.manage()
  manager_key(manager, 'k')
  local target = manager.selected
  manager_key(manager, '<CR>')
  local active
  for _, term in ipairs(core.list()) do if term.current then active = term.id end end
  assert(active == target and view.visible)
end)

check('closing the manager externally does not terminate shells or strand its window', function()
  local manager = core.manage()
  vim.api.nvim_win_close(manager.win, true)
  assert(vim.wait(1000, function() return require('terms.manager').current == nil end))
  assert(running(first) and running(third))
end)

local function buffer_map(buf, mode, key)
  local code = vim.api.nvim_replace_termcodes(key, true, true, true)
  for _, map in ipairs(vim.api.nvim_buf_get_keymap(buf, mode)) do
    if vim.api.nvim_replace_termcodes(map.lhs, true, true, true) == code then return map end
  end
end

check('terminal mappings support remapping, key lists and per-mode disabling on existing buffers', function()
  core.setup({ shell = child, keys = {
    n = { hide = 'Z', next = { '<Tab>', 'gn' }, prev = 'gp' },
    t = { hide = false, normal = '<C-g>' },
  } })
  for _, project in pairs(core.projects) do
    for _, term in ipairs(project.terms) do
      for _, key in ipairs({ 'q', '<Esc>', 'tn', 'tp' }) do assert(not buffer_map(term.buf, 'n', key)) end
      assert(not buffer_map(term.buf, 't', '<Esc>') and not buffer_map(term.buf, 't', '<C-q>'))
      assert(vim.api.nvim_replace_termcodes(buffer_map(term.buf, 't', '<C-g>').rhs, true, true, true)
        == vim.api.nvim_replace_termcodes('<C-\\><C-n>', true, true, true))
      assert(buffer_map(term.buf, 'n', '<Tab>').callback == core.next)
    end
  end
  assert(not buffer_map(editor_buf, 'n', 'gn') and not buffer_map(editor_buf, 't', '<C-g>'))
  core.show(first.id)
  buffer_map(first.buf, 'n', 'gn').callback()
  assert(vim.api.nvim_win_get_buf(view.active_win) ~= first.buf)
  buffer_map(vim.api.nvim_win_get_buf(view.active_win), 'n', 'gp').callback()
  assert(vim.api.nvim_win_get_buf(view.active_win) == first.buf)
  buffer_map(first.buf, 'n', 'Z').callback()
  assert(not view.visible and running(first))
end)

check('new and restarted terminal buffers inherit configured keys', function()
  local term = assert(core.new({ shell = is_windows and { 'cmd.exe', '/d', '/c', 'echo keymap-test' }
    or { '/bin/sh', '-c', 'echo keymap-test' } }))
  assert(buffer_map(term.buf, 'n', 'gn').callback == core.next)
  assert(not buffer_map(term.buf, 't', '<Esc>'))
  assert(vim.wait(5000, function() return term.status == 'exited' end))
  local old = term.buf
  assert(core.restart(term.id))
  assert(term.buf ~= old and buffer_map(term.buf, 'n', 'Z').callback == core.hide)
  assert(buffer_map(term.buf, 't', '<C-g>') and not buffer_map(term.buf, 't', '<C-q>'))
  terminate(term.id)
end)

check('disabling mappings removes old bindings, preserves user replacements and restores defaults', function()
  local custom = function() end
  vim.keymap.set('n', 'Z', custom, { buffer = first.buf })
  core.setup({ shell = child, keys = {
    n = { hide = false, next = false, prev = false }, t = { hide = false, normal = false },
  } })
  assert(buffer_map(first.buf, 'n', 'Z').callback == custom)
  assert(not buffer_map(first.buf, 'n', 'gn') and not buffer_map(first.buf, 'n', '<Tab>'))
  assert(not buffer_map(first.buf, 't', '<C-g>') and not buffer_map(third.buf, 'n', 'Z'))
  vim.keymap.del('n', 'Z', { buffer = first.buf })
  core.setup({ shell = child })
  assert(buffer_map(first.buf, 'n', 'tn').callback == core.next)
  assert(buffer_map(first.buf, 'n', 'q').callback == core.hide)
  assert(buffer_map(first.buf, 't', '<C-q>') and not buffer_map(first.buf, 't', '<C-g>'))
end)

check('invalid key configurations fail without changing active options', function()
  local previous = config.options
  for _, keys in ipairs({
    { n = { next = true } }, { n = { next = '' } }, { n = { next = { 12 } } },
    { n = { next = 'q' } }, { n = { unknown = 'x' } }, { i = { hide = 'x' } },
  }) do
    local ok, err = pcall(core.setup, { keys = keys })
    assert(not ok and tostring(err):find('terms: keys', 1, true))
    assert(config.options == previous)
  end
end)

check('manager restarts exited terminals and keeps running jobs unchanged', function()
  local term = assert(core.new({ shell = is_windows and { 'cmd.exe', '/d', '/c', 'echo restart-manager' }
    or { '/bin/sh', '-c', 'echo restart-manager' } }))
  assert(vim.wait(5000, function() return term.status == 'exited' end))
  local manager = core.manage()
  local old = term.buf
  manager_key(manager, 's')
  assert(term.buf ~= old and running(term) and not view.visible)
  assert(require('terms.manager').current == manager and vim.api.nvim_get_current_win() == manager.win)
  local job = term.job
  manager_key(manager, 's')
  assert(term.job == job and manager.message:find('exited terminal', 1, true))
  manager_key(manager, 'q')
  terminate(term.id)
end)

check('manager keys and confirmation hints follow configuration', function()
  core.setup({ shell = child, manager = { keys = {
    terminate = 'x', restart = 'R', close = '<F8>', new = false, confirm = 'Y', cancel = 'N',
  } } })
  local manager = core.manage()
  assert(not buffer_map(manager.buf, 'n', 'd') and not buffer_map(manager.buf, 'n', 'a'))
  assert(not buffer_map(manager.buf, 'n', 'q') and buffer_map(manager.buf, 'n', 'R'))
  manager_key(manager, 'x')
  assert(manager.pending)
  local border = table.concat(vim.api.nvim_buf_get_lines(manager.popup.border.bufnr, 0, -1, false), '\n')
  assert(border:find('Y/<CR> confirm', 1, true) and border:find('N/<F8> cancel', 1, true))
  manager_key(manager, 'N')
  assert(not manager.pending)
  manager_key(manager, '<F8>')
  core.setup({ shell = child })
end)

local function fake_picker(fn)
  local previous = rawget(_G, 'Snacks')
  local opened = {}
  _G.Snacks = { config = { picker = { enabled = true } }, picker = { pick = function(opts)
    opened[#opened + 1] = opts
  end } }
  local ok, err = xpcall(function() fn(opened) end, debug.traceback)
  _G.Snacks = previous
  assert(ok, err)
end

check('picker rename and termination cancel preserve the original terminal return state', function()
  fake_picker(function(opened)
    core.show(first.id)
    core.pick()
    local opts = opened[1]
    local input = vim.ui.input
    vim.ui.input = function(_, cb) cb(nil) end
    opts.actions.terminal_rename({ close = opts.on_close }, opts.finder()[1])
    assert(vim.wait(1000, function() return #opened == 2 end))
    vim.ui.input = input
    opened[2].on_close()
    assert(vim.wait(1000, function() return view.visible end))
    core.pick()
    opts = opened[3]
    opts.actions.terminal_terminate({ close = opts.on_close }, opts.finder()[1])
    assert(vim.wait(1000, function() return require('terms.manager').current ~= nil end))
    manager_key(require('terms.manager').current, 'n')
    assert(#opened == 4)
    opened[4].on_close()
    assert(vim.wait(1000, function() return view.visible end) and running(first))
  end)
end)

check('picker keeps running terminals visible when restart is refused and remaps its action keys', function()
  core.setup({ shell = child, picker_keys = { restart = '<F6>', terminate = false, rename = { '<F5>', '<F7>' } } })
  fake_picker(function(opened)
    core.show(first.id); core.pick()
    local opts, closed = opened[1], false
    assert(opts.win.input.keys['<C-s>'] == false and opts.win.input.keys['<C-x>'] == false)
    assert(opts.win.input.keys['<F6>'][1] == 'terminal_restart')
    assert(opts.win.input.keys['<F5>'][1] == 'terminal_rename')
    opts.actions.terminal_restart({ close = function() closed = true end }, opts.finder()[1])
    assert(not closed and running(first))
    opts.on_close()
    assert(vim.wait(1000, function() return view.visible end))
  end)
  core.setup({ shell = child })
end)

check('health reports shell, dependencies and configuration without changing options', function()
  local health, reports, original = vim.health, {}, config.options
  vim.health = {}
  for _, kind in ipairs({ 'start', 'ok', 'warn', 'error', 'info' }) do
    vim.health[kind] = function(message) reports[#reports + 1] = kind .. ': ' .. message end
  end
  local ok, err = pcall(require('terms.health').check)
  vim.health = health
  assert(ok, err)
  assert(config.options == original)
  local text = table.concat(reports, '\n')
  assert(text:find('ok: Shell:', 1, true) and text:find('ok: NUI Popup', 1, true))
  assert(not text:find('error:', 1, true))
end)

check('Neovim exit stops every project terminal, including hidden ones and the manager', function()
  local jobs, projects = {}, 0
  for _, group in pairs(core.projects) do
    local has_running = false
    for _, term in ipairs(group.terms) do
      if running(term) then jobs[#jobs + 1] = term.job; has_running = true end
    end
    if has_running then projects = projects + 1 end
  end
  assert(projects >= 2 and #jobs >= 2, 'exit must cover multiple projects')
  local manager = core.manage()
  assert(not view.visible)
  vim.api.nvim_exec_autocmds('VimLeavePre', { group = 'Terms' })
  assert(require('terms.manager').current == nil and not vim.api.nvim_win_is_valid(manager.win))
  assert(windows() == 0)
  assert(vim.wait(2000, function()
    for _, status in ipairs(vim.fn.jobwait(jobs, 0)) do if status == -1 then return false end end
    return true
  end), 'exit left a managed terminal process running')
end)

core.hide()
for _, group in pairs(core.projects) do
  for _, term in ipairs(vim.list_extend({}, group.terms)) do
    if term.job then pcall(vim.fn.jobstop, term.job) end
    if vim.api.nvim_buf_is_valid(term.buf) then pcall(vim.api.nvim_buf_delete, term.buf, { force = true }) end
  end
end
vim.ui.select = select
for _, failure in ipairs(failures) do print(failure) end
print(string.format('Terms: %d passed, %d failed', passed, failed))
if failed > 0 then vim.cmd('cquit 1') end
