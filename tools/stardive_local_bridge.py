#!/usr/bin/env python3
"""
Local HTTP bridge for PsykoStarsky (loopback by default; opt-in LAN / Tailscale).
- 127.0.0.1:1235  -> 127.0.0.1:1234  (LM Studio)
- 127.0.0.1:11436 -> 127.0.0.1:11435 (Ollama thinking-off bridge)

Security:
- The default bind address is 127.0.0.1, so only apps on the Mac can reach the bridge.
- --lan (or any non-loopback --host) binds 0.0.0.0 and requires a bearer token.
  If PSYKO_BRIDGE_TOKEN / --token is not provided, a random token is generated and
  printed once at startup; paste it into Action Model -> Local Server -> Token du pont local.
- Only clients from loopback, RFC1918 LAN, link-local, or Tailscale CGNAT are accepted.
- The bridge token is validated locally and never forwarded upstream.
"""
from __future__ import annotations

import argparse
import hmac
import http.client
import ipaddress
import os
import secrets
import signal
import sys
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

ALLOWED_NETS = (
    ipaddress.ip_network("127.0.0.0/8"),
    ipaddress.ip_network("192.168.0.0/16"),
    ipaddress.ip_network("10.0.0.0/8"),
    ipaddress.ip_network("172.16.0.0/12"),
    ipaddress.ip_network("169.254.0.0/16"),
    ipaddress.ip_network("100.64.0.0/10"),
)

# Never forward credentials or browser metadata to the upstream model server.
HOP_BY_HOP = {
    "connection", "keep-alive", "proxy-authenticate", "proxy-authorization",
    "te", "trailers", "transfer-encoding", "upgrade", "host", "origin", "referer",
    "authorization",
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


def is_loopback_host(host: str) -> bool:
    if host.lower() == "localhost":
        return True
    try:
        return ipaddress.ip_address(host).is_loopback
    except ValueError:
        return False


def make_handler(upstream_port: int, label: str, token: str = ""):
    class Handler(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def log_message(self, fmt: str, *args) -> None:
            sys.stderr.write(f"[stardive-{label}] {self.address_string()} - {fmt % args}\n")
            sys.stderr.flush()

        def _authorized(self) -> bool:
            if not token:
                return True
            supplied = self.headers.get("Authorization", "").strip()
            expected = f"Bearer {token}"
            return hmac.compare_digest(supplied, expected)

        def _forward(self) -> None:
            client_ip = self.client_address[0]
            if not is_allowed(client_ip):
                self.send_response(403)
                self.send_header("Content-Length", "9")
                self.end_headers()
                self.wfile.write(b"Forbidden")
                return
            if not self._authorized():
                self.send_response(401)
                self.send_header("WWW-Authenticate", 'Bearer realm="psykostarsky"')
                self.send_header("Content-Length", "12")
                self.end_headers()
                self.wfile.write(b"Unauthorized")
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

    return Handler


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="PsykoStarsky local model bridge")
    parser.add_argument("--lan", action="store_true",
                        help="bind 0.0.0.0 for iPhone/iPad on LAN or Tailscale (token required)")
    parser.add_argument("--host", default=None,
                        help="bind address (default 127.0.0.1, or 0.0.0.0 with --lan)")
    parser.add_argument("--token", default=None,
                        help="bearer token (default: PSYKO_BRIDGE_TOKEN; generated for non-loopback hosts)")
    return parser.parse_args()


def main() -> None:
    args = parse_args()
    host = args.host or ("0.0.0.0" if args.lan else "127.0.0.1")
    token = (args.token or os.environ.get("PSYKO_BRIDGE_TOKEN") or "").strip()
    generated = False
    if not is_loopback_host(host) and not token:
        token = secrets.token_urlsafe(24)
        generated = True

    lm_port = int(os.environ.get("SD_LMSTUDIO_PORT", "1235"))
    ollama_port = int(os.environ.get("SD_OLLAMA_PORT", "11436"))
    servers = [
        ThreadingHTTPServer((host, lm_port), make_handler(1234, "lmstudio", token)),
        ThreadingHTTPServer((host, ollama_port), make_handler(11435, "ollama", token)),
    ]
    for s in servers:
        s.daemon_threads = True

    def stop(*_):
        sys.exit(0)

    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)
    sys.stderr.write(
        f"[stardive-bridge] listening {host}:{lm_port}->lmstudio:1234, "
        f"{host}:{ollama_port}->ollama:11435\n"
    )
    if token:
        if generated:
            sys.stderr.write("[stardive-bridge] LAN mode requires this bearer token (paste it in Action Model -> Local Server -> Token du pont local):\n")
            sys.stderr.write(token + "\n")
        else:
            sys.stderr.write("[stardive-bridge] bearer token required (from PSYKO_BRIDGE_TOKEN or --token)\n")
    else:
        sys.stderr.write("[stardive-bridge] loopback only, no client token required\n")
    sys.stderr.flush()

    threads = [threading.Thread(target=s.serve_forever, daemon=True) for s in servers]
    for t in threads:
        t.start()
    for t in threads:
        t.join()


if __name__ == "__main__":
    main()
