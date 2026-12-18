local _, Companion = ...
local BORDER = "Interface\\Tooltips\\UI-Tooltip-Border"
local HIGHLIGHT = "Interface\\QuestFrame\\UI-QuestTitleHighlight"
local window
local previousSource

local function Button(parent, text, width, click)
  local button = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  button:SetSize(width, 24)
  button:SetText(text)
  button:SetScript("OnClick", click)
  return button
end

function Companion.CreateFetchItemPreview(parent, bordered)
  local preview = CreateFrame("Frame", nil, parent, bordered and BackdropTemplateMixin and "BackdropTemplate" or nil)
  if bordered and preview.SetBackdrop then
    preview:SetBackdrop({edgeFile = BORDER, edgeSize = 10})
    preview:SetBackdropBorderColor(0.78, 0.67, 0.49, 1)
  end
  preview:SetHeight(bordered and 35 or 27)
  preview:EnableMouse(true)
  local icon = preview:CreateTexture(nil, "ARTWORK")
  icon:SetPoint("LEFT", bordered and 7 or 0, 0)
  icon:SetSize(24, 24)
  icon:SetTexCoord(0.06, 0.94, 0.06, 0.94)
  local label = preview:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  label:SetPoint("LEFT", icon, "RIGHT", 6, 0)
  label:SetPoint("RIGHT", bordered and -5 or 0, 0)
  label:SetJustifyH("LEFT")
  label:SetWordWrap(false)
  local key, link, id
  local function HideTooltip()
    if GameTooltip:IsOwned(preview) then GameTooltip:Hide() end
  end
  preview:SetScript("OnEnter", function()
    if not link and not id then return end
    GameTooltip:SetOwner(preview, "ANCHOR_RIGHT")
    if link then GameTooltip:SetHyperlink(link) else GameTooltip:SetItemByID(id) end
    GameTooltip:Show()
  end)
  preview:SetScript("OnLeave", HideTooltip)
  preview:SetScript("OnHide", HideTooltip)
  function preview:SetItem(itemKey, name, itemLink)
    HideTooltip()
    key = itemKey
    if key then
      local texture, color, itemID = Companion.GetItemAppearance(key)
      local metadata = Companion.GetItemMetadata(key)
      id, link = itemID, itemLink or (metadata and metadata.link)
      icon:SetTexture(texture or 134400)
      label:SetText(name or (metadata and metadata.name) or key)
      label:SetTextColor(color and color.r or 1, color and color.g or 1, color and color.b or 1)
      preview:Show()
    else
      id, link = nil, nil
      preview:Hide()
    end
  end
  preview:Hide()
  return preview
end

local function CreateWindow()
  local backdrop = BackdropTemplateMixin and "BackdropTemplate"
  local panel = CreateFrame("Frame", "AuctionatorCompanionFetchDataFrame", UIParent, backdrop)
  panel:SetSize(420, 390)
  panel:SetPoint("CENTER")
  panel:SetFrameStrata("DIALOG")
  panel:SetClampedToScreen(true)
  panel:EnableMouse(true)
  if panel.SetBackdrop then
    panel:SetBackdrop({bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = BORDER, edgeSize = 14})
    panel:SetBackdropColor(0.076, 0.063, 0.048, 0.99)
    panel:SetBackdropBorderColor(0.68, 0.56, 0.40, 1)
  end
  panel:Hide()
  if UISpecialFrames then table.insert(UISpecialFrames, panel:GetName()) end

  local bar = panel:CreateTexture(nil, "BACKGROUND")
  bar:SetPoint("TOPLEFT", 5, -5)
  bar:SetPoint("TOPRIGHT", -5, -5)
  bar:SetHeight(25)
  bar:SetColorTexture(0.018, 0.014, 0.010, 1)
  local title = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  title:SetPoint("CENTER", bar)
  title:SetText("Auctionator - Fetch Data")
  local close = CreateFrame("Button", nil, panel, "UIPanelCloseButton")
  close:SetSize(24, 24)
  close:SetPoint("TOPRIGHT", -5, -5)
  close:SetScript("OnClick", function() panel:Hide() end)

  local mode, range = "all", 1
  local selectedSource, selectedRow, resolvedKey, resolvedName, resolvedLink
  local generation, resolveGeneration, resolving = 0, 0, false
  local input = CreateFrame("EditBox", "AuctionatorCompanionFetchSearch", panel, "InputBoxTemplate")
  input:SetPoint("TOPLEFT", 20, -73)
  input:SetPoint("RIGHT", panel, "RIGHT", -20, 0)
  input:SetHeight(24)
  input:SetAutoFocus(false)
  input:SetMaxLetters(120)

  local preview = Companion.CreateFetchItemPreview(panel, true)
  preview:SetPoint("TOPLEFT", input, "BOTTOMLEFT", 0, -5)
  preview:SetPoint("TOPRIGHT", input, "BOTTOMRIGHT", 0, -5)
  local status = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  status:SetPoint("BOTTOMLEFT", 17, 43)
  status:SetPoint("RIGHT", panel, "RIGHT", -17, 0)
  status:SetJustifyH("LEFT")
  status:SetWordWrap(false)

  local scroll = CreateFrame("ScrollFrame", nil, panel, "UIPanelScrollFrameTemplate")
  scroll:SetPoint("BOTTOMRIGHT", -36, 63)
  local list = CreateFrame("Frame", nil, scroll)
  list:SetSize(368, 1)
  scroll:SetScrollChild(list)
  local scrollBar = scroll.ScrollBar
  if scrollBar then
    scrollBar:Hide()
    scroll:HookScript("OnScrollRangeChanged", function(_, _, verticalRange)
      scrollBar:SetShown(verticalRange > 0.5)
    end)
  end

  local confirm
  local function UpdateConfirm()
    local hasQuery = input:GetText():match("%S") ~= nil
    confirm:SetEnabled(selectedSource ~= nil and not resolving and (mode == "all" or hasQuery))
  end
  local function ShowSelectedItem(key, name, link)
    if key and input:GetText() ~= name then input:SetText(name) end
    resolvedKey, resolvedName, resolvedLink = key and tostring(key), name, link
    preview:SetItem(resolvedKey, resolvedName, resolvedLink)
    UpdateConfirm()
  end
  local function Start(key, name, query)
    local message, started = Companion.RequestShared(function(result, _, finished, stopped)
      if finished ~= nil and not stopped then Companion.PrintGuildFetchMessage(result) end
    end, range, key, name, selectedSource, true, query)
    if started then panel:Hide() else status:SetText(message) end
  end
  local function ResolveQuery(start)
    if mode == "all" then if start then Start() end; return end
    if resolving then return end
    if resolvedKey and start then Start(resolvedKey, resolvedName); return end
    local query = input:GetText():match("^%s*(.-)%s*$")
    if query == "" then return end
    if Companion.IsFetchFilter(query) then
      if start then Start(nil, nil, query)
      else status:SetText("Ready to fetch items matching " .. query .. ".") end
      return
    end
    resolving = true
    resolveGeneration = resolveGeneration + 1
    local token = resolveGeneration
    UpdateConfirm()
    Companion.ResolveFetchItem(query, function(key, name, link)
      if token ~= resolveGeneration or not panel:IsShown() then return end
      resolving = false
      ShowSelectedItem(key, name or query, link)
      local canMatchNames = not key and #query >= 2 and not query:find("|", 1, true)
        and not query:match("^%d+$") and not query:match("^item:%d") and not query:match("^battlepet:%d")
      status:SetText(key and "" or (canMatchNames and "Fetch items whose names contain this text." or "Item not found."))
      UpdateConfirm()
      if start then
        if key then Start(key, resolvedName)
        elseif canMatchNames then Start(nil, nil, query) end
      end
    end)
  end
  confirm = Button(panel, "Start fetch", 110, function()
    input:ClearFocus()
    ResolveQuery(true)
  end)
  confirm:SetPoint("BOTTOMRIGHT", -17, 15)
  local cancel = Button(panel, "Cancel", 83, function() panel:Hide() end)
  cancel:SetPoint("RIGHT", confirm, "LEFT", -8, 0)

  local itemButton, allButton
  local function SetMode(value)
    mode = value
    resolveGeneration = resolveGeneration + 1
    resolving = false
    input:ClearFocus()
    if mode == "all" then
      input:SetText("")
      resolvedKey, resolvedName, resolvedLink = nil, nil, nil
      status:SetText("")
    end
    input:SetShown(mode == "item")
    preview:SetItem(mode == "item" and resolvedKey or nil, resolvedName, resolvedLink)
    scroll:ClearAllPoints()
    scroll:SetPoint("TOPLEFT", 16, mode == "item" and -143 or -77)
    scroll:SetPoint("BOTTOMRIGHT", -36, 63)
    itemButton:SetEnabled(mode ~= "item")
    allButton:SetEnabled(mode ~= "all")
    UpdateConfirm()
  end
  itemButton = Button(panel, "Item", 65, function() SetMode("item"); input:SetFocus() end)
  itemButton:SetPoint("TOPLEFT", 17, -40)
  allButton = Button(panel, "All", 65, function() SetMode("all") end)
  allButton:SetPoint("LEFT", itemButton, "RIGHT", 4, 0)
  local nextButton
  local ranges = {}
  for _, days in ipairs({30, 14, 7, 1}) do
    local button = Button(panel, days .. "D", 42, function()
      range = days
      for count, control in pairs(ranges) do control:SetEnabled(count ~= days) end
    end)
    if nextButton then
      button:SetPoint("RIGHT", nextButton, "LEFT", -4, 0)
    else
      button:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -20, -40)
    end
    button:SetEnabled(days ~= range)
    ranges[days], nextButton = button, button
  end
  Companion.AttachItemLinkSearch(input, function() ResolveQuery(false) end)
  input:SetScript("OnEnterPressed", function() input:ClearFocus(); ResolveQuery(false) end)
  input:SetScript("OnEscapePressed", function() input:ClearFocus() end)
  input:SetScript("OnTextChanged", function(self, userInput)
    if not userInput and resolvedKey and self:GetText() == resolvedName then return end
    resolvedKey, resolvedName, resolvedLink = nil, nil, nil
    resolving = false
    resolveGeneration = resolveGeneration + 1
    preview:SetItem(nil)
    UpdateConfirm()
  end)
  if Companion.AttachItemSuggestions then
    Companion.AttachItemSuggestions(input, function(key, name)
      ShowSelectedItem(key, name)
      status:SetText("")
      UpdateConfirm()
    end, true, "FULLSCREEN_DIALOG")
  end

  local rows = {}
  local function ShowSources(names)
    selectedSource, selectedRow = nil, nil
    for index, name in ipairs(names) do
      local row = rows[index]
      if not row then
        row = CreateFrame("Button", nil, list, backdrop)
        row:SetSize(366, 30)
        row:SetPoint("TOPLEFT", 0, -(index - 1) * 34)
        if row.SetBackdrop then
          row:SetBackdrop({edgeFile = BORDER, edgeSize = 10})
          row:SetBackdropBorderColor(0.78, 0.67, 0.49, 1)
        end
        local surface = row:CreateTexture(nil, "BACKGROUND")
        surface:SetPoint("TOPLEFT", 1, -1)
        surface:SetPoint("BOTTOMRIGHT", -1, 1)
        Companion.Shade(surface, index % 2 == 0 and "purchaseAlt" or "purchase")
        row:SetHighlightTexture(HIGHLIGHT, "ADD")
        row.selected = row:CreateTexture(nil, "ARTWORK")
        row.selected:SetAllPoints(surface)
        row.selected:SetTexture(HIGHLIGHT)
        row.selected:SetBlendMode("ADD")
        row.label = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        row.label:SetPoint("LEFT", 12, 0)
        row:SetScript("OnClick", function(self)
          if selectedRow then selectedRow.selected:Hide() end
          selectedRow, selectedSource = self, self.source
          previousSource = selectedSource
          self.selected:Show()
          UpdateConfirm()
        end)
        rows[index] = row
      end
      row.source = name
      row.label:SetText(name)
      row.selected:SetShown(name == previousSource)
      if name == previousSource then selectedRow, selectedSource = row, name end
      row:Show()
    end
    for index = #names + 1, #rows do rows[index]:Hide() end
    list:SetHeight(math.max(1, #names * 34))
    scroll:SetVerticalScroll(0)
    UpdateConfirm()
  end

  panel:SetScript("OnHide", function()
    generation = generation + 1
    resolveGeneration = resolveGeneration + 1
    resolving = false
    input:ClearFocus()
  end)
  function panel:Open()
    generation = generation + 1
    local token = generation
    ShowSources({})
    SetMode(mode)
    status:SetText("Looking for guildmates...")
    panel:Show()
    if mode == "item" then input:SetFocus() end
    Companion.ListGuildSources(function(names, errorMessage)
      if token ~= generation or not panel:IsShown() then return end
      ShowSources(names)
      status:SetText(errorMessage or (#names == 0 and "No compatible guildmates replied." or ""))
    end)
  end
  return panel
end

function Companion.OpenFetchDataWindow()
  window = window or CreateWindow()
  window:Open()
end
