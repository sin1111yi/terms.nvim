if vim.g.loaded_terms then return end
vim.g.loaded_terms = true

local actions = { 'toggle', 'show', 'hide', 'new', 'next', 'prev', 'pick', 'manage', 'rename', 'restart' }
vim.api.nvim_create_user_command('Terms', function(cmd)
  require('terms').command(cmd.fargs)
end, {
  nargs = '*',
  desc = 'Project terminals: toggle, new, next, prev, pick, manage, rename, restart',
  complete = function(lead, line)
    if line:match('^%s*Terms%s+%w+%s+') then
      local ids = {}
      for _, term in ipairs(require('terms').list()) do ids[#ids + 1] = tostring(term.id) end
      return vim.tbl_filter(function(id) return id:sub(1, #lead) == lead end, ids)
    end
    return vim.tbl_filter(function(action) return action:sub(1, #lead) == lead end, actions)
  end,
})
