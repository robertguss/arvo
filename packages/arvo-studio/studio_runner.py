#!/usr/bin/env python3
"""
Token-authenticated loopback runner for Arvo Studio (`127.0.0.1` only).
Executes ONLY allowlisted Arvo/Mo/MoBrowse operations outside Landlock path-dep confinement
while enforcing strict input validation and constant-time token verification.
"""

from __future__ import annotations

import argparse
import hmac
import json
import os
import pathlib
import re
import shutil
import signal
import subprocess
import sys
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from typing import Any


SAFE_ROUTE_RE = re.compile(r"^/[A-Za-z0-9/_?&=%.-]{0,255}$")
ERROR_CODE_RE = re.compile(r"\bE\d{4}\b")


def is_safe_mo_entry(raw: str) -> bool:
    t = raw.strip().lstrip("./")
    if not t or not t.endswith(".mo"):
        return False
    if t.startswith("/") or "\\" in t or ".." in t or "\x00" in t:
        return False
    return all(seg not in ("", ".", "..") for seg in t.split("/"))


def resolve_mobrowse_bin() -> str:
    return shutil.which("mobrowse") or str(pathlib.Path.home() / ".local/bin/mobrowse")


def preview_env() -> dict[str, str]:
    env = os.environ.copy()
    env.setdefault("ARVO_DEV", "1")
    env.setdefault("ARVO_INSECURE_COOKIES", "1")
    env.setdefault(
        "ARVO_SECRET_KEY",
        "0102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f20",
    )
    env.setdefault("ARVO_ALLOWLIST", "ada@household.local,grace@household.local")
    return env


def run_sub(cmd: list[str], cwd: pathlib.Path, timeout: int, env: dict[str, str] | None = None) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        cmd,
        cwd=str(cwd),
        text=True,
        capture_output=True,
        timeout=timeout,
        env=env or os.environ.copy(),
    )


def extract_codes(text: str) -> list[str]:
    seen: list[str] = []
    for code in ERROR_CODE_RE.findall(text):
        if code not in seen:
            seen.append(code)
    return seen


def handle_check_test(cwd: pathlib.Path, mo_bin: str, body: dict[str, Any]) -> dict[str, Any]:
    entry = str(body.get("entry") or "main.mo").strip()
    if not is_safe_mo_entry(entry):
        raise ValueError(f"invalid .mo entry path: {entry!r}")

    chk = run_sub([mo_bin, "check", entry], cwd, timeout=60)
    if chk.returncode != 0:
        fx = run_sub([mo_bin, "fix", entry], cwd, timeout=60)
        if fx.returncode == 0:
            re_chk = run_sub([mo_bin, "check", entry], cwd, timeout=60)
            if re_chk.returncode != 0:
                out = f"{re_chk.stdout}\n{re_chk.stderr}".strip()
                return {
                    "passed": False,
                    "stage": "mo_check",
                    "error_codes": extract_codes(out),
                    "detail": out[:4000],
                }
        else:
            out = f"{chk.stdout}\n{chk.stderr}".strip()
            return {
                "passed": False,
                "stage": "mo_check",
                "error_codes": extract_codes(out),
                "detail": out[:4000],
            }

    tst = run_sub([mo_bin, "test", "--json", entry], cwd, timeout=90)
    combined = f"{tst.stdout}\n{tst.stderr}".strip()
    if tst.returncode != 0:
        return {
            "passed": False,
            "stage": "mo_test",
            "error_codes": extract_codes(combined),
            "detail": combined[:4000],
        }

    passed = 0
    failed = 0
    errors = 0
    seen_totals = False
    for line in tst.stdout.splitlines():
        line = line.strip()
        if not line.startswith("{"):
            continue
        try:
            doc = json.loads(line)
            if doc.get("record") == "totals":
                seen_totals = True
                passed = int(doc.get("passed", 0))
                failed = int(doc.get("failed", 0)) + int(doc.get("stopped", 0))
                errors = int(doc.get("errors", 0))
        except Exception:
            pass
    if not seen_totals or failed > 0 or errors > 0:
        return {
            "passed": False,
            "stage": "mo_test",
            "error_codes": extract_codes(combined),
            "detail": combined[:4000],
        }
    return {
        "passed": True,
        "stage": "passed",
        "error_codes": [],
        "detail": f"{passed} test(s) passed",
    }


def handle_guide(arvo_root: pathlib.Path, mo_bin: str, body: dict[str, Any]) -> dict[str, Any]:
    err_query = str(body.get("error") or "").strip()
    arvo_main = str(arvo_root / "cmd/arvo/main.mo")
    if err_query:
        p = run_sub([mo_bin, "run", arvo_main, "guide", "--error", err_query[:300]], arvo_root, timeout=30)
        return {"text": p.stdout.strip() if p.returncode == 0 else ""}

    parts: list[str] = []
    mo_g = run_sub([mo_bin, "guide"], arvo_root, timeout=30)
    if mo_g.returncode == 0 and mo_g.stdout.strip():
        parts.append("## Mo Language Guide (`mo guide`)\n\n" + mo_g.stdout.strip())
    arvo_g = run_sub([mo_bin, "run", arvo_main, "guide"], arvo_root, timeout=30)
    if arvo_g.returncode == 0 and arvo_g.stdout.strip():
        parts.append("## Arvo Framework Guide (`arvo guide`)\n\n" + arvo_g.stdout.strip())
    return {"text": "\n\n---\n\n".join(parts)}


def handle_verify(cwd: pathlib.Path, arvo_root: pathlib.Path, mo_bin: str, body: dict[str, Any]) -> dict[str, Any]:
    tier = str(body.get("tier") or "fast").strip().lower()
    if tier not in ("fast", "feature", "full"):
        raise ValueError(f"invalid tier: {tier!r}")
    arvo_main = str(arvo_root / "cmd/arvo/main.mo")
    timeout_s = 120 if tier == "fast" else 300
    env = preview_env()
    env["MO"] = mo_bin
    env["ARVO_ROOT"] = str(arvo_root)
    try:
        rel_app = str(cwd.relative_to(arvo_root))
        run_cwd = arvo_root
        v_args = [mo_bin, "run", "cmd/arvo/main.mo", "verify", "--app", rel_app, "--tier", tier]
        d_args = [mo_bin, "run", "cmd/arvo/main.mo", "dossier", "--app", rel_app]
    except ValueError:
        run_cwd = cwd
        v_args = [mo_bin, "run", arvo_main, "verify", "--tier", tier]
        d_args = [mo_bin, "run", arvo_main, "dossier"]
    vp = run_sub(v_args, run_cwd, timeout=timeout_s, env=env)
    chunks = [vp.stdout.strip(), vp.stderr.strip()]
    if (cwd / ".arvo/dossier/verify.jsonl").is_file():
        run_sub(d_args, run_cwd, timeout=60, env=env)
    log = "\n".join(c for c in chunks if c)
    return {"log": log[:16000]}


def handle_preview(cwd: pathlib.Path, mo_bin: str, body: dict[str, Any]) -> dict[str, Any]:
    req_path = str(body.get("path") or "/").strip() or "/"
    entry = str(body.get("entry") or "main.mo").strip() or "main.mo"
    if ".." in req_path or not SAFE_ROUTE_RE.match(req_path):
        raise ValueError(f"invalid preview route: {req_path!r}")
    if not is_safe_mo_entry(entry):
        raise ValueError(f"invalid entry path: {entry!r}")
    if not (cwd / entry).is_file():
        raise ValueError(f"entry file not found: {entry}")

    ev_dir = cwd / ".arvo/evidence/studio"
    st_dir = cwd / ".arvo/studio"
    ev_dir.mkdir(parents=True, exist_ok=True)
    st_dir.mkdir(parents=True, exist_ok=True)
    ready_rel = ".arvo/studio/preview-ready.json"
    ready_path = cwd / ready_rel
    if ready_path.exists():
        ready_path.unlink()

    proc = subprocess.Popen(
        [
            mo_bin,
            "serve",
            entry,
            "--port",
            "0",
            "--bind",
            "127.0.0.1",
            "--data",
            ".",
            "--ready-file",
            ready_rel,
            "--unconfined",
        ],
        cwd=str(cwd),
        env=preview_env(),
        stdout=subprocess.DEVNULL,
        stderr=subprocess.PIPE,
        text=True,
    )
    try:
        base_url = ""
        for _ in range(40):
            if ready_path.is_file():
                try:
                    doc = json.loads(ready_path.read_text(encoding="utf-8"))
                    u = str(doc.get("url") or "").strip()
                    if u.startswith("http://127.0.0.1:"):
                        base_url = u
                        break
                except Exception:
                    pass
            if proc.poll() is not None:
                err_txt = proc.stderr.read() if proc.stderr else ""
                raise RuntimeError(f"preview server exited early ({proc.returncode}): {err_txt[:400]}")
            time.sleep(0.25)

        if not base_url:
            raise RuntimeError("preview server did not write ready file within 10s")

        target_url = f"{base_url}{req_path}"
        mb = resolve_mobrowse_bin()
        desk_out = run_sub(
            [mb, "--allow-hosts", "127.0.0.1", "--width", "1280", "--height", "800", "screenshot", target_url, ".arvo/evidence/studio/desktop.png"],
            cwd,
            timeout=60,
        )
        mob_out = run_sub(
            [mb, "--allow-hosts", "127.0.0.1", "--width", "390", "--height", "844", "screenshot", target_url, ".arvo/evidence/studio/mobile.png"],
            cwd,
            timeout=60,
        )
        desk_lay = run_sub(
            [mb, "--allow-hosts", "127.0.0.1", "--width", "1280", "--height", "800", "layout", target_url],
            cwd,
            timeout=30,
        )
        mob_lay = run_sub(
            [mb, "--allow-hosts", "127.0.0.1", "--width", "390", "--height", "844", "layout", target_url],
            cwd,
            timeout=30,
        )
        insp = run_sub(
            [mb, "--allow-hosts", "127.0.0.1", "inspect", "--json", target_url],
            cwd,
            timeout=30,
        )

        desk_over = bool(re.search(r"(?:overflow:\s*true|horizontal overflows\s*\([^)]+\):\s*[1-9]\d*)", desk_lay.stdout, re.I))
        mob_over = bool(re.search(r"(?:overflow:\s*true|horizontal overflows\s*\([^)]+\):\s*[1-9]\d*)", mob_lay.stdout, re.I))
        title = req_path
        if insp.returncode == 0 and insp.stdout.strip():
            try:
                title = str(json.loads(insp.stdout.strip()).get("title") or req_path)
            except Exception:
                pass
        ok = desk_out.returncode == 0 and mob_out.returncode == 0
        detail = (
            f"Captured desktop (1280x800) & mobile (390x844) PNGs via MoBrowse at {target_url}."
            if ok
            else f"{desk_out.stderr.strip()} {mob_out.stderr.strip()}".strip()
        )
        return {
            "ok": ok,
            "desktop_overflow": desk_over,
            "mobile_overflow": mob_over,
            "title": title,
            "detail": detail,
        }
    finally:
        if proc.poll() is None:
            proc.terminate()
            try:
                proc.wait(timeout=3)
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.wait(timeout=3)


def make_handler(cwd: pathlib.Path, arvo_root: pathlib.Path, mo_bin: str, token: str):
    class StudioRunnerHandler(BaseHTTPRequestHandler):
        def log_message(self, format: str, *args: Any) -> None:
            return

        def _send_json(self, status: int, obj: dict[str, Any]) -> None:
            raw = (json.dumps(obj) + "\n").encode("utf-8")
            self.send_response(status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(raw)))
            self.end_headers()
            self.wfile.write(raw)

        def do_GET(self) -> None:
            if self.path == "/healthz":
                self._send_json(200, {"ok": True})
            else:
                self._send_json(404, {"error": "not_found"})

        def do_POST(self) -> None:
            hdr_tok = self.headers.get("X-Studio-Token") or ""
            if not token or not hmac.compare_digest(hdr_tok, token):
                self._send_json(403, {"error": "forbidden"})
                return
            try:
                length = int(self.headers.get("Content-Length") or "0")
                raw = self.rfile.read(min(length, 1_048_576)) if length > 0 else b"{}"
                body = json.loads(raw.decode("utf-8")) if raw.strip() else {}
                if self.path == "/run/check-test":
                    self._send_json(200, handle_check_test(cwd, mo_bin, body))
                elif self.path == "/run/guide":
                    self._send_json(200, handle_guide(arvo_root, mo_bin, body))
                elif self.path == "/run/verify":
                    self._send_json(200, handle_verify(cwd, arvo_root, mo_bin, body))
                elif self.path == "/run/preview":
                    self._send_json(200, handle_preview(cwd, mo_bin, body))
                else:
                    self._send_json(404, {"error": "not_found"})
            except ValueError as exc:
                self._send_json(400, {"error": str(exc)})
            except Exception as exc:
                self._send_json(500, {"error": str(exc)})

    return StudioRunnerHandler


def main() -> int:
    ap = argparse.ArgumentParser(description="Arvo Studio loopback tool runner")
    ap.add_argument("--cwd", required=True)
    ap.add_argument("--arvo-root", required=True)
    ap.add_argument("--mo-bin", default="mo")
    ap.add_argument("--ready-file", required=True)
    args = ap.parse_args()

    token = os.environ.get("ARVO_STUDIO_RUNNER_TOKEN", "")
    if not token:
        print("studio_runner.py: ARVO_STUDIO_RUNNER_TOKEN is required", file=sys.stderr)
        return 2

    cwd = pathlib.Path(args.cwd).resolve()
    arvo_root = pathlib.Path(args.arvo_root).resolve()
    handler = make_handler(cwd, arvo_root, args.mo_bin, token)
    server = ThreadingHTTPServer(("127.0.0.1", 0), handler)
    port = server.server_address[1]

    ready_path = pathlib.Path(args.ready_file)
    ready_path.parent.mkdir(parents=True, exist_ok=True)
    tmp_ready = ready_path.with_suffix(".tmp")
    tmp_ready.write_text(
        json.dumps({"url": f"http://127.0.0.1:{port}", "pid": os.getpid()}) + "\n",
        encoding="utf-8",
    )
    os.replace(tmp_ready, ready_path)

    def _stop(_sig: int, _frame: Any) -> None:
        raise SystemExit(0)

    signal.signal(signal.SIGTERM, _stop)
    signal.signal(signal.SIGINT, _stop)
    try:
        server.serve_forever()
    except SystemExit:
        pass
    finally:
        server.server_close()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
