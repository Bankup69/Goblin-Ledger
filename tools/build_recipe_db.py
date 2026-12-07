#!/usr/bin/env python3
"""
Builds GoblinLedger/DB/RecipeDB.lua from the open-source vmangos world database
(vanilla 1.12 data: recipes, materials, exact skill-up colours, trainers, vendors,
NPC coordinates, flight masters).

    python build_recipe_db.py path/to/world_full_14_june_2021.sql

Source: https://github.com/brotalnia/database (vmangos project). Factual game data.
"""
import sys
import os
from collections import defaultdict
import sqldump

SKILLS = {171: "Alchemy", 164: "Blacksmithing", 333: "Enchanting", 202: "Engineering",
          165: "Leatherworking", 197: "Tailoring", 185: "Cooking", 129: "First Aid", 186: "Mining"}
LAST_BUILD = 5875   # 1.12.1
LAST_PATCH = 10     # vmangos patch index for 1.12
EFFECT_CREATE_ITEM, EFFECT_ENCHANT, EFFECT_LEARN = 24, 53, 36
ALLIANCE, HORDE = 2, 4


def latest(rows, key, ver="build", cap=LAST_BUILD):
    best = {}
    for r in rows:
        if r.get(ver) is not None and r[ver] > cap:
            continue
        k = r[key] if isinstance(key, str) else tuple(r[x] for x in key)
        if k not in best or (r.get(ver) or 0) >= (best[k].get(ver) or 0):
            best[k] = r
    return best


def lua_str(s):
    return '"' + str(s).replace("\\", "\\\\").replace('"', '\\"').replace("\n", " ") + '"'


def main(path, out_path):
    t = sqldump.read_tables(path, [
        "skill_line_ability", "spell_template", "item_template", "npc_trainer", "npc_trainer_template",
        "npc_vendor", "npc_vendor_template", "creature_template", "creature", "faction_template", "taxi_nodes"])
    sla = latest(t["skill_line_ability"], "id")
    spells = latest(t["spell_template"], "entry")
    items = latest(t["item_template"], "entry", "patch", LAST_PATCH)
    ctpl = latest(t["creature_template"], "entry", "patch", LAST_PATCH)
    factions = latest(t["faction_template"], "id")

    def side(faction_id):
        f = factions.get(faction_id)
        if not f:
            return "N"
        mine = (f["our_mask"] or 0) | (f["friendly_mask"] or 0)
        hostile = f["hostile_mask"] or 0
        a = bool(mine & ALLIANCE) or not (hostile & ALLIANCE)
        h = bool(mine & HORDE) or not (hostile & HORDE)
        if a and h:
            return "N"
        return "A" if a else ("H" if h else "X")

    def taught(spell_id):
        """A trainer/recipe spell may be a 'teach' spell; follow it to the craft."""
        sp = spells.get(spell_id)
        if sp and sp["effect1"] == EFFECT_LEARN and sp["effectTriggerSpell1"]:
            return sp["effectTriggerSpell1"]
        return spell_id

    # --- recipes -------------------------------------------------------------
    recipes = {}
    for r in sla.values():
        skill = SKILLS.get(r["skill_id"])
        sp = spells.get(r["spell_id"])
        if not skill or not sp:
            continue
        effect = sp["effect1"]
        if effect not in (EFFECT_CREATE_ITEM, EFFECT_ENCHANT):
            continue
        reagents = []
        for i in range(1, 9):
            rid, cnt = sp[f"reagent{i}"], sp[f"reagentCount{i}"]
            if rid and cnt:
                reagents.append((rid, cnt))
        if not reagents:
            continue
        out = sp["effectItemType1"] if effect == EFFECT_CREATE_ITEM else 0
        bp, die = sp["effectBasePoints1"] or 0, sp["effectDieSides1"] or 1
        made_min, made_max = bp + 1, bp + max(die, 1)
        y, gr = r["min_value"] or 0, r["max_value"] or 0
        recipes[sp["entry"]] = {
            "prof": skill, "name": sp["name"], "req": r["req_skill_value"] or 1,
            "y": y, "gr": gr, "out": out, "mn": made_min, "mx": made_max,
            "reag": reagents, "trainers": set(), "cost": None, "items": set(),
            "auto": bool(r["learn_on_get_skill"]),
        }

    # --- trainers ------------------------------------------------------------
    tmpl_spells = defaultdict(list)
    for r in t["npc_trainer_template"]:
        if r["build_min"] <= LAST_BUILD <= r["build_max"]:
            tmpl_spells[r["entry"]].append(r)
    trainer_rows = defaultdict(list)
    for r in t["npc_trainer"]:
        if r["build_min"] <= LAST_BUILD <= r["build_max"]:
            trainer_rows[r["entry"]].append(r)
    for entry, ct in ctpl.items():
        if ct.get("trainer_id"):
            trainer_rows[entry].extend(tmpl_spells.get(ct["trainer_id"], []))
    used_npcs = set()
    for npc, rows in trainer_rows.items():
        for r in rows:
            sid = taught(r["spell"])
            rec = recipes.get(sid)
            if not rec:
                continue
            rec["trainers"].add(npc)
            used_npcs.add(npc)
            if r["reqskillvalue"]:
                rec["req"] = max(rec["req"], r["reqskillvalue"])
            if rec["cost"] is None or r["spellcost"] < rec["cost"]:
                rec["cost"] = r["spellcost"]

    # --- recipe items ----------------------------------------------------------
    recipe_items = {}
    for it in items.values():
        if it["class"] != 9:
            continue
        for i in range(1, 6):
            sid = it.get(f"spellid_{i}")
            if not sid or sid == 483:  # 483 = generic "Learning"
                continue
            sid = taught(sid)
            if sid in recipes:
                recipes[sid]["items"].add(it["entry"])
                recipe_items[it["entry"]] = it["required_skill_rank"] or 0
                recipes[sid]["req"] = max(recipes[sid]["req"], it["required_skill_rank"] or 0)
                break

    # --- vendors ---------------------------------------------------------------
    vtmpl = defaultdict(list)
    for r in t["npc_vendor_template"]:
        vtmpl[r["entry"]].append(r)
    vendor_rows = defaultdict(list)
    for r in t["npc_vendor"]:
        vendor_rows[r["entry"]].append(r)
    for entry, ct in ctpl.items():
        if ct.get("vendor_id"):
            vendor_rows[entry].extend(vtmpl.get(ct["vendor_id"], []))

    reagent_ids = {rid for rec in recipes.values() for rid, _ in rec["reag"]}
    vendors_of = defaultdict(set)   # recipe item -> npcs (negative = limited stock)
    vendor_price = {}               # reagent sold by vendors -> price per unit
    for npc, rows in vendor_rows.items():
        for r in rows:
            item = r["item"]
            if item in recipe_items:
                vendors_of[item].add(-npc if (r["maxcount"] or 0) > 0 else npc)
                used_npcs.add(npc)
            elif item in reagent_ids and item in items:
                it = items[item]
                unit = (it["buy_price"] or 0) / max(it["buy_count"] or 1, 1)
                if unit > 0 and (r["maxcount"] or 0) == 0:
                    vendor_price[item] = min(vendor_price.get(item, unit), unit)

    # --- npc positions (first open-world spawn) -----------------------------
    spawns = {}
    for c in t["creature"]:
        if c["id"] in used_npcs and c["map"] in (0, 1) and c["id"] not in spawns:
            if (c.get("patch_min") or 0) <= LAST_PATCH <= (c.get("patch_max") or 10):
                spawns[c["id"]] = (c["map"], round(c["position_x"], 1), round(c["position_y"], 1))
    npcs = {}
    for npc in used_npcs:
        ct = ctpl.get(npc)
        if ct and npc in spawns:
            npcs[npc] = (ct["name"], ct["subname"] or "", side(ct["faction"]), *spawns[npc])
    for rec in recipes.values():
        rec["trainers"] = {n for n in rec["trainers"] if n in npcs}
    for item in list(vendors_of):
        vendors_of[item] = {n for n in vendors_of[item] if abs(n) in npcs}

    # --- flight masters -------------------------------------------------------
    taxis = []
    for n in latest(t["taxi_nodes"], "id").values():
        if n["map_id"] not in (0, 1):
            continue
        a, h = n["mount_creature_id2"], n["mount_creature_id1"]
        s = "N" if (a and h) else ("A" if a else ("H" if h else None))
        if s:
            taxis.append((n["map_id"], round(n["x"], 1), round(n["y"], 1), n["name"], s))

    # --- names --------------------------------------------------------------------
    name_ids = set(recipe_items) | reagent_ids | {r["out"] for r in recipes.values() if r["out"]}
    names = {i: items[i]["name"] for i in name_ids if i in items}

    # --- write ----------------------------------------------------------------------
    L = ["-- Goblin Ledger built-in recipe database. Generated by tools/build_recipe_db.py.",
         "-- Vanilla 1.12 data from the open-source vmangos world database. Forever-only recipes",
         "-- are added at runtime when you open a profession window or visit a trainer.",
         "GoblinLedger_RecipeDB = {",
         "  -- spellID = {prof, name, orange, yellow, grey, outputItem, madeMin, madeMax, 'id:n,id:n', trainCost, {trainers}, {recipeItems}, autoLearned}",
         "  recipes = {"]
    for sid, r in sorted(recipes.items()):
        reag = ",".join(f"{i}:{n}" for i, n in r["reag"])
        L.append("    [%d]={%s,%s,%d,%d,%d,%d,%d,%d,%s,%s,{%s},{%s},%s}," % (
            sid, lua_str(r["prof"]), lua_str(r["name"]), r["req"], r["y"], r["gr"], r["out"], r["mn"], r["mx"],
            lua_str(reag), r["cost"] if r["cost"] is not None else "nil",
            ",".join(map(str, sorted(r["trainers"]))), ",".join(map(str, sorted(r["items"]))),
            "true" if r["auto"] else "false"))
    L.append("  },")
    L.append("  -- recipe item = {requiredSkill, vendorPrice}")
    L.append("  recipeItems = {")
    for i, req in sorted(recipe_items.items()):
        L.append(f"    [{i}]={{{req},{items[i]['buy_price'] or 0}}},")
    L.append("  },")
    L.append("  -- recipe item = {vendor npcs}; negative = limited stock")
    L.append("  vendorsOf = {")
    for i, ns in sorted(vendors_of.items()):
        if ns:
            L.append("    [%d]={%s}," % (i, ",".join(map(str, sorted(ns)))))
    L.append("  },")
    L.append("  -- reagent = vendor price per unit (copper)")
    L.append("  vendorPrice = {")
    for i, p in sorted(vendor_price.items()):
        L.append(f"    [{i}]={p:g},")
    L.append("  },")
    L.append("  -- npc = {name, title, side A/H/N, continent 0=EK 1=Kalimdor, worldX, worldY}")
    L.append("  npcs = {")
    for n, v in sorted(npcs.items()):
        L.append("    [%d]={%s,%s,%s,%d,%s,%s}," % (n, lua_str(v[0]), lua_str(v[1]), lua_str(v[2]), v[3], v[4], v[5]))
    L.append("  },")
    L.append("  -- flight masters: {continent, worldX, worldY, name, side}")
    L.append("  taxi = {")
    for v in taxis:
        L.append("    {%d,%s,%s,%s,%s}," % (v[0], v[1], v[2], lua_str(v[3]), lua_str(v[4])))
    L.append("  },")
    L.append("  names = {")
    for i, n in sorted(names.items()):
        L.append(f"    [{i}]={lua_str(n)},")
    L.append("  },")
    L.append("}")
    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    with open(out_path, "w", encoding="utf-8") as f:
        f.write("\n".join(L) + "\n")
    print(f"recipes {len(recipes)}, recipe items {len(recipe_items)}, vendors-of {len(vendors_of)}, "
          f"npcs {len(npcs)}, taxi {len(taxis)}, names {len(names)} -> {out_path} "
          f"({os.path.getsize(out_path) // 1024} KB)")
    return recipes


if __name__ == "__main__":
    here = os.path.dirname(os.path.abspath(__file__))
    main(sys.argv[1], os.path.join(here, "..", "GoblinLedger", "DB", "RecipeDB.lua"))
