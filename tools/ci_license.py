#!/usr/bin/env python3
"""Build-machine helper: lets the automatic tests run a COPY of Frameline without Haris's private key.

  prepare <state-dir> <file>...      make a throw-away signing key and product key, and write them into
                                     copies of the app (the real public key / product-key hash are
                                     replaced, so the copy trusts only this throw-away key)
  license <state-dir> <computer-id> <license.txt>
                                     write an activation for that copy on this build machine

The shipped app is never touched: it still trusts only Haris's key. The throw-away key exists only
for the length of one build and is useless with the real app.
"""
import base64, hashlib, json, os, secrets, sys
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.hazmat.primitives.asymmetric.utils import decode_dss_signature
from cryptography.hazmat.primitives import hashes, serialization

REAL_PUB = "BCHlwXfQykXRQjdBmERt8q0yKvrg2TEPpDIxcPtQ7B+X8fi0qkOmkEqw/XFVIyDsUtloIlZol5pDec+8+este4o="
REAL_HASH = "d55bf819a119d8e5d6edd278a06977b8d8c45ed43073525e095c4230046272f2"
ALPHA = "0123456789ABCDEFGHJKMNPQRSTVWXYZ"


def b32(data):
    out, buf, bits = "", 0, 0
    for b in data:
        buf = (buf << 8) | b; bits += 8
        while bits >= 5:
            out += ALPHA[(buf >> (bits - 5)) & 31]; bits -= 5
        buf &= 0xFF
    if bits:
        out += ALPHA[(buf << (5 - bits)) & 31]
    return out


def from_b32(s):
    out, buf, bits = [], 0, 0
    for ch in s.upper():
        if ch in "- \n\r\t":
            continue
        ch = {"O": "0", "I": "1", "L": "1", "U": "V"}.get(ch, ch)
        buf = ((buf << 5) | ALPHA.index(ch)) & 0xFFFF; bits += 5
        if bits >= 8:
            out.append((buf >> (bits - 8)) & 0xFF); bits -= 8
    return bytes(out)


def prepare(state, files):
    os.makedirs(state, exist_ok=True)
    key = ec.generate_private_key(ec.SECP256R1())
    pub = base64.b64encode(key.public_key().public_bytes(serialization.Encoding.X962, serialization.PublicFormat.UncompressedPoint)).decode()
    product = "FRML-" + "-".join("".join(secrets.choice(ALPHA) for _ in range(5)) for _ in range(4))
    phash = hashlib.sha256(("FRAMELINE-PRODUCT-v1|" + product).encode()).hexdigest()
    assert len(pub) == len(REAL_PUB) and len(phash) == len(REAL_HASH)
    for f in files:
        data = open(f, "rb").read()
        n = 0
        for old, new in ((REAL_PUB, pub), (REAL_HASH, phash)):
            for codec in ("utf-8", "utf-16-le"):
                o, w = old.encode(codec), new.encode(codec)
                n += data.count(o)
                data = data.replace(o, w)
        if n < 2:
            sys.exit(f"{f}: the license keys were not found in this file")
        open(f, "wb").write(data)
        print(f"{f}: {n} replaced")
    pem = key.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8, serialization.NoEncryption())
    json.dump({"key": pem.decode(), "product": product}, open(os.path.join(state, "ci-key.json"), "w"))


def license(state, computer_id, out):
    st = json.load(open(os.path.join(state, "ci-key.json")))
    key = serialization.load_pem_private_key(st["key"].encode(), None)
    machine = from_b32(computer_id)
    assert len(machine) == 10, computer_id
    payload = bytes([1]) + secrets.token_bytes(4) + bytes([0, 0, 3]) + machine
    msg = ("FRAMELINE-LICENSE-v1|" + st["product"] + "|").encode() + payload
    r, s = decode_dss_signature(key.sign(msg, ec.ECDSA(hashes.SHA256())))
    lic = b32(payload + r.to_bytes(32, "big") + s.to_bytes(32, "big"))
    os.makedirs(os.path.dirname(out), exist_ok=True)
    with open(out, "w", newline="\n") as f:
        f.write(st["product"] + "\n" + lic + "\n0")
    print("test activation written to", out)


if __name__ == "__main__":
    if sys.argv[1] == "prepare":
        prepare(sys.argv[2], sys.argv[3:])
    elif sys.argv[1] == "license":
        license(sys.argv[2], sys.argv[3].strip(), sys.argv[4])
