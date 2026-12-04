-- Detail: per-recipe side panel with profit, current listings, price history and the sell/hold indicator.
local ADDON, ns = ...
local L = ns.L

local Detail = { ladder = {}, bars = {} }
ns.Detail = Detail

local WIDTH = 320
local PAD = 14
local LINE = 13
local LADDER_LINES = 8
local BAR_AREA_W = WIDTH - 2 * PAD
local PRICE_BAR_H = 44
local QTY_BAR_H = 10
local BUTTON_POLL = 0.5 -- seconds between Refresh-button state checks

local MARK = {
  [true] = "|TInterface\\RaidFrame\\ReadyCheck-Ready:12|t",
  [false] = "|TInterface\\RaidFrame\\ReadyCheck-NotReady:12|t",
  unknown = "|TInterface\\RaidFrame\\ReadyCheck-Waiting:12|t",
}
local RESULT = {
  sell = { text = L["Sell"], r = 0.25, g = 1, b = 0.25 },
  hold = { text = L["Hold"], r = 1, g = 0.3, b = 0.3 },
  unknown = { text = L["Unknown"], r = 0.7, g = 0.7, b = 0.7 },
}

-- Building ---------------------------------------------------------------------

local function Text(parent, font, x, y, justify, width)
  local fs = parent:CreateFontString(nil, "OVERLAY", font)
  fs:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
  fs:SetJustifyH(justify or "LEFT")
  if width then fs:SetWidth(width) end
  fs:SetWordWrap(false)
  return fs
end

-- Label left, value right on one line.
local function Pair(parent, y)
  local left = Text(parent, "GameFontNormalSmall", PAD, y, "LEFT", WIDTH / 2)
  local right = Text(parent, "GameFontHighlightSmall", WIDTH / 2 - PAD, y, "RIGHT", WIDTH / 2)
  return { left = left, right = right }
end

function Detail:Build()
  if self.frame then return end
  local UI = ns.UI
  UI:Build()
  local main = UI.frame

  local f, tmpl = UI.SafeCreate("Frame", "ForeverCraftProfitDetail", main,
    { "BasicFrameTemplateWithInset", "BackdropTemplate" })
  self.frame = f
  f:SetSize(WIDTH, main:GetHeight())
  f:EnableMouse(true)
  if tmpl == "BackdropTemplate" then
    f:SetBackdrop({
      bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
      edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
      tile = true, tileSize = 32, edgeSize = 32,
      insets = { left = 11, right = 12, top = 12, bottom = 11 },
    })
  end
  if not f.CloseButton and not _G["ForeverCraftProfitDetailCloseButton"] then
    local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", 2, 2)
  end
  UI.SetTitle(f, L["Sell details"])
  f:Hide()

  -- Header
  local icon = CreateFrame("Button", nil, f)
  icon:SetSize(32, 32)
  icon:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, -32)
  icon.tex = icon:CreateTexture(nil, "ARTWORK")
  icon.tex:SetAllPoints()
  icon:SetScript("OnEnter", function(btn)
    local cur = Detail.current
    if not cur then return end
    GameTooltip:SetOwner(btn, "ANCHOR_RIGHT")
    if cur.recipe.outputLink then
      GameTooltip:SetHyperlink(cur.recipe.outputLink)
    elseif cur.recipe.outputID then
      GameTooltip:SetHyperlink("item:" .. cur.recipe.outputID)
    end
    GameTooltip:Show()
  end)
  icon:SetScript("OnLeave", GameTooltip_Hide)
  self.icon = icon
  self.name = Text(f, "GameFontNormal", PAD + 40, -34, "LEFT", WIDTH - 2 * PAD - 40)
  self.profession = Text(f, "GameFontHighlightSmall", PAD + 40, -52, "LEFT", WIDTH - 2 * PAD - 40)

  -- Indicator
  self.result = Text(f, "GameFontNormalLarge", PAD, -74)
  self.signals = {}
  -- Short label, wide value column: trend text holds two money values.
  for i, key in ipairs({ "roi", "trend", "competition" }) do
    local y = -96 - (i - 1) * 14
    self.signals[key] = {
      left = Text(f, "GameFontNormalSmall", PAD, y, "LEFT", 80),
      right = Text(f, "GameFontHighlightSmall", PAD + 80, y, "RIGHT", WIDTH - 2 * PAD - 80),
    }
  end
  self.signals.roi.left:SetText(L["ROI"])
  self.signals.trend.left:SetText(L["Trend"])
  self.signals.competition.left:SetText(L["Competition"])
  self.note = Text(f, "GameFontDisableSmall", PAD, -138, "LEFT", WIDTH - 2 * PAD)

  -- Profit
  Text(f, "GameFontNormal", PAD, -156):SetText(L["Profit"])
  self.profit = {}
  local profitLabels = { L["Crafting cost"], L["Sale price (AH)"], L["AH fees"], L["Best"], L["ROI"] }
  for i, label in ipairs(profitLabels) do
    local p = Pair(f, -172 - (i - 1) * LINE)
    p.left:SetText(label)
    p.left:SetFontObject("GameFontHighlightSmall")
    p.left:SetTextColor(0.8, 0.8, 0.8)
    self.profit[i] = p
  end

  -- Listings
  Text(f, "GameFontNormal", PAD, -244):SetText(L["Current listings"])
  local refresh = UI.SafeCreate("Button", nil, f, { "UIPanelButtonTemplate" })
  refresh:SetSize(120, 20)
  refresh:SetPoint("TOPRIGHT", f, "TOPRIGHT", -PAD, -240)
  refresh:SetText(L["Refresh listings"])
  refresh:SetScript("OnClick", function() Detail:ReadListings() end)
  self.refreshButton = refresh
  for i = 1, LADDER_LINES do
    local y = -266 - (i - 1) * LINE
    self.ladder[i] = {
      price = Text(f, "GameFontHighlightSmall", PAD, y, "RIGHT", 110),
      units = Text(f, "GameFontHighlightSmall", PAD + 120, y, "RIGHT", 70),
      auctions = Text(f, "GameFontDisableSmall", PAD + 196, y, "RIGHT", 60),
      own = Text(f, "GameFontNormalSmall", PAD + 262, y, "LEFT", 40),
    }
  end
  self.listingsEmpty = Text(f, "GameFontDisableSmall", PAD, -266, "LEFT", WIDTH - 2 * PAD)
  self.listingsEmpty:SetWordWrap(true)
  self.totalLine = Pair(f, -372)
  self.totalLine.left:SetText(L["Total units"])
  self.compLine = Pair(f, -385)
  self.compLine.left:SetText(string.format(L["Others within %d%% of lowest"], ns.Market.COMPETITION_BAND * 100))
  self.ageLine = Text(f, "GameFontDisableSmall", PAD, -398, "LEFT", WIDTH - 2 * PAD)

  -- History
  Text(f, "GameFontNormal", PAD, -416):SetText(L["Price history"])
  self.historyInfo = Text(f, "GameFontDisableSmall", WIDTH / 2 - PAD, -418, "RIGHT", WIDTH / 2)
  local area = CreateFrame("Frame", nil, f)
  area:SetSize(BAR_AREA_W, PRICE_BAR_H + QTY_BAR_H + 2)
  area:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, -434)
  local bg = area:CreateTexture(nil, "BACKGROUND")
  bg:SetAllPoints()
  bg:SetColorTexture(0, 0, 0, 0.3)
  self.barArea = area
  self.historyEmpty = area:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  self.historyEmpty:SetPoint("CENTER")
  self.historyEmpty:SetText(L["No price history"])

  -- Keeps the Refresh button in step with the query throttle while shown.
  local elapsed = 0
  f:SetScript("OnUpdate", function(_, dt)
    elapsed = elapsed + dt
    if elapsed < BUTTON_POLL then return end
    elapsed = 0
    Detail:UpdateButton()
  end)
end

-- Anchors right of the main window, or left when it would leave the screen.
function Detail:Position()
  local f, main = self.frame, ns.UI.frame
  f:ClearAllPoints()
  local right = main:GetRight()
  if right and UIParent:GetRight() and right + WIDTH > UIParent:GetRight() then
    f:SetPoint("TOPRIGHT", main, "TOPLEFT", 0, 0)
  else
    f:SetPoint("TOPLEFT", main, "TOPRIGHT", 0, 0)
  end
end

-- Public entry points ----------------------------------------------------------

function Detail:IsShown()
  return self.frame ~= nil and self.frame:IsShown()
end

-- Opens the panel for a table row.
function Detail:Show(row)
  if not row then return end
  self:Build()
  self.current = { key = row.key, profession = row.profession, recipe = row.recipe, unlearned = row.unlearned }
  self:Position()
  self.frame:Show()
  self:Refresh()
  self:ReadIfStale()
end

-- Same recipe closes, another recipe switches.
function Detail:Toggle(row)
  if not row then return end
  local cur = self:IsShown() and self.current
  if cur and cur.key == row.key and cur.profession == row.profession then
    self:Hide()
  else
    self:Show(row)
  end
end

function Detail:Hide()
  if self.frame then self.frame:Hide() end
end

-- Listings ---------------------------------------------------------------------

local function OnRead()
  Detail:Refresh()
end

-- Reads listings at an open AH unless the cache is younger than CACHE_FRESH.
function Detail:ReadIfStale()
  local cur = self:IsShown() and self.current
  if not cur or not ns.Market:IsAHOpen() then return end
  local cached = ns.Market:GetListings(cur.recipe.outputID)
  if cached and time() - (cached.time or 0) < ns.Market.CACHE_FRESH then return end
  if ns.Market:RequestListings(cur.recipe.outputID, OnRead) then self:Refresh() end
end

-- Refresh button: reads regardless of cache age.
function Detail:ReadListings()
  local cur = self.current
  if not cur or not ns.Market:CanQuery() then return end
  if ns.Market:RequestListings(cur.recipe.outputID, OnRead) then self:Refresh() end
end

function Detail:UpdateButton()
  if not self.refreshButton then return end
  if ns.Market:CanQuery() and not ns.Market:IsReading() then
    self.refreshButton:Enable()
  else
    self.refreshButton:Disable()
  end
end

-- Rendering --------------------------------------------------------------------

-- The row as the table shows it now, else a fresh evaluation of the stored recipe.
function Detail:CurrentRow()
  local cur = self.current
  for _, row in ipairs(ns.UI.rows) do
    if row.key == cur.key and row.profession == cur.profession then return row end
  end
  local row = ns.Prices:Evaluate(cur.recipe)
  row.profession, row.unlearned = cur.profession, cur.unlearned
  return row
end

function Detail:Refresh()
  if not self:IsShown() or not self.current then return end
  local row = self:CurrentRow()
  local recipe = row.recipe
  local itemID = recipe.outputID
  local history = ns.Market:GetHistory(itemID, recipe.outputLink)
  local listings = ns.Market:GetListings(itemID)
  local summary = ns.Market:Summary(listings)
  local eval = ns.Market:Evaluate(row, history, summary)

  self:RenderHeader(row)
  self:RenderIndicator(eval)
  self:RenderProfit(row)
  self:RenderListings(listings, summary)
  self:RenderHistory(history)
  self:UpdateButton()
end

function Detail:RenderHeader(row)
  local name, _, icon = ns.ItemInfo(row.recipe.outputID)
  self.icon.tex:SetTexture(icon or row.icon or 134400)
  self.name:SetText(name or row.name)
  local prof = row.profession or ""
  if row.unlearned then prof = prof .. "  |cffff5050" .. L["Not learned"] .. "|r" end
  self.profession:SetText(prof)
end

function Detail:RenderIndicator(eval)
  local r = RESULT[eval.result]
  self.result:SetText(r.text)
  self.result:SetTextColor(r.r, r.g, r.b)
  for key, line in pairs(self.signals) do
    local s = eval[key]
    local mark = s.pass == nil and MARK.unknown or MARK[s.pass]
    line.right:SetText(s.text .. " " .. mark)
  end
  self.note:SetText(eval.listingsUnchecked and L["Listings not checked at the auction house."] or "")
end

function Detail:RenderProfit(row)
  local Money, p = ns.UI.Money, self.profit
  p[1].right:SetText(ns.FormatMoney(row.cost) .. (row.costComplete and "" or "|cffff5050*|r"))
  p[2].right:SetText(Money(row.ahSell))
  p[3].right:SetText(row.fees and ns.FormatMoney(-row.fees) or "?")
  if row.best then
    p[4].right:SetText("|cff808080" .. ns.UI.SourceTag(row.bestSource) .. "|r  " .. ns.FormatMoney(row.best))
  else
    p[4].right:SetText("?")
  end
  p[5].right:SetText(row.roi and string.format("%.0f%%", row.roi) or "?")
  ns.UI.SetSignedColor(p[4].right, row.best)
  ns.UI.SetSignedColor(p[5].right, row.roi)
end

function Detail:RenderListings(listings, summary)
  local levels = listings and listings.levels or {}
  for i, line in ipairs(self.ladder) do
    local level = levels[i]
    if level then
      line.price:SetText(ns.FormatMoney(level.unit))
      line.units:SetText(string.format(L["%d units"], level.units))
      line.auctions:SetText(string.format(L["%d auct."], level.auctions))
      line.own:SetText(level.own and L["own"] or "")
    else
      line.price:SetText("")
      line.units:SetText("")
      line.auctions:SetText("")
      line.own:SetText("")
    end
  end

  local reading = ns.Market:IsReading()
  local empty
  if not listings then
    if reading then
      empty = L["Reading listings..."]
    elseif ns.Market:IsAHOpen() then
      empty = L["Not read yet. Press Refresh listings."]
    else
      empty = L["Open this panel at the auction house to read the listings."]
    end
  elseif #levels == 0 then
    empty = L["No auctions found."]
  end
  self.listingsEmpty:SetText(empty or "")

  if summary then
    self.totalLine.right:SetText(tostring(summary.units))
    self.compLine.right:SetText(string.format(L["%d units"], summary.competition))
  else
    self.totalLine.right:SetText("?")
    self.compLine.right:SetText("?")
  end

  local age = ""
  if listings then
    age = string.format(L["Read %s ago"], ns.FormatAge(time() - (listings.time or 0)))
    if #levels > LADDER_LINES then age = age .. "  " .. string.format(L["(%d more prices)"], #levels - LADDER_LINES) end
    if reading then age = age .. "  " .. L["Reading listings..."] end
  end
  self.ageLine:SetText(age)
end

local function Bar(index)
  local b = Detail.bars[index]
  if b then return b end
  b = CreateFrame("Frame", nil, Detail.barArea)
  b:EnableMouse(true)
  b.price = b:CreateTexture(nil, "ARTWORK")
  b.price:SetColorTexture(1, 0.82, 0, 0.85)
  b.qty = b:CreateTexture(nil, "ARTWORK")
  b.qty:SetColorTexture(0.4, 0.7, 1, 0.85)
  b:SetScript("OnEnter", function(self)
    local d = self.day
    if not d then return end
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine(tostring(d.date or d.day or "?"), 1, 1, 1)
    GameTooltip:AddDoubleLine(L["Lowest"], ns.UI.Money(d.min), 1, 0.82, 0, 1, 1, 1)
    GameTooltip:AddDoubleLine(L["Highest"], ns.UI.Money(d.max), 1, 0.82, 0, 1, 1, 1)
    GameTooltip:AddDoubleLine(L["Quantity"], d.available and tostring(d.available) or "?", 1, 0.82, 0, 1, 1, 1)
    GameTooltip:Show()
  end)
  b:SetScript("OnLeave", GameTooltip_Hide)
  Detail.bars[index] = b
  return b
end

function Detail:RenderHistory(history)
  local n = #history
  for i = n + 1, #self.bars do self.bars[i]:Hide() end
  if n == 0 then
    self.historyEmpty:Show()
    self.historyInfo:SetText("")
    return
  end
  self.historyEmpty:Hide()
  self.historyInfo:SetText(string.format(L["%d days"], n))

  local maxPrice, maxQty = 0, 0
  for _, d in ipairs(history) do
    maxPrice = math.max(maxPrice, d.min or 0)
    maxQty = math.max(maxQty, d.available or 0)
  end
  local slot = BAR_AREA_W / n
  local barW = math.max(1, slot - 1)
  for i, d in ipairs(history) do
    local b = Bar(i)
    b.day = d
    b:ClearAllPoints()
    b:SetPoint("BOTTOMLEFT", self.barArea, "BOTTOMLEFT", (i - 1) * slot, 0)
    b:SetSize(barW, PRICE_BAR_H + QTY_BAR_H + 2)
    b.price:ClearAllPoints()
    b.price:SetPoint("BOTTOMLEFT", b, "BOTTOMLEFT", 0, QTY_BAR_H + 2)
    b.price:SetSize(barW, math.max(1, maxPrice > 0 and PRICE_BAR_H * (d.min or 0) / maxPrice or 1))
    b.qty:ClearAllPoints()
    b.qty:SetPoint("BOTTOMLEFT", b, "BOTTOMLEFT", 0, 0)
    if d.available and maxQty > 0 then
      b.qty:SetSize(barW, math.max(1, QTY_BAR_H * d.available / maxQty))
      b.qty:Show()
    else
      b.qty:Hide()
    end
    b:Show()
  end
end

-- Events -------------------------------------------------------------------------

ns.On("AUCTION_HOUSE_SHOW", function()
  if not Detail:IsShown() then return end
  Detail:Refresh()
  Detail:ReadIfStale()
end)
ns.On("AUCTION_HOUSE_CLOSED", function()
  if Detail:IsShown() then Detail:Refresh() end
end)
