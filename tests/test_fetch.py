#!/usr/bin/env python3
"""Offline checks for scripts/fetch_pack.py's download(): every way a transfer
can stop, and a resume that must reproduce the file byte for byte. A fake
server stands in for S3, so nothing is downloaded."""
import contextlib
import http.client
import io
import shutil
import socket
import sys
import tempfile
import urllib.error
import urllib.request
from pathlib import Path

sys.dont_write_bytecode = True
ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "scripts"))
import fetch_pack as fp  # noqa: E402

passes = fails = 0


def check(label, got, want):
    global passes, fails
    ok = got == want
    passes, fails = passes + ok, fails + (not ok)
    print("%s %-66s %s" % ("pass" if ok else "FAIL", label, "" if ok else "got %r want %r" % (got, want)))


MB = 1 << 20
PAYLOAD = bytes((i * 7 + i // 251) % 256 for i in range(int(5.5 * MB)))   # 5.5 MB, non-repeating per MB
WORK = Path(tempfile.mkdtemp(prefix="bandstand-fetch-test-"))
DEST = WORK / "pack.zip"
calls = []

class Resp:
    def __init__(self, data, status, fail_after=None, exc=None):
        self.buf, self.status, self.fail_after, self.exc, self.n = io.BytesIO(data), status, fail_after, exc, 0
    def read(self, n):
        if self.fail_after is not None and self.n >= self.fail_after:
            if self.exc is None: return b""          # server closed early: http.client returns nothing
            raise self.exc
        self.n += 1
        return self.buf.read(n)

def server(fail_after=None, exc=None, honour_range=True, payload=PAYLOAD, status416=False):
    def urlopen(req, timeout=None):
        rng = req.get_header("Range")
        calls.append(rng)
        if status416:
            raise urllib.error.HTTPError(req.full_url, 416, "Range Not Satisfiable", {}, None)
        if rng and honour_range:
            start = int(rng.split("=")[1].rstrip("-"))
            return Resp(payload[start:], 206, fail_after, exc)
        return Resp(payload, 200, fail_after, exc)
    return urlopen

def run(**kw):
    """Call download() against a fake server; return (exit code or None, printed text)."""
    calls.clear()
    fp.urllib.request.urlopen = server(**kw)
    out = io.StringIO()
    code = None
    with contextlib.redirect_stdout(out):
        try: fp.download("https://example.invalid/p.zip", DEST, len(PAYLOAD))
        except SystemExit as e:
            code = e.code
            if isinstance(e.code, str): print(e.code); code = 1
    return code, out.getvalue().replace("\r", "\n")

def size(): return DEST.stat().st_size if DEST.exists() else None
def fresh(): DEST.unlink(missing_ok=True)

print("== each way a transfer stops leaves a resumable file and says so ==")
for label, kw, want_code, want_word in (
    ("Ctrl-C",                       dict(exc=KeyboardInterrupt()),            130, "interrupted"),
    ("connection reset",             dict(exc=ConnectionResetError(54, "reset")), 1, "connection lost (ConnectionResetError)"),
    ("socket timeout",               dict(exc=socket.timeout("timed out")),      1, "connection lost"),
    ("incomplete read",              dict(exc=http.client.IncompleteRead(b"")),  1, "connection lost (IncompleteRead)"),
    ("server closes early, no error", dict(exc=None),                            1, "transfer ended early"),
):
    fresh()
    code, out = run(fail_after=2, **kw)
    check("%s: exit code" % label, code, want_code)
    check("%s: names what happened" % label, want_word in out, True)
    check("%s: says run it again" % label, "run the same command again to resume" in out, True)
    check("%s: never says delete" % label, "Delete" in out, False)
    check("%s: partial kept, 2 MB" % label, size(), 2 * MB)
    code, out = run()
    check("%s: rerun sends Range from the partial" % label, calls, ["bytes=%d-" % (2 * MB)])
    check("%s: rerun reports the resume" % label, "resuming at 2.0MB" in out, True)
    check("%s: resumed file is byte-identical" % label, DEST.read_bytes() == PAYLOAD, True)

print("\n== a resume can itself be interrupted, then resumed again ==")
fresh(); run(fail_after=1, exc=KeyboardInterrupt())
code, out = run(fail_after=2, exc=KeyboardInterrupt())
check("second stop is reported from the running total", "at 3.0MB" in out, True)
check("partial is now 3 MB", size(), 3 * MB)
run()
check("third run completes it byte-identically", DEST.read_bytes() == PAYLOAD, True)

print("\n== the other existing branches still hold ==")
code, out = run()
check("complete file: no request made", calls, [])
check("complete file: says so", "already downloaded" in out, True)
fresh(); run(fail_after=2, exc=KeyboardInterrupt())
code, out = run(honour_range=False)
check("server ignores Range: restarts cleanly", "does not support resume" in out, True)
check("server ignores Range: no doubled bytes", DEST.read_bytes() == PAYLOAD, True)
DEST.write_bytes(PAYLOAD + b"extra")
code, out = run()
check("partial longer than expected: starts over", "starting over" in out, True)
check("partial longer than expected: ends byte-identical", DEST.read_bytes() == PAYLOAD, True)
fresh()
code, out = run(payload=PAYLOAD + b"x" * 10)
check("server sends more than the manifest: delete advice kept", "Delete" in out and code == 1, True)
fresh(); DEST.write_bytes(PAYLOAD[:MB])
code, out = run(status416=True)
check("416 on resume: treated as complete", ("already complete" in out, code), (True, None))
shutil.rmtree(WORK, ignore_errors=True)
print("\n%d passed, %d failed" % (passes, fails))
sys.exit(1 if fails else 0)
