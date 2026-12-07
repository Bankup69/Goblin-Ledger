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

## 0.4.0 - 2026-12-07
Track several auction houses at once, not one.
- Setup now accepts a list ("1,3" or "all") instead of a single house, and defaults to
  your faction's house plus Blackwater - the two a character can actually trade in.
- Database is keyed by house throughout: snapshots, market, live and sold all carry a
  house column, so each house keeps its own price history, sales estimate and heatmap.
  A pre-0.4.0 database is rebuilt on first run; item names and vendor prices survive,
  price history does not (it cannot be attributed to a house after the fact).
- The hourly sync walks every tracked house, each with its own Last-Modified check, so an
  unchanged house costs one cheap request.
- Data.lua gains meta.houses and itemsByHouse[houseID]. `items` still holds the primary
  house, so nothing reading the old shape breaks.
- Addon: new "Price from" setting - "Cheapest of mine" (compares every tracked house and
  uses the lowest) or a single named house. Prices:GetIn(id, house) exposes one house
  directly; Prices:Houses() and Prices:HouseName() describe what's tracked.
- Settings changes now clear the price cache, so switching house takes effect immediately.
Tested: setup picks both houses; per-house rows land in the database; the generated
Data.lua was loaded into a real Lua runtime and the addon's own Prices:Get returned the
cheaper house per item under "Cheapest of mine" and the correct single house when pinned.

## 0.4.1 - 2026-12-07
Setup crashed with AttributeError: 'str' object has no attribute 'get'.
- /data/wow/ruleset/{id} returns "auctions" as a single {"href": ...} link to the index,
  not a list of houses. Iterating it yielded the string "href". 0.3.4 assumed a list.
  _houses_from now accepts only a genuine list of objects and falls back to the full
  index otherwise; _id_from ignores anything that isn't a dict.
- Consequence: Blizzard gives no documented way to tell which of the 15 houses belong to
  which ruleset, so setup lists all of them. With 0.4.0 multi-select that is workable
  but still requires knowing your own house id.
- New "probe" command (probe.bat) dumps the ruleset index, each ruleset's detail and the
  first few auction-house entries verbatim. Small payloads only, no auction dumps.

## 0.4.2 - 2026-12-07
Install with nothing to type, and stop pretending the house choice is known.
- New "autosetup" command: every question answers itself with its default. The installer
  uses it whenever a Client Secret is already saved, so INSTALL.bat is one double-click
  and no typing. It falls back to the interactive setup when no secret is stored yet.
- Unattended, setup now tracks every Alliance and Blackwater house rather than guessing
  one, because Blizzard exposes nothing that says which same-named house is yours.
- Houses that share a name are labelled with their id ("Alliance 110", "Alliance 111"),
  which is what the in-game "Price from" list shows. The market label summarises by count
  instead of repeating "Alliance + Alliance + ...".
- config gains house_choice_is_a_guess, surfaced to the addon as meta.houseGuess.
- Addon: "Price from" default is now "Automatic". With a guessed house list that means
  the primary house only - comparing across houses you cannot trade in would quietly
  produce buy prices you can't act on. With a known list it still means cheapest of yours.
- Installer cleanup also removes unpacked GoblinLedger* folders left in Downloads and on
  the Desktop, except the one it is running from.
Tested: unattended run completes with input() rigged to throw, so a single prompt would
fail the test; labels and the summarised market string verified; the generated Data.lua
loaded into a real Lua runtime, where "Automatic" resolved to the primary house under a
guessed list and pinning to a specific house overrode it.

## 0.4.3 - 2026-12-07
The interactive setup still defaulted to a single guessed house; only autosetup took all.
- When several houses share a name, both paths now default to every tradeable house
  (all Alliance + all Blackwater), so pressing Enter can no longer pick the wrong one
  silently. Horde houses stay out of the default; "all" still includes them.
- house_choice_is_a_guess is set whenever names are duplicated, not only unattended,
  so the addon's "Automatic" price source stays pinned to one house in that case too.

## 0.4.4 - 2026-12-07
Two sync windows fought over the database: "OperationalError('database is locked')".
The installer starts a sync when setup finishes, and the Desktop and Startup shortcuts
can each start another.
- cmd_run takes a single-instance lock before doing anything. A second copy prints that
  one is already running and exits instead of competing. The lock is held by the OS on
  an open file handle, so a crashed process never leaves a stale lock behind.
- SQLite now opens with a 60s busy timeout and journal_mode=WAL, so brief overlap
  (an export while a fetch is writing) waits instead of erroring.
Tested: a second process launched against a running one exits with the message, and a
third started after the first died acquires the lock normally.

## 0.4.5 - 2026-12-07
"No crafting profession found" on a character that has one.
- Root cause: the skill API only reports skills under an EXPANDED header, and the Trade
  Skills header is collapsed by default, so professions were invisible to the addon.
  Compat.ReadSkillLines now expands all headers, reads, then re-collapses exactly the
  headers that were collapsed before, leaving the skills pane as it found it.
- Skills are not always readable the instant PLAYER_LOGIN fires, so the scan is retried
  at 2s, 6s and 15s while no profession is known, and again on PLAYER_ENTERING_WORLD.
- CharKey no longer ends in a stray hyphen. WoW Forever is realmless, so GetRealmName()
  is empty and every character was stored as "Name-"; the key is now just the name.
  Existing characters re-register under the clean key on next login.
Tested against a simulated Classic skill pane with Tailoring hidden under a collapsed
Trade Skills header: it is found, and the header is left collapsed afterwards.
