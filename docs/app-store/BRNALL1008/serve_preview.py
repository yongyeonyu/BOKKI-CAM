"""BRNALL1008: receive native canvas PNG bytes on localhost only."""
import http.server
import json
import pathlib
import sys

root = pathlib.Path(sys.argv[1]).resolve()
assets = {a["key"]: a for a in json.loads((root / "assets.json").read_text())}


class Handler(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *args, **kwargs):
        super().__init__(*args, directory=str(root), **kwargs)

    def do_POST(self):
        key = self.path.removeprefix("/save/")
        length = int(self.headers.get("Content-Length", "0"))
        if not self.path.startswith("/save/") or key not in assets or not 0 < length < 10_000_000:
            self.send_error(400)
            return
        data = self.rfile.read(length)
        if not data.startswith(b"\x89PNG\r\n\x1a\n"):
            self.send_error(400)
            return
        output = root / "screenshots"
        output.mkdir(exist_ok=True)
        (output / assets[key]["output"]).write_bytes(data)
        self.send_response(200)
        self.end_headers()
        self.wfile.write(b"saved")


http.server.HTTPServer(("127.0.0.1", 8876), Handler).serve_forever()
