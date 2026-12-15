local _, Companion = ...
local provider, activeSearch

function Companion.ReadAuctionResult(row, callback)
  local utilities = Auctionator.Utilities
  local entry = row.entries and row.entries[1]
  local link = row.itemLink or (entry and entry.itemLink) or row.itemString
  local name = row.plainItemName or row.name or row.itemName
    or (link and link:match("%[(.-)%]"))

  local function Finish(keys, displayName)
    local key = keys and keys[1]
    if key then
      key = tostring(key)
      if displayName then Companion.RememberLiveItem(key, displayName, link) end
      Companion.LearnScannedItem(key)
    end
    callback(key, displayName, row.minPrice, row.totalQuantity, link)
  end

  if row.itemKey and row.itemKey.itemID == 0 and (row.itemKey.battlePetSpeciesID or 0) == 0 then
    callback()
  elseif row.itemKey and utilities.DBKeyFromItemKey then
    local info = C_AuctionHouse and C_AuctionHouse.GetItemKeyInfo and C_AuctionHouse.GetItemKeyInfo(row.itemKey)
    utilities.DBKeyFromItemKey(row.itemKey, function(keys)
      Finish(keys, name or (info and info.itemName))
    end)
  elseif link and utilities.DBKeyFromLink then
    utilities.DBKeyFromLink(link, function(keys) Finish(keys, name) end)
  else
    callback()
  end
end

local function LearnRows(rows, callback, isCurrent)
  local results, seen = {}, {}
  local remaining = #rows
  if remaining == 0 then callback(results); return end
  for _, row in ipairs(rows) do
    Companion.ReadAuctionResult(row, function(key, name, price, supply, link)
      if not isCurrent() then
        return
      end
      if key and not seen[key] then
        seen[key] = true
        if Companion.IsPrice(price) then Companion.RecordItemPrice(key, price, supply) end
        results[#results + 1] = {key = key, name = name, link = link}
      end
      remaining = remaining - 1
      if remaining == 0 then callback(results) end
    end)
  end
end

local function FinishSearch(rows)
  local search = activeSearch
  if not search then
    return
  end
  LearnRows(rows, function(results)
    activeSearch = nil
    search.complete(results)
  end, function() return activeSearch == search end)
end

function Companion.CancelLiveItemSearch()
  if not activeSearch then
    return
  end
  activeSearch = nil
  provider:AbortSearch()
end

function Companion.LiveItemSearch(query, callback)
  if activeSearch or (AuctionatorShoppingFrame and AuctionatorShoppingFrame.searchRunning) then
    return "An Auction House search is already running."
  end
  if #query < 2 or query:find("[;^|%c]") then
    return "Enter an item name to search live."
  end
  if not AuctionatorDirectSearchProviderMixin then
    return "Live search is unavailable with this Auctionator build."
  end
  if not provider then
    provider = CreateFrame("Frame", nil, UIParent, "AuctionatorDirectSearchProviderTemplate")
    provider:InitSearch(FinishSearch)
  end

  local search = { complete = callback }
  activeSearch = search
  local started = pcall(provider.Search, provider, {query}, {searchAllPages = true})
  if not started then
    Companion.CancelLiveItemSearch()
    return "Couldn’t start the live Auction House search."
  end
  C_Timer.After(35, function()
    if activeSearch ~= search then
      return
    end
    Companion.CancelLiveItemSearch()
    callback(nil, "Live search didn’t finish. Try again.")
  end)
end

local observer = {}
function observer:ReceiveEvent(_, rows)
  for _, row in ipairs(rows or {}) do Companion.ReadAuctionResult(row, function() end) end
end
Auctionator.EventBus:Register(observer, {Auctionator.Shopping.Tab.Events.SearchEnd})
