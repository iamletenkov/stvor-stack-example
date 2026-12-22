"""Учебный HTTP API с постоянной записью в PostgreSQL."""

import json
import os
import subprocess
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from tempfile import NamedTemporaryFile
from uuid import uuid4


class Database:
    def __init__(self, secret=Path("/run/secrets/pg_password")):
        self.secret = secret

    def query(self, sql):
        password = self.secret.read_text(encoding="utf-8").rstrip("\r\n")
        if not password or any(char in password for char in "\r\n\0"):
            raise ValueError("Invalid database password file")
        escaped = password.replace("\\", "\\\\").replace(":", "\\:")
        with NamedTemporaryFile(mode="w", encoding="utf-8") as passwd:
            passwd.write(f"db:5432:demo:demo:{escaped}\n")
            passwd.flush()
            result = subprocess.run(
                [
                    "psql", "-X", "--no-password", "--host=db", "--port=5432",
                    "--username=demo", "--dbname=demo", "--tuples-only", "--no-align",
                    "--quiet", "--set=ON_ERROR_STOP=1",
                ],
                input=sql,
                stdout=subprocess.PIPE,
                stderr=subprocess.DEVNULL,
                env={"PATH": os.defpath, "PGPASSFILE": passwd.name, "PGCONNECT_TIMEOUT": "2",
                     "PGOPTIONS": "-c statement_timeout=1500"},
                text=True,
                check=True,
                timeout=4,
            )
        return result.stdout.strip()

    def record_start(self):
        database_id = uuid4()
        self.query(f"""
            BEGIN;
            CREATE TABLE IF NOT EXISTS demo_state (
                singleton boolean PRIMARY KEY CHECK (singleton),
                database_id uuid NOT NULL,
                starts integer NOT NULL CHECK (starts > 0)
            );
            INSERT INTO demo_state VALUES (true, '{database_id}', 1)
            ON CONFLICT (singleton) DO UPDATE SET starts = demo_state.starts + 1;
            COMMIT;
        """)

    def status(self):
        return json.loads(self.query("SELECT row_to_json(demo_state) FROM demo_state;"))


def create_server(db):
    name = os.environ.get("DEMO_ROBOT_LABEL", "Demo VM")
    version = os.environ.get("DEMO_VERSION", "0.0.0-dev")

    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            if self.path not in {"/healthz", "/status"}:
                self.reply(404, {"error": "not_found"})
                return
            try:
                state = db.status()
            except (OSError, ValueError, subprocess.SubprocessError):
                self.reply(503, {"error": "database_unavailable"})
                return
            if self.path == "/healthz":
                self.reply(200, {"ok": True})
            else:
                self.reply(200, {
                    "name": name, "version": version, "starts": state["starts"],
                    "database_id": state["database_id"], "database": "postgresql",
                    "DEMO_ROBOT_LABEL": name, "DEMO_COLOR": "blue", "start_count": state["starts"],
                    "api_token_present": False,
                })

        def reply(self, status, payload):
            body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
            self.send_response(status)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(body)

        def log_message(self, _format, *_args):
            pass

    return ThreadingHTTPServer(("0.0.0.0", 8080), Handler)


def main():
    db = Database()
    try:
        db.record_start()
    except (OSError, ValueError, subprocess.SubprocessError):
        print("PostgreSQL connection or state initialization failed")
        return 1
    with create_server(db) as server:
        server.serve_forever()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
