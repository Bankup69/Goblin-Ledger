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
