-- Market: Auctionator price history, own AH listings reads (legacy API) and the sell/hold rule. No frames.
local ADDON, ns = ...
local L = ns.L

local Market = {}
ns.Market = Market

local MIN_ROI = 20             -- % ROI needed, with AH as best sale location
local TREND_DAYS = 7           -- history days in the median
local TREND_MIN_DAYS = 3       -- fewer days = trend unknown
local COMPETITION_BAND = 0.05  -- units by others up to lowest x 1.05 count as competition
local MAX_COMPETITION = 10
local CACHE_FRESH = 60         -- seconds a listings read stays fresh
local MAX_PAGES = 5
local MAX_LEVELS = 20
local PAGE_SIZE = NUM_AUCTION_ITEMS_PER_PAGE or 50
local PAGE_TIMEOUT = 10        -- seconds to wait for one page before giving up

Market.CACHE_FRESH = CACHE_FRESH
Market.MIN_ROI = MIN_ROI
Market.MAX_COMPETITION = MAX_COMPETITION
Market.TREND_DAYS = TREND_DAYS
Market.COMPETITION_BAND = COMPETITION_BAND

-- History ------------------------------------------------------------------

local function DBKey(itemID, link)
  local utils = Auctionator and Auctionator.Utilities
  if link and utils and type(utils.BasicDBKeyFromLink) == "function" then
    local ok, key = pcall(utils.BasicDBKeyFromLink, link)
    if ok and key then return key end
  end
  return tostring(itemID)
end

-- Days oldest first: { day, date, min, max, available }. Empty when Auctionator has none.
function Market:GetHistory(itemID, link)
  local out = {}
  local db = Auctionator and Auctionator.Database
  if not itemID or type(db) ~= "table" or type(db.GetPriceHistory) ~= "function" then return out end
  local ok, list = pcall(db.GetPriceHistory, db, DBKey(itemID, link))
  if not ok or type(list) ~= "table" then return out end
  -- Auctionator returns newest first.
  for i = #list, 1, -1 do
    local e = list[i]
    if type(e) == "table" and tonumber(e.minSeen) then
      table.insert(out, {
        day = e.rawDay, date = e.date,
        min = tonumber(e.minSeen), max = tonumber(e.maxSeen), available = tonumber(e.available),
      })
    end
  end
  return out
end

-- Listings cache ---------------------------------------------------------

local function RealmFactionKey()
  local realm = (GetNormalizedRealmName and GetNormalizedRealmName()) or GetRealmName() or "?"
  return realm .. "-" .. (UnitFactionGroup("player") or "?")
end

-- Cached { time, levels } for this realm and faction, or nil.
function Market:GetListings(itemID)
  local bucket = ns.db.listings[RealmFactionKey()]
  return bucket and bucket[itemID] or nil
end

local function SaveListings(itemID, levels)
  local key = RealmFactionKey()
  ns.db.listings[key] = ns.db.listings[key] or {}
  ns.db.listings[key][itemID] = { time = time(), levels = levels }
end

-- Listings read (legacy AH) ----------------------------------------------

local ahOpen = false
local read           -- running read: { itemID, name, cb, page, waiting, sentAt, rows }
local pendingName    -- { itemID, cb } waiting once for item info

local driver = CreateFrame("Frame")
driver:Hide()

function Market:IsAHOpen()
  return ahOpen or (AuctionFrame ~= nil and AuctionFrame:IsShown()) or false
end

function Market:CanQuery()
  return self:IsAHOpen() and CanSendAuctionQuery ~= nil and CanSendAuctionQuery() and true or false
end

function Market:IsReading()
  return read ~= nil
end

local function Finish(ok)
  local r = read
  read = nil
  driver:Hide()
  if not r then return end
  if ok then
    -- Group by unit buyout ascending; own and other auctions at the same price stay separate levels.
    local byKey = {}
    local levels = {}
    for _, row in ipairs(r.rows) do
      local key = row.unit .. (row.own and "o" or "")
      local level = byKey[key]
      if not level then
        level = { unit = row.unit, units = 0, auctions = 0, own = row.own }
        byKey[key] = level
        table.insert(levels, level)
      end
      level.units = level.units + row.count
      level.auctions = level.auctions + 1
    end
    table.sort(levels, function(a, b)
      if a.unit ~= b.unit then return a.unit < b.unit end
      return (a.own and 1 or 0) < (b.own and 1 or 0)
    end)
    for i = #levels, MAX_LEVELS + 1, -1 do levels[i] = nil end
    SaveListings(r.itemID, levels)
  end
  if r.cb then r.cb(ok, r.itemID) end
end

-- Reads the current page into read.rows; returns true when more pages follow.
local function ReadPage()
  local player = UnitName("player")
  local batch, total = GetNumAuctionItems("list")
  batch = batch or 0
  for i = 1, batch do
    local _, _, count, _, _, _, _, _, _, buyout, _, _, _, owner, _, _, id = GetAuctionItemInfo("list", i)
    if id == read.itemID and buyout and buyout > 0 and count and count > 0 then
      table.insert(read.rows, {
        unit = math.floor(buyout / count + 0.5),
        count = count,
        own = owner ~= nil and owner == player,
      })
    end
  end
  local readSoFar = (read.page + 1) * PAGE_SIZE
  return batch >= PAGE_SIZE and readSoFar < (total or 0) and read.page + 1 < MAX_PAGES
end

local function SendPage()
  read.waiting = true
  read.sentAt = GetTime()
  QueryAuctionItems(read.name, nil, nil, read.page, nil, nil, false, true)
end

-- Sends the next page as soon as the game allows; gives up on a missing reply.
driver:SetScript("OnUpdate", function()
  if not read then driver:Hide() return end
  if read.waiting then
    if GetTime() - read.sentAt > PAGE_TIMEOUT then Finish(false) end
  elseif CanSendAuctionQuery() then
    SendPage()
  end
end)

ns.On("AUCTION_ITEM_LIST_UPDATE", function()
  if not read or not read.waiting then return end
  read.waiting = false
  if ReadPage() then
    read.page = read.page + 1
  else
    Finish(true)
  end
end)

-- Starts a listings read for itemID; cb(ok, itemID) on completion. Returns false when ignored:
-- AH closed, a read running, or the item name not loaded (then retried once on item info).
function Market:RequestListings(itemID, cb)
  if not itemID or not self:IsAHOpen() or read or not QueryAuctionItems or not CanSendAuctionQuery then return false end
  local name = ns.ItemInfo(itemID)
  if not name then
    pendingName = { itemID = itemID, cb = cb }
    return false
  end
  pendingName = nil
  read = { itemID = itemID, name = name, cb = cb, page = 0, waiting = false, rows = {} }
  driver:Show()
  return true
end

ns.On("GET_ITEM_INFO_RECEIVED", function(_, itemID)
  local p = pendingName
  if not p or p.itemID ~= itemID then return end
  pendingName = nil
  Market:RequestListings(p.itemID, p.cb)
end)

ns.On("AUCTION_HOUSE_SHOW", function() ahOpen = true end)
ns.On("AUCTION_HOUSE_CLOSED", function()
  ahOpen = false
  pendingName = nil
  if read then
    read.cb = nil -- cancelled: no save, no callback
    Finish(false)
  end
end)

-- Summary and signals ------------------------------------------------------

-- { lowest, units, competition } from cached listings; nil without listings data.
function Market:Summary(listings)
  if not listings or type(listings.levels) ~= "table" then return nil end
  local s = { units = 0, competition = 0 }
  for _, level in ipairs(listings.levels) do
    if not s.lowest or level.unit < s.lowest then s.lowest = level.unit end
    s.units = s.units + level.units
  end
  if s.lowest then
    local limit = s.lowest * (1 + COMPETITION_BAND)
    for _, level in ipairs(listings.levels) do
      if not level.own and level.unit <= limit then s.competition = s.competition + level.units end
    end
  end
  return s
end

local function Median(values)
  table.sort(values)
  local n = #values
  if n % 2 == 1 then return values[(n + 1) / 2] end
  return (values[n / 2] + values[n / 2 + 1]) / 2
end

-- Signals { roi, trend, competition }, each { pass = true|false|nil, text }, and
-- result "sell" | "hold" | "unknown" with listingsUnchecked when Sell lacks a listings check.
function Market:Evaluate(row, history, summary)
  local roi, trend, comp = {}, {}, {}

  if row.bestSource == "vendor" then
    roi.pass, roi.text = false, L["vendor pays more"]
  elseif row.roi then
    roi.pass = row.roi >= MIN_ROI
    roi.text = string.format(L["%.0f%% (needs %d%%)"], row.roi, MIN_ROI)
  else
    roi.text = "?"
  end

  local current = ns.Prices:GetAuctionPrice(row.recipe.outputID, row.recipe.outputLink)
  history = history or {}
  if #history < TREND_MIN_DAYS then
    trend.text = string.format(L["%d of %d days of history"], #history, TREND_MIN_DAYS)
  elseif not current then
    trend.text = L["no current price"]
  else
    local mins = {}
    for i = math.max(1, #history - TREND_DAYS + 1), #history do table.insert(mins, history[i].min) end
    local median = Median(mins)
    trend.pass = current >= median
    trend.text = string.format(L["%s vs %d-day median %s"], ns.FormatMoney(current), #mins, ns.FormatMoney(median))
  end

  if summary then
    comp.pass = summary.competition <= MAX_COMPETITION
    comp.text = string.format(L["%d units (max %d)"], summary.competition, MAX_COMPETITION)
  else
    comp.text = L["listings not checked"]
  end

  local result
  if roi.pass == false or trend.pass == false or comp.pass == false then
    result = "hold"
  elseif roi.pass and trend.pass then
    result = "sell"
  else
    result = "unknown"
  end
  return {
    roi = roi, trend = trend, competition = comp, result = result,
    listingsUnchecked = result == "sell" and comp.pass == nil,
  }
end
