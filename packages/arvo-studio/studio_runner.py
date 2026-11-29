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
import sqlite3
import subprocess
import sys
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from typing import Any


SAFE_ROUTE_RE = re.compile(r"^/[A-Za-z0-9/_?&=%.-]{0,255}$")
ERROR_CODE_RE = re.compile(r"\bE\d{4}\b")
IDENT_RE = re.compile(r"^[A-Za-z][A-Za-z0-9_-]{0,63}$")
LOWER_APP_RE = re.compile(r"^[a-z][a-z0-9_-]{0,63}$")
FIELD_SPEC_RE = re.compile(r"^[a-z][a-z0-9_]{0,31}:[A-Za-z0-9_?()]{1,32}$")
HOST_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._@-]{0,127}$")
SERVICE_RE = re.compile(r"^[a-z][a-z0-9_-]{0,63}$")
SENSITIVE_KEY_RE = re.compile(r"(password|hash|secret|token|key|salt)", re.I)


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


def _detect_entry_file(cwd: pathlib.Path) -> str:
    toml_path = cwd / "arvo.toml"
    if toml_path.is_file():
        try:
            for line in toml_path.read_text(encoding="utf-8").splitlines():
                m = re.match(r'^\s*entry\s*=\s*"([^"]+)"', line)
                if m:
                    cand = m.group(1).strip()
                    if is_safe_mo_entry(cand):
                        return cand
        except Exception:
            pass
    return "main.mo"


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
            "contracts_checked": False,
            "error_codes": extract_codes(combined),
            "detail": combined[:4000],
        }

    check_contracts = bool(body.get("check_contracts"))
    contracts_checked = False
    if check_contracts and (cwd / "arvo.toml").is_file() and (cwd / "frontend/package.json").is_file():
        contracts_checked = True
        arvo_root = pathlib.Path(os.environ.get("ARVO_ROOT") or ".").resolve()
        arvo_main = str(arvo_root / "cmd/arvo/main.mo")
        env = preview_env()
        env["MO"] = mo_bin
        env["ARVO_ROOT"] = str(arvo_root)
        ex = run_sub([mo_bin, "run", entry, "--arvo-contracts"], cwd, timeout=45, env=env)
        if ex.returncode == 0:
            ex_out = ex.stdout.strip()
            if ex_out.startswith("[") or ex_out.startswith("{"):
                env["ARVO_HOST_CONTRACTS_JSON"] = ex_out
        try:
            rel_app = str(cwd.relative_to(arvo_root))
            c_cwd = arvo_root
            c_args = [mo_bin, "run", "cmd/arvo/main.mo", "contracts", "--app", rel_app]
        except ValueError:
            c_cwd = cwd
            c_args = [mo_bin, "run", arvo_main, "contracts"]
        c_res = run_sub(c_args, c_cwd, timeout=60, env=env)
        if c_res.returncode != 0:
            c_out = f"{c_res.stdout}\n{c_res.stderr}".strip()
            return {
                "passed": False,
                "stage": "contracts",
                "contracts_checked": True,
                "error_codes": extract_codes(c_out),
                "detail": c_out[:4000],
            }
        tsc_bin = cwd / "frontend/node_modules/.bin/tsc"
        if tsc_bin.is_file() and (cwd / "frontend/tsconfig.json").is_file():
            t_res = run_sub([str(tsc_bin), "-p", "frontend/tsconfig.json", "--noEmit"], cwd, timeout=60, env=env)
            if t_res.returncode != 0:
                t_out = f"{t_res.stdout}\n{t_res.stderr}".strip()
                return {
                    "passed": False,
                    "stage": "contracts_tsc",
                    "contracts_checked": True,
                    "error_codes": [],
                    "detail": t_out[:4000],
                }

    return {
        "passed": True,
        "stage": "passed",
        "contracts_checked": contracts_checked,
        "error_codes": [],
        "detail": f"{passed} test(s) passed" + (" + contracts synced" if contracts_checked else ""),
    }


MO_CORE_CHEAT_SHEET = """## Mo Core Syntax Quick Rules
- Bindings: `x = 1` (immutable), `var x = 1` (mutable local). Blocks end with `end` (no `{}` braces).
- Functions: `fn name(a: Text) : Result(Api.Response, AppError) ... end` (last expression returns; early return `return val`).
- `?`-named functions MUST return `Bool` (E0059). No `_` wildcard on choice enums (E0068: match every variant).
- Unwrap `Option`/`Bool` with `or` (`opt or fallback`); unwrap `Result` with `try` or `case ... Ok/Error` (never `or` on Result, E0074).
- Unused imports fail compilation (`E0093`). Never use reserved words (`service`, `type`, `class`, `in`, `is`, `module`, `end`) as struct fields.
- Multi-line blocks for `if cond ... else ... end`; single-line `if cond: a else: b` requires `else:`.
- `Modb.with_*_lock` cannot capture mutable vars or return closures (`E0091`)."""


def handle_guide(arvo_root: pathlib.Path, mo_bin: str, body: dict[str, Any]) -> dict[str, Any]:
    err_query = str(body.get("error") or "").strip()
    arvo_main = str(arvo_root / "cmd/arvo/main.mo")
    if err_query:
        p = run_sub([mo_bin, "run", arvo_main, "guide", "--error", err_query[:300]], arvo_root, timeout=30)
        return {"text": p.stdout.strip() if p.returncode == 0 else ""}

    parts: list[str] = [MO_CORE_CHEAT_SHEET]
    arvo_g = run_sub([mo_bin, "run", arvo_main, "guide"], arvo_root, timeout=30)
    if arvo_g.returncode == 0 and arvo_g.stdout.strip():
        parts.append("## Arvo Framework Guide (`arvo guide`)\n\n" + arvo_g.stdout.strip())
    else:
        mo_g = run_sub([mo_bin, "guide"], arvo_root, timeout=30)
        if mo_g.returncode == 0 and mo_g.stdout.strip():
            parts.append("## Mo Language Guide (`mo guide` excerpt)\n\n" + mo_g.stdout.strip()[:3000])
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
    entry = _detect_entry_file(cwd)
    if (cwd / entry).is_file():
        chk = run_sub([mo_bin, "check", entry], cwd, timeout=60, env=env)
        chk_out = "\n".join(x for x in (chk.stdout.strip(), chk.stderr.strip()) if x)
        env["ARVO_HOST_MO_CHECK_STATUS"] = "0" if chk.returncode == 0 else "1"
        env["ARVO_HOST_MO_CHECK_OUTPUT"] = chk_out[:8000]

        tst = run_sub([mo_bin, "test", "--json", entry], cwd, timeout=90, env=env)
        env["ARVO_HOST_MO_TEST_STATUS"] = "0" if tst.returncode == 0 else "1"
        env["ARVO_HOST_MO_TEST_STDOUT"] = tst.stdout[:32000]

        ctr = run_sub([mo_bin, "run", entry, "--arvo-contracts"], cwd, timeout=45, env=env)
        if ctr.returncode == 0:
            ctr_out = ctr.stdout.strip()
            if ctr_out.startswith("[") or ctr_out.startswith("{"):
                env["ARVO_HOST_CONTRACTS_JSON"] = ctr_out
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


def _redact_obj(val: Any) -> Any:
    if isinstance(val, dict):
        out: dict[str, Any] = {}
        for k, v in val.items():
            ks = str(k)
            out[ks] = "***" if SENSITIVE_KEY_RE.search(ks) else _redact_obj(v)
        return out
    if isinstance(val, list):
        return [_redact_obj(x) for x in val[:20]]
    return val


def _modb_cmd(arvo_root: pathlib.Path, mo_bin: str) -> list[str] | None:
    mb = shutil.which("modb")
    if mb:
        return [mb]
    modb_env = os.environ.get("MODB_PATH") or str(arvo_root.parent / "modb")
    cli_mo = pathlib.Path(modb_env) / "src/modb/cli.mo"
    if cli_mo.is_file():
        return [mo_bin, "run", str(cli_mo)]
    return None


def _inspect_sqlite(db_path: pathlib.Path, rel_path: str) -> dict[str, Any]:
    size_bytes = db_path.stat().st_size if db_path.is_file() else 0
    tables: list[dict[str, Any]] = []
    err: str | None = None
    try:
        uri = f"file:{db_path.resolve()}?mode=ro"
        with sqlite3.connect(uri, uri=True, timeout=2.0) as conn:
            cur = conn.cursor()
            cur.execute(
                "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' ORDER BY name LIMIT 12"
            )
            names = [str(r[0]) for r in cur.fetchall()]
            for tbl in names:
                q_tbl = '"' + tbl.replace('"', '""') + '"'
                cur.execute(f"PRAGMA table_info({q_tbl})")
                cols = [str(r[1]) for r in cur.fetchall()]
                cur.execute(f"SELECT COUNT(*) FROM {q_tbl}")
                row_cnt = int(cur.fetchone()[0])
                cur.execute(f"SELECT * FROM {q_tbl} LIMIT 8")
                sample_rows: list[str] = []
                for row in cur.fetchall():
                    obj: dict[str, Any] = {}
                    for idx, c in enumerate(cols):
                        v = row[idx] if idx < len(row) else None
                        if isinstance(v, bytes):
                            v = f"<{len(v)} bytes>"
                        obj[c] = "***" if SENSITIVE_KEY_RE.search(c) else v
                    sample_rows.append(json.dumps(obj, default=str)[:320])
                tables.append(
                    {
                        "name": tbl,
                        "row_count": row_cnt,
                        "columns": cols,
                        "sample_rows": sample_rows,
                    }
                )
    except Exception as exc:
        err = str(exc)[:300]
    return {
        "path": rel_path,
        "kind": "sqlite",
        "size_bytes": size_bytes,
        "tables": tables,
        "audit_tail": [],
        "error": err,
    }


def _inspect_modb(
    db_path: pathlib.Path,
    rel_path: str,
    cwd: pathlib.Path,
    modb_prefix: list[str] | None,
) -> tuple[dict[str, Any], list[dict[str, Any]]]:
    size_bytes = db_path.stat().st_size if db_path.is_file() else 0
    tables: list[dict[str, Any]] = []
    audit_tail: list[str] = []
    approvals: list[dict[str, Any]] = []
    err: str | None = None
    if not modb_prefix:
        err = "modb CLI unavailable (set MODB_PATH or add modb to PATH)"
        return (
            {
                "path": rel_path,
                "kind": "modb",
                "size_bytes": size_bytes,
                "tables": tables,
                "audit_tail": audit_tail,
                "error": err,
            },
            approvals,
        )

    insp = run_sub(modb_prefix + ["inspect", rel_path, "--json"], cwd, timeout=25)
    if insp.returncode != 0:
        err = (insp.stderr or insp.stdout or "modb inspect failed").strip()[:300]
    else:
        try:
            doc = json.loads(insp.stdout.strip() or "{}")
            buckets = doc.get("buckets") or []
            for b in buckets[:8]:
                if isinstance(b, dict):
                    bname = str(b.get("name") or "")
                    bcnt = int(b.get("count") or b.get("rows") or 0)
                else:
                    bname = str(b)
                    bcnt = 0
                if not bname:
                    continue
                sample_rows: list[str] = []
                if not bname.startswith("_") and len(tables) < 6:
                    dmp = run_sub(modb_prefix + ["dump", rel_path, bname, "--limit", "8", "--json"], cwd, timeout=20)
                    if dmp.returncode == 0 and dmp.stdout.strip():
                        try:
                            ddoc = json.loads(dmp.stdout.strip())
                            rows = ddoc if isinstance(ddoc, list) else (ddoc.get("rows") or ddoc.get("entries") or [])
                            if bcnt == 0 and isinstance(rows, list):
                                bcnt = len(rows)
                            for rw in (rows if isinstance(rows, list) else [])[:8]:
                                sample_rows.append(json.dumps(_redact_obj(rw), default=str)[:320])
                        except Exception:
                            pass
                tables.append({"name": bname, "row_count": bcnt, "columns": ["key", "value"], "sample_rows": sample_rows})
        except Exception as exc:
            err = f"invalid modb inspect json: {exc}"[:300]

    aud = run_sub(modb_prefix + ["audit", rel_path, "--limit", "8", "--json"], cwd, timeout=20)
    if aud.returncode == 0 and aud.stdout.strip():
        try:
            adoc = json.loads(aud.stdout.strip())
            entries = adoc if isinstance(adoc, list) else (adoc.get("entries") or [])
            for e in entries[:8]:
                if isinstance(e, dict):
                    audit_tail.append(
                        f"[{e.get('seq', '?')}] {e.get('principal', '?')} {e.get('action', '?')}: {e.get('reason', '')}"
                    )
                else:
                    audit_tail.append(str(e)[:200])
        except Exception:
            pass

    wlds = run_sub(modb_prefix + ["worlds", rel_path, "--json"], cwd, timeout=20)
    if wlds.returncode == 0 and wlds.stdout.strip():
        try:
            wdoc = json.loads(wlds.stdout.strip())
            items = wdoc if isinstance(wdoc, list) else (wdoc.get("worlds") or [])
            for w in items[:12]:
                if not isinstance(w, dict):
                    continue
                st = str(w.get("status") or "pending")
                approvals.append(
                    {
                        "db_path": rel_path,
                        "world_id": str(w.get("world_id") or w.get("id") or ""),
                        "action_name": str(w.get("action_name") or w.get("action") or "world.fork"),
                        "principal": str(w.get("principal") or "agent"),
                        "reason": str(w.get("reason") or ""),
                        "status": st,
                        "diff_summary": str(w.get("diff_summary") or w.get("buckets") or "")[:200],
                    }
                )
        except Exception:
            pass

    return (
        {
            "path": rel_path,
            "kind": "modb",
            "size_bytes": size_bytes,
            "tables": tables,
            "audit_tail": audit_tail,
            "error": err,
        },
        approvals,
    )


def handle_inspect(cwd: pathlib.Path, arvo_root: pathlib.Path, mo_bin: str) -> dict[str, Any]:
    db_files: list[pathlib.Path] = []
    for root, dirs, files in os.walk(cwd):
        dirs[:] = [
            d
            for d in sorted(dirs)
            if d not in (".git", "node_modules", "target")
            and not (pathlib.Path(root) == cwd / ".arvo" and d in ("studio", "tmp"))
        ]
        for fname in sorted(files):
            low = fname.lower()
            if low.endswith((".sqlite", ".sqlite3", ".db", ".modb")):
                db_files.append(pathlib.Path(root) / fname)
                if len(db_files) >= 12:
                    break
        if len(db_files) >= 12:
            break

    databases: list[dict[str, Any]] = []
    approvals: list[dict[str, Any]] = []
    modb_prefix = _modb_cmd(arvo_root, mo_bin)
    for dbp in db_files:
        rel = str(dbp.relative_to(cwd))
        if dbp.name.lower().endswith(".modb"):
            dinfo, wapps = _inspect_modb(dbp, rel, cwd, modb_prefix)
            databases.append(dinfo)
            approvals.extend(wapps)
        else:
            databases.append(_inspect_sqlite(dbp, rel))

    git_info: dict[str, Any] = {"available": False, "branch": "", "dirty_count": 0, "remote_url": ""}
    if shutil.which("git"):
        br = run_sub(["git", "rev-parse", "--abbrev-ref", "HEAD"], cwd, timeout=10)
        if br.returncode == 0:
            st = run_sub(["git", "status", "--porcelain"], cwd, timeout=10)
            rm = run_sub(["git", "remote", "get-url", "origin"], cwd, timeout=10)
            dirty = len([ln for ln in st.stdout.splitlines() if ln.strip()]) if st.returncode == 0 else 0
            git_info = {
                "available": True,
                "branch": br.stdout.strip(),
                "dirty_count": dirty,
                "remote_url": rm.stdout.strip() if rm.returncode == 0 else "",
            }

    return {"databases": databases, "approvals": approvals, "git": git_info}


def handle_gen(cwd: pathlib.Path, arvo_root: pathlib.Path, mo_bin: str, body: dict[str, Any]) -> dict[str, Any]:
    kind = str(body.get("kind") or "").strip().lower()
    name = str(body.get("name") or "").strip()
    db = str(body.get("db") or "modb").strip().lower()
    dry_run = bool(body.get("dry_run"))
    raw_fields = body.get("fields") or []
    if kind not in ("resource", "auth", "page", "job", "mcp-tool", "ai-agent", "approval-action"):
        raise ValueError(f"invalid generator kind: {kind!r}")
    if not IDENT_RE.match(name):
        raise ValueError(f"invalid generator name: {name!r}")
    if db not in ("modb", "sqlite"):
        raise ValueError(f"invalid db backend: {db!r}")
    if not isinstance(raw_fields, list):
        raise ValueError("fields must be a list")
    fields: list[str] = []
    for f in raw_fields[:20]:
        fs = str(f).strip()
        if fs:
            if not FIELD_SPEC_RE.match(fs):
                raise ValueError(f"invalid field spec: {fs!r}")
            fields.append(fs)

    env = preview_env()
    env["MO"] = mo_bin
    env["ARVO_ROOT"] = str(arvo_root)
    arvo_main = str(arvo_root / "cmd/arvo/main.mo")
    try:
        rel_app = str(cwd.relative_to(arvo_root))
        run_cwd = arvo_root
        cmd = [mo_bin, "run", "cmd/arvo/main.mo", "gen", kind, name] + fields + ["--app", rel_app, "--db", db]
    except ValueError:
        run_cwd = cwd
        cmd = [mo_bin, "run", arvo_main, "gen", kind, name] + fields + ["--db", db]
    if dry_run:
        cmd.append("--dry-run")

    p = run_sub(cmd, run_cwd, timeout=60, env=env)
    out = "\n".join(x for x in (p.stdout.strip(), p.stderr.strip()) if x)
    return {"ok": p.returncode == 0, "output": out[:8000]}


def _safe_rel_target(raw: str) -> str:
    t = raw.strip().lstrip("./")
    if not t or t.startswith("/") or "\\" in t or ".." in t or "\x00" in t:
        raise ValueError(f"unsafe target_dir: {raw!r}")
    segs = t.split("/")
    for seg in segs:
        if seg in ("", ".", "..", ".git", ".arvo", "node_modules"):
            raise ValueError(f"unsafe target_dir segment: {seg!r}")
    return "/".join(segs)


def handle_blueprint(cwd: pathlib.Path, arvo_root: pathlib.Path, mo_bin: str, body: dict[str, Any]) -> dict[str, Any]:
    bp = str(body.get("blueprint") or "").strip().lower()
    app_name = str(body.get("app_name") or "").strip().lower()
    target_dir = _safe_rel_target(str(body.get("target_dir") or app_name))
    db = str(body.get("db") or "modb").strip().lower()
    if bp not in ("ai-helpdesk", "client-portal", "paid-community"):
        raise ValueError(f"unknown blueprint: {bp!r}")
    if not LOWER_APP_RE.match(app_name):
        raise ValueError(f"invalid lowercase app_name: {app_name!r}")
    if db not in ("modb", "sqlite"):
        raise ValueError(f"invalid db backend: {db!r}")
    if bp == "ai-helpdesk" and db != "modb":
        raise ValueError("ai-helpdesk requires db='modb'")

    env = preview_env()
    env["MO"] = mo_bin
    env["ARVO_ROOT"] = str(arvo_root)
    arvo_main = str(arvo_root / "cmd/arvo/main.mo")
    modb_path = os.environ.get("MODB_PATH") or str(arvo_root.parent / "modb")
    mobrowse_path = os.environ.get("MOBROWSE_PATH") or str(arvo_root.parent / "mobrowse")
    cmd = [
        mo_bin,
        "run",
        arvo_main,
        "new",
        app_name,
        "--blueprint",
        bp,
        "--db",
        db,
        "--dir",
        target_dir,
        "--arvo-path",
        str(arvo_root),
        "--modb-path",
        modb_path,
        "--mobrowse-path",
        mobrowse_path,
    ]
    p = run_sub(cmd, cwd, timeout=90, env=env)
    out = "\n".join(x for x in (p.stdout.strip(), p.stderr.strip()) if x)
    dest = (cwd / target_dir).resolve()
    files: list[str] = []
    if dest.is_dir():
        for root, dirs, fnames in os.walk(dest):
            dirs[:] = [d for d in sorted(dirs) if d not in (".git", "node_modules")]
            for fn in sorted(fnames):
                files.append(str((pathlib.Path(root) / fn).relative_to(dest)))
                if len(files) >= 60:
                    break
            if len(files) >= 60:
                break
    return {
        "ok": p.returncode == 0,
        "target_path": str(dest),
        "studio_cmd": f"arvo studio --app {dest}",
        "output": out[:8000],
        "files": files,
    }


def handle_deploy(cwd: pathlib.Path, arvo_root: pathlib.Path, mo_bin: str, body: dict[str, Any]) -> dict[str, Any]:
    mode = str(body.get("mode") or "build-plan").strip().lower()
    if mode not in ("build-plan", "build", "deploy-init", "deploy-plan", "deploy-run"):
        raise ValueError(f"invalid deploy mode: {mode!r}")

    host = str(body.get("host") or "").strip()
    service_name = str(body.get("service_name") or "").strip()
    if host and not HOST_RE.match(host):
        raise ValueError(f"invalid deploy host: {host!r}")
    if service_name and not SERVICE_RE.match(service_name):
        raise ValueError(f"invalid deploy service_name: {service_name!r}")

    env = preview_env()
    env["MO"] = mo_bin
    env["ARVO_ROOT"] = str(arvo_root)
    arvo_main = str(arvo_root / "cmd/arvo/main.mo")
    arvo_bin = str(arvo_root / "bin/arvo")

    if mode == "build-plan":
        cmd = [mo_bin, "run", arvo_main, "build", "--dry-run"]
        timeout_s = 60
    elif mode == "build":
        cmd = [arvo_bin, "build"]
        timeout_s = 180
    elif mode == "deploy-init":
        cmd = [mo_bin, "run", arvo_main, "deploy", "init"]
        if host:
            cmd.extend(["--host", host])
        if service_name:
            cmd.extend(["--service", service_name])
        timeout_s = 60
    elif mode == "deploy-plan":
        cmd = [mo_bin, "run", arvo_main, "deploy"]
        if host:
            cmd.append(host)
        if service_name:
            cmd.extend(["--service", service_name])
        cmd.append("--dry-run")
        timeout_s = 60
    else:
        cmd = [arvo_bin, "deploy"]
        if host:
            cmd.append(host)
        if service_name:
            cmd.extend(["--service", service_name])
        cmd.extend(["--blue-green", "--allow-dirty"])
        timeout_s = 300

    p = run_sub(cmd, cwd, timeout=timeout_s, env=env)
    stdout = p.stdout.strip()
    stderr = p.stderr.strip()
    out = "\n".join(x for x in (stdout, stderr) if x)
    plan_json = stdout if (mode in ("build-plan", "deploy-plan") and stdout.startswith("{")) else ""
    return {
        "ok": p.returncode == 0,
        "output": out[:12000],
        "plan_json": plan_json[:12000],
    }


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
                elif self.path == "/run/inspect":
                    self._send_json(200, handle_inspect(cwd, arvo_root, mo_bin))
                elif self.path == "/run/gen":
                    self._send_json(200, handle_gen(cwd, arvo_root, mo_bin, body))
                elif self.path == "/run/blueprint":
                    self._send_json(200, handle_blueprint(cwd, arvo_root, mo_bin, body))
                elif self.path == "/run/deploy":
                    self._send_json(200, handle_deploy(cwd, arvo_root, mo_bin, body))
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
