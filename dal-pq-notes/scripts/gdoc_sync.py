#!/usr/bin/env python3
"""Two-way sync between a local Markdown file and a Google Doc.

Uses the Drive v3 API's native Markdown import/export (no extra Python
dependencies; auth comes from gcloud). See gdoc_sync.README.md for setup
and the sync model.

State sidecars, kept next to FILE.md:
  FILE.md.gdoc.json     doc id + URL
  FILE.md.gdoc.base.md  snapshot of the last synced state (the merge base)
"""

import argparse
import difflib
import json
import os
import re
import subprocess
import sys
import tempfile
import urllib.error
import urllib.request

API = "https://www.googleapis.com/drive/v3/files"
UPLOAD_API = "https://www.googleapis.com/upload/drive/v3/files"
DOC_MIME = "application/vnd.google-apps.document"
MD_MIME = "text/markdown"

# ---------------------------------------------------------------- auth / http

_token_cache = None


def get_token():
    """Return (access_token, quota_project_or_None)."""
    global _token_cache
    if _token_cache:
        return _token_cache
    tok = os.environ.get("GDOC_SYNC_TOKEN")
    if tok:
        _token_cache = (tok.strip(), None)
        return _token_cache
    adc_path = os.path.expanduser(
        "~/.config/gcloud/application_default_credentials.json"
    )
    if os.path.exists(adc_path):
        quota = None
        try:
            with open(adc_path) as f:
                quota = json.load(f).get("quota_project_id")
        except Exception:
            pass
        p = subprocess.run(
            ["gcloud", "auth", "application-default", "print-access-token"],
            capture_output=True, text=True,
        )
        if p.returncode == 0:
            _token_cache = (p.stdout.strip(), quota)
            return _token_cache
    p = subprocess.run(
        ["gcloud", "auth", "print-access-token"], capture_output=True, text=True
    )
    if p.returncode == 0:
        _token_cache = (p.stdout.strip(), None)
        return _token_cache
    sys.exit(
        "error: no credentials. Either run\n"
        "  gcloud auth application-default login \\\n"
        "    --scopes=https://www.googleapis.com/auth/drive,"
        "https://www.googleapis.com/auth/cloud-platform\n"
        "or set GDOC_SYNC_TOKEN to a valid OAuth access token."
    )


def request(method, url, body=None, content_type=None):
    """Perform an authenticated HTTP request; return the response body (bytes)."""
    token, quota = get_token()
    headers = {"Authorization": f"Bearer {token}"}
    if quota:
        headers["X-Goog-User-Project"] = quota
    if content_type:
        headers["Content-Type"] = content_type
    req = urllib.request.Request(url, data=body, headers=headers, method=method)
    try:
        with urllib.request.urlopen(req) as resp:
            return resp.read()
    except urllib.error.HTTPError as e:
        detail = e.read().decode("utf-8", "replace")
        hint = ""
        if e.code == 401:
            hint = "hint: token expired or missing scopes -- re-run the gcloud login from the README"
        elif e.code == 403:
            if "SERVICE_DISABLED" in detail or "accessNotConfigured" in detail:
                hint = ("hint: enable the Drive API on your quota project:\n"
                        "  gcloud services enable drive.googleapis.com")
            elif "insufficient" in detail.lower() or "scope" in detail.lower():
                hint = "hint: re-run the gcloud login from the README with the Drive scope"
            else:
                hint = "hint: do you have edit access to this doc with this account?"
        elif e.code == 404:
            hint = "hint: wrong doc id, or the doc is not shared with this account"
        sys.exit(f"error: HTTP {e.code} on {method} {url}\n{detail}\n{hint}")


# ------------------------------------------------------------- API operations

def api_export(doc_id):
    return request(
        "GET", f"{API}/{doc_id}/export?mimeType={MD_MIME.replace('/', '%2F')}"
    ).decode("utf-8")


def api_update(doc_id, text):
    request(
        "PATCH",
        f"{UPLOAD_API}/{doc_id}?uploadType=media",
        body=text.encode("utf-8"),
        content_type=f"{MD_MIME}; charset=UTF-8",
    )


def api_create(title, text, parent=None):
    """Create a Google Doc from markdown; return (doc_id, url)."""
    meta = {"name": title, "mimeType": DOC_MIME}
    if parent:
        meta["parents"] = [parent]
    boundary = "gdoc_sync_boundary_7f3a"
    body = (
        f"--{boundary}\r\n"
        "Content-Type: application/json; charset=UTF-8\r\n\r\n"
        f"{json.dumps(meta)}\r\n"
        f"--{boundary}\r\n"
        f"Content-Type: {MD_MIME}; charset=UTF-8\r\n\r\n"
        f"{text}\r\n"
        f"--{boundary}--"
    ).encode("utf-8")
    resp = request(
        "POST",
        f"{UPLOAD_API}?uploadType=multipart&fields=id,webViewLink",
        body=body,
        content_type=f"multipart/related; boundary={boundary}",
    )
    info = json.loads(resp)
    return info["id"], info.get("webViewLink", "")


def api_metadata(doc_id):
    return json.loads(
        request("GET", f"{API}/{doc_id}?fields=id,name,webViewLink,mimeType")
    )


# ------------------------------------------------------------ text processing

# Google's markdown export backslash-escapes punctuation liberally
# (\- \+ \. \# \( ...). Undo that so the canonical text stays readable.
_ESCAPE_RE = re.compile(r"\\([\\`*_{}\[\]()#+.!|~<>=-])")


def clean(text, raw=False):
    text = text.replace("\r\n", "\n")
    if not raw:
        text = _ESCAPE_RE.sub(r"\1", text)
    if text and not text.endswith("\n"):
        text += "\n"
    return text


def has_conflict_markers(text):
    return ("\n<<<<<<< " in "\n" + text) and ("\n>>>>>>> " in text)


def merge3(local, base, remote):
    """3-way merge via git merge-file; return (merged_text, n_conflicts)."""
    with tempfile.TemporaryDirectory() as d:
        paths = {}
        for name, content in [("local", local), ("base", base), ("remote", remote)]:
            paths[name] = os.path.join(d, name + ".md")
            with open(paths[name], "w") as f:
                f.write(content)
        p = subprocess.run(
            ["git", "merge-file", "-p", "--diff3",
             "-L", "LOCAL (your file)",
             "-L", "BASE (last sync)",
             "-L", "REMOTE (Google Doc)",
             paths["local"], paths["base"], paths["remote"]],
            capture_output=True, text=True,
        )
        if p.returncode < 0 or p.returncode > 127:
            sys.exit(f"error: git merge-file failed:\n{p.stderr}")
        return p.stdout, p.returncode


def diff_summary(a, b, label_a, label_b):
    diff = list(difflib.unified_diff(
        a.splitlines(), b.splitlines(), label_a, label_b, lineterm="", n=1
    ))
    return diff


# -------------------------------------------------------------- state helpers

def state_paths(md_file):
    return md_file + ".gdoc.json", md_file + ".gdoc.base.md"


def load_state(md_file):
    json_path, base_path = state_paths(md_file)
    if not os.path.exists(json_path):
        sys.exit(
            f"error: {json_path} not found -- run `create` or `link` first"
        )
    with open(json_path) as f:
        state = json.load(f)
    base = None
    if os.path.exists(base_path):
        with open(base_path) as f:
            base = f.read()
    return state, base


def save_state(md_file, state, base=None):
    json_path, base_path = state_paths(md_file)
    with open(json_path, "w") as f:
        json.dump(state, f, indent=2)
        f.write("\n")
    if base is not None:
        with open(base_path, "w") as f:
            f.write(base)


def read_file(path):
    if not os.path.exists(path):
        sys.exit(f"error: {path} not found")
    with open(path) as f:
        return f.read()


def write_file(path, text):
    with open(path, "w") as f:
        f.write(text)


def parse_doc_id(s):
    m = re.search(r"/document/d/([A-Za-z0-9_-]+)", s)
    return m.group(1) if m else s


def canonicalize(md_file, state, raw=False):
    """Re-export the doc and make it the new base AND local content."""
    text = clean(api_export(state["doc_id"]), raw)
    write_file(md_file, text)
    save_state(md_file, state, base=text)
    return text


# ------------------------------------------------------------------- commands

def cmd_create(args):
    local = read_file(args.file)
    title = args.title or os.path.splitext(os.path.basename(args.file))[0]
    doc_id, url = api_create(title, local, args.parent)
    state = {"doc_id": doc_id, "url": url}
    save_state(args.file, state)
    canonicalize(args.file, state, args.raw)
    print(f"created Google Doc '{title}'\n  {url}")
    print(f"note: {args.file} was rewritten to the round-tripped form (now == base)")


def cmd_link(args):
    doc_id = parse_doc_id(args.doc)
    meta = api_metadata(doc_id)
    if meta.get("mimeType") != DOC_MIME:
        sys.exit(f"error: {doc_id} is not a Google Doc ({meta.get('mimeType')})")
    state = {"doc_id": doc_id, "url": meta.get("webViewLink", "")}
    base = clean(api_export(doc_id), args.raw)
    save_state(args.file, state, base=base)
    print(f"linked {args.file} to '{meta['name']}'\n  {state['url']}")
    print("note: base = current doc content, so any local difference now counts\n"
          "as a local edit. Run `status` to inspect, then `sync`.")


def cmd_pull(args):
    state, _ = load_state(args.file)
    canonicalize(args.file, state, args.raw)
    print(f"pulled doc -> {args.file} (local edits overwritten, base updated)")


def cmd_push(args):
    state, _ = load_state(args.file)
    local = read_file(args.file)
    if has_conflict_markers(local):
        sys.exit(f"error: {args.file} still contains conflict markers")
    api_update(state["doc_id"], local)
    canonicalize(args.file, state, args.raw)
    print(f"pushed {args.file} -> doc (doc-side edits overwritten, base updated)")
    print(f"  {state['url']}")


def cmd_sync(args):
    state, base = load_state(args.file)
    if base is None:
        sys.exit("error: no base snapshot -- run `pull` or `push` once to seed it")
    local = read_file(args.file)
    if has_conflict_markers(local):
        sys.exit(
            f"error: {args.file} contains conflict markers.\n"
            "Resolve them, then run `push` to publish the resolution."
        )
    remote = clean(api_export(state["doc_id"]), args.raw)

    if local == base and remote == base:
        print("up to date")
        return
    if remote == base:  # only local changed
        api_update(state["doc_id"], local)
        canonicalize(args.file, state, args.raw)
        print(f"local changes pushed -> doc\n  {state['url']}")
        return
    if local == base:  # only the doc changed
        write_file(args.file, remote)
        save_state(args.file, state, base=remote)
        print(f"doc changes pulled -> {args.file}")
        return

    merged, n_conflicts = merge3(local, base, remote)
    if n_conflicts == 0:
        api_update(state["doc_id"], merged)
        canonicalize(args.file, state, args.raw)
        print(f"both sides changed; merged cleanly and pushed\n  {state['url']}")
    else:
        write_file(args.file, merged)
        # base intentionally left untouched
        print(
            f"MERGE CONFLICTS: {n_conflicts} region(s) -- markers written to "
            f"{args.file}.\nResolve them, then run:\n"
            f"  {sys.argv[0]} push {args.file}\n"
            "(push will overwrite any doc edits made in the meantime, so "
            "resolve promptly)"
        )
        sys.exit(1)


def cmd_status(args):
    state, base = load_state(args.file)
    local = read_file(args.file)
    print(f"doc: {state['url']}")
    if base is None:
        print("no base snapshot yet")
        return
    remote = clean(api_export(state["doc_id"]), args.raw)
    for name, text, label in [
        ("local", local, "local vs base"),
        ("doc", remote, "doc vs base"),
    ]:
        diff = diff_summary(base, text, "base", name)
        if not diff:
            print(f"{label}: no changes")
        else:
            n = sum(1 for l in diff if l[:1] in "+-" and l[:3] not in ("+++", "---"))
            print(f"{label}: {n} changed line(s)")
            if args.verbose:
                print("\n".join("  " + l for l in diff))
    if not args.verbose:
        print("(use -v to see the diffs)")


def main():
    ap = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    ap.add_argument("--raw", action="store_true",
                    help="skip cleanup of Google's backslash-escaping on export")
    sub = ap.add_subparsers(dest="cmd", required=True)

    p = sub.add_parser("create", help="create a new Google Doc from FILE.md")
    p.add_argument("file")
    p.add_argument("--title", help="doc title (default: file name)")
    p.add_argument("--parent", help="Drive folder id to create the doc in")
    p.set_defaults(func=cmd_create)

    p = sub.add_parser("link", help="attach FILE.md to an existing Google Doc")
    p.add_argument("file")
    p.add_argument("doc", help="doc id or URL")
    p.set_defaults(func=cmd_link)

    p = sub.add_parser("sync", help="3-way merge local file and doc (the main command)")
    p.add_argument("file")
    p.set_defaults(func=cmd_sync)

    p = sub.add_parser("pull", help="force doc -> local (discards local edits)")
    p.add_argument("file")
    p.set_defaults(func=cmd_pull)

    p = sub.add_parser("push", help="force local -> doc (discards doc edits)")
    p.add_argument("file")
    p.set_defaults(func=cmd_push)

    p = sub.add_parser("status", help="show what changed on each side since last sync")
    p.add_argument("file")
    p.add_argument("-v", "--verbose", action="store_true", help="show full diffs")
    p.set_defaults(func=cmd_status)

    args = ap.parse_args()
    args.func(args)


if __name__ == "__main__":
    main()
