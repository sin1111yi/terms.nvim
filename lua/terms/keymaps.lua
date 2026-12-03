local config = require('terms.config')
local M = {}
local installed = {}

local function keycode(key)
  return vim.api.nvim_replace_termcodes(key, true, true, true)
end

function M.forget(buf)
  installed[buf] = nil
end

function M.apply(buf, core)
  if not vim.api.nvim_buf_is_valid(buf) then M.forget(buf); return end
  -- Remove only mappings we still own; preserve manual replacements.
  for _, old in ipairs(installed[buf] or {}) do
    for _, map in ipairs(vim.api.nvim_buf_get_keymap(buf, old.mode)) do
      local same_action = map.callback == old.action
        or (type(old.action) == 'string' and map.rhs and keycode(map.rhs) == keycode(old.action))
      if keycode(map.lhs) == keycode(old.key) and same_action and map.desc == old.desc then
        -- Use the API spelling so modified-key aliases are removed together.
        vim.keymap.del(old.mode, map.lhs, { buffer = buf })
        break
      end
    end
  end
  installed[buf] = {}
  local actions = {
    hide = { core.hide, 'Hide terminal' },
    next = { core.next, 'Next terminal' },
    prev = { core.prev, 'Previous terminal' },
    normal = { '<C-\\><C-n>', 'Terminal normal mode' },
  }
  for mode, bindings in pairs(config.options.keys) do
    for name, keys in pairs(bindings) do
      if keys ~= false then
        keys = type(keys) == 'table' and keys or { keys }
        local action, desc = unpack(actions[name])
        for _, key in ipairs(keys) do
          vim.keymap.set(mode, key, action, { buffer = buf, silent = true, desc = desc })
          installed[buf][#installed[buf] + 1] = { mode = mode, key = keycode(key), action = action, desc = desc }
        end
      end
    end
  end
end

return M
