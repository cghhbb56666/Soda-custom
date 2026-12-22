#!/usr/bin/env python3
"""Sign docs/line-config.json with the Soda line-config Ed25519 key.

The private key never lives in this repository. Point
SODA_LINE_CONFIG_KEY at the key file (default:
~/workspace/.soda-signing/line-config-private.pem).

Format: the published file keeps the legacy code/ok/sources/config
fields for older builds, and adds:
  payload    base64 of the exact signed JSON bytes
             ({"code":200,"ok":true,"sources":[...],"config":{...}})
  signature  base64 Ed25519 signature over those exact bytes
  alg        "Ed25519"
  keyID      short public-key fingerprint

Current builds trust only the signed payload and ignore the legacy
fields, so changing any payload byte without the key is rejected.
Bump config.version before signing a changed configuration; the
app never accepts an older version than the one it already has.
"""
import base64
import hashlib
import json
import os
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CONFIG = os.path.join(ROOT, "docs", "line-config.json")
KEY = os.environ.get(
    "SODA_LINE_CONFIG_KEY",
    os.path.expanduser("~/workspace/.soda-signing/line-config-private.pem"),
)


def openssl_sign(key_path: str, data: bytes) -> bytes:
    with tempfile.NamedTemporaryFile(delete=False) as tmp:
        tmp.write(data)
        tmp_path = tmp.name
    try:
        out = subprocess.run(
            ["openssl", "pkeyutl", "-sign", "-rawin",
             "-inkey", key_path, "-in", tmp_path],
            check=True, capture_output=True)
        return out.stdout
    finally:
        os.unlink(tmp_path)


def public_key_raw(key_path: str) -> bytes:
    out = subprocess.run(
        ["openssl", "pkey", "-in", key_path, "-pubout", "-outform", "DER"],
        check=True, capture_output=True)
    return out.stdout[-32:]


def main() -> int:
    if not os.path.isfile(KEY):
        print(f"private key not found: {KEY}", file=sys.stderr)
        return 1
    with open(CONFIG, encoding="utf-8") as fh:
        doc = json.load(fh)
    payload_obj = {
        "code": doc.get("code", 200),
        "ok": doc.get("ok", True),
        "sources": doc.get("sources", []),
        "config": doc["config"],
    }
    payload = json.dumps(
        payload_obj, ensure_ascii=False, sort_keys=True,
        separators=(",", ":")).encode("utf-8")
    signature = openssl_sign(KEY, payload)
    pub = public_key_raw(KEY)
    doc["payload"] = base64.b64encode(payload).decode()
    doc["signature"] = base64.b64encode(signature).decode()
    doc["alg"] = "Ed25519"
    doc["keyID"] = hashlib.sha256(pub).hexdigest()[:16]
    with open(CONFIG, "w", encoding="utf-8") as fh:
        json.dump(doc, fh, ensure_ascii=False, sort_keys=True,
                  separators=(",", ":"))
        fh.write("\n")
    print(f"signed config v{doc['config'].get('version')} "
          f"keyID={doc['keyID']} payload={len(payload)} bytes")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
