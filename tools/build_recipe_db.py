#!/usr/bin/env python3
"""
Builds GoblinLedger/DB/RecipeDB.lua for WoW Forever.

Recipes, materials, outputs, skill-up colours, trainer fees, recipe items, vendor prices and
drop sources come from WoW Forever's own client tables (build in the header below), as
published by the open-source SkillUp Forever addon (github.com/cjber/skillup-forever, GPL-3.0),
whose data is generated from wago.tools DB2 exports of the Forever client plus CMaNGOS classic-db.
Their files are read as plain data (tools/luadata.py) - never executed.

NPC names, factions and world coordinates, recipe vendors and flight masters come from the
vmangos world database (github.com/brotalnia/database, GPL).

Merchant's Favor vendors (new in Forever, not in any database) are listed by hand from
conquestcapped.com's Forever new-recipes guide.

    python build_recipe_db.py <skillup-forever Data dir> <vmangos world_full.sql>
"""
import os
import re
import sys
from collections import defaultdict

import luadata
import sqldump

SKILL_NAMES = {171: "Alchemy", 164: "Blacksmithing", 333: "Enchanting", 202: "Engineering",
               165: "Leatherworking", 197: "Tailoring", 185: "Cooking", 129: "First Aid", 186: "Mining",
               40: "Poisons"}
RANK_NAMES = {75: "Apprentice", 150: "Journeyman", 225: "Expert", 300: "Artisan"}
LAST_BUILD, LAST_PATCH = 5875, 10

# Forever's Merchant's Favor recipe vendors (Alliance camp: Azeroth Commerce Authority, Three Corners,
# Redridge Mountains; Horde camp: Durotar Supply and Logistics, west of the Crossroads, The Barrens).
FAVOR_VENDORS = {
    "Leatherworking": ("Daniel Stitchsong", "Pawani"),
    "Tailoring": ("Mivin Shadowweave", "Jim'bek"),
    "Blacksmithing": ("Stondry Darkhammer", "Gor'mak"),
    "Enchanting": ("Alynsia", "Beneris"),
    "Alchemy": ("Nina Surefire", "Apothecary Durelle"),
    "Engineering": ("Fritz Fizzle", "Fizzlefuse"),
    "Cooking": ("Kalsey Sanden", "Aza'bek"),
}
FAVOR_PLACES = ("Three Corners, Redridge Mountains", "west of the Crossroads, The Barrens")


def lua_str(s):
    return '"' + str(s).replace("\\", "\\\\").replace('"', '\\"').replace("\n", " ") + '"'


def latest(rows, key, ver, cap):
    best = {}
    for r in rows:
        if r.get(ver) is not None and r[ver] > cap:
            continue
        k = r[key]
        if k not in best or (r.get(ver) or 0) >= (best[k].get(ver) or 0):
            best[k] = r
    return best


def forever_header(path):
    with open(path, encoding="utf-8") as f:
        for line in f:
            m = re.search(r"Source: (wago\.tools DB2, \S+ [\d.]+, [\d-]+)", line)
            if m:
                return m.group(1)
    return "unknown build"


def main(fdir, sql, out_path):
    fe = {}
    for name in ("Recipes", "Thresholds", "Trainer", "Vendor", "Sources"):
        fe.update(luadata.read_ns(os.path.join(fdir, name + ".lua")))
    build = forever_header(os.path.join(fdir, "Thresholds.lua"))

    t = sqldump.read_tables(sql, ["skill_line_ability", "item_template", "npc_vendor", "npc_vendor_template",
                                  "creature_template", "creature", "faction_template", "taxi_nodes"])
    items = latest(t["item_template"], "entry", "patch", LAST_PATCH)
    ctpl = latest(t["creature_template"], "entry", "patch", LAST_PATCH)
    factions = {r["id"]: r for r in t["faction_template"]}
    auto = {r["spell_id"] for r in t["skill_line_ability"] if r["learn_on_get_skill"]}

    def side(fid):
        f = factions.get(fid)
        if not f:
            return "N"
        mine = (f["our_mask"] or 0) | (f["friendly_mask"] or 0)
        hostile = f["hostile_mask"] or 0
        a = bool(mine & 2) or not (hostile & 2)
        h = bool(mine & 4) or not (hostile & 4)
        return "N" if (a and h) else ("A" if a else ("H" if h else "X"))

    names = {sid: nm for sl in fe["RecipeNames"].values() for nm, sid in sl.items()}

    # ---- recipes (Forever) ------------------------------------------------------
    recipes, used_npcs = {}, set()
    for sid, th in fe["Thresholds"].items():
        rd = fe["RecipeData"].get(sid)
        if not rd or sid not in names:
            continue
        prof = SKILL_NAMES.get(rd["skillLine"])
        if not prof:
            continue
        orange, y, _, gr = th
        reag = [(r["itemID"], r["quantity"]) for r in rd.get("reagents", [])]
        out = rd.get("output") or None
        out_id = out["itemID"] if out else 0
        qty = out["quantity"] if out else 1
        fee = fe["TrainerFees"].get(sid)
        scroll = fe["RecipeScrolls"].get(sid)
        req = orange
        if fee and fee[1]:
            req = max(req, fee[1])
        if scroll and scroll[1]:
            req = max(req, scroll[1])
        req = min(req, y) if y else req
        trainers = []
        setid = fe["RecipeTrainerSets"].get(sid)
        if setid:
            trainers = list(fe["TrainerSets"].get(setid, []))
            used_npcs.update(trainers)
        recipes[sid] = dict(prof=prof, name=names[sid], req=req, y=y, gr=gr, out=out_id, made=qty,
                            reag=reag, fee=fee[0] if fee else None, trainers=trainers,
                            items=[scroll[0]] if scroll else [], auto=sid in auto, new=sid > 100000)

    # ---- recipe items and where they come from -----------------------------------
    recipe_items = {}  # item -> (required skill, gold price or 0)
    for sid, r in recipes.items():
        for it in r["items"]:
            price = fe["VendorPrices"].get(it) or (items.get(it, {}).get("buy_price") or 0)
            recipe_items[it] = (fe["RecipeScrolls"][sid][1], int(price))

    vtmpl = defaultdict(list)
    for r in t["npc_vendor_template"]:
        vtmpl[r["entry"]].append(r)
    vendor_rows = defaultdict(list)
    for r in t["npc_vendor"]:
        vendor_rows[r["entry"]].append(r)
    for entry, ct in ctpl.items():
        if ct.get("vendor_id"):
            vendor_rows[entry].extend(vtmpl.get(ct["vendor_id"], []))
    vendors_of = defaultdict(set)
    for npc, rows in vendor_rows.items():
        for r in rows:
            if r["item"] in recipe_items:
                limited = (r["maxcount"] or 0) > 0 or npc in fe["LimitedStock"].get(r["item"], {})
                vendors_of[r["item"]].add(-npc if limited else npc)
                used_npcs.add(npc)

    drops = {}
    for it, lst in fe["ScrollDrops"].items():
        if it in recipe_items:
            drops[it] = [(n, c) for n, c in lst]
            used_npcs.update(n for n, _ in lst)
    world_drops = {it for it in fe["WorldDrops"] if it in recipe_items}
    favor = set()
    for sid, r in recipes.items():
        for it in r["items"]:
            if not vendors_of.get(it) and it not in drops and it not in world_drops and r["new"] \
                    and r["prof"] in FAVOR_VENDORS:
                favor.add(it)

    # ---- npcs ------------------------------------------------------------------------
    spawns = {}
    for c in t["creature"]:
        if c["id"] in used_npcs and c["map"] in (0, 1) and c["id"] not in spawns:
            if (c.get("patch_min") or 0) <= LAST_PATCH <= (c.get("patch_max") or 10):
                spawns[c["id"]] = (c["map"], round(c["position_x"], 1), round(c["position_y"], 1))
    npcs = {}
    for n in used_npcs:
        ct = ctpl.get(n)
        if ct:
            pos = spawns.get(n, (-1, 0, 0))
            npcs[n] = (ct["name"], ct["subname"] or "", side(ct["faction"]), *pos)

    # ---- profession rank training -----------------------------------------------------
    ranks = {}
    for sl, lst in fe["TrainerRanks"].items():
        prof = SKILL_NAMES.get(sl)
        if not prof:
            continue
        teachers = defaultdict(list)
        for npc, caps in fe["ProfessionTrainers"].get(sl, []):
            for cap in caps:
                teachers[cap].append(npc)
                used_npcs.add(npc)
        ranks[prof] = [(cap, fee, req, lvl, teachers.get(cap, [])) for cap, fee, req, lvl in lst]
    for n in used_npcs - set(npcs):
        ct = ctpl.get(n)
        if ct:
            spawns_n = next(((c["map"], round(c["position_x"], 1), round(c["position_y"], 1))
                             for c in t["creature"] if c["id"] == n and c["map"] in (0, 1)), (-1, 0, 0))
            npcs[n] = (ct["name"], ct["subname"] or "", side(ct["faction"]), *spawns_n)

    taxis = []
    for n in latest(t["taxi_nodes"], "id", "build", LAST_BUILD).values():
        if n["map_id"] in (0, 1):
            a, h = n["mount_creature_id2"], n["mount_creature_id1"]
            s = "N" if (a and h) else ("A" if a else ("H" if h else None))
            if s:
                taxis.append((n["map_id"], round(n["x"], 1), round(n["y"], 1), n["name"], s))

    reagent_ids = {i for r in recipes.values() for i, _ in r["reag"]}
    want_names = reagent_ids | set(recipe_items) | {r["out"] for r in recipes.values() if r["out"]}
    item_names = {i: items[i]["name"] for i in want_names if i in items}
    vendor_price = {i: p for i, p in fe["VendorPrices"].items() if i in reagent_ids}

    # ---- write -------------------------------------------------------------------------
    L = [f"-- Goblin Ledger recipe database for WoW Forever. Generated by tools/build_recipe_db.py.",
         f"-- Recipes, colours, fees, recipe items: Forever client data ({build}) via SkillUp Forever (GPL-3.0).",
         "-- NPCs, coordinates, vendors, flight masters: vmangos world database (GPL). See NOTICE.md.",
         "GoblinLedger_RecipeDB = {",
         f"  build = {lua_str(build)},",
         "  -- spellID = {prof, name, orange, yellow, grey, outputItem, made, 'id:n,...', trainFee, {trainers}, {recipeItems}, autoLearned, newInForever}",
         "  recipes = {"]
    for sid, r in sorted(recipes.items()):
        L.append("    [%d]={%s,%s,%d,%d,%d,%d,%s,%s,%s,{%s},{%s},%s,%s}," % (
            sid, lua_str(r["prof"]), lua_str(r["name"]), r["req"], r["y"], r["gr"], r["out"],
            ("%g" % r["made"]), lua_str(",".join(f"{i}:{n}" for i, n in r["reag"])),
            r["fee"] if r["fee"] is not None else "nil", ",".join(map(str, r["trainers"])),
            ",".join(map(str, r["items"])), "true" if r["auto"] else "false", "true" if r["new"] else "false"))
    L.append("  },")
    L.append("  recipeItems = {  -- item = {requiredSkill, vendorPrice}")
    L += [f"    [{i}]={{{req},{p}}}," for i, (req, p) in sorted(recipe_items.items())]
    L.append("  },")
    L.append("  vendorsOf = {  -- recipe item = {npcs}; negative = limited stock")
    L += ["    [%d]={%s}," % (i, ",".join(map(str, sorted(ns)))) for i, ns in sorted(vendors_of.items()) if ns]
    L.append("  },")
    L.append("  drops = {  -- recipe item = {{npc, chance%}}")
    L += ["    [%d]={%s}," % (i, ",".join("{%d,%g}" % x for x in lst)) for i, lst in sorted(drops.items())]
    L.append("  },")
    L.append("  worldDrops = {" + ",".join(f"[{i}]=true" for i in sorted(world_drops)) + "},")
    L.append("  favor = {" + ",".join(f"[{i}]=true" for i in sorted(favor)) + "},")
    L.append("  favorVendors = {")
    for prof, (a, h) in FAVOR_VENDORS.items():
        L.append(f"    [{lua_str(prof)}]={{A={lua_str(a)},H={lua_str(h)}}},")
    L.append("  },")
    L.append(f"  favorPlaces = {{A={lua_str(FAVOR_PLACES[0])},H={lua_str(FAVOR_PLACES[1])}}},")
    L.append("  ranks = {  -- prof = {{cap, fee, requiredSkill, level, {trainers}}}")
    for prof, lst in sorted(ranks.items()):
        L.append("    [%s]={%s}," % (lua_str(prof), ",".join(
            "{%d,%d,%d,%d,{%s}}" % (c, f, r, lv, ",".join(map(str, ts))) for c, f, r, lv, ts in lst)))
    L.append("  },")
    L.append("  vendorPrice = {")
    L += [f"    [{i}]={p:g}," for i, p in sorted(vendor_price.items())]
    L.append("  },")
    L.append("  npcs = {  -- npc = {name, title, side, continent (0 EK, 1 Kalimdor, -1 unknown), worldX, worldY}")
    L += ["    [%d]={%s,%s,%s,%d,%s,%s}," % (n, lua_str(v[0]), lua_str(v[1]), lua_str(v[2]), v[3], v[4], v[5])
          for n, v in sorted(npcs.items())]
    L.append("  },")
    L.append("  taxi = {")
    L += ["    {%d,%s,%s,%s,%s}," % (v[0], v[1], v[2], lua_str(v[3]), lua_str(v[4])) for v in taxis]
    L.append("  },")
    L.append("  names = {")
    L += [f"    [{i}]={lua_str(n)}," for i, n in sorted(item_names.items())]
    L.append("  },")
    L.append("}")
    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    with open(out_path, "w", encoding="utf-8") as f:
        f.write("\n".join(L) + "\n")
    new = sum(1 for r in recipes.values() if r["new"])
    print(f"{build}: recipes {len(recipes)} ({new} new in Forever), recipe items {len(recipe_items)}, "
          f"vendor-sold {len(vendors_of)}, drops {len(drops)}, world drops {len(world_drops)}, "
          f"favor {len(favor)}, npcs {len(npcs)}, ranks {len(ranks)} -> {os.path.getsize(out_path) // 1024} KB")


if __name__ == "__main__":
    here = os.path.dirname(os.path.abspath(__file__))
    main(sys.argv[1], sys.argv[2], os.path.join(here, "..", "GoblinLedger", "DB", "RecipeDB.lua"))
