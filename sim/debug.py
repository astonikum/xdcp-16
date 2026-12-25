"""Local XDCP-16 debugger. Icarus runs the RTL; Python controls the simulation clock."""
import argparse
import json
import os
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import struct
import subprocess
import threading
import time
import webbrowser


SPEEDS = (1, 10, 100, 1000, 10000, 50000)
ROOT = Path(__file__).resolve().parents[1]
WEB = ROOT / 'sim/web'


def disassemble(word):
    op = word >> 12
    d, s = f'R{word >> 9 & 7}', f'R{word >> 6 & 7}'
    imm = ((word + 256) & 511) - 256
    offset = ((word + 32) & 63) - 32
    if word <= 2:
        return ('NOP', 'HALT', 'WAIT')[word]
    if op == 4 and word & 63 <= 12:
        name = 'MOV ADD SUB AND OR XOR SHL SHR SAR SLTU SLT EQ NOT'.split()[word & 63]
        return f'{name} {d}, {s}'
    return {1: f'LI {d}, {imm}', 2: f'HI {d}, 0x{word & 255:02X}', 3: f'ADDI {d}, {imm}',
            5: f'LD {d}, [{s}{offset:+}]', 6: f'ST {d}, [{s}{offset:+}]',
            7: f'BZ {d}, {imm:+}', 8: f'BNZ {d}, {imm:+}', 9: f'JMP 0x{word & 4095:04X}',
            10: f'JALR {d}, {s}', 11: f'CID {d}'}.get(op, 'INVALID')


def decode(line):
    if not line.startswith('S '):
        raise RuntimeError(f'vvp: {line or "disconnected"}')
    fields = iter(None if 'x' in v or 'z' in v else int(v, 16) for v in line.lower().split()[1:])

    def read(names):
        return {key: next(fields) for key in names.split()}

    state = read('steps stop cycles led period left tick locked owner pins dir used heads selected busy sclk')
    state['cores'] = []
    for _ in range(2):
        core = read('stage pc ir retired hits misses valid address')
        core['bank'] = [read('value tag word') for _ in range(8)]
        state['cores'].append(core)
    state['ram'] = [next(fields) for _ in range(32)]
    return state


class Screen:
    def __init__(self):
        self.rgb = bytearray(240 * 240 * 3)
        self.packet = []
        self.frames = 0

    def receive(self, word):
        self.packet.append(word)
        opcode = self.packet[0]
        if opcode not in (1, 2, 3, 4):
            self.packet.clear()
            return
        if len(self.packet) < (2, 4, 6, 6)[opcode-1]:
            return
        x, y, w, h = 0, 0, 240, 240
        if opcode == 2:
            x, y = self.packet[1:3]
            w = h = 1
        elif opcode in (3, 4):
            x, y, w, h = self.packet[1:5]
        self.packet.clear()
        if x >= 240 or y >= 240:
            return
        pixel = bytes([(word >> 11)*255//31, ((word >> 5) & 63)*255//63, (word & 31)*255//31])
        if opcode == 4:
            if w < 240 and h < 240:
                self.line(x, y, w, h, pixel)
                self.frames += 1
            return
        if not w or not h:
            return
        row = pixel * min(w, 240-x)
        for line in range(y, min(y+h, 240)):
            start = 3 * (line * 240 + x)
            self.rgb[start:start+len(row)] = row
        self.frames += 1

    def line(self, x, y, end_x, end_y, pixel):
        dx, dy = abs(end_x-x), abs(end_y-y)
        sx, sy = (1 if x < end_x else -1), (1 if y < end_y else -1)
        error = dx - dy
        while True:
            offset = 3 * (240*y + x)
            self.rgb[offset:offset+3] = pixel
            if x == end_x and y == end_y:
                return
            twice = 2 * error
            if twice >= -dy:
                x += sx
                error -= dy
            if twice <= dx:
                y += sy
                error += dx


class Simulator:
    def __init__(self):
        self.lock = threading.Lock()
        self.proc = None
        self.speed, self.core, self.target, self.base = 10000, 0, -1, 0
        self.playing = False
        self.note = ''
        subprocess.run(['iverilog', '-g2012', '-s', 'debug', '-o', 'build/debug',
                        *sorted((ROOT / 'rtl').glob('*.v')), ROOT / 'sim/debug.sv'], check=True)
        self.reset()

    def close(self):
        if self.proc:
            self.proc.stdin.close()
            self.proc.wait(timeout=3)
            self.proc.stdout.close()

    def reset(self):
        self.playing = False
        self.screen = Screen()
        data = Path('build/firmware.bin').read_bytes()
        if not 0 < len(data) <= 4096 or len(data) % 2:
            raise ValueError('Expected 1..2048 words')
        self.program = [(w, disassemble(w)) for w, in struct.iter_unpack('<H', data)]
        self.close()
        self.proc = subprocess.Popen(['vvp', '-n', 'build/debug'], stdin=subprocess.PIPE,
                                     stdout=subprocess.PIPE, text=True)
        self.advance(0)

    def advance(self, count, target=-1):
        print(count, self.core, target, self.base, file=self.proc.stdin, flush=True)
        line = self.proc.stdout.readline()
        while line.startswith('D '):
            self.screen.receive(int(line[2:], 16))
            line = self.proc.stdout.readline()
        self.state = decode(line)
        self.state['frames'] = self.screen.frames
        self.halted = all(c['stage'] == 4 for c in self.state['cores'])
        if self.halted or self.state['stop']:
            self.playing = False
        if self.state['stop'] and target >= 0:
            self.note = 'Точка останова'
        if target == -2 and not self.state['stop']:
            self.note = 'Ожидание · лимит шага'


    def clock(self, done):
        while not done.wait(0.01):
            with self.lock:
                if self.playing:
                    count = min(2500, int((time.monotonic() - self.last) * self.speed))
                    if count > 0:
                        self.last += count / self.speed
                        self.advance(count, self.target)

    def command(self, action='state', value=None):
        with self.lock:
            if action != 'state':
                self.note = ''
            if action == 'run' and not self.halted:
                self.playing = True
                self.last = time.monotonic()
            elif action == 'reset':
                self.reset()
            elif action in ('pause', 'cycle', 'step'):
                self.playing = False
                if action == 'cycle':
                    self.advance(1)
                if action == 'step' and self.state['cores'][self.core]['stage'] != 4:
                    self.advance(70000, -2)
            elif action == 'core' and value in (0, 1):
                self.core = value
            elif action == 'speed' and value in SPEEDS:
                self.speed = value
                self.last = time.monotonic()
            elif action == 'base' and 0 <= value <= 2016:
                self.base = value
                self.advance(0)
            elif action == 'target' and -1 <= value < len(self.program):
                self.target = value
            elif action not in ('state', 'run'):
                raise ValueError('Invalid command')
            return dict(self.state, playing=self.playing, halted=self.halted, note=self.note,
                        speed=self.speed, core=self.core, base=self.base, target=self.target)


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def send(self, data, mime='application/json'):
        self.send_response(200)
        self.send_header('Content-Type', mime + '; charset=utf-8')
        self.send_header('Cache-Control', 'no-store')
        self.send_header('Content-Length', str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        types = {'/': 'text/html', '/style.css': 'text/css', '/app.js': 'text/javascript',
                 '/icons.svg': 'image/svg+xml'}
        if self.path == '/program':
            self.send(json.dumps(self.server.sim.program).encode())
        elif self.path == '/screen':
            with self.server.sim.lock:
                pixels = bytes(self.server.sim.screen.rgb)
            self.send(pixels, 'application/octet-stream')
        elif self.path in types:
            self.send((WEB / (self.path[1:] or 'index.html')).read_bytes(), types[self.path])
        else:
            self.send_error(404)

    def do_POST(self):
        if (self.path != '/api' or self.headers.get('Content-Type') != 'application/json' or
                self.headers.get('Host') != f'127.0.0.1:{self.server.server_port}'):
            return self.send_error(403)
        try:
            size = int(self.headers['Content-Length'])
            if not 0 < size <= 512:
                raise ValueError()
            action, value = json.loads(self.rfile.read(size))
            if not isinstance(action, str) or type(value) is not int:
                raise ValueError()
            state = self.server.sim.command(action, value)
        except (ValueError, TypeError):
            return self.send_error(400)
        self.send(json.dumps(state).encode())



def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--rtc', action='store_true')
    parser.add_argument('--no-browser', action='store_true')
    args = parser.parse_args()
    sim = Simulator()
    options = json.loads(os.getenv('ION_PROJECT_OPTIONS') or '{}')
    sim.command('speed', options.get('speed', 10000))
    with ThreadingHTTPServer(('127.0.0.1', 0), Handler) as server:
        server.sim = sim
        url = f'http://127.0.0.1:{server.server_port}/'
        done = threading.Event()
        worker = threading.Thread(target=sim.clock, args=(done,))
        worker.start()
        try:
            print(url, flush=True)
            if not args.no_browser:
                webbrowser.open(url)
            if args.rtc:
                sim.command('run')
            server.serve_forever()
        except KeyboardInterrupt:
            pass
        finally:
            done.set()
            worker.join()
            sim.close()


if __name__ == '__main__':
    main()
