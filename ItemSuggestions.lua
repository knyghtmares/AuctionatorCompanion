local _, Companion = ...
local MAX_RESULTS = 8
local ROW_HEIGHT = 26
local DEFAULT_ICON = 134400

local function Matches(text)
  local query = text:match("^%s*(.-)%s*$"):lower()
  if #query < 2 or query:find("|", 1, true) or query:match("^%d+$") then
    return {}
  end

  local results, seen = {}, {}
  local function Add(key, name)
    if not key or type(name) ~= "string" then
      return
    end
    key = tostring(key)
    if seen[key] then
      return
    end
    local folded = name:lower()
    local offset = folded:find(query, 1, true)
    if not offset then
      return
    end
    seen[key] = true
    local rank = folded == query and 0 or (offset == 1 and 1 or 2)
    results[#results + 1] = {key = key, name = name, rank = rank, folded = folded}
  end

  Companion.ForEachItemMetadata(Add)
  for key in Companion.IterateShareableKeys() do
    Add(key, Companion.GetShareableItemName(key, true))
  end
  Companion.ForEachSharedItemName(Add)
  table.sort(results, function(left, right)
    if left.rank ~= right.rank then
      return left.rank < right.rank
    end
    if left.folded ~= right.folded then
      return left.folded < right.folded
    end
    return left.key < right.key
  end)
  return results
end

function Companion.GetItemAppearance(key)
  local quality, icon
  local itemID = tonumber(key) or tonumber(key:match("^g[r]?:(%d+)"))
  if itemID then
    local _, _, rarity, _, _, _, _, _, _, texture = C_Item.GetItemInfo(itemID)
    quality = rarity
    icon = texture or select(5, C_Item.GetItemInfoInstant(itemID))
  elseif C_PetJournal and C_PetJournal.GetPetInfoBySpeciesID then
    local speciesID = tonumber(key:match("^p:(%d+)"))
    if speciesID then
      local _, texture = C_PetJournal.GetPetInfoBySpeciesID(speciesID)
      icon = texture
    end
  end
  local metadata = Companion.GetItemMetadata(key)
  if metadata then
    quality = quality or metadata.quality
    icon = icon or metadata.icon
  end
  local color = quality and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[quality]
  return icon or DEFAULT_ICON, color, itemID
end

local function UpdateAppearance(row)
  local result = row.result
  if not result then
    return
  end

  local icon, color, itemID = Companion.GetItemAppearance(result.key)
  result.itemID = itemID
  row.icon:SetTexture(icon)
  if color then
    row.label:SetTextColor(color.r, color.g, color.b)
  else
    row.label:SetTextColor(1, 1, 1)
  end
end

local function LatestAuctionChartsPrice(key)
  local provider = AuctionCharts and AuctionCharts.DataProvider
  local database = AuctionChartsDB
  if not (provider and provider.GetRealmKey and provider.GetActiveAHFaction and database and database.realms) then
    return
  end
  local realm = provider:GetRealmKey()
  if type(realm) ~= "string" or realm == "" or realm == "Default" then
    return
  end
  local bucket = realm
  if not database.settings or database.settings.separateAHBuckets ~= false then
    local faction = provider:GetActiveAHFaction()
    local homeFaction = database.legacyFaction and database.legacyFaction[realm] or UnitFactionGroup("player")
    if faction and faction ~= homeFaction then
      bucket = realm .. "-" .. faction
    end
  end
  local market = database.realms[bucket]
  local entry = market and market.items and market.items[key]
  if entry and Companion.IsPrice(entry.lastPrice) then
    return entry.lastPrice
  end
end

local function LatestPrice(key)
  local history = Companion.GetSeries(key, 30)
  for index = #history, 1, -1 do
    if history[index].price then
      return history[index].price
    end
  end
  local database = Auctionator.Database
  local cached = database and database.GetPrice and database:GetPrice(key)
  if Companion.IsPrice(cached) then
    return cached
  end
  return LatestAuctionChartsPrice(key)
end

local linkSearches = setmetatable({}, {__mode = "k"})
local linkHookInstalled

function Companion.AttachItemLinkSearch(input, onLink)
  linkSearches[input] = onLink
  if linkHookInstalled then return end
  local function Insert(link)
    if type(link) ~= "string" or not (link:find("|Hitem:", 1, true) or link:find("|Hbattlepet:", 1, true)) then
      return
    end
    local focus = GetCurrentKeyBoardFocus()
    local search = focus and linkSearches[focus]
    if search and focus:IsVisible() then
      focus:SetText(link)
      search()
    end
  end
  if ChatFrameUtil and ChatFrameUtil.InsertLink then
    hooksecurefunc(ChatFrameUtil, "InsertLink", Insert)
  else
    hooksecurefunc(_G, "ChatEdit_InsertLink", Insert)
  end
  linkHookInstalled = true
end

function Companion.AttachItemSuggestions(input, selectItem, skipLearnHook, popupStrata)
  local popup = CreateFrame("Frame", nil, input:GetParent(), BackdropTemplateMixin and "BackdropTemplate")
  popup:SetPoint("TOPLEFT", input, "BOTTOMLEFT", -4, -3)
  popup:SetWidth(320)
  popup:SetFrameStrata(popupStrata or "DIALOG")
  local background = popup:CreateTexture(nil, "BACKGROUND")
  background:SetAllPoints()
  Companion.Shade(background, "menu")
  if popup.SetBackdrop then
    popup:SetBackdrop({
      edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
      edgeSize = 14,
    })
    popup:SetBackdropBorderColor(0.62, 0.57, 0.47, 1)
  end
  popup:Hide()

  local footer = popup:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  footer:SetPoint("BOTTOM", 0, 5)
  local rows, results, offset, updateGeneration = {}, {}, 0, 0
  for index = 1, MAX_RESULTS do
    local row = CreateFrame("Button", nil, popup)
    row:SetPoint("TOPLEFT", 4, -(index - 1) * ROW_HEIGHT - 3)
    row:SetPoint("TOPRIGHT", -4, -(index - 1) * ROW_HEIGHT - 3)
    row:SetHeight(ROW_HEIGHT)
    row:RegisterForClicks(popupStrata == "FULLSCREEN_DIALOG" and "LeftButtonDown" or "LeftButtonUp")
    row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
    local icon = row:CreateTexture(nil, "ARTWORK")
    icon:SetPoint("LEFT", 5, 0)
    icon:SetSize(20, 20)
    icon:SetTexCoord(0.06, 0.94, 0.06, 0.94)
    row.icon = icon

    local price = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    price:SetPoint("RIGHT", -6, 0)
    price:SetJustifyH("RIGHT")
    price:SetWordWrap(false)
    row.price = price

    local label = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    label:SetPoint("LEFT", icon, "RIGHT", 7, 0)
    label:SetPoint("RIGHT", price, "LEFT", -8, 0)
    label:SetJustifyH("LEFT")
    label:SetWordWrap(false)
    row.label = label
    row:SetScript("OnClick", function(self)
      if not self.result then
        return
      end
      local result = self.result
      popup:Hide()
      input:ClearFocus()
      selectItem(result.key, result.name)
    end)
    row:SetScript("OnLeave", function()
      if not input:HasFocus() and not popup:IsMouseOver() then popup:Hide() end
    end)
    rows[index] = row
  end

  local function Draw()
    local count = math.max(0, math.min(MAX_RESULTS, #results - offset))
    local hasMore = #results > MAX_RESULTS
    for index, row in ipairs(rows) do
      local resultIndex = offset + index
      local result = results[resultIndex]
      row.result = result
      row:SetShown(result ~= nil)
      if result then
        local prior, following = results[resultIndex - 1], results[resultIndex + 1]
        local duplicate = (prior and prior.folded == result.folded) or (following and following.folded == result.folded)
        row.label:SetText(duplicate and (result.name .. " (" .. result.key .. ")") or result.name)
        local price = LatestPrice(result.key)
        row.price:SetText(price and GetMoneyString(price, true) or "")
        UpdateAppearance(row)
      end
    end
    footer:SetShown(hasMore)
    if hasMore then footer:SetText(("%d–%d of %d  ·  Scroll for more"):format(offset + 1, offset + count, #results)) end
    popup:SetHeight(count * ROW_HEIGHT + (hasMore and 25 or 6))
    popup:SetShown(count > 0)
  end

  local function Scroll(_, delta)
    local nextOffset = math.max(0, math.min(#results - MAX_RESULTS, offset - delta))
    if nextOffset ~= offset then
      offset = nextOffset
      Draw()
    end
  end
  popup:EnableMouseWheel(true)
  popup:SetScript("OnMouseWheel", Scroll)
  for _, row in ipairs(rows) do
    row:EnableMouseWheel(true)
    row:SetScript("OnMouseWheel", Scroll)
  end

  local function Hide()
    updateGeneration = updateGeneration + 1
    popup:Hide()
  end

  local function Queue()
    updateGeneration = updateGeneration + 1
    local generation = updateGeneration
    C_Timer.After(0.15, function()
      if generation ~= updateGeneration or not input:HasFocus() or not input:IsVisible() then
        return
      end
      results, offset = Matches(input:GetText()), 0
      Draw()
    end)
  end

  popup:RegisterEvent("GET_ITEM_INFO_RECEIVED")
  popup:SetScript("OnEvent", function(self, _, itemID, success)
    if not success or not self:IsVisible() then
      return
    end
    for _, row in ipairs(rows) do
      if row.result and row.result.itemID == itemID then UpdateAppearance(row) end
    end
  end)

  if not skipLearnHook then
    Companion.OnItemNameLearned = function()
      if input:HasFocus() and input:IsVisible() then Queue() end
    end
  end
  input:HookScript("OnTextChanged", function(_, userInput)
    if userInput then Queue() else Hide() end
  end)
  input:HookScript("OnEditFocusGained", function()
    Companion.PrimeItemNames()
    Queue()
  end)
  input:HookScript("OnEditFocusLost", function()
    if popup:IsVisible() then
      for _, row in ipairs(rows) do
        if row:IsVisible() and row:IsMouseOver() then return end
      end
    end
    if not popup:IsMouseOver() then Hide() end
  end)
  input:HookScript("OnEnterPressed", Hide)
  input:HookScript("OnEscapePressed", Hide)
  input:HookScript("OnHide", Hide)
  return Queue
end
