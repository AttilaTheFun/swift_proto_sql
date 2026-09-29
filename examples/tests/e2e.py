"""Real gRPC + Podman + PostgreSQL e2e, using two independent CLI/SQLite clients."""
import json
import os
from pathlib import Path
import socket
import subprocess
import sys
import tempfile
import time
import uuid

cli, compose_file = map(os.path.abspath, sys.argv[1:3])
project = "todo-e2e-" + uuid.uuid4().hex[:10]
with socket.socket() as sock:
    sock.bind(("127.0.0.1", 0))
    port = sock.getsockname()[1]
env = dict(os.environ, TODO_PORT=str(port), TODO_BIND_ADDRESS="127.0.0.1")
compose = ["podman", "compose", "--project-name", project, "--file", compose_file]


def run(args, *, check=True, timeout=90):
    return subprocess.run(args, env=env, check=check, text=True, capture_output=True, timeout=timeout)


with tempfile.TemporaryDirectory(prefix="todo-clients-") as directory:
    def client(which, *args, offline=False):
        command = [cli, "--host", "127.0.0.1", "--port", str(port), "--db", str(Path(directory) / (which + ".sqlite")), "--json"]
        if offline:
            command.append("--offline")
        result = run(command + list(args))
        return json.loads(result.stdout)

    def wait_ready():
        deadline = time.monotonic() + 90
        while True:
            try:
                return client("probe", "sync")
            except subprocess.CalledProcessError:
                if time.monotonic() >= deadline:
                    raise
                time.sleep(1)

    try:
        # A fresh CLI process reopens SQLite for every call. No memory-only state.
        added = client("a", "add", "Buy groceries offline", offline=True)
        todo_id = added["todos"][0]["id"]
        assert added["pending"] == 1
        assert client("a", "list", offline=True)["pending"] == 1
        run(compose + ["up", "-d"])
        wait_ready()
        assert client("b", "sync")["todos"] == []
        assert client("a", "sync")["pending"] == 0
        pulled = client("b", "sync")
        assert pulled["todos"][0]["id"] == todo_id
        assert pulled["todos"][0]["revision"] == 1
        client("b", "done", todo_id, offline=True)
        assert not client("a", "sync")["todos"][0]["completed"]
        client("b", "sync")
        assert client("a", "sync")["todos"][0]["completed"]
        client("a", "edit", todo_id, "Winner", offline=True)
        client("b", "edit", todo_id, "Stale", offline=True)
        client("a", "sync")
        conflict = client("b", "sync")
        assert conflict["todos"][0]["title"] == "Winner"
        assert conflict["pending"] == 0
        # Stop both containers and recreate them against the same Postgres volume.
        run(compose + ["down"])
        client("a", "delete", todo_id, offline=True)
        assert client("a", "list", offline=True)["pending"] == 1
        run(compose + ["up", "-d"])
        wait_ready()
        assert client("b", "sync")["todos"][0]["title"] == "Winner"
        client("a", "sync")
        assert client("b", "sync")["todos"] == []
        assert client("a", "list", offline=True)["pending"] == 0
        result = run(compose + ["exec", "-T", "postgres", "psql", "-U", "todo", "-d", "todo", "-Atc", "SELECT count(*) FROM todos WHERE octet_length(_proto_payload) > 0;"])
        assert result.stdout.strip() == "1", result.stdout
        print("PASS: SQLite persistence, gRPC push/pull, offline edits, conflict, deletion, and server/Postgres restart")
    except BaseException:
        print(run(compose + ["logs", "--tail", "100"], check=False).stdout, file=sys.stderr)
        raise
    finally:
        run(compose + ["down", "--volumes"], check=False)
