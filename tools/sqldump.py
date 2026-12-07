"""Tiny MySQL-dump reader: yields dict rows for chosen tables. No database server needed."""
import re

def _values(body):
    i, n = 0, len(body)
    row, rows, tok, in_str = [], [], [], False
    while i < n:
        ch = body[i]
        if in_str:
            if ch == "\\":
                nxt = body[i + 1]
                tok.append({"n": "\n", "r": "\r", "t": "\t", "0": "\0"}.get(nxt, nxt)); i += 2; continue
            if ch == "'":
                if i + 1 < n and body[i + 1] == "'":
                    tok.append("'"); i += 2; continue
                in_str = False; i += 1; continue
            tok.append(ch); i += 1; continue
        if ch == "'":
            in_str = True; tok = []; row_is_str = True; i += 1; continue
        if ch == "(":
            row, tok = [], []; i += 1; continue
        if ch in ",)":
            val = "".join(tok).strip() if tok is not None else ""
            row.append(val)
            tok = []
            if ch == ")":
                rows.append(row); row = []
                # skip to next '(' or end
            i += 1; continue
        tok.append(ch); i += 1
    return rows

def _convert(v):
    if v == "NULL": return None
    try:
        return int(v)
    except ValueError:
        try: return float(v)
        except ValueError: return v

def read_tables(path, tables):
    want = set(tables)
    out = {t: [] for t in tables}
    head = re.compile(r"INSERT INTO `(\w+)` \(([^)]*)\) VALUES")
    with open(path, encoding="utf-8", errors="replace") as f:
        buf, table, cols = None, None, None
        for line in f:
            if buf is None:
                m = head.match(line)
                if m and m.group(1) in want:
                    table = m.group(1)
                    cols = [c.strip(" `") for c in m.group(2).split(",")]
                    buf = [line[m.end():]]
                    if line.rstrip().endswith(";"):
                        pass
                    else:
                        continue
                else:
                    continue
            else:
                buf.append(line)
                if not line.rstrip().endswith(";"):
                    continue
            body = "".join(buf).rstrip().rstrip(";")
            for r in _values(body):
                out[table].append(dict(zip(cols, map(_convert, r))))
            buf = None
    return out
