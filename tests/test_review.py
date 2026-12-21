#!/usr/bin/env python3
"""Which saved logins may be offered to a page, and idle clients cannot take the service down.
Made-up data, a fake `bw` and a private runtime directory: it never touches a real vault or service.

    python3 tests/test_review.py            # COFRE_TEST_BIN=<path> tests another version of the program
"""
import importlib.machinery, importlib.util, json, os, re, shutil, socket, subprocess, sys, tempfile, threading, time
sys.dont_write_bytecode = True
BIN = os.environ.get("COFRE_TEST_BIN") or os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "bin/cofre-login")
T = tempfile.mkdtemp(prefix="cofre-test-")
with socket.create_server(("127.0.0.1", 0)) as free:
    PORT = free.getsockname()[1]
os.environ.update(XDG_RUNTIME_DIR=T, COFRE_LOGIN_PORTA=str(PORT), COFRE_LOGIN_BW=T + "/bw", PATH=T + ":" + os.environ["PATH"])
ITEMS = [{"id": str(n), "type": 1, "name": "Shop", "login": {"username": u, "password": "made-up", "uris": [{"uri": uri, "match": None}]}}
         for n, (u, uri) in enumerate((("other", "https://bob.github.io"), ("near", "https://www.alice.github.io"), ("exact", "https://alice.github.io")))]
json.dump(ITEMS, open(T + "/items", "w"))
for name, body in (("bw", f'case "$1" in list) cat {T}/items;; status) echo \'{{"status":"locked"}}\';; unlock) echo made-up-session;; esac'),
                   ("omarchy-shell", f'printf "%s\\n" "$3" >> {T}/dialogs')):
    with open(f"{T}/{name}", "w") as f:
        f.write("#!/bin/sh\n" + body + "\n")
    os.chmod(f"{T}/{name}", 0o755)
loader = importlib.machinery.SourceFileLoader("cofre", BIN)
m = importlib.util.module_from_spec(importlib.util.spec_from_loader("cofre", loader)); loader.exec_module(m)
failures = 0


def check(name, ok, extra=""):
    global failures
    failures += not ok
    print(("ok    " if ok else "FAIL  ") + name + ("" if ok else f"   {str(extra)[:300]}"), flush=True)


def wait(f, s=8):
    end = time.time() + s
    while time.time() < end:
        if f():
            return True
        time.sleep(0.02)
    return False


def offered(page, uri, match=None):
    c = m.Cofre()
    c.bw = lambda *a, **k: json.dumps([{"id": "x", "type": 1, "name": "n", "login": {"username": "u", "password": "p", "uris": [{"uri": uri, "match": match}]}}])
    return bool(c.itens_para(page, m.origem_de(page)[1]))


# ---- 1. matching: page, saved address, may it be offered?
for page, uri, want in (
        ("alice.github.io", "bob.github.io", False), ("shop.myshopify.com", "other.myshopify.com", False),
        ("a.s3.amazonaws.com", "b.s3.amazonaws.com", False), ("alice.blogspot.com", "bob.blogspot.com", False),
        ("a.com.tr", "b.com.tr", False), ("a.sp.gov.br", "b.sp.gov.br", False), ("alice.github.io", "github.io", False),
        ("10.0.0.1", "10.1.0.1", False), ("app.alice.github.io", "alice.github.io", True), ("www.bbc.co.uk", "id.bbc.co.uk", True),
        ("accounts.example.com", "example.com", True), ("example.com", "example.com", True)):
    got = offered(f"https://{page}/login", f"https://{uri}")
    check(f"{uri} on {page}: {'offered' if want else 'not offered'}", got == want, got)
check("match «never» is respected", not offered("https://example.com/", "https://example.com", 5))
check("match «exact» is respected", not offered("https://example.com/a", "https://example.com/b", 3))
if hasattr(m, "_registravel"):
    m._registravel = lambda host: None
    check("without the suffix list, only the same address", offered("https://a.example.com/", "https://a.example.com") and not offered("https://a.example.com/", "https://b.example.com"))

# ---- 2. limits, on a real daemon with a fake vault
log = open(T + "/log", "w")
daemon = subprocess.Popen([sys.executable, BIN, "servir"], stdin=subprocess.DEVNULL, stdout=log, stderr=log)
SOCK = T + "/cofre-login.sock"
opened = []


def control():
    for _ in range(100):
        s = socket.socket(socket.AF_UNIX); s.settimeout(8)
        try:
            s.connect(SOCK)
            return s
        except BlockingIOError:  # the accept queue is full for a moment
            s.close(); time.sleep(0.02)
    raise OSError("could not connect")


def http():
    return socket.create_connection(("127.0.0.1", PORT), timeout=8)


def threads():
    return int(re.search(r"Threads:\s+(\d+)", open(f"/proc/{daemon.pid}/status").read())[1])


def closed(s):
    try:
        s.settimeout(0.01)
        return s.recv(1) == b""
    except TimeoutError:
        return False
    except OSError:
        return True


def state_works():
    t = time.monotonic()
    with control() as s:
        s.sendall(b'{"cmd": "estado"}\n')
        return b'"ok": true' in s.recv(4096) and time.monotonic() - t < 1


def http_works():
    t = time.monotonic()
    with http() as s:
        s.sendall(b"OPTIONS /v1/credenciais HTTP/1.1\r\nHost: 127.0.0.1:%d\r\n\r\n" % PORT)
        return s.recv(99).startswith(b"HTTP/1.1 403") and time.monotonic() - t < 1


try:
    assert wait(lambda: os.path.exists(SOCK) and threads() >= 3)
    base = threads()
    for title, connect, works in (("control socket", control, state_works), ("HTTP", http, http_works)):
        for drip in (False, True):
            conns = [connect() for _ in range(120)]; opened += conns
            alive = drip

            def feed():
                while alive:
                    for s in conns:
                        try:
                            s.send(b"{")
                        except OSError:
                            pass
                    time.sleep(0.3)
            threading.Thread(target=feed, daemon=True).start()
            how = f"{title}, 120 clients " + ("sending a byte at a time" if drip else "that never speak")
            check(how + ": a real request is answered", works())
            check(how + ": threads stay capped", wait(lambda: threads() - base <= 17, 2), (base, threads()))
            check(how + ": all dropped within the deadline", wait(lambda: threads() <= base + 1 and all(closed(s) for s in conns), 8), threads())
            alive = False
            for s in conns:
                s.close()
    # ---- 3. the dialog gets the saved address of every option, this site's first
    with control() as s:
        s.sendall(json.dumps({"cmd": "pedir", "url": "https://alice.github.io/login"}).encode() + b"\n")
        assert wait(lambda: os.path.exists(T + "/dialogs"))
        dialog = json.loads(open(T + "/dialogs").readline())
        shell = os.path.join(T, "quickshell")  # answers are accepted only from a child of the shell
        os.symlink(sys.executable, shell)

        def answer(d, r):
            code = f"import socket,sys; s=socket.socket(socket.AF_UNIX); s.connect({SOCK!r}); s.sendall(sys.argv[1].encode()+b'\\n'); s.recv(99)"
            msg = json.dumps({"cmd": "responder", "id": d["id"], "nonce": d["nonce"], "resposta": r})
            subprocess.run([shell, "-c", "import subprocess,sys; open('/proc/self/comm','w').write('quickshell'); subprocess.run([sys.argv[1],'-c',sys.argv[2],sys.argv[3]])", sys.executable, code, msg], check=True)
        answer(dialog, {"acao": "ok", "senha": "made-up"})
        found = lambda: [json.loads(x) for x in open(T + "/dialogs") if '"confirmar"' in x]
        wait(found)
        options = [(o["usuario"], o.get("guardado"), o.get("outro")) for o in (found() or [{"opcoes": []}])[0]["opcoes"]]
        check("the dialog shows where each login was saved, this site's first, and never the stranger's",
              options == [("exact", "alice.github.io", False), ("near", "www.alice.github.io", True)], options)
        if found():
            answer(found()[0], {"acao": "cancelar"})
    waiting = [control() for _ in range(12)]; opened += waiting
    for s in waiting:
        s.sendall(b'{"cmd": "escolher", "url": "https://example.com/", "opcoes": ["a", "b"]}\n')
    time.sleep(1); refused = 0
    for s in waiting:
        s.settimeout(0.05)
        try:
            refused += "demais" in json.loads(s.recv(4096)).get("erro", "")
        except (OSError, ValueError):
            pass
    check("at most 8 requests wait for the user; the rest are refused", refused == 4, refused)
    check("and the answer still gets through", state_works())
    check("nothing secret in the log", "made-up" not in open(T + "/log").read())
finally:
    daemon.kill(); daemon.wait()
    for s in opened:
        s.close()
    shutil.rmtree(T, ignore_errors=True)
print("all passed" if not failures else f"{failures} failed")
sys.exit(bool(failures))
