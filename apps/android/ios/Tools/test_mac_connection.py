#!/usr/bin/env python3
"""From ios/ run python3 Tools/test_mac_connection.py, or supply the ios/ path.

Compiles the shipping Swift transport on macOS, with a temporary self-signed
HTTPS fixture. Only the Mac itself may connect. No keychain or paired devices.
"""
import hashlib
import ipaddress
import json
import os
from pathlib import Path
import re
import secrets
import socket
import ssl
import subprocess
import sys
import tempfile
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PEER = "peer:synthetic"
TOOLS = Path(__file__).resolve().parent


def local_address():
    # The real transport rejects loopback, so bind only to a private address
    # already on this Mac, then require exactly that source before accepting TLS.
    interfaces = subprocess.check_output(["/sbin/ifconfig"], text=True)
    networks = [ipaddress.ip_network(n) for n in ("10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16")]
    for ip in re.findall(r"\binet ([\d.]+)", interfaces):
        if any(ipaddress.ip_address(ip) in net for net in networks):
            return ip
    sys.exit("This test needs a private IPv4 address on the Mac.")


def configure_tls(host):
    Path("tls.cnf").write_text(
        "[req]\nprompt=no\ndistinguished_name=dn\nx509_extensions=ext\n"
        "[dn]\nCN=Synthetic Test\n[ext]\nsubjectAltName=IP:" + host + "\n"
    )
    subprocess.run([
        "openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1",
        "-config", "tls.cnf", "-keyout", "server.key", "-out", "server.crt"
    ], check=True, capture_output=True)
    der = ssl.PEM_cert_to_DER_cert(Path("server.crt").read_text())
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.load_cert_chain("server.crt", "server.key")
    return context, hashlib.sha256(der).hexdigest()


class Fixture(ThreadingHTTPServer):
    def get_request(self):
        sock, addr = super().get_request()
        if addr[0] != self.server_address[0]:
            sock.close()
            raise OSError("Only local connections allowed")
        sock.settimeout(4)
        return self.context.wrap_socket(sock, server_side=True), addr

    def handle_error(self, request, address):
        # The client may close the socket during the two size-limit cases.
        if not isinstance(sys.exc_info()[1], (BrokenPipeError, ConnectionResetError, ssl.SSLEOFError)):
            self.seen.append("handler error")


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def reply(self, status, raw):
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(raw)))
        self.send_header("Set-Cookie", "fixture=ignore; Secure; Path=/")
        self.end_headers()
        self.wfile.write(raw)

    def do_GET(self):
        self.server.seen.append("unexpected GET")
        self.reply(404, b"{}")

    def do_POST(self):
        if (self.path != "/watch/v1" or self.headers.get("Cookie")
                or self.headers.get("Content-Type") != "application/json"):
            self.server.seen.append("path, cookie or content type error")
            self.reply(404, b"{}")
            return
        length = int(self.headers.get("Content-Length", "0"))
        if not 0 < length <= 4096:
            self.server.seen.append("invalid size")
            self.reply(400, b"{}")
            return
        item = json.loads(self.rfile.read(length))
        if self.headers.get("Authorization") != "Bearer " + self.server.token:
            self.server.seen.append("unauthorized")
            self.reply(401, b"{}")
            return
        action = item.get("action")
        self.server.seen.append(action)
        if item.get("target") != ("" if action == "state" else PEER):
            self.server.seen.append("target error")
            self.reply(400, b"{}")
            return
        if action == "albums":
            self.send_response(307)
            self.send_header("Location", "/forbidden-redirect")
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        if action == "playlists":
            if item.get("offset") != 0:
                raise ValueError("invalid offset")
            row = dict(id="one", title="Fixture", subtitle="", count=2)
            self.reply(200, json.dumps(dict(items=[row], more=False)).encode())
            return
        if action == "tracks":
            self.reply(200, b"x" * (300 * 1024 + 1))
            return
        if action == "albumTracks":
            self.send_response(200)
            self.send_header("Transfer-Encoding", "chunked")
            self.end_headers()
            for _ in range(19):
                self.wfile.write(b"4000\r\n" + b"x" * 16384 + b"\r\n")
            self.wfile.write(b"0\r\n\r\n")
            return
        if action == "next":
            if item.get("trackID") != "song1":
                raise ValueError("invalid track")
            self.connection.shutdown(socket.SHUT_RDWR)
            self.connection.close()
            return
        if action == "seek":
            if item.get("trackID") != "song1" or item.get("value") != 31.5:
                raise ValueError("invalid seek")
        elif action != "state" or item != dict(action="state", trackID="", target=""):
            raise ValueError("unexpected state request")
        player = dict(id=PEER, name="Test Mac", title="Synthetic", artist="Local", album="Sample",
                      trackID="song1", playing=False, position=item.get("value", 0), duration=100,
                      volume=0.1, volumeCeiling=1, supportsVolume=True, muted=False, shuffle=False, loop="off")
        self.reply(200, json.dumps(dict(active=PEER, players=[player])).encode())


def run(ios):
    subprocess.run([
        "xcrun", "--sdk", "macosx", "swiftc", "-parse-as-library", "-whole-module-optimization",
        "-Onone", "-swift-version", "5", "-strict-concurrency=complete", "-warnings-as-errors",
        ios / "WatchShared/WatchProtocol.swift", ios / "WatchShared/WatchCoverStore.swift",
        ios / "SonaraWatch/MacConnection.swift", TOOLS / "MacConnectionProbe.swift", "-o", "Probe"
    ], check=True)
    host = local_address()
    context, pin = configure_tls(host)
    with Fixture((host, 0), Handler) as server:
        server.token = secrets.token_hex(32)
        server.context = context
        server.seen = []
        endpoint = dict(id=PEER, name="Test Mac", hosts=[host], port=server.server_port,
                        fingerprint=pin, token=server.token)
        Path("test.json").write_text(json.dumps(endpoint))
        worker = threading.Thread(target=server.serve_forever, daemon=True)
        worker.start()
        try:
            subprocess.run(["./Probe"], timeout=30, check=True)
        finally:
            server.shutdown()
            worker.join()
        expected = ["state", "unauthorized", "playlists", "seek", "albums", "tracks", "albumTracks", "next"]
        if server.seen != expected:
            sys.exit("Unexpected HTTP requests: " + repr(server.seen))
        print("PASS exact HTTP request sequence, no redirects, retries, cookies or HTTP with an invalid pin")


if __name__ == "__main__":
    ios_path = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else TOOLS.parent
    os.umask(0o077)
    cwd = Path.cwd()
    with tempfile.TemporaryDirectory(prefix="sonara-direct-") as temp:
        try:
            os.chdir(temp)
            run(ios_path)
        finally:
            os.chdir(cwd)
