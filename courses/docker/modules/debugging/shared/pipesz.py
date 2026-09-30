# how big a pipe is, and how many bytes wait in it: pipesz.py FIFO
import fcntl, os, struct, sys, termios
fd = os.open(sys.argv[1], os.O_RDONLY | os.O_NONBLOCK)
cap = fcntl.fcntl(fd, 1032)  # F_GETPIPE_SZ
n = struct.unpack("i", fcntl.ioctl(fd, termios.FIONREAD, b"\0\0\0\0"))[0]
print("capacity %d bytes, waiting %d bytes" % (cap, n))
