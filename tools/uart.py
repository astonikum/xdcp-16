"""Send the unframed XDCP-16 image through a POSIX serial port."""
import os
from pathlib import Path
import sys
import termios


def send(port, image):
    if not 0 < len(image) <= 4096 or len(image) % 2:
        raise ValueError("expected 1..2048 complete words")
    fd = os.open(port, os.O_RDWR | os.O_NOCTTY | os.O_NONBLOCK)
    try:
        old = termios.tcgetattr(fd)
        opts = termios.tcgetattr(fd)
        opts[:6] = [0, 0, termios.CS8 | termios.CLOCAL | termios.CREAD,
                    0, termios.B115200, termios.B115200]
        termios.tcsetattr(fd, termios.TCSANOW, opts)
        try:
            os.set_blocking(fd, True)
            pending = memoryview(image)
            while pending:
                count = os.write(fd, pending)
                if count == 0:
                    raise OSError("short serial write")
                pending = pending[count:]
            termios.tcdrain(fd)
        finally:
            termios.tcsetattr(fd, termios.TCSANOW, old)
    finally:
        os.close(fd)


if __name__ == "__main__":
    send(sys.argv[1], Path("build/firmware.bin").read_bytes())
    print("Sent. Set RUN high.")
