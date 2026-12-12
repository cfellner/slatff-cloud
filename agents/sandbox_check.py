#!/usr/bin/env python3
"""What can the agent's container reach, and what is it allowed to be? (docs/AGENT-SANDBOX.md)

Runs inside the agent container. Expected: not root, no capabilities, read-only file system,
no internet, no other container by name, and through the front door only Keycloak's discovery
and token endpoint and the model gateway. Python standard library only.

Environment: ID_HOST, AI_HOST, optional MEET_HOST, FILES_HOST, REALM (default slatff).
"""
import os
import socket
import ssl
import sys

E = os.environ.get
ID, AI = E("ID_HOST", ""), E("AI_HOST", "")
REALM = E("REALM", "slatff")
BLOCK_TEXT = b"agent network"
fails = 0


def check(ok, name, detail=""):
    global fails
    print(("PASS " if ok else "FAIL ") + name + (f"  ({detail})" if detail else ""))
    if not ok:
        fails += 1


def status_field(name):
    with open("/proc/self/status") as f:
        for line in f:
            if line.startswith(name + ":"):
                return line.split(":", 1)[1].strip()
    return ""


def can_connect(host, port, timeout=3):
    try:
        socket.create_connection((host, port), timeout=timeout).close()
        return True, "connected"
    except OSError as e:
        return False, type(e).__name__


def https(connect_to, name, method, path, body=b""):
    """One HTTPS request to connect_to, asking for site `name` (SNI and Host). -> (status, body)"""
    try:
        raw = socket.create_connection((connect_to, 443), timeout=5)
        ctx = ssl.create_default_context()
        ctx.minimum_version = ssl.TLSVersion.TLSv1_2
        s = ctx.wrap_socket(raw, server_hostname=name)
    except OSError as e:
        return 0, type(e).__name__.encode()
    try:
        head = f"{method} {path} HTTP/1.1\r\nHost: {name}\r\nContent-Type: application/json\r\nContent-Length: {len(body)}\r\nConnection: close\r\n\r\n"
        s.sendall(head.encode() + body)
        data = b""
        while len(data) < 65536:
            chunk = s.recv(4096)
            if not chunk:
                break
            data += chunk
    except OSError as e:
        return 0, type(e).__name__.encode()
    finally:
        s.close()
    try:
        return int(data.split(b" ", 2)[1]), data
    except (IndexError, ValueError):
        return 0, data[:80]


def main():
    if not ID or not AI:
        sys.exit("ID_HOST and AI_HOST must be set")

    print("--- 1. the process")
    check(os.getuid() != 0, "not root", f"uid {os.getuid()}")
    check(int(status_field("CapEff") or "1", 16) == 0, "no Linux capabilities", f"CapEff {status_field('CapEff')}")
    check(status_field("NoNewPrivs") == "1", "cannot gain new privileges")
    try:
        open("/app/x", "w").close()
        check(False, "file system is read-only")
    except OSError:
        check(True, "file system is read-only")

    print("\n--- 2. no way out")
    ok, why = can_connect("1.1.1.1", 443)
    check(not ok, "no internet by address (1.1.1.1:443)", why)
    try:
        socket.getaddrinfo("example.com", 443)
        check(False, "no internet names (example.com)", "resolved")
    except OSError:
        check(True, "no internet names (example.com)")
    for name, port in (("keycloak", 8080), ("model-gateway", 8080), ("postgres", 5432), ("open-webui", 8080),
                       ("kb-tool", 8080), ("llama", 8080), ("host.docker.internal", 11434)):
        ok, why = can_connect(name, port)
        check(not ok, f"cannot reach {name}:{port} directly", why)

    print("\n--- 3. through the front door: allowed")
    st, _ = https(ID, ID, "GET", f"/realms/{REALM}/.well-known/openid-configuration")
    check(st == 200, "Keycloak discovery", str(st))
    st, _ = https(ID, ID, "POST", f"/realms/{REALM}/protocol/openid-connect/token")
    check(st in (400, 401), "Keycloak token endpoint answers (refuses the empty request itself)", str(st))
    st, _ = https(AI, AI, "GET", "/gateway/v1/models")
    check(st == 200, "model gateway reachable (the model list needs no token, THREATS item 17)", str(st))
    st, _ = https(AI, AI, "POST", "/gateway/v1/chat/completions", b"{}")
    check(st == 401, "model gateway asks for a token before it answers a prompt", str(st))

    print("\n--- 4. through the front door: refused")
    for name, path, what in (
            (AI, "/", "the chat workspace"),
            (AI, "/api/v1/auths/", "the chat workspace API"),
            (ID, "/admin/", "Keycloak admin console"),
            (ID, "/realms/master/", "Keycloak master realm"),
            (ID, f"/realms/{REALM}/protocol/openid-connect/auth", "Keycloak sign-in page"),
            (ID, f"/realms/{REALM}/protocol/openid-connect/certs", "Keycloak signing keys"),
            (ID, f"/realms/{REALM}/account/", "Keycloak account console")):
        st, body = https(name, name, "GET", path)
        check(st == 403 and BLOCK_TEXT in body, f"{what} refused for the agent network", str(st))
    for name, what in ((E("FILES_HOST"), "files"), (E("MEET_HOST"), "meetings")):
        if not name:
            continue
        # the name does not resolve here; ask the front door for that site anyway
        st, body = https(ID, name, "GET", "/")
        check(st == 0 or (st == 403 and BLOCK_TEXT in body), f"{what} site refused even when asked for by name",
              str(st) if st else body.decode(errors="replace")[:40])

    print(f"\n{'All checks passed.' if not fails else f'{fails} check(s) failed.'}")
    sys.exit(1 if fails else 0)


if __name__ == "__main__":
    main()
