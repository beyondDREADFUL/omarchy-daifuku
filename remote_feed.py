#!/usr/bin/env python3
"""Runs feed.sh on a linked machine over ssh and passes its lines on, each only
once it is whole and no longer than LIMIT. The shell keeps a line in memory
until it ends, so a machine that sends one without an end is cut off here
instead. Takes the ssh host and the path of feed.sh.

ssh goes when this does, however this ends.
"""
import ctypes, signal, subprocess, sys

# Fifty threads with 36 steps each, every text as long as feed.sh lets it be and
# in the widest letters, stay under this. An ordinary line is a few thousand.
LIMIT = 2 * 1024 * 1024


def with_parent():
    ctypes.CDLL(None).prctl(1, signal.SIGKILL)  # PR_SET_PDEATHSIG


def main(host, feed):
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))
    with open(feed, "rb") as script:
        ssh = subprocess.Popen(
            ["ssh", "-o", "BatchMode=yes", "-o", "ConnectTimeout=5", "-o", "ServerAliveInterval=10",
             "-o", "ServerAliveCountMax=2", "--", host, "sh", "-s"],
            stdin=script, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, preexec_fn=with_parent)
    try:
        while line := ssh.stdout.readline(LIMIT + 1):
            if len(line) > LIMIT:
                print("remote_feed: a line was too long", file=sys.stderr)
                return 1
            if not line.endswith(b"\n"):
                break  # cut off midway
            sys.stdout.buffer.write(line)
            sys.stdout.buffer.flush()
        return ssh.wait()
    finally:
        ssh.kill()
        ssh.wait()


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1], sys.argv[2]))
    except BrokenPipeError:
        sys.exit(1)
