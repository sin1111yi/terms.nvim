local config = require('terms.config')
local view = require('terms.view')
local keymaps = require('terms.keymaps')
local M = { projects = {} }
local initialized = false
local exiting = false
local stopping = false

local function notify(message, level)
  vim.notify(message, level or vim.log.levels.WARN, { title = 'Terms' })
end

local function group_for(cwd)
  cwd = config.path(cwd or vim.fn.getcwd())
  local key, root = config.project(cwd)
  M.projects[key] = M.projects[key] or { key = key, root = root, terms = {}, next_id = 1 }
  local group = M.projects[key]
  group.cwd = cwd
  return group
end

local function find(group, id)
  id = tonumber(id) or group.active
  for _, term in ipairs(group.terms) do if term.id == id then return term end end
end

local function changed(group)
  vim.api.nvim_exec_autocmds('User', { pattern = 'TermsChanged', data = { project = group.key } })
end

local function render(group, term)
  local ok, err = pcall(view.render, group, term)
  if not ok then
    view.hide()
    notify('Could not display terminal: ' .. tostring(err), vim.log.levels.ERROR)
  end
  if ok and term.job and term.status == 'running' then
    pcall(vim.fn.jobresize, term.job, vim.api.nvim_win_get_width(view.active_win), vim.api.nvim_win_get_height(view.active_win))
  end
  return ok
end

function M.hide()
  if view.visible or next(view.windows) then view.hide() end
end

local function remove(group, term)
  for index, value in ipairs(group.terms) do
    if value == term then
      table.remove(group.terms, index)
      if group.active == term.id then
        local next_term = group.terms[math.min(index, #group.terms)]
        group.active = next_term and next_term.id or nil
      end
      break
    end
  end
  if view.visible and view.project == group.key then
    local active = find(group)
    if active then render(group, active) else M.hide() end
  end
  changed(group)
end

local function stop_jobs()
  if stopping then return end
  stopping = true
  local jobs = {}
  for _, group in pairs(M.projects) do
    for _, term in ipairs(group.terms) do
      if term.status == 'running' and term.job then
        pcall(vim.fn.jobstop, term.job)
        jobs[#jobs + 1] = term.job
      end
    end
  end
  -- Stop all projects before waiting, including jobs whose panels are hidden.
  if #jobs > 0 then pcall(vim.fn.jobwait, jobs, 2000) end
  stopping = false
end

function M.setup(opts)
  config.setup(opts)
  initialized = true
  view.highlights()
  local events = vim.api.nvim_create_augroup('Terms', { clear = true })
  vim.api.nvim_create_autocmd('ColorScheme', { group = events, callback = view.highlights })
  vim.api.nvim_create_autocmd('VimResized', {
    group = events,
    callback = function()
      local group = view.project and M.projects[view.project]
      local term = group and find(group)
      if view.visible and term then
        view.resize(group, term)
        if term.job and term.status == 'running' then
          pcall(vim.fn.jobresize, term.job, vim.api.nvim_win_get_width(view.active_win), vim.api.nvim_win_get_height(view.active_win))
        end
      end
    end,
  })
  vim.api.nvim_create_autocmd('WinClosed', {
    group = events,
    callback = function(ev)
      if not view.owns(tonumber(ev.match)) then return end
      local generation = view.generation
      vim.schedule(function()
        if view.generation == generation then M.hide() end
      end)
    end,
  })
  vim.api.nvim_create_autocmd({ 'BufWinEnter', 'SessionLoadPost' }, {
    group = events,
    callback = function()
      local generation = view.generation
      vim.schedule(function()
        if not view.visible or view.generation ~= generation then return end
        for win, info in pairs(view.windows) do
          if not vim.api.nvim_win_is_valid(win) or vim.api.nvim_win_get_buf(win) ~= info.buf then
            M.hide()
            break
          end
        end
      end)
    end,
  })
  vim.api.nvim_create_autocmd('TabLeave', { group = events, callback = function()
    if view.visible then view.hide(false) end
  end })
  vim.api.nvim_create_autocmd('DirChanged', {
    group = events,
    callback = function()
      if view.visible and config.project(vim.fn.getcwd()) ~= view.project then M.hide() end
    end,
  })
  vim.api.nvim_create_autocmd('BufWipeout', {
    group = events,
    callback = function(ev)
      keymaps.forget(ev.buf)
      for _, group in pairs(M.projects) do
        for _, term in ipairs(group.terms) do
          if term.buf == ev.buf then
            vim.schedule(function()
              if term.buf == ev.buf then remove(group, term) end
            end)
            return
          end
        end
      end
    end,
  })
  vim.api.nvim_create_autocmd('VimLeavePre', {
    group = events,
    callback = function()
      if exiting then return end
      exiting = true
      local manager = package.loaded['terms.manager']
      if manager and manager.current then pcall(manager.current.close, false) end
      -- Window cleanup must never prevent process cleanup during exit.
      pcall(view.hide, false)
      stop_jobs()
    end,
  })
  for _, project in pairs(M.projects) do
    for _, term in ipairs(project.terms) do keymaps.apply(term.buf, M) end
  end
  local group = view.project and M.projects[view.project]
  if view.visible and group and find(group) then render(group, find(group)) end
end

local function ensure_setup()
  if not initialized then M.setup() end
end

local function make_buffer()
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = 'hide'
  vim.bo[buf].swapfile = false
  vim.b[buf].terms = true
  keymaps.apply(buf, M)
  return buf
end

local function spawn(group, term, argv)
  -- A virtual terminal displays the PTY without attaching its job to the
  -- buffer's channel. Native quit checks can finish saving/canceling before
  -- VimLeavePre stops processes; an aborted quit never kills a shell.
  local opened, channel = pcall(vim.api.nvim_open_term, term.buf, {
    on_input = function(_, _, _, data)
      if term.job and term.status == 'running' then pcall(vim.fn.chansend, term.job, data) end
    end,
  })
  if not opened then return nil, tostring(channel) end
  local ok, job = pcall(vim.api.nvim_win_call, view.active_win, function()
    return vim.fn.jobstart(argv, {
      pty = true,
      width = vim.api.nvim_win_get_width(view.active_win),
      height = vim.api.nvim_win_get_height(view.active_win),
      cwd = term.cwd,
      env = { TERM = 'xterm-256color' },
      on_stdout = function(_, data)
        if vim.api.nvim_buf_is_valid(term.buf) then
          pcall(vim.api.nvim_chan_send, channel, table.concat(data, '\n'))
        end
      end,
      on_exit = function(id, code)
        vim.schedule(function()
          if exiting or term.job ~= id or not find(group, term.id) then return end
          term.status, term.exit_code = 'exited', code
          if stopping then return end
          pcall(vim.api.nvim_chan_send, channel, '\r\n[Process exited ' .. code .. ']\r\n')
          changed(group)
          if view.visible and view.project == group.key and group.active == term.id then
            render(group, term)
          end
        end)
      end,
    })
  end)
  if not ok or job <= 0 then return nil, tostring(job) end
  term.job = job
  vim.bo[term.buf].filetype = 'terms'
  vim.bo[term.buf].buflisted = false
  vim.bo[term.buf].bufhidden = 'hide'
  vim.cmd('stopinsert')
  return job
end

function M.new(opts)
  ensure_setup()
  opts = opts or {}
  local cwd = config.path(opts.cwd or vim.fn.getcwd())
  if vim.fn.isdirectory(cwd) ~= 1 then notify('Directory does not exist: ' .. cwd); return end
  local argv, err = config.shell(opts.shell)
  if not argv then notify(err, vim.log.levels.ERROR); return end
  local group = group_for(cwd)
  if view.visible and view.project ~= group.key then M.hide() end
  local previous = group.active
  local term = {
    id = group.next_id, name = opts.name or vim.fs.basename(argv[1]):gsub('%.exe$', ''),
    cwd = cwd, project = group.root, status = 'running', buf = make_buffer(),
  }
  group.next_id = group.next_id + 1
  group.terms[#group.terms + 1] = term
  group.active = term.id
  if not render(group, term) then
    remove(group, term)
    vim.api.nvim_buf_delete(term.buf, { force = true })
    return
  end
  local job, spawn_err = spawn(group, term, argv)
  if not job then
    group.active = previous
    remove(group, term)
    vim.api.nvim_buf_delete(term.buf, { force = true })
    notify('Could not start shell: ' .. spawn_err, vim.log.levels.ERROR)
    return
  end
  changed(group)
  return term
end

function M.show(id, group)
  ensure_setup()
  group = group or group_for()
  if #group.terms == 0 then return M.new({ cwd = group.cwd }) end
  local term = find(group, id) or (not id and group.terms[1])
  if not term then notify('Terminal not found: ' .. tostring(id)); return end
  if not vim.api.nvim_buf_is_valid(term.buf) then remove(group, term); return end
  if view.visible and view.project ~= group.key then M.hide() end
  group.active = term.id
  if render(group, term) then return term end
end

function M.toggle()
  ensure_setup()
  local group = group_for()
  if view.visible and view.project == group.key then M.hide() else return M.show(nil, group) end
end

local function cycle(direction)
  ensure_setup()
  local group = group_for()
  if #group.terms == 0 then return M.new() end
  local index = 1
  for i, term in ipairs(group.terms) do if term.id == group.active then index = i; break end end
  return M.show(group.terms[(index - 1 + direction) % #group.terms + 1].id, group)
end

function M.next() return cycle(1) end
function M.prev() return cycle(-1) end

function M.list(group)
  ensure_setup()
  group = group or group_for()
  local list = {}
  for _, term in ipairs(group.terms) do
    local item = vim.deepcopy(term)
    item.current = term.id == group.active
    list[#list + 1] = item
  end
  return list
end

function M.rename(id, group, done)
  ensure_setup()
  group = group or group_for()
  local term = find(group, id)
  if not term then return end
  vim.cmd('stopinsert')
  vim.ui.input({ prompt = 'Terminal name: ', default = term.name }, function(name)
    if name and vim.trim(name) ~= '' and find(group, term.id) then
      term.name = vim.trim(name:gsub('[\r\n\t]', ' '))
      changed(group)
    end
    if done then done()
    elseif view.visible and view.project == group.key then M.show(group.active, group) end
  end)
end

function M.kill(id, group, done)
  ensure_setup()
  group = group or group_for()
  local term = find(group, id)
  if not term then return end
  return require('terms.manager').open(M, group, { confirm_id = term.id, on_done = done })
end

-- Internal: the manager calls this only after the user confirms its target.
function M._terminate(id, group)
  local term = find(group, id)
  if not term then return false end
  remove(group, term)
  if term.status == 'running' and term.job then pcall(vim.fn.jobstop, term.job) end
  if vim.api.nvim_buf_is_valid(term.buf) then vim.api.nvim_buf_delete(term.buf, { force = true }) end
  return true
end

function M.manage()
  ensure_setup()
  return require('terms.manager').open(M, group_for())
end

function M.restart(id, group)
  ensure_setup()
  group = group or group_for()
  local term = find(group, id)
  if not term then return end
  if term.status == 'running' then notify('Terminal is still running; terminate it explicitly first'); return end
  local argv, err = config.shell()
  if not argv then notify(err, vim.log.levels.ERROR); return end
  if vim.fn.isdirectory(term.cwd) ~= 1 then notify('Directory no longer exists: ' .. term.cwd); return end
  local old, old_job, old_code = term.buf, term.job, term.exit_code
  term.buf, term.job, term.exit_code, term.status = make_buffer(), nil, nil, 'running'
  group.active = term.id
  local job, spawn_err
  if render(group, term) then job, spawn_err = spawn(group, term, argv) end
  if not job then
    local failed_buf = term.buf
    term.buf, term.job, term.exit_code, term.status = old, old_job, old_code, 'exited'
    if view.visible then render(group, term) end
    vim.api.nvim_buf_delete(failed_buf, { force = true })
    if spawn_err then notify('Could not restart shell: ' .. spawn_err, vim.log.levels.ERROR) end
    return
  end
  if vim.api.nvim_buf_is_valid(old) then vim.api.nvim_buf_delete(old, { force = true }) end
  changed(group)
  return term
end

function M.pick(group)
  ensure_setup()
  require('terms.picker').open(M, group or group_for())
end

function M.command(args)
  local actions = {
    toggle = M.toggle, show = M.show, hide = M.hide, new = function() return M.new() end,
    next = M.next, prev = M.prev, pick = M.pick, manage = M.manage,
    rename = M.rename, restart = M.restart,
  }
  local action = args[1] or 'toggle'
  if not actions[action] then notify('Unknown action: ' .. action); return end
  if action == 'pick' then return M.pick() end
  return actions[action](tonumber(args[2]))
end

return M
