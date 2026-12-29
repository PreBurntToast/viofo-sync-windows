#!/usr/bin/env python3
"""Minimal stand-in for a VIOFO dashcam's HTTP file server, for testing.

Serves a folder as HTML listings in the same style the camera uses
(<tr><td> rows, <i>folder</i> markers, absolute hrefs and a "Remove" link
with ?del=1 next to each file). Every request is appended to a log so tests
can prove the sync script never calls a delete link.

A folder may contain _virtual.txt with extra entries to list without
creating them on disk (names Windows can't store, or hostile files), one
per line as NAME|SIZE or NAME|SIZE|nolen. "nolen" sends the file without a
Content-Length header.

An optional 4th argument N makes the "camera" disappear (the server exits)
after it has served N complete file downloads, to imitate Wi-Fi dropping
when parking mode starts.

Set the environment variable MOCK_NO_HEAD=1 to refuse HEAD requests, like
some real cameras do.

Real files support Range requests ("bytes=N-" and "bytes=N-M"), like the
A229 Plus. MOCK_NO_RANGE=1 ignores Range headers. MOCK_CUT_AFTER=N sends only
the first N bytes of a whole-file GET and then drops the connection, to
imitate Wi-Fi dropping mid-clip.

Usage: python3 mock-camera.py ROOT_DIR PORT REQUEST_LOG [N]
"""
import http.server
import os
import socket
import sys
import urllib.parse

ROOT, PORT, LOG_PATH = sys.argv[1], int(sys.argv[2]), sys.argv[3]
VIRTUAL = "_virtual.txt"
MAX_FILE_GETS = int(sys.argv[4]) if len(sys.argv) > 4 else 0
file_gets = 0


def virtual_entries(folder):
    path = os.path.join(folder, VIRTUAL)
    entries = {}
    if os.path.isfile(path):
        with open(path) as f:
            for line in f:
                parts = line.strip().split("|")
                if parts and parts[0]:
                    entries[parts[0]] = (int(parts[1]) if len(parts) > 1 else 1000,
                                         len(parts) > 2 and parts[2] == "nolen")
    return entries


class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_HEAD(self):
        if os.environ.get("MOCK_NO_HEAD") == "1":
            with open(LOG_PATH, "a") as log:
                log.write(f"HEAD {self.path} (refused)\n")
            self.send_response(501)
            self.end_headers()
            return
        self.respond(head=True)

    def do_GET(self):
        self.respond(head=False)

    def respond(self, head):
        with open(LOG_PATH, "a") as log:
            log.write(f"{self.command} {self.path}\n")
        parsed = urllib.parse.urlparse(self.path)
        rel = urllib.parse.unquote(parsed.path).lstrip("/")
        fs_path = os.path.realpath(os.path.join(ROOT, rel))
        if not fs_path.startswith(os.path.realpath(ROOT)):
            self.send_response(403)
            self.end_headers()
            return
        parent, leaf = os.path.split(fs_path)
        virtual = virtual_entries(parent)
        if leaf in virtual and not parsed.query:
            size, nolen = virtual[leaf]
            self.send_response(200)
            if not nolen:
                self.send_header("Content-Length", str(size))
            else:
                self.send_header("Connection", "close")
            self.end_headers()
            if not head:
                chunk = b"\0" * 65536
                sent = 0
                try:
                    while sent < size:
                        n = min(len(chunk), size - sent)
                        self.wfile.write(chunk[:n])
                        sent += n
                except (BrokenPipeError, ConnectionResetError):
                    pass
            self.close_connection = True
            return
        if parsed.query:
            # Imitates the camera's delete action.
            if "del" in parsed.query and os.path.isfile(fs_path):
                os.remove(fs_path)
            self.send_response(200)
            self.end_headers()
            return
        if os.path.isdir(fs_path):
            base = "/" + rel.rstrip("/") if rel.strip("/") else ""
            rows = [
                '<tr><td><a href="/">..</a></td><td><i>folder</i></td></tr>',
                f'<tr><td><a href="{base}/">.</a></td><td><i>folder</i></td></tr>',
            ]
            names = [n for n in os.listdir(fs_path) if n != VIRTUAL] + list(virtual_entries(fs_path))
            for name in sorted(names):
                href = f"{base}/{urllib.parse.quote(name)}"
                if os.path.isdir(os.path.join(fs_path, name)):
                    rows.append(f'<tr><td><a href="{href}"><b>{name}</b></a></td>'
                                f'<td><i>folder</i></td><td></td><td></td></tr>')
                else:
                    full = os.path.join(fs_path, name)
                    size = os.path.getsize(full) if os.path.isfile(full) else 1000
                    rows.append(f'<tr><td><a href="{href}"><b>{name}</b></a></td>'
                                f'<td align=right>{size // 1048576}MB</td><td>2026/12/28</td>'
                                f'<td><a href="{href}?del=1">Remove</a></td></tr>')
            body = ("<html><body><table><tr><th>Name</th><th>Size</th></tr>\n"
                    + "\n".join(rows) + "\n</table></body></html>").encode()
            self.send_response(200)
            self.send_header("Content-Type", "text/html")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            if not head:
                self.wfile.write(body)
            return
        if os.path.isfile(fs_path):
            with open(fs_path, "rb") as f:
                data = f.read()
            total = len(data)
            rng = self.headers.get("Range")
            cut = int(os.environ.get("MOCK_CUT_AFTER", "0") or 0)
            if rng and os.environ.get("MOCK_NO_RANGE") != "1" and rng.startswith("bytes="):
                start_s, _, end_s = rng[6:].partition("-")
                start = int(start_s or 0)
                end = int(end_s) if end_s else total - 1
                if start >= total:
                    self.send_response(416)
                    self.send_header("Content-Range", f"bytes */{total}")
                    self.end_headers()
                    return
                end = min(end, total - 1)
                body = data[start:end + 1]
                self.send_response(206)
                self.send_header("Content-Range", f"bytes {start}-{end}/{total}")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                if not head:
                    try:
                        self.wfile.write(body)
                        self.wfile.flush()
                    except (BrokenPipeError, ConnectionResetError):
                        pass
                return
            self.send_response(200)
            self.send_header("Content-Length", str(total))
            self.end_headers()
            if not head:
                if cut and cut < total:
                    try:
                        self.wfile.write(data[:cut])
                        self.wfile.flush()
                    except (BrokenPipeError, ConnectionResetError):
                        pass
                    self.close_connection = True
                    try:
                        self.connection.shutdown(socket.SHUT_RDWR)
                    except OSError:
                        pass
                    return
                try:
                    self.wfile.write(data)
                    self.wfile.flush()
                except (BrokenPipeError, ConnectionResetError):
                    pass  # client hung up early, e.g. file over the size cap
                global file_gets
                file_gets += 1
                if MAX_FILE_GETS and file_gets >= MAX_FILE_GETS:
                    # The camera "drives away". Close gracefully first: on Windows,
                    # exiting with data still buffered can reset the connection
                    # and lose the end of this last file.
                    try:
                        self.connection.shutdown(socket.SHUT_WR)
                        self.connection.settimeout(5)
                        while self.connection.recv(4096):
                            pass
                    except OSError:
                        pass
                    os._exit(0)
            return
        self.send_response(404)
        self.end_headers()


http.server.ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
