# Forever Craft Profit

WoW Forever addon (client 1.60.1, interface 16001). Shows profit and ROI of the current character's learned recipes, priced with Auctionator.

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
2. Run an Auctionator full scan, or search your materials and products.
   - Check: the footer shows "Last full scan: …" and rows show cost and profit.
3. Click a column header to sort. Click it again to reverse. Default: **Best**, highest first.

## Columns

- **Cost**: reagent cost per craft. Each reagent uses the cheaper source: auction house or vendor (Auctionator's merchant cache). `*` = a reagent has no price.
- **AH profit**: Auctionator lowest buyout × average output − AH fees − cost. AH fees (5% cut + lost deposits, see Fee model) are in the row tooltip.
- **Vendor profit**: vendor sell price × average output − cost.
- **Best**: the higher of AH and vendor profit; the sale location (`AH` / `Vendor`) stands left, the amount right.
- **ROI**: best ÷ cost.
- **Arrow button**: opens the profession window at the recipe. Works only out of combat.
- `?` = unknown (a price is missing). Unknown rows always sort last.

Hover a row for the full breakdown. Shift-click links the crafted item.

- **Tabs** show each profession with its skill level, e.g. `Tailoring (225/300)`.
- **Hide unprofitable** (footer, default off) hides recipes whose best profit is 0 or less. Recipes with unknown profit stay visible.
- **Cooldowns** (e.g. Mooncloth, transmutes): the recipe name turns red and shows the remaining time. Read from the profession window and the recipe's spell cooldown; refreshed every 30 s.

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
- Only recipes that create an item are listed. Enchants on gear are skipped.
- Crafted intermediates (e.g. bars used in another recipe) are priced at AH or vendor price, not at their own craft cost.
- Stale Auctionator prices are used as-is.
- Auction quantity is not known; a high AH profit says nothing about how fast it sells.

## Libraries

Embedded in `Libs`: LibStub, CallbackHandler-1.0, LibDataBroker-1.1, LibDBIcon-1.0.
