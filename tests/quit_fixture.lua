-- Child process for quit.lua. Never load this fixture in an editing session.
vim.opt.rtp:prepend(vim.env.TERMS_PLUGIN_ROOT)
vim.opt.rtp:prepend(vim.env.TERMS_NUI_PATH)
vim.o.more = false
local core = require('terms')
local root = vim.env.TERMS_QUIT_ROOT
local scenario = vim.env.TERMS_QUIT_SCENARIO
local report = { scenario = scenario, pids = {} }
local function save()
  vim.fn.writefile({ vim.json.encode(report) }, root .. '/result.json')
end

vim.api.nvim_create_autocmd('VimEnter', {
  once = true,
  callback = function()
    vim.defer_fn(function()
      local ok, err = xpcall(function()
        core.setup({ shell = vim.fn.has('win32') == 1
          and { 'powershell.exe', '-NoProfile', '-NonInteractive', '-Command', 'Start-Sleep 120' }
          or { '/bin/sh', '-c', 'sleep 120' } })
        vim.fn.mkdir(root .. '/one', 'p')
        vim.fn.mkdir(root .. '/two', 'p')
        vim.fn.chdir(root .. '/one')
        local one = assert(core.new())
        core.hide()
        vim.fn.chdir(root .. '/two')
        local two = assert(core.new())
        report.pids = { vim.fn.jobpid(one.job), vim.fn.jobpid(two.job) }
        save()
        if scenario == 'hidden' or scenario == 'last-window' then core.hide() end
        if scenario == 'manager' then core.manage() end
        if scenario == 'save-edits' then
          core.hide()
          vim.cmd('edit ' .. vim.fn.fnameescape(root .. '/saved.txt'))
          vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'saved before quit' })
          core.show()
        end
        if scenario == 'close-split' then
          core.hide()
          vim.cmd('vnew')
          vim.cmd('quit')
          assert(vim.fn.jobwait({ one.job, two.job }, 0)[1] == -1)
          assert(vim.fn.jobwait({ one.job, two.job }, 0)[2] == -1)
          report.split_preserved_jobs = true
        end
        if scenario:match('^cancel%-') then
          core.hide()
          vim.cmd('enew')
          if scenario == 'cancel-write-error' then
            vim.api.nvim_buf_set_name(0, root .. '/missing-parent/cannot-save.txt')
          end
          vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'unsaved text must survive' })
          local quit_ok = pcall(vim.cmd, vim.env.TERMS_QUIT_COMMAND)
          assert(not quit_ok, 'quit should have been canceled')
          assert(vim.fn.jobwait({ one.job, two.job }, 0)[1] == -1)
          assert(vim.fn.jobwait({ one.job, two.job }, 0)[2] == -1)
          report.canceled_preserved_jobs = true
          vim.bo.modified = false
        end
        vim.api.nvim_create_autocmd('VimLeavePre', {
          once = true,
          callback = function()
            report.reached_leave = true
            report.messages = vim.api.nvim_exec2('messages', { output = true }).output
            save()
          end,
        })
        local command = scenario:match('^cancel%-') and 'qa!' or (vim.env.TERMS_QUIT_COMMAND or 'wqa')
        local quit_ok, quit_err = pcall(vim.cmd, command)
        -- A successful quit never returns. The force-quit below is only
        -- test cleanup; the recorded failure still fails the parent test.
        report.error = quit_ok and 'quit returned without exiting' or tostring(quit_err)
      end, debug.traceback)
      if not ok then report.error = err end
      save()
      vim.cmd('qa!')
    end, 20)
  end,
})
