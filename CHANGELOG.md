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

## 0.3.0 - 2026-12-07
Forever's own recipe data - no more vanilla-only database.
- RecipeDB rebuilt from WoW Forever client data (build 1.60.1.71309, Dec 6 2026): 2,368 recipes,
  1,152 of them new in Forever, with Forever's skill-up colours. Forever moved many classic recipes
  too (Woolen Bag is yellow 75 / grey 110 in Forever vs 105 / 140 in Classic), so these numbers now
  replace the vanilla ones everywhere.
- 1,743 recipe items with Forever vendor prices; drop sources with NPC and drop chance; world drops.
- Forever-only recipes with no known source point at that profession's Merchant's Favor vendor
  (Alliance: Three Corners, Redridge) with an honest "or reputation vendor/drop" note.
  New setting: "Plan with Merchant's Favor recipes".
- Rank training in plans: goals past your cap add "Train Expert Tailoring (45s) at 125" with the
  nearest trainer, fee counted in cost and gold forecast, and a warning if your level is too low.
- Names for Forever-only items are fetched from the game client and remembered.
- tools/build_recipe_db.py now merges the Forever data (read as plain data by tools/luadata.py,
  never executed) with vmangos NPC coordinates.

## 0.3.1 - 2026-12-07
Sync app fix: setup crashed with "HTTP Error 403" on WoW Forever.
- WoW Forever has no realms in Blizzard's API; it uses rulesets (PvP, Normal, Roleplay, Roleplay PvP).
  Setup now reads /data/wow/ruleset/index in dynamic-forever-{region}, lets you pick server type
  (defaults to PvP) and auction house (defaults to Alliance).
- Hourly sync reads /data/wow/ruleset/{id}/auctions/{house} plus that house's /commodities list
  (stackable mats live there on Forever).
- Item names come from static-forever-{region}.
- A 403 from Blizzard is now treated as "not here, try the next option" instead of crashing.
- Old realm-based lookup kept as a fallback.

## 0.3.2 - 2026-12-07
Installer rewrite. Files had ended up scattered across the WoW folder, Documents and Downloads,
and a failing installer window closed before the error could be read.
- New installer/install.ps1 + INSTALL.bat.
- Installs the sync app to one fixed path, C:\GoblinLedger, instead of Documents
  (Documents can be redirected into OneDrive, which is where the previous run went missing).
- Removes stray copies first: companion/ and nested GoblinLedger/ folders under AddOns,
  and old app folders in Documents, OneDrive\Documents and Downloads. Existing
  config.json and goblin.sqlite are copied to the new location before anything is deleted.
- Finds Python in the newer %LOCALAPPDATA%\Python\pythoncore-3.x-64 layout, which the
  previous installer missed.
- Whole run is wrapped: a transcript is written to the Desktop as GoblinLedger-install-log.txt
  and the window always waits for Enter, so an error can never scroll past and vanish.
- start_sync.bat and setup.bat are generated with the full path to python.exe, so PATH is irrelevant.
- Adds a "Goblin Ledger Sync" shortcut to the Desktop as well as to Startup.
- Client secret is no longer shipped inside the package; setup asks for it on the user's machine.

## 0.3.3 - 2026-12-07
Fixes "Unexpected UTF-8 BOM" crash on every run of the sync app.
- The 0.3.2 installer wrote config.json with Set-Content -Encoding UTF8, which in Windows
  PowerShell 5.1 prepends a byte-order mark. Python's json module rejects it outright.
  The installer now writes the file with UTF8Encoding($false) - no BOM.
- load_config() reads with encoding="utf-8-sig" as well, so a BOM from any source is tolerated
  rather than fatal.

## 0.3.4 - 2026-12-07
Setup listed all 15 auction houses, including 12 belonging to other server types.
- /data/wow/ruleset/{id}/auctions/ returns every house on every ruleset. Setup now reads
  /data/wow/ruleset/{id} first and uses that ruleset's own three houses (Alliance, Horde,
  Blackwater), falling back to the full list only if the detail endpoint doesn't carry them.
- When it has to fall back, it says so and notes that Alliance and Blackwater are the only
  two a given character can trade in.
Known limitation: the sync still tracks one house at a time. Multi-house tracking
(Alliance + Blackwater together) needs a per-house column through the database, the Lua
export and the addon UI; that is the next version.
