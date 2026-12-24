#!/usr/bin/env python3
"""
Local-subnet HTTP streaming bridge for Stardive on iPad (LAN offline mode).
- 0.0.0.0:1235  -> 127.0.0.1:1234  (LM Studio)
- 0.0.0.0:11436 -> 127.0.0.1:11435 (Ollama thinking-off bridge)
Only allows clients from loopback, RFC1918 LAN, link-local, or Tailscale CGNAT.
"""
from __future__ import annotations

import http.client
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import ipaddress
import os
import signal
import sys
import threading

ALLOWED_NETS = (
    ipaddress.ip_network("127.0.0.0/8"),
    ipaddress.ip_network("192.168.0.0/16"),
    ipaddress.ip_network("10.0.0.0/8"),
    ipaddress.ip_network("172.16.0.0/12"),
    ipaddress.ip_network("169.254.0.0/16"),
    ipaddress.ip_network("100.64.0.0/10"),
)

HOP_BY_HOP = {
    "connection", "keep-alive", "proxy-authenticate", "proxy-authorization",
    "te", "trailers", "transfer-encoding", "upgrade", "host", "origin", "referer",
}


def is_allowed(addr: str) -> bool:
    try:
        ip = ipaddress.ip_address(addr.split("%", 1)[0])
        if ip.is_loopback or ip.is_private or ip.is_link_local:
            return True
        if ip.version == 4:
            return any(ip in net for net in ALLOWED_NETS)
        return False
    except ValueError:
        return False


def make_handler(upstream_port: int, label: str):
    class Handler(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def log_message(self, fmt: str, *args) -> None:
            sys.stderr.write(f"[stardive-{label}] {self.address_string()} - {fmt % args}\n")
            sys.stderr.flush()

        def _forward(self) -> None:
            client_ip = self.client_address[0]
            if not is_allowed(client_ip):
                self.send_response(403)
                self.send_header("Content-Length", "9")
                self.end_headers()
                self.wfile.write(b"Forbidden")
                return
            length = int(self.headers.get("Content-Length", "0") or "0")
            body = self.rfile.read(length) if length > 0 else None
            headers = {k: v for k, v in self.headers.items() if k.lower() not in HOP_BY_HOP}
            headers["Host"] = f"127.0.0.1:{upstream_port}"
            headers["Connection"] = "close"

            conn = http.client.HTTPConnection("127.0.0.1", upstream_port, timeout=120)
            try:
                conn.request(self.command, self.path, body=body, headers=headers)
                resp = conn.getresponse()
                self.send_response(resp.status, resp.reason)
                ct = resp.getheader("Content-Type", "")
                is_sse = "text/event-stream" in ct.lower()
                for k, v in resp.getheaders():
                    kl = k.lower()
                    if kl in ("transfer-encoding", "connection", "keep-alive"):
                        continue
                    self.send_header(k, v)
                self.send_header("Connection", "close")
                self.end_headers()
                while True:
                    chunk = resp.read(256 if is_sse else 16384)
                    if not chunk:
                        break
                    self.wfile.write(chunk)
                    self.wfile.flush()
            except BrokenPipeError:
                pass
            except Exception as exc:
                try:
                    msg = f'{{"error":{{"message":"upstream {label}: {exc}"}}}}'.encode()
                    self.send_response(502)
                    self.send_header("Content-Type", "application/json")
                    self.send_header("Content-Length", str(len(msg)))
                    self.end_headers()
                    self.wfile.write(msg)
                except Exception:
                    pass
            finally:
                conn.close()

        do_GET = _forward
        do_POST = _forward
        do_HEAD = _forward

        def do_OPTIONS(self) -> None:
            self.send_response(204)
            self.send_header("Access-Control-Allow-Origin", "*")
            self.send_header("Access-Control-Allow-Headers", "*")
            self.send_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
            self.send_header("Content-Length", "0")
            self.end_headers()

    return Handler


def main() -> None:
    servers = [
        ThreadingHTTPServer(("0.0.0.0", int(os.environ.get("SD_LMSTUDIO_PORT", "1235"))), make_handler(1234, "lmstudio")),
        ThreadingHTTPServer(("0.0.0.0", int(os.environ.get("SD_OLLAMA_PORT", "11436"))), make_handler(11435, "ollama")),
    ]
    for s in servers:
        s.daemon_threads = True
    def stop(*_):
        sys.exit(0)
    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)
    sys.stderr.write("[stardive-bridge] listening LAN :1235->lmstudio:1234, :11436->ollama:11435\n")
    sys.stderr.flush()
    threads = [threading.Thread(target=s.serve_forever, daemon=True) for s in servers]
    for t in threads:
        t.start()
    for t in threads:
        t.join()


if __name__ == "__main__":
    main()
