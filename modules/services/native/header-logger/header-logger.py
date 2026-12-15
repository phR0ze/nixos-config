# Logs every request's headers and source address to the journal, then refuses it
#
# Temporary diagnostic for checking what reaches a backend through Pangolin, e.g. whether a
# claude.ai custom connector's static `Authorization` header and Anthropic source IP arrive intact.
# It is not an MCP server: every request but the health check is logged and answered with an error.
#
# - `GET /healthz` answers 200 without a token and isn't logged, for Newt's health probe
# - Every other request is logged as one JSON line: method, path, socket address, all headers and
#   up to `BODY_LIMIT` bytes of the body when the token matched
# - Credential headers are never logged: for `Authorization` (matched against
#   `Bearer $HEADER_LOGGER_TOKEN`) and `X-Auth-Token` (matched against the bare token) only the
#   scheme, length, whether it matches (constant-time) and a short sha256 prefix. Cookie values are
#   dropped too
# - Replies 404 when the token matched and 401 otherwise, so the two are told apart without the log
#
# Usage: HEADER_LOGGER_TOKEN=... header-logger <bind address> <port>
import hashlib
import hmac
import json
import os
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

BODY_LIMIT = 2048
TOKEN = os.environ.get("HEADER_LOGGER_TOKEN", "")
# Credential headers, each with the exact value that counts as a match. Never logged verbatim.
CREDENTIALS = {
    "authorization": ("auth", ("Bearer " + TOKEN).encode()),
    "x-auth-token": ("x_auth_token", TOKEN.encode()),
}


def describe_credential(value, expected):
    if value is None:
        return {"present": False}
    raw = value.encode("latin-1", "replace")
    scheme = value.split(" ", 1)[0] if " " in value else ""
    return {
        "present": True,
        "scheme": scheme,
        "length": len(value),
        "match": bool(TOKEN) and hmac.compare_digest(raw, expected),
        "sha256": hashlib.sha256(raw).hexdigest()[:12],
    }


def safe_headers(headers):
    out = []
    for name, value in headers.items():
        lower = name.lower()
        if lower in CREDENTIALS:
            value = "<see " + CREDENTIALS[lower][0] + ">"
        elif lower == "cookie":
            names = [c.split("=", 1)[0].strip() for c in value.split(";")]
            value = "<names: " + ", ".join(names) + ">"
        out.append([name, value])
    return out


class Handler(BaseHTTPRequestHandler):
    server_version = "header-logger"
    sys_version = ""

    def log_message(self, fmt, *args):
        pass  # Replaced by the JSON line in handle_any

    def handle_any(self):
        if self.command == "GET" and self.path == "/healthz":
            self.reply(200, b"ok\n", "text/plain")
            return

        creds = {key: describe_credential(self.headers.get(name), expected)
                 for name, (key, expected) in CREDENTIALS.items()}
        matched = any(c.get("match") for c in creds.values())
        length = int(self.headers.get("Content-Length") or 0)
        body = self.rfile.read(length) if length > 0 else b""

        entry = {
            "method": self.command,
            "path": self.path,
            "client": self.client_address[0],
            **creds,
            "headers": safe_headers(self.headers),
            "body_length": len(body),
        }
        if matched:
            entry["body"] = body[:BODY_LIMIT].decode("utf-8", "replace")
        print(json.dumps(entry), flush=True)

        if matched:
            msg = {"error": "header-logger: authorized, but not an MCP server"}
            self.reply(404, json.dumps(msg).encode(), "application/json")
        else:
            msg = {"error": "unauthorized"}
            self.reply(401, json.dumps(msg).encode(), "application/json")

    def reply(self, code, body, content_type):
        self.send_response(code)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    do_GET = do_POST = do_PUT = do_PATCH = handle_any
    do_DELETE = do_HEAD = do_OPTIONS = handle_any


def main():
    if len(sys.argv) != 3:
        sys.stderr.write("usage: header-logger <bind address> <port>\n")
        sys.exit(2)
    if not TOKEN:
        sys.stderr.write("header-logger: HEADER_LOGGER_TOKEN is empty\n")
        sys.exit(1)
    server = ThreadingHTTPServer((sys.argv[1], int(sys.argv[2])), Handler)
    print("header-logger listening on %s:%s" % server.server_address,
          flush=True)
    server.serve_forever()


main()
