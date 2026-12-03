# terms.nvim

Project terminals for Neovim: persistent shells, a centered NUI window, a
keyboard-driven manager, and an optional Snacks picker.

![A running project terminal](docs/images/terminal.png)

## Features

- Independent terminal collections for each Git root, or working directory outside Git.
- Multiple shell processes; one visible terminal with a separate title and optional backdrop.
- Hide, reopen, rename, and switch terminals without restarting their processes.
- Start shells in Neovim's current working directory, including project subdirectories.
- Open and switch in Normal mode. Press `i` to type; resizing preserves input mode.
- Manage, confirm termination, and restart exited terminals from one list.
- Customize terminal, manager, and picker action keys.
- Stop every managed job on actual Neovim exit; canceled quits preserve running jobs.

## Requirements

- Neovim **0.12+**.
- [nui.nvim](https://github.com/MunifTanjim/nui.nvim), required for all plugin windows.
- An executable shell. Windows selects `pwsh.exe`, `powershell.exe`, then `cmd.exe`.
  Linux/macOS uses an executable `$SHELL`, falling back to `/bin/sh`.
- Optional: [snacks.nvim](https://github.com/folke/snacks.nvim) with its picker enabled.
  Otherwise terminal selection uses `vim.ui.select`.

## Installation

With [lazy.nvim](https://github.com/folke/lazy.nvim):

```lua
{
  'sin1111yi/terms.nvim',
  cmd = 'Terms',
  dependencies = {
    'MunifTanjim/nui.nvim',
    -- Optional:
    -- { 'folke/snacks.nvim', opts = { picker = { enabled = true } } },
  },
  opts = {},
  keys = {
    { '<leader>tt', '<cmd>Terms toggle<CR>', desc = 'Toggle terminal' },
    { '<leader>ta', '<cmd>Terms new<CR>', desc = 'New terminal' },
    { '<leader>tn', '<cmd>Terms next<CR>', desc = 'Next terminal' },
    { '<leader>tp', '<cmd>Terms prev<CR>', desc = 'Previous terminal' },
    { '<leader>tl', '<cmd>Terms pick<CR>', desc = 'Terminal picker' },
    { '<leader>tm', '<cmd>Terms manage<CR>', desc = 'Terminal manager' },
  },
}
```

Global mappings are examples, not installed by the plugin itself. Define your
Leader before lazy.nvim setup. Without lazy.nvim, add the plugin and NUI to
`runtimepath`, then call `require('terms').setup({})`.

## Terminal interaction

| Default key | Mode | Action |
|-------------|------|--------|
| `i` | Normal | Start shell input using Neovim's native terminal command |
| `tn` / `tp` | Normal | Next / previous terminal in this project |
| `q` | Normal | Hide the terminal |
| `Esc` | Normal / terminal input | Hide the terminal, preserving its process |
| `Ctrl-Q` | Terminal input | Return to Normal mode |

The native `Ctrl-\ Ctrl-N` also returns to Normal mode. Leader mappings work
in Normal mode. Opening, reopening, and switching deliberately enter Normal
mode; resizing preserves the current mode and editing focus.

The title bar marks the selected terminal with brackets, for example
`[1 powershell]`, using the theme's `Title` highlight. Other terminal names
use the gray `NonText` highlight. Override `TermsTitleActive` and
`TermsTitleInactive` to customize these colors.

## Manager

Run `:Terms manage` to manage the current project's terminals. The list shows
stable IDs, names, status, and launch directories. The active terminal has `*`.

![Terminal manager with running and exited shells](docs/images/manager.png)

| Default key | Action |
|-------------|--------|
| `j` / `k`, Down / Up | Select a terminal |
| Enter | Open the selection; confirm if termination is pending |
| `a` | Create a terminal |
| `r` | Rename the selection |
| `i` | Toggle details |
| `s` | Restart an exited terminal; keep the manager open |
| `d` | Request termination of the selected terminal |
| `y` / Enter | Confirm termination |
| `n` | Cancel pending termination |
| `q` / Esc | Cancel pending termination, or return to the previous panel |

Confirmation names the exact target. Navigation and other actions cannot
change it while confirmation is pending. Restarting a running terminal is
refused without interrupting its process. Hints reflect configured bindings.

There is no termination Ex command or terminal-local termination mapping.
Use the manager or picker to terminate a shell with confirmation.

## Picker

`:Terms pick` opens Snacks when available. Search by name, ID, launch directory,
or status; preview the last 200 buffer lines. Enter opens a terminal. Esc
cancels and restores the previous panel, including after rename or termination
confirmation. A refused restart keeps the picker open.

![Snacks terminal picker and output preview](docs/images/picker.png)

| Default key | Action |
|-------------|--------|
| `Ctrl-A` | Create a terminal |
| `Ctrl-R` | Rename, then return to the picker |
| `Ctrl-X` | Open the manager's termination confirmation, then return |
| `Ctrl-S` | Restart an exited terminal |

The `vim.ui.select` fallback supports selecting or creating terminals. Use the
manager for other operations. `picker_keys` customizes Snacks actions only.

## Configuration

Defaults, passed as `opts` with lazy.nvim or to `require('terms').setup()`:

```lua
{
  shell = nil, -- Automatic detection; or { 'pwsh.exe', '-NoLogo' }
  picker = 'auto', -- 'auto', 'snacks', or 'builtin'
  window = {
    width = 0.80, -- Fraction in (0, 1]
    height = 0.65,
    border = 'rounded',
    backdrop = { enabled = true, blend = 40 }, -- 0 opaque, 100 transparent
  },
  keys = {
    n = { hide = { '<Esc>', 'q' }, next = 'tn', prev = 'tp' },
    t = { hide = '<Esc>', normal = '<C-q>' },
  },
  manager = {
    keys = {
      down = { 'j', '<Down>' }, up = { 'k', '<Up>' },
      close = { 'q', '<Esc>' }, open = '<CR>',
      new = 'a', rename = 'r', details = 'i', terminate = 'd', restart = 's',
      confirm = 'y', cancel = 'n',
    },
  },
  picker_keys = {
    cancel = '<Esc>', new = '<C-a>', rename = '<C-r>',
    terminate = '<C-x>', restart = '<C-s>',
  },
}
```

Each action accepts one key string, a list of keys, or `false` to disable it.
Omitted actions inherit defaults; lists replace the action's entire default
list. Duplicate bindings within a mode or action group are rejected.
`keys.n` means terminal Normal mode; `keys.t` means terminal input mode.

For example:

```lua
opts = {
  keys = {
    n = { next = '<Tab>', prev = '<S-Tab>' },
    t = { normal = 'jk', hide = '<C-h>' },
  },
  manager = { keys = { restart = 'R', terminate = 'x' } },
  picker_keys = { rename = '<F6>', terminate = false },
}
```

Terminal and manager mappings are buffer-local. Re-running `setup()` updates
existing terminal bindings across projects without restarting jobs. Reopen
an existing manager or picker to apply changes to their bindings.

Shell overrides accept an executable path, including spaces, or an argument
list. Invalid explicit shells report an error. Configuration changes affect
new processes; restart uses the current shell configuration and the terminal's
original launch directory.

## Commands and Lua API

| Command | Behavior |
|---------|----------|
| `:Terms` / `:Terms toggle` | Show/hide the last terminal; create if empty |
| `:Terms new` | Create a shell in the current working directory |
| `:Terms show [id]` | Open a project-local terminal |
| `:Terms hide` | Hide the panel and restore editing focus |
| `:Terms next` / `:Terms prev` | Cycle within the project |
| `:Terms pick` | Search and preview terminals |
| `:Terms manage` | Open the terminal manager |
| `:Terms rename [id]` | Rename without replacing the process |
| `:Terms restart [id]` | Restart an exited terminal |
| `:checkhealth terms` | Check Neovim, configuration, shell, NUI, and picker availability |

The terminal commands are also methods on `require('terms')`. Additional API:

```lua
local terms = require('terms')
terms.new({ cwd = '/path/to/project', name = 'build', shell = { '/bin/bash' } })
local terminals = terms.list() -- Snapshots of the current project's terminals
```

IDs are stable within each project and are not reused after deletion. Git
worktrees are recognized through `.git` files. Hiding or switching preserves
the shell's current directory and environment. Displayed directories are
launch directories, not live shell `pwd` values.

Collections last for the current Neovim session. Actual exit stops managed
PTY jobs from every project, including hidden terminals. Modified buffers or
failed writes that cancel exit leave those jobs running. No shell process
is restored from a workspace session file.

## Development and validation

From the plugin checkout:

```sh
nvim --headless -u NONE -i NONE -n -l tests/run.lua
nvim --headless -u NONE -i NONE -n -l tests/quit.lua
python tests/ui.py
git diff --check
```

Tests expect NUI in Neovim's `data/lazy/nui.nvim`; set `TERMS_NUI_PATH` for
another checkout. UI tests also need Snacks under `data/lazy/snacks.nvim`, or
`TERMS_SNACKS_PATH`. Tests create disposable shells and temporary projects.
The exit suite uses real child Neovim processes, including canceled quits.

Screenshots above come from a real embedded Neovim screen grid, using a demo
project and shell output. To regenerate them, install Pillow and run:

```sh
python tests/ui.py --screenshots --font /path/to/monospace.ttf
```

On Windows, Cascadia Mono is used by default; on Linux, DejaVu Sans Mono.
The renderer captures actual Neovim cells and highlight colors. After updating
NUI, rerun exit and UI tests because the popup adapter customizes its QuitPre
lifecycle.

## License

GNU General Public License v3.0 only (`GPL-3.0-only`). See [LICENSE](LICENSE).
