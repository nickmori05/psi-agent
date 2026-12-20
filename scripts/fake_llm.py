#!/usr/bin/env python3
"""A fake OpenAI-compatible SSE endpoint, so the real LLM code path can be
tested without spending tokens. Plays a fixed navigate -> read -> answer script.
"""
import json
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

CALL_ID = "call_fake_1"


def chunk(delta, finish=None):
    return {
        "id": "chatcmpl-fake",
        "object": "chat.completion.chunk",
        "choices": [{"index": 0, "delta": delta, "finish_reason": finish}],
    }


def emit_tool_call(name, args):
    body = f'data: {json.dumps(chunk({"role": "assistant", "content": ""}))}\n\n'
    body += f'data: {json.dumps(chunk({"tool_calls": [{"index": 0, "id": CALL_ID, "type": "function", "function": {"name": name, "arguments": ""}}]}))}\n\n'
    half = len(args) // 2
    for part in (args[:half], args[half:]):
        body += f'data: {json.dumps(chunk({"tool_calls": [{"index": 0, "function": {"arguments": part}}]}))}\n\n'
    body += f'data: {json.dumps(chunk({}, "tool_calls"))}\n\n'
    body += f'data: {json.dumps({"choices": [], "usage": {"prompt_tokens": 900, "completion_tokens": 12}})}\n\n'
    body += "data: [DONE]\n\n"
    return body


def emit_text(text):
    body = f'data: {json.dumps(chunk({"role": "assistant", "content": ""}))}\n\n'
    words = text.split(" ")
    for i, w in enumerate(words):
        frag = w if i == len(words) - 1 else w + " "
        body += f'data: {json.dumps(chunk({"content": frag}))}\n\n'
    body += f'data: {json.dumps(chunk({}, "stop"))}\n\n'
    body += f'data: {json.dumps({"choices": [], "usage": {"prompt_tokens": 1200, "completion_tokens": 40}})}\n\n'
    body += "data: [DONE]\n\n"
    return body


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def do_POST(self):
        length = int(self.headers.get("content-length", 0))
        req = json.loads(self.rfile.read(length) or b"{}")
        messages = req.get("messages", [])
        tool_rounds = sum(1 for m in messages if m.get("role") == "tool")

        if tool_rounds == 0:
            payload = emit_tool_call("navigate", '{"url":"https://example.com"}')
        elif tool_rounds == 1:
            payload = emit_tool_call("read_text", "{}")
        else:
            payload = emit_text(
                "I opened example.com and read the page. The heading is Example Domain. "
                "This response came through the real streaming + tool-call path."
            )

        data = payload.encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header("Cache-Control", "no-cache")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def log_message(self, *args):
        pass


if __name__ == "__main__":
    print("fake llm on http://127.0.0.1:9099", flush=True)
    ThreadingHTTPServer(("127.0.0.1", 9099), Handler).serve_forever()
