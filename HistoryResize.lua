local _, Companion = ...

local function ManageScrollBars(window)
  local state = setmetatable({}, {__mode = "k"})
  local function UpdateBar(owner, bar)
    if not bar or not owner:IsVisible() or not bar.GetRight then return end
    local data = state[bar] or {offset = 0}
    state[bar] = data
    local canScroll
    if bar.GetVisibleExtentPercentage then
      local extent = bar:GetVisibleExtentPercentage()
      if type(extent) == "number" then canScroll = extent < 0.9999 end
    elseif owner.GetVerticalScrollRange then
      canScroll = owner:GetVerticalScrollRange() > 0.5
    end
    if canScroll == false then
      if bar:IsShown() then
        data.hidden = true
        bar:Hide()
      end
      return
    elseif canScroll and data.hidden then
      data.hidden = nil
      bar:Show()
    end
    if not bar:IsVisible() then return end

    local barRight, windowRight = bar:GetRight(), window:GetRight()
    if not barRight or not windowRight then return end
    local right = windowRight * window:GetEffectiveScale() / bar:GetEffectiveScale()
    local inset = 6 * window:GetEffectiveScale() / bar:GetEffectiveScale()
    local change = math.max(0, barRight + data.offset - right + inset) - data.offset
    if math.abs(change) < 0.5 then return end
    local anchors = {}
    for i = 1, bar:GetNumPoints() do anchors[i] = {bar:GetPoint(i)} end
    if #anchors == 0 then return end
    bar:ClearAllPoints()
    for _, anchor in ipairs(anchors) do
      local point, relative, relativePoint, x, y = unpack(anchor)
      local relativeScale = relative and relative:GetEffectiveScale() or bar:GetEffectiveScale()
      bar:SetPoint(point, relative, relativePoint, (x or 0) - change * bar:GetEffectiveScale() / relativeScale, y or 0)
    end
    data.offset = data.offset + change
  end

  local function Visit(frame)
    if not frame:IsVisible() then return end
    local bar = frame.ScrollBar or frame.scrollBar
    if not bar and frame.GetVerticalScrollRange and frame:GetName() then
      bar = _G[frame:GetName() .. "ScrollBar"]
    end
    UpdateBar(frame, bar)
    for _, child in ipairs({frame:GetChildren()}) do
      if child ~= bar then Visit(child) end
    end
  end

  -- Results and scroll ranges can change after a search without a tab switch.
  local watcher = CreateFrame("Frame", nil, window)
  local elapsed = 0
  watcher:SetScript("OnUpdate", function(_, delta)
    elapsed = elapsed + delta
    if elapsed < 0.2 then return end
    elapsed = 0
    Visit(window)
  end)
end

function Companion.SetupAuctionHouseResize(window)
  if not window or window.CompanionResizeHandle then return end
  local handle = CreateFrame("Button", nil, window)
  window.CompanionResizeHandle = handle
  handle:SetSize(19, 19)
  handle:SetPoint("BOTTOMRIGHT", window, "BOTTOMRIGHT", -3, 4)
  handle:SetFrameLevel(window:GetFrameLevel() + 40)
  handle:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
  handle:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
  handle:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")

  local defaultWidth, defaultHeight = window:GetSize()
  Companion.DefaultAuctionHouseHeight = defaultHeight > 0 and defaultHeight or nil
  local function Constrain(width, height)
    local scale = window:GetEffectiveScale()
    local screenScale = UIParent:GetEffectiveScale()
    local right = UIParent:GetWidth() * screenScale / scale
    local maxWidth = right - (window:GetLeft() or 0) - 8
    local maxHeight = (window:GetTop() or defaultHeight) - 30 * screenScale / scale
    return math.max(defaultWidth, math.min(width, maxWidth)),
      math.max(defaultHeight, math.min(height, maxHeight))
  end

  local function StopDrag(self)
    self:SetScript("OnUpdate", nil)
  end

  handle:SetScript("OnMouseDown", function(self, button)
    if defaultWidth <= 0 or defaultHeight <= 0 then return end
    if button == "RightButton" then
      StopDrag(self)
      AUCTIONATOR_COMPANION_HISTORY_SIZE = nil
      window:SetSize(defaultWidth, defaultHeight)
      return
    end
    if button ~= "LeftButton" then return end
    local startX, startY = GetCursorPosition()
    local width, height = window:GetSize()
    self:SetScript("OnUpdate", function()
      if not IsMouseButtonDown("LeftButton") then StopDrag(self); return end
      local x, y = GetCursorPosition()
      local scale = window:GetEffectiveScale()
      local newWidth, newHeight = Constrain(width + (x - startX) / scale, height + (startY - y) / scale)
      local currentWidth, currentHeight = window:GetSize()
      if currentWidth == newWidth and currentHeight == newHeight then return end
      window:SetSize(newWidth, newHeight)
      AUCTIONATOR_COMPANION_HISTORY_SIZE = {width = newWidth, height = newHeight}
    end)
  end)
  handle:SetScript("OnMouseUp", StopDrag)
  handle:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:SetText("Drag to resize the Auction House")
    GameTooltip:AddLine("Right-click to reset size", 1, 1, 1)
    GameTooltip:Show()
  end)
  handle:SetScript("OnLeave", function(self)
    if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
  end)

  local function RestoreSize()
    if defaultWidth <= 0 or defaultHeight <= 0 then
      defaultWidth, defaultHeight = window:GetSize()
      Companion.DefaultAuctionHouseHeight = defaultHeight > 0 and defaultHeight or nil
    end
    local saved = AUCTIONATOR_COMPANION_HISTORY_SIZE
    if defaultWidth > 0 and defaultHeight > 0 and type(saved) == "table"
        and type(saved.width) == "number" and type(saved.height) == "number" then
      window:SetSize(Constrain(saved.width, saved.height))
    end
  end

  window:HookScript("OnShow", RestoreSize)
  window:HookScript("OnHide", function()
    StopDrag(handle)
    if GameTooltip:IsOwned(handle) then GameTooltip:Hide() end
  end)
  if window:IsShown() then RestoreSize() end
  ManageScrollBars(window)
end
