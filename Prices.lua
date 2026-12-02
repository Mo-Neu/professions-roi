-- Prices: Auctionator access, auction house fees and the profit calculation.
local ADDON, ns = ...

local Prices = {}
ns.Prices = Prices

-- Fee model: faction AH (5% cut). Deposit = vendor sell price x rate for the
-- auction duration; minimum 1 silver per listing, shared across a full stack.
-- The deposit is lost when an auction expires: "lost deposits per sale".
local AH_CUT = 0.05
local DEPOSIT_RATE = { [2] = 0.05, [8] = 0.20, [24] = 0.60 }
local MIN_DEPOSIT = 100
local DEFAULT_DURATION, DEFAULT_LOST = 8, 1
-- Auctionator stores short/medium/long as 12/24/48; this house uses 2/8/24 h.
local AUCTIONATOR_DURATION = { [12] = 2, [24] = 8, [48] = 24 }

Prices.AH_CUT = AH_CUT
Prices.DURATIONS = { 2, 8, 24 }

-- Auctionator's default auction duration in hours, if readable.
local function AuctionatorDuration()
  local cfg = Auctionator and Auctionator.Config
  if not (cfg and cfg.Get and cfg.Options and cfg.Options.AUCTION_DURATION) then return nil end
  local ok, value = pcall(cfg.Get, cfg.Options.AUCTION_DURATION)
  return ok and AUCTIONATOR_DURATION[value] or nil
end

-- User choice, else Auctionator's default, else 8 h.
function Prices:GetDuration()
  return ns.db.auctionDuration or AuctionatorDuration() or DEFAULT_DURATION
end

function Prices:GetLostDeposits()
  return ns.db.lostDeposits or DEFAULT_LOST
end

local function API()
  return Auctionator and Auctionator.API and Auctionator.API.v1
end

local function Call(fnName, ...)
  local api = API()
  if not api or type(api[fnName]) ~= "function" then return nil end
  local ok, result = pcall(api[fnName], ns.CALLER_ID, ...)
  if ok then return result end
  return nil
end

function Prices:IsReady()
  local api = API()
  return api ~= nil and type(api.GetAuctionPriceByItemID) == "function"
end

-- Time of Auctionator's last full scan, if it saved one.
function Prices:LastScanTime()
  local sv = AUCTIONATOR_SAVEDVARS
  if type(sv) ~= "table" then return nil end
  local t = math.max(tonumber(sv.TimeOfLastBrowseScan) or 0, tonumber(sv.TimeOfLastReplicateScan) or 0)
  return t > 0 and t or nil
end

-- Lowest buyout Auctionator knows. The link keeps item level for gear.
function Prices:GetAuctionPrice(itemID, itemLink)
  local price
  if itemLink then price = Call("GetAuctionPriceByItemLink", itemLink) end
  if not price and itemID then price = Call("GetAuctionPriceByItemID", itemID) end
  if price and price > 0 then return price end
  return nil
end

-- Price a merchant charges you, from Auctionator's merchant cache (per unit).
function Prices:GetVendorBuyPrice(itemID)
  local price = Call("GetVendorPriceByItemID", itemID)
  if price and price > 0 then return price end
  return nil
end

function Prices:RegisterAuctionatorCallback()
  local api = API()
  if api and type(api.RegisterForDBUpdate) == "function" then
    pcall(api.RegisterForDBUpdate, ns.CALLER_ID, function()
      ns.Debounce("auctionatorUpdate", 2, function() ns.UI:OnDataChanged() end)
    end)
  end
  -- Fallback: also catches single searches without a DB callback.
  ns.On("AUCTION_HOUSE_CLOSED", function()
    ns.Debounce("ahClosed", 1, function() ns.UI:OnDataChanged() end)
  end)
end

-- Cheapest source for one reagent unit: vendor or auction house.
function Prices:GetReagentUnitCost(itemID)
  local ah = self:GetAuctionPrice(itemID)
  local vendor = self:GetVendorBuyPrice(itemID)
  if ah and vendor then
    if vendor <= ah then return vendor, "vendor" end
    return ah, "auction"
  end
  if vendor then return vendor, "vendor" end
  if ah then return ah, "auction" end
  return nil, "missing"
end

-- Deposit for `quantity` units.
function Prices:GetDeposit(itemID, quantity)
  local _, _, _, sell, stack = ns.ItemInfo(itemID)
  local perUnit = (sell or 0) * (DEPOSIT_RATE[self:GetDuration()] or DEPOSIT_RATE[DEFAULT_DURATION])
  local minPerUnit = MIN_DEPOSIT / math.max(1, stack or 1)
  return math.max(perUnit, minPerUnit) * quantity
end

-- Evaluates one recipe. Money values are copper per craft; nil = unknown.
--   cost         : reagents (each from the cheaper of AH or vendor)
--   ahSell       : AH price x average output
--   fees         : AH cut + deposit x lost deposits per sale
--   ahProfit     : ahSell - fees - cost
--   vendorSell   : vendor sell price x average output
--   vendorProfit : vendorSell - cost
--   best         : higher of ahProfit / vendorProfit; bestSource = "auction" | "vendor"
--   roi          : best / cost in %
function Prices:Evaluate(recipe)
  local row = {
    recipe = recipe,
    key = recipe.id,
    name = recipe.name or "?",
    icon = recipe.icon,
    reagents = {},
  }

  local cost, complete = 0, true
  for _, r in ipairs(recipe.reagents or {}) do
    local unit, source = self:GetReagentUnitCost(r.itemID)
    local entry = { itemID = r.itemID, count = r.count, unit = unit, source = source }
    if unit then
      entry.total = unit * r.count
      cost = cost + entry.total
    else
      complete = false
    end
    table.insert(row.reagents, entry)
  end
  row.costComplete = complete
  row.cost = cost

  row.qty = ((recipe.qtyMin or 1) + (recipe.qtyMax or recipe.qtyMin or 1)) / 2

  local unitAH = self:GetAuctionPrice(recipe.outputID, recipe.outputLink)
  if unitAH then
    row.ahSell = unitAH * row.qty
    row.ahCut = row.ahSell * AH_CUT
    row.lostDeposit = self:GetDeposit(recipe.outputID, row.qty) * self:GetLostDeposits()
    row.fees = row.ahCut + row.lostDeposit
    if complete then row.ahProfit = row.ahSell - row.fees - cost end
  end

  local _, _, _, vendorUnit = ns.ItemInfo(recipe.outputID)
  if vendorUnit and vendorUnit > 0 then
    row.vendorSell = vendorUnit * row.qty
    if complete then row.vendorProfit = row.vendorSell - cost end
  end

  if row.ahProfit and (not row.vendorProfit or row.ahProfit >= row.vendorProfit) then
    row.best, row.bestSource = row.ahProfit, "auction"
  elseif row.vendorProfit then
    row.best, row.bestSource = row.vendorProfit, "vendor"
  end
  if row.best and cost > 0 then row.roi = row.best / cost * 100 end
  return row
end
