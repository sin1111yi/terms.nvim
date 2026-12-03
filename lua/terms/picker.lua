local config = require('terms.config')
local bindings = require('terms.bindings')
local view = require('terms.view')
local M = {}

local function description(term)
  return string.format('%s #%d  %s  [%s]  %s', term.current and '*' or ' ', term.id,
    term.name, term.status, vim.fn.fnamemodify(term.cwd, ':~'))
end

function M.open(core, group, session)
  session = session or { was_visible = view.visible, tab = vim.api.nvim_get_current_tabpage() }
  local cwd = group.cwd
  core.hide()
  local function valid_session()
    return vim.api.nvim_get_current_tabpage() == session.tab and config.project(vim.fn.getcwd()) == group.key
  end
  local function resume()
    if valid_session() and session.was_visible and #group.terms > 0 then core.show(group.active, group) end
  end
  local function reopen()
    if valid_session() then M.open(core, group, session) end
  end

  local snacks = rawget(_G, 'Snacks')
  if config.options.picker ~= 'builtin' and snacks and snacks.config.picker.enabled then
    local committed = false
    local keys = {}
    for _, defaults in pairs(config.defaults.picker_keys) do
      for _, key in ipairs(bindings.list(defaults)) do keys[key] = false end
    end
    for action, value in pairs(config.options.picker_keys) do
      for _, key in ipairs(bindings.list(value)) do
        keys[key] = { action == 'cancel' and 'cancel' or ('terminal_' .. action),
          mode = { 'i', 'n' }, desc = action .. ' terminal' }
      end
    end
    snacks.picker.pick({
      title = 'Terminals | ' .. vim.fs.basename(group.root),
      finder = function()
        local items = {}
        for _, term in ipairs(core.list(group)) do items[#items + 1] = { text = description(term), term = term } end
        return items
      end,
      format = function(item) return { { item.text, item.term.current and 'TermsActive' or 'Normal' } } end,
      preview = function(ctx)
        ctx.preview:reset()
        local buf = ctx.item.term.buf
        if not vim.api.nvim_buf_is_valid(buf) then return end
        local count = vim.api.nvim_buf_line_count(buf)
        ctx.preview:set_title(ctx.item.term.name .. ' | recent output')
        ctx.preview:set_lines(vim.api.nvim_buf_get_lines(buf, math.max(0, count - 200), -1, false))
      end,
      confirm = function(picker, item)
        if not item then return end
        committed = true
        picker:close()
        vim.schedule(function() if valid_session() then core.show(item.term.id, group) end end)
      end,
      actions = {
        terminal_new = function(picker)
          committed = true
          picker:close()
          vim.schedule(function() if valid_session() then core.new({ cwd = cwd }) end end)
        end,
        terminal_rename = function(picker, item)
          if not item then return end
          committed = true
          picker:close()
          vim.schedule(function() if valid_session() then core.rename(item.term.id, group, reopen) end end)
        end,
        terminal_terminate = function(picker, item)
          if not item then return end
          committed = true
          picker:close()
          vim.schedule(function() if valid_session() then core.kill(item.term.id, group, reopen) end end)
        end,
        terminal_restart = function(picker, item)
          if not item then return end
          local current
          for _, term in ipairs(core.list(group)) do if term.id == item.term.id then current = term end end
          if not current then return end
          if current.status == 'running' then
            vim.notify('Terminal is still running; select an exited terminal to restart.',
              vim.log.levels.WARN, { title = 'Terms' })
            return
          end
          committed = true
          picker:close()
          vim.schedule(function()
            if valid_session() and not core.restart(item.term.id, group) then reopen() end
          end)
        end,
      },
      win = { input = { keys = keys } },
      on_close = function() if not committed then vim.schedule(resume) end end,
    })
    return
  end

  local items = core.list(group)
  table.insert(items, 1, { new = true })
  vim.ui.select(items, {
    prompt = 'Terminals | ' .. vim.fs.basename(group.root),
    format_item = function(term) return term.new and '+ New terminal' or description(term) end,
  }, function(item)
    if not valid_session() then return end
    if not item then resume()
    elseif item.new then core.new({ cwd = cwd })
    else core.show(item.id, group) end
  end)
end

return M
