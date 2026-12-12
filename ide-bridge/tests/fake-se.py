#!/usr/bin/env python3
"""Test stand-in for se-helper/slatff-se.swift: same commands and line protocol, but the key is
a software P-256 key and the "blob" is the key itself. For the offline tests only."""
import base64
import json
import sys

from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.hazmat.primitives.asymmetric.utils import decode_dss_signature


def b64u(b):
    return base64.urlsafe_b64encode(b).rstrip(b"=").decode()


def public_part(key):
    n = key.public_key().public_numbers()
    return {"x": b64u(n.x.to_bytes(32, "big")), "y": b64u(n.y.to_bytes(32, "big"))}


cmd = sys.argv[1] if len(sys.argv) > 1 else ""
if cmd == "available":
    print("yes")
elif cmd == "create":
    key = ec.generate_private_key(ec.SECP256R1())
    pem = key.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8, serialization.NoEncryption())
    print(json.dumps({"blob": base64.b64encode(pem).decode(), **public_part(key)}))
elif cmd == "serve":
    key = serialization.load_pem_private_key(base64.b64decode(sys.stdin.readline().strip()), None)
    print(json.dumps(public_part(key)), flush=True)
    for line in sys.stdin:
        r, s = decode_dss_signature(key.sign(base64.b64decode(line.strip()), ec.ECDSA(hashes.SHA256())))
        print(b64u(r.to_bytes(32, "big") + s.to_bytes(32, "big")), flush=True)
else:
    sys.exit("usage: fake-se.py available | create | serve")
