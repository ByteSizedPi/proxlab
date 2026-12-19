#!/usr/bin/env python3
"""Serve the TV probe page and save each report it posts back.

Temporary test server, not a stack. Run it on pve-prod:

    python3 server.py 10.42.0.11 32400 ~/tv-probe/reports

The house TV opens http://10.0.0.240:32400 . The AX10 forwards that address
to 10.42.0.11:32400 (the old Plex rule). Stop the server with Ctrl-C or kill.
"""
import json
import os
import sys
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

HOST, PORT, OUT = sys.argv[1], int(sys.argv[2]), os.path.expanduser(sys.argv[3])
PAGE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "index.html")
MAX_BODY = 256 * 1024
os.makedirs(OUT, exist_ok=True)


class Handler(BaseHTTPRequestHandler):
    def _send(self, code, body, ctype="text/plain"):
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path.split("?")[0] in ("/", "/index.html"):
            with open(PAGE, "rb") as f:
                self._send(200, f.read(), "text/html; charset=utf-8")
        else:
            self._send(404, b"not found")

    def do_POST(self):
        if self.path != "/report":
            return self._send(404, b"not found")
        length = int(self.headers.get("Content-Length", 0))
        if length <= 0 or length > MAX_BODY:
            return self._send(413, b"bad size")
        try:
            data = json.loads(self.rfile.read(length))
        except ValueError:
            return self._send(400, b"bad json")
        data["client"] = self.client_address[0]
        name = os.path.join(OUT, time.strftime("report-%Y%m%d-%H%M%S.json"))
        with open(name, "w") as f:
            json.dump(data, f, indent=2)
        print("saved", name, flush=True)
        self._send(200, b"ok")


ThreadingHTTPServer((HOST, PORT), Handler).serve_forever()
