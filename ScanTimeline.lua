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

local function MarketTimelines()
  local name, realm = UnitFullName("player")
  if not name then return end
  local market = GetNormalizedRealmName() .. ":" .. (UnitFactionGroup("player") or "")
  local character = name .. " " .. (realm and realm ~= "" and realm or GetNormalizedRealmName())
  AUCTIONATOR_COMPANION_ACCOUNT_TIMELINES = AUCTIONATOR_COMPANION_ACCOUNT_TIMELINES or {}
  local markets = AUCTIONATOR_COMPANION_ACCOUNT_TIMELINES
  markets[market] = markets[market] or {}
  return markets[market], character
end

local function ScanStore(now)
  local timelines, character = MarketTimelines()
  if not timelines then
    AUCTIONATOR_COMPANION_SCAN_TIMES = AUCTIONATOR_COMPANION_SCAN_TIMES or {}
    return AUCTIONATOR_COMPANION_SCAN_TIMES
  end

  if not timelines[character] then timelines[character] = {} end
  local store = timelines[character]
  local today = DayKey(now)
  if keptDay ~= today then
    local keep = {}
    for _, day in ipairs(Companion.GetDays(now, 30)) do keep[day.key] = true end
    for _, days in pairs(timelines) do
      for day in pairs(days) do
        if not keep[day] then days[day] = nil end
      end
    end
    for day, bucket in pairs(AUCTIONATOR_COMPANION_SCAN_TIMES or {}) do
      if keep[day] and not store[day] then store[day] = bucket end
    end
    keptDay = today
  end
  return store
end

local login = CreateFrame("Frame")
login:RegisterEvent("PLAYER_LOGIN")
login:SetScript("OnEvent", function() ScanStore(time()) end)

function Companion.RecordScan(key, timestamp, price, supply)
  local store = ScanStore(timestamp)
  local day = DayKey(timestamp)
  local bucket = store[day]
  if not bucket then
    bucket = {}
    store[day] = bucket
  end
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
  local store = ScanStore(time())
  local bucket = store[day]
  local scans = bucket and bucket[key]
  local last = scans and scans[#scans]
  if last then
    return last[4], last[5], last[1]
  end
end

function Companion.GetAccountScanRange(day, key)
  local timelines, current = MarketTimelines()
  local latest, character, low, high
  for name, days in pairs(timelines or {}) do
    if name ~= current then
      local bucket = days[day]
      local scans = bucket and (bucket[key] or bucket[tonumber(key)])
      local last = scans and scans[#scans]
      if last then
        low = math.min(low or last[2], last[4] or last[2])
        high = math.max(high or last[2], last[5] or last[2])
        if not latest or last[1] > latest[1] then latest, character = last, name end
      end
    end
  end
  if latest then return latest[2], character, latest[1], latest[3], low, high end
end

function Companion.GetScanTimeline(key, day, includeAccount, localOnly)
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
  local function AddScans(bucket, character, source, skipExisting)
    for _, entry in ipairs(bucket and (bucket[key] or bucket[tonumber(key)]) or {}) do
      local timestamp, price, supply, low, high = unpack(entry, 1, 5)
      if Companion.IsPrice(price) and type(timestamp) == "number"
          and timestamp >= start and timestamp < finish and timestamp <= now
          and (not skipExisting or not byTime[timestamp]) then
        byTime[timestamp] = {
          timestamp = timestamp, price = price, supply = supply,
          low = low, high = high, source = source, character = character,
        }
      end
    end
  end
  AddScans(store[day.key], playerName, "Your Auctionator scan")
  if includeAccount then
    local timelines, current = MarketTimelines()
    for character, days in pairs(timelines or {}) do
      if character ~= current then
        AddScans(days[day.key], character, "Account Auctionator scan", true)
      end
    end
  end
  if not localOnly and Companion.GetGuildTimedScans then
    for _, scan in ipairs(Companion.GetGuildTimedScans(day.key, key) or {}) do
      if scan.timestamp >= start and scan.timestamp < finish and scan.timestamp <= now and not byTime[scan.timestamp] then
        byTime[scan.timestamp] = {
          timestamp = scan.timestamp, price = scan.price, supply = scan.supply,
          source = scan.source, character = scan.character, fromGuild = true,
        }
      end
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
    for _, scan in ipairs(Companion.GetScanTimeline(key, day, true)) do
      local hour = hours[math.floor((scan.timestamp - firstHour) / hourSeconds) + 1]
      if hour then
        hour.low = math.min(hour.low or scan.price, scan.price)
        hour.high = math.max(hour.high or scan.price, scan.price)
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
