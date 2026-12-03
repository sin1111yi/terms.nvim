-- Exercise real, non-forced quit commands in disposable Neovim processes.
local plugin = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h')
local nui = vim.env.TERMS_NUI_PATH or (vim.fn.stdpath('data') .. '/lazy/nui.nvim')
local cases = {
  { 'visible', 'wqa' }, { 'hidden', 'wqa' }, { 'manager', 'wqa' },
  { 'save-edits', 'wqa' }, { 'visible', 'qa' }, { 'hidden', 'qa' },
  { 'last-window', 'q' }, { 'close-split', 'wqa' },
  { 'cancel-modified', 'qa' }, { 'cancel-unnamed', 'wqa' },
  { 'cancel-write-error', 'wqa' },
}
local failed = 0
for _, case in ipairs(cases) do
  local root = vim.fn.tempname()
  vim.fn.mkdir(root, 'p')
  local output = {}
  local job = vim.fn.jobstart({
    vim.v.progpath, '--headless', '-u', plugin .. '/tests/quit_fixture.lua', '-i', 'NONE', '-n',
  }, {
    env = {
      TERMS_PLUGIN_ROOT = plugin, TERMS_NUI_PATH = nui,
      TERMS_QUIT_ROOT = root, TERMS_QUIT_SCENARIO = case[1], TERMS_QUIT_COMMAND = case[2],
      NVIM_LOG_FILE = root .. '/nvim.log',
    },
    on_stderr = function(_, lines) vim.list_extend(output, lines) end,
  })
  local status = job > 0 and vim.fn.jobwait({ job }, 10000)[1] or -1
  if status == -1 and job > 0 then vim.fn.jobstop(job) end
  local ok, err = xpcall(function()
    assert(status == 0, 'Neovim exit status ' .. status .. ': ' .. table.concat(output, '\n'))
    local report = vim.json.decode(table.concat(vim.fn.readfile(root .. '/result.json'), '\n'))
    assert(not report.error, report.error)
    assert(report.reached_leave, 'VimLeavePre was not reached')
    assert(not report.messages:find('E948', 1, true) and not report.messages:find('E676', 1, true), report.messages)
    for _, pid in ipairs(report.pids) do
      assert(not vim.uv.kill(pid, 0), 'terminal process survived Neovim exit: ' .. pid)
    end
    if case[1] == 'save-edits' then
      assert(vim.fn.readfile(root .. '/saved.txt')[1] == 'saved before quit')
    elseif case[1] == 'close-split' then assert(report.split_preserved_jobs) end
    if case[1]:match('^cancel%-') then assert(report.canceled_preserved_jobs) end
  end, debug.traceback)
  if ok then print('PASS :' .. case[2] .. ' (' .. case[1] .. ')')
  else failed = failed + 1; print('FAIL ' .. tostring(err)) end
end
print(string.format('Quit integration: %d passed, %d failed', #cases - failed, failed))
if failed > 0 then vim.cmd('cquit 1') end
