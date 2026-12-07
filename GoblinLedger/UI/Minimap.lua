-- Minimap button: click to open, drag to move around the minimap.
local _, GL = ...

local btn
local function place()
  local a = math.rad(GL.db.settings.minimapAngle or 200)
  btn:SetPoint("CENTER", Minimap, "CENTER", math.cos(a) * 80, math.sin(a) * 80)
end

local function build()
  if btn or not Minimap then return end
  btn = CreateFrame("Button", "GoblinLedgerMinimapButton", Minimap)
  btn:SetSize(31, 31)
  btn:SetFrameStrata("MEDIUM")
  btn:SetFrameLevel(8)
  btn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  btn:RegisterForDrag("LeftButton")
  btn:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
  local icon = btn:CreateTexture(nil, "BACKGROUND")
  icon:SetTexture("Interface\\Icons\\INV_Misc_Coin_01")
  icon:SetSize(20, 20)
  icon:SetPoint("CENTER", 0, 1)
  local border = btn:CreateTexture(nil, "OVERLAY")
  border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
  border:SetSize(53, 53)
  border:SetPoint("TOPLEFT")
  btn:SetScript("OnClick", function(_, button)
    if button == "RightButton" then GL.UI:Show("settings") else GL.UI:Toggle() end
  end)
  btn:SetScript("OnDragStart", function(self)
    self:SetScript("OnUpdate", function()
      local mx, my = Minimap:GetCenter()
      local cx, cy = GetCursorPosition()
      local scale = Minimap:GetEffectiveScale()
      GL.db.settings.minimapAngle = math.deg(math.atan2(cy / scale - my, cx / scale - mx))
      self:ClearAllPoints()
      place()
    end)
  end)
  btn:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
  btn:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:AddLine("Goblin Ledger", 0.83, 0.69, 0.22)
    GameTooltip:AddLine("Left-click: open   Right-click: settings", 1, 1, 1)
    GameTooltip:AddLine("Drag to move", 0.6, 0.6, 0.6)
    GameTooltip:Show()
  end)
  btn:SetScript("OnLeave", GameTooltip_Hide)
  place()
end

local function update()
  if GL.db.settings.minimap then
    build()
    if btn then btn:Show() end
  elseif btn then
    btn:Hide()
  end
end

GL:On("PLAYER_LOGIN", update)
GL:Listen("SETTINGS", function()
  update()
  GL.UI:RefreshCurrent()
end)
