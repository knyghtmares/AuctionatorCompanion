local _, Companion = ...
local REQUESTS_PER_TICK = 12
local pending, queue = {}, {}
local queueHead, queueTail = 1, 0
local loader, primed

local function LearnedItems()
  AUCTIONATOR_COMPANION_ITEM_NAMES = AUCTIONATOR_COMPANION_ITEM_NAMES or {}
  local locale = GetLocale()
  local items = AUCTIONATOR_COMPANION_ITEM_NAMES[locale]
  if not items then
    items = {}
    AUCTIONATOR_COMPANION_ITEM_NAMES[locale] = items
  end
  return items
end

function Companion.GetItemMetadata(key)
  return LearnedItems()[key]
end

function Companion.ForEachItemMetadata(callback)
  local learned = LearnedItems()
  for key, item in pairs(learned) do callback(key, item.name) end
end

local function ItemID(key)
  return tonumber(key) or tonumber(key:match("^g[r]?:(%d+)"))
end

local function LocalMetadata(key, itemID)
  local name, _, quality, _, _, _, _, _, _, icon = C_Item.GetItemInfo(itemID)
  if not name then
    return
  end
  local suffixKey = key:match("^gr:%d+:(.+)$")
  if suffixKey then
    local labels = Auctionator.Utilities.SuffixLabels
    local suffix = labels and labels[tonumber(suffixKey)] or suffixKey
    if not suffix or suffix:match("^%d+$") then
      return
    end
    name = name .. " " .. suffix
  end
  return { name = name, quality = quality, icon = icon }
end

local function Remember(key, item)
  local known = Companion.GetItemMetadata(key)
  if not known or known.name ~= item.name or known.quality ~= item.quality or known.icon ~= item.icon or known.link ~= item.link then
    LearnedItems()[key] = item
    if Companion.OnItemNameLearned then Companion.OnItemNameLearned() end
  end
end

function Companion.RememberSelectedItem(key, name)
  if type(name) ~= "string" or name == "" or Companion.GetItemMetadata(key) then
    return
  end
  local itemID = ItemID(key)
  Remember(key, (itemID and LocalMetadata(key, itemID)) or { name = name })
end

function Companion.RememberLiveItem(key, name, link)
  if type(name) ~= "string" or name == "" then
    return
  end
  local itemID = ItemID(key)
  local item = (itemID and LocalMetadata(key, itemID)) or {}
  local old = Companion.GetItemMetadata(key)
  item.name = name
  item.quality = item.quality or (old and old.quality)
  item.icon = item.icon or (old and old.icon)
  item.link = link or (old and old.link)
  Remember(key, item)
end

local function ReadNext(ticker)
  for _ = 1, REQUESTS_PER_TICK do
    if queueHead > queueTail then
      ticker:Cancel()
      loader = nil
      queueHead, queueTail = 1, 0
      return
    end
    local itemID = queue[queueHead]
    queue[queueHead] = nil
    queueHead = queueHead + 1
    if pending[itemID] then C_Item.RequestLoadItemDataByID(itemID) end
  end
end

function Companion.LearnScannedItem(key)
  if Companion.GetItemMetadata(key) then
    return
  end
  local itemID = ItemID(key)
  if not itemID then
    return
  end
  local cached = C_Item.IsItemDataCachedByID and C_Item.IsItemDataCachedByID(itemID)
  if cached then
    local item = LocalMetadata(key, itemID)
    if item then Remember(key, item) end
    return
  end
  if not C_Item.RequestLoadItemDataByID then
    return
  end

  local keys = pending[itemID]
  if keys == false then
    return
  end
  if not keys then
    keys = {}
    pending[itemID] = keys
    queueTail = queueTail + 1
    queue[queueTail] = itemID
    if not loader then loader = C_Timer.NewTicker(0.75, ReadNext) end
  end
  keys[key] = true
end

function Companion.PrimeItemNames()
  if primed then
    return
  end
  primed = true
  for key in Companion.IterateShareableKeys() do Companion.LearnScannedItem(key) end
end

local events = CreateFrame("Frame")
events:RegisterEvent("GET_ITEM_INFO_RECEIVED")
events:SetScript("OnEvent", function(_, _, itemID, success)
  local keys = pending[itemID]
  if not keys then
    return
  end
  if success then pending[itemID] = nil else pending[itemID] = false end
  if not success then
    return
  end
  for key in pairs(keys) do
    local item = LocalMetadata(key, itemID)
    if item then Remember(key, item) end
  end
end)
