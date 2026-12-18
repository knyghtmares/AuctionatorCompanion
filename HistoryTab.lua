local _, Companion = ...
local tabName = "CompanionHistory"
local selectedKey, selectedName, selectedLink, selectionGeneration
local window = 30
local guildStatus
local knownNames = {}
local itemNames = {}
local pane, graph, status, heading, topPrice, supplyLabel, input
local headingIcon, headingItemID, headerHitbox, purchaseButton
local purchases, sellingHistory, priceControls
local bars = {}
local hoveredColumn, hoverLine, hoverDot, hoverBand, hoverHalo, pulseStart
local historyView, refreshPending, renderPriceOverlay

local function UpdateHeader()
  heading:SetText(selectedName or "Item price history")
  headingIcon:SetShown(selectedKey ~= nil)
  headerHitbox:SetShown(selectedKey ~= nil)
  purchaseButton:SetEnabled(selectedKey ~= nil and selectedName ~= "Item " .. selectedKey)
  heading:ClearAllPoints()
  if selectedKey then
    local icon, color, itemID = Companion.GetItemAppearance(selectedKey)
    headingItemID = itemID
    headingIcon:SetTexture(icon)
    heading:SetPoint("TOPLEFT", headingIcon, "TOPRIGHT", 7, 0)
    headerHitbox:SetWidth(33 + math.min(heading:GetWidth(), heading:GetStringWidth()))
    if color then
      heading:SetTextColor(color.r, color.g, color.b)
    else
      heading:SetTextColor(1, 1, 1)
    end
  else
    headingItemID = nil
    heading:SetPoint("TOPLEFT", headingIcon, "TOPLEFT")
    heading:SetTextColor(1, 0.82, 0)
  end
end

local function Refresh()
  if not pane or not pane:IsVisible() or historyView ~= "charts" then
    return
  end
  local width, height = graph:GetWidth(), graph:GetHeight()
  if width < 1 or height < 45 then
    return
  end
  local hourly = window == 1
  local series = hourly and Companion.GetHourlySeries(selectedKey) or Companion.GetSeries(selectedKey, window)
  local count = #series
  local maximum, ceiling, spacing, high, low, bottom, plotHeight = renderPriceOverlay(series, width, height)
  UpdateHeader()
  local latest, change, supply, average, latestDay = Companion.GetPriceSummary(series)
  local attribution
  if latestDay and latestDay.character then
    attribution = (latestDay.fromGuild and "Latest chart price shared by: " or "Latest chart price recorded by: ") .. latestDay.character
    if latestDay.scanTimestamp then
      attribution = attribution .. "  ·  " .. date("%x %I:%M %p", latestDay.scanTimestamp)
    elseif latestDay.receivedAt then
      attribution = attribution .. "  ·  Imported " .. date("%x %I:%M %p", latestDay.receivedAt)
    end
  end
  if guildStatus then
    status:SetText(attribution and guildStatus .. "  ·  " .. attribution or guildStatus)
  elseif attribution then
    status:SetText(attribution)
  elseif maximum > 0 then
    status:SetText(hourly and "Each dot is a scan. Hover to compare prices within an hour." or "Move across a day to compare its recorded scans.")
  elseif selectedKey then
    status:SetText(hourly and "No timed scans in the last 24 hours. Use Live search to record one." or "No price history recorded for this item.")
  else
    status:SetText("Enter an item link or ID, or right-click an item in Shopping.")
  end
  local highText = high and GetMoneyString(high, true) or "-"
  local lowText = low and GetMoneyString(low, true) or "-"
  local latestText = latest and ("Last  " .. GetMoneyString(latest, true)) or ""
  if change then
    local color = change > 0 and "ff65d293" or (change < 0 and "ffff7777" or "ffcccccc")
    latestText = latestText .. ("  |c%s%+.1f%%|r"):format(color, change)
  end
  local rangeText = (high or low) and ("|cfffab859High|r  %s      |cff6bd1e6Low|r  %s"):format(highText, lowText) or ""
  topPrice:SetText(latestText ~= "" and latestText .. "      " .. rangeText or rangeText)
  supplyLabel:SetText(supply ~= nil and
    ("Supply  %s      Avg.  %s"):format(FormatLargeNumber(supply), FormatLargeNumber(average)) or "")
  local plotWidth = spacing * count
  local nextDateLeft = plotWidth
  for index = #bars, 1, -1 do
    local column = bars[index]
    local day = series[index]
    column:SetShown(day ~= nil)
    if day then
      column.day, column.priceCeiling = day, ceiling
      column.priceBottom, column.priceHeight = bottom, plotHeight
      column:SetPoint("BOTTOMLEFT", graph, "BOTTOMLEFT", (index - 1) * spacing, 0)
      column:SetSize(spacing, height)
      local label = hourly and date("%I %p", day.timestamp):gsub("^0", "") or date("%m/%d", day.timestamp)
      column.label:SetText(label)
      local halfWidth = column.label:GetStringWidth() / 2
      local inset = math.min(plotWidth / 2, halfWidth + 7)
      local center = math.max(inset, math.min(plotWidth - inset, (index - 0.5) * spacing))
      local showDate = index == count or center + halfWidth + 6 <= nextDateLeft
      column.label:SetShown(showDate)
      if showDate then
        nextDateLeft = center - halfWidth
        column.label:SetPoint("BOTTOM", graph, "BOTTOMLEFT", center, 6)
      end
    end
  end
end

local function QueueRefresh()
  if refreshPending then
    return
  end
  refreshPending = true
  C_Timer.After(0, function()
    refreshPending = false
    Refresh()
  end)
end

function Companion.RefreshAfterHistoryClear()
  guildStatus = nil
  if hoveredColumn then
    hoveredColumn.hoverDay = nil
  end
  if pane and pane:IsVisible() then QueueRefresh() end
end

function Companion.OnPriceUpdated(key)
  if key == selectedKey and pane and pane:IsVisible() then QueueRefresh() end
end

local function CanonicalItemName(key, fallback)
  local metadata = Companion.GetItemMetadata(key)
  local itemID = tonumber(key)
  local gameName = itemID and C_Item.GetItemInfo(itemID)
  return gameName or (metadata and metadata.name) or itemNames[key] or fallback
end

local function SetItem(key, name, link)
  if not key then
    return
  end
  selectedKey = tostring(key)
  selectedLink = link
  name = CanonicalItemName(selectedKey, name)
  selectedName = name or ("Item " .. selectedKey)
  guildStatus = nil
  if name then
    itemNames[selectedKey] = name
    Companion.RememberSelectedItem(selectedKey, name)
    local folded = name:lower()
    local previous = knownNames[folded]
    knownNames[folded] = (previous == nil or previous == selectedKey) and selectedKey or false
  end
  if input then input:SetText(selectedName) end
  QueueRefresh()
end

function Companion.GetShareableItemName(key, cachedOnly)
  if itemNames[key] then
    return itemNames[key]
  end
  local journal = AUCTIONATOR_PRICETRACKER_DB
  local item = journal and journal.items and journal.items[key]
  if item and item.name then
    return item.name
  end
  local metadata = Companion.GetItemMetadata(key)
  if metadata and metadata.name then
    return metadata.name
  end
  local itemID = tonumber(key) or tonumber(key:match("^g[r]?:(%d+)"))
  if itemID and (not cachedOnly or not C_Item.IsItemDataCachedByID or C_Item.IsItemDataCachedByID(itemID)) then
    local name = C_Item.GetItemInfo(itemID)
    local suffixKey = key:match("^gr:%d+:(.+)$")
    if name and suffixKey then
      local labels = Auctionator.Utilities.SuffixLabels
      local suffix = labels and labels[tonumber(suffixKey)] or suffixKey
      return name .. " " .. suffix
    end
    return name
  end
end

function Companion.FindKnownItemKey(query)
  local folded = query:lower()
  local match = knownNames[folded]
  if match == false then
    return nil
  end
  local cached = AUCTIONATOR_PRICETRACKER_DB
  for key, item in pairs(cached and cached.items or {}) do
    if type(item.name) == "string" and item.name:lower() == folded then
      key = tostring(key)
      if match and match ~= key then
        return nil
      end
      match = key
    end
  end
  if match then
    return match
  end
  local ambiguousMetadata
  Companion.ForEachItemMetadata(function(key, name)
    if type(name) == "string" and name:lower() == folded then
      if match and match ~= key then ambiguousMetadata = true end
      match = key
    end
  end)
  if ambiguousMetadata then
    return nil
  end
  if match then
    return match
  end

  local sharedKey, ambiguous = Companion.FindSharedItemKey(folded)
  if sharedKey then
    return sharedKey
  end
  if ambiguous then
    return nil
  end
  local name, link, _, _, _, _, _, _, _, _, _, itemClass = C_Item.GetItemInfo(query)
  if name and link and name:lower() == folded and itemClass
      and not Auctionator.Utilities.IsEquipment(itemClass) then
    return Auctionator.Utilities.BasicDBKeyFromLink(link)
  end
end

function Companion.ResolveFetchItem(text, callback)
  local query = text:match("^%s*(.-)%s*$")
  if query == "" then callback(nil); return end
  if not query:find("item:", 1, true) and not query:find("battlepet:", 1, true) and not query:match("^%d+$") then
    local key = Companion.FindKnownItemKey(query)
    if key then callback(key, query); return end
  end
  local numericID = query:match("^%d+$") and tonumber(query)
  if numericID and (numericID < 1 or numericID > 2147483647) then callback(nil); return end
  local name, link = C_Item.GetItemInfo(numericID or query)
  link = query:find("|H", 1, true) and query or link
  if not link and (query:match("^item:%d+") or query:match("^battlepet:%d+")) then link = query end
  if not link and numericID then callback(tostring(numericID)); return end
  if not link then callback(nil); return end
  Auctionator.Utilities.DBKeyFromLink(link, function(keys)
    callback(keys and keys[1], name or link:match("%[(.-)%]"), link)
  end)
end

local function Button(parent, label, width, callback)
  local button = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  button:SetSize(width, 24)
  button:SetText(label)
  button:SetScript("OnClick", callback)
  return button
end

local function Label(parent, font, anchor, target, relative, x, y)
  local label = parent:CreateFontString(nil, "OVERLAY", font)
  label:SetPoint(anchor, target, relative, x, y)
  return label
end

local function SetMode(view)
  historyView = view
  purchases:SetShown(view == "purchases")
  sellingHistory:SetShown(view == "sales")
  priceControls:SetShown(view == "charts")
  QueueRefresh()
end

local function PlaceBeforeShopping()
  local history = _G["AuctionatorTabs_" .. tabName]
  local shopping = AuctionatorTabs_Shopping
  if not history or not shopping then
    return
  end
  local point, previous, relativePoint, x, y = shopping:GetPoint(1)
  if not point or previous == history then
    return
  end

  local _, oldPrevious = history:GetPoint(1)
  local _, _, nextPoint, nextX, nextY = history:GetPoint(1)
  if not nextPoint then
    return
  end

  -- Keep default-tab indexes and all other addons' tab IDs intact.
  local function ReanchorFollower(tab)
    if not tab or tab == history then
      return
    end
    local anchor, relative, edge, dx, dy = tab:GetPoint(1)
    if relative == history then
      tab:ClearAllPoints()
      tab:SetPoint(anchor, oldPrevious, edge, dx, dy)
    end
  end
  if Auctionator.Constants.IsLegacyAH then
    for index = 4, AuctionFrame.numTabs do
      ReanchorFollower(_G["AuctionFrameTab" .. index])
    end
  else
    local library = LibStub("LibAHTab-1-0", true)
    for _, tab in ipairs(library and library.internalState and library.internalState.Tabs or {}) do
      ReanchorFollower(tab)
    end
  end

  history:ClearAllPoints()
  history:SetPoint(point, previous, relativePoint, x, y)
  shopping:ClearAllPoints()
  shopping:SetPoint(point, history, nextPoint, nextX, nextY)
end

local function ClearChartHover(column)
  column:SetScript("OnUpdate", nil)
  if hoveredColumn ~= column then
    return
  end
  hoveredColumn = nil
  column.hoverDay, column.hoverScan, column.hoverX = nil, nil, nil
  hoverLine:Hide()
  hoverDot:Hide()
  hoverBand:Hide()
  hoverHalo:Hide()
  pulseStart = nil
  GameTooltip:Hide()
end

local function UpdateChartHover(column)
  if pulseStart then
    local progress = math.min(1, (GetTime() - pulseStart) / 0.28)
    hoverHalo:SetSize(10 + progress * 12, 10 + progress * 12)
    hoverHalo:SetAlpha((1 - progress) * 0.52)
    if progress == 1 then
      pulseStart = nil
      hoverHalo:Hide()
    end
  end
  local day, width, left = column.day, column:GetWidth(), column:GetLeft()
  if not selectedKey or not day then ClearChartHover(column); return end
  if not left or width <= 0 then
    return
  end
  local cursor = GetCursorPosition() / column:GetEffectiveScale()
  local fraction = math.max(0, math.min(1, (cursor - left) / width))
  local newDay = column.hoverDay ~= day
  if newDay then
    column.hoverDay = day
    column.hoverScans = day.scans or Companion.GetScanTimeline(selectedKey, day, true)
  elseif column.hoverX == cursor then
    return
  end
  column.hoverX = cursor
  if day.hourly and width > 4 then
    fraction = math.max(0, math.min(1, (cursor - left - 2) / (width - 4)))
  end
  local scan, scanIndex = Companion.SelectScan(column.hoverScans, fraction, day.hourly)
  local scanCount = #column.hoverScans
  if not newDay and column.hoverScan == scan then
    return
  end
  column.hoverScan = scan

  local point = scan or day
  local x
  if day.hourly and point.timestamp and (scan or day.scanTimestamp) then
    x = Companion.GetHourlyScanX(width, ((point.scanTimestamp or point.timestamp) - day.timestamp) / 3600)
  else
    x = width / 2
  end
  hoverBand:ClearAllPoints()
  hoverBand:SetPoint("BOTTOMLEFT", column, "BOTTOMLEFT", 0, 22)
  hoverBand:SetPoint("TOPRIGHT", column, "TOPRIGHT", 0, -11)
  hoverBand:Show()
  hoverLine:SetPoint("BOTTOM", column, "BOTTOMLEFT", x, column.priceBottom)
  hoverLine:SetHeight(column.priceHeight)
  hoverLine:Show()
  hoverDot:SetShown(point.price ~= nil)
  if point.price then
    local y = column.priceBottom + column.priceHeight * math.min(1, point.price / column.priceCeiling)
    hoverDot:SetPoint("CENTER", column, "BOTTOMLEFT", x, y)
    hoverHalo:ClearAllPoints()
    hoverHalo:SetPoint("CENTER", hoverDot, "CENTER")
    hoverHalo:SetSize(10, 10)
    hoverHalo:SetAlpha(0.52)
    hoverHalo:Show()
    pulseStart = GetTime()
  else
    pulseStart = nil
    hoverHalo:Hide()
  end

  GameTooltip:SetOwner(column, "ANCHOR_CURSOR")
  local dateLabel = day.hourly and "%A, %x  %I %p" or "%A, %x"
  GameTooltip:SetText(date(dateLabel, day.timestamp))
  if scan then
    local label = ("Scan time (%d/%d)"):format(scanIndex, scanCount)
    GameTooltip:AddDoubleLine(label, date("%I:%M:%S %p", scan.timestamp), 0.85, 0.85, 0.85, 1, 1, 1)
  elseif day.scanTimestamp then
    GameTooltip:AddDoubleLine("Scan time", date("%x %I:%M:%S %p", day.scanTimestamp), 0.85, 0.85, 0.85, 1, 1, 1)
  elseif day.price then
    GameTooltip:AddLine("Daily record. Scan time unavailable.", 0.85, 0.85, 0.85)
  end
  if point.price then
    GameTooltip:AddDoubleLine("Unit price", GetMoneyString(point.price, true), 1, 1, 1, 1, 1, 1)
    GameTooltip:AddLine(point.source, 0.85, 0.85, 0.85)
    if point.receivedAt then
      GameTooltip:AddDoubleLine("Imported", date("%x %I:%M:%S %p", point.receivedAt), 0.85, 0.85, 0.85, 1, 1, 1)
    end
    if point.character then
      GameTooltip:AddDoubleLine(point.fromGuild and "Shared by" or "Recorded by",
        point.character, 0.85, 0.85, 0.85, 1, 1, 1)
    else
      GameTooltip:AddLine("Scan character unavailable", 0.72, 0.72, 0.72)
    end
  else
    GameTooltip:AddLine(day.hourly and "No scan recorded this hour" or "No scan recorded", 0.85, 0.85, 0.85)
  end
  local guildPrice = day.guildPrice
  if guildPrice and not point.fromGuild then
    GameTooltip:AddDoubleLine("Guild unit price", GetMoneyString(guildPrice.price, true), 0.42, 0.82, 0.90, 1, 1, 1)
    GameTooltip:AddDoubleLine("Shared by", guildPrice.character or "Unknown guildmate", 0.85, 0.85, 0.85, 1, 1, 1)
    if guildPrice.scanTimestamp then
      GameTooltip:AddDoubleLine("Guild scan time", date("%x %I:%M:%S %p", guildPrice.scanTimestamp), 0.85, 0.85, 0.85, 1, 1, 1)
    end
    if guildPrice.receivedAt then
      GameTooltip:AddDoubleLine("Guild price imported", date("%x %I:%M:%S %p", guildPrice.receivedAt), 0.85, 0.85, 0.85, 1, 1, 1)
    end
  end
  local period = day.hourly and "Hourly " or "Daily "
  if day.high then
    GameTooltip:AddDoubleLine(period .. "high", GetMoneyString(day.high, true), 0.98, 0.72, 0.35, 1, 1, 1)
  end
  if day.low then
    GameTooltip:AddDoubleLine(period .. "low", GetMoneyString(day.low, true), 0.42, 0.82, 0.90, 1, 1, 1)
  end
  if point.supply ~= nil then
    local label = not scan and not day.hourly and " units (daily peak)" or " units listed"
    GameTooltip:AddLine("Supply: " .. FormatLargeNumber(point.supply) .. label, 0.85, 0.85, 0.85)
  end
  if scan and scanCount > 1 then
    local previous = column.hoverScans[scanIndex - 1]
    if previous then
      local change = (scan.price - previous.price) / previous.price * 100
      local red, green = change >= 0 and 0.45 or 1, change >= 0 and 0.87 or 0.48
      GameTooltip:AddDoubleLine("From previous scan", ("%+.1f%%"):format(change), 0.82, 0.82, 0.82, red, green, 0.55)
    end

    GameTooltip:AddLine((day.hourly and "Scans this hour (%d)" or "Scans that day (%d)"):format(scanCount), 0.83, 0.83, 0.83)
    local first = math.max(1, math.min(scanIndex - 2, scanCount - 4))
    for index = first, math.min(first + 4, scanCount) do
      local entry = column.hoverScans[index]
      local active = index == scanIndex
      local brightness = active and 1 or 0.75
      local timeLabel = (active and "> " or "   ") .. date("%I:%M:%S %p", entry.timestamp)
      GameTooltip:AddDoubleLine(timeLabel, GetMoneyString(entry.price, true),
        brightness, brightness, brightness, brightness, brightness, brightness)
    end
  end
  GameTooltip:Show()
end

local shoppingRequest
local shoppingEvents = Auctionator.Shopping.Tab.Events
local shoppingObserver = {}

local function OpenBuyView(shopping, row)
  local bus = Auctionator.EventBus
  local events = Auctionator.Buying.Events
  local event, info
  if row.itemKey and C_AuctionHouse and C_AuctionHouse.GetItemKeyInfo then
    info = C_AuctionHouse.GetItemKeyInfo(row.itemKey)
    if info then
      event = info.isCommodity and events.ShowCommodityBuy or events.ShowItemBuy
    end
  elseif row.entries and row.entries[1] and row.entries[1].itemLink then
    event = events.ShowForShopping
  end
  if not event then
    return
  end

  bus:RegisterSource(shoppingObserver, "Auctionator Companion purchase navigation")
    :Fire(shoppingObserver, event, row, info)
    :Fire(shoppingObserver, shoppingEvents.BuyScreenShown)
    :UnregisterSource(shoppingObserver)
end

function shoppingObserver:ReceiveEvent(event, results)
  local request = shoppingRequest
  if not request then
    return
  end
  if event == shoppingEvents.SearchStart then
    if results ~= request.terms then shoppingRequest = nil end
    return
  end
  for _, row in ipairs(results or {}) do
    Companion.ReadAuctionResult(row, function(key)
      if key ~= request.key or request.match or shoppingRequest ~= request then
        return
      end
      request.match = row
      C_Timer.After(0, function()
        if shoppingRequest ~= request then
          return
        end
        shoppingRequest = nil
        if request.shopping:IsVisible() and not request.shopping.searchRunning then
          OpenBuyView(request.shopping, row)
        end
      end)
    end)
  end
end

Auctionator.EventBus:Register(shoppingObserver, {shoppingEvents.SearchStart, shoppingEvents.SearchEnd})

local function SearchInShopping(key, name)
  if not key or not name or name == "Item " .. key then
    return
  end
  local tab, shopping = AuctionatorTabs_Shopping, AuctionatorShoppingFrame
  if not tab or not shopping or not shopping.SearchOptions or not shopping.DoSearch then
    return
  end
  if name:find("[\";^]") then
    return
  end
  Companion.CancelLiveItemSearch()
  input:ClearFocus()
  tab:Click()
  shoppingRequest = nil
  shopping:StopSearch()
  shopping.SearchOptions:SetSearchTerm(name)
  shopping.singleSearch = true
  local request = {key = key, shopping = shopping, terms = {'"' .. name .. '"'}}
  shoppingRequest = request
  shopping:DoSearch(request.terms)
  C_Timer.After(35, function()
    if shoppingRequest == request then shoppingRequest = nil end
  end)
end

function Companion.OpenPurchase(purchase, showChart)
  if not purchase or not pane then
    return
  end

  local item = purchase.item or (purchase.key and Companion.GetShareableItemName(purchase.key, true))
  local hasLink = item and (item:find("item:", 1, true) or item:find("battlepet:", 1, true))
  local query = hasLink and item or (purchase.itemID and tostring(purchase.itemID)) or item
  selectionGeneration = (selectionGeneration or 0) + 1
  local generation = selectionGeneration

  if showChart then
    SetMode("charts")
    selectedKey, selectedName, selectedLink = nil, nil, nil
    input:SetText(query or "")
  end
  if not query and not purchase.key then
    return
  end

  local function OpenItem(key, name, link)
    if generation ~= selectionGeneration or not key then
      return
    end

    name = name or (item and item:match("%[(.-)%]")) or (not hasLink and item or nil)
    if showChart then
      SetItem(key, name, link)
    elseif purchases:IsVisible() or sellingHistory:IsVisible() then
      key = tostring(key)
      SearchInShopping(key, CanonicalItemName(key, name))
    end
  end
  if purchase.key then
    OpenItem(purchase.key, item)
  else
    Companion.ResolveFetchItem(query, OpenItem)
  end
end

local function ShowHeaderTooltip(owner)
  if not selectedKey then
    return
  end
  local itemID = tonumber(selectedKey) or tonumber(selectedKey:match("^g[r]?:(%d+)"))
  local metadata = Companion.GetItemMetadata(selectedKey)
  local link = selectedLink or (metadata and metadata.link)
  if not link and not itemID then
    return
  end
  GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
  if link then
    GameTooltip:SetHyperlink(link)
  else
    GameTooltip:SetItemByID(itemID)
  end
  GameTooltip:Show()
end

function AuctionatorCompanionHistory_OnLoad(frame)
  C_Timer.After(0, PlaceBeforeShopping)
  pane = frame
  local legacy = Auctionator.Constants.IsLegacyAH
  frame:SetPoint("TOPLEFT", 12, legacy and -37 or -40)
  frame:SetPoint("BOTTOMRIGHT", -20, 40)
  frame:HookScript("OnShow", QueueRefresh)
  Companion.SetupAuctionHouseResize(legacy and AuctionFrame or frame:GetParent())

  -- Cover the Auction House's split background below the History toolbar.
  local bodyBackdrop = frame:CreateTexture(nil, "BACKGROUND")
  bodyBackdrop:SetPoint("TOPLEFT", frame, "TOPLEFT", -11, -30)
  bodyBackdrop:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 18, -6)
  Companion.Shade(bodyBackdrop, "body")

  local toolbarBackdrop = frame:CreateTexture(nil, "BACKGROUND", nil, 1)
  toolbarBackdrop:SetPoint("TOPLEFT", frame, "TOPLEFT", -11, 4)
  toolbarBackdrop:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 18, 4)
  toolbarBackdrop:SetHeight(38)
  Companion.Shade(toolbarBackdrop, "toolbar")
  local toolbarEdge = frame:CreateTexture(nil, "BORDER")
  toolbarEdge:SetPoint("TOPLEFT", toolbarBackdrop, "BOTTOMLEFT", 0, 1)
  toolbarEdge:SetPoint("TOPRIGHT", toolbarBackdrop, "BOTTOMRIGHT", 0, 1)
  toolbarEdge:SetHeight(1)
  toolbarEdge:SetColorTexture(0.72, 0.55, 0.32, 0.32)

  local guildNotice
  local function SetGuildStatus(message)
    guildStatus = message
    guildNotice:SetText(message)
    QueueRefresh()
  end
  local sales = Button(frame, "Sale History", 122, function() SetMode("sales") end)
  sales:SetPoint("TOPRIGHT", 0, -4)
  local buys = Button(frame, "Purchase History", 120, function() SetMode("purchases") end)
  buys:SetPoint("RIGHT", sales, "LEFT", -5, 0)
  local prices = Button(frame, "Charts", 84, function() SetMode("charts") end)
  prices:SetPoint("RIGHT", buys, "LEFT", -5, 0)

  purchases = CreateFrame("Frame", nil, frame)
  purchases:SetPoint("TOPLEFT", 10, -42)
  purchases:SetPoint("BOTTOMRIGHT", -10, 0)
  guildNotice = Label(purchases, "GameFontHighlightSmall", "BOTTOMLEFT", purchases, "TOPLEFT", 0, 1)
  local purchaseHeading = Label(purchases, "GameFontNormalLarge", "LEFT", frame, "TOPLEFT", 12, -4 - buys:GetHeight() / 2)
  purchaseHeading:SetText("Item Purchase History")
  Companion.SetupPurchases(purchases)

  sellingHistory = CreateFrame("Frame", nil, frame)
  sellingHistory:SetAllPoints(purchases)
  local sellingHeading = Label(sellingHistory, "GameFontNormalLarge", "LEFT", frame, "TOPLEFT", 12, -4 - sales:GetHeight() / 2)
  sellingHeading:SetText("Sale History")
  Companion.SetupSellingHistory(sellingHistory)

  priceControls = CreateFrame("Frame", nil, frame)
  priceControls:SetAllPoints()
  purchaseButton = Button(priceControls, "Purchase", 122, function()
    SearchInShopping(selectedKey, selectedName)
  end)
  purchaseButton:SetPoint("TOPRIGHT", sales, "BOTTOMRIGHT", 0, -10)
  purchaseButton:SetEnabled(false)
  priceControls:HookScript("OnHide", Companion.CancelLiveItemSearch)
  input = CreateFrame("EditBox", "AuctionatorCompanionHistorySearch", priceControls, "InputBoxTemplate")
  input:SetAutoFocus(false)
  input:SetSize(190, 24)
  input:SetPoint("TOPLEFT", 12, -4)
  local refreshSuggestions
  local function RunLiveSearch(query, generation)
    if selectionGeneration ~= generation then
      return
    end
    guildStatus = "Searching the Auction House…"
    QueueRefresh()
    local errorMessage = Companion.LiveItemSearch(query, function(results, error)
      if selectionGeneration ~= generation or not priceControls:IsVisible()
          or input:GetText():match("^%s*(.-)%s*$") ~= query then return end
      if not results or #results == 0 then
        guildStatus = error or "No live listings found for that search."
        QueueRefresh()
        return
      end

      local exact, ambiguous
      local folded = query:lower()
      for _, result in ipairs(results) do
        if result.name and result.name:lower() == folded then
          if exact then ambiguous = true end
          exact = result
        end
      end
      local item = #results == 1 and results[1] or (not ambiguous and exact)
      if item then
        SetItem(item.key, item.name, item.link)
      else
        guildStatus = ("Found %d live items. Choose a match."):format(#results)
        input:SetFocus()
        refreshSuggestions()
        QueueRefresh()
      end
    end)
    if errorMessage then
      guildStatus = errorMessage
      QueueRefresh()
    end
  end

  local function ShowQuery()
    input:ClearFocus()
    selectionGeneration = (selectionGeneration or 0) + 1
    local generation = selectionGeneration
    local query = input:GetText():match("^%s*(.-)%s*$")
    if Companion.IsFetchFilter(query) then
      selectedKey, selectedName, selectedLink = nil, nil, nil
      SetGuildStatus("Ready to fetch items matching " .. query .. ".")
      QueueRefresh()
      return
    end
    Companion.ResolveFetchItem(query, function(key, name, link)
      if selectionGeneration ~= generation then
        return
      end
      if key then
        SetItem(key, name, link)
      else
        RunLiveSearch(query, generation)
      end
    end)
  end

  Companion.AttachItemLinkSearch(input, ShowQuery)
  input:SetScript("OnEnterPressed", ShowQuery)
  input:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  refreshSuggestions = Companion.AttachItemSuggestions(input, function(key, name)
    selectionGeneration = (selectionGeneration or 0) + 1
    SetItem(key, name)
  end)
  local liveSearch = Button(priceControls, "Live search", 84, function()
    input:ClearFocus()
    selectionGeneration = (selectionGeneration or 0) + 1
    RunLiveSearch(input:GetText():match("^%s*(.-)%s*$"), selectionGeneration)
  end)
  liveSearch:SetPoint("LEFT", input, "RIGHT", 8, 0)

  input:SetTextInsets(6, 22, 0, 0)
  local clearSearch = CreateFrame("Button", nil, input, "UIPanelCloseButton")
  clearSearch:SetSize(22, 22)
  clearSearch:SetPoint("RIGHT", input, "RIGHT", 0, 0)
  clearSearch:SetScript("OnClick", function()
    selectionGeneration = (selectionGeneration or 0) + 1
    selectedKey, selectedName, selectedLink = nil, nil, nil
    guildStatus = nil
    if hoveredColumn then ClearChartHover(hoveredColumn) end
    input:SetText("")
    input:ClearFocus()
    QueueRefresh()
  end)
  local function UpdateClearSearch()
    clearSearch:SetShown(selectedKey ~= nil or input:GetText() ~= "")
  end
  input:HookScript("OnTextChanged", UpdateClearSearch)
  UpdateClearSearch()

  local request
  local guildSource
  local function FetchTarget()
    local query = input:GetText():match("^%s*(.-)%s*$")
    if selectedKey and query == selectedName then return selectedKey, selectedName end
    if Companion.IsFetchFilter(query) then return nil, query, query end
    if selectedKey and query ~= "" then return selectedKey, selectedName end
  end
  local function FetchLabel()
    local key, _, query = FetchTarget()
    return ("Fetch %s (%dD)"):format(query and "matches" or (key and "item" or "all"), window)
  end
  local function UpdateGuildFetch(message, percent, finished)
    SetGuildStatus(message)
    if finished == nil then
      local label = "Scanning..."
      if percent then
        if percent < 0.01 then
          label = "<0.01%"
        elseif percent < 1 then
          label = ("%.2f%%"):format(percent)
        elseif percent < 99.95 then
          label = ("%.1f%%"):format(percent)
        else
          label = "99.9%"
        end
      end
      request:SetText(label)
    else
      request:SetText(finished and "Done Scanning" or FetchLabel())
      if finished then
        C_Timer.After(10, function()
          request:SetText(FetchLabel())
          request:Enable()
        end)
      else
        request:Enable()
      end
    end
  end
  local OpenGuildPicker
  local function StartGuildFetch(range, key, name, source, query)
    local message, started = Companion.RequestShared(UpdateGuildFetch, range, key, name, source, false, query)
    SetGuildStatus(message)
    if started then
      request:SetText("0%")
      request:Disable()
    end
  end
  request = Button(priceControls, FetchLabel(), 152, function()
    input:ClearFocus()
    OpenGuildPicker()
  end)
  request:SetPoint("RIGHT", priceControls, "BOTTOMRIGHT", -1, -24)
  input:HookScript("OnTextChanged", function()
    if request:IsEnabled() then request:SetText(FetchLabel()) end
  end)

  local last = request
  local ranges = {}
  for _, days in ipairs({30, 14, 7, 1}) do
    local range = Button(priceControls, days .. "D", 42, function()
      window = days
      if request:IsEnabled() then request:SetText(FetchLabel()) end
      for count, button in pairs(ranges) do button:SetEnabled(count ~= days) end
      QueueRefresh()
    end)
    range:SetPoint("RIGHT", last, "LEFT", -4, 0)
    range:SetEnabled(days ~= window)
    ranges[days], last = range, range
  end

  local selectedRow, selection, generation, pendingFetch
  local backdrop = BackdropTemplateMixin and "BackdropTemplate"
  local border = "Interface\\Tooltips\\UI-Tooltip-Border"
  local picker = CreateFrame("Frame", nil, priceControls, backdrop)
  picker:SetSize(390, 320)
  picker:SetFrameStrata("DIALOG")
  picker:EnableMouse(true)
  picker:SetPoint("CENTER", frame, "CENTER")
  if picker.SetBackdrop then
    picker:SetBackdrop({bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = border, edgeSize = 14})
    picker:SetBackdropColor(0.076, 0.063, 0.048, 0.99)
    picker:SetBackdropBorderColor(0.68, 0.56, 0.40, 1)
  end
  picker:Hide()
  local title = picker:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  title:SetPoint("TOPLEFT", 18, -16)

  local pickerPreview = Companion.CreateFetchItemPreview(picker)
  pickerPreview:SetPoint("LEFT", title, "RIGHT", 10, 0)
  pickerPreview:SetPoint("RIGHT", picker, "RIGHT", -18, 0)
  local scroll = CreateFrame("ScrollFrame", nil, picker, "UIPanelScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT", 16, -48)
  scroll:SetPoint("BOTTOMRIGHT", -36, 55)
  local list = CreateFrame("Frame", nil, scroll)
  list:SetSize(332, 1)
  scroll:SetScrollChild(list)
  local confirm = Button(picker, "Start fetch", 110, function()
    guildSource = selection
    local fetch = pendingFetch
    picker:Hide()
    StartGuildFetch(fetch.range, fetch.key, fetch.name, guildSource, fetch.query)
  end)
  confirm:SetPoint("BOTTOMRIGHT", -17, 15)
  local cancel = Button(picker, "Cancel", 83, function() picker:Hide() end)
  cancel:SetPoint("RIGHT", confirm, "LEFT", -8, 0)

  local rows = {}
  local function FillSources(names, status)
    selectedRow = nil
    confirm:Disable()
    local function PutRow(index, label, source, enabled)
      local row = rows[index]
      if not row then
        row = CreateFrame("Button", nil, list, backdrop)
        row:SetSize(330, 30)
        row:SetPoint("TOPLEFT", 0, -(index - 1) * 34)
        if row.SetBackdrop then
          row:SetBackdrop({edgeFile = border, edgeSize = 10})
          row:SetBackdropBorderColor(0.78, 0.67, 0.49, 1)
        end
        local surface = row:CreateTexture(nil, "BACKGROUND")
        surface:SetPoint("TOPLEFT", 1, -1)
        surface:SetPoint("BOTTOMRIGHT", -1, 1)
        Companion.Shade(surface, index % 2 == 0 and "purchaseAlt" or "purchase")
        row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
        local selected = row:CreateTexture(nil, "ARTWORK")
        selected:SetAllPoints(surface)
        selected:SetTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
        selected:SetBlendMode("ADD")
        row.selected = selected
        row.label = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        row.label:SetPoint("LEFT", 12, 0)
        row:SetScript("OnClick", function(self)
          if selectedRow then selectedRow.selected:Hide() end
          selectedRow, selection = self, self.guildSource
          self.selected:Show()
          confirm:Enable()
        end)
        rows[index] = row
      end
      row.guildSource = source
      row.selected:Hide()
      row.label:SetText(label)
      row.label:SetTextColor(enabled and 1 or 0.7, enabled and 1 or 0.7, enabled and 1 or 0.7)
      row:SetEnabled(enabled)
      row:Show()
      if enabled and source == selection then
        selectedRow = row
        row.selected:Show()
        confirm:Enable()
      end
    end
    local count = #names
    for index, name in ipairs(names) do PutRow(index, name, name, true) end
    if status then
      count = count + 1
      PutRow(count, status, nil, false)
    end
    for index = count + 1, #rows do rows[index]:Hide() end
    list:SetHeight(math.max(1, count * 34))
    scroll:SetVerticalScroll(0)
  end

  OpenGuildPicker = function()
    generation = (generation or 0) + 1
    local requestGeneration = generation
    local key, name, query = FetchTarget()
    pendingFetch = {key = key, name = name, query = query, range = window}
    selection = guildSource
    title:SetText(key and ("%dD"):format(window) or ("%dD - %s"):format(window, query or "All items"))
    pickerPreview:SetItem(key, name, key and selectedLink)
    FillSources({}, "Looking for guildmates...")
    picker:Show()
    Companion.ListGuildSources(function(names, errorMessage)
      if requestGeneration == generation and picker:IsVisible() then
        FillSources(names, errorMessage or (#names == 0 and "No compatible guildmates replied." or nil))
      end
    end)
  end

  priceControls:HookScript("OnHide", function() picker:Hide() end)

  headingIcon = priceControls:CreateTexture(nil, "ARTWORK")
  headingIcon:SetSize(26, 26)
  headingIcon:SetPoint("TOPLEFT", input, "BOTTOMLEFT", -2, -9)
  headingIcon:SetTexCoord(0.06, 0.94, 0.06, 0.94)
  headingIcon:Hide()
  headerHitbox = CreateFrame("Frame", nil, priceControls)
  headerHitbox:SetPoint("TOPLEFT", headingIcon)
  headerHitbox:SetHeight(26)
  headerHitbox:EnableMouse(true)
  headerHitbox:SetScript("OnEnter", ShowHeaderTooltip)
  headerHitbox:SetScript("OnMouseUp", function(_, button)
    if button == "LeftButton" and IsShiftKeyDown() and selectedKey then
      local metadata = Companion.GetItemMetadata(selectedKey)
      local itemID = tonumber(selectedKey) or tonumber(selectedKey:match("^g[r]?:(%d+)"))
      Companion.LinkItemInChat(selectedLink or (metadata and metadata.link), itemID)
    end
  end)
  local function HideHeaderTooltip(owner)
    if GameTooltip:IsOwned(owner) then GameTooltip:Hide() end
  end
  headerHitbox:SetScript("OnLeave", HideHeaderTooltip)
  headerHitbox:SetScript("OnHide", HideHeaderTooltip)
  headerHitbox:Hide()
  heading = Label(priceControls, "GameFontNormalLarge", "TOPLEFT", headingIcon, "TOPLEFT", 0, 0)
  heading:SetWordWrap(false)
  heading:SetJustifyH("LEFT")
  local function SizeHeader(self, width)
    width = width or self:GetWidth()
    input:SetWidth(math.min(230, math.max(65, width - 448)))
    heading:SetWidth(math.max(1, width - 175))
    if status then status:SetWidth(math.max(1, width - 175)) end
  end
  frame:HookScript("OnSizeChanged", SizeHeader)
  frame:HookScript("OnShow", SizeHeader)
  frame:RegisterEvent("GET_ITEM_INFO_RECEIVED")
  frame:SetScript("OnEvent", function(self, _, itemID, success)
    if success and itemID == headingItemID and self:IsVisible() then UpdateHeader() end
  end)
  status = Label(priceControls, "GameFontHighlightSmall", "TOPLEFT", heading, "BOTTOMLEFT", 0, -5)
  status:SetJustifyH("LEFT")
  status:SetWordWrap(false)
  graph = CreateFrame("Frame", nil, priceControls)
  graph:SetPoint("TOPLEFT", 15, -91)
  graph:SetPoint("BOTTOMRIGHT", 3, 8)
  graph:SetScript("OnSizeChanged", QueueRefresh)
  renderPriceOverlay = Companion.CreatePriceOverlay(graph)
  topPrice = Label(priceControls, "GameFontHighlightSmall", "BOTTOMLEFT", graph, "TOPLEFT", 4, 3)
  supplyLabel = Label(priceControls, "GameFontHighlightSmall", "BOTTOMRIGHT", graph, "TOPRIGHT", -4, 3)

  local guide = CreateFrame("Frame", nil, graph)
  guide:SetAllPoints()
  guide:SetFrameLevel(graph:GetFrameLevel() + 4)
  hoverBand = guide:CreateTexture(nil, "ARTWORK")
  hoverBand:SetColorTexture(0.43, 0.71, 1, 0.075)
  hoverBand:Hide()
  hoverHalo = guide:CreateTexture(nil, "OVERLAY")
  hoverHalo:SetTexture("Interface\\Buttons\\UI-ActionButton-Border")
  hoverHalo:SetBlendMode("ADD")
  hoverHalo:SetVertexColor(0.55, 0.76, 1)
  hoverHalo:Hide()
  hoverLine = guide:CreateTexture(nil, "OVERLAY")
  hoverLine:SetColorTexture(0.78, 0.85, 0.91, 0.55)
  hoverLine:SetWidth(1)
  hoverLine:Hide()
  hoverDot = guide:CreateTexture(nil, "OVERLAY", nil, 1)
  hoverDot:SetColorTexture(0.92, 0.95, 1, 1)
  hoverDot:SetSize(6, 6)
  hoverDot:Hide()

  for index = 1, 30 do
    local column = CreateFrame("Frame", nil, graph)
    column:EnableMouse(true)
    column.label = column:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    column:SetScript("OnEnter", function(self)
      if not selectedKey then
        return
      end
      if hoveredColumn and hoveredColumn ~= self then ClearChartHover(hoveredColumn) end
      hoveredColumn = self
      self:SetScript("OnUpdate", UpdateChartHover)
      UpdateChartHover(self)
    end)
    column:SetScript("OnLeave", ClearChartHover)
    column:SetScript("OnHide", ClearChartHover)
    bars[index] = column
  end
  SetMode("charts")
end

Auctionator.Tabs.Register({
  name = tabName,
  textLabel = "History",
  tabTemplate = "AuctionatorCompanionHistoryTemplate",
  tabHeader = "Auctionator - History",
  tabFrameName = "AuctionatorCompanionHistoryFrame",
  tabOrder = math.huge,
})

function Companion.OpenShoppingItemChart(itemKey, itemLink, itemName)
  local utilities = Auctionator.Utilities
  local resolve, item
  if itemKey and utilities.DBKeyFromItemKey then
    resolve, item = utilities.DBKeyFromItemKey, itemKey
  elseif itemLink and utilities.DBKeyFromLink then
    resolve, item = utilities.DBKeyFromLink, itemLink
  else
    return
  end

  selectionGeneration = (selectionGeneration or 0) + 1
  local generation = selectionGeneration
  resolve(item, function(keys)
    if generation ~= selectionGeneration or not keys or not keys[1] then
      return
    end
    C_Timer.After(0, function()
      local tab = _G["AuctionatorTabs_" .. tabName]
      if generation ~= selectionGeneration or not tab or not pane or not AuctionatorShoppingFrame
          or not AuctionatorShoppingFrame:IsVisible() then
        return
      end
      if AuctionatorItemHistoryFrame then
        AuctionatorItemHistoryFrame:Hide()
      end
      SetItem(keys[1], itemName, itemLink)
      SetMode("charts")
      tab:Click()
    end)
  end)
end

local listener = {}
function listener:ReceiveEvent(_, item)
  if not item then
    return
  end
  local firstEntry = item.entries and item.entries[1]
  local link = item.itemLink or (firstEntry and firstEntry.itemLink)
  Companion.OpenShoppingItemChart(item.itemKey, link, item.plainItemName or item.name)
end
Auctionator.EventBus:Register(listener, {Auctionator.Shopping.Tab.Events.ShowHistoricalPrices})
