#!/usr/bin/env python3
"""Phone gateway for the iOS keyboard (runs next to Hammerspoon, started by xiaoning.lua).

The keyboard reaches the Mac through a tunnel whose round trip is 1-2 seconds, so polling for a result
is slow. This gateway answers  POST /v2/run  with ONE streaming response: it starts the job in
Hammerspoon (localhost, instant), polls it locally every 80 ms and streams each update as a JSON line.
Every other path is passed straight through to Hammerspoon.

  python3 -I tools/phone_gateway.py <listen port> <hammerspoon port>
"""
import http.client
import json
import sys
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

LISTEN = int(sys.argv[1]) if len(sys.argv) > 1 else 18766
UPSTREAM = int(sys.argv[2]) if len(sys.argv) > 2 else 18765
LOG = "/tmp/xiaoning-phone.log"


def upstream(method, path, headers=None, body=None):
    c = http.client.HTTPConnection("127.0.0.1", UPSTREAM, timeout=30)
    c.request(method, path, body=body, headers=headers or {})
    r = c.getresponse()
    data = r.read()
    out = (r.status, r.getheader("Content-Type") or "application/octet-stream", data)
    c.close()
    return out


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *a):
        pass

    def log_request(self, code="-", size="-"):
        # path without secrets (the /dl/<secret>/ part is masked), status, user agent; never the token
        path = self.path.split("?")[0]
        if path.startswith("/dl/"):
            path = "/dl/<secret>/" + path.split("/", 3)[-1]
        ua = (self.headers.get("User-Agent") or "")[:60]
        try:
            with open(LOG, "a") as f:
                f.write("%s %s %s %s %s\n" % (time.strftime("%m-%d %H:%M:%S"), self.command, path, code, ua))
        except OSError:
            pass

    def _body(self):
        n = int(self.headers.get("Content-Length") or 0)
        return self.rfile.read(n) if n else None

    def _relay(self, method):
        body = self._body()
        hdr = {k: v for k, v in self.headers.items() if k.lower() in ("authorization", "content-type")}
        try:
            status, ctype, data = upstream(method, self.path, hdr, body)
        except OSError:
            status, ctype, data = 502, "application/json", b'{"error":"xiaoning not running"}'
        self.send_response(status)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        self._relay("GET")

    def do_POST(self):
        if self.path.split("?")[0] != "/v2/run":
            return self._relay("POST")
        body = self._body()
        auth = self.headers.get("Authorization", "")
        hdr = {"Authorization": auth, "Content-Type": "application/json"}
        try:
            status, _, data = upstream("POST", "/v1/job", hdr, body)
        except OSError:
            status, data = 502, b'{"error":"xiaoning not running"}'
        if status != 200:
            self.send_response(status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)
            return
        job = json.loads(data)["id"]
        self.send_response(200)
        self.send_header("Content-Type", "application/x-ndjson")
        self.send_header("Transfer-Encoding", "chunked")
        self.send_header("Cache-Control", "no-cache")
        self.send_header("X-Accel-Buffering", "no")
        self.end_headers()

        def chunk(obj):
            line = (json.dumps(obj, ensure_ascii=False) + "\n").encode()
            self.wfile.write(b"%x\r\n%s\r\n" % (len(line), line))
            self.wfile.flush()

        last, deadline = None, time.time() + 90
        try:
            chunk({"text": "", "done": False})          # opens the stream right away
            while time.time() < deadline:
                _, _, d = upstream("GET", "/v1/job/" + job, {"Authorization": auth})
                r = json.loads(d)
                if r.get("text") != last or r.get("done"):
                    last = r.get("text")
                    chunk(r)
                if r.get("done") or "error" in r and not r.get("text"):
                    break
                time.sleep(0.08)
            self.wfile.write(b"0\r\n\r\n")
            self.wfile.flush()
        except (BrokenPipeError, ConnectionResetError):
            pass


if __name__ == "__main__":
    ThreadingHTTPServer(("127.0.0.1", LISTEN), Handler).serve_forever()
