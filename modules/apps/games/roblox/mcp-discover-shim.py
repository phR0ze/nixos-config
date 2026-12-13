# Stdio MCP shim that hides `server/discover` from the server it wraps
#
# StudioMCP.exe answers `server/discover` (protocol 2026-07-28) and then replies to the fallback
# `initialize` that clients pipeline alongside it with protocolVersion 2026-07-28 instead of the
# version the client asked for, so clients reject the connection. Answering `server/discover` here
# with "method not found" leaves the server only the plain `initialize`, which it handles correctly.
#
# Usage: mcp-discover-shim <server command> [args...]
import json
import subprocess
import sys
import threading

HIDDEN_METHODS = {"server/discover"}

lock = threading.Lock()


def write_out(line):
    with lock:
        sys.stdout.buffer.write(line)
        sys.stdout.buffer.flush()


def hidden_request(line):
    try:
        msg = json.loads(line)
    except ValueError:
        return None
    if isinstance(msg, dict) and msg.get("method") in HIDDEN_METHODS:
        return msg
    return None


def pump_server(child):
    for line in child.stdout:
        write_out(line)


def main():
    if len(sys.argv) < 2:
        sys.stderr.write("usage: mcp-discover-shim <server command> [args...]\n")
        sys.exit(2)

    child = subprocess.Popen(sys.argv[1:], stdin=subprocess.PIPE,
                             stdout=subprocess.PIPE)
    reader = threading.Thread(target=pump_server, args=(child,), daemon=True)
    reader.start()

    try:
        for line in sys.stdin.buffer:
            msg = hidden_request(line)
            if msg is None:
                child.stdin.write(line)
                child.stdin.flush()
            elif "id" in msg:
                reply = {
                    "jsonrpc": "2.0",
                    "id": msg["id"],
                    "error": {"code": -32601, "message": "Method not found"},
                }
                write_out(json.dumps(reply).encode() + b"\n")
    except BrokenPipeError:
        pass
    finally:
        try:
            child.stdin.close()
        except BrokenPipeError:
            pass

    code = child.wait()
    reader.join(timeout=5)
    sys.exit(code)


main()
