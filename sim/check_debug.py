"""Exercise the debugger against the display firmware, without an HTTP client."""
from debug import Screen, Simulator


for endpoints, points in [
    ((4, 1, 1, 3), [(4, 1), (3, 2), (2, 2), (1, 3)]),
    ((0, 4, 2, 0), [(0, 4), (1, 3), (1, 2), (2, 1), (2, 0)]),
    ((239, 239, 0, 0), [(n, n) for n in range(240)]),
    ((9, 3, 9, 0), [(9, n) for n in range(4)]),
    ((239, 239, 239, 239), [(239, 239)]),
    ((0, 0, 240, 2), []),
]:
    screen = Screen()
    for word in (4, *endpoints, 0xf800):
        screen.receive(word)
    expected = bytearray(240 * 240 * 3)
    for x, y in points:
        expected[3 * (240*y+x)] = 255
    assert screen.rgb == expected and screen.frames == bool(points), endpoints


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
