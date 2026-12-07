#!/usr/bin/env python3
"""
Goblin Ledger Sync
==================
Pulls WoW Forever auction house data from Blizzard's official Game Data API
every hour, keeps a local price history, works out time-of-day patterns
(the heatmap), estimated sales per day, and writes it all into the
GoblinLedger_Data addon so the in-game addon can read it after /reload.

Standard library only. No installs needed beyond Python 3.9+.

Commands:
    python goblin_sync.py setup     first-time setup (keys, market, WoW folder)
    python goblin_sync.py once      fetch one snapshot + export, then exit
    python goblin_sync.py run       keep running, check every 15 minutes
    python goblin_sync.py export    rebuild the addon data file from history
    python goblin_sync.py status    show what's stored
"""
from __future__ import annotations

import argparse
import base64
import datetime as dt
import email.utils
import json
import os
import sqlite3
import statistics
import sys
import re
import time
import urllib.error
import urllib.parse
import urllib.request
from collections import defaultdict

HERE = os.path.dirname(os.path.abspath(__file__))
CONFIG_PATH = os.path.join(HERE, "config.json")
DB_PATH = os.path.join(HERE, "goblin_ledger.sqlite")

DEFAULT_CONFIG = {
    "client_id": "",
    "client_secret": "",
    "region": "us",
    "locale": "en_US",
    "dynamic_namespace": "",      # found by setup, e.g. dynamic-<something>-us
    "static_namespace": "",
    "ruleset_id": None,           # WoW Forever: rulesets replace realms
    "connected_realm_id": None,   # older Classic-style API, fallback only
    "auction_house_id": None,     # primary house (back-compat / default view)
    "auction_house_ids": [],      # every house tracked, e.g. Alliance + Blackwater
    "house_labels": {},           # {"111": "Alliance 111"}
    "house_choice_is_a_guess": False,
    "market_label": "",
    "addon_data_dir": "",         # ..._forever_/Interface/AddOns/GoblinLedger_Data
    "history_days": 28,
    "check_every_minutes": 15,
    "names_per_run": 1500,
}

# Namespaces to try when looking for Forever. The first one that answers wins.
NAMESPACE_GUESSES = [
    "dynamic-classic1x-{r}",
    "dynamic-classicann-{r}",
    "dynamic-classic-{r}",
]

# Market value = quantity-weighted mean of the cheapest share of listings.
MARKET_CHEAPEST_SHARE = 0.25
# A disappearing listing only counts as "sold" if it was priced near market.
SOLD_PRICE_CEILING = 1.25
# Heatmap scale: ratio to the item's 7-day baseline mapped onto digits 0..9.
HEAT_LOW, HEAT_HIGH = 0.85, 1.15
MIN_SNAPSHOTS_FOR_HEAT = 24


# --------------------------------------------------------------------------
# Config
# --------------------------------------------------------------------------
def load_config() -> dict:
    cfg = dict(DEFAULT_CONFIG)
    if os.path.exists(CONFIG_PATH):
        # utf-8-sig: tolerates a byte-order mark, which Windows PowerShell adds
        with open(CONFIG_PATH, "r", encoding="utf-8-sig") as f:
            cfg.update(json.load(f))
    return cfg


def save_config(cfg: dict) -> None:
    with open(CONFIG_PATH, "w", encoding="utf-8") as f:
        json.dump(cfg, f, indent=2)


# --------------------------------------------------------------------------
# Blizzard API
# --------------------------------------------------------------------------
class Api:
    def __init__(self, cfg: dict):
        self.cfg = cfg
        self.token = None
        self.token_expires = 0

    def _auth(self) -> str:
        if self.token and time.time() < self.token_expires - 60:
            return self.token
        if not self.cfg["client_id"] or not self.cfg["client_secret"]:
            raise SystemExit("No Blizzard API keys in config.json. Run: python goblin_sync.py setup")
        basic = base64.b64encode(f'{self.cfg["client_id"]}:{self.cfg["client_secret"]}'.encode()).decode()
        req = urllib.request.Request(
            "https://oauth.battle.net/token",
            data=b"grant_type=client_credentials",
            headers={"Authorization": f"Basic {basic}",
                     "Content-Type": "application/x-www-form-urlencoded"},
        )
        try:
            with urllib.request.urlopen(req, timeout=30) as r:
                data = json.load(r)
        except urllib.error.HTTPError as e:
            raise SystemExit(f"Blizzard rejected the API keys (HTTP {e.code}). Check client_id/secret.")
        self.token = data["access_token"]
        self.token_expires = time.time() + int(data.get("expires_in", 3600))
        return self.token

    def get(self, path: str, namespace: str, params: dict | None = None,
            if_modified_since: str | None = None):
        """Returns (json_or_None, headers). None on 404/304."""
        region = self.cfg["region"]
        q = {"namespace": namespace, "locale": self.cfg["locale"]}
        if params:
            q.update(params)
        url = f"https://{region}.api.blizzard.com{path}?{urllib.parse.urlencode(q)}"
        for attempt in range(5):
            headers = {"Authorization": f"Bearer {self._auth()}"}
            if if_modified_since:
                headers["If-Modified-Since"] = if_modified_since
            req = urllib.request.Request(url, headers=headers)
            try:
                with urllib.request.urlopen(req, timeout=120) as r:
                    return json.load(r), dict(r.headers)
            except urllib.error.HTTPError as e:
                if e.code in (304, 403, 404):
                    return None, dict(e.headers or {})
                if e.code == 401:
                    self.token = None
                    continue
                if e.code in (429, 500, 502, 503, 504):
                    time.sleep(2 ** attempt)
                    continue
                raise
            except urllib.error.URLError:
                time.sleep(2 ** attempt)
        return None, {}


# --------------------------------------------------------------------------
# Storage
# --------------------------------------------------------------------------
SCHEMA = """
CREATE TABLE IF NOT EXISTS snapshots (house INTEGER, ts INTEGER, last_modified TEXT,
                                      auctions INTEGER, PRIMARY KEY (house, ts));
CREATE TABLE IF NOT EXISTS market (house INTEGER, item_id INTEGER, ts INTEGER, market INTEGER,
                                   min_unit INTEGER, qty INTEGER, PRIMARY KEY (house, item_id, ts));
CREATE TABLE IF NOT EXISTS live (house INTEGER, auction_id INTEGER, item_id INTEGER, unit INTEGER,
                                 qty INTEGER, time_left TEXT, PRIMARY KEY (house, auction_id));
CREATE TABLE IF NOT EXISTS sold (house INTEGER, item_id INTEGER, ts INTEGER, qty INTEGER, unit INTEGER);
CREATE INDEX IF NOT EXISTS sold_item ON sold (house, item_id, ts);
CREATE TABLE IF NOT EXISTS items (item_id INTEGER PRIMARY KEY, name TEXT, class TEXT, subclass TEXT,
                                  sell_price INTEGER, req_skill TEXT, req_level INTEGER, fetched INTEGER);
"""


def db_connect(path: str = DB_PATH) -> sqlite3.Connection:
    con = sqlite3.connect(path, timeout=60)
    try:
        con.execute("PRAGMA journal_mode=WAL")   # readers don't block the writer
        con.execute("PRAGMA busy_timeout=60000")
    except sqlite3.DatabaseError:
        pass
    # Databases written before 0.4.0 have no house column, and their rows can't be
    # attributed to one house now. Item names/vendor prices are house-independent, so keep those.
    cols = [r[1] for r in con.execute("PRAGMA table_info(market)")]
    if cols and "house" not in cols:
        print("Upgrading the price database for multiple auction houses "
              "(previous price history is dropped; item names are kept).")
        for t in ("market", "live", "sold", "snapshots"):
            con.execute(f"DROP TABLE IF EXISTS {t}")
        con.execute("DROP INDEX IF EXISTS sold_item")
        con.commit()
    con.executescript(SCHEMA)
    return con


def cfg_houses(cfg: dict) -> list[int]:
    """Every auction house we track, primary first."""
    ids = [int(h) for h in (cfg.get("auction_house_ids") or []) if h is not None]
    primary = cfg.get("auction_house_id")
    if primary is not None and int(primary) not in ids:
        ids.insert(0, int(primary))
    return ids


def house_label(cfg: dict, house: int) -> str:
    return (cfg.get("house_labels") or {}).get(str(house)) or f"House {house}"


def unit_price(a: dict) -> int | None:
    qty = int(a.get("quantity", 1) or 1)
    if a.get("unit_price"):
        return int(a["unit_price"])
    if a.get("buyout"):
        return int(a["buyout"]) // max(qty, 1)
    return None  # bid-only listings are ignored


def market_value(listings: list[tuple[int, int]]) -> int:
    """listings = [(unit, qty)]. Weighted mean of the cheapest share of units."""
    listings = sorted(listings)
    total = sum(q for _, q in listings)
    want = max(1, int(total * MARKET_CHEAPEST_SHARE))
    got, value = 0, 0
    for unit, qty in listings:
        take = min(qty, want - got)
        value += unit * take
        got += take
        if got >= want:
            break
    return int(value / max(got, 1))


def ingest(con: sqlite3.Connection, house: int, ts: int, auctions: list[dict],
           last_modified: str = "") -> dict:
    """Store one snapshot of one auction house. Returns small stats dict."""
    by_item: dict[int, list[tuple[int, int]]] = defaultdict(list)
    current: dict[int, tuple] = {}
    for a in auctions:
        item_id = int(a["item"]["id"])
        up = unit_price(a)
        qty = int(a.get("quantity", 1) or 1)
        if up is None or up <= 0:
            continue
        by_item[item_id].append((up, qty))
        current[int(a["id"])] = (item_id, up, qty, a.get("time_left", ""))

    markets = {}
    rows = []
    for item_id, listings in by_item.items():
        m = market_value(listings)
        markets[item_id] = m
        rows.append((house, item_id, ts, m, min(u for u, _ in listings), sum(q for _, q in listings)))
    con.executemany("INSERT OR REPLACE INTO market VALUES (?,?,?,?,?,?)", rows)

    # Sales estimate: listings that vanished early and were priced near market.
    prev_ts = con.execute("SELECT MAX(ts) FROM snapshots WHERE house=? AND ts < ?",
                          (house, ts)).fetchone()[0]
    sold_rows = []
    if prev_ts is not None:
        prev_market = dict(con.execute("SELECT item_id, market FROM market WHERE house=? AND ts=?",
                                       (house, prev_ts)))
        for auction_id, item_id, unit, qty, time_left in con.execute(
                "SELECT auction_id, item_id, unit, qty, time_left FROM live WHERE house=?", (house,)):
            if auction_id in current:
                continue
            if time_left == "SHORT":
                continue  # probably expired, not bought
            pm = prev_market.get(item_id)
            if pm and unit <= pm * SOLD_PRICE_CEILING:
                sold_rows.append((house, item_id, prev_ts, qty, unit))
    con.executemany("INSERT INTO sold VALUES (?,?,?,?,?)", sold_rows)

    con.execute("DELETE FROM live WHERE house=?", (house,))
    con.executemany("INSERT INTO live VALUES (?,?,?,?,?,?)",
                    [(house, k, *v) for k, v in current.items()])
    con.execute("INSERT OR REPLACE INTO snapshots VALUES (?,?,?,?)",
                (house, ts, last_modified, len(auctions)))
    con.commit()
    return {"items": len(rows), "auctions": len(auctions), "sold_listings": len(sold_rows)}


def prune(con: sqlite3.Connection, days: int) -> None:
    cutoff = int(time.time()) - days * 86400
    for table in ("market", "sold", "snapshots"):
        con.execute(f"DELETE FROM {table} WHERE ts < ?", (cutoff,))
    con.commit()


# --------------------------------------------------------------------------
# Analysis
# --------------------------------------------------------------------------
def how_bucket(ts: int) -> int:
    """Hour-of-week in UTC, Monday 00:00 = 0 ... Sunday 23:00 = 167."""
    d = dt.datetime.fromtimestamp(ts, dt.timezone.utc)
    return d.weekday() * 24 + d.hour


def digit(ratio: float) -> str:
    x = (ratio - HEAT_LOW) / (HEAT_HIGH - HEAT_LOW) * 9
    return str(int(round(min(9, max(0, x)))))


def analyse(con: sqlite3.Connection, house: int, now: int | None = None) -> dict:
    now = now or int(time.time())
    out = {}
    series: dict[int, list[tuple[int, int, int, int]]] = defaultdict(list)
    for item_id, ts, m, mn, q in con.execute(
            "SELECT item_id, ts, market, min_unit, qty FROM market WHERE house=? "
            "ORDER BY item_id, ts", (house,)):
        series[item_id].append((ts, m, mn, q))

    sold_by_item: dict[int, list[tuple[int, int]]] = defaultdict(list)
    for item_id, ts, qty in con.execute("SELECT item_id, ts, qty FROM sold WHERE house=?", (house,)):
        sold_by_item[item_id].append((ts, qty))

    snap_ts = [r[0] for r in con.execute(
        "SELECT ts FROM snapshots WHERE house=? ORDER BY ts", (house,))]
    latest = snap_ts[-1] if snap_ts else None
    span_days = max(1.0, (snap_ts[-1] - snap_ts[0]) / 86400) if len(snap_ts) > 1 else 1.0
    # How many snapshots fell in each hour-of-week bucket (for per-bucket sales averages).
    bucket_snaps = defaultdict(int)
    for t in snap_ts:
        bucket_snaps[how_bucket(t)] += 1

    for item_id, pts in series.items():
        last = pts[-1]
        on_now = latest is not None and last[0] == latest
        markets = [p[1] for p in pts]
        hist_cut = now - 14 * 86400
        hist = statistics.median([p[1] for p in pts if p[0] >= hist_cut] or markets)

        # Daily medians -> 7-day centred baseline, so a rising/falling economy
        # doesn't pollute the time-of-day pattern.
        daily: dict[int, list[int]] = defaultdict(list)
        for ts, m, _, _ in pts:
            daily[ts // 86400].append(m)
        daily_med = {d: statistics.median(v) for d, v in daily.items()}

        heat_p, heat_s, bh, sh, swing = "", "", -1, -1, 0
        if len(pts) >= MIN_SNAPSHOTS_FOR_HEAT:
            sums, counts = [0.0] * 168, [0] * 168
            for ts, m, _, _ in pts:
                d = ts // 86400
                base_vals = [daily_med[k] for k in range(d - 3, d + 4) if k in daily_med]
                base = statistics.median(base_vals)
                if base <= 0:
                    continue
                b = how_bucket(ts)
                sums[b] += m / base
                counts[b] += 1
            ratios = [sums[i] / counts[i] if counts[i] else None for i in range(168)]
            heat_p = "".join(digit(r) if r is not None else "-" for r in ratios)
            valid = [(r, i) for i, r in enumerate(ratios) if r is not None]
            if valid:
                lo, hi = min(valid), max(valid)
                bh, sh = lo[1], hi[1]
                swing = int(round((hi[0] - lo[0]) * 100))

            sold_b = [0.0] * 168
            for ts, qty in sold_by_item.get(item_id, []):
                sold_b[how_bucket(ts)] += qty
            per = [sold_b[i] / bucket_snaps[i] if bucket_snaps[i] else 0 for i in range(168)]
            peak = max(per) if per else 0
            if peak > 0:
                heat_s = "".join(str(int(round(v / peak * 9))) for v in per)

        week_cut = now - 7 * 86400
        sold_recent = sum(q for ts, q in sold_by_item.get(item_id, []) if ts >= week_cut)
        days_recent = min(7.0, span_days)
        per_day = sold_recent / days_recent if days_recent else 0

        out[item_id] = {
            "m": last[1] if on_now else hist,
            "mb": last[2] if on_now else 0,
            "h": int(hist),
            "q": last[3] if on_now else 0,
            "s": round(per_day, 1),
            "sw": swing,
            "bh": bh,
            "sh": sh,
            "hp": heat_p,
            "hs": heat_s,
        }
    return {"items": out, "snapshots": len(snap_ts),
            "first": snap_ts[0] if snap_ts else 0, "latest": latest or 0}


# --------------------------------------------------------------------------
# Item names / recipe info (one-time per item, cached in SQLite)
# --------------------------------------------------------------------------
def fetch_item_info(api: Api, con: sqlite3.Connection, cfg: dict, limit: int) -> int:
    if not cfg.get("static_namespace"):
        return 0
    missing = [r[0] for r in con.execute(
        "SELECT DISTINCT m.item_id FROM market m LEFT JOIN items i ON i.item_id = m.item_id "
        "WHERE i.item_id IS NULL LIMIT ?", (limit,))]
    done = 0
    for item_id in missing:
        data, _ = api.get(f"/data/wow/item/{item_id}", cfg["static_namespace"])
        name = cls = sub = req_skill = None
        sell = req_level = 0
        if data:
            name = data.get("name")
            cls = (data.get("item_class") or {}).get("name")
            sub = (data.get("item_subclass") or {}).get("name")
            sell = int(data.get("sell_price") or 0)
            req_level = int(data.get("required_level") or 0)
            preview = data.get("preview_item") or {}
            skill = ((preview.get("requirements") or {}).get("skill")
                     or (data.get("requirements") or {}).get("skill") or {})
            prof = (skill.get("profession") or {}).get("name")
            if prof:
                req_skill = f'{prof}:{skill.get("level", 0)}'
        con.execute("INSERT OR REPLACE INTO items VALUES (?,?,?,?,?,?,?,?)",
                    (item_id, name, cls, sub, sell, req_skill, req_level, int(time.time())))
        done += 1
        if done % 100 == 0:
            con.commit()
        time.sleep(0.02)  # stay well under Blizzard's rate limit
    con.commit()
    return done


# --------------------------------------------------------------------------
# Lua export
# --------------------------------------------------------------------------
def lua_str(s: str) -> str:
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"').replace("\n", " ") + '"'


def export_lua(con: sqlite3.Connection, cfg: dict, out_dir: str | None = None) -> str:
    out_dir = out_dir or cfg.get("addon_data_dir")
    if not out_dir:
        raise SystemExit("addon_data_dir isn't set. Run: python goblin_sync.py setup")
    os.makedirs(out_dir, exist_ok=True)

    houses = cfg_houses(cfg)
    results = {h: analyse(con, h) for h in houses}
    primary = houses[0] if houses else None
    pres = results.get(primary, {"items": {}, "first": 0, "latest": 0, "snapshots": 0})

    lines = [
        "-- Generated by goblin_sync.py. Do not edit; it is rewritten every hour.",
        "GoblinLedger_Data = {",
        "  meta = {",
        f"    generated = {int(time.time())},",
        f"    first = {pres['first']},",
        f"    latest = {pres['latest']},",
        f"    snapshots = {pres['snapshots']},",
        f"    market = {lua_str(cfg.get('market_label') or '')},",
        f"    heatLow = {HEAT_LOW}, heatHigh = {HEAT_HIGH},",
        f"    primaryHouse = {primary if primary is not None else 0},",
        f"    houseGuess = {'true' if cfg.get('house_choice_is_a_guess') else 'false'},",
        "    houses = {",
    ]
    for h in houses:
        r = results[h]
        lines.append(f'      {{ id = {h}, name = {lua_str(house_label(cfg, h))}, '
                     f'snapshots = {r["snapshots"]}, first = {r["first"]}, latest = {r["latest"]} }},')
    lines += [
        "    },",
        "  },",
        "  -- itemID = 'market,minBuyout,historical,qty,soldPerDay,swing%,cheapHour,priceyHour,priceHeat,salesHeat'",
        "  itemsByHouse = {",
    ]
    for h in houses:
        lines.append(f"    [{h}] = {{")
        for item_id, v in sorted(results[h]["items"].items()):
            rec = ",".join(str(v[k]) for k in ("m", "mb", "h", "q", "s", "sw", "bh", "sh", "hp", "hs"))
            lines.append(f'      [{item_id}]="{rec}",')
        lines.append("    },")
    lines.append("  },")

    # Back-compat: `items` stays the primary house, so anything reading the old shape still works.
    lines.append("  items = {")
    for item_id, v in sorted(pres["items"].items()):
        rec = ",".join(str(v[k]) for k in ("m", "mb", "h", "q", "s", "sw", "bh", "sh", "hp", "hs"))
        lines.append(f'    [{item_id}]="{rec}",')
    lines.append("  },")

    # Item names, recipe tags and vendor prices are the same in every house.
    lines.append("  names = {")
    for item_id, name in con.execute("SELECT item_id, name FROM items WHERE name IS NOT NULL ORDER BY item_id"):
        lines.append(f"    [{item_id}]={lua_str(name)},")
    lines.append("  },")
    lines.append("  -- recipe items: itemID = 'Profession:requiredSkill'")
    lines.append("  recipes = {")
    for item_id, req in con.execute("SELECT item_id, req_skill FROM items WHERE req_skill IS NOT NULL ORDER BY item_id"):
        lines.append(f"    [{item_id}]={lua_str(req)},")
    lines.append("  },")
    lines.append("  vendor = {")
    for item_id, sp in con.execute("SELECT item_id, sell_price FROM items WHERE sell_price > 0 ORDER BY item_id"):
        lines.append(f"    [{item_id}]={sp},")
    lines.append("  },")
    lines.append("}")

    path = os.path.join(out_dir, "Data.lua")
    tmp = path + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")
    os.replace(tmp, path)
    return path


# --------------------------------------------------------------------------
# Commands
# --------------------------------------------------------------------------
def fetch_once(cfg: dict, api: Api, con: sqlite3.Connection, verbose: bool = True) -> bool:
    houses = cfg_houses(cfg)
    if not (cfg.get("dynamic_namespace") and houses
            and (cfg.get("ruleset_id") or cfg.get("connected_realm_id"))):
        raise SystemExit("Market not chosen yet. Run: python goblin_sync.py setup")

    got_any = False
    totals = {"auctions": 0, "items": 0, "sold_listings": 0}
    for house in houses:
        label = house_label(cfg, house)
        last = con.execute("SELECT last_modified FROM snapshots WHERE house=? "
                           "ORDER BY ts DESC LIMIT 1", (house,)).fetchone()
        if cfg.get("ruleset_id"):
            path = f'/data/wow/ruleset/{cfg["ruleset_id"]}/auctions/{house}'
        else:
            path = f'/data/wow/connected-realm/{cfg["connected_realm_id"]}/auctions/{house}'
        data, headers = api.get(path, cfg["dynamic_namespace"],
                                if_modified_since=last[0] if last else None)
        if data and cfg.get("ruleset_id"):
            # Forever keeps commodities (stackable mats) per house, in a separate list
            com, _ = api.get(path + "/commodities", cfg["dynamic_namespace"])
            if com and com.get("auctions"):
                data["auctions"] = (data.get("auctions") or []) + com["auctions"]
        if not data:
            if verbose:
                print(stamp(), f"{label}: no new data yet (Blizzard updates about once an hour).")
            continue
        lm = headers.get("Last-Modified", "")
        if last and lm and lm == last[0]:
            if verbose:
                print(stamp(), f"{label}: same snapshot as last time, skipping.")
            continue
        try:
            ts = int(email.utils.parsedate_to_datetime(lm).timestamp()) if lm else int(time.time())
        except (TypeError, ValueError):
            ts = int(time.time())
        stats = ingest(con, house, ts, data.get("auctions") or [], lm)
        for k in totals:
            totals[k] += stats[k]
        got_any = True
        if verbose:
            print(stamp(), f'{label}: {stats["auctions"]:,} auctions / {stats["items"]:,} items, '
                           f'{stats["sold_listings"]:,} likely sales')

    if not got_any:
        return False

    prune(con, int(cfg.get("history_days", 28)))
    named = fetch_item_info(api, con, cfg, int(cfg.get("names_per_run", 1500)))
    out = export_lua(con, cfg)
    if verbose:
        print(stamp(), f'Saved {totals["auctions"]:,} auctions across {len(houses)} '
                       f'house{"s" if len(houses) != 1 else ""}, {named} new item names -> {out}')
    return True


def stamp() -> str:
    return dt.datetime.now().strftime("[%Y-%m-%d %H:%M]")


def guess_wow_dirs() -> list[str]:
    roots = [r"C:\Program Files (x86)\World of Warcraft", r"C:\Program Files\World of Warcraft",
             r"D:\World of Warcraft", r"D:\Games\World of Warcraft", r"E:\World of Warcraft",
             "/Applications/World of Warcraft"]
    hits = []
    for root in roots:
        p = os.path.join(root, "_forever_", "Interface", "AddOns")
        if os.path.isdir(p):
            hits.append(os.path.join(p, "GoblinLedger_Data"))
    return hits


AUTO = False   # set by the "autosetup" command: take every default, ask nothing


def ask(prompt: str, default: str = "") -> str:
    if AUTO:
        print(f"{prompt}: {default}   (chosen for you)")
        return default
    v = input(f"{prompt}{' [' + default + ']' if default else ''}: ").strip()
    return v or default


def _id_from(entry: dict, kind: str) -> int | None:
    if not isinstance(entry, dict):
        return None
    if entry.get("id") is not None:
        return int(entry["id"])
    href = (entry.get("key") or {}).get("href", "") if isinstance(entry.get("key"), dict) else ""
    m = re.search(rf"/{kind}/(\d+)", href)
    return int(m.group(1)) if m else None


def setup_forever(cfg: dict, api: "Api") -> bool:
    """WoW Forever: no realms. Rulesets (PvP, Normal, RP, RP-PvP) each list the auction houses."""
    ns = f'dynamic-forever-{cfg["region"]}'
    index, _ = api.get("/data/wow/ruleset/index", ns)
    rulesets = (index or {}).get("rulesets") or []
    print(f"  {ns} rulesets: {'found ' + str(len(rulesets)) if rulesets else 'nothing'}")
    if not rulesets:
        return False
    rs_opts = []
    for r in rulesets:
        rid = _id_from(r, "ruleset")
        if rid is None:
            continue
        name = r.get("name")
        if not name:
            d, _ = api.get(f"/data/wow/ruleset/{rid}", ns)
            name = (d or {}).get("name", f"Ruleset {rid}")
        rs_opts.append((rid, name if isinstance(name, str) else str(name)))
    print("\nServer types:")
    pick = 0
    for i, (rid, name) in enumerate(rs_opts):
        print(f"  {i + 1}. {name}")
        low = name.lower()
        if pick == 0 and "pvp" in low and "role" not in low:
            pick = i + 1
    choice = int(ask("Pick your server type", str(pick or 1)))
    rid, rname = rs_opts[choice - 1]

    # /auctions/ returns every house on every ruleset (15 of them), which is useless for
    # picking yours. The ruleset's own detail lists only its three houses, so prefer that.
    def _houses_from(entries):
        # Depending on the endpoint this is a list of house objects, or a single
        # {"href": ...} link to the index. Only the first form is usable.
        if not isinstance(entries, list):
            return []
        out = []
        for h in entries:
            if not isinstance(h, dict):
                continue
            hid = _id_from(h, "auctions")
            if hid is None:
                continue
            nm = h.get("name")
            out.append((hid, nm if isinstance(nm, str) else str(nm or hid)))
        return out

    detail, _ = api.get(f"/data/wow/ruleset/{rid}", ns)
    h_opts = _houses_from((detail or {}).get("auctions"))
    narrowed = bool(h_opts)
    if not narrowed:
        houses, _ = api.get(f"/data/wow/ruleset/{rid}/auctions/", ns)   # trailing slash required
        h_opts = _houses_from((houses or {}).get("auctions"))
    if not h_opts:
        print("Found the server type but no auction houses. Send Claude this window.")
        return False
    if narrowed:
        print(f"\nThese are the {len(h_opts)} auction houses on {rname}:")
    else:
        print("\nCouldn't tell which houses belong to this server type, so here are all of them.")
        print("Alliance and Blackwater are the two you can actually trade in; Horde you cannot.")
    for i, (hid, name) in enumerate(h_opts):
        print(f"  {i + 1}. {name} (id {hid})")
    print("\nYou can track more than one: type the numbers separated by commas, or 'all'.")
    print("Alliance plus Blackwater is the useful pair - those are the two you can trade in.")

    # Default: your faction's house, then the neutral Blackwater one.
    # Unattended, Blizzard gives no way to tell which of the same-named houses is yours,
    # so take every Alliance and Blackwater house and let the in-game "Price from"
    # setting sort out which one matches what you see at the auction house.
    # When several houses share a name there is no way to know which is yours, so offer
    # all of the tradeable ones by default rather than silently guessing one.
    ambiguous = len({n for _, n in h_opts}) < len(h_opts)
    take = len(h_opts) if (AUTO or ambiguous) else 1
    default_idx = [i + 1 for i, (_, n) in enumerate(h_opts) if "alliance" in n.lower()][:take]
    default_idx += [i + 1 for i, (_, n) in enumerate(h_opts) if "blackwater" in n.lower()][:take]
    default_idx.sort()
    if not default_idx:
        default_idx = [1]
    answer = ask("Pick your auction houses", ",".join(str(i) for i in default_idx)).strip()

    if answer.lower() in ("all", "a", "*"):
        chosen = list(range(1, len(h_opts) + 1))
    else:
        chosen = []
        for part in answer.replace(" ", "").split(","):
            if not part:
                continue
            if not part.isdigit() or not (1 <= int(part) <= len(h_opts)):
                print(f"  Ignoring '{part}' - not one of the numbers above.")
                continue
            if int(part) not in chosen:
                chosen.append(int(part))
    if not chosen:
        print("Nothing picked, using the first one.")
        chosen = [1]

    picked = [h_opts[i - 1] for i in chosen]

    # Several houses share a name, so label them with their id when that happens.
    # Those labels are what the in-game "Price from" setting shows.
    name_counts: dict[str, int] = defaultdict(int)
    for _, nm in picked:
        name_counts[nm] += 1
    labels = {}
    for hid, nm in picked:
        short = nm.replace(" Auction House", "")
        labels[str(hid)] = f"{short} {hid}" if name_counts[nm] > 1 else short

    cfg["dynamic_namespace"] = ns
    cfg["static_namespace"] = f'static-forever-{cfg["region"]}'
    cfg["ruleset_id"] = rid
    cfg["auction_house_ids"] = [hid for hid, _ in picked]
    cfg["auction_house_id"] = picked[0][0]          # the default view in game
    cfg["house_labels"] = labels
    cfg["connected_realm_id"] = None
    # True when we had to take every same-named house because Blizzard won't say which is yours.
    cfg["house_choice_is_a_guess"] = max(name_counts.values(), default=1) > 1

    kinds: dict[str, int] = defaultdict(int)
    for _, nm in picked:
        kinds[nm.replace(" Auction House", "")] += 1
    if max(kinds.values(), default=1) > 1:
        cfg["market_label"] = (f'WoW Forever {rname} - '
                               + " + ".join(f"{n} {k}" for k, n in kinds.items()) + " houses")
    else:
        cfg["market_label"] = f'WoW Forever {rname} - {" + ".join(kinds)}'

    print(f'\nTracking {len(picked)} house{"s" if len(picked) != 1 else ""}: '
          f'{", ".join(labels[str(hid)] for hid, _ in picked)}')
    if cfg["house_choice_is_a_guess"]:
        print("Blizzard doesn't say which same-named house is yours, so all of them are")
        print("being tracked. In game, Settings -> 'Price from' lets you pick the one whose")
        print("prices match what you see at the auction house.")
    return True


def setup_realms(cfg: dict, api: "Api") -> bool:
    """Fallback for realm-based Classic-style namespaces."""
    tries = [g.format(r=cfg["region"]) for g in NAMESPACE_GUESSES]
    found = None
    for ns in tries:
        data, _ = api.get("/data/wow/connected-realm/index", ns)
        ok = bool(data and data.get("connected_realms"))
        print(f"  {ns} realms: {'found' if ok else 'nothing'}")
        if ok and not found:
            found = (ns, data)
    if not found:
        return False
    ns, index = found
    options = []
    for cr in index["connected_realms"]:
        cr_id = int(cr["href"].split("/connected-realm/")[1].split("?")[0])
        detail, _ = api.get(f"/data/wow/connected-realm/{cr_id}", ns)
        realms = (detail or {}).get("realms", [])
        names = ", ".join(r.get("name", "?") for r in realms)
        houses, _ = api.get(f"/data/wow/connected-realm/{cr_id}/auctions/index", ns)
        for h in (houses or {}).get("auctions", []):
            options.append((cr_id, int(h["id"]), f"{names} - {h.get('name', h['id'])}"))
    if not options:
        return False
    for i, (_, _, label) in enumerate(options):
        print(f"  {i + 1}. {label}")
    choice = int(ask("Pick your market number", "1"))
    cr_id, ah_id, label = options[choice - 1]
    cfg["dynamic_namespace"], cfg["static_namespace"] = ns, ns.replace("dynamic-", "static-", 1)
    cfg["connected_realm_id"], cfg["auction_house_id"], cfg["market_label"] = cr_id, ah_id, label
    cfg["auction_house_ids"] = [ah_id]
    cfg["house_labels"] = {str(ah_id): label}
    cfg["ruleset_id"] = None
    return True


def cmd_setup(cfg: dict) -> None:
    print("\n== Goblin Ledger setup ==\n")
    if AUTO and not cfg.get("client_secret"):
        raise SystemExit("No Blizzard Client Secret saved yet, so setup can't run on its own.\n"
                         "Run setup.bat once and paste it in; after that this is automatic.")
    cfg["client_id"] = ask("Blizzard API Client ID", cfg.get("client_id", ""))
    cfg["client_secret"] = ask("Blizzard API Client Secret", cfg.get("client_secret", ""))
    cfg["region"] = ask("Region (us or eu)", cfg.get("region", "us")).lower()
    api = Api(cfg)
    api._auth()
    print("Keys work.\n\nLooking for WoW Forever in Blizzard's API...")
    if setup_forever(cfg, api) or setup_realms(cfg, api):
        pass
    else:
        print("\nCouldn't find any WoW Forever auction houses. Send Claude this whole window.")
        save_config(cfg)
        return

    guesses = guess_wow_dirs()
    default_dir = cfg.get("addon_data_dir") or (guesses[0] if guesses else "")
    print("\nWhere is the GoblinLedger_Data addon folder?")
    print(r"It's inside your WoW folder: ...\World of Warcraft\_forever_\Interface\AddOns\GoblinLedger_Data")
    cfg["addon_data_dir"] = ask("Folder", default_dir)
    save_config(cfg)
    print("\nSaved config.json. Grabbing the first snapshot now...\n")
    con = db_connect()
    fetch_once(cfg, api, con)
    print("\nDone. Start the hourly sync with start_sync.bat (or: python goblin_sync.py run).")


def single_instance_lock(path: str = None):
    """Return an open locked file, or None if another sync already holds it."""
    path = path or os.path.join(os.path.dirname(os.path.abspath(DB_PATH)), "goblin_sync.lock")
    try:
        f = open(path, "w")
    except OSError:
        return True          # can't make a lock file; don't block the user over it
    try:
        if os.name == "nt":
            import msvcrt
            msvcrt.locking(f.fileno(), msvcrt.LK_NBLCK, 1)
        else:
            import fcntl
            fcntl.flock(f, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        f.close()
        return None
    return f


def cmd_probe(cfg: dict) -> None:
    """Print what Blizzard actually returns for rulesets and auction houses.

    Only the small index/detail payloads, never a full auction dump, so it is quick.
    """
    api = Api(cfg)
    api._auth()
    ns = f'dynamic-forever-{cfg.get("region", "us")}'
    print(f"namespace: {ns}\n")

    index, _ = api.get("/data/wow/ruleset/index", ns)
    print("--- /data/wow/ruleset/index ---")
    print(json.dumps(index, indent=2)[:2000])

    rulesets = (index or {}).get("rulesets") or []
    for r in rulesets:
        rid = _id_from(r, "ruleset")
        if rid is None:
            continue
        detail, _ = api.get(f"/data/wow/ruleset/{rid}", ns)
        print(f"\n--- /data/wow/ruleset/{rid} ---")
        print(json.dumps(detail, indent=2)[:2000])

    first = _id_from(rulesets[0], "ruleset") if rulesets else None
    if first is not None:
        houses, _ = api.get(f"/data/wow/ruleset/{first}/auctions/", ns)
        print(f"\n--- /data/wow/ruleset/{first}/auctions/  (first 3 entries in full) ---")
        entries = (houses or {}).get("auctions") or []
        print(f"total entries: {len(entries)}")
        print(json.dumps(entries[:3], indent=2)[:2000])
    print("\nSend all of the above to Claude.")


def cmd_run(cfg: dict) -> None:
    lock = single_instance_lock()
    if lock is None:
        print("Goblin Ledger sync is already running in another window.")
        print("Nothing to do here - close this one and use the window that's already open.")
        print("(Two copies would fight over the price database.)")
        return
    api, con = Api(cfg), db_connect()
    every = max(5, int(cfg.get("check_every_minutes", 15))) * 60
    print(stamp(), f"Goblin Ledger sync running for {cfg.get('market_label')}. Ctrl+C to stop.")
    while True:
        try:
            fetch_once(cfg, api, con)
        except KeyboardInterrupt:
            raise
        except SystemExit:
            raise
        except Exception as e:  # keep running through network hiccups
            print(stamp(), f"Error: {e!r} - will retry.")
        time.sleep(every)


def cmd_status(cfg: dict) -> None:
    con = db_connect()
    n, first, last = con.execute("SELECT COUNT(*), MIN(ts), MAX(ts) FROM snapshots").fetchone()
    items = con.execute("SELECT COUNT(DISTINCT item_id) FROM market").fetchone()[0]
    named = con.execute("SELECT COUNT(*) FROM items WHERE name IS NOT NULL").fetchone()[0]
    print(f"Market: {cfg.get('market_label') or '(not set)'}")
    print(f"Snapshots: {n}  Items tracked: {items:,}  Names known: {named:,}")
    if n:
        f = dt.datetime.fromtimestamp(first).strftime("%b %d %H:%M")
        l = dt.datetime.fromtimestamp(last).strftime("%b %d %H:%M")
        print(f"History: {f} -> {l}  (heatmap needs {MIN_SNAPSHOTS_FOR_HEAT}+ hours per item; "
              f"gets reliable after 1-2 weeks)")


def main() -> None:
    p = argparse.ArgumentParser(description="Goblin Ledger price sync for WoW Forever")
    p.add_argument("command", choices=["setup", "autosetup", "once", "run", "export", "status", "probe"])
    args = p.parse_args()
    cfg = load_config()
    if args.command in ("setup", "autosetup"):
        if args.command == "autosetup":
            globals()["AUTO"] = True
        cmd_setup(cfg)
    elif args.command == "once":
        fetch_once(cfg, Api(cfg), db_connect())
    elif args.command == "run":
        cmd_run(cfg)
    elif args.command == "export":
        print("Wrote", export_lua(db_connect(), cfg))
    elif args.command == "status":
        cmd_status(cfg)
    elif args.command == "probe":
        cmd_probe(cfg)


if __name__ == "__main__":
    main()
