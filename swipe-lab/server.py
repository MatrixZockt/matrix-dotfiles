#!/usr/bin/env python3
"""Tiny local server for the swipe behaviour level builder.

Serves the page and saves the answers the user fills in to answers.json.
"""
import json
import os
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer

ROOT = os.path.dirname(os.path.abspath(__file__))
ANSWERS = os.path.join(ROOT, "answers.json")
PORT = 8792


class Handler(SimpleHTTPRequestHandler):
    def __init__(self, *args, **kwargs):
        super().__init__(*args, directory=ROOT, **kwargs)

    def log_message(self, fmt, *args):
        pass

    def _json(self, obj, status=200):
        data = json.dumps(obj, ensure_ascii=False).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        if self.path.split("?")[0] == "/api/answers":
            if os.path.exists(ANSWERS):
                try:
                    with open(ANSWERS, encoding="utf-8") as f:
                        data = json.load(f)
                except Exception:
                    data = {}
            else:
                data = {}
            self._json(data)
            return
        super().do_GET()

    def do_POST(self):
        if self.path.split("?")[0] != "/api/save":
            self.send_error(404)
            return
        try:
            length = int(self.headers.get("Content-Length", "0"))
            payload = json.loads(self.rfile.read(length) or b"{}")
            answers = payload.get("answers", payload)
            if not isinstance(answers, dict):
                raise ValueError("answers must be an object")
            tmp = ANSWERS + ".tmp"
            with open(tmp, "w", encoding="utf-8") as f:
                json.dump(
                    {
                        "saved_at": payload.get("saved_at"),
                        "total": payload.get("total"),
                        "answers": answers,
                    },
                    f,
                    ensure_ascii=False,
                    indent=2,
                )
            os.replace(tmp, ANSWERS)
            self._json({"ok": True, "count": len(answers)})
        except Exception as exc:
            self._json({"ok": False, "error": str(exc)}, status=400)


if __name__ == "__main__":
    server = ThreadingHTTPServer(("127.0.0.1", PORT), Handler)
    print(f"http://127.0.0.1:{PORT}/", flush=True)
    server.serve_forever()
