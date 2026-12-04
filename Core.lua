-- Core: saved variables, events, helpers, slash command.
local ADDON, ns = ...
local L = ns.L

ns.CALLER_ID = "ForeverCraftProfit"

local getMeta = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
ns.VERSION = (getMeta and getMeta(ADDON, "Version")) or "2.0.0"

local DB_VERSION = 3

-- Account-wide; recipes are keyed per character inside `chars`.
local DEFAULTS = {
  version = DB_VERSION,
  sortKey = "best",
  sortAsc = false,
  hideNoProfit = false,     -- hide rows whose best profit is <= 0
  learnedOnly = true,       -- list only learned recipes; off adds unlearned catalog recipes
  skillUpsOnly = false,     -- list only the logged-in character's orange/yellow/green recipes
  minimap = {},             -- LibDBIcon position
  chars = {},               -- [guid] = { name, realm, faction, professions = { [name] = { recipes = {...} } } }
  listings = {},            -- ["Realm-Faction"] = { [itemID] = { time, levels } }, see Market.lua
}

local LISTINGS_MAX_AGE = 14 * 86400

-- Drops listings reads older than 14 days and empty realm-faction tables.
local function PruneListings(db)
  local cutoff = time() - LISTINGS_MAX_AGE
  for key, items in pairs(db.listings) do
    if type(items) == "table" then
      for itemID, entry in pairs(items) do
        if type(entry) ~= "table" or (tonumber(entry.time) or 0) < cutoff then items[itemID] = nil end
      end
    end
    if type(items) ~= "table" or next(items) == nil then db.listings[key] = nil end
  end
end

local function CopyDefaults(src, dst)
  for k, v in pairs(src) do
    if type(v) == "table" then
      if type(dst[k]) ~= "table" then dst[k] = {} end
      CopyDefaults(v, dst[k])
    elseif dst[k] == nil then
      dst[k] = v
    end
  end
end

-- v2: chars were keyed by name and realm, which collided; drop them, keep the rest.
-- v1 (or unknown): kept settings and price history that later versions lack; wipe all.
local function Migrate(db)
  if db.version == DB_VERSION then return end
  if db.version == 2 then
    db.chars = {}
  else
    wipe(db)
  end
  db.version = DB_VERSION
end

-- Output -----------------------------------------------------------------

function ns.Print(msg)
  DEFAULT_CHAT_FRAME:AddMessage("|cff33ff99Forever Craft Profit|r: " .. tostring(msg))
end

-- Money as "12g 05s 30c" with coloured unit letters.
function ns.FormatMoney(copper)
  if copper == nil then return "--" end
  local neg = copper < 0
  copper = math.floor(math.abs(copper) + 0.5)
  local g = math.floor(copper / 10000)
  local s = math.floor((copper % 10000) / 100)
  local c = copper % 100
  local out
  if g > 0 then
    out = string.format("%d|cffffd700g|r %02d|cffc7c7cfs|r %02d|cffeda55fc|r", g, s, c)
  elseif s > 0 then
    out = string.format("%d|cffc7c7cfs|r %02d|cffeda55fc|r", s, c)
  else
    out = string.format("%d|cffeda55fc|r", c)
  end
  return (neg and "-" or "") .. out
end

function ns.FormatAge(seconds)
  if not seconds then return "?" end
  if seconds < 3600 then return string.format(L["%d min"], math.floor(seconds / 60)) end
  if seconds < 86400 then return string.format(L["%d h"], math.floor(seconds / 3600)) end
  return string.format(L["%d d"], math.floor(seconds / 86400))
end

-- Remaining time as "2d 3h", "3h 20m" or "12m".
function ns.FormatDuration(seconds)
  seconds = math.max(0, math.floor(seconds))
  local d = math.floor(seconds / 86400)
  local h = math.floor((seconds % 86400) / 3600)
  local m = math.floor((seconds % 3600) / 60)
  if d > 0 then return string.format(L["%dd %dh"], d, h) end
  if h > 0 then return string.format(L["%dh %dm"], h, m) end
  return string.format(L["%dm"], math.max(1, m))
end

-- Character ----------------------------------------------------------------

-- First non-empty realm name; GetNormalizedRealmName returns "" on some clients.
local function RealmName()
  local realm = GetNormalizedRealmName and GetNormalizedRealmName()
  if realm == nil or realm == "" then realm = GetRealmName and GetRealmName() end
  if realm == "" then return nil end
  return realm
end

-- Character ID. Names collide on this client: UnitName returns only the first name.
function ns.CharKey()
  return UnitGUID("player")
end

local unsaved -- used while no ID is available, so nothing is stored under a bad key

-- Logged-in character's entry; refreshes name, realm and faction.
function ns.GetChar()
  local key = ns.CharKey()
  local char
  if key then
    char = ns.db.chars[key]
    if not char then
      char = {}
      ns.db.chars[key] = char
    end
  else
    unsaved = unsaved or {}
    char = unsaved
  end
  char.name = GetUnitName("player", true) or char.name
  char.realm = RealmName() or char.realm
  char.faction = UnitFactionGroup("player") or char.faction
  char.professions = char.professions or {}
  return char
end

-- Characters on the logged-in character's realm and faction: logged-in first, rest by name.
-- Entries: { key, name, char }.
function ns.ListChars()
  local me, myKey = ns.GetChar(), ns.CharKey()
  local list = {}
  for key, char in pairs(ns.db.chars) do
    if key ~= myKey and type(char) == "table" and char.realm == me.realm and char.faction == me.faction then
      table.insert(list, { key = key, name = char.name or "?", char = char })
    end
  end
  table.sort(list, function(a, b) return a.name < b.name end)
  table.insert(list, 1, { key = myKey, name = me.name or "?", char = me })
  return list
end

-- Items ------------------------------------------------------------------

local GetItemInfoFn = (C_Item and C_Item.GetItemInfo) or GetItemInfo
local RequestItemFn = C_Item and C_Item.RequestLoadItemDataByID

-- name, link, icon, vendorSellPrice, stackCount
function ns.ItemInfo(itemID)
  if not itemID then return nil end
  local name, link, _, _, _, _, _, stack, _, icon, sell = GetItemInfoFn(itemID)
  if not name and RequestItemFn then pcall(RequestItemFn, itemID) end
  if not icon then
    local iconFn = (C_Item and C_Item.GetItemIconByID) or GetItemIcon
    if iconFn then icon = iconFn(itemID) end
  end
  return name, link, icon, sell, stack
end

function ns.ItemName(itemID)
  local name = ns.ItemInfo(itemID)
  return name or ("item:" .. tostring(itemID))
end

function ns.ItemIDFromLink(link)
  if type(link) ~= "string" then return nil end
  return tonumber(link:match("|Hitem:(%d+)") or link:match("^item:(%d+)"))
end

-- Timers -----------------------------------------------------------------

local pending = {}
-- Runs fn once, `delay` seconds after the first call; calls in between are merged.
function ns.Debounce(key, delay, fn)
  if pending[key] then return end
  pending[key] = true
  C_Timer.After(delay, function()
    pending[key] = nil
    fn()
  end)
end

-- Events -----------------------------------------------------------------

local eventFrame = CreateFrame("Frame")
local handlers = {}

-- Registers safely: some clients raise an error for unknown events.
function ns.On(event, fn)
  if not handlers[event] then
    local ok = pcall(eventFrame.RegisterEvent, eventFrame, event)
    if not ok then return false end
    handlers[event] = {}
  end
  table.insert(handlers[event], fn)
  return true
end

eventFrame:SetScript("OnEvent", function(_, event, ...)
  local list = handlers[event]
  if not list then return end
  for _, fn in ipairs(list) do
    local ok, err = pcall(fn, event, ...)
    if not ok then geterrorhandler()(err) end
  end
end)

ns.On("ADDON_LOADED", function(_, name)
  if name ~= ADDON then return end
  ForeverCraftProfitDB = ForeverCraftProfitDB or {}
  Migrate(ForeverCraftProfitDB)
  CopyDefaults(DEFAULTS, ForeverCraftProfitDB)
  ns.db = ForeverCraftProfitDB
end)

ns.On("PLAYER_LOGIN", function()
  PruneListings(ns.db)
  ns.Scanner:UpdateProfessions()
  ns.Prices:RegisterAuctionatorCallback()
  ns.Minimap:Init()
end)

-- Slash command ----------------------------------------------------------

SLASH_FOREVERCRAFTPROFIT1 = "/fcp"
SLASH_FOREVERCRAFTPROFIT2 = "/craftprofit"
SlashCmdList.FOREVERCRAFTPROFIT = function(msg)
  local cmd = ((msg or ""):match("^%s*(%S*)") or ""):lower()
  if cmd == "" then
    ns.UI:Toggle()
  elseif cmd == "scan" then
    ns.Scanner:ScanOpen()
  else
    ns.Print(L["Commands:"])
    print("  /fcp  -  " .. L["open or close the window"])
    print("  /fcp scan  -  " .. L["re-read the open profession window"])
  end
end
