-- Main window: Blizzard dialog frame, gold header, tabs along the bottom.
local _, GL = ...
local UI, W = GL.UI, GL.UI.W
local C = GL.COLORS

UI.WIDTH, UI.HEIGHT = 820, 560
UI.order = {}

function UI:AddTab(id, title, build)
  self.tabs[id] = { id = id, title = title, build = build }
  table.insert(self.order, id)
end

function UI:Build()
  if self.frame then return end
  local f = CreateFrame("Frame", "GoblinLedgerFrame", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
  W.Backdrop(f, "window")
  f:SetSize(self.WIDTH, self.HEIGHT)
  f:SetPoint("CENTER")
  f:SetFrameStrata("HIGH")
  f:SetToplevel(true)
  f:SetMovable(true)
  f:SetClampedToScreen(true)
  f:EnableMouse(true)
  f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", f.StartMoving)
  f:SetScript("OnDragStop", f.StopMovingOrSizing)
  f:SetScale(GL.db.settings.scale or 1)
  f:Hide()
  table.insert(UISpecialFrames, "GoblinLedgerFrame") -- Escape closes it

  local header = f:CreateTexture(nil, "ARTWORK")
  header:SetTexture("Interface\\DialogFrame\\UI-DialogBox-Header")
  header:SetSize(340, 64)
  header:SetPoint("TOP", 0, 12)
  local title = W.Text(f, "GameFontNormal", "Goblin Ledger", "CENTER")
  title:SetPoint("TOP", header, "TOP", 0, -14)

  local close = W.Create("Button", nil, f, "UIPanelCloseButton")
  close:SetPoint("TOPRIGHT", -6, -6)
  close:SetScript("OnClick", function() f:Hide() end)

  local coin = f:CreateTexture(nil, "ARTWORK")
  coin:SetTexture("Interface\\Icons\\INV_Misc_Coin_01")
  coin:SetSize(28, 28)
  coin:SetPoint("TOPLEFT", 20, -18)
  f.market = W.Text(f, "GameFontNormalSmall", "", "LEFT")
  f.market:SetPoint("LEFT", coin, "RIGHT", 6, 0)

  f.footer = W.Text(f, "GameFontDisableSmall", "", "LEFT")
  f.footer:SetPoint("BOTTOMLEFT", 22, 18)

  f.content = CreateFrame("Frame", nil, f)
  f.content:SetPoint("TOPLEFT", 18, -52)
  f.content:SetPoint("BOTTOMRIGHT", -18, 36)

  f.panels, f.tabButtons = {}, {}
  for i, id in ipairs(self.order) do
    local tab = self.tabs[id]
    local b = W.Create("Button", "GoblinLedgerFrameTab" .. i, f, "CharacterFrameTabButtonTemplate", "PanelTabButtonTemplate", "UIPanelButtonTemplate")
    b:SetID(i)
    b:SetText(tab.title)
    if PanelTemplates_TabResize then pcall(PanelTemplates_TabResize, b, 0) else b:SetSize(100, 24) end
    if i == 1 then
      b:SetPoint("TOPLEFT", f, "BOTTOMLEFT", 14, 8)
    else
      b:SetPoint("LEFT", f.tabButtons[i - 1], "RIGHT", -14, 0)
    end
    b:SetScript("OnClick", function() UI:Select(id) PlaySound(SOUNDKIT and SOUNDKIT.IG_CHARACTER_INFO_TAB or 841) end)
    f.tabButtons[i] = b
  end
  f.numTabs = #self.order
  f.Tabs = f.tabButtons
  self.frame = f

  f:SetScript("OnShow", function() UI:RefreshHeader() UI:Select(UI.current or self.order[1]) end)
  GL:Listen("INVENTORY", function() UI:RefreshCurrent() end)
  GL:Listen("RECIPES", function() UI:RefreshCurrent() end)
  GL:Listen("LIVE_PRICES", function() UI:RefreshCurrent() end)
end

function UI:Select(id)
  local f = self.frame
  self.current = id
  for i, tid in ipairs(self.order) do
    local tab = self.tabs[tid]
    if tid == id and not f.panels[tid] then
      local p = CreateFrame("Frame", nil, f.content)
      p:SetAllPoints()
      tab.build(p)
      f.panels[tid] = p
    end
    if f.panels[tid] then f.panels[tid]:SetShown(tid == id) end
    if tid == id and PanelTemplates_SetTab then pcall(PanelTemplates_SetTab, f, i) end
  end
  self:RefreshCurrent()
end

function UI:RefreshCurrent()
  local f = self.frame
  if not f or not f:IsShown() then return end
  local p = f.panels[self.current]
  if p and p.Refresh then
    GL:Debounce("uirefresh", 0.05, function() p:Refresh() end)
  end
end

function UI:RefreshHeader()
  local f = self.frame
  local meta = GL.Prices:Meta()
  if meta.snapshots == 0 then
    f.market:SetText(C.red .. "No price data yet|r" .. C.grey .. " - run the Goblin Ledger Sync app, then /reload|r")
    f.footer:SetText("")
    return
  end
  local age = math.floor((time() - meta.latest) / 60)
  local ageText = age < 90 and (age .. " min ago") or (math.floor(age / 60) .. " hr ago")
  local ageColor = age < 90 and C.green or (age < 240 and C.yellow or C.red)
  f.market:SetText(meta.market .. "   " .. C.grey .. "prices from " .. "|r" .. ageColor .. ageText .. "|r")
  local hours = math.floor((meta.latest - meta.first) / 3600)
  f.footer:SetText(string.format("%d hours of history - heatmaps sharpen after 1-2 weeks.   /reload to pull the newest prices.", hours))
end

function UI:Show(id)
  self:Build()
  if id then self.current = id end
  self.frame:Show()
  if id then self:Select(id) end
end

function UI:Toggle()
  self:Build()
  self.frame:SetShown(not self.frame:IsShown())
end

-- Shared: show an item's heatmap in the Market tab.
function UI:OpenMarket(itemID)
  self.marketItem = itemID
  self:Show("market")
end
