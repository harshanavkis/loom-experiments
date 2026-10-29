#!/usr/bin/env python3
# Minimal serial console for the N8550 (adric) on christina's /dev/ttyUSB0,
# 115200 8N1, no flow control. Sends each argument as one line (CR-terminated)
# and prints what the switch answers within WAIT seconds per line.
# usage: sudo python3 console.py [--wait S] 'line1' 'line2' ...
import os, sys, termios, tty, time, select
args = sys.argv[1:]
wait = 2.0
if args[:1] == ['--wait']:
    wait = float(args[1]); args = args[2:]
fd = os.open('/dev/ttyUSB0', os.O_RDWR | os.O_NOCTTY | os.O_NONBLOCK)
tty.setraw(fd)
a = termios.tcgetattr(fd)
a[2] &= ~termios.CRTSCTS
a[4] = a[5] = termios.B115200
termios.tcsetattr(fd, termios.TCSANOW, a)
def drain(sec):
    out, end = b'', time.time() + sec
    while time.time() < end:
        r, _, _ = select.select([fd], [], [], 0.1)
        if r:
            try:
                out += os.read(fd, 65536)
            except BlockingIOError:
                pass
    return out.decode(errors='replace')
sys.stdout.write(drain(0.3))
for line in args:
    os.write(fd, (line + '\r').encode())
    sys.stdout.write(drain(wait))
sys.stdout.flush()
