-- UI: standalone window with a sortable recipe table and profession tabs.
local ADDON, ns = ...
local L = ns.L

local UI = { rows = {}, offset = 0, rowFrames = {}, headers = {}, tabs = {} }
ns.UI = UI

local ROW_HEIGHT = 22
local NUM_ROWS = 18
local COLUMNS = {
  { key = "name",         label = L["Recipe"],        width = 240, justify = "LEFT" },
  { key = "skill",        label = L["Skill"],         width = 50 },
  { key = "source",       label = L["Source"],        width = 84, justify = "LEFT" },
  { key = "cost",        label = L["Cost"],          width = 92 },
  { key = "ahProfit",     label = L["AH profit"],     width = 104 },
  { key = "vendorProfit", label = L["Vendor profit"], width = 116 },
  { key = "best",         label = L["Best"],          width = 140 },
  { key = "roi",          label = L["ROI"],           width = 64 },
  { key = "open",         label = "",                 width = 32, nosort = true },
}
local COOLDOWN_REFRESH = 30 -- seconds between cooldown text updates
-- Skill-up chevron. Classic trade skill UI only colours names, so a generic arrow is turned up and tinted.
local CHEVRON_TEXTURE = "Interface\\ChatFrame\\ChatFrameExpandArrow"
local CHEVRON_SIZE = 12
-- Colours per difficulty; the client's TradeSkillTypeColor wins when present. Grey/unknown: none.
local SKILLUP_COLORS = {
  optimal = { 1, 0.5, 0.25 },
  medium = { 1, 1, 0 },
  easy = { 0.25, 0.75, 0.25 },
}
local SKILLUP_LABELS = { optimal = L["high"], medium = L["medium"], easy = L["low"] }
local LIST_WIDTH = 0
for _, col in ipairs(COLUMNS) do LIST_WIDTH = LIST_WIDTH + col.width end

-- Helpers ---------------------------------------------------------------------

-- Tries templates in order; some clients error on unknown templates.
local function SafeCreate(frameType, name, parent, templates)
  for _, tmpl in ipairs(templates or {}) do
    local ok, frame = pcall(CreateFrame, frameType, name, parent, tmpl)
    if ok and frame then return frame, tmpl end
  end
  return CreateFrame(frameType, name, parent), nil
end

local function SetTitle(frame, text)
  if frame.SetTitle then frame:SetTitle(text) return end
  local fs = frame.TitleText or (frame.TitleContainer and frame.TitleContainer.TitleText)
  if not fs then
    fs = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    fs:SetPoint("TOP", 0, -6)
    frame.TitleText = fs
  end
  fs:SetText(text)
end

local function SetPortrait(frame, texture)
  if frame.SetPortraitToAsset and pcall(frame.SetPortraitToAsset, frame, texture) then return end
  local portrait = frame.portrait or (frame.PortraitContainer and frame.PortraitContainer.portrait)
  if portrait then
    if SetPortraitToTexture then SetPortraitToTexture(portrait, texture) else portrait:SetTexture(texture) end
  end
end

local function SourceTag(source)
  if source == "vendor" then return L["Vendor"] end
  if source == "auction" then return L["AH"] end
  return L["no price"]
end

local function SourceLabel(src)
  if src == "trainer" then return L["Trainer"] end
  if src == "item" then return L["Recipe item"] end
  return nil
end

local function SetSignedColor(fs, value)
  if value == nil then fs:SetTextColor(0.5, 0.5, 0.5)
  elseif value >= 0 then fs:SetTextColor(0.25, 1, 0.25)
  else fs:SetTextColor(1, 0.3, 0.3) end
end

local function Money(v)
  if v == nil then return "?" end
  return ns.FormatMoney(v)
end

-- r, g, b of a skill-up difficulty, or nil for grey/unknown.
local function SkillUpColor(difficulty)
  local c = difficulty and SKILLUP_COLORS[difficulty]
  if not c then return nil end
  local client = TradeSkillTypeColor and TradeSkillTypeColor[difficulty]
  if client and client.r then return client.r, client.g, client.b end
  return c[1], c[2], c[3]
end

-- Shared with Detail.lua.
UI.SafeCreate = SafeCreate
UI.SetTitle = SetTitle
UI.SourceTag = SourceTag
UI.SetSignedColor = SetSignedColor
UI.Money = Money

-- Public entry points ----------------------------------------------------------

function UI:Toggle()
  self:Build()
  if self.frame:IsShown() then self.frame:Hide() else self.frame:Show() end
end

function UI:OnDataChanged()
  if not self.frame or not self.frame:IsShown() then return end
  ns.Debounce("uiRefresh", 0.3, function() UI:Refresh() end)
end

ns.On("GET_ITEM_INFO_RECEIVED", function() UI:OnDataChanged() end)
-- A craft starts its cooldown; show it without waiting for the ticker.
ns.On("SPELL_UPDATE_COOLDOWN", function()
  if not UI.frame or not UI.frame:IsShown() then return end
  ns.Debounce("uiCooldown", 1, function() UI:RenderRows() end)
end)

-- Building ---------------------------------------------------------------------

function UI:Build()
  if self.frame then return end
  local db = ns.db

  local f, tmpl = SafeCreate("Frame", "ForeverCraftProfitFrame", UIParent,
    { "ButtonFrameTemplate", "BasicFrameTemplateWithInset", "BackdropTemplate" })
  self.frame = f
  f:SetSize(LIST_WIDTH + 46, 80 + NUM_ROWS * ROW_HEIGHT + 40)
  if db.point then
    f:SetPoint(db.point[1], UIParent, db.point[2], db.point[3], db.point[4])
  else
    f:SetPoint("CENTER")
  end
  f:SetFrameStrata("HIGH")
  f:SetToplevel(true)
  f:EnableMouse(true)
  f:SetMovable(true)
  f:SetClampedToScreen(true)
  f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", f.StartMoving)
  f:SetScript("OnDragStop", function(frame)
    frame:StopMovingOrSizing()
    local p, _, rp, x, y = frame:GetPoint()
    db.point = { p, rp, x, y }
  end)
  if tmpl == "BackdropTemplate" then
    f:SetBackdrop({
      bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
      edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
      tile = true, tileSize = 32, edgeSize = 32,
      insets = { left = 11, right = 12, top = 12, bottom = 11 },
    })
  end
  if not f.CloseButton and not _G["ForeverCraftProfitFrameCloseButton"] then
    local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", 2, 2)
  end
  SetTitle(f, "Forever Craft Profit  |cff808080v" .. ns.VERSION .. "|r")
  SetPortrait(f, "Interface\\Icons\\INV_Misc_Coin_02")
  table.insert(UISpecialFrames, f:GetName())
  f:Hide()
  f:SetScript("OnShow", function()
    UI.charSel = ns.CharKey() -- always starts on the logged-in character; not saved
    UI.offset = 0
    ns.Scanner:UpdateProfessions(true)
    UI:Refresh()
    -- Keeps cooldown countdowns current while the window is open.
    UI.ticker = C_Timer.NewTicker(COOLDOWN_REFRESH, function() UI:RenderRows() end)
  end)
  f:SetScript("OnHide", function()
    if UI.ticker then UI.ticker:Cancel() UI.ticker = nil end
    ns.Detail:Hide()
  end)

  local inset = f.Inset
  if not inset then
    inset = SafeCreate("Frame", nil, f, { "InsetFrameTemplate", "BackdropTemplate" })
    f.Inset = inset
  end
  inset:ClearAllPoints()
  inset:SetPoint("TOPLEFT", f, "TOPLEFT", 4, -60)
  inset:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -6, 28)

  local search = SafeCreate("EditBox", "ForeverCraftProfitSearch", f, { "SearchBoxTemplate", "InputBoxTemplate" })
  search:SetSize(200, 20)
  search:SetPoint("TOPLEFT", f, "TOPLEFT", 72, -33)
  search:SetAutoFocus(false)
  search:HookScript("OnTextChanged", function(box)
    UI.searchText = (box:GetText() or ""):lower()
    UI.offset = 0
    UI:Refresh()
  end)

  self:BuildSelector(f, search)
  self:BuildTable(inset)
  self:BuildFooter(f)
end

-- Character selector -------------------------------------------------------------

-- Selector entries: realm-and-faction characters, then All.
local function SelectorEntries()
  local entries, myKey = {}, ns.CharKey()
  for _, c in ipairs(ns.ListChars()) do
    local label = c.name
    if c.key == myKey then label = label .. " |cff808080" .. L["(you)"] .. "|r" end
    table.insert(entries, { key = c.key, label = label })
  end
  table.insert(entries, { key = "all", label = L["All characters"] })
  return entries
end

function UI:SelectChar(key)
  self.charSel = key
  self.offset = 0
  self:Refresh()
end

-- Dropdown right of the search box; a cycling button when the dropdown template is missing.
function UI:BuildSelector(f, search)
  local dd, tmpl = SafeCreate("Frame", "ForeverCraftProfitCharDropDown", f, { "UIDropDownMenuTemplate" })
  if tmpl and UIDropDownMenu_Initialize and UIDropDownMenu_CreateInfo and UIDropDownMenu_AddButton then
    dd:SetPoint("LEFT", search, "RIGHT", 0, -2)
    if UIDropDownMenu_SetWidth then UIDropDownMenu_SetWidth(dd, 170) end
    UIDropDownMenu_Initialize(dd, function()
      for _, e in ipairs(SelectorEntries()) do
        local info = UIDropDownMenu_CreateInfo()
        info.text = e.label
        info.checked = (e.key == UI.charSel)
        info.func = function() UI:SelectChar(e.key) end
        UIDropDownMenu_AddButton(info)
      end
    end)
    self.charDropDown = dd
    return
  end
  dd:Hide()
  local btn = SafeCreate("Button", nil, f, { "UIPanelButtonTemplate" })
  btn:SetSize(180, 22)
  btn:SetPoint("LEFT", search, "RIGHT", 12, 0)
  btn:SetScript("OnClick", function()
    local entries, nextIndex = SelectorEntries(), 1
    for i, e in ipairs(entries) do
      if e.key == UI.charSel then nextIndex = (i % #entries) + 1 end
    end
    UI:SelectChar(entries[nextIndex].key)
  end)
  self.charButton = btn
end

function UI:UpdateSelector()
  local label
  for _, e in ipairs(SelectorEntries()) do
    if e.key == self.charSel then label = e.label end
  end
  label = label or "?"
  if self.charDropDown and UIDropDownMenu_SetText then UIDropDownMenu_SetText(self.charDropDown, label) end
  if self.charButton then self.charButton:SetText(label) end
end

-- Professions of the selection: { [profName] = prof }.
-- One character: its own table, so the MatchCatalog cache keeps working.
-- All: merged per profession across ListChars: max skill and max, recipes united by id
-- (first character wins, so the logged-in one's recipe), knownBy[recipeId] = { names }.
function UI:SelectedProfessions()
  if self.charSel ~= "all" then
    local char = self.charSel and ns.db.chars[self.charSel]
    if self.charSel == ns.CharKey() or not char then char = ns.GetChar() end
    return char.professions or {}
  end
  local merged = {}
  for _, c in ipairs(ns.ListChars()) do
    for profName, prof in pairs(c.char.professions or {}) do
      local m = merged[profName]
      if not m then
        m = { name = profName, knownBy = {} }
        merged[profName] = m
      end
      if prof.skill and (not m.skill or prof.skill > m.skill) then m.skill = prof.skill end
      if prof.max and (not m.max or prof.max > m.max) then m.max = prof.max end
      if prof.recipes then
        m.recipes = m.recipes or {}
        for id, rec in pairs(prof.recipes) do
          if not m.recipes[id] then m.recipes[id] = rec end
          m.knownBy[id] = m.knownBy[id] or {}
          table.insert(m.knownBy[id], c.name)
        end
      end
    end
  end
  return merged
end

local function Tooltip(frame, title, text)
  frame:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine(title, 1, 1, 1)
    GameTooltip:AddLine(text, nil, nil, nil, true)
    GameTooltip:Show()
  end)
  frame:SetScript("OnLeave", GameTooltip_Hide)
end

-- Footer checkbox bound to a boolean in ns.db. Returns the button and its label.
local function FooterCheck(f, dbKey, text, tip)
  local db = ns.db
  local check = SafeCreate("CheckButton", nil, f, { "UICheckButtonTemplate", "OptionsCheckButtonTemplate" })
  check:SetSize(24, 24)
  local label = check.text or check.Text
  if not label then
    label = check:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
    label:SetPoint("LEFT", check, "RIGHT", 2, 1)
  end
  label:SetFontObject("GameFontNormalSmall")
  label:SetText(text)
  check:SetChecked(db[dbKey])
  check:SetScript("OnClick", function(self)
    db[dbKey] = self:GetChecked() and true or false
    UI.offset = 0
    UI:Refresh()
  end)
  Tooltip(check, text, tip)
  return check, label
end

-- Footer: recipe filters, AH loss settings, status.
function UI:BuildFooter(f)
  local db = ns.db

  local learned, learnedLabel = FooterCheck(f, "learnedOnly", L["Learned only"],
    L["Lists only recipes you know. Uncheck to add the unlearned recipes of your scanned professions."])
  learned:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 8, 3)

  local check, label = FooterCheck(f, "hideNoProfit", L["Hide unprofitable"],
    L["Hides recipes whose best profit is zero or negative. Recipes with unknown profit stay visible."])
  check:SetPoint("LEFT", learnedLabel, "RIGHT", 12, -1)

  local skillUps, skillUpsLabel = FooterCheck(f, "skillUpsOnly", L["Skill-ups only"],
    L["Lists only recipes your logged-in character knows that still give skill points (orange, yellow or green). Open the profession window to update them."])
  skillUps:SetPoint("LEFT", label, "RIGHT", 12, -1)

  -- Auction duration: cycles 2 / 8 / 24 h. Until set, follows Auctionator's default.
  local duration = SafeCreate("Button", nil, f, { "UIPanelButtonTemplate" })
  duration:SetSize(96, 20)
  duration:SetPoint("LEFT", skillUpsLabel, "RIGHT", 20, 0)
  duration:SetScript("OnClick", function()
    local list, current = ns.Prices.DURATIONS, ns.Prices:GetDuration()
    local nextIndex = 1
    for i, h in ipairs(list) do
      if h == current then nextIndex = (i % #list) + 1 end
    end
    db.auctionDuration = list[nextIndex]
    UI:Refresh()
  end)
  Tooltip(duration, L["Auction duration"],
    L["Sets the deposit: vendor sell price x 5% (2 h), 20% (8 h) or 60% (24 h). Default comes from Auctionator's default duration."])
  self.durationButton = duration

  local lostLabel = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  lostLabel:SetPoint("LEFT", duration, "RIGHT", 14, 0)
  lostLabel:SetText(L["Lost deposits per sale:"])

  local lost = SafeCreate("EditBox", nil, f, { "InputBoxTemplate" })
  lost:SetSize(36, 20)
  lost:SetPoint("LEFT", lostLabel, "RIGHT", 10, 0)
  lost:SetAutoFocus(false)
  lost:SetMaxLetters(4)
  local function Apply(box)
    local text = (box:GetText() or ""):gsub(",", ".")
    local n = tonumber(text)
    if n and n >= 0 then
      db.lostDeposits = n
      UI:Refresh()
    end
    box:SetText(tostring(ns.Prices:GetLostDeposits()))
  end
  lost:SetScript("OnEnterPressed", function(box) Apply(box) box:ClearFocus() end)
  lost:SetScript("OnEditFocusLost", Apply)
  lost:SetScript("OnEscapePressed", function(box)
    box:SetText(tostring(ns.Prices:GetLostDeposits()))
    box:ClearFocus()
  end)
  Tooltip(lost, L["Lost deposits per sale"],
    L["How many auctions expire (losing their deposit) per successful sale. 0 = always sells on the first post, 1 = one failed post per sale."])
  self.lostEdit = lost

  local status = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  status:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -12, 9)
  status:SetJustifyH("RIGHT")
  self.status = status
end

local function CreateHeader(parent, col)
  local b = CreateFrame("Button", nil, parent)
  b:SetSize(col.width, 24)
  local tex = "Interface\\FriendsFrame\\WhoFrame-ColumnTabs"
  local left = b:CreateTexture(nil, "BACKGROUND")
  left:SetTexture(tex)
  left:SetTexCoord(0, 0.078125, 0, 0.75)
  left:SetSize(5, 24)
  left:SetPoint("TOPLEFT")
  local right = b:CreateTexture(nil, "BACKGROUND")
  right:SetTexture(tex)
  right:SetTexCoord(0.90625, 0.96875, 0, 0.75)
  right:SetSize(4, 24)
  right:SetPoint("TOPRIGHT")
  local mid = b:CreateTexture(nil, "BACKGROUND")
  mid:SetTexture(tex)
  mid:SetTexCoord(0.078125, 0.90625, 0, 0.75)
  mid:SetPoint("TOPLEFT", left, "TOPRIGHT")
  mid:SetPoint("BOTTOMRIGHT", right, "BOTTOMLEFT")

  local fs = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  -- Bounded width: long (translated) labels truncate instead of spilling into the next column.
  fs:SetWidth(math.max(1, col.width - 24))
  fs:SetWordWrap(false)
  fs:SetJustifyH(col.justify == "LEFT" and "LEFT" or "RIGHT")
  local arrow = b:CreateTexture(nil, "OVERLAY")
  arrow:SetTexture("Interface\\Buttons\\UI-SortArrow")
  arrow:SetSize(9, 8)
  if col.justify == "LEFT" then
    fs:SetPoint("LEFT", b, "LEFT", 8, 0)
    arrow:SetPoint("LEFT", fs, "RIGHT", 3, -1)
  else
    arrow:SetPoint("RIGHT", b, "RIGHT", -6, 0)
    fs:SetPoint("RIGHT", arrow, "LEFT", -3, 0)
  end
  fs:SetText(col.label)
  arrow:Hide()
  b.arrow = arrow
  if not col.nosort then
    b:SetHighlightTexture("Interface\\PaperDollInfoFrame\\UI-Character-Tab-Highlight", "ADD")
    b:SetScript("OnClick", function() UI:SetSort(col.key) end)
  end
  return b
end

local function CreateRow(parent, index)
  local row = CreateFrame("Button", nil, parent)
  row:SetSize(LIST_WIDTH, ROW_HEIGHT)
  row:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -(index - 1) * ROW_HEIGHT)
  row:RegisterForClicks("LeftButtonUp")

  local stripe = row:CreateTexture(nil, "BACKGROUND")
  stripe:SetAllPoints()
  stripe:SetColorTexture(1, 1, 1, (index % 2 == 0) and 0.04 or 0)
  row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")

  row.cells = {}
  local x = 0
  for _, col in ipairs(COLUMNS) do
    if col.key == "name" then
      local icon = row:CreateTexture(nil, "ARTWORK")
      icon:SetSize(18, 18)
      icon:SetPoint("LEFT", row, "LEFT", x + 4, 0)
      row.icon = icon
      local chevron = row:CreateTexture(nil, "ARTWORK")
      chevron:SetTexture(CHEVRON_TEXTURE)
      chevron:SetTexCoord(1, 0, 0, 0, 1, 1, 0, 1) -- rotate 90° CCW: right-pointing arrow points up
      chevron:SetSize(CHEVRON_SIZE, CHEVRON_SIZE)
      chevron:SetPoint("LEFT", icon, "RIGHT", 3, 0)
      if chevron.SetDesaturated then chevron:SetDesaturated(true) end -- so the tint shows true colour
      chevron:Hide()
      row.chevron = chevron
      row.nameWidth = col.width - 32
      local fs = row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
      fs:SetPoint("LEFT", icon, "RIGHT", 5, 0)
      fs:SetWidth(row.nameWidth)
      fs:SetJustifyH("LEFT")
      fs:SetWordWrap(false)
      row.cells.name = fs
    elseif col.key == "best" then
      -- Sale location left-aligned, amount right-aligned: both line up across rows.
      local tag = row:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
      tag:SetPoint("LEFT", row, "LEFT", x + 8, 0)
      tag:SetJustifyH("LEFT")
      row.cells.bestTag = tag
      local fs = row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
      fs:SetPoint("RIGHT", row, "LEFT", x + col.width - 8, 0)
      fs:SetJustifyH("RIGHT")
      fs:SetWordWrap(false)
      row.cells.best = fs
    elseif col.key == "open" then
      local btn = CreateFrame("Button", nil, row)
      btn:SetSize(20, 20)
      btn:SetPoint("CENTER", row, "LEFT", x + col.width / 2, 0)
      btn:SetNormalTexture("Interface\\Buttons\\UI-SpellbookIcon-NextPage-Up")
      btn:SetPushedTexture("Interface\\Buttons\\UI-SpellbookIcon-NextPage-Down")
      btn:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
      btn:SetScript("OnClick", function()
        if row.data then ns.Scanner:OpenRecipe(row.data.profession, row.data.recipe) end
      end)
      btn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine(L["Open recipe in the profession window"], 1, 1, 1)
        GameTooltip:Show()
      end)
      btn:SetScript("OnLeave", GameTooltip_Hide)
      row.openButton = btn
    else
      local fs = row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
      if col.justify == "LEFT" then
        fs:SetPoint("LEFT", row, "LEFT", x + 8, 0)
        fs:SetJustifyH("LEFT")
      else
        fs:SetPoint("RIGHT", row, "LEFT", x + col.width - 8, 0)
        fs:SetJustifyH("RIGHT")
      end
      fs:SetWidth(col.width - 10)
      fs:SetWordWrap(false)
      row.cells[col.key] = fs
    end
    x = x + col.width
  end

  -- Shift-click links the crafted item; a plain click toggles the detail panel.
  row:SetScript("OnClick", function(self)
    if not self.data then return end
    if IsModifiedClick and IsModifiedClick("CHATLINK") then
      local link = self.data.recipe.outputLink
      if link and ChatEdit_InsertLink then ChatEdit_InsertLink(link) end
      return
    end
    if IsModifierKeyDown and IsModifierKeyDown() then return end
    ns.Detail:Toggle(self.data)
  end)
  row:SetScript("OnEnter", function(self) UI:ShowRowTooltip(self) end)
  row:SetScript("OnLeave", GameTooltip_Hide)
  return row
end

function UI:BuildTable(inset)
  local x = 8
  for _, col in ipairs(COLUMNS) do
    local h = CreateHeader(inset, col)
    h:SetPoint("TOPLEFT", inset, "TOPLEFT", x, -5)
    self.headers[col.key] = h
    x = x + col.width
  end

  local list = CreateFrame("Frame", nil, inset)
  list:SetSize(LIST_WIDTH, NUM_ROWS * ROW_HEIGHT)
  list:SetPoint("TOPLEFT", inset, "TOPLEFT", 8, -30)
  list:EnableMouseWheel(true)
  for i = 1, NUM_ROWS do self.rowFrames[i] = CreateRow(list, i) end

  local empty = list:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  empty:SetPoint("CENTER")
  empty:SetWidth(LIST_WIDTH - 80)
  self.emptyText = empty

  local bar = CreateFrame("Slider", nil, inset)
  bar:SetOrientation("VERTICAL")
  bar:SetWidth(14)
  bar:SetPoint("TOPLEFT", list, "TOPRIGHT", 4, 0)
  bar:SetPoint("BOTTOMLEFT", list, "BOTTOMRIGHT", 4, 0)
  local track = bar:CreateTexture(nil, "BACKGROUND")
  track:SetAllPoints()
  track:SetColorTexture(0, 0, 0, 0.35)
  bar:SetThumbTexture("Interface\\Buttons\\UI-ScrollBar-Knob")
  local thumb = bar:GetThumbTexture()
  if thumb then thumb:SetSize(18, 24) end
  bar:SetMinMaxValues(0, 0)
  bar:SetValueStep(1)
  if bar.SetObeyStepOnDrag then bar:SetObeyStepOnDrag(true) end
  bar:SetValue(0)
  bar:SetScript("OnValueChanged", function(_, value)
    local v = math.floor(value + 0.5)
    if v ~= UI.offset then
      UI.offset = v
      UI:RenderRows()
    end
  end)
  self.scrollBar = bar

  list:SetScript("OnMouseWheel", function(_, delta)
    bar:SetValue(bar:GetValue() - delta * 3)
  end)
end

-- Tabs -------------------------------------------------------------------------

function UI:CreateTab(index)
  local f = self.frame
  local tab, tmpl = SafeCreate("Button", "ForeverCraftProfitFrameTab" .. index, f,
    { "PanelTabButtonTemplate", "CharacterFrameTabButtonTemplate", "UIPanelButtonTemplate" })
  tab:SetID(index)
  tab.isPanelTab = (tmpl ~= "UIPanelButtonTemplate")
  if index == 1 then
    tab:SetPoint("TOPLEFT", f, "BOTTOMLEFT", 11, 2)
  else
    local gap = (tab.LeftActive and 3) or -15
    if not tab.isPanelTab then gap = 4 end
    tab:SetPoint("LEFT", self.tabs[index - 1], "RIGHT", gap, 0)
  end
  tab:SetScript("OnClick", function(t)
    UI.profession = t.profession
    UI.offset = 0
    UI:Refresh()
  end)
  self.tabs[index] = tab
  return tab
end

function UI:UpdateTabs()
  local f = self.frame
  local current = 1
  local entries = { { label = L["All"] } }
  local professions = self.view
  for _, name in ipairs(ns.Scanner:GetScannedProfessionNames(professions)) do
    local prof = professions[name]
    local label = name
    if prof.skill then
      label = prof.max and string.format("%s |cff808080(%d/%d)|r", name, prof.skill, prof.max)
        or string.format("%s |cff808080(%d)|r", name, prof.skill)
    end
    table.insert(entries, { label = label, profession = name })
    if name == self.profession then current = #entries end
  end
  if current == 1 then self.profession = nil end

  for i, entry in ipairs(entries) do
    local tab = self.tabs[i] or self:CreateTab(i)
    tab:SetText(entry.label)
    tab.profession = entry.profession
    if tab.isPanelTab and PanelTemplates_TabResize then
      pcall(PanelTemplates_TabResize, tab, 0)
    elseif not tab.isPanelTab then
      tab:SetWidth((tab:GetFontString() and tab:GetFontString():GetStringWidth() or 60) + 24)
    end
    tab:Show()
  end
  for i = #entries + 1, #self.tabs do self.tabs[i]:Hide() end

  f.Tabs = {}
  for i = 1, #entries do f.Tabs[i] = self.tabs[i] end
  f.numTabs = #entries
  if PanelTemplates_SetNumTabs then pcall(PanelTemplates_SetNumTabs, f, #entries) end
  if PanelTemplates_SetTab then pcall(PanelTemplates_SetTab, f, current) end
end

-- Data -------------------------------------------------------------------------

function UI:SetSort(key)
  local db = ns.db
  if db.sortKey == key then
    db.sortAsc = not db.sortAsc
  else
    db.sortKey = key
    db.sortAsc = (key == "name" or key == "source") -- text ascending, numbers descending
  end
  self:Refresh()
end

-- Evaluates a recipe and adds it as a row unless filtered out.
function UI:AddRow(rec, profName, prof, entry)
  local search = self.searchText or ""
  if search ~= "" and not (rec.name or ""):lower():find(search, 1, true) then return end
  local row = ns.Prices:Evaluate(rec)
  if ns.db.hideNoProfit and row.best and row.best <= 0 then return end
  row.profession = profName
  row.profSkill = prof.skill
  row.unlearned = rec.unlearned
  -- Logged-in character's own recipe: open button and cooldown apply only to these rows.
  local own = not rec.unlearned and self.ownProfs[profName]
  row.own = own and own.recipes and own.recipes[rec.id] or nil
  row.knownBy = prof.knownBy and prof.knownBy[rec.id]
  if ns.db.skillUpsOnly and not (row.own and SkillUpColor(row.own.difficulty)) then return end
  if entry then
    row.skill = entry.skill
    row.src = entry.src
    row.srcItem = entry.item
    row.source = SourceLabel(entry.src)
  end
  table.insert(self.rows, row)
end

function UI:BuildRows()
  wipe(self.rows)
  local showUnlearned = not ns.db.learnedOnly
  self.ownProfs = ns.GetChar().professions
  for profName, prof in pairs(self.view) do
    if prof.recipes and (not self.profession or self.profession == profName) then
      local match = ns.Scanner:MatchCatalog(profName, prof)
      for _, rec in pairs(prof.recipes) do
        self:AddRow(rec, profName, prof, match.learned[rec.id])
      end
      if showUnlearned then
        for _, spellID in ipairs(match.unlearned) do
          local rec = ns.Scanner:GetCatalogRecipe(spellID)
          if rec then self:AddRow(rec, profName, prof, ns.RecipeData.recipes[spellID]) end
        end
      end
    end
  end

  -- Unknown values ("?") always sort last, in either direction.
  local key, asc = ns.db.sortKey, ns.db.sortAsc
  table.sort(self.rows, function(a, b)
    local va, vb
    if key == "name" then
      va, vb = (a.name or ""):lower(), (b.name or ""):lower()
    elseif key == "source" then
      va, vb = a.source and a.source:lower(), b.source and b.source:lower()
    else
      va, vb = a[key], b[key]
    end
    if va == vb then
      if a.name ~= b.name then return (a.name or "") < (b.name or "") end
      return tostring(a.key) < tostring(b.key)
    end
    if va == nil then return false end
    if vb == nil then return true end
    if asc then return va < vb end
    return va > vb
  end)
end

function UI:Refresh()
  if not self.frame or not self.frame:IsShown() then return end
  self.view = self:SelectedProfessions()
  self:UpdateSelector()
  self:UpdateTabs()
  self:BuildRows()
  local maxOffset = math.max(0, #self.rows - NUM_ROWS)
  if self.offset > maxOffset then self.offset = maxOffset end
  self.scrollBar:SetMinMaxValues(0, maxOffset)
  self.scrollBar:SetValue(self.offset)
  if maxOffset == 0 then self.scrollBar:Hide() else self.scrollBar:Show() end
  self:RenderRows()
  self:UpdateHeaders()
  self:UpdateStatus()
  self:UpdateFooter()
  ns.Detail:Refresh()
end

function UI:UpdateFooter()
  self.durationButton:SetText(string.format(L["Duration: %d h"], ns.Prices:GetDuration()))
  if not self.lostEdit:HasFocus() then self.lostEdit:SetText(tostring(ns.Prices:GetLostDeposits())) end
end

function UI:UpdateHeaders()
  for key, h in pairs(self.headers) do
    if key == ns.db.sortKey then
      h.arrow:Show()
      if ns.db.sortAsc then h.arrow:SetTexCoord(0, 0.5625, 1, 0) else h.arrow:SetTexCoord(0, 0.5625, 0, 1) end
    else
      h.arrow:Hide()
    end
  end
end

function UI:RenderRows()
  for i = 1, NUM_ROWS do
    local row = self.rowFrames[i]
    local data = self.rows[self.offset + i]
    row.data = data
    if data then
      row.icon:SetTexture(data.icon or 134400)
      local name = data.name
      if data.qty and data.qty ~= 1 then name = name .. string.format(" |cff808080x%g|r", data.qty) end
      local c = row.cells
      -- Chevron from the logged-in character's recipe only; the name shifts only when it shows.
      local r, g, b = SkillUpColor(data.own and data.own.difficulty)
      c.name:ClearAllPoints()
      if r then
        row.chevron:SetVertexColor(r, g, b)
        row.chevron:Show()
        c.name:SetPoint("LEFT", row.chevron, "RIGHT", 2, 0)
        c.name:SetWidth(row.nameWidth - CHEVRON_SIZE - 2)
      else
        row.chevron:Hide()
        c.name:SetPoint("LEFT", row.icon, "RIGHT", 5, 0)
        c.name:SetWidth(row.nameWidth)
      end
      local cd = data.own and ns.Scanner:GetCooldownRemaining(data.own)
      if cd then
        c.name:SetText(name .. "  |cffff8080" .. ns.FormatDuration(cd) .. "|r")
        c.name:SetTextColor(1, 0.3, 0.3)
      elseif data.unlearned then
        c.name:SetText(name)
        c.name:SetTextColor(0.5, 0.5, 0.5)
      else
        c.name:SetText(name)
        c.name:SetTextColor(1, 1, 1)
      end
      if data.own then row.openButton:Show() else row.openButton:Hide() end

      c.skill:SetText(data.skill and tostring(data.skill) or "")
      if data.unlearned and data.skill and data.profSkill and data.skill > data.profSkill then
        c.skill:SetTextColor(1, 0.3, 0.3)
      else
        c.skill:SetTextColor(1, 1, 1)
      end
      c.source:SetText(data.source or "")
      c.source:SetTextColor(0.8, 0.8, 0.8)

      c.cost:SetText(ns.FormatMoney(data.cost) .. (data.costComplete and "" or "|cffff5050*|r"))
      if data.costComplete then c.cost:SetTextColor(1, 1, 1) else c.cost:SetTextColor(0.6, 0.6, 0.6) end

      c.ahProfit:SetText(Money(data.ahProfit))
      SetSignedColor(c.ahProfit, data.ahProfit)
      c.vendorProfit:SetText(Money(data.vendorProfit))
      SetSignedColor(c.vendorProfit, data.vendorProfit)

      if data.best then
        c.bestTag:SetText(SourceTag(data.bestSource))
        c.best:SetText(ns.FormatMoney(data.best))
      else
        c.bestTag:SetText("")
        c.best:SetText("?")
      end
      SetSignedColor(c.best, data.best)
      c.roi:SetText(data.roi and string.format("%.0f%%", data.roi) or "--")
      SetSignedColor(c.roi, data.roi)
      row:Show()
    else
      row:Hide()
    end
  end

  if #self.rows == 0 then
    if #ns.Scanner:GetScannedProfessionNames(self.view) > 0 then
      self.emptyText:SetText(L["No recipe matches the filters."])
    else
      self.emptyText:SetText(L["Open each profession window once. The addon then lists its recipes, learned and unlearned."])
    end
    self.emptyText:Show()
  else
    self.emptyText:Hide()
  end
end

function UI:ShowRowTooltip(row)
  local data = row.data
  if not data then return end
  GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
  GameTooltip:AddLine(data.name, 1, 0.82, 0)
  GameTooltip:AddLine(data.profession, 0.7, 0.7, 0.7)
  if data.unlearned then
    GameTooltip:AddLine(L["Not learned"], 1, 0.3, 0.3)
    local from = data.src == "item" and data.srcItem and ns.ItemName(data.srcItem) or data.source or "?"
    if data.skill then
      GameTooltip:AddLine(string.format(L["Learnable at %d (%s)"], data.skill, from), 0.8, 0.8, 0.8)
    else
      GameTooltip:AddLine(string.format(L["Learnable from %s"], from), 0.8, 0.8, 0.8)
    end
  end
  local difficulty = data.own and data.own.difficulty
  local sr, sg, sb = SkillUpColor(difficulty)
  if sr then
    GameTooltip:AddLine(string.format(L["Skill-up: %s"], SKILLUP_LABELS[difficulty]), sr, sg, sb)
  end
  if data.knownBy then
    GameTooltip:AddLine(string.format(L["Known by: %s"], table.concat(data.knownBy, ", ")), 0.7, 0.85, 1, true)
  end
  local cd = data.own and ns.Scanner:GetCooldownRemaining(data.own)
  if cd then
    GameTooltip:AddLine(string.format(L["Cooldown: %s"], ns.FormatDuration(cd)), 1, 0.3, 0.3)
  end
  if data.qty and data.qty ~= 1 then
    GameTooltip:AddLine(string.format(L["Makes %g per craft (average)."], data.qty), 0.7, 0.7, 0.7)
  end
  GameTooltip:AddLine(" ")
  for _, r in ipairs(data.reagents) do
    local left = string.format("%dx %s", r.count, ns.ItemName(r.itemID))
    if r.total then
      GameTooltip:AddDoubleLine(left, ns.FormatMoney(r.total) .. " |cff808080(" .. SourceTag(r.source) .. ")|r", 1, 1, 1, 1, 1, 1)
    else
      GameTooltip:AddDoubleLine(left, L["no price"], 1, 1, 1, 1, 0.3, 0.3)
    end
  end
  GameTooltip:AddDoubleLine(L["Crafting cost"], ns.FormatMoney(data.cost), 1, 0.82, 0, 1, 1, 1)

  GameTooltip:AddLine(" ")
  GameTooltip:AddDoubleLine(L["Sale price (AH)"], Money(data.ahSell), 1, 0.82, 0, 1, 1, 1)
  if data.ahSell then
    GameTooltip:AddDoubleLine(string.format(L["AH cut (%d%%)"], ns.Prices.AH_CUT * 100), ns.FormatMoney(-data.ahCut), 0.8, 0.8, 0.8, 1, 1, 1)
    GameTooltip:AddDoubleLine(string.format(L["Lost deposit (%d h, %s per sale)"], ns.Prices:GetDuration(), tostring(ns.Prices:GetLostDeposits())),
      ns.FormatMoney(-data.lostDeposit), 0.8, 0.8, 0.8, 1, 1, 1)
    GameTooltip:AddDoubleLine(L["AH fees"], ns.FormatMoney(-data.fees), 1, 0.82, 0, 1, 1, 1)
  end
  GameTooltip:AddDoubleLine(L["AH profit"], Money(data.ahProfit), 1, 0.82, 0, 1, 1, 1)
  GameTooltip:AddLine(" ")
  GameTooltip:AddDoubleLine(L["Vendor value"], Money(data.vendorSell), 1, 0.82, 0, 1, 1, 1)
  GameTooltip:AddDoubleLine(L["Vendor profit"], Money(data.vendorProfit), 1, 0.82, 0, 1, 1, 1)
  if not data.costComplete then
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine(L["A reagent has no price, so profit is unknown."], 1, 0.3, 0.3, true)
  end
  GameTooltip:Show()
end

function UI:UpdateStatus()
  if not ns.Prices:IsReady() then
    self.status:SetText("|cffff5050" .. L["Auctionator not ready"] .. "|r")
    return
  end
  local last = ns.Prices:LastScanTime()
  local scanText = last and (L["Last full scan:"] .. " " .. ns.FormatAge(time() - last)) or L["No full scan yet"]
  self.status:SetText(string.format("%s   |cff808080%d %s|r", scanText, #self.rows, L["recipes"]))
end
