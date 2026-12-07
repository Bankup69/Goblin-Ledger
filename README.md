# Goblin Ledger
Auction house prices, time-of-day heatmaps, crafting profit and the cheapest way to level
professions in WoW Forever, across all your characters. By OctoPisces Labs.

Two parts:
- **GoblinLedger/** and **GoblinLedger_Data/**: the addon. Copy both folders into
  `World of Warcraft\_forever_\Interface\AddOns\`.
- **companion/**: the sync app for your PC (Python 3.9+, nothing else to install).
  Run `setup.bat` once, then `start_sync.bat`. It refreshes GoblinLedger_Data every hour;
  type `/reload` in game to load the newest prices.

In game: `/gl` opens the window. `/gl debug` prints a report to send back if something breaks.
All original code: no TSM, ForeverEcon or CraftingJournal code or data is used.
See CHANGELOG.md for the dated history.
