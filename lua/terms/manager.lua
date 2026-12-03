local Popup = require('terms.popup')
local view = require('terms.view')
local config = require('terms.config')
local bindings = require('terms.bindings')
local M = {}
local ns = vim.api.nvim_create_namespace('terms.manager')

function M.open(core, group, opts)
  opts = opts or {}
  local keys = vim.deepcopy(config.options.manager.keys)
  local function key(action) return bindings.label(keys[action]) end
  local function confirmation_hint()
    return key('confirm') .. '/' .. key('open') .. ' confirm | '
      .. key('cancel') .. '/' .. key('close') .. ' cancel'
  end
  local function actions_hint()
    return key('terminate') .. ' close | ' .. key('restart') .. ' restart | ' .. key('rename')
      .. ' rename | ' .. key('new') .. ' new | ' .. key('details') .. ' details | '
      .. key('open') .. ' open | ' .. key('close') .. ' back'
  end
  if M.current then M.current.close(false) end
  local resume = view.visible
  core.hide()
  vim.cmd('stopinsert')
  local origin = vim.api.nvim_get_current_win()
  local state = { group = group, pending = opts.confirm_id, selected = opts.confirm_id or group.active }
  M.current = state
  local buf = vim.api.nvim_create_buf(false, true)
  state.buf = buf
  vim.bo[buf].bufhidden = 'hide'
  vim.bo[buf].filetype = 'terms_manager'
  local events = vim.api.nvim_create_augroup('TermsManager', { clear = true })
  local closed, drawing = false, false

  local function dimensions()
    local width = math.max(1, math.min(110, math.floor(vim.o.columns * 0.9), vim.o.columns - 2))
    local height = math.max(1, math.min(26, math.floor(vim.o.lines * 0.7), vim.o.lines - 3))
    return {
      relative = 'editor', size = { width = width, height = height },
      position = {
        row = math.max(0, math.floor((vim.o.lines - height - 2) / 2)),
        col = math.max(0, math.floor((vim.o.columns - width - 2) / 2)),
      },
    }
  end

  function state.close(restore)
    if closed then return end
    closed = true
    if M.current == state then M.current = nil end
    pcall(vim.api.nvim_del_augroup_by_id, events)
    if state.popup then state.popup:unmount() end
    if vim.api.nvim_buf_is_valid(buf) then vim.api.nvim_buf_delete(buf, { force = true }) end
    if restore ~= false then
      if vim.api.nvim_win_is_valid(origin) then vim.api.nvim_set_current_win(origin) end
      if opts.on_done then opts.on_done()
      elseif resume and #group.terms > 0 then core.show(group.active, group) end
    end
  end

  local function items() return core.list(group) end
  local function selected()
    for _, term in ipairs(items()) do if term.id == state.selected then return term end end
  end

  function state.redraw()
    if closed or not vim.api.nvim_buf_is_valid(buf) or not vim.api.nvim_win_is_valid(state.win) then return end
    drawing = true
    local terminals, row, exists = items(), 1, false
    for index, term in ipairs(terminals) do
      if term.id == state.selected then row, exists = index, true end
    end
    if not exists then state.selected = terminals[1] and terminals[1].id or nil end
    local lines = {
      ' Project: ' .. vim.fn.fnamemodify(group.root, ':~'),
      '  ID   Terminal                  Status        Launch directory',
      '',
    }
    for _, term in ipairs(terminals) do
      local status = term.status == 'exited' and ('exited ' .. tostring(term.exit_code)) or 'running'
      lines[#lines + 1] = string.format('%s %-3d  %-24s  %-12s  %s',
        term.current and '*' or ' ', term.id, vim.fn.strcharpart(term.name, 0, 24), status,
        vim.fn.fnamemodify(term.cwd, ':~'))
    end
    if #terminals == 0 then lines[#lines + 1] = ' (no terminals; ' .. key('new') .. ' to create one)' end
    if state.details and selected() then
      local term = selected()
      vim.list_extend(lines, {
        '', ' Terminal: #' .. term.id .. ' ' .. term.name,
        ' Project: ' .. group.root, ' Launch directory: ' .. term.cwd,
        ' Status: ' .. term.status .. (term.exit_code and (' (' .. term.exit_code .. ')') or ''),
      })
    end
    lines[#lines + 1] = ''
    local hint = #lines + 1
    lines[#lines + 1] = ' ' .. key('down') .. '/' .. key('up') .. ' select | ' .. actions_hint()
    local message_row = #lines + 1
    if state.pending then
      local target
      for _, term in ipairs(terminals) do if term.id == state.pending then target = term end end
      if target then
        lines[#lines + 1] = string.format(' Terminate #%d %s? This ends its process. %s',
          target.id, target.name, confirmation_hint())
      else
        state.pending = nil
        lines[#lines + 1] = ' Target terminal no longer exists.'
      end
    else
      lines[#lines + 1] = state.message or (' ' .. key('terminate') .. ' requests termination; confirmation is required.')
    end
    vim.bo[buf].modifiable = true
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.bo[buf].modifiable = false
    vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
    for index, term in ipairs(terminals) do
      if term.current then
        vim.api.nvim_buf_set_extmark(buf, ns, index + 2, 0, { line_hl_group = 'TermsActive', priority = 50 })
      end
    end
    vim.api.nvim_buf_set_extmark(buf, ns, hint - 1, 0, { line_hl_group = 'Comment' })
    vim.api.nvim_buf_set_extmark(buf, ns, message_row - 1, 0, {
      line_hl_group = state.pending and 'DiagnosticWarn' or 'DiagnosticInfo',
    })
    state.popup.border:set_text('top',
      state.pending and (' Confirm termination #' .. state.pending .. ' ') or ' Terms - Manage terminals ', 'center')
    state.popup.border:set_text('bottom',
      ' ' .. (state.pending and confirmation_hint() or actions_hint()) .. ' ', 'center')
    vim.api.nvim_win_set_cursor(state.win, { row + 3, 0 })
    drawing = false
  end

  local function move(delta)
    if state.pending then return end
    local terminals, index = items(), 1
    for i, term in ipairs(terminals) do if term.id == state.selected then index = i end end
    index = math.max(1, math.min(#terminals, index + delta))
    state.selected = terminals[index] and terminals[index].id or nil
    state.redraw()
  end
  local function cancel()
    if state.pending then
      state.pending, state.message = nil, ' Termination canceled; process is still running.'
      if opts.on_done then state.close(true) else state.redraw() end
    else state.close(true) end
  end
  local function confirm()
    if not state.pending then return end
    local id = state.pending
    state.pending = nil
    if core._terminate(id, group) then state.message = string.format(' Terminated #%d; other terminals are still running.', id)
    else state.message = ' Target terminal no longer exists.' end
    if opts.on_done then state.close(true) else state.redraw() end
  end
  local actions = {
    down = function() move(1) end, up = function() move(-1) end,
    close = cancel, cancel = function() if state.pending then cancel() end end,
    confirm = confirm,
    open = function()
      if state.pending then confirm(); return end
      local term = selected()
      if not term then return end
      state.close(false)
      core.show(term.id, group)
    end,
    terminate = function()
      if state.pending then return end
      local term = selected()
      if term then state.pending = term.id; state.redraw() end
    end,
    new = function()
      if state.pending then return end
      state.close(false)
      core.new({ cwd = group.cwd })
    end,
    rename = function()
      if state.pending or not selected() then return end
      core.rename(state.selected, group, function()
        if not closed then vim.api.nvim_set_current_win(state.win); state.redraw() end
      end)
    end,
    details = function()
      if state.pending then return end
      state.details = not state.details
      state.redraw()
    end,
    restart = function()
      if state.pending or not selected() then return end
      local term = selected()
      if term.status == 'running' then
        state.message = ' Select an exited terminal to restart; running processes are preserved.'
      else
        local restarted = core.restart(term.id, group)
        core.hide()
        if vim.api.nvim_win_is_valid(state.win) then vim.api.nvim_set_current_win(state.win) end
        state.message = restarted and (' Restarted #' .. term.id .. '.') or (' Could not restart #' .. term.id .. '.')
      end
      state.redraw()
    end,
  }
  state.popup = Popup(vim.tbl_extend('force', dimensions(), {
    bufnr = buf, enter = true, zindex = 70,
    border = { style = 'rounded', text = { top = ' Terms - Manage terminals ', top_align = 'center', bottom = ' ' } },
    win_options = { cursorline = true, wrap = false, winhighlight = 'Normal:TermsNormal,FloatBorder:TermsBorder' },
  }))
  state.popup:mount()
  state.win = state.popup.winid
  for action, value in pairs(keys) do
    for _, lhs in ipairs(bindings.list(value)) do
      state.popup:map('n', lhs, actions[action], { silent = true, desc = action .. ' terminal' })
    end
  end
  vim.api.nvim_create_autocmd('CursorMoved', {
    group = events, buffer = buf,
    callback = function()
      if drawing or closed then return end
      local list = items()
      local row = vim.api.nvim_win_get_cursor(state.win)[1]
      local index = math.max(1, math.min(#list, row - 3))
      if not state.pending then state.selected = list[index] and list[index].id or nil end
    end,
  })
  vim.api.nvim_create_autocmd('User', {
    group = events, pattern = 'TermsChanged',
    callback = function(ev) if ev.data and ev.data.project == group.key then state.redraw() end end,
  })
  vim.api.nvim_create_autocmd('VimResized', {
    group = events, callback = function()
      if not closed then state.popup:update_layout(dimensions()); state.redraw() end
    end,
  })
  vim.api.nvim_create_autocmd({ 'TabLeave', 'DirChanged' }, {
    group = events, callback = function() state.close(false) end,
  })
  vim.api.nvim_create_autocmd('WinClosed', {
    group = events, pattern = tostring(state.win),
    callback = function() vim.schedule(function() state.close(true) end) end,
  })
  state.redraw()
  return state
end

return M
