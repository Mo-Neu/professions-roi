-- Scanner: the character's professions and learned recipes.
-- The game exposes recipes only while a profession window is open, so each
-- profession is read on open and its cache replaced. Only recipes that create
-- an item are kept: anything else can't be sold.
local ADDON, ns = ...
local L = ns.L

local Scanner = {}
ns.Scanner = Scanner

local function HasModernAPI()
  return C_TradeSkillUI
    and type(C_TradeSkillUI.GetAllRecipeIDs) == "function"
    and type(C_TradeSkillUI.GetRecipeInfo) == "function"
    and type(C_TradeSkillUI.GetRecipeSchematic) == "function"
end

-- Known professions -------------------------------------------------------

-- Returns { {name=, skill=, max=} }
function Scanner:GetKnownProfessions()
  local list = {}
  if GetProfessions and GetProfessionInfo then
    local indexes = { GetProfessions() }
    for i = 1, 6 do
      local index = indexes[i]
      if index then
        local name, _, skill, max = GetProfessionInfo(index)
        if name then table.insert(list, { name = name, skill = skill, max = max }) end
      end
    end
  elseif GetNumSkillLines and GetSkillLineInfo then
    local section
    for i = 1, GetNumSkillLines() do
      local name, isHeader, _, skill, _, _, max = GetSkillLineInfo(i)
      if isHeader then
        section = name
      elseif section == TRADE_SKILLS or section == SECONDARY_SKILLS then
        table.insert(list, { name = name, skill = skill, max = max })
      end
    end
  end
  return list
end

-- Syncs the profession list; drops unlearned professions.
-- allowEmpty: an empty list clears all professions. Not at login, where the list may not be loaded yet.
function Scanner:UpdateProfessions(allowEmpty)
  local known = self:GetKnownProfessions()
  if #known == 0 and not allowEmpty then return end
  local char = ns.GetChar()
  local seen = {}
  for _, p in ipairs(known) do
    seen[p.name] = true
    local prof = char.professions[p.name] or { name = p.name }
    char.professions[p.name] = prof
    prof.skill = p.skill or prof.skill
    prof.max = p.max or prof.max
  end
  for name in pairs(char.professions) do
    if not seen[name] then char.professions[name] = nil end
  end
  ns.UI:OnDataChanged()
end

-- Sorted names of professions that have been scanned at least once.
-- professions: defaults to the logged-in character's.
function Scanner:GetScannedProfessionNames(professions)
  local names = {}
  for name, prof in pairs(professions or ns.GetChar().professions) do
    if prof.recipes then table.insert(names, name) end
  end
  table.sort(names)
  return names
end

-- Difficulty -----------------------------------------------------------------
-- Stored as the classic API's names; unknown values stay nil.

local DIFFICULTIES = { optimal = true, medium = true, easy = true, trivial = true }
local MODERN_DIFFICULTY = { [0] = "optimal", [1] = "medium", [2] = "easy", [3] = "trivial" }

local function ClassicDifficulty(kind)
  if DIFFICULTIES[kind] then return kind end
  return nil
end

-- Enum.TradeskillRelativeDifficulty when present, else 0..3.
local function ModernDifficulty(value)
  if value == nil then return nil end
  local enum = Enum and Enum.TradeskillRelativeDifficulty
  if enum then
    if value == enum.Optimal then return "optimal" end
    if value == enum.Medium then return "medium" end
    if value == enum.Easy then return "easy" end
    if value == enum.Trivial then return "trivial" end
    return nil
  end
  return MODERN_DIFFICULTY[value]
end

-- Trade skill window --------------------------------------------------------

local function TradeSkillName()
  if C_TradeSkillUI then
    if C_TradeSkillUI.GetBaseProfessionInfo then
      local info = C_TradeSkillUI.GetBaseProfessionInfo()
      if info and info.professionName and info.professionName ~= "" then
        return info.professionName, info.skillLevel, info.maxSkillLevel
      end
    end
    if C_TradeSkillUI.GetTradeSkillLine then
      local _, name, rank, maxRank = C_TradeSkillUI.GetTradeSkillLine()
      if name and name ~= "" and name ~= "UNKNOWN" then return name, rank, maxRank end
    end
  end
  if GetTradeSkillLine then
    local name, rank, maxRank = GetTradeSkillLine()
    if name and name ~= "" and name ~= "UNKNOWN" then return name, rank, maxRank end
  end
  return nil
end

-- True if the window shows someone else's or an NPC's recipes.
local function IsForeignTradeSkill()
  if C_TradeSkillUI then
    if C_TradeSkillUI.IsTradeSkillLinked and C_TradeSkillUI.IsTradeSkillLinked() then return true end
    if C_TradeSkillUI.IsTradeSkillGuild and C_TradeSkillUI.IsTradeSkillGuild() then return true end
    if C_TradeSkillUI.IsNPCCrafting and C_TradeSkillUI.IsNPCCrafting() then return true end
  end
  if IsTradeSkillLinked and IsTradeSkillLinked() then return true end
  return false
end

local function ScanModern(profName)
  local recipes, seen = {}, 0
  local BASIC = Enum and Enum.CraftingReagentType and Enum.CraftingReagentType.Basic
  for _, recipeID in ipairs(C_TradeSkillUI.GetAllRecipeIDs() or {}) do
    local info = C_TradeSkillUI.GetRecipeInfo(recipeID)
    if info and info.learned and not info.isDummyRecipe and not info.isGatheringRecipe then
      seen = seen + 1
      local ok, schematic = pcall(C_TradeSkillUI.GetRecipeSchematic, recipeID, false)
      if ok and schematic then
        local rec = {
          id = recipeID,
          name = info.name or schematic.name,
          icon = info.icon,
          outputID = schematic.outputItemID,
          qtyMin = schematic.quantityMin or 1,
          qtyMax = schematic.quantityMax or schematic.quantityMin or 1,
          reagents = {},
          spellID = recipeID,
          difficulty = ModernDifficulty(info.relativeDifficulty),
        }
        if C_TradeSkillUI.GetRecipeCooldown then
          local ok2, cd = pcall(C_TradeSkillUI.GetRecipeCooldown, recipeID)
          if ok2 and cd and cd > 0 then rec.cooldownEnds = time() + cd end
        end
        if C_TradeSkillUI.GetRecipeItemLink then
          local link = C_TradeSkillUI.GetRecipeItemLink(recipeID)
          if link and link:find("|Hitem:") then
            rec.outputLink = link
            rec.outputID = rec.outputID or ns.ItemIDFromLink(link)
          end
        end
        for _, slot in ipairs(schematic.reagentSlotSchematics or {}) do
          local isBasic
          if BASIC ~= nil then isBasic = (slot.reagentType == BASIC) else isBasic = slot.required end
          local reagent = slot.reagents and slot.reagents[1]
          if isBasic and reagent and reagent.itemID then
            table.insert(rec.reagents, { itemID = reagent.itemID, count = slot.quantityRequired or 1 })
          end
        end
        if rec.outputID then recipes[recipeID] = rec end
      end
    end
  end
  return recipes, seen
end

local function ScanClassicTradeSkill(profName)
  if not (GetNumTradeSkills and GetTradeSkillInfo) then return nil, 0 end
  -- Collapsed categories hide their recipes; expand all so the replace is complete.
  -- Only when needed: expanding fires TRADE_SKILL_UPDATE, which rescans.
  if ExpandTradeSkillSubClass then
    for i = 1, GetNumTradeSkills() do
      local _, kind, _, isExpanded = GetTradeSkillInfo(i)
      if kind == "header" and not isExpanded then
        pcall(ExpandTradeSkillSubClass, 0)
        break
      end
    end
  end
  local recipes, seen = {}, 0
  for i = 1, GetNumTradeSkills() do
    local name, kind = GetTradeSkillInfo(i)
    if name and kind ~= "header" and kind ~= "subheader" then
      seen = seen + 1
      local link = GetTradeSkillItemLink and GetTradeSkillItemLink(i)
      local outputID = ns.ItemIDFromLink(link)
      if outputID then
        local minMade, maxMade = 1, 1
        if GetTradeSkillNumMade then minMade, maxMade = GetTradeSkillNumMade(i) end
        local id = profName .. ":" .. name
        local rec = {
          id = id,
          name = name,
          icon = GetTradeSkillIcon and GetTradeSkillIcon(i),
          outputID = outputID,
          outputLink = link,
          qtyMin = minMade or 1,
          qtyMax = maxMade or minMade or 1,
          reagents = {},
          difficulty = ClassicDifficulty(kind),
        }
        local recipeLink = GetTradeSkillRecipeLink and GetTradeSkillRecipeLink(i)
        rec.spellID = recipeLink and tonumber(recipeLink:match("enchant:(%d+)"))
        local cd = GetTradeSkillCooldown and GetTradeSkillCooldown(i)
        if cd and cd > 0 then rec.cooldownEnds = time() + cd end
        for r = 1, (GetTradeSkillNumReagents and GetTradeSkillNumReagents(i) or 0) do
          local _, _, count = GetTradeSkillReagentInfo(i, r)
          local itemID = ns.ItemIDFromLink(GetTradeSkillReagentItemLink and GetTradeSkillReagentItemLink(i, r))
          if itemID then table.insert(rec.reagents, { itemID = itemID, count = count or 1 }) end
        end
        recipes[id] = rec
      end
    end
  end
  return recipes, seen
end

-- Craft window (classic Enchanting) ------------------------------------------

local function CraftName()
  if not GetCraftDisplaySkillLine then return nil end
  local name, rank, maxRank = GetCraftDisplaySkillLine()
  if name and name ~= "" then return name, rank, maxRank end
  return nil
end

local function ScanCraft(profName)
  if not (GetNumCrafts and GetCraftInfo) then return nil, 0 end
  if ExpandCraftSkillLine then
    for i = 1, GetNumCrafts() do
      local _, _, kind, _, isExpanded = GetCraftInfo(i)
      if kind == "header" and not isExpanded then
        pcall(ExpandCraftSkillLine, 0)
        break
      end
    end
  end
  local recipes, seen = {}, 0
  for i = 1, GetNumCrafts() do
    local name, _, kind = GetCraftInfo(i)
    if name and kind ~= "header" then
      seen = seen + 1
      -- Enchants return a spell link; only item results (rods, oils, wands) are kept.
      local link = GetCraftItemLink and GetCraftItemLink(i)
      local outputID = link and link:find("|Hitem:") and ns.ItemIDFromLink(link)
      if outputID then
        local id = profName .. ":" .. name
        local rec = {
          id = id,
          name = name,
          icon = GetCraftIcon and GetCraftIcon(i),
          outputID = outputID,
          outputLink = link,
          qtyMin = 1,
          qtyMax = 1,
          reagents = {},
          difficulty = ClassicDifficulty(kind),
        }
        for r = 1, (GetCraftNumReagents and GetCraftNumReagents(i) or 0) do
          local _, _, count = GetCraftReagentInfo(i, r)
          local itemID = ns.ItemIDFromLink(GetCraftReagentItemLink and GetCraftReagentItemLink(i, r))
          if itemID then table.insert(rec.reagents, { itemID = itemID, count = count or 1 }) end
        end
        recipes[id] = rec
      end
    end
  end
  return recipes, seen
end

-- Store -------------------------------------------------------------------------

local function Store(profName, recipes, seen, skill, max)
  -- An empty list usually means the window was not ready yet; keep the old cache.
  if not recipes or seen == 0 then return end
  local char = ns.GetChar()
  local prof = char.professions[profName] or { name = profName }
  char.professions[profName] = prof
  prof.recipes = recipes
  prof.scanned = time()
  prof.skill = skill or prof.skill
  prof.max = max or prof.max
  ns.UI:OnDataChanged()
end

function Scanner:ScanTradeSkill()
  if IsForeignTradeSkill() then return end
  if C_TradeSkillUI and C_TradeSkillUI.IsTradeSkillReady and not C_TradeSkillUI.IsTradeSkillReady() then return end
  local profName, skill, max = TradeSkillName()
  if not profName then return end
  local recipes, seen
  if HasModernAPI() then recipes, seen = ScanModern(profName) else recipes, seen = ScanClassicTradeSkill(profName) end
  Store(profName, recipes, seen, skill, max)
end

function Scanner:ScanCraft()
  local profName, skill, max = CraftName()
  if not profName then return end
  local recipes, seen = ScanCraft(profName)
  Store(profName, recipes, seen, skill, max)
end

-- Re-reads whatever profession window is open.
function Scanner:ScanOpen()
  self:ScanTradeSkill()
  self:ScanCraft()
end

-- Recipe catalog ------------------------------------------------------------------
-- Matches scanned professions against ns.RecipeData (Data/Recipes.lua) to find
-- learned catalog recipes and the unlearned rest.

local byName, byLine
local matchCache = setmetatable({}, { __mode = "k" }) -- keyed by prof.recipes (replaced on each scan)
local recipeCache = {}                                 -- spellID -> recipe-shaped table

-- Localized profession name -> skillLineID, and skillLineID -> sorted spell IDs.
local function CatalogIndex()
  if byName then return byName, byLine end
  byName, byLine = {}, {}
  local data = ns.RecipeData
  if not data then return byName, byLine end
  local locale = GetLocale()
  for id, names in pairs(data.professions) do
    if names[locale] then byName[names[locale]] = id end
    if names.enUS and not byName[names.enUS] then byName[names.enUS] = id end
  end
  for spellID, entry in pairs(data.recipes) do
    local list = byLine[entry.p]
    if not list then list = {} byLine[entry.p] = list end
    table.insert(list, spellID)
  end
  for _, list in pairs(byLine) do table.sort(list) end
  return byName, byLine
end

-- Skill line of a scanned profession: by name, else from any learned recipe in the catalog.
function Scanner:GetSkillLine(profName, prof)
  local names = CatalogIndex()
  if names[profName] then return names[profName] end
  local recipes = ns.RecipeData and ns.RecipeData.recipes
  if not (recipes and prof and prof.recipes) then return nil end
  for _, rec in pairs(prof.recipes) do
    local entry = rec.spellID and recipes[rec.spellID]
    if entry then return entry.p end
  end
  return nil
end

-- Matches a scanned profession to the catalog. Returns
--   learned   : [rec.id] = catalog entry, for scanned recipes found in the catalog
--   unlearned : array of catalog spell IDs not learned
-- Learned = same spell ID, or same output item when the scan has no spell ID (craft window).
function Scanner:MatchCatalog(profName, prof)
  local empty = { learned = {}, unlearned = {} }
  local data = ns.RecipeData
  if not (data and prof and prof.recipes) then return empty end
  local cached = matchCache[prof.recipes]
  if cached then return cached end

  local _, lines = CatalogIndex()
  local result = { learned = {}, unlearned = {} }
  local learnedSpells, byOutput = {}, {}
  for _, rec in pairs(prof.recipes) do
    local entry = rec.spellID and data.recipes[rec.spellID]
    if entry then
      result.learned[rec.id] = entry
      learnedSpells[rec.spellID] = true
    elseif not rec.spellID and rec.outputID then
      byOutput[rec.outputID] = byOutput[rec.outputID] or {}
      table.insert(byOutput[rec.outputID], rec)
    end
  end

  local line = self:GetSkillLine(profName, prof)
  for _, spellID in ipairs(line and lines[line] or {}) do
    if not learnedSpells[spellID] then
      local entry = data.recipes[spellID]
      local recs = byOutput[entry.out]
      if recs then
        for _, rec in ipairs(recs) do result.learned[rec.id] = result.learned[rec.id] or entry end
      else
        table.insert(result.unlearned, spellID)
      end
    end
  end
  matchCache[prof.recipes] = result
  return result
end

local GetSpellNameFn = (C_Spell and C_Spell.GetSpellName) or GetSpellInfo

-- Recipe-shaped table for an unlearned catalog recipe (see Prices:Evaluate), cached per spell ID.
-- Name and icon are read at runtime so they follow the client language.
function Scanner:GetCatalogRecipe(spellID)
  local entry = ns.RecipeData and ns.RecipeData.recipes[spellID]
  if not entry then return nil end
  local rec = recipeCache[spellID]
  if not rec then
    rec = {
      id = spellID,
      spellID = spellID,
      outputID = entry.out,
      qtyMin = entry.qmin or 1,
      qtyMax = entry.qmax or entry.qmin or 1,
      reagents = {},
      unlearned = true,
    }
    local r = entry.r or {}
    for i = 1, #r - 1, 2 do table.insert(rec.reagents, { itemID = r[i], count = r[i + 1] }) end
    recipeCache[spellID] = rec
  end
  if not rec.name then
    local spellName = GetSpellNameFn and GetSpellNameFn(spellID)
    rec.name = spellName or ns.ItemInfo(entry.out)
  end
  if not rec.icon then
    local _, _, icon = ns.ItemInfo(entry.out)
    rec.icon = icon
  end
  return rec
end

-- Cooldowns -----------------------------------------------------------------------

-- Some clients return cooldown numbers as secret values to tainted code; comparing them errors.
local function IsSecret(v)
  return issecretvalue ~= nil and issecretvalue(v)
end

-- start, duration as plain numbers, or nil (no cooldown or values unreadable).
local function SpellCooldown(spellID)
  local start, duration
  if C_Spell and C_Spell.GetSpellCooldown then
    local info = C_Spell.GetSpellCooldown(spellID)
    if not info or info.isActive == false then return nil end
    start, duration = info.startTime, info.duration
  elseif GetSpellCooldown then
    start, duration = GetSpellCooldown(spellID)
  end
  if start == nil or duration == nil or IsSecret(start) or IsSecret(duration) then return nil end
  return start, duration
end

-- Seconds until the recipe can be crafted again, or nil if ready.
-- Live spell cooldown wins; the value saved at the last scan covers clients
-- where the recipe spell isn't known.
function Scanner:GetCooldownRemaining(rec)
  local remaining = 0
  if rec.cooldownEnds then remaining = rec.cooldownEnds - time() end
  if rec.spellID then
    local start, duration = SpellCooldown(rec.spellID)
    -- Ignore the global cooldown. pcall: last guard if a secret value slips past IsSecret.
    if start then
      local ok, left = pcall(function()
        if start > 0 and duration > 2 then return start + duration - GetTime() end
      end)
      if ok and left then remaining = math.max(remaining, left) end
    end
  end
  if remaining > 0 then return remaining end
  return nil
end

-- Open recipe ---------------------------------------------------------------------

local function ScrollTo(scrollFrame, index, rowHeight)
  if not scrollFrame or not rowHeight then return end
  local bar = scrollFrame.ScrollBar or _G[scrollFrame:GetName() .. "ScrollBar"]
  if bar then pcall(bar.SetValue, bar, (index - 1) * rowHeight) end
end

-- Selects the recipe in its open window. Returns true on success.
local function TrySelect(profName, recipeName)
  if TradeSkillFrame and TradeSkillFrame:IsShown() and TradeSkillName() == profName and GetNumTradeSkills then
    for i = 1, GetNumTradeSkills() do
      local name, kind = GetTradeSkillInfo(i)
      if name == recipeName and kind ~= "header" and kind ~= "subheader" then
        ScrollTo(TradeSkillListScrollFrame, i, TRADE_SKILL_HEIGHT)
        if TradeSkillFrame_SetSelection then TradeSkillFrame_SetSelection(i) end
        if TradeSkillFrame_Update then TradeSkillFrame_Update() end
        return true
      end
    end
  end
  if CraftFrame and CraftFrame:IsShown() and CraftName() == profName and GetNumCrafts then
    for i = 1, GetNumCrafts() do
      local name, _, kind = GetCraftInfo(i)
      if name == recipeName and kind ~= "header" then
        ScrollTo(CraftListScrollFrame, i, CRAFT_SKILL_HEIGHT)
        if CraftFrame_SetSelection then CraftFrame_SetSelection(i) end
        if CraftFrame_Update then CraftFrame_Update() end
        return true
      end
    end
  end
  return false
end

-- Opens the profession window at the recipe (modern API, as in v1).
-- Classic windows can't be opened by addons; there the recipe is selected if its window is open.
function Scanner:OpenRecipe(profName, recipe)
  if InCombatLockdown() then
    ns.Print(L["Not possible in combat."])
    return
  end
  if type(recipe.id) == "number" then
    if ProfessionsUtil and ProfessionsUtil.OpenProfessionFrameToRecipe then
      if pcall(ProfessionsUtil.OpenProfessionFrameToRecipe, recipe.id) then return end
    end
    if C_TradeSkillUI and C_TradeSkillUI.OpenRecipe then
      if pcall(C_TradeSkillUI.OpenRecipe, recipe.id) then return end
    end
  end
  if TrySelect(profName, recipe.name) then return end
  ns.Print(string.format(L["Open your %s window, then press Open again."], profName or "?"))
end

for _, event in ipairs({
  "TRADE_SKILL_SHOW", "TRADE_SKILL_LIST_UPDATE", "TRADE_SKILL_DATA_SOURCE_CHANGED", "TRADE_SKILL_UPDATE",
}) do
  ns.On(event, function() ns.Debounce("scanTrade", 0.6, function() Scanner:ScanTradeSkill() end) end)
end
for _, event in ipairs({ "CRAFT_SHOW", "CRAFT_UPDATE" }) do
  ns.On(event, function() ns.Debounce("scanCraft", 0.6, function() Scanner:ScanCraft() end) end)
end
ns.On("NEW_RECIPE_LEARNED", function() ns.Debounce("scanOpen", 0.6, function() Scanner:ScanOpen() end) end)
ns.On("SKILL_LINES_CHANGED", function()
  ns.Debounce("profs", 1, function() Scanner:UpdateProfessions() end)
end)
