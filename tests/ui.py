"""Exercise a real embedded Neovim UI; optionally capture its actual screen grid.

Run: python tests/ui.py [--screenshots] [--font /path/to/monospace.ttf]
Only screenshot capture requires Pillow; the UI tests use the standard library.
"""
import argparse
import os
from pathlib import Path
import shutil
import struct
import subprocess
import tempfile
import time


def pack(value):
    if value is None:
        return b'\xc0'
    if isinstance(value, bool):
        return b'\xc3' if value else b'\xc2'
    if isinstance(value, int):
        return b'\xd3' + struct.pack('>q', value)
    if isinstance(value, str):
        raw = value.encode('utf-8')
        return b'\xdb' + struct.pack('>I', len(raw)) + raw
    if isinstance(value, (list, tuple)):
        return b'\xdd' + struct.pack('>I', len(value)) + b''.join(pack(v) for v in value)
    if isinstance(value, dict):
        return b'\xdf' + struct.pack('>I', len(value)) + b''.join(pack(k) + pack(v) for k, v in value.items())
    raise TypeError(value)


class Screen:
    def __init__(self):
        self.cells = []
        self.attrs = {}
        self.fg, self.bg = 0xcdd6f4, 0x1e1e2e

    def redraw(self, events):
        for name, *calls in events:
            for args in calls:
                if name == 'grid_resize' and args[0] == 1:
                    self.cells = [[(' ', 0)] * args[1] for _ in range(args[2])]
                elif name == 'grid_clear' and args[0] == 1:
                    self.cells = [[(' ', 0)] * len(row) for row in self.cells]
                elif name == 'default_colors_set':
                    self.fg, self.bg = args[:2]
                elif name == 'hl_attr_define':
                    self.attrs[args[0]] = args[1]
                elif name == 'grid_line' and args[0] == 1:
                    _, row, col, cells, *_ = args
                    attr = 0
                    for cell in cells:
                        if len(cell) > 1:
                            attr = cell[1]
                        for _ in range(cell[2] if len(cell) > 2 else 1):
                            self.cells[row][col] = (cell[0], attr)
                            col += 1
                elif name == 'grid_scroll' and args[0] == 1:
                    _, top, bottom, left, right, rows, cols = args
                    old = [row[:] for row in self.cells]
                    for row in range(top, bottom):
                        for col in range(left, right):
                            r, c = row + rows, col + cols
                            self.cells[row][col] = old[r][c] if top <= r < bottom and left <= c < right else (' ', 0)

    def save(self, path, font_path):
        from PIL import Image, ImageDraw, ImageFont
        font = ImageFont.truetype(font_path, 18)
        cw, ch = round(font.getlength('M')), 24
        image = Image.new('RGB', (len(self.cells[0]) * cw, len(self.cells) * ch))
        draw = ImageDraw.Draw(image)

        def rgb(value):
            return ((value >> 16) & 255, (value >> 8) & 255, value & 255)

        for row, cells in enumerate(self.cells):
            for col, (text, attr) in enumerate(cells):
                style = self.attrs.get(attr, {})
                fg, bg = style.get('foreground', self.fg), style.get('background', self.bg)
                if style.get('reverse'):
                    fg, bg = bg, fg
                draw.rectangle((col * cw, row * ch, (col + 1) * cw - 1, (row + 1) * ch - 1), fill=rgb(bg))
                if text:
                    draw.text((col * cw, row * ch), text, font=font, fill=rgb(fg))
        path.parent.mkdir(parents=True, exist_ok=True)
        image.save(path)


class Nvim:
    def __init__(self, executable, cwd, env):
        self.process = subprocess.Popen([executable, '--embed', '-u', 'NONE', '-i', 'NONE', '-n'],
                                        cwd=cwd, env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                        stderr=subprocess.DEVNULL)
        self.seq = 0
        self.screen = Screen()

    def read(self, size):
        data = self.process.stdout.read(size)
        if len(data) != size:
            raise EOFError('Neovim exited unexpectedly')
        return data

    def unpack(self):
        tag = self.read(1)[0]
        if tag < 128:
            return tag
        if tag >= 224:
            return tag - 256
        if 160 <= tag < 192:
            return self.read(tag - 160).decode('utf-8')
        if 144 <= tag < 160:
            return [self.unpack() for _ in range(tag - 144)]
        if 128 <= tag < 144:
            return {self.unpack(): self.unpack() for _ in range(tag - 128)}
        if tag in (192, 194, 195):
            return {192: None, 194: False, 195: True}[tag]
        numbers = {202: ('>f', 4), 203: ('>d', 8), 204: ('>B', 1), 205: ('>H', 2), 206: ('>I', 4),
                   207: ('>Q', 8), 208: ('>b', 1), 209: ('>h', 2), 210: ('>i', 4), 211: ('>q', 8)}
        if tag in numbers:
            fmt, size = numbers[tag]
            return struct.unpack(fmt, self.read(size))[0]
        sizes = {196: ('>B', 1), 197: ('>H', 2), 198: ('>I', 4), 217: ('>B', 1),
                 218: ('>H', 2), 219: ('>I', 4), 220: ('>H', 2), 221: ('>I', 4),
                 222: ('>H', 2), 223: ('>I', 4)}
        if tag in sizes:
            fmt, size = sizes[tag]
            count = struct.unpack(fmt, self.read(size))[0]
            if tag in (196, 197, 198, 217, 218, 219):
                return self.read(count).decode('utf-8', errors='replace')
            if tag in (220, 221):
                return [self.unpack() for _ in range(count)]
            return {self.unpack(): self.unpack() for _ in range(count)}
        if tag in (212, 213, 214, 215, 216):
            return ('ext', self.read(1), self.read({212: 1, 213: 2, 214: 4, 215: 8, 216: 16}[tag]))
        if tag in (199, 200, 201):
            fmt, size = {199: ('>B', 1), 200: ('>H', 2), 201: ('>I', 4)}[tag]
            count = struct.unpack(fmt, self.read(size))[0]
            return ('ext', self.read(1), self.read(count))
        raise ValueError('Unsupported MessagePack tag: ' + str(tag))

    def request(self, method, *args):
        self.seq += 1
        seq = self.seq
        self.process.stdin.write(pack([0, seq, method, list(args)]))
        self.process.stdin.flush()
        while True:
            result = self.unpack()
            if result[0] == 2 and result[1] == 'redraw':
                self.screen.redraw(result[2])
            if result[0] == 1 and result[1] == seq:
                if result[2]:
                    raise RuntimeError(result[2])
                return result[3]

    def lua(self, code, *args):
        return self.request('nvim_exec_lua', code, list(args))

    def input(self, keys):
        self.request('nvim_input', keys)
        time.sleep(.12)

    def capture(self, path, font):
        self.lua("vim.cmd('redraw!')")
        time.sleep(.1)
        self.lua('return true')  # Drain screen events before writing the image.
        self.screen.save(path, font)

    def close(self):
        try:
            if self.process.poll() is None:
                self.lua("vim.api.nvim_exec_autocmds('VimLeavePre', {group='Terms'})")
        finally:
            self.process.terminate()
            self.process.wait(timeout=5)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--screenshots', action='store_true')
    parser.add_argument('--font')
    parser.add_argument('--nvim', default=shutil.which('nvim'))
    parser.add_argument('--nui', default=os.environ.get('TERMS_NUI_PATH'))
    parser.add_argument('--snacks', default=os.environ.get('TERMS_SNACKS_PATH'))
    args = parser.parse_args()
    plugin = Path(__file__).resolve().parents[1]
    assert args.nvim, 'Neovim is required'
    font = args.font or ('C:/Windows/Fonts/CascadiaMono.ttf' if os.name == 'nt'
                         else '/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf')
    if args.screenshots:
        assert Path(font).is_file(), 'Pass --font with a monospace TrueType font'
    with tempfile.TemporaryDirectory(prefix='terms-ui-') as temporary:
        root = Path(temporary)
        project = root / 'terms.nvim-demo'
        project.mkdir()
        env = dict(os.environ, HOME=str(root), USERPROFILE=str(root), NVIM_LOG_FILE=str(root / 'nvim.log'))
        nvim = Nvim(args.nvim, project, env)
        try:
            nvim.request('nvim_ui_attach', 128, 38, {'rgb': True, 'ext_linegrid': True})
            nvim.lua('''
              local plugin,nui,snacks=...
              vim.opt.rtp:prepend(plugin)
              local lazy=vim.fn.stdpath('data') .. '/lazy/'
              vim.opt.rtp:prepend(nui ~= '' and nui or (lazy .. 'nui.nvim'))
              vim.opt.rtp:prepend(snacks ~= '' and snacks or (lazy .. 'snacks.nvim'))
              vim.o.more=false; vim.o.termguicolors=true
              vim.cmd('colorscheme habamax')
              vim.api.nvim_set_hl(0,'Normal',{fg='#cdd6f4',bg='#1e1e2e'})
              vim.api.nvim_set_hl(0,'NormalFloat',{fg='#cdd6f4',bg='#181825'})
              vim.api.nvim_set_hl(0,'FloatBorder',{fg='#89b4fa',bg='#181825'})
              vim.api.nvim_set_hl(0,'StatusLine',{fg='#cdd6f4',bg='#313244'})
              vim.api.nvim_buf_set_name(0,'README.md')
              vim.api.nvim_buf_set_lines(0,0,-1,false,{'# terms.nvim','','Project terminals for Neovim.',
                '', 'Hide and reopen shells without losing their state.', '', 'One visible terminal. Independent processes.'})
              vim.bo.filetype='markdown'; vim.bo.modified=false
              vim.env.PROMPT='demo$G '
              require('snacks').setup({picker={enabled=true}})
              local core=require('terms')
              core.setup({shell=vim.fn.has('win32')==1 and {'cmd.exe','/d','/q','/k'} or {'/bin/sh'}})
              _G.ui_one=core.new({name='api'})
              _G.ui_two=core.new({name='build'})
              _G.ui_exited=core.new({name='tests',shell=vim.fn.has('win32')==1
                and {'cmd.exe','/d','/c','echo Demo task completed'} or {'/bin/sh','-c','echo Demo task completed'}})
            ''', str(plugin), args.nui or '', args.snacks or '')
            time.sleep(.4)
            nvim.lua("assert(vim.wait(3000,function() return _G.ui_exited.status=='exited' end));require('terms').show(_G.ui_one.id)")
            nvim.input('iecho Project shell is ready.<CR>')
            time.sleep(.2)
            assert nvim.lua("return vim.tbl_contains(vim.api.nvim_buf_get_lines(_G.ui_one.buf,0,-1,false),'Project shell is ready.')"), 'PTY input/output failed'
            assert nvim.lua("return vim.api.nvim_get_mode().mode=='t'")
            nvim.request('nvim_ui_try_resize', 120, 36)
            time.sleep(.2)
            assert nvim.lua("return vim.api.nvim_get_mode().mode=='t'"), 'resize interrupted shell input'
            nvim.input('<C-q>tn')
            assert nvim.lua("return vim.api.nvim_get_current_buf()==_G.ui_two.buf")
            nvim.input('tp')
            assert nvim.lua("return vim.api.nvim_get_current_buf()==_G.ui_one.buf")
            if args.screenshots:
                nvim.capture(plugin / 'docs/images/terminal.png', font)
            print('PASS real PTY input, output, resize and terminal switching', flush=True)

            nvim.lua("require('terms').show(_G.ui_exited.id);require('terms').manage()")
            if args.screenshots:
                nvim.capture(plugin / 'docs/images/manager.png', font)
            nvim.input('s')
            assert nvim.lua("return _G.ui_exited.status=='running' and require('terms.manager').current ~= nil and not require('terms.view').visible"), 'manager restart failed'
            nvim.input('q')
            assert nvim.lua("return require('terms.view').visible")
            print('PASS manager restarts an exited terminal and returns to its panel', flush=True)

            nvim.lua("require('terms').pick()")
            time.sleep(.3)
            if args.screenshots:
                nvim.capture(plugin / 'docs/images/picker.png', font)
            nvim.lua("vim.ui.input=function(_,cb)cb('renamed demo')end;Snacks.picker.get()[1]:action('terminal_rename')")
            time.sleep(.25)
            nvim.input('<Esc>')
            assert nvim.lua("return #Snacks.picker.get()==0 and require('terms.view').visible"), 'rename/cancel lost original terminal'
            nvim.lua("require('terms').pick()")
            time.sleep(.25)
            nvim.lua("Snacks.picker.get()[1]:action('terminal_restart')")
            time.sleep(.1)
            assert nvim.lua("return #Snacks.picker.get()==1"), 'running restart closed picker'
            nvim.input('<Esc>')
            assert nvim.lua("return require('terms.view').visible")
            print('PASS real Snacks rename/cancel restoration and refused restart', flush=True)
            nvim.lua('''
              local opts=vim.deepcopy(require('terms.config').options)
              opts.manager.keys.terminate='x'; opts.manager.keys.close='<F8>'
              opts.manager.keys.new=false; opts.picker_keys.rename='<F6>'
              opts.picker_keys.terminate=false
              require('terms').setup(opts)
              require('terms').manage()
            ''')
            nvim.input('x')
            assert nvim.lua("return require('terms.manager').current.pending ~= nil")
            nvim.input('n<F8>')
            assert nvim.lua("return require('terms.manager').current==nil and require('terms.view').visible")
            nvim.lua("require('terms').pick()")
            time.sleep(.25)
            nvim.input('<F6>')
            time.sleep(.2)
            nvim.input('<Esc>')
            assert nvim.lua("return #Snacks.picker.get()==0 and require('terms.view').visible")
            print('PASS actual custom manager and Snacks picker key bindings', flush=True)
        finally:
            nvim.close()


if __name__ == '__main__':
    main()
