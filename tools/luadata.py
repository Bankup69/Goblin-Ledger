"""Reads data-only Lua files (`ns.Name = { ... }` tables of numbers, strings, booleans)
without running them. Anything that isn't a plain table literal is rejected."""
import re

_TOKEN = re.compile(r"""
    (?P<ws>\s+|--\[\[.*?\]\]|--[^\n]*) |
    (?P<str>"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*') |
    (?P<num>-?0x[0-9a-fA-F]+|-?\d+(?:\.\d+)?(?:[eE][-+]?\d+)?) |
    (?P<name>[A-Za-z_][A-Za-z0-9_]*) |
    (?P<op>[{}\[\]=,;.])
""", re.S | re.X)


def _tokens(text):
    pos = 0
    out = []
    while pos < len(text):
        m = _TOKEN.match(text, pos)
        if not m:
            raise ValueError(f"unexpected character at {pos}: {text[pos:pos + 30]!r}")
        pos = m.end()
        kind = m.lastgroup
        if kind == "ws":
            continue
        out.append((kind, m.group()))
    return out


def _unquote(s):
    body = s[1:-1]
    return re.sub(r"\\(.)", lambda m: {"n": "\n", "t": "\t"}.get(m.group(1), m.group(1)), body)


class _Parser:
    def __init__(self, toks):
        self.t, self.i = toks, 0

    def peek(self):
        return self.t[self.i] if self.i < len(self.t) else (None, None)

    def take(self, val=None):
        tok = self.t[self.i]
        if val is not None and tok[1] != val:
            raise ValueError(f"expected {val!r}, got {tok[1]!r}")
        self.i += 1
        return tok

    def value(self):
        kind, v = self.peek()
        if v == "{":
            return self.table()
        self.take()
        if kind == "str":
            return _unquote(v)
        if kind == "num":
            return int(v, 16) if v.lower().startswith(("0x", "-0x")) else (float(v) if "." in v or "e" in v.lower() else int(v))
        if v in ("true", "false"):
            return v == "true"
        if v == "nil":
            return None
        raise ValueError(f"not a literal: {v!r}")

    def table(self):
        self.take("{")
        arr, d, n = [], {}, 0
        while self.peek()[1] != "}":
            kind, v = self.peek()
            if v == "[":
                self.take("[")
                key = self.value()
                self.take("]")
                self.take("=")
                d[key] = self.value()
            elif kind == "name" and self.t[self.i + 1][1] == "=":
                self.take()
                self.take("=")
                d[v] = self.value()
            else:
                n += 1
                d[n] = self.value()
            if self.peek()[1] in (",", ";"):
                self.take()
        self.take("}")
        if d and all(isinstance(k, int) for k in d) and sorted(d) == list(range(1, len(d) + 1)) and n == len(d):
            return [d[k] for k in range(1, len(d) + 1)]
        return d


def read_ns(path):
    """Returns {Name: value} for every top-level `ns.Name = <table>` in the file."""
    text = open(path, encoding="utf-8").read()
    out = {}
    for m in re.finditer(r"^ns\.(\w+)\s*=\s*\{", text, re.M):
        start = m.end() - 1
        toks = _tokens(_balanced(text, start))
        out[m.group(1)] = _Parser(toks).table()
    return out


def _balanced(text, start):
    depth, i, in_str, q = 0, start, False, ""
    while i < len(text):
        c = text[i]
        if in_str:
            if c == "\\":
                i += 2
                continue
            if c == q:
                in_str = False
        elif c in "\"'":
            in_str, q = True, c
        elif c == "-" and text.startswith("--", i):
            j = text.find("\n", i)
            i = j if j != -1 else len(text)
            continue
        elif c == "{":
            depth += 1
        elif c == "}":
            depth -= 1
            if depth == 0:
                return text[start:i + 1]
        i += 1
    raise ValueError("unbalanced table")
