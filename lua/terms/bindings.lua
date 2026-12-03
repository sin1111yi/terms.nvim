local M = {}

function M.list(value)
  if value == false then return {} end
  return type(value) == 'table' and value or { value }
end

function M.label(value)
  local keys = M.list(value)
  return #keys > 0 and table.concat(keys, '/') or '(unbound)'
end

function M.validate(values, defaults, path)
  assert(type(values) == 'table', path .. ' must be an action table')
  local seen = {}
  for action, value in pairs(values) do
    local name = path .. '.' .. action
    assert(defaults[action] ~= nil, name .. ' is not a supported action')
    assert(value == false or type(value) == 'string' or (type(value) == 'table' and vim.islist(value)),
      name .. ' must be a key, key list, or false')
    for _, key in ipairs(M.list(value)) do
      assert(type(key) == 'string' and key ~= '', name .. ' must contain nonempty key strings')
      local code = vim.api.nvim_replace_termcodes(key, true, true, true)
      assert(not seen[code], name .. ' duplicates a key in ' .. path)
      seen[code] = true
    end
  end
end

return M
