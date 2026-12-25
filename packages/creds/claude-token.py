"""Runs `claude setup-token` and prints only the token, on stdout.

What Claude shows goes to the terminal until the token appears, and then stops,
so the token is never on screen or in the scrollback. The wide terminal keeps it
on one line.
"""
import fcntl, os, pty, re, select, struct, sys, termios, tty

CMD = os.environ.get("CREDS_CLAUDE", "claude")
pid, fd = pty.fork()
if pid == 0:
    os.execvp(CMD, [CMD, "setup-token"])
fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", 50, 500, 0, 0))

screen = os.open("/dev/tty", os.O_RDWR)
old = termios.tcgetattr(screen)
seen, shown = b"", True
MARK = b"sk-ant-"
try:
    tty.setraw(screen)
    while True:
        ready, _, _ = select.select([fd, screen], [], [])
        if screen in ready:
            os.write(fd, os.read(screen, 1024))
        if fd in ready:
            try:
                data = os.read(fd, 65536)
            except OSError:
                break
            if not data:
                break
            seen += data
            if shown and any(seen.endswith(MARK[:n]) for n in range(3, len(MARK))) or MARK in seen:
                shown = False
            if shown:
                os.write(screen, data)
finally:
    termios.tcsetattr(screen, termios.TCSADRAIN, old)
    os.write(screen, b"\x1b[0m\x1b[?25h\r\n")
os.waitpid(pid, 0)
text = re.sub(rb"\x1b\[[0-9;?]*[ -/]*[@-~]", b"", seen)
found = re.findall(rb"sk-ant-oat[A-Za-z0-9_-]{60,}", text)
if not found:
    sys.exit(1)
print(found[-1].decode())
