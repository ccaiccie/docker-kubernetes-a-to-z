#!/usr/bin/env python3
"""A tiny REST API shaped like the Kubernetes API, for lesson 01.06.

Python standard library only, plus PyYAML for YAML bodies.
Listens on 127.0.0.1 only. Data lives in memory and is gone when it stops.

  GET    /healthz
  GET    /apis/demo/v1/widgets            list (kind WidgetList)
  POST   /apis/demo/v1/widgets            create (201 + Location)
  GET    /apis/demo/v1/widgets/NAME       read
  PUT    /apis/demo/v1/widgets/NAME       replace (409 if resourceVersion is stale)
  PATCH  /apis/demo/v1/widgets/NAME       merge patch (RFC 7396) or JSON patch (RFC 6902)
  DELETE /apis/demo/v1/widgets/NAME       delete
"""
import copy, json, secrets, sys, threading, uuid
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import yaml

BASE = "/apis/demo/v1/widgets"
STORE, LOCK = {}, threading.Lock()
RV = [0]


def next_rv():
    RV[0] += 1
    return str(RV[0])


def status(code, reason, message):
    return code, {"kind": "Status", "apiVersion": "v1", "status": "Failure",
                  "reason": reason, "message": message, "code": code}


def merge_patch(target, patch):
    """RFC 7396 section 2, as written."""
    if not isinstance(patch, dict):
        return copy.deepcopy(patch)
    if not isinstance(target, dict):
        target = {}
    out = copy.deepcopy(target)
    for k, v in patch.items():
        if v is None:
            out.pop(k, None)
        else:
            out[k] = merge_patch(out.get(k), v)
    return out


def _pointer(path):
    if path == "":
        return []
    if not path.startswith("/"):
        raise ValueError("bad JSON pointer: " + path)
    return [p.replace("~1", "/").replace("~0", "~") for p in path[1:].split("/")]


def json_patch(doc, ops):
    """RFC 6902 operations add, remove, replace and test."""
    doc = copy.deepcopy(doc)
    for op in ops:
        parts = _pointer(op["path"])
        parent = doc
        for p in parts[:-1]:
            parent = parent[int(p)] if isinstance(parent, list) else parent[p]
        last = parts[-1]
        key = (len(parent) if last == "-" else int(last)) if isinstance(parent, list) else last
        kind = op["op"]
        if kind == "test":
            if parent[key] != op["value"]:
                raise AssertionError("test failed at " + op["path"])
        elif kind == "remove":
            del parent[key]
        elif kind == "replace":
            parent[key]  # must exist
            parent[key] = op["value"]
        elif kind == "add":
            if isinstance(parent, list):
                parent.insert(key, op["value"])
            else:
                parent[key] = op["value"]
        else:
            raise ValueError("unsupported op: " + kind)
    return doc


class Handler(BaseHTTPRequestHandler):
    server_version = "toy-api/1.0"

    def log_message(self, fmt, *args):
        sys.stderr.write("%s %s\n" % (self.log_date_time_string(), fmt % args))

    # ---------- helpers ----------
    def send(self, code, body, extra=None):
        accept = self.headers.get("Accept", "")
        if "yaml" in accept:
            data, ctype = yaml.safe_dump(body, sort_keys=False).encode(), "application/yaml"
        else:
            data, ctype = (json.dumps(body, indent=2) + "\n").encode(), "application/json"
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(data)))
        for k, v in (extra or {}).items():
            self.send_header(k, v)
        self.end_headers()
        self.wfile.write(data)

    def read_body(self, allowed):
        ctype = self.headers.get("Content-Type", "").split(";")[0].strip()
        if ctype not in allowed:
            raise ApiError(*status(415, "UnsupportedMediaType",
                                   "content type %r is not supported here; use one of %s" % (ctype, ", ".join(allowed))))
        raw = self.rfile.read(int(self.headers.get("Content-Length", 0) or 0)).decode("utf-8")
        try:
            body = yaml.safe_load(raw) if "yaml" in ctype else json.loads(raw)
        except (ValueError, yaml.YAMLError) as e:
            raise ApiError(*status(400, "BadRequest", "could not parse the request body: %s" % str(e).splitlines()[0]))
        return ctype, body

    def route(self):
        path = self.path.split("?")[0].rstrip("/")
        if path == "/healthz":
            return "health", None
        if path == BASE:
            return "collection", None
        if path.startswith(BASE + "/") and "/" not in path[len(BASE) + 1:]:
            return "item", path[len(BASE) + 1:]
        raise ApiError(*status(404, "NotFound", "no such path: " + path))

    @staticmethod
    def validate(obj):
        if not isinstance(obj, dict):
            raise ApiError(*status(400, "BadRequest", "the body must be an object"))
        problems = []
        if obj.get("apiVersion") != "demo/v1":
            problems.append("apiVersion must be demo/v1")
        if obj.get("kind") != "Widget":
            problems.append("kind must be Widget")
        if not isinstance(obj.get("spec"), dict):
            problems.append("spec is required")
        if problems:
            raise ApiError(*status(422, "Invalid", "Widget is invalid: " + "; ".join(problems)))

    def dispatch(self, method):
        try:
            where, name = self.route()
            fn = getattr(self, "%s_%s" % (method.lower(), where), None)
            if fn is None:
                raise ApiError(*status(405, "MethodNotAllowed", "%s is not allowed on this path" % method))
            code, body, extra = fn(name)
            self.send(code, body, extra)
        except ApiError as e:
            self.send(e.code, e.body)

    def do_GET(self): self.dispatch("GET")
    def do_POST(self): self.dispatch("POST")
    def do_PUT(self): self.dispatch("PUT")
    def do_PATCH(self): self.dispatch("PATCH")
    def do_DELETE(self): self.dispatch("DELETE")

    # ---------- endpoints ----------
    def get_health(self, _):
        return 200, {"status": "ok"}, None

    def get_collection(self, _):
        with LOCK:
            items = [STORE[k] for k in sorted(STORE)]
        return 200, {"apiVersion": "demo/v1", "kind": "WidgetList",
                     "metadata": {"resourceVersion": str(RV[0])}, "items": items}, None

    def post_collection(self, _):
        _, obj = self.read_body(("application/json", "application/yaml"))
        self.validate(obj)
        meta = obj.setdefault("metadata", {})
        with LOCK:
            if not meta.get("name"):
                if not meta.get("generateName"):
                    raise ApiError(*status(422, "Invalid", "metadata.name or metadata.generateName is required"))
                meta["name"] = meta["generateName"] + secrets.token_hex(3)[:5]
            name = meta["name"]
            if name in STORE:
                raise ApiError(*status(409, "AlreadyExists", 'widgets "%s" already exists' % name))
            meta["uid"] = str(uuid.uuid4())
            meta["creationTimestamp"] = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
            meta["resourceVersion"] = next_rv()
            STORE[name] = obj
        return 201, obj, {"Location": "%s/%s" % (BASE, name)}

    def _get(self, name):
        if name not in STORE:
            raise ApiError(*status(404, "NotFound", 'widgets "%s" not found' % name))
        return STORE[name]

    def get_item(self, name):
        with LOCK:
            return 200, self._get(name), None

    def put_item(self, name):
        _, obj = self.read_body(("application/json", "application/yaml"))
        self.validate(obj)
        meta = obj.setdefault("metadata", {})
        with LOCK:
            cur = self._get(name)
            sent_rv = meta.get("resourceVersion")
            if sent_rv and sent_rv != cur["metadata"]["resourceVersion"]:
                raise ApiError(*status(409, "Conflict",
                                       'Operation cannot be fulfilled on widgets "%s": the object has been modified; '
                                       'please apply your changes to the latest version and try again' % name))
            meta["name"] = name
            for k in ("uid", "creationTimestamp"):
                meta[k] = cur["metadata"][k]
            body_of = lambda o: {k: v for k, v in o.items() if k != "metadata"}
            changed = body_of(obj) != body_of(cur) or meta.get("labels") != cur["metadata"].get("labels")
            meta["resourceVersion"] = next_rv() if changed else cur["metadata"]["resourceVersion"]
            STORE[name] = obj
        return 200, obj, None

    def patch_item(self, name):
        ctype, patch = self.read_body(("application/merge-patch+json", "application/json-patch+json"))
        with LOCK:
            cur = self._get(name)
            try:
                new = merge_patch(cur, patch) if ctype == "application/merge-patch+json" else json_patch(cur, patch)
            except AssertionError as e:
                raise ApiError(*status(422, "Invalid", str(e)))
            except (KeyError, IndexError, ValueError, TypeError) as e:
                raise ApiError(*status(422, "Invalid", "the patch could not be applied: %r" % (e,)))
            self.validate(new)
            for k in ("name", "uid", "creationTimestamp"):
                new["metadata"][k] = cur["metadata"][k]
            new["metadata"]["resourceVersion"] = cur["metadata"]["resourceVersion"]
            if new != cur:
                new["metadata"]["resourceVersion"] = next_rv()
            STORE[name] = new
        return 200, new, None

    def delete_item(self, name):
        with LOCK:
            obj = self._get(name)
            del STORE[name]
        return 200, obj, None


class ApiError(Exception):
    def __init__(self, code, body):
        self.code, self.body = code, body


if __name__ == "__main__":
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 8097
    srv = ThreadingHTTPServer(("127.0.0.1", port), Handler)
    sys.stderr.write("toy-api listening on 127.0.0.1:%d\n" % port)
    srv.serve_forever()
