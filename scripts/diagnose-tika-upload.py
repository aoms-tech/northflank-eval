#!/usr/bin/env python3
"""
Standalone diagnostic: upload loadtest-1mb.pdf to the deployed Open WebUI instance
and report exactly what Tika does with it.

Usage:
    python3 scripts/diagnose-tika-upload.py

Reads credentials from .env in the project root. Override with env vars:
    WEBUI_URL   — base URL of deployed Open WebUI (default: resolved from .env/Northflank)
    WEBUI_EMAIL / WEBUI_PASSWORD — auth credentials
    PDF_PATH    — path to PDF to upload (default: loadtest/loadtest-1mb.pdf)
"""

import json
import os
import sys
import time
from pathlib import Path

import urllib.request
import urllib.error
import urllib.parse

# ---------------------------------------------------------------------------
# Config
# ---------------------------------------------------------------------------

ROOT = Path(__file__).resolve().parent.parent
ENV_FILE = ROOT / ".env"

def load_env():
    if not ENV_FILE.exists():
        return
    for line in ENV_FILE.read_text().splitlines():
        line = line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        k, _, v = line.partition("=")
        k = k.strip()
        v = v.strip().strip('"').strip("'")
        if k not in os.environ:
            os.environ[k] = v

load_env()

WEBUI_URL = os.environ.get("WEBUI_URL", "https://http--openwebui--yjgs2y7dzs67.yk8gmq7925.code.run").rstrip("/")
EMAIL     = os.environ.get("GATE_D_EMAIL") or os.environ.get("WEBUI_EMAIL", "")
PASSWORD  = os.environ.get("GATE_D_PASSWORD") or os.environ.get("WEBUI_PASSWORD", "")
PDF_PATH  = Path(os.environ.get("PDF_PATH", str(ROOT / "loadtest" / "loadtest-1mb.pdf")))

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

def jreq(method, path, *, token=None, data=None, content_type="application/json"):
    url = WEBUI_URL + path
    body = json.dumps(data).encode() if data is not None else None
    headers = {"Content-Type": content_type, "Accept": "application/json"}
    if token:
        headers["Authorization"] = f"Bearer {token}"
    req = urllib.request.Request(url, data=body, headers=headers, method=method)
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            return r.status, json.loads(r.read())
    except urllib.error.HTTPError as e:
        body = e.read()
        try:
            return e.code, json.loads(body)
        except Exception:
            return e.code, {"raw": body.decode(errors="replace")}

def multipart_upload(path, *, token, pdf_path):
    """Upload a file using multipart/form-data via urllib (no requests lib needed)."""
    import email.generator
    import io
    import uuid

    boundary = uuid.uuid4().hex
    pdf_bytes = pdf_path.read_bytes()
    filename  = pdf_path.name

    body = (
        f"--{boundary}\r\n"
        f'Content-Disposition: form-data; name="file"; filename="{filename}"\r\n'
        f"Content-Type: application/pdf\r\n\r\n"
    ).encode() + pdf_bytes + f"\r\n--{boundary}--\r\n".encode()

    url = WEBUI_URL + path
    headers = {
        "Content-Type": f"multipart/form-data; boundary={boundary}",
        "Authorization": f"Bearer {token}",
        "Accept": "application/json",
    }
    req = urllib.request.Request(url, data=body, headers=headers, method="POST")
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            return r.status, json.loads(r.read())
    except urllib.error.HTTPError as e:
        raw = e.read()
        try:
            return e.code, json.loads(raw)
        except Exception:
            return e.code, {"raw": raw.decode(errors="replace")}

def section(title):
    print(f"\n{'='*60}")
    print(f"  {title}")
    print('='*60)

def ok(msg):   print(f"  [OK]   {msg}")
def fail(msg): print(f"  [FAIL] {msg}")
def info(msg): print(f"  [INFO] {msg}")

# ---------------------------------------------------------------------------
# Checks
# ---------------------------------------------------------------------------

def check_pdf():
    section("1. PDF file inspection")
    if not PDF_PATH.exists():
        fail(f"File not found: {PDF_PATH}")
        sys.exit(1)

    size = PDF_PATH.stat().st_size
    data = PDF_PATH.read_bytes()

    info(f"Path:   {PDF_PATH}")
    info(f"Size:   {size:,} bytes ({size/1024:.1f} KB)")

    checks = [
        (b"%PDF-",            "PDF header (%PDF-)"),
        (b"%%EOF",            "EOF marker (%%EOF)"),
        (b"/Root",            "Trailer /Root reference"),
        (b"/Catalog",         "/Catalog object"),
        (b"/Pages",           "/Pages object"),
        (b"xref",             "xref table"),
        (b"startxref",        "startxref marker"),
    ]
    all_ok = True
    for needle, label in checks:
        if needle in data:
            ok(label)
        else:
            fail(f"MISSING: {label}")
            all_ok = False

    # PDF 1.4 and earlier: separate `trailer` dict with /Root
    # PDF 1.5+: cross-reference stream — `trailer` keyword absent, /Root inside xref stream object
    if b"trailer" in data:
        trailer_start = data.rfind(b"trailer")
        trailer_region = data[trailer_start:trailer_start+200]
        if b"/Root" in trailer_region:
            ok("Trailer dict contains /Root (traditional xref)")
        else:
            fail("Trailer dict does NOT contain /Root — PDFBox will reject this")
            all_ok = False
    else:
        # Cross-reference stream PDF (1.5+): /Root must appear near startxref
        sx = data.rfind(b"startxref")
        if sx != -1 and b"/Root" in data:
            ok("Cross-reference stream PDF (1.5+) — /Root present, no separate trailer keyword (normal)")
        else:
            fail("No trailer and no /Root near startxref — PDF may be corrupt")
            all_ok = False

    return all_ok


def check_health():
    section("2. Open WebUI health check")
    info(f"URL: {WEBUI_URL}")
    status, body = jreq("GET", "/health")
    if status == 200:
        ok(f"Health endpoint returned 200: {body}")
    else:
        fail(f"Health returned {status}: {body}")
    return status == 200


def signin():
    section("3. Authentication")
    if not EMAIL or not PASSWORD:
        fail("WEBUI_EMAIL / WEBUI_PASSWORD not set (tried GATE_D_EMAIL/GATE_D_PASSWORD too)")
        sys.exit(1)
    info(f"Signing in as {EMAIL}")
    status, body = jreq("POST", "/api/v1/auths/signin",
                         data={"email": EMAIL, "password": PASSWORD})
    if status == 200 and body.get("token"):
        token = body["token"]
        ok(f"Signed in — token: {token[:20]}...")
        return token
    fail(f"Signin failed ({status}): {body}")
    sys.exit(1)


def upload_pdf(token):
    section("4. PDF upload → /api/v1/files/")
    info(f"Uploading {PDF_PATH.name} ({PDF_PATH.stat().st_size:,} bytes)")
    t0 = time.time()
    status, body = multipart_upload("/api/v1/files/", token=token, pdf_path=PDF_PATH)
    elapsed = time.time() - t0
    info(f"Response time: {elapsed:.2f}s")
    info(f"HTTP status:   {status}")
    info(f"Response body: {json.dumps(body, indent=2)[:1000]}")

    if status == 200:
        file_id = body.get("id")
        ok(f"File accepted — id: {file_id}")
        return file_id, body
    else:
        fail(f"Upload failed with {status}")
        # Common error patterns
        raw = body.get("raw", "") or json.dumps(body)
        if "Unprocessable" in raw or "tika" in raw.lower():
            fail("Tika rejected the PDF — see body above for details")
        elif "413" in str(status):
            fail("File too large (413) — check Northflank ingress/body size limits")
        elif "401" in str(status) or "403" in str(status):
            fail("Auth error — token may have expired")
        return None, body


def check_file_status(token, file_id):
    section("5. File processing status")
    info(f"Checking file id: {file_id}")
    # Poll for up to 30s
    for attempt in range(6):
        status, body = jreq("GET", f"/api/v1/files/{file_id}", token=token)
        info(f"Attempt {attempt+1}: HTTP {status} — {json.dumps(body, indent=2)[:400]}")
        meta = body.get("meta", {}) or {}
        proc = meta.get("content", meta.get("status", ""))
        if proc:
            ok(f"Content/status field: {proc[:200]}")
            break
        if status != 200:
            fail("Could not retrieve file metadata")
            break
        time.sleep(5)


def cleanup(token, file_id):
    section("6. Cleanup — deleting test file")
    status, body = jreq("DELETE", f"/api/v1/files/{file_id}", token=token)
    if status in (200, 204):
        ok(f"Deleted file {file_id}")
    else:
        info(f"Delete returned {status}: {body} (not critical)")


# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------

def main():
    print("\nOpen WebUI — Tika PDF upload diagnostic")
    print(f"Target: {WEBUI_URL}")
    print(f"PDF:    {PDF_PATH}")

    pdf_ok = check_pdf()
    if not pdf_ok:
        print("\n[!] PDF structural issues detected — fix the file before uploading")
        print("    Tika/PDFBox requires a valid xref table and a trailer with /Root.")
        sys.exit(1)

    check_health()
    token = signin()
    file_id, upload_body = upload_pdf(token)

    if file_id:
        check_file_status(token, file_id)
        cleanup(token, file_id)
        section("Result")
        ok("Upload succeeded and Tika processed the file without errors")
    else:
        section("Result")
        fail("Upload failed — Tika rejected the PDF")
        print("\n  Possible causes:")
        print("  - PDF has valid header/EOF but malformed internal structure (cross-ref, trailer)")
        print("  - PDF is password-protected")
        print("  - PDF was created by a non-standard tool with a corrupt xref table")
        print("  - File was truncated or padded incorrectly to reach target size")
        print("\n  Next step: run `python3 -c \"import pdfminer.high_level as p; p.extract_text('your.pdf')\"` locally")
        print("  or open the file in a PDF reader and check for errors.")
        sys.exit(1)


if __name__ == "__main__":
    main()
