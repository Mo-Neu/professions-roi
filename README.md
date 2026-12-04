# Forever Craft Profit

WoW Forever addon (client 1.60.1, interface 16001). Shows profit and ROI of profession recipes, learned or not yet learned, for the current character, another character of the same realm and faction, or all of them, priced with Auctionator.

## Install

1. Close WoW or be ready to `/reload`.
2. Copy the folder `ForeverCraftProfit` (including `Libs`) to `World of Warcraft\_forever_\Interface\AddOns\`.
3. Auctionator must be installed and enabled.
4. Log in. Expected result: a coin button on the minimap; left-click opens the window.

## First use

1. Open each profession window once (e.g. Tailoring, Enchanting).
   - Why: the game exposes recipes only while that window is open.
   - Check: the profession appears as a tab at the bottom of the window.
   - Reopening a window re-reads it and replaces that profession's list.
   - Unlearned recipes of a profession come from the bundled recipe catalog once the profession is scanned.
   - After updating from a version before character IDs, do this once on every character: earlier scans are dropped.
   - After updating to the version with skill-up chevrons, reopen each profession window once: recipes scanned before have no difficulty, show no chevron and are hidden by Skill-ups only.
2. Run an Auctionator full scan, or search your materials and products.
   - Check: the footer shows "Last full scan: …" and rows show cost and profit.
3. Click a column header to sort. Click it again to reverse. Default: **Best**, highest first.

## Columns

- **Skill**: skill level needed to learn the recipe. Empty when the game data has none (most trainer recipes).
- **Source**: `Trainer` or `Recipe item` (vendor, drop or quest are not told apart).
- **Cost**: reagent cost per craft. Each reagent uses the cheaper source: auction house or vendor (Auctionator's merchant cache). `*` = a reagent has no price.
- **AH profit**: Auctionator lowest buyout × average output − AH fees − cost. AH fees (5% cut + lost deposits, see Fee model) are in the row tooltip.
- **Vendor profit**: vendor sell price × average output − cost.
- **Best**: the higher of AH and vendor profit; the sale location (`AH` / `Vendor`) stands left, the amount right.
- **ROI**: best ÷ cost.
- **Arrow button**: opens the profession window at the recipe. Works only out of combat.
- **Skill-up chevron** (left of the recipe name, not the Arrow button): orange, yellow or green like the recipe's colour in the profession window; the row tooltip names the skill-up chance (high / medium / low). Grey recipes have none. Shown only on recipes the logged-in character knows; updated each time the profession window is read, also after each craft while it is open.
- `?` = unknown (a price is missing). Unknown rows always sort last.

Hover a row for the full breakdown. Click a row to open its detail panel (see below); click it again to close. Shift-click links the crafted item.

- **Tabs** show each profession of the selected character with its skill level, e.g. `Tailoring (225/300)`.
- **Learned only** (footer, default on, saved): off adds the unlearned recipes of every profession the selected character scanned. Unlearned rows have a grey name, a red Skill when above the selected character's skill, no arrow button, and a tooltip line with the required skill and source.
- **Hide unprofitable** (footer, default off) hides recipes whose best profit is 0 or less. Recipes with unknown profit stay visible.
- **Skill-ups only** (footer, default off, saved) lists only recipes with a skill-up chevron: known by the logged-in character and orange, yellow or green. Combines with the other filters, tabs, search and the selector; unlearned rows are always hidden.
- **Cooldowns** (e.g. Mooncloth, transmutes): the recipe name turns red and shows the remaining time. Read from the profession window and the recipe's spell cooldown; refreshed every 30 s.

## Characters

- The selector right of the search box lists every character with saved data on your current realm and faction, plus **All characters**. Your logged-in character is marked `(you)`.
- Selecting a character shows its professions and recipes: tabs, list and Learned only follow it.
- **All characters**: one row per recipe across those characters. A recipe counts as learned if any of them knows it; the row tooltip names who (`Known by: …`). Tabs show every profession any of them scanned. Unlearned Skill is compared with the highest skill among them.
- Characters of other realms or the other faction are not listed.
- The selector resets to the logged-in character each time the window opens.
- Arrow button, skill-up chevron and cooldowns appear only on recipes the logged-in character knows.
- Characters are stored by character ID, so characters with the same first name stay apart and a rename keeps the data. A character with no professions left has its stored ones cleared when it opens the window.

## Detail panel

Click a row: a panel opens next to the window for that recipe's crafted item. Clicking another row switches it; closing the main window closes it.

- **Indicator**: `Sell`, `Hold` or `Unknown`, with one line per signal (✔ pass, ✘ fail, ? unknown):
  - **ROI** ≥ 20% with AH as best sale location. Fails with "vendor pays more" when the vendor pays more.
  - **Trend**: Auctionator's current lowest price ≥ median of the daily lowest prices of the last 7 history days. Unknown with fewer than 3 history days.
  - **Competition**: ≤ 10 units listed by others at most 5% above the lowest price. Unknown without a listings read.
  - `Sell` = ROI and trend known and every known signal passes; `Hold` = any known signal fails; else `Unknown`. `Sell` without a listings read notes that listings were not checked.
  - Thresholds are fixed.
- **Profit**: cost, AH sale price, AH fees, best profit with sale location, ROI. Same values as the row.
- **Current listings**: price ladder per unit buyout (units, auctions, your own auctions marked `own`), total units, competition.
  - Read with the auction house only while it is open: when the panel opens (unless the last read is under 60 s old) or on **Refresh listings**. Never in the background.
  - Cached per realm and faction; away from the AH the panel shows the last read with its age. Reads older than 14 days are removed at login.
- **Price history**: from Auctionator's price database, one bar per day (lowest price; thin blue bar = listed quantity), oldest left. Auctionator keeps 21 days by default. Hover a bar for date, lowest, highest and quantity.

## Fee model

- Faction auction house: 5% cut.
- Deposit = vendor sell price × 5% (2 h), 20% (8 h) or 60% (24 h), minimum 1 silver per listing, shared across a full stack.
- Footer settings (saved; the table recalculates on change):
  - **Duration** button cycles 2 / 8 / 24 h. Until you change it, it follows Auctionator's default auction duration (short/medium/long = 2/8/24 h); without one, 8 h.
  - **Lost deposits per sale**: expired posts per successful sale. Default 1. Press Enter or leave the field to apply.

## Commands

| Command | Effect |
|---|---|
| `/fcp` | open or close the window |
| `/fcp scan` | re-read the open profession window |

## Limits

- Untested in game. Report Lua errors with BugSack or `/console scriptErrors 1`.
- The update to character IDs dropped all saved scans once; settings and listings were kept. A server transfer gives a new ID, so the character starts empty again.
- Only recipes that create an item are listed. Enchants on gear are skipped.
- The recipe catalog (`Data/Recipes.lua`) comes from client data of build 1.60.1.71139. Recipes the server adds without client data are missing from it; learned ones still show. After a client patch, regenerate it: export the DB2 tables listed in `tools/gen-recipes.js` as CSV (e.g. from wago.tools) and run `node tools/gen-recipes.js <csv-dir>`.
- Source shows only Trainer / Recipe item. Trainer skill requirements are server-side, so Skill is usually empty for trainer recipes.
- Crafted intermediates (e.g. bars used in another recipe) are priced at AH or vendor price, not at their own craft cost.
- Stale Auctionator prices are used as-is.
- History has entries only for days Auctionator scanned or searched the item. It uses an Auctionator internal; if that changes, the panel shows no history.
- The addon's own listings reads replace the browse results shown in the AH window and share the query throttle with Auctionator.
- Indicator thresholds are fixed. Real sales are not tracked; listed quantity says little about how fast an item sells.

## Libraries

Embedded in `Libs`: LibStub, CallbackHandler-1.0, LibDataBroker-1.1, LibDBIcon-1.0.
