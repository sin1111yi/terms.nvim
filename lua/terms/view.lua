local Popup = require('terms.popup')
local config = require('terms.config')
local M = { windows = {}, buffers = {}, popups = {}, visible = false, generation = 0 }
local title_ns = vim.api.nvim_create_namespace('terms.title')

function M.highlights()
  for name, link in pairs({ Normal = 'NormalFloat', Border = 'FloatBorder', Title = 'StatusLine',
    Active = 'Title', Inactive = 'Comment', TitleActive = 'Title', TitleInactive = 'NonText' }) do
    vim.api.nvim_set_hl(0, 'Terms' .. name, { default = true, link = link })
  end
  vim.api.nvim_set_hl(0, 'TermsShade', { default = true, bg = '#000000' })
end

local function scratch(filetype)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = 'hide'
  vim.bo[buf].filetype = filetype
  M.buffers[#M.buffers + 1] = buf
  return buf
end

local function window(buf, geometry, role, blend)
  local highlight = role == 'title' and 'Normal:TermsTitle,EndOfBuffer:TermsTitle'
    or role == 'backdrop' and 'Normal:TermsShade,EndOfBuffer:TermsShade'
    or 'Normal:TermsNormal,FloatBorder:TermsBorder'
  local popup = Popup({
    bufnr = buf, relative = 'editor', enter = false,
    position = { row = geometry.row, col = geometry.col },
    size = { width = geometry.width, height = geometry.height },
    border = geometry.border or 'none', focusable = role == 'active',
    zindex = geometry.zindex,
    win_options = {
      number = false, relativenumber = false, cursorline = false,
      signcolumn = 'no', foldcolumn = '0', winbar = '', wrap = false,
      fillchars = 'eob: ', winhighlight = highlight, winblend = blend or 0,
    },
  })
  M.popups[#M.popups + 1] = popup
  popup:mount()
  local win = popup.winid
  M.windows[win] = { buf = buf, role = role, popup = popup }
  vim.w[win].terms_role = role
  return win
end

function M.owns(win)
  return M.windows[win] ~= nil
end

local function dispose()
  local popups, buffers = M.popups, M.buffers
  M.windows, M.buffers, M.popups, M.active_win = {}, {}, {}, nil
  M.visible = false
  M.generation = M.generation + 1
  for i = #popups, 1, -1 do pcall(popups[i].unmount, popups[i]) end
  -- NUI retains externally supplied buffers. Release only our scratch
  -- buffers; terminal buffers and their jobs remain alive while hidden.
  for _, buf in ipairs(buffers) do
    if vim.api.nvim_buf_is_valid(buf) then pcall(vim.api.nvim_buf_delete, buf, { force = true }) end
  end
end

local function editing_window()
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if vim.api.nvim_win_get_config(win).relative == ''
      and vim.bo[vim.api.nvim_win_get_buf(win)].buftype == '' then return win end
  end
end

function M.hide(restore)
  local target = M.return_win
  M.return_win, M.project, M.tab = nil, nil, nil
  vim.cmd('stopinsert')
  dispose()
  if restore ~= false then
    if not target or not vim.api.nvim_win_is_valid(target)
      or vim.api.nvim_win_get_tabpage(target) ~= vim.api.nvim_get_current_tabpage() then
      target = editing_window()
    end
    if target then vim.api.nvim_set_current_win(target) end
  end
end

local function label(group, active, width)
  local prefix = ' ' .. vim.fs.basename(group.root) .. ' | '
  local out, used = { { prefix, 'TermsTitleInactive' } }, vim.fn.strdisplaywidth(prefix)
  local ordered = { active }
  for _, term in ipairs(group.terms) do if term ~= active then ordered[#ordered + 1] = term end end
  for index, term in ipairs(ordered) do
    local name = string.format('%d %s', term.id, term.name)
    if term.id == active.id then name = '[' .. name .. ']' end
    local text = ' ' .. name .. (term.status == 'exited' and (' [exit ' .. tostring(term.exit_code) .. ']') or '') .. ' '
    local size = vim.fn.strdisplaywidth(text)
    if index > 1 and used + size > width then out[#out + 1] = { ' ... ', 'TermsTitleInactive' }; break end
    out[#out + 1] = { text, term.id == active.id and 'TermsTitleActive' or 'TermsTitleInactive' }
    used = used + size
  end
  return out
end

local function geometry()
  local opts = config.options.window
  local columns, lines = vim.o.columns, math.max(1, vim.o.lines - vim.o.cmdheight)
  local border = columns >= 12 and lines >= 6 and opts.border or 'none'
  local edge = border == 'none' and 0 or 2
  local title_height = lines >= 2 and 1 or 0
  local width = math.max(1, math.min(math.floor(columns * opts.width), columns - edge))
  local height = math.max(1, math.min(math.floor(lines * opts.height), lines - edge - title_height))
  local row = math.max(0, math.floor((lines - height - edge - title_height) / 2))
  local col = math.max(0, math.floor((columns - width - edge) / 2))

  return {
    active = { row = row + title_height, col = col, width = width, height = height, border = border, zindex = 50 },
    title = title_height > 0 and { row = row, col = col, width = width + edge, height = 1, zindex = 51 } or nil,
    backdrop = { row = 0, col = 0, width = columns, height = lines, zindex = 40 },
  }
end

local function draw_title(buf, group, active, width)
  local chunks, parts = label(group, active, width), {}
  for _, chunk in ipairs(chunks) do parts[#parts + 1] = chunk[1] end
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { table.concat(parts) })
  vim.api.nvim_buf_clear_namespace(buf, title_ns, 0, -1)
  local offset = 0
  for _, chunk in ipairs(chunks) do
    vim.api.nvim_buf_set_extmark(buf, title_ns, 0, offset, {
      end_col = offset + #chunk[1], hl_group = chunk[2],
    })
    offset = offset + #chunk[1]
  end
  vim.bo[buf].modifiable = false
end

local function create_title(group, active, layout)
  local buf = scratch('terms_title')
  draw_title(buf, group, active, layout.width)
  local win = window(buf, layout, 'title')
  M.windows[win].terminal, M.windows[win].parent = active.buf, M.active_win
end

function M.render(group, active)
  local origin = M.return_win
  if not M.visible then
    local current = vim.api.nvim_get_current_win()
    origin = vim.api.nvim_win_get_config(current).relative == '' and current or editing_window()
  end
  dispose()
  M.return_win, M.project, M.tab = origin, group.key, vim.api.nvim_get_current_tabpage()
  local layout = geometry()
  local opts = config.options.window
  if opts.backdrop.enabled then
    window(scratch('terms_shade'), layout.backdrop, 'backdrop', opts.backdrop.blend)
  end
  M.active_win = window(active.buf, layout.active, 'active')
  if layout.title then create_title(group, active, layout.title) end
  M.visible = true
  vim.api.nvim_set_current_win(M.active_win)
  vim.cmd('stopinsert')
end

function M.resize(group, active)
  local layout, has_title = geometry(), false
  for win, info in pairs(M.windows) do
    local target = layout[info.role]
    if target then
      if info.role == 'active' then info.popup.border:set_style(target.border) end
      info.popup:update_layout({
        relative = 'editor', position = { row = target.row, col = target.col },
        size = { width = target.width, height = target.height },
      })
      if info.role == 'title' then
        has_title = true
        draw_title(info.buf, group, active, target.width)
      end
    else
      M.windows[win] = nil
      info.popup:unmount()
      if vim.api.nvim_buf_is_valid(info.buf) then vim.api.nvim_buf_delete(info.buf, { force = true }) end
    end
  end
  if layout.title and not has_title then create_title(group, active, layout.title) end
end

function M.focus()
  if M.active_win and vim.api.nvim_win_is_valid(M.active_win) then vim.api.nvim_set_current_win(M.active_win) end
end

return M
