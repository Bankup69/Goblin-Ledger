-- Widgets: small builders that use Blizzard's own art so everything looks like the game.
local _, GL = ...
local UI = { tabs = {} }
GL.UI = UI
local W = {}
UI.W = W

local HAS_BACKDROP_TEMPLATE = BackdropTemplateMixin ~= nil

-- Try a list of templates; fall back to none if the client doesn't have them.
function W.Create(kind, name, parent, ...)
  for i = 1, select("#", ...) do
    local tpl = select(i, ...)
    if tpl then
      local ok, f = pcall(CreateFrame, kind, name, parent, tpl)
      if ok and f then return f, tpl end
    end
  end
  return CreateFrame(kind, name, parent)
end

function W.Backdrop(f, style)
  if not f.SetBackdrop and HAS_BACKDROP_TEMPLATE then Mixin(f, BackdropTemplateMixin) end
  if not f.SetBackdrop then return end
  if style == "window" then
    f:SetBackdrop({
      bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background", tile = true, tileSize = 32,
      edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border", edgeSize = 32,
      insets = { left = 11, right = 12, top = 12, bottom = 11 },
    })
  else
    f:SetBackdrop({
      bgFile = "Interface\\Tooltips\\UI-Tooltip-Background", tile = true, tileSize = 16,
      edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 14,
      insets = { left = 3, right = 3, top = 3, bottom = 3 },
    })
    f:SetBackdropColor(0.06, 0.05, 0.04, 0.85)
    f:SetBackdropBorderColor(0.75, 0.6, 0.3, 1)
  end
end

function W.Panel(parent)
  local f = CreateFrame("Frame", nil, parent, HAS_BACKDROP_TEMPLATE and "BackdropTemplate" or nil)
  W.Backdrop(f, "panel")
  return f
end

function W.Text(parent, font, text, justify)
  local fs = parent:CreateFontString(nil, "OVERLAY", font or "GameFontHighlightSmall")
  fs:SetText(text or "")
  fs:SetJustifyH(justify or "LEFT")
  return fs
end

function W.Button(parent, text, width, height, onClick)
  local b = W.Create("Button", nil, parent, "UIPanelButtonTemplate")
  b:SetSize(width or 100, height or 22)
  b:SetText(text)
  if not b:GetFontString() then
    local fs = W.Text(b, "GameFontNormal", text, "CENTER")
    fs:SetAllPoints()
    b:SetFontString(fs)
  end
  b:SetScript("OnClick", function(self, button) if onClick then onClick(self, button) end end)
  return b
end

local checkCount = 0
function W.Check(parent, label, tip, get, set)
  checkCount = checkCount + 1
  local cb = W.Create("CheckButton", "GoblinLedgerCheck" .. checkCount, parent, "UICheckButtonTemplate", "OptionsCheckButtonTemplate")
  cb:SetSize(24, 24)
  local named = _G[cb:GetName() .. "Text"]
  if named then named:SetText("") end
  cb.label = W.Text(cb, "GameFontHighlight", label)
  cb.label:SetPoint("LEFT", cb, "RIGHT", 2, 1)
  cb:SetHitRectInsets(0, -(cb.label:GetStringWidth() + 6), 0, 0)
  cb.Refresh = function() cb:SetChecked(get() and true or false) end
  cb:SetScript("OnClick", function(self) set(self:GetChecked() and true or false) end)
  if tip then
    cb:SetScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      GameTooltip:AddLine(label, 1, 0.82, 0)
      GameTooltip:AddLine(tip, 1, 1, 1, true)
      GameTooltip:Show()
    end)
    cb:SetScript("OnLeave", GameTooltip_Hide)
  end
  cb.Refresh()
  return cb
end

local sliderCount = 0
function W.Slider(parent, label, minV, maxV, step, get, set, fmt, width)
  sliderCount = sliderCount + 1
  local name = "GoblinLedgerSlider" .. sliderCount
  local s = W.Create("Slider", name, parent, "OptionsSliderTemplate", "HorizontalSliderTemplate")
  s:SetOrientation("HORIZONTAL")
  s:SetSize(width or 200, 16)
  s:SetMinMaxValues(minV, maxV)
  s:SetValueStep(step)
  if s.SetObeyStepOnDrag then s:SetObeyStepOnDrag(true) end
  if not s:GetThumbTexture() then
    s:SetThumbTexture("Interface\\Buttons\\UI-SliderBar-Button-Horizontal")
  end
  for _, suffix in ipairs({ "Low", "High", "Text" }) do
    local fs = _G[name .. suffix]
    if fs then fs:SetText("") end
  end
  s.title = W.Text(s, "GameFontNormalSmall", "", "LEFT")
  s.title:SetPoint("BOTTOMLEFT", s, "TOPLEFT", 0, 3)
  fmt = fmt or function(v) return tostring(v) end
  local function label_(v) s.title:SetText(label .. ": " .. GL.COLORS.white .. fmt(v) .. "|r") end
  s:SetScript("OnValueChanged", function(self, v)
    v = math.floor(v / step + 0.5) * step
    label_(v)
    if not self.loading then set(v) end
  end)
  s.Refresh = function()
    s.loading = true
    s:SetValue(get())
    label_(get())
    s.loading = false
  end
  s.Refresh()
  return s
end

-- A button that cycles through options (left click forward, right click back).
-- Always works, no dropdown library needed.
function W.Cycle(parent, label, width, options, get, set)
  local b = W.Button(parent, "", width or 160, 22)
  b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  local function opts() return type(options) == "function" and options() or options end
  b.Refresh = function()
    local cur = get()
    local text = tostring(cur)
    for _, o in ipairs(opts()) do if o.value == cur then text = o.text end end
    b:SetText((label and (label .. ": ") or "") .. text)
  end
  b:SetScript("OnClick", function(_, button)
    local list = opts()
    if #list == 0 then return end
    local cur, idx = get(), 1
    for i, o in ipairs(list) do if o.value == cur then idx = i end end
    idx = button == "RightButton" and (idx - 2) % #list + 1 or idx % #list + 1
    set(list[idx].value)
    b.Refresh()
  end)
  b:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:AddLine("Left-click: next   Right-click: back", 1, 1, 1)
    GameTooltip:Show()
  end)
  b:SetScript("OnLeave", GameTooltip_Hide)
  b.Refresh()
  return b
end

function W.Edit(parent, width, onChange, placeholder)
  local e = W.Create("EditBox", nil, parent, "InputBoxTemplate")
  e:SetSize(width or 120, 20)
  e:SetAutoFocus(false)
  e:SetFontObject(ChatFontNormal)
  if placeholder then
    e.hint = W.Text(e, "GameFontDisableSmall", placeholder)
    e.hint:SetPoint("LEFT", 4, 0)
  end
  e:SetScript("OnTextChanged", function(self)
    if self.hint then self.hint:SetShown(self:GetText() == "") end
    if onChange then onChange(self:GetText()) end
  end)
  e:SetScript("OnEscapePressed", e.ClearFocus)
  e:SetScript("OnEnterPressed", e.ClearFocus)
  return e
end

-- Virtual list: fixed row frames, scrolls by mouse wheel and a slim scrollbar.
-- columns = { {width=, justify=} ... }; render(row, item) fills row.cols[i].
function W.List(parent, width, rowsVisible, rowHeight, columns, render, onClick, onEnter)
  local f = W.Panel(parent)
  f:SetSize(width, rowsVisible * rowHeight + 10)
  f.items, f.offset, f.rows = {}, 0, {}
  f.selected = nil
  for i = 1, rowsVisible do
    local row = CreateFrame("Button", nil, f)
    row:SetSize(width - 24, rowHeight)
    row:SetPoint("TOPLEFT", 6, -5 - (i - 1) * rowHeight)
    row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    local hl = row:CreateTexture(nil, "HIGHLIGHT")
    hl:SetTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
    hl:SetBlendMode("ADD")
    hl:SetAllPoints()
    row.sel = row:CreateTexture(nil, "BACKGROUND")
    row.sel:SetTexture("Interface\\QuestFrame\\UI-QuestLogTitleHighlight")
    row.sel:SetVertexColor(0.85, 0.7, 0.2, 0.55)
    row.sel:SetAllPoints()
    row.sel:Hide()
    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(rowHeight - 2, rowHeight - 2)
    row.icon:SetPoint("LEFT", 0, 0)
    row.cols = {}
    local x = 0
    for c, col in ipairs(columns) do
      local fs = W.Text(row, col.font or "GameFontHighlightSmall", "", col.justify or "LEFT")
      local left = x + (c == 1 and col.icon and rowHeight + 2 or 0)
      fs:SetPoint("LEFT", row, "LEFT", left, 0)
      fs:SetWidth(col.width - (left - x) - 4)
      fs:SetWordWrap(false)
      row.cols[c] = fs
      x = x + col.width
    end
    row:SetScript("OnClick", function(self, button)
      if self.item then
        f.selected = self.item
        f:Refresh()
        if onClick then onClick(self.item, button) end
      end
    end)
    row:SetScript("OnEnter", function(self) if self.item and onEnter then onEnter(self, self.item) end end)
    row:SetScript("OnLeave", GameTooltip_Hide)
    f.rows[i] = row
  end

  local bar = CreateFrame("Slider", nil, f)
  bar:SetOrientation("VERTICAL")
  bar:SetPoint("TOPRIGHT", -5, -6)
  bar:SetPoint("BOTTOMRIGHT", -5, 6)
  bar:SetWidth(12)
  bar:SetThumbTexture("Interface\\Buttons\\UI-ScrollBar-Knob")
  bar:GetThumbTexture():SetSize(16, 22)
  local track = bar:CreateTexture(nil, "BACKGROUND")
  track:SetAllPoints()
  track:SetColorTexture(0, 0, 0, 0.35)
  bar:SetValueStep(1)
  bar:SetScript("OnValueChanged", function(_, v)
    v = math.floor(v + 0.5)
    if v ~= f.offset then f.offset = v f:Refresh() end
  end)
  f.bar = bar

  f:EnableMouseWheel(true)
  f:SetScript("OnMouseWheel", function(_, delta)
    local maxOff = math.max(0, #f.items - rowsVisible)
    f.offset = math.min(maxOff, math.max(0, f.offset - delta * 3))
    f:Refresh()
  end)

  function f:SetItems(items)
    self.items = items or {}
    local maxOff = math.max(0, #self.items - rowsVisible)
    if self.offset > maxOff then self.offset = maxOff end
    self:Refresh()
  end

  function f:Refresh()
    local maxOff = math.max(0, #self.items - rowsVisible)
    self.bar:SetMinMaxValues(0, maxOff)
    self.bar:SetValue(self.offset)
    self.bar:SetShown(maxOff > 0)
    for i, row in ipairs(self.rows) do
      local item = self.items[i + self.offset]
      row.item = item
      if item then
        row:Show()
        row.icon:SetTexture(nil)
        render(row, item)
        row.sel:SetShown(self.selected ~= nil and self.selected == item)
      else
        row:Hide()
      end
    end
  end
  return f
end

-- Column headers that sort the list when clicked.
function W.Headers(parent, list, columns, onSort)
  local x = 0
  local hdrs = {}
  for c, col in ipairs(columns) do
    local h = CreateFrame("Button", nil, parent)
    h:SetSize(col.width, 18)
    h:SetPoint("BOTTOMLEFT", list, "TOPLEFT", 6 + x, 1)
    local fs = W.Text(h, "GameFontNormalSmall", col.title, col.justify or "LEFT")
    fs:SetAllPoints()
    h:SetFontString(fs)
    if col.sort then
      h:SetScript("OnClick", function() onSort(col.sort) end)
      h:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
    end
    hdrs[c] = h
    x = x + col.width
  end
  return hdrs
end

-- Hand-drawn heatmap: 7 days x 24 hours, green = cheap, red = pricey.
function W.Heatmap(parent, cell)
  cell = cell or 18
  local f = CreateFrame("Frame", nil, parent)
  f:SetSize(36 + 24 * cell, 16 + 7 * cell + 4)
  f.cells = {}
  for d = 0, 6 do
    local lbl = W.Text(f, "GameFontNormalSmall", GL.DAYS[d + 1], "RIGHT")
    lbl:SetPoint("TOPRIGHT", f, "TOPLEFT", 32, -16 - d * cell - 3)
    for h = 0, 23 do
      local b = CreateFrame("Frame", nil, f)
      b:SetSize(cell - 1, cell - 1)
      b:SetPoint("TOPLEFT", 36 + h * cell, -16 - d * cell)
      b.tex = b:CreateTexture(nil, "ARTWORK")
      b.tex:SetAllPoints()
      b.dot = b:CreateTexture(nil, "OVERLAY")
      b.dot:SetSize(5, 5)
      b.dot:SetPoint("BOTTOMRIGHT", -1, 1)
      b.dot:SetColorTexture(1, 1, 1, 0.9)
      b:EnableMouse(true)
      b.bucket = d * 24 + h
      b:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine(GL.DAYS[d + 1] .. " " .. GL:HourText(h), 1, 0.82, 0)
        if self.price then
          local pct = math.floor(((self.price / 9) * 30 - 15) + 0.5)
          GameTooltip:AddLine(string.format("Price: %s%d%% vs normal", pct >= 0 and "+" or "", pct), 1, 1, 1)
        else
          GameTooltip:AddLine("No data for this hour yet", 0.6, 0.6, 0.6)
        end
        if self.sales then GameTooltip:AddLine("Sales activity: " .. self.sales .. "/9", 1, 1, 1) end
        GameTooltip:Show()
      end)
      b:SetScript("OnLeave", GameTooltip_Hide)
      f.cells[d * 24 + h] = b
    end
  end
  for h = 0, 23, 3 do
    local t = W.Text(f, "GameFontDisableSmall", GL:HourText(h), "LEFT")
    t:SetPoint("TOPLEFT", 36 + h * cell, -2)
  end
  function f:SetData(price, sales)
    for b, cellF in pairs(self.cells) do
      local p = price and price[b]
      local s = sales and sales[b]
      cellF.price, cellF.sales = p, s
      if p then
        local t = p / 9 -- 0 cheap .. 1 pricey
        local r = t < 0.5 and t * 2 or 1
        local g = t < 0.5 and 1 or (1 - t) * 2
        cellF.tex:SetColorTexture(r * 0.85, g * 0.75, 0.15, 0.9)
      else
        cellF.tex:SetColorTexture(0.2, 0.2, 0.2, 0.6)
      end
      cellF.dot:SetShown(s ~= nil and s >= 7)
    end
  end
  return f
end
