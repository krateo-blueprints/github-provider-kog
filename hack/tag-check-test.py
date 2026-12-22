#!/usr/bin/env python3
"""Offline test of hack/tag-check.py: no network, no server. The HTTP function is injected.

Run: python3 -I hack/tag-check-test.py
Ends in a few seconds. Exit 0 = all pass.
"""
import contextlib
import importlib.util
import io
import json
import os
import re
import sys
import tempfile
import urllib.error

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(HERE, "tag-check.py")
TOKEN = "ghp_SECRETTOKENVALUE0123456789"
API = "https://api.example.test"


def load(source=None):
    """Load tag-check.py (or a mutated copy of its text) as a fresh module."""
    if source is None:
        with open(SRC, encoding="utf-8") as f:
            source = f.read()
    spec = importlib.util.spec_from_loader("tag_check_under_test", loader=None)
    m = importlib.util.module_from_spec(spec)
    exec(compile(source, SRC, "exec"), m.__dict__)
    return m


def j(x):
    return json.dumps(x).encode()


class Fake:
    """Injected GET. routes: path prefix -> list of pages [(status, headers, body)]."""

    def __init__(self, schema, values_pages, repos, schema_status=200, values_status=200, values_body=None,
                 values_headers=None):
        self.calls = []
        self.schema = (schema_status, {}, j(schema))
        self.values_pages = values_pages
        self.values_status = values_status
        self.values_body = values_body
        self.values_headers = values_headers
        self.repos = (200, {}, j(repos))

    def __call__(self, url):
        self.calls.append(url)
        if "/properties/schema" in url:
            return self.schema
        if "/properties/values" in url:
            if self.values_status != 200:
                return self.values_status, {}, b""
            if self.values_body is not None:
                return 200, {}, self.values_body
            mp = re.search(r"[?&]page=(\d+)", url)
            page = int(mp.group(1)) if mp else 1
            body = self.values_pages[page - 1]
            hdr = {}
            if page < len(self.values_pages):
                hdr["link"] = '<%s/orgs/acme/properties/values?per_page=100&page=%d>; rel="next"' % (API, page + 1)
            if self.values_headers:
                hdr = self.values_headers
            return 200, hdr, j(body)
        if "/repos" in url:
            return self.repos
        raise AssertionError("unexpected url " + url)


SCHEMA = [
    {"property_name": "team", "value_type": "string"},
    {"property_name": "tier", "value_type": "single_select"},
    {"property_name": "stack", "value_type": "multi_select"},
]
REPOS = [{"name": "alpha", "visibility": "private"}, {"name": "beta", "visibility": "public"},
         {"name": "gamma", "visibility": "internal"}]
VALUES = [
    {"repository_name": "alpha", "properties": [
        {"property_name": "team", "value": "core"},
        {"property_name": "stack", "value": ["go", "helm"]},
        {"property_name": "tier", "value": None}]},
    {"repository_name": "beta", "properties": [{"property_name": "team", "value": "web"}]},
]


def fake(**kw):
    kw.setdefault("schema", SCHEMA)
    kw.setdefault("values_pages", [VALUES])
    kw.setdefault("repos", REPOS)
    return Fake(**kw)


def check(m, expect, **kw):
    f = fake(**kw)
    return m.run_check(f, API, "acme", expect), f


def verdicts(res):
    return {(r["repo"], r["key"]): r["verdict"] for r in res["rows"]}


def run_main(m, argv, f, expect_obj=None):
    out, err = io.StringIO(), io.StringIO()
    path = None
    if expect_obj is not None:
        fd, path = tempfile.mkstemp(suffix=".json")
        with os.fdopen(fd, "w") as fh:
            json.dump(expect_obj, fh)
        argv = argv + ["--expect", path]
    try:
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            code = m.main(argv, http_get=f)
    finally:
        if path:
            os.unlink(path)
    return code, out.getvalue(), err.getvalue()


# ------------------------------------------------------------------ tests (each takes the module)

def t_verdicts(m):
    exp = {"alpha": {"team": "core", "tier": "tier-1", "stack": ["helm", "go"], "owner": "x"},
           "beta": {"team": "other", "tier": None},
           "nope": {"team": "x"}}
    res, _ = check(m, exp)
    v = verdicts(res)
    assert v[("alpha", "team")] == "OK", v
    assert v[("alpha", "tier")] == "MISSING", v
    assert v[("alpha", "stack")] == "OK", v  # multi_select order irrelevant
    assert v[("alpha", "owner")] == "NOT DEFINED", v
    assert v[("beta", "team")] == "DIFFERENT", v
    assert v[("beta", "tier")] == "OK", v  # null expectation, unset
    assert v[("nope", "team")] == "REPO NOT FOUND", v
    assert res["exit"] == 1
    assert res["repos_checked"] == 3 and res["keys_checked"] == 7, res


def t_all_ok(m):
    res, _ = check(m, {"alpha": {"team": "core"}, "beta": {"team": "web"}})
    assert res["exit"] == 0 and res["differences"] == 0, res


def t_case_insensitive(m):
    res, _ = check(m, {"ALPHA": {"TEAM": "core"}})
    assert verdicts(res)[("ALPHA", "TEAM")] == "OK", res


def t_multiselect_set(m):
    res, _ = check(m, {"alpha": {"stack": ["go"]}})
    assert verdicts(res)[("alpha", "stack")] == "DIFFERENT"
    res, _ = check(m, {"alpha": {"stack": "go"}})
    assert verdicts(res)[("alpha", "stack")] == "DIFFERENT"  # a string is not a set


def t_null_expectation_set(m):
    res, _ = check(m, {"alpha": {"team": None}})
    assert verdicts(res)[("alpha", "team")] == "DIFFERENT"


def t_value_case_exact(m):
    res, _ = check(m, {"alpha": {"team": "Core"}})
    assert verdicts(res)[("alpha", "team")] == "DIFFERENT"


def t_pagination(m):
    p1 = [VALUES[0]]
    p2 = [VALUES[1]]
    res, f = check(m, {"alpha": {"team": "core"}, "beta": {"team": "web"}}, values_pages=[p1, p2])
    vals = [c for c in f.calls if "/properties/values" in c]
    assert len(vals) == 2, f.calls
    assert res["exit"] == 0, res  # beta is only on page 2


def t_foreign_next(m):
    hdr = {"link": '<https://evil.example.test/x?page=2>; rel="next"'}
    f = fake(values_headers=hdr)
    try:
        m.run_check(f, API, "acme", {"alpha": {"team": "core"}})
    except m.CheckError as e:
        assert "another host" in str(e)
    else:
        raise AssertionError("foreign next link not refused")
    assert not any("evil" in c for c in f.calls), f.calls
    hdr = {"link": '<http://api.example.test/x?page=2>; rel="next"'}  # downgrade to http
    try:
        m.run_check(fake(values_headers=hdr), API, "acme", {"alpha": {"team": "core"}})
    except m.CheckError:
        pass
    else:
        raise AssertionError("http next link not refused")


def t_redirect(m):
    class R(Fake):
        def __call__(self, url):
            if "/properties/schema" in url:
                return 302, {"location": "https://evil.example.test/"}, b""
            return super().__call__(url)
    try:
        m.run_check(R([], [[]], []), API, "acme", {"a": {"k": "v"}})
    except m.CheckError as e:
        assert "redirect" in str(e)
    else:
        raise AssertionError("redirect not refused")


def t_real_http_never_follows(m):
    assert m._NoRedirect().redirect_request(None, None, 302, "Found", {}, "https://evil.example.test/") is None
    # the real function turns a 302 into a status, not a follow
    class O:
        def open(self, req, timeout=None):
            raise urllib.error.HTTPError(req.full_url, 302, "Found", {"Location": "https://evil.example.test/"}, None)
    old = m._opener
    m._opener = O()
    try:
        st, _, _ = m.make_http_get(TOKEN)(API + "/orgs/acme/properties/schema")
    finally:
        m._opener = old
    assert st == 302


def t_403_and_404(m):
    for code in (403, 404, 401, 500):
        try:
            check(m, {"alpha": {"team": "core"}}, values_status=code)
        except m.CheckError as e:
            assert "HTTP %d" % code in str(e)
        else:
            raise AssertionError("HTTP %d on values did not stop the check" % code)
    # through main: exit 2, and nothing on stdout that could pass for a result
    code, out, err = run_main(m, ["--org", "acme", "--api-url", API], fake(values_status=403),
                              {"alpha": {"team": "core"}})
    assert code == 2 and out == "" and "HTTP 403" in err, (code, out, err)


def t_malformed(m):
    for body in (b"{not json", b'{"a": 1}', j([{"repository_name": 5}]), j([{"repository_name": "a", "properties": [3]}])):
        try:
            check(m, {"alpha": {"team": "core"}}, values_body=body)
        except m.CheckError:
            continue
        raise AssertionError("malformed %r accepted" % body)
    code, out, err = run_main(m, ["--org", "acme", "--api-url", API], fake(values_body=b"{not json"),
                              {"alpha": {"team": "core"}})
    assert code == 2 and out == ""


def t_empty_and_bad_input(m):
    for bad in ({}, {"alpha": {}}, {"alpha": {"k": 1}}, {"alpha": {"k": []}}, {"alpha": {"k": True}}):
        code, out, err = run_main(m, ["--org", "acme", "--api-url", API], fake(), bad)
        assert code == 2 and out == "", (bad, code)
    for argv in (["--org", "acme"], ["--org", "acme", "--api-url", "http://x.test", "--report"],
                 ["--org", "a/b", "--report"], ["--org", "acme", "--report", "--api-url", "https://u:p@x.test"]):
        code, out, err = run_main(m, argv, fake())
        assert code == 2, argv


def t_storage_limits(m):
    long = "x" * 76
    exp = {"alpha": {"bad key!": "v", "team": long, "tier": 'a"b', "stack": ["ok", "caf\u00e9"], "ok-key_$#": "fine"}}
    res, _ = check(m, exp)
    v = verdicts(res)
    assert v[("alpha", "bad key!")] == "CANNOT STORE"
    assert v[("alpha", "team")] == "CANNOT STORE"
    assert v[("alpha", "tier")] == "CANNOT STORE"
    assert v[("alpha", "stack")] == "CANNOT STORE"
    assert v[("alpha", "ok-key_$#")] == "NOT DEFINED"  # storable, just not defined here
    assert m.storage_problem("k" * 75, "v" * 75) is None
    assert m.storage_problem("k" * 76, "v") is not None
    assert m.storage_problem("k\n", "v") is not None and m.storage_problem("k", "v\n") is not None  # trailing newline


def t_undefined_key_expected_unset(m):
    res, _ = check(m, {"alpha": {"legacy": None}})
    assert verdicts(res)[("alpha", "legacy")] == "OK" and res["exit"] == 0, res


def t_report_counts_only_tagged(m):
    res, _ = check(m, None, values_pages=[[{"repository_name": "alpha", "properties": []}]])
    assert res["repos_checked"] == 0 and res["keys_checked"] == 0 and res["repos_visible"] == 3, res
    assert "listed 0 tags on 0 repositories, of 3" in m.render(res), m.render(res)


def t_public_warning(m):
    res, _ = check(m, {"alpha": {"team": "core"}, "beta": {"team": "web"}})
    assert any("beta" in w and "PUBLIC" in w for w in res["warnings"]), res["warnings"]
    assert not any("alpha" in w for w in res["warnings"])
    res, _ = check(m, None)
    assert any("beta" in w for w in res["warnings"])


def t_report_mode(m):
    res, _ = check(m, None)
    assert res["mode"] == "report" and res["exit"] == 0
    keys = {(r["repo"], r["key"]) for r in res["rows"]}
    assert keys == {("alpha", "team"), ("alpha", "stack"), ("beta", "team")}, keys  # unset tier not listed


def t_token_never_in_output(m):
    os.environ["GH_TOKEN"] = TOKEN
    try:
        cases = [fake(), fake(values_status=403), fake(values_body=b"{bad")]
        for f in cases:
            for flags in ([], ["--json"]):
                code, out, err = run_main(m, ["--org", "acme", "--api-url", API] + flags, f,
                                          {"alpha": {"team": "core"}})
                assert TOKEN not in out + err, "token printed"
        # an unexpected exception: no traceback, no token
        def boom(url):
            raise RuntimeError("Authorization: Bearer " + TOKEN)
        code, out, err = run_main(m, ["--org", "acme", "--api-url", API], boom, {"alpha": {"team": "core"}})
        assert code == 2 and TOKEN not in out + err and "Traceback" not in err, err
        # the token is read from the environment, not from an argument
        assert "--token" not in open(SRC, encoding="utf-8").read().split("def main")[1].split("a = ap.parse_args")[0]
        # the real request carries it only as the Authorization header
        req = m.build_request(API + "/x", TOKEN)
        assert req.get_header("Authorization") == "Bearer " + TOKEN and TOKEN not in req.full_url
    finally:
        del os.environ["GH_TOKEN"]


def t_missing_token(m):
    for k in ("GH_TOKEN", "GITHUB_TOKEN"):
        os.environ.pop(k, None)
    out, err = io.StringIO(), io.StringIO()
    fd, path = tempfile.mkstemp(suffix=".json")
    with os.fdopen(fd, "w") as fh:
        json.dump({"alpha": {"team": "core"}}, fh)
    try:
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            code = m.main(["--org", "acme", "--expect", path])
    finally:
        os.unlink(path)
    assert code == 2 and "no token" in err.getvalue()


def t_only_get(m):
    # 1. every call the check makes is a plain URL on the API host (the injected function has no method argument)
    res, f = check(m, {"alpha": {"team": "core"}}, values_pages=[[VALUES[0]], [VALUES[1]]])
    assert f.calls and all(c.startswith(API + "/orgs/acme/") for c in f.calls), f.calls
    paths = {re.sub(r"\?.*", "", c) for c in f.calls}
    assert paths <= {API + "/orgs/acme/properties/schema", API + "/orgs/acme/properties/values",
                     API + "/orgs/acme/repos"}, paths
    # 2. the only request builder makes a GET without a body
    req = m.build_request(API + "/orgs/acme/repos", TOKEN)
    assert req.get_method() == "GET" and req.data is None
    # 3. the source names no other method and no other way to build a request
    src = open(SRC, encoding="utf-8").read()
    code = "\n".join(l for l in src.splitlines() if not l.strip().startswith("#"))
    code = re.sub(r'""".*?"""', "", code, flags=re.S)
    assert re.findall(r"method\s*=\s*([\"'A-Za-z]+)", code) == ['"GET"'], "a request method other than GET"
    assert not re.search(r"\b(POST|PUT|PATCH|DELETE)\b", code), "a write method is named in the code"
    assert code.count("urllib.request.Request(") == 1 and not re.search(r"urlopen|http\.client|socket|subprocess", code)


TESTS = [t_verdicts, t_all_ok, t_case_insensitive, t_multiselect_set, t_null_expectation_set, t_value_case_exact,
         t_pagination, t_foreign_next, t_redirect, t_real_http_never_follows, t_403_and_404, t_malformed,
         t_empty_and_bad_input, t_storage_limits, t_public_warning, t_report_mode, t_token_never_in_output,
         t_missing_token, t_only_get, t_undefined_key_expected_unset, t_report_counts_only_tagged]


# ------------------------------------------------------------------ mutation checks

def mutate(marker, old, new):
    with open(SRC, encoding="utf-8") as f:
        src = f.read()
    lines = [l for l in src.splitlines() if marker in l]
    assert len(lines) == 1 and old in lines[0], "mutation target %s moved" % marker
    return load(src.replace(lines[0], lines[0].replace(old, new)))


MUTATIONS = [
    ("comparison: exact values always equal", "MUT:compare", "return expected == actual", "return True",
     [t_verdicts, t_value_case_exact]),
    ("pagination: second page never fetched", "MUT:page", "url = next_link(headers, base)", "url = None",
     [t_pagination]),
    ("error handling: HTTP status ignored", "MUT:status", "if status != 200:", "if False:",
     [t_403_and_404]),
]


def run():
    failed = 0
    m = load()
    for t in TESTS:
        try:
            t(m)
            print("PASS  %s" % t.__name__)
        except Exception as e:
            failed += 1
            print("FAIL  %s: %r" % (t.__name__, e))
    caught = 0
    for name, marker, old, new, tests in MUTATIONS:
        mm = mutate(marker, old, new)
        broke = []
        for t in tests:
            try:
                t(mm)
            except Exception:
                broke.append(t.__name__)
        if broke:
            caught += 1
            print("PASS  mutation caught (%s): %s fail" % (name, ", ".join(broke)))
        else:
            failed += 1
            print("FAIL  mutation NOT caught (%s)" % name)
    print("%d tests, %d mutations caught of %d, %d failed" % (len(TESTS), caught, len(MUTATIONS), failed))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(run())
