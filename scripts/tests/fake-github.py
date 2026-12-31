"""A stand-in for GitHub in update-e2e.sh: the part of `gh` that release.sh uses, and the public download addresses.

    fake-github.py serve <folder> <port>
    fake-github.py gh <folder> <arguments of gh...>
"""
import argparse, datetime, http.server, json, pathlib, shutil, sys, urllib.parse

mode, folder = sys.argv[1], pathlib.Path(sys.argv[2])
STATE = folder / "state.json"


def load():
    return json.loads(STATE.read_text()) if STATE.exists() else {"releases": [], "latest": None}


def find(state, tag):
    return next((r for r in state["releases"] if r["tag_name"] == tag), None)


def fail(text):
    sys.exit(f"gh: {text}")


def api(state, path):
    path = path.split("?")[0]
    parts = path.split("/", 3)  # repos, owner, name, the rest
    rest = parts[3] if len(parts) > 3 else ""
    if rest == "":
        return {"private": False}
    if rest == "releases":
        return state["releases"]
    if rest.startswith("commits/"):
        return {"sha": rest[8:]}
    if rest.startswith("git/ref/tags/"):
        release = find(state, rest[13:])
        if release and not release["draft"]:
            return {"ref": rest}
    fail("Not Found (HTTP 404)")


def receive(files, assets):
    """Like GitHub on a slow line: large files sent at the same time run out of time, and so does the first try of any."""
    large = [f for f in files if pathlib.Path(f).stat().st_size > 1_000_000]
    tried = assets / ".tried"
    if len(large) > 1 or (large and not tried.exists()):
        tried.touch()
        fail("HTTP 408: Upload body timed out due to inactivity")
    for file in files:
        shutil.copy(file, assets)


def gh(args):
    state = load()
    if args[0] == "api":
        return print(json.dumps(api(state, args[1])))
    if args[0] != "release":
        fail(f"not in the stand-in: {args}")
    parser = argparse.ArgumentParser()
    parser.add_argument("action", choices=["create", "upload", "download", "edit"])
    parser.add_argument("tag")
    parser.add_argument("files", nargs="*")
    parser.add_argument("--draft", nargs="?", const="true")
    parser.add_argument("--latest", action="store_true")
    parser.add_argument("--clobber", action="store_true")
    for name in ["repo", "target", "title", "notes-file", "dir", "pattern"]:
        parser.add_argument("--" + name)
    a = parser.parse_args(args[1:])
    release, assets = find(state, a.tag), folder / "assets" / a.tag
    if a.action == "create":
        if release or a.draft != "true" or not a.target:
            fail("create needs a new tag, --draft and --target")
        assets.mkdir(parents=True)
        state["releases"].append({"tag_name": a.tag, "draft": True, "published_at": None})
        STATE.write_text(json.dumps(state))
        receive(a.files, assets)
    elif not release:
        fail("release not found")
    elif a.action == "upload":
        return receive(a.files, assets)
    elif a.action == "download":
        files = [f for f in assets.iterdir() if f.name != ".tried" and a.pattern in (None, f.name)]
        if not files:
            fail("no assets match")
        for file in files:
            shutil.copy(file, a.dir)
        return
    else:
        if a.draft == "false" and release["draft"]:
            release.update(draft=False, published_at=datetime.datetime.now(datetime.timezone.utc).isoformat())
        if a.latest:
            if release["draft"]:
                fail("a draft cannot be the latest")
            state["latest"] = a.tag
    STATE.write_text(json.dumps(state))


class Downloads(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        state = load()
        parts = [urllib.parse.unquote(p) for p in self.path.split("/")[1:]]  # owner, name, releases, ...
        if len(parts) == 6 and parts[2:5] == ["releases", "latest", "download"] and state["latest"]:
            self.send_response(302)
            self.send_header("Location", f"/{parts[0]}/{parts[1]}/releases/download/{state['latest']}/{parts[5]}")
            self.send_header("Content-Length", "0")
            return self.end_headers()
        release = find(state, parts[4]) if len(parts) == 6 and parts[2:4] == ["releases", "download"] else None
        file = folder / "assets" / parts[4] / parts[5] if release and not release["draft"] else None
        if not file or ".." in parts or not file.is_file():
            return self.send_error(404)
        self.send_response(200)
        self.send_header("Content-Type", "application/octet-stream")
        self.send_header("Content-Length", str(file.stat().st_size))
        self.end_headers()
        with file.open("rb") as body:
            shutil.copyfileobj(body, self.wfile)


if mode == "gh":
    gh(sys.argv[3:])
else:
    http.server.ThreadingHTTPServer(("127.0.0.1", int(sys.argv[3])), Downloads).serve_forever()
