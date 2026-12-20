#!/usr/bin/env python3
"""Gmail API client for Psi. Uses an access token refreshed by the Psi server."""
from __future__ import annotations

import argparse
import base64
import json
import os
import re
import sys
import time
from email.message import EmailMessage
from email.utils import make_msgid
from urllib.error import HTTPError
from urllib.parse import urlencode
from urllib.request import Request, urlopen

API = "https://gmail.googleapis.com/gmail/v1/users/me"


def env(name: str) -> str:
    value = os.environ.get(name, "").strip()
    if not value:
        raise SystemExit(f"Missing {name}")
    return value


def request(method: str, path: str, *, params: dict | None = None, body: dict | None = None) -> dict:
    url = API + path
    if params:
        clean = {k: v for k, v in params.items() if v is not None and v != ""}
        if clean:
            url += "?" + urlencode(clean)
    headers = {"Authorization": f"Bearer {env('GMAIL_ACCESS_TOKEN')}", "Accept": "application/json"}
    data = None
    if body is not None:
        data = json.dumps(body).encode()
        headers["Content-Type"] = "application/json"
    for attempt in range(4):
        try:
            with urlopen(Request(url, data=data, headers=headers, method=method), timeout=30) as resp:
                return json.load(resp)
        except HTTPError as exc:
            if exc.code in (429, 500, 502, 503, 504) and attempt < 3:
                time.sleep(2 ** attempt)
                continue
            detail = exc.read().decode("utf-8", errors="replace")[:500]
            raise SystemExit(f"Gmail API {exc.code}: {detail}")


def header(payload: dict, name: str) -> str:
    for item in payload.get("headers", []):
        if item.get("name", "").lower() == name.lower():
            return item.get("value", "")
    return ""


def decode_body(data: str) -> str:
    if not data:
        return ""
    padded = data + "=" * (-len(data) % 4)
    return base64.urlsafe_b64decode(padded).decode("utf-8", errors="replace")


def collect_text(part: dict) -> str:
    mime = part.get("mimeType", "")
    body = part.get("body", {}).get("data", "")
    if mime == "text/plain" and body:
        return decode_body(body)
    if part.get("parts"):
        for child in part["parts"]:
            text = collect_text(child)
            if text:
                return text
    if mime == "text/html" and body:
        text = decode_body(body)
        text = re.sub(r"<(script|style)[^>]*>.*?</\1>", "", text, flags=re.I | re.S)
        return re.sub(r"<[^>]+>", " ", text).strip()
    return ""


def cmd_search(args) -> dict:
    listing = request("GET", "/messages", params={
        "q": args.query or "",
        "maxResults": max(1, min(50, args.limit)),
        "pageToken": args.page_token,
    })
    messages = []
    for item in listing.get("messages", []):
        msg = request("GET", f"/messages/{item['id']}", params={
            "format": "metadata",
            "metadataHeaders": ["From", "Subject", "Date"],
        })
        payload = msg.get("payload", {})
        messages.append({
            "uid": msg.get("id", item["id"]),
            "id": msg.get("id", item["id"]),
            "thread_id": msg.get("threadId", ""),
            "from": header(payload, "From"),
            "subject": header(payload, "Subject"),
            "date": header(payload, "Date"),
            "snippet": msg.get("snippet", ""),
        })
    return {"ok": True, "query": args.query or "", "messages": messages, "next_page_token": listing.get("nextPageToken", "")}


def cmd_read(args) -> dict:
    msg = request("GET", f"/messages/{args.uid}", params={"format": "full"})
    payload = msg.get("payload", {})
    return {
        "ok": True, "uid": args.uid, "id": args.uid,
        "thread_id": msg.get("threadId", ""),
        "label_ids": msg.get("labelIds", []),
        "from": header(payload, "From"), "to": header(payload, "To"),
        "subject": header(payload, "Subject"), "date": header(payload, "Date"),
        "body": collect_text(payload)[:12000],
    }


def cmd_thread(args) -> dict:
    data = request("GET", f"/threads/{args.uid}", params={"format": "full"})
    messages = []
    for msg in data.get("messages", []):
        payload = msg.get("payload", {})
        messages.append({
            "id": msg.get("id", ""), "label_ids": msg.get("labelIds", []),
            "from": header(payload, "From"), "to": header(payload, "To"),
            "subject": header(payload, "Subject"), "date": header(payload, "Date"),
            "snippet": msg.get("snippet", ""), "body": collect_text(payload)[:6000],
        })
    return {"ok": True, "thread_id": data.get("id", args.uid), "messages": messages}


def cmd_history(args) -> dict:
    data = request("GET", "/history", params={"startHistoryId": args.start, "maxResults": max(1, min(100, args.limit))})
    return {"ok": True, "history_id": data.get("historyId", ""), "history": data.get("history", [])}


def cmd_profile(_args) -> dict:
    data = request("GET", "/profile")
    return {"ok": True, "email": data.get("emailAddress", ""), "history_id": data.get("historyId", ""), "threads_total": data.get("threadsTotal", 0), "messages_total": data.get("messagesTotal", 0)}


def cmd_send(args) -> dict:
    message = EmailMessage()
    message["From"] = env("GMAIL_EMAIL")
    message["To"] = args.to
    message["Subject"] = args.subject
    message["Message-ID"] = make_msgid()
    if args.in_reply_to:
        message["In-Reply-To"] = args.in_reply_to
    if args.references:
        message["References"] = args.references
    message.set_content(args.body)
    raw = base64.urlsafe_b64encode(message.as_bytes()).decode()
    body = {"raw": raw}
    if args.thread_id:
        body["threadId"] = args.thread_id
    result = request("POST", "/messages/send", body=body)
    return {"ok": True, "to": args.to, "subject": args.subject, "id": result.get("id", ""), "thread_id": result.get("threadId", "")}


def main() -> None:
    parser = argparse.ArgumentParser()
    sub = parser.add_subparsers(dest="command", required=True)
    search = sub.add_parser("search")
    search.add_argument("--query", default="")
    search.add_argument("--limit", type=int, default=10)
    search.add_argument("--page-token", default="")
    read = sub.add_parser("read")
    read.add_argument("--uid", required=True)
    thread = sub.add_parser("thread")
    thread.add_argument("--uid", required=True)
    history = sub.add_parser("history")
    history.add_argument("--start", required=True)
    history.add_argument("--limit", type=int, default=50)
    sub.add_parser("profile")
    send = sub.add_parser("send")
    send.add_argument("--to", required=True)
    send.add_argument("--subject", required=True)
    send.add_argument("--body", required=True)
    send.add_argument("--thread-id", default="")
    send.add_argument("--in-reply-to", default="")
    send.add_argument("--references", default="")
    args = parser.parse_args()
    if args.command == "search":
        args.limit = max(1, min(50, args.limit))
        result = cmd_search(args)
    elif args.command == "read":
        result = cmd_read(args)
    elif args.command == "thread":
        result = cmd_thread(args)
    elif args.command == "history":
        result = cmd_history(args)
    elif args.command == "profile":
        result = cmd_profile(args)
    else:
        result = cmd_send(args)
    print(json.dumps(result, ensure_ascii=False))


if __name__ == "__main__":
    try:
        main()
    except SystemExit:
        raise
    except Exception as exc:
        print(str(exc), file=sys.stderr)
        raise SystemExit(1)
