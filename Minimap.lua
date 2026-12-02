-- Minimap: LibDataBroker launcher shown as a minimap button by LibDBIcon.
local ADDON, ns = ...
local L = ns.L

local Minimap = {}
ns.Minimap = Minimap

function Minimap:Init()
  local ldb = LibStub and LibStub("LibDataBroker-1.1", true)
  local icon = LibStub and LibStub("LibDBIcon-1.0", true)
  if not ldb or not icon then return end

  local launcher = ldb:NewDataObject("ForeverCraftProfit", {
    type = "launcher",
    label = "Forever Craft Profit",
    icon = "Interface\\Icons\\INV_Misc_Coin_02",
    OnClick = function(_, button)
      if button == "LeftButton" then ns.UI:Toggle() end
    end,
    OnTooltipShow = function(tt)
      tt:AddLine("Forever Craft Profit")
      tt:AddLine(L["Left-click: open or close"], 1, 1, 1)
      tt:AddLine(L["Drag: move button"], 1, 1, 1)
    end,
  })
  icon:Register("ForeverCraftProfit", launcher, ns.db.minimap)
end
