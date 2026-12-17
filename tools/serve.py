#!/usr/bin/env python3
"""Serves build/web for this computer and for phones on the same Wi-Fi.

    python tools/serve.py          HTTPS on 8061 (phones need HTTPS), HTTP on 8060 (this PC)

The certificate is self-signed and made on first run, so the phone shows a warning
once: choose Advanced > proceed. Ctrl+C stops it."""
import functools
import http.server
import socket
import ssl
import subprocess
import threading
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CERT_DIR = ROOT / ".certs"


class Handler(http.server.SimpleHTTPRequestHandler):
    extensions_map = {**http.server.SimpleHTTPRequestHandler.extensions_map,
                      ".wasm": "application/wasm", ".pck": "application/octet-stream"}

    def end_headers(self):
        self.send_header("Cache-Control", "no-store")
        super().end_headers()


def lan_ip():
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        s.connect(("192.0.2.1", 1))   # nothing is sent; this only picks the interface
        return s.getsockname()[0]
    except OSError:
        return "127.0.0.1"
    finally:
        s.close()


def main():
    ip = lan_ip()
    CERT_DIR.mkdir(exist_ok=True)
    cert, key = CERT_DIR / "cert.pem", CERT_DIR / "key.pem"
    if not cert.exists():
        subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "90",
                        "-keyout", str(key), "-out", str(cert), "-subj", "/CN=juke-street.local",
                        "-addext", f"subjectAltName=IP:{ip},IP:127.0.0.1,DNS:localhost"],
                       check=True, capture_output=True)
    handler = functools.partial(Handler, directory=str(ROOT / "build" / "web"))
    plain = http.server.ThreadingHTTPServer(("127.0.0.1", 8060), handler)
    secure = http.server.ThreadingHTTPServer(("0.0.0.0", 8061), handler)
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ctx.load_cert_chain(cert, key)
    secure.socket = ctx.wrap_socket(secure.socket, server_side=True)
    threading.Thread(target=plain.serve_forever, daemon=True).start()
    print(f"This computer:  http://localhost:8060\nPhone (Wi-Fi):  https://{ip}:8061", flush=True)
    try:
        secure.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
