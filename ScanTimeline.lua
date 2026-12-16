local _, Companion = ...
local DAY = 86400
local MAX_SCANS_PER_DAY = 48
local keptDay

local function DayKey(timestamp)
  return date("%Y-%m-%d", timestamp)
end

local function DayStart(timestamp)
  local fields = date("*t", timestamp)
  fields.hour, fields.min, fields.sec, fields.isdst = 0, 0, 0, nil
  return time(fields)
end

local function ScanStore(now)
  AUCTIONATOR_COMPANION_SCAN_TIMES = AUCTIONATOR_COMPANION_SCAN_TIMES or {}
  local store = AUCTIONATOR_COMPANION_SCAN_TIMES
  local today = DayKey(now)
  if keptDay ~= today then
    local keep = {}
    for _, day in ipairs(Companion.GetDays(now, 30)) do keep[day.key] = true end
    for day in pairs(store) do
      if not keep[day] then store[day] = nil end
    end
    keptDay = today
  end
  return store
end

function Companion.RecordScan(key, timestamp, price, supply)
  local store = ScanStore(timestamp)
  local day = DayKey(timestamp)
  local bucket = store[day] or {}
  store[day] = bucket
  local scans = bucket[key] or {}
  bucket[key] = scans
  local previous = scans[#scans]
  local low = math.min(previous and previous[4] or price, price)
  local high = math.max(previous and previous[5] or price, price)
  local index = #scans + 1
  if previous and previous[1] == timestamp then index = #scans end
  scans[index] = {timestamp, price, supply, low, high}
  if #scans > MAX_SCANS_PER_DAY then table.remove(scans, 1) end
end

function Companion.GetRecordedScanRange(day, key)
  local store = AUCTIONATOR_COMPANION_SCAN_TIMES
  local bucket = store and store[day]
  local scans = bucket and bucket[key]
  local last = scans and scans[#scans]
  if last then
    return last[4], last[5], last[1]
  end
end

function Companion.GetScanTimeline(key, day)
  local now = time()
  local store = ScanStore(now)
  local start = DayStart(day.timestamp)
  local finish = DayStart(day.timestamp + DAY)
  local playerName = UnitName("player")
  local byTime, scans = {}, {}
  local journal = AUCTIONATOR_PRICETRACKER_DB
  local trackerItem = journal and journal.schema == 2 and journal.items and journal.items[key]
  for _, row in pairs(trackerItem and trackerItem.days or {}) do
    for _, sample in ipairs(row.samples or {}) do
      local timestamp = sample.time
      if Companion.IsPrice(sample.price) and type(timestamp) == "number"
          and timestamp >= start and timestamp < finish and timestamp <= now then
        byTime[timestamp] = {timestamp = timestamp, price = sample.price, source = "PriceTracker recorded price", character = playerName}
      end
    end
  end
  local own = store[day.key]
  for _, entry in ipairs(own and own[key] or {}) do
    local timestamp, price, supply, low, high = unpack(entry, 1, 5)
    if Companion.IsPrice(price) and type(timestamp) == "number"
        and timestamp >= start and timestamp < finish and timestamp <= now then
      byTime[timestamp] = {
        timestamp = timestamp, price = price, supply = supply,
        low = low, high = high, source = "Your Auctionator scan", character = playerName,
      }
    end
  end
  for _, scan in pairs(byTime) do scans[#scans + 1] = scan end
  table.sort(scans, function(left, right) return left.timestamp < right.timestamp end)

  local low, high
  for _, scan in ipairs(scans) do
    scan.scanLow, scan.scanHigh = scan.low or scan.price, scan.high or scan.price
    low = math.min(low or scan.price, scan.scanLow)
    high = math.max(high or scan.price, scan.scanHigh)
    scan.low, scan.high = low, high
  end
  return scans
end

function Companion.GetHourlySeries(key)
  local now = time()
  local clock = date("*t", now)
  local count, hourSeconds = 24, 3600
  local firstHour = now - clock.min * 60 - clock.sec - (count - 1) * hourSeconds
  local hours = {}
  for index = 1, count do
    hours[index] = {
      timestamp = firstHour + (index - 1) * hourSeconds, hourly = true, scans = {},
    }
  end
  if not key then
    return hours
  end

  for _, day in ipairs(Companion.GetDays(now, 3)) do
    local shared, isLow, sender, scanTime, receivedAt
    if Companion.GetSharedPrice then
      shared, isLow, sender, scanTime, receivedAt = Companion.GetSharedPrice(day.key, key)
    end
    local guildHour = shared and scanTime and scanTime <= now
      and hours[math.floor((scanTime - firstHour) / hourSeconds) + 1]
    if guildHour then
      guildHour.guildPrice = {
        price = shared, character = sender, scanTimestamp = scanTime, receivedAt = receivedAt,
        source = isLow and "Guild daily low" or "Guild scan",
      }
    end
    for _, scan in ipairs(Companion.GetScanTimeline(key, day)) do
      local hour = hours[math.floor((scan.timestamp - firstHour) / hourSeconds) + 1]
      if hour then
        hour.low = math.min(hour.low or scan.price, scan.scanLow)
        hour.high = math.max(hour.high or scan.price, scan.scanHigh)
        hour.price, hour.source = scan.price, scan.source
        if scan.supply ~= nil then hour.supply = math.max(hour.supply or 0, scan.supply) end
        hour.character, hour.scanTimestamp = scan.character, scan.timestamp
        local scans = hour.scans
        scans[#scans + 1] = {
          timestamp = scan.timestamp, price = scan.price, supply = scan.supply,
          low = hour.low, high = hour.high, source = scan.source, character = scan.character,
          minuteFraction = (scan.timestamp - hour.timestamp) / hourSeconds,
        }
      end
    end
  end
  for _, hour in ipairs(hours) do
    local shared = hour.guildPrice
    if shared and not hour.price then
      hour.price, hour.source = shared.price, shared.source
      hour.character, hour.scanTimestamp, hour.receivedAt = shared.character, shared.scanTimestamp, shared.receivedAt
      hour.fromGuild = true
    end
  end
  return hours
end

function Companion.SelectScan(scans, fraction, hourly)
  local count = #scans
  if count == 0 then
    return
  end
  local index = math.min(count, math.floor(fraction * count) + 1)
  if hourly then
    local distance
    for candidate, scan in ipairs(scans) do
      local offset = math.abs(scan.minuteFraction - fraction)
      if not distance or offset <= distance then
        index, distance = candidate, offset
      end
    end
  end
  return scans[index], index
end