#!/usr/bin/env python3
"""Run Psi eval tasks against the live box and write JSON reports.

Usage:
  python3 evals/run.py --list
  python3 evals/run.py --task smoke-wikipedia
  python3 evals/run.py --all
"""
from __future__ import annotations

import argparse
import json
import os
import re
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TASKS_DIR = ROOT / "evals/tasks"
REPORTS = ROOT / "evals/reports"
BASE = os.environ.get("PSI_BASE", "https://psi.example.com")
CF_ID = (ROOT / ".gcp/cf-access-client-id.txt").read_text().strip()
CF_SECRET = (ROOT / ".gcp/cf-access-client-secret.txt").read_text().strip()
PROJECT = "your-gcp-project"
ZONE = "us-west1-a"
INSTANCE = "psi"
SSH_KEY = ROOT / ".gcp/ssh/psi_ed25519"
CLOUDSDK_CONFIG = str(ROOT / ".gcp")


def headers() -> dict:
    return {
        "CF-Access-Client-Id": CF_ID,
        "CF-Access-Client-Secret": CF_SECRET,
        "Content-Type": "application/json",
        "User-Agent": "PsiEval/1.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 Chrome/159 Safari/537.36",
        "Accept": "application/json",
    }


def request(method: str, path: str, body: dict | None = None, timeout: int = 60) -> tuple[int, bytes]:
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(BASE + path, data=data, method=method, headers=headers())
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            return resp.status, resp.read()
    except urllib.error.HTTPError as e:
        return e.code, e.read()


def state() -> dict:
    _, raw = request("GET", "/api/state")
    return json.loads(raw)


def history() -> list[dict]:
    _, raw = request("GET", "/api/history")
    return json.loads(raw).get("messages", [])


def stop() -> None:
    request("POST", "/api/stop")


def reset() -> None:
    request("POST", "/api/reset")


def last_assistant() -> str:
    for msg in reversed(history()):
        if msg.get("role") == "assistant":
            return msg.get("text", "")
    return ""


def run_task(task: dict) -> dict:
    started = time.time()
    if task.get("reset", True):
        reset()
        time.sleep(1)
    status, raw = request("POST", "/api/task", {"text": task["prompt"]})
    if status not in (200, 202):
        return {
            "id": task["id"],
            "ok": False,
            "error": f"submit {status}: {raw[:200]!r}",
            "seconds": round(time.time() - started, 1),
        }
    timeout = task.get("timeout_sec", 300)
    human_wait = task.get("human_wait_sec", 120)
    wait_started = None
    final_status = "timeout"
    while time.time() - started < timeout:
        st = state()
        final_status = st.get("status", "")
        if final_status == "idle":
            break
        if final_status == "waiting":
            if wait_started is None:
                wait_started = time.time()
                print(f"  waiting for human (up to {human_wait}s)...", flush=True)
            if time.time() - wait_started >= human_wait:
                stop()
                time.sleep(1)
                break
        time.sleep(2)
    answer = last_assistant()
    checks = []
    for check in task.get("checks", []):
        checks.append(run_check(check, answer, started))
    ok = all(c["ok"] for c in checks)
    return {
        "id": task["id"],
        "ok": ok,
        "status": final_status,
        "seconds": round(time.time() - started, 1),
        "checks": checks,
        "answer": answer[:4000],
    }


def run_check(check: dict, answer: str, started: float) -> dict:
    kind = check["type"]
    if kind == "answer_contains_all":
        missing = [s for s in check["values"] if s.lower() not in answer.lower()]
        return {"type": kind, "ok": not missing, "missing": missing}
    if kind == "answer_contains_any":
        hit = [s for s in check["values"] if s.lower() in answer.lower()]
        return {"type": kind, "ok": bool(hit), "hit": hit}
    if kind == "answer_regex":
        return {"type": kind, "ok": re.search(check["pattern"], answer, re.I) is not None}
    if kind == "min_chars":
        return {"type": kind, "ok": len(answer) >= check["value"], "chars": len(answer)}
    if kind == "max_seconds":
        seconds = time.time() - started
        return {"type": kind, "ok": seconds <= check["value"], "seconds": round(seconds, 1)}
    if kind == "remote_file":
        return check_remote_file(check)
    return {"type": kind, "ok": False, "error": "unknown check"}


def check_remote_file(check: dict) -> dict:
    path = check["path"]
    suffix = Path(path).suffix or ".bin"
    with tempfile.NamedTemporaryFile(suffix=suffix, delete=False) as tmp:
        local = tmp.name
    env = os.environ.copy()
    env["CLOUDSDK_CONFIG"] = CLOUDSDK_CONFIG
    result = subprocess.run(
        [
            "gcloud", "compute", "scp", f"{INSTANCE}:{path}", local,
            f"--zone={ZONE}", f"--project={PROJECT}", "--tunnel-through-iap",
            f"--ssh-key-file={SSH_KEY}", "--quiet",
        ],
        capture_output=True, text=True, env=env,
    )
    if result.returncode != 0:
        return {"type": "remote_file", "ok": False, "error": result.stderr.strip()[-300:]}
    size = os.path.getsize(local)
    ok = size >= check.get("min_bytes", 1)
    detail = {"type": "remote_file", "ok": ok, "bytes": size}
    if suffix == ".xlsx":
        try:
            import openpyxl
            wb = openpyxl.load_workbook(local, read_only=True)
            detail["sheets"] = wb.sheetnames
            detail["rows"] = [ws.max_row for ws in wb.worksheets]
            if "min_rows" in check:
                ok = ok and max(detail["rows"] or [0]) >= check["min_rows"]
            if "min_sheets" in check:
                ok = ok and len(wb.sheetnames) >= check["min_sheets"]
            detail["ok"] = ok
        except Exception as e:
            detail["ok"] = False
            detail["error"] = f"xlsx: {e}"
    os.unlink(local)
    return detail


def load_tasks() -> list[dict]:
    tasks = []
    for path in sorted(TASKS_DIR.glob("*.json")):
        tasks.append(json.loads(path.read_text()))
    return tasks


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--task")
    parser.add_argument("--all", action="store_true")
    parser.add_argument("--include-slow", action="store_true")
    parser.add_argument("--include-local", action="store_true")
    parser.add_argument("--list", action="store_true")
    args = parser.parse_args()
    tasks = load_tasks()
    if args.list:
        for t in tasks:
            print(f"{t['id']}: {t.get('description', '')}")
        return
    if args.all:
        selected = [
            t for t in tasks
            if (args.include_slow or not t.get("slow"))
            and (args.include_local or not t.get("local"))
        ]
    else:
        selected = [t for t in tasks if t["id"] == args.task]
    if not selected:
        sys.exit("no matching task")
    REPORTS.mkdir(parents=True, exist_ok=True)
    results = []
    for task in selected:
        print(f"=== {task['id']} ===", flush=True)
        result = run_task(task)
        results.append(result)
        out = REPORTS / f"{task['id']}.json"
        out.write_text(json.dumps(result, indent=2))
        print(json.dumps({k: result[k] for k in result if k != "answer"}, indent=2), flush=True)
        print(f"report: {out}", flush=True)
    if args.all:
        summary = REPORTS / "summary.json"
        summary.write_text(json.dumps(results, indent=2))
        print(f"summary: {summary}")


if __name__ == "__main__":
    main()
