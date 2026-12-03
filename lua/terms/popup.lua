local Popup = require('nui.popup')
local TermsPopup = Popup:extend('TermsPopup')

function TermsPopup:mount()
  TermsPopup.super.mount(self)
  -- QuitPre also fires for canceled quits. Keep the popup alive until its
  -- window actually closes, or VimLeavePre confirms Neovim is exiting.
  -- This adapter depends on NUI's private unmount group; quit.lua covers it.
  vim.api.nvim_clear_autocmds({
    group = self._.augroup.unmount, event = 'QuitPre', buffer = self.bufnr,
  })
end

return TermsPopup
