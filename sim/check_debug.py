"""Exercise the debugger against the display firmware, without an HTTP client."""
from debug import Simulator


sim = Simulator()
try:
    assert sim.command('cycle')['cycles'] == 1
    sim.command('core', 1)
    step = sim.command('step')
    assert step['cores'][1]['retired'] == 1
    assert step['cores'][0]['retired'] >= 1
    sim.command('reset')
    sim.advance(100, 0)
    assert sim.state['stop'] and sim.state['cores'][1]['pc'] == 0
    sim.advance(20000)
    assert sim.halted and sim.state['led'] == 0 and sim.screen.frames == 6
    for x, y, color in [(0, 0, 0x10e4), (52, 72, 0x67f7), (120, 120, 0xffff), (72, 150, 0xfda0)]:
        pos = (240*y+x)*3
        r, g, b = sim.screen.rgb[pos:pos+3]
        assert ((r >> 3) << 11 | (g >> 2) << 5 | b >> 3) == color
    print('PASS debugger: step, reset, breakpoint, RGB565 display')
finally:
    sim.close()
