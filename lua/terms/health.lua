local M = {}

function M.check()
  local health = vim.health
  health.start('terms.nvim')
  if vim.fn.has('nvim-0.12') == 1 then health.ok('Neovim 0.12+ is available')
  else health.error('Neovim 0.12+ is required') end

  local config = require('terms.config')
  local valid, err = pcall(config.validate, config.options)
  if valid then health.ok('Configuration is valid') else health.error(tostring(err)) end
  local shell, shell_err = config.shell()
  if shell then health.ok('Shell: ' .. table.concat(shell, ' ')) else health.error(shell_err) end

  local nui, popup = pcall(require, 'nui.popup')
  if nui and type(popup.mount) == 'function' and type(popup.extend) == 'function' then
    health.ok('NUI Popup is available')
    health.info('After updating NUI, run quit integration tests; terms.nvim adapts its QuitPre lifecycle.')
  else health.error('NUI Popup is unavailable or incompatible', { 'Install MunifTanjim/nui.nvim with your plugin manager.' }) end

  local snacks = rawget(_G, 'Snacks')
  if config.options.picker == 'builtin' then health.ok('Picker: vim.ui.select (configured)')
  elseif snacks and snacks.config.picker.enabled then health.ok('Picker: Snacks')
  elseif config.options.picker == 'snacks' then
    health.warn('Snacks picker was requested but is unavailable; falling back to vim.ui.select.',
      { 'Enable snacks.nvim picker, or set picker = "auto" / "builtin".' })
  else health.info('Snacks picker is unavailable; vim.ui.select will be used.') end
end

return M
