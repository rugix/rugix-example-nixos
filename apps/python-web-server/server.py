"""Status page of the Python web server example app.

Each start increments a counter in the persistent app data directory. The
server then drops root privileges and serves the app version and start count,
as HTML at `/` and as JSON at `/status`.
"""

import html
import json
import os
import tempfile
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

VERSION = os.environ["APP_VERSION"]
DATA_DIR = Path("/data")
PORT = 8080
# The conventional "nobody" user, which owns nothing in the container.
UNPRIVILEGED_ID = 65534


def count_start() -> int:
    """Increment the persistent start counter and return its new value."""
    counter = DATA_DIR / "start-count"
    try:
        count = int(counter.read_text()) + 1
    except FileNotFoundError:
        count = 1
    # Replacing the counter with a synced file keeps it intact on power loss.
    with tempfile.NamedTemporaryFile("w", dir=DATA_DIR, delete=False) as file:
        file.write(str(count))
        file.flush()
        os.fsync(file.fileno())
    os.replace(file.name, counter)
    directory = os.open(DATA_DIR, os.O_RDONLY)
    try:
        os.fsync(directory)
    finally:
        os.close(directory)
    return count


def drop_privileges() -> None:
    os.setgroups([])
    os.setgid(UNPRIVILEGED_ID)
    os.setuid(UNPRIVILEGED_ID)


def make_handler(start_count: int) -> type[BaseHTTPRequestHandler]:
    status = {"version": VERSION, "startCount": start_count}
    page = f"""<!doctype html>
<html lang="en">
<head><meta charset="utf-8"><title>Python Web Server</title></head>
<body>
<h1>Python Web Server</h1>
<p>Version {html.escape(VERSION)}, started {start_count} times.</p>
</body>
</html>
"""

    class Handler(BaseHTTPRequestHandler):
        def do_GET(self) -> None:
            if self.path == "/":
                self.respond("text/html; charset=utf-8", page)
            elif self.path == "/status":
                self.respond("application/json", json.dumps(status))
            else:
                self.send_error(HTTPStatus.NOT_FOUND)

        def respond(self, content_type: str, body: str) -> None:
            data = body.encode()
            self.send_response(HTTPStatus.OK)
            self.send_header("Content-Type", content_type)
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

    return Handler


def main() -> None:
    start_count = count_start()
    drop_privileges()
    server = ThreadingHTTPServer(("0.0.0.0", PORT), make_handler(start_count))
    print(f"Serving version {VERSION} on port {PORT}, start {start_count}.", flush=True)
    server.serve_forever()


if __name__ == "__main__":
    main()
