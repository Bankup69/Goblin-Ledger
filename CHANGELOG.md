# Goblin Ledger - Change Log

## 0.1.0 - 2026-12-06
First build.
- Sync app (companion/goblin_sync.py): pulls the US PvP Alliance auction house from Blizzard's API hourly,
  keeps 28 days of history, works out market value, 14-day normal price, estimated sales per day,
  daily swing and a 7x24 time-of-day heatmap. Writes GoblinLedger_Data/Data.lua.
- Addon (GoblinLedger): WoW-style window with Profit, Level Up, Market and Settings tabs, a minimap button and tooltip lines.
- Remembers bags, bank and mail for every character; shows where you already have materials.
- Profit tab with "use current character's professions" checkbox.
- Level Up tab: cheapest skill-up path, bulk shopping list minus what's on alts/bank/mail,
  "search next on AH" button, and buy-on-AH vs go-get-it verdicts for recipes.
- Learns recipe colour thresholds as you level; reads trainers and recipe vendors you visit.

## 0.2.0 - 2026-12-06
Built-in recipe database - nothing to "learn" first.
- New GoblinLedger/DB/RecipeDB.lua: all 1,265 vanilla crafting recipes with materials, exact
  orange/yellow/green/grey skill levels, trainer costs, 812 recipe items, 402 trainers/vendors with
  world coordinates, 73 flight masters. Built by tools/build_recipe_db.py from the open-source
  vmangos world database (github.com/brotalnia/database).
- Known recipes detected on login for every character (no need to open profession windows).
- Recipe sources: already owned on any character (bags/bank/mail) -> trainer -> AH -> nearest
  friendly vendor, each with travel time from where you stand (ride vs fly, other continent),
  zone + map coordinates, and a "Waypoint next recipe" button (TomTom arrow or map pin).
- Gold forecast: "your gold gets you to 122-125; all characters: 131-135" (range = crafting luck).
- Goal watcher per profession: stops repeat-crafting and raid-warns at the goal and at every
  point the plan switches recipes. "Craft this step" crafts exactly what the step still needs.
- Live line shows the current recipe's colour and skill-up odds at your exact skill.
- Make-it-yourself: bolts/bars/intermediates you can craft cheaper are expanded into raw mats,
  and raw mats on alts are subtracted.
- Recipe item tooltips show which of your characters already know it.
- Fix: crafts that resell can no longer make low-odds grinds look free.
