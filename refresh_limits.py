#!/usr/bin/env python3
"""Asks the T3 Code on this machine to check Claude's limits now, as the
refresh button on its Limits page does. Exits 0 once T3 has done so. Takes the
name T3 gives the Claude account. Whoever runs this keeps the checks apart: T3
does one for every time it is asked.

It signs in with a read-only session of two minutes from `t3 auth session
issue`, which is taken back at the end and never written down or printed.
"""
import base64, json, os, socket, struct, subprocess, sys, time

HOME = os.environ.get("T3CODE_HOME") or os.path.expanduser("~/.t3")
LIMIT = 40
LONGEST = 4_000_000  # of one message, however many pieces it comes in


def t3(*args):
    return subprocess.run(["t3", "auth", "session", *args], capture_output=True, text=True, timeout=20, check=True).stdout


def connect(port, token):
    s = socket.create_connection(("127.0.0.1", port), timeout=5)
    key = base64.b64encode(os.urandom(16)).decode()
    s.sendall((f"GET /ws?{QUERY} HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
               f"Sec-WebSocket-Key: {key}\r\nSec-WebSocket-Version: 13\r\nAuthorization: Bearer {token}\r\n\r\n").encode())
    head = b""
    while b"\r\n\r\n" not in head:
        more = s.recv(1)
        if not more or len(head) > 16384:
            raise ConnectionError("no answer")
        head += more
    if b" 101 " not in head.split(b"\r\n")[0]:
        raise ConnectionError(head.split(b"\r\n")[0].decode("ascii", "replace"))
    return s


def send(s, text, op=1):
    data, mask = text.encode() if isinstance(text, str) else text, os.urandom(4)
    size = bytes([0x80 | len(data)]) if len(data) < 126 else bytes([0x80 | 126]) + struct.pack(">H", len(data))
    s.sendall(bytes([0x80 | op]) + size + mask + bytes(b ^ mask[i % 4] for i, b in enumerate(data)))


def exactly(s, n):
    out = b""
    while len(out) < n:
        more = s.recv(n - len(out))
        if not more:
            raise ConnectionError("closed")
        out += more
    return out


def messages(s, end):
    whole = b""
    while time.time() < end:
        s.settimeout(max(0.1, end - time.time()))
        first, second = exactly(s, 2)
        n = second & 127
        if n > 125:
            n = struct.unpack(">H" if n == 126 else ">Q", exactly(s, 2 if n == 126 else 8))[0]
        if len(whole) + n > LONGEST:
            raise ConnectionError("too long")
        data, op = exactly(s, n), first & 15
        if op == 8:
            raise ConnectionError("closed")
        if op == 9:
            send(s, data, 10)
        elif op < 3:
            whole += data
            if first & 128:
                got = json.loads(whole)
                whole = b""
                yield from got if isinstance(got, list) else [got]


QUERY = "orchestrationProtocol=2"


def main(account):
    with open(HOME + "/userdata/server-runtime.json") as f:
        port = int(json.load(f)["port"])
    session = json.loads(t3("issue", "--scope", "orchestration:read", "--ttl", "2m", "--label", "Daifuku", "--json"))
    try:
        s = connect(port, session["token"])
        send(s, json.dumps({"_tag": "Request", "id": "1", "tag": "server.refreshProviders", "headers": [],
                            "payload": {"instanceId": account, "limitsOnly": True, "fresh": True, "omitProviders": True}}))
        for m in messages(s, time.time() + LIMIT):
            if m.get("_tag") == "Ping":
                send(s, '{"_tag":"Pong"}')
            elif m.get("_tag") == "Exit":
                return 0 if m.get("exit", {}).get("_tag") == "Success" else 2
            elif m.get("_tag") in ("Defect", "ClientProtocolError"):
                return 3
        return 4
    finally:
        t3("revoke", session["sessionId"])


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1]))
    except Exception as e:
        print("refresh_limits: " + type(e).__name__, file=sys.stderr)
        sys.exit(1)
