local _, Companion = ...
local DAY = 86400
local RETENTION = 30
local lastDay, dayBuckets, hookedDatabase

local function DayKey(timestamp)
  return date("%Y-%m-%d", timestamp)
end

function Companion.GetDays(now, count)
  local noon = date("*t", now)
  noon.hour, noon.min, noon.sec, noon.isdst = 12, 0, 0, nil
  local today = time(noon)
  local days = {}
  for index = 1, count do
    local timestamp = today - (count - index) * DAY
    days[index] = { timestamp = timestamp, key = DayKey(timestamp) }
  end
  return days
end

local function GetBucket(now)
  AUCTIONATOR_HISTORY_DAILY_SCANS = AUCTIONATOR_HISTORY_DAILY_SCANS or {}
  dayBuckets = AUCTIONATOR_HISTORY_DAILY_SCANS
  local day = DayKey(now)
  if day ~= lastDay then
    local keep = {}
    for _, entry in ipairs(Companion.GetDays(now, RETENTION)) do
      keep[entry.key] = true
    end
    for key in pairs(dayBuckets) do
      if not keep[key] then dayBuckets[key] = nil end
    end
    dayBuckets[day] = dayBuckets[day] or {}
    lastDay = day
  end
  return dayBuckets[day]
end

local function IsPrice(value)
  return type(value) == "number" and value > 0 and value <= 999999999999 and value % 1 == 0
end
Companion.IsPrice = IsPrice

function Companion.GetOwnPrice(day, key)
  local bucket = dayBuckets and dayBuckets[day]
  local price = bucket and (bucket[key] or bucket[tonumber(key)])
  if IsPrice(price) then
    return price
  end
end

local function UpstreamDay(rawDay)
  rawDay = tonumber(rawDay)
  if rawDay and rawDay >= 0 and rawDay < 100000 and rawDay % 1 == 0 then
    return DayKey(Auctionator.Constants.SCAN_DAY_0 + (rawDay + 0.5) * DAY)
  end
end

local function HasSupply(value)
  return type(value) == "number" and value >= 0 and value <= 999999999999 and value % 1 == 0
end

function Companion.GetSeries(key, count, omitShared)
  local now = time()
  GetBucket(now)
  local days = Companion.GetDays(now, count)
  if not key then
    return days
  end

  local playerName = UnitName("player")
  local byDay = {}
  for _, day in ipairs(days) do byDay[day.key] = day end
  local db = Auctionator.Database
  local history = db and db:GetPriceHistory(key) or {}
  for _, row in ipairs(history) do
    local day = byDay[UpstreamDay(row.rawDay)]
    if day and IsPrice(row.minSeen) then
      day.price, day.source = row.minSeen, "Auctionator daily low"
      if HasSupply(row.available) then day.supply = row.available end
      day.low = row.minSeen
      day.high = IsPrice(row.maxSeen) and math.max(row.minSeen, row.maxSeen) or nil
    end
  end

  local journal = AUCTIONATOR_PRICETRACKER_DB
  local trackerItem = journal and journal.schema == 2 and journal.items and journal.items[key]
  for rawDay, row in pairs(trackerItem and trackerItem.days or {}) do
    local day = byDay[UpstreamDay(rawDay)]
    if day then
      if HasSupply(row.available) then day.supply = math.max(day.supply or 0, row.available) end
      local latest
      for _, sample in ipairs(row.samples or {}) do
        if IsPrice(sample.price) and type(sample.time) == "number" and sample.time <= now
            and (not latest or sample.time > latest.time) then
          latest = sample
        end
      end
      if IsPrice(row.minSeen) then day.low = math.min(day.low or row.minSeen, row.minSeen) end
      if IsPrice(row.maxSeen) then day.high = math.max(day.high or row.maxSeen, row.maxSeen) end
      local fallback = row.upstreamMin or row.minSeen
      if latest then
        day.price, day.source, day.character = latest.price, "PriceTracker latest sample", playerName
        day.scanTimestamp = latest.time
        day.low = math.min(day.low or latest.price, latest.price)
        day.high = math.max(day.high or latest.price, latest.price)
      elseif IsPrice(fallback) then
        day.price, day.source, day.character = fallback, "PriceTracker daily low", nil
      end
    end
  end

  for _, day in ipairs(days) do
    local own = Companion.GetOwnPrice(day.key, key)
    local shared, sharedIsLow, sender, scanTimestamp, receivedAt
    if not omitShared and Companion.GetSharedPrice then
      shared, sharedIsLow, sender, scanTimestamp, receivedAt = Companion.GetSharedPrice(day.key, key)
      if shared then
        day.guildPrice = {price = shared, character = sender, scanTimestamp = scanTimestamp, receivedAt = receivedAt}
      end
    end
    local accountPrice, character, accountTime, supply, accountLow, accountHigh
    if not omitShared and Companion.GetAccountScanRange then
      accountPrice, character, accountTime, supply, accountLow, accountHigh = Companion.GetAccountScanRange(day.key, key)
    end
    local ownLow, ownHigh, ownTime
    if own then ownLow, ownHigh, ownTime = Companion.GetRecordedScanRange(day.key, key) end
    if accountPrice then
      day.low = math.min(day.low or accountLow, accountLow)
      day.high = math.max(day.high or accountHigh, accountHigh)
      if not supply then supply = day.supply end
      if supply then day.supply = math.max(day.supply or 0, supply) end
    end
    if own and (not accountTime or ownTime and ownTime >= accountTime) then
      day.scanTimestamp = ownTime
      day.price, day.source, day.character = own, "Your latest scan", playerName
      day.low = math.min(day.low or own, ownLow or own)
      day.high = math.max(day.high or own, ownHigh or own)
    elseif accountPrice and (not day.scanTimestamp or accountTime >= day.scanTimestamp) then
      day.price, day.source, day.character = accountPrice, "Account Auctionator scan", character
      day.scanTimestamp = accountTime
    elseif shared and day.source ~= "PriceTracker latest sample" and (not sharedIsLow or not day.price) then
      day.price, day.character, day.fromGuild = shared, sender, true
      day.scanTimestamp, day.receivedAt = scanTimestamp, receivedAt
      day.source = sharedIsLow and "Guild daily low" or "Guild scans (lowest received)"
    end
    if not omitShared and Companion.GetGuildTimedScans then
      local summary = Companion.GetGuildDailySummary and Companion.GetGuildDailySummary(day.key, key)
      if summary then
        day.low = math.min(day.low or summary.low, summary.low)
        day.high = math.max(day.high or summary.high, summary.high)
        if summary.supply ~= nil then day.supply = math.max(day.supply or 0, summary.supply) end
        if not day.price then
          day.price, day.character, day.fromGuild = summary.price, summary.character, true
          day.source = "Guild daily summary"
        end
      end
      for _, scan in ipairs(Companion.GetGuildTimedScans(day.key, key) or {}) do
        day.low = math.min(day.low or scan.price, scan.price)
        day.high = math.max(day.high or scan.price, scan.price)
        if scan.supply ~= nil then day.supply = math.max(day.supply or 0, scan.supply) end
        if not day.price or not day.scanTimestamp or scan.timestamp > day.scanTimestamp then
          day.price, day.scanTimestamp = scan.price, scan.timestamp
          day.source, day.character, day.fromGuild = scan.source, scan.character, true
          day.receivedAt = nil
        end
      end
    end
  end
  return days
end

function Companion.IterateShareableKeys()
  local unique, keys = {}, {}
  local function Add(source)
    for key in pairs(source or {}) do
      key = tostring(key)
      if not unique[key] then
        unique[key] = true
        keys[#keys + 1] = key
      end
    end
  end
  GetBucket(time())
  local db = Auctionator.Database
  Add(db and db.db)
  local journal = AUCTIONATOR_PRICETRACKER_DB
  Add(journal and journal.schema == 2 and journal.items)
  for _, bucket in pairs(dayBuckets) do Add(bucket) end

  local index = 0
  return function()
    index = index + 1
    return keys[index]
  end
end

function Companion.RecordItemPrice(key, price, supply)
  if not key or not IsPrice(price) then
    return
  end
  key = tostring(key)
  local now = time()
  GetBucket(now)[key] = price
  Companion.RecordScan(key, now, price, HasSupply(supply) and supply or nil)
  Companion.LearnScannedItem(key)
  if Companion.OnPriceUpdated then Companion.OnPriceUpdated(key) end
end

local function AttachDatabase()
  local db = Auctionator.Database
  if not db or db == hookedDatabase then
    return
  end
  hookedDatabase = db
  local getFirstPrice = db.GetFirstPrice
  function db:GetFirstPrice(keys)
    local now = time()
    local days = Companion.GetDays(now, 2)
    for _, key in ipairs(keys) do
      local shared = Companion.GetRecentGuildPrice(key, now, days, self)
      if shared then return shared end
      if self:GetPrice(key) then break end
    end
    return getFirstPrice(self, keys)
  end
  hooksecurefunc(db, "SetPrice", function(_, key, price, supply)
    Companion.RecordItemPrice(key, price, supply)
  end)
end

hooksecurefunc(Auctionator.Variables, "InitializeDatabase", AttachDatabase)
local frame = CreateFrame("Frame")
frame:RegisterEvent("PLAYER_LOGIN")
frame:SetScript("OnEvent", function()
  GetBucket(time())
  AttachDatabase()
end)
