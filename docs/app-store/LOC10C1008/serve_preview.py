"""LOC10C1008: local-only native template export; never edits the source raster."""
import http.server
import json
import pathlib
import sys

root = pathlib.Path(sys.argv[1]).resolve()
locales = set(json.loads((root / "metadata.json").read_text())["localizations"])


class Handler(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *args, **kwargs):
        super().__init__(*args, directory=str(root), **kwargs)

    def do_POST(self):
        locale = self.path.removeprefix("/save/")
        length = int(self.headers.get("Content-Length", "0"))
        if not self.path.startswith("/save/") or locale not in locales or not 0 < length < 10_000_000:
            self.send_error(400)
            return
        data = self.rfile.read(length)
        if not data.startswith(b"\x89PNG\r\n\x1a\n"):
            self.send_error(400)
            return
        output = root / "rendered"
        output.mkdir(exist_ok=True)
        (output / f"bokki-cam-{locale}-01-horizon.png").write_bytes(data)
        self.send_response(200)
        self.end_headers()
        self.wfile.write(b"saved")


http.server.HTTPServer(("127.0.0.1", 8876), Handler).serve_forever()
