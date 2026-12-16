local _, Companion = ...

function Companion.SetupHistoryResize(history, window)
  local handle = CreateFrame("Button", nil, history)
  handle:SetSize(19, 19)
  handle:SetPoint("BOTTOMRIGHT", window, "BOTTOMRIGHT", -3, 4)
  handle:SetFrameLevel(history:GetFrameLevel() + 20)
  handle:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
  handle:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
  handle:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")

  local defaultWidth, defaultHeight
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
    if not defaultWidth then return end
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
    GameTooltip:SetText("Drag to resize History")
    GameTooltip:AddLine("Right-click to reset size", 1, 1, 1)
    GameTooltip:Show()
  end)
  handle:SetScript("OnLeave", function(self)
    if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
  end)

  history:HookScript("OnShow", function()
    defaultWidth, defaultHeight = window:GetSize()
    local saved = AUCTIONATOR_COMPANION_HISTORY_SIZE
    if type(saved) == "table" and type(saved.width) == "number" and type(saved.height) == "number" then
      window:SetSize(Constrain(saved.width, saved.height))
    end
  end)
  history:HookScript("OnHide", function()
    StopDrag(handle)
    if GameTooltip:IsOwned(handle) then GameTooltip:Hide() end
    if defaultWidth then
      window:SetSize(defaultWidth, defaultHeight)
      defaultWidth, defaultHeight = nil, nil
    end
  end)
end
