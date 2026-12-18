local _, Companion = ...
local HISTORY_LIMIT = 100
local DEFAULT_ROWS_PER_COLUMN = 11
local MIN_ROW_HEIGHT = 32
local EXTRA_ROW_HEIGHT = 40
local MIN_COLUMN_WIDTH = 375
local FOOTER_HEIGHT = 22
local COLUMN_GAP = 12
local LIST_INSET = 7
local ROW_GAP = 2
local HISTORY_TAB = 3
local pending = {}
local quote
local refreshPanel
local attachedShopping
local movedBackButtons = {}

local function GetHistory()
  if type(AUCTIONATOR_HISTORY_COMPANION) ~= "table" then
    AUCTIONATOR_HISTORY_COMPANION = {}
  end
  return AUCTIONATOR_HISTORY_COMPANION
end

local function Track(key, item, quantity, total, itemID)
  local purchase = { item = item, itemID = itemID, quantity = quantity, total = total }
  pending[key] = purchase
  C_Timer.After(30, function()
    if pending[key] == purchase then
      pending[key] = nil
    end
  end)
end

local function FinishPurchase(key)
  local purchase = pending[key]
  pending[key] = nil
  if not purchase then
    return
  end
  purchase.timestamp = time()
  local history = GetHistory()
  table.insert(history, 1, purchase)
  while #history > HISTORY_LIMIT do
    table.remove(history)
  end
  if refreshPanel then
    refreshPanel()
  end
end

-- While the modified Auctionator is installed, it remains the recorder.
local function ImportModifiedHistory()
  local original = AUCTIONATOR_PURCHASE_HISTORY
  if type(original) == "table" then
    local copy = {}
    for index = 1, math.min(#original, HISTORY_LIMIT) do
      copy[index] = CopyTable(original[index])
    end
    AUCTIONATOR_HISTORY_COMPANION = copy
  end
end

function Companion.SetupHistoryPanel(panel, getHistory, emptyMessage)
  local page = 1
  local purchasesPerPage = DEFAULT_ROWS_PER_COLUMN * 2
  local rows = {}
  local backdrop = BackdropTemplateMixin and "BackdropTemplate"
  local border = "Interface\\Tooltips\\UI-Tooltip-Border"
  local list = CreateFrame("Frame", nil, panel, backdrop)
  list:SetPoint("TOPLEFT", panel, "TOPLEFT")
  list:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", 0, FOOTER_HEIGHT)
  if list.SetBackdrop then
    list:SetBackdrop({edgeFile = border, edgeSize = 12})
    list:SetBackdropBorderColor(0.62, 0.54, 0.40, 1)
  end

  local empty = list:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  empty:SetPoint("TOPLEFT", LIST_INSET, -LIST_INSET)
  empty:SetText(emptyMessage)

  local function CreateHistoryRow(index)
    local row = CreateFrame("Button", nil, list, backdrop)
    if row.SetBackdrop then
      row:SetBackdrop({edgeFile = border, edgeSize = 10})
      row:SetBackdropBorderColor(0.78, 0.67, 0.49, 1)
    end
    local surface = row:CreateTexture(nil, "BACKGROUND")
    surface:SetPoint("TOPLEFT", 1, -1)
    surface:SetPoint("BOTTOMRIGHT", -1, 1)
    Companion.Shade(surface, index % 2 == 0 and "purchaseAlt" or "purchase")
    row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
    row:SetScript("OnClick", function(self, mouseButton)
      Companion.OpenPurchase(self.purchase, mouseButton == "RightButton")
    end)

    local icon = row:CreateTexture(nil, "ARTWORK")
    icon:SetSize(22, 22)
    icon:SetPoint("LEFT", 7, 0)
    icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

    local item = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    item:SetPoint("LEFT", 36, 6)
    item:SetPoint("RIGHT", -6, 6)
    item:SetJustifyH("LEFT")
    item:SetWordWrap(false)

    local details = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    details:SetPoint("TOPLEFT", item, "BOTTOMLEFT", 0, -2)
    details:SetPoint("TOPRIGHT", item, "BOTTOMRIGHT", 0, -2)
    details:SetJustifyH("LEFT")
    details:SetWordWrap(false)
    row.item, row.details, row.icon = item, details, icon
    return row
  end

  local previous = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
  previous:SetSize(80, 22)
  previous:SetPoint("BOTTOMLEFT", 0, -5)
  previous:SetText(PREVIOUS or "Previous")
  local nextPage = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
  nextPage:SetSize(80, 22)
  nextPage:SetPoint("BOTTOMRIGHT", 0, -5)
  nextPage:SetText(NEXT or "Next")
  local pageLabel = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  pageLabel:SetPoint("BOTTOM", 0, 1)

  local function Refresh()
    local history = getHistory()
    local height = math.max(0, panel:GetHeight() - FOOTER_HEIGHT - LIST_INSET * 2)
    local auctionWindow = Auctionator.Constants.IsLegacyAH and AuctionFrame or panel:GetParent():GetParent()
    local defaultHeight = Companion.DefaultAuctionHouseHeight
    local extraHeight = defaultHeight and auctionWindow and math.max(0, auctionWindow:GetHeight() - defaultHeight) or 0
    local rowLimit = DEFAULT_ROWS_PER_COLUMN + math.floor(extraHeight / EXTRA_ROW_HEIGHT)
    local rowsPerColumn = math.max(1, math.min(rowLimit, math.floor(height / MIN_ROW_HEIGHT)))
    local rowHeight = math.max(1, math.min(44, height / rowsPerColumn))
    local width = math.max(1, panel:GetWidth() - LIST_INSET * 2)
    local columnCount = math.max(2, math.floor((width + COLUMN_GAP) / (MIN_COLUMN_WIDTH + COLUMN_GAP)))
    local columnWidth = math.max(1, (width - (columnCount - 1) * COLUMN_GAP) / columnCount)
    local firstPurchase = (page - 1) * purchasesPerPage
    purchasesPerPage = rowsPerColumn * columnCount
    page = math.floor(firstPurchase / purchasesPerPage) + 1
    local pageCount = math.max(1, math.ceil(#history / purchasesPerPage))
    page = math.min(page, pageCount)
    empty:SetShown(#history == 0)
    previous:SetShown(pageCount > 1)
    nextPage:SetShown(pageCount > 1)
    pageLabel:SetShown(pageCount > 1)
    previous:SetEnabled(page > 1)
    nextPage:SetEnabled(page < pageCount)
    pageLabel:SetText(("%d / %d"):format(page, pageCount))

    local offset = (page - 1) * purchasesPerPage
    local visibleRows = math.min(purchasesPerPage, #history - offset)
    for index = #rows + 1, visibleRows do rows[index] = CreateHistoryRow(index) end
    for index, row in ipairs(rows) do
      local purchase
      if index <= visibleRows then purchase = history[offset + index] end
      row.purchase = purchase
      row:SetShown(purchase ~= nil)
      if purchase then
        local columnIndex = math.floor((index - 1) / rowsPerColumn)
        local rowIndex = (index - 1) % rowsPerColumn
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", list, "TOPLEFT",
          LIST_INSET + columnIndex * (columnWidth + COLUMN_GAP), -LIST_INSET - rowIndex * rowHeight)
        row:SetSize(columnWidth, math.max(1, rowHeight - ROW_GAP))

        local item = purchase.item or ""
        local itemID = purchase.itemID or tonumber(item:match("|Hitem:(%d+)"))
        local petID = item:match("|Hbattlepet:(%d+)")
        local key = purchase.key or (petID and ("p:" .. petID)) or (itemID and tostring(itemID))
        if not key and purchase.status == "Sold" then
          itemID = C_Item.GetItemInfoInstant(item)
          key = itemID and tostring(itemID)
        end
        local icon, color = Companion.GetItemAppearance(key or "")
        row.itemID = itemID
        row.icon:SetTexture(icon)
        if item == "" and itemID then
          item = C_Item.GetItemInfo(itemID) or ("Item #%d"):format(itemID)
        end
        if item == "" and key then
          item = Companion.GetShareableItemName(key, true) or key
        end
        item = item:gsub("|H[^|]+|h%[(.-)%]|h", "%1")
        row.item:SetText((item:gsub("^%[(.*)%]$", "%1")))
        if color then
          row.item:SetTextColor(color.r, color.g, color.b)
        else
          row.item:SetTextColor(1, 1, 1)
        end
        local timestamp = date("%x %H:%M", purchase.timestamp)
        if purchase.status then
          local parts = {purchase.status}
          if purchase.quantity then parts[#parts + 1] = "×" .. purchase.quantity end
          if purchase.total then parts[#parts + 1] = GetMoneyString(purchase.total, true) end
          if purchase.unitPrice then parts[#parts + 1] = GetMoneyString(purchase.unitPrice, true) .. " / unit" end
          parts[#parts + 1] = timestamp
          row.details:SetText(table.concat(parts, "  ·  "))
        else
          row.details:SetText(("×%d  %s  ·  %s"):format(
            purchase.quantity, GetMoneyString(purchase.total, true), timestamp
          ))
        end
      end
    end
  end

  previous:SetScript("OnClick", function()
    page = page - 1
    Refresh()
  end)
  nextPage:SetScript("OnClick", function()
    page = page + 1
    Refresh()
  end)
  panel:SetScript("OnShow", function()
    page = 1
    Refresh()
  end)
  panel:SetScript("OnSizeChanged", function()
    if panel:IsVisible() then Refresh() end
  end)
  panel:RegisterEvent("GET_ITEM_INFO_RECEIVED")
  panel:SetScript("OnEvent", function(_, _, itemID, success)
    if not success or not panel:IsVisible() then
      return
    end
    for _, row in ipairs(rows) do
      if row.purchase and row.itemID == itemID then
        Refresh()
        return
      end
    end
  end)
  return function()
    if panel:IsVisible() then Refresh() end
  end
end

local function MoveBackButton(frame)
  local button = frame and frame.BackButton
  if button and not movedBackButtons[button] then
    button:ClearAllPoints()
    button:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -5, -10)
    movedBackButtons[button] = true
  end
end

function Companion.LinkItemInChat(link, itemID)
  if not ChatEdit_GetActiveWindow or not ChatEdit_GetActiveWindow() then return end
  if not link and itemID then
    local _, cachedLink = C_Item.GetItemInfo(itemID)
    link = cachedLink
  end
  if link then ChatEdit_InsertLink(link) end
end

local function AttachShoppingChartButton(frame)
  local header = frame and frame.IconAndName
  if not header or not header.Icon or header.CompanionChartButton then
    return
  end

  local button = CreateFrame("Button", nil, header)
  button:SetPoint("TOPLEFT", header, "TOPLEFT")
  -- The results table starts 10 pixels above the bottom of Auctionator's header.
  button:SetPoint("BOTTOMRIGHT", header, "BOTTOMRIGHT", 0, 12)
  button:RegisterForClicks("LeftButtonUp")
  if button.SetPassThroughButtons then
    button:SetPassThroughButtons("RightButton", "MiddleButton")
  end
  button:SetScript("OnEnter", function()
    if header.OnEnter then header:OnEnter() end
  end)
  button:SetScript("OnLeave", function()
    if header.OnLeave then header:OnLeave() end
  end)
  button:SetScript("OnClick", function()
    if IsShiftKeyDown() then
      Companion.LinkItemInChat(header.itemLink, header.itemKey and header.itemKey.itemID)
      return
    end
    Companion.OpenShoppingItemChart(header.itemKey, header.itemLink, header.Text and header.Text:GetText())
  end)
  header.CompanionChartButton = button
end

local function AttachShopping()
  AttachShoppingChartButton(AuctionatorBuyItemFrame)
  AttachShoppingChartButton(AuctionatorBuyCommodityFrame)
  if Auctionator.Shopping.PurchaseHistory then
    return
  end
  MoveBackButton(AuctionatorBuyItemFrame)
  MoveBackButton(AuctionatorBuyCommodityFrame)
  local shopping = AuctionatorShoppingFrame
  local tabs = shopping and shopping.ContainerTabs
  local lists = shopping and shopping.ListsContainer
  local results = shopping and shopping.ResultsListing
  if shopping == attachedShopping or not (tabs and lists and lists.ScrollBar and results) then
    return
  end
  attachedShopping = shopping
  tabs:ClearAllPoints()
  tabs:SetPoint("BOTTOMLEFT", lists, "TOPLEFT", 5, 0)
  results:ClearAllPoints()
  results:SetPoint("TOPLEFT", lists.ScrollBar, "TOPRIGHT", 40, 27)
  results:SetPoint("BOTTOMRIGHT", shopping, "BOTTOMRIGHT", -12, 0)
end

function Companion.SetupPurchases(panel)
  refreshPanel = Companion.SetupHistoryPanel(panel, GetHistory, "No purchases recorded yet.")
end

local function InstallModernHooks(frame)
  frame:RegisterEvent("AUCTION_HOUSE_PURCHASE_COMPLETED")
  frame:RegisterEvent("COMMODITY_PRICE_UPDATED")
  frame:RegisterEvent("COMMODITY_PRICE_UNAVAILABLE")
  frame:RegisterEvent("COMMODITY_PURCHASE_SUCCEEDED")
  frame:RegisterEvent("COMMODITY_PURCHASE_FAILED")

  hooksecurefunc(C_AuctionHouse, "PlaceBid", function(auctionID, amount)
    local auction = C_AuctionHouse.GetAuctionInfoByID(auctionID)
    if auction and auction.buyoutAmount == amount then
      Track(auctionID, auction.itemLink, auction.quantity or 1, amount, auction.itemKey and auction.itemKey.itemID)
    end
  end)
  hooksecurefunc(C_AuctionHouse, "StartCommoditiesPurchase", function()
    quote = nil
  end)
  hooksecurefunc(C_AuctionHouse, "CancelCommoditiesPurchase", function()
    quote = nil
  end)
  hooksecurefunc(C_AuctionHouse, "ConfirmCommoditiesPurchase", function(itemID, quantity)
    if quote then
      local name, link = C_Item.GetItemInfo(itemID)
      Track("commodity", link or name, quantity, quote, itemID)
      quote = nil
    end
  end)
end

local function InstallLegacyHooks(frame)
  frame:RegisterEvent("CHAT_MSG_SYSTEM")
  frame:RegisterEvent("UI_ERROR_MESSAGE")
  hooksecurefunc(Auctionator.AH, "PlaceAuctionBid", function(index, amount)
    local auction = Auctionator.AH.GetCurrentPage()[index]
    local fields = Auctionator.Constants.AuctionItemInfo
    if auction and auction.info[fields.Buyout] == amount then
      Track("legacy", auction.itemLink, auction.info[fields.Quantity], amount)
    end
  end)
end

local eventFrame = CreateFrame("Frame")
eventFrame:RegisterEvent("PLAYER_LOGIN")
eventFrame:SetScript("OnEvent", function(frame, event, first, second)
  if event == "PLAYER_LOGIN" then
    frame:RegisterEvent("AUCTION_HOUSE_SHOW")
    if Enum and Enum.PlayerInteractionType then
      frame:RegisterEvent("PLAYER_INTERACTION_MANAGER_FRAME_SHOW")
    end
    AttachShopping()
    if Auctionator.Shopping.PurchaseHistory then
      ImportModifiedHistory()
      frame:RegisterEvent("PLAYER_LOGOUT")
      return
    end

    local viewOption = Auctionator.Config.Options.SHOPPING_LAST_CONTAINER_VIEW
    if Auctionator.Config.Get(viewOption) == HISTORY_TAB then
      Auctionator.Config.Set(viewOption, Auctionator.Constants.ShoppingListViews.Lists)
    end

    frame:RegisterEvent("AUCTION_HOUSE_CLOSED")
    if Auctionator.Constants.IsLegacyAH and Auctionator.AH.PlaceAuctionBid then
      InstallLegacyHooks(frame)
    elseif C_AuctionHouse and C_AuctionHouse.GetAuctionInfoByID then
      InstallModernHooks(frame)
    end
  elseif event == "PLAYER_LOGOUT" then
    ImportModifiedHistory()
  elseif event == "AUCTION_HOUSE_SHOW" then
    C_Timer.After(0, AttachShopping)
  elseif event == "PLAYER_INTERACTION_MANAGER_FRAME_SHOW" and first == Enum.PlayerInteractionType.Auctioneer then
    C_Timer.After(0, AttachShopping)
  elseif event == "AUCTION_HOUSE_CLOSED" then
    wipe(pending)
    quote = nil
  elseif event == "AUCTION_HOUSE_PURCHASE_COMPLETED" then
    FinishPurchase(first)
  elseif event == "COMMODITY_PRICE_UPDATED" then
    quote = second
  elseif event == "COMMODITY_PRICE_UNAVAILABLE" then
    quote = nil
  elseif event == "COMMODITY_PURCHASE_SUCCEEDED" then
    FinishPurchase("commodity")
  elseif event == "COMMODITY_PURCHASE_FAILED" then
    pending.commodity = nil
    quote = nil
  elseif event == "CHAT_MSG_SYSTEM" and first == ERR_AUCTION_BID_PLACED then
    FinishPurchase("legacy")
  elseif event == "UI_ERROR_MESSAGE" and second == ERR_ITEM_NOT_FOUND then
    pending.legacy = nil
  end
end)
