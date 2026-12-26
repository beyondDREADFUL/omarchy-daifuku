"""python3 -I test/t3/limits.test.py: what another machine, or T3 Code, may send
at most, and that no ssh is left behind. Uses a pretend ssh; asks nobody."""
import importlib.util, json, os, signal, socket, struct, subprocess, sys, tempfile, threading, time

HERE = os.path.dirname(os.path.abspath(__file__)) + "/../../"


def load(name):
    spec = importlib.util.spec_from_file_location(name, HERE + name + ".py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


sys.dont_write_bytecode = True
limits, feed = load("refresh_limits"), load("remote_feed")


# ---- refresh_limits.py: one message in many pieces.
def piece(data, op, last):
    n = len(data)
    size = bytes([n]) if n < 126 else bytes([126]) + struct.pack(">H", n) if n < 65536 else bytes([127]) + struct.pack(">Q", n)
    return bytes([op | (128 if last else 0)]) + size + data


def hear(pieces):
    a, b = socket.socketpair()
    def tell():
        try:
            for one in pieces:
                a.sendall(one)
        except OSError:
            pass
        a.close()
    threading.Thread(target=tell, daemon=True).start()
    got = []
    try:
        for m in limits.messages(b, time.time() + 10):
            got.append(m)
    except ConnectionError as e:
        return got, str(e)
    finally:
        b.close()
    return got, ""


text = json.dumps({"_tag": "Exit", "x": "æ🍡" * 50}, ensure_ascii=False).encode()
cut = [text[i:i + 7] for i in range(0, len(text), 7)]
whole = [piece(c, 1 if i == 0 else 0, i == len(cut) - 1) for i, c in enumerate(cut)]
assert hear(whole)[0] == [json.loads(text)]
assert hear(whole * 2)[0] == [json.loads(text)] * 2  # it starts afresh after each
big = b" " * 1_000_000
assert hear([piece(big, 1, False)] + [piece(big, 0, False)] * 50) == ([], "too long")
fits = [piece(b"[" + big, 1, False), piece(big, 0, False), piece(big + b"]", 0, True)]
assert hear(fits)[1] == "closed"  # under the limit: heard to its end
print("ok    refresh_limits: messages in pieces")


# ---- remote_feed.py: one line that never ends.
def run(script, out=subprocess.PIPE):
    where = tempfile.mkdtemp()
    with open(where + "/ssh", "w") as f:
        f.write("#!/usr/bin/python3 -I\nimport os, sys, time\nopen(%r, 'w').write(str(os.getpid()))\nw = sys.stdout.buffer\n%s" % (where + "/pid", script))
    os.chmod(where + "/ssh", 0o755)
    p = subprocess.Popen([sys.executable, "-I", HERE + "remote_feed.py", "box", HERE + "feed.sh"], stdout=out, stderr=subprocess.PIPE,
                         env={**os.environ, "PATH": where + ":" + os.environ["PATH"]})
    return p, where + "/pid"


def gone(path):
    for _ in range(40):
        try:
            state = open("/proc/%s/stat" % open(path).read()).read().rsplit(")", 1)[1].split()[0]
        except (FileNotFoundError, ProcessLookupError):
            return True
        if state == "Z":
            return True
        time.sleep(0.05)
    return False


p, pid = run("w.write('{\"a\":\"æ🍡\"}\\n'.encode() * 3); w.flush()\nw.write(b'half')\n")
out, _ = p.communicate(timeout=10)
assert out == '{"a":"æ🍡"}\n'.encode() * 3 and p.returncode == 0, out
p, pid = run("w.write(b'x' * %d + b'\\n')\n" % (feed.LIMIT - 1))
assert len(p.communicate(timeout=10)[0]) == feed.LIMIT
p, pid = run("w.write(b'fine\\n')\nwhile True: w.write(b'x' * 65536)\n")
out, err = p.communicate(timeout=10)
assert out == b"fine\n" and p.returncode == 1 and b"too long" in err and gone(pid)
for how in (signal.SIGTERM, signal.SIGKILL):  # the bar closes it, or crashes
    p, pid = run("w.write(b'fine\\n'); w.flush()\ntime.sleep(60)\n")
    assert p.stdout.readline() == b"fine\n"
    p.send_signal(how)
    p.wait(5)
    assert gone(pid), how
print("ok    remote_feed: long lines, letters, no ssh left behind")
