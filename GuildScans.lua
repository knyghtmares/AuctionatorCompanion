local _, Companion = ...
local PREFIX = "ACompHistory3"
local MESSAGE_LIMIT = 230
local IDLE_TIMEOUT = 20
local SEND_INTERVAL = 0.35
local HEARTBEAT_INTERVAL = 8
local SEND_FAILURE_TIMEOUT = 10
local pending, outgoing, lastRequest
local registered
local indexedStore, indexedDay, sharedNames

local function Market()
  return GetNormalizedRealmName() .. ":" .. (UnitFactionGroup("player") or "")
end

local function SenderKey(name)
  return (name:lower():gsub("[%s%-]", ""))
end

local function IsOwnSender(sender)
  local name, realm = UnitFullName("player")
  if not sender or not name then return false end
  if not realm or realm == "" then realm = GetNormalizedRealmName() end
  local key = SenderKey(sender)
  return key == SenderKey(name) or key == SenderKey(name .. realm)
end

local function ConnectedMarket()
  local realm = Auctionator.State and Auctionator.State.CurrentRealm
  if type(realm) ~= "string" or realm == "" then
    return ""
  end
  return (realm:lower():gsub("[%s|]", ""))
end

local function IsField(value)
  return type(value) == "string" and #value > 0 and #value <= 100 and not value:find("[|,;%c]")
end

local function GuildStore()
  local guild, _, _, realm = GetGuildInfo("player")
  if not guild then
    return
  end
  AUCTIONATOR_COMPANION_GUILD_HISTORY = AUCTIONATOR_COMPANION_GUILD_HISTORY or {}
  local id = Market() .. ":" .. (realm or GetNormalizedRealmName()) .. ":" .. guild
  local store = AUCTIONATOR_COMPANION_GUILD_HISTORY[id]
  if not store then
    store = { days = {} }
    AUCTIONATOR_COMPANION_GUILD_HISTORY[id] = store
  end
  local today = date("%Y-%m-%d", time())
  if store.today ~= today then
    local keep = {}
    for _, day in ipairs(Companion.GetDays(time(), 30)) do keep[day.key] = true end
    for day in pairs(store.days) do
      if not keep[day] then store.days[day] = nil end
    end
    store.today = today
  end
  return store
end

function Companion.GetSharedPrice(day, key)
  local store = GuildStore()
  local bucket = store and store.days[day]
  local entry = bucket and bucket[key]
  if entry then
    return entry.price, entry.isLow, entry.sender, entry.scanTimestamp, entry.receivedAt
  end
end

function Companion.ForEachSharedItemName(callback)
  local store = GuildStore()
  if not store then
    return
  end
  if indexedStore ~= store or indexedDay ~= store.today or not sharedNames then
    indexedStore, indexedDay, sharedNames = store, store.today, {}
    for _, bucket in pairs(store.days) do
      for key, entry in pairs(bucket) do
        if entry.name then sharedNames[key] = entry.name end
      end
    end
  end
  for key, name in pairs(sharedNames) do callback(key, name) end
end

function Companion.FindSharedItemKey(query)
  local match, ambiguous
  Companion.ForEachSharedItemName(function(key, name)
    if name:lower() == query then
      if match and match ~= key then ambiguous = true end
      match = key
    end
  end)
  if ambiguous then
    return nil, true
  end
  return match
end

local function Send(payload)
  if #payload > MESSAGE_LIMIT then
    return false
  end
  local result = C_ChatInfo.SendAddonMessage(PREFIX, payload, "GUILD")
  local enum = Enum and Enum.SendAddonMessageResult
  if type(result) == "number" then
    return result == (enum and enum.Success or 0)
  end
  return result ~= false
end

local function CountLabel(import)
  return ("%d items, %d item-day prices"):format(import.itemCount, import.priceCount)
end

function Companion.RequestShared(onProgress)
  if not registered or not IsInGuild() or not GuildStore() then
    return "Guild messaging is unavailable."
  end
  if pending then
    return "A guild import is already running."
  end
  local now = GetTime()
  if lastRequest and now - lastRequest < IDLE_TIMEOUT then
    return "Try again in a few seconds."
  end
  lastRequest = now
  local nonce = ("%08x%04x"):format(math.floor(time() % 2147483647), math.random(0, 65535))
  local days = {}
  for _, day in ipairs(Companion.GetDays(time(), 30)) do days[day.key] = true end
  local import = {
    nonce = nonce, active = {}, senders = {}, days = days, seen = {}, itemCount = 0, priceCount = 0,
    started = now, lastActivity = now, lastUpdate = now, progress = onProgress,
    received = 0, saved = 0,
  }
  pending = import
  if not Send(table.concat({"Q", Market(), nonce, ConnectedMarket()}, "|")) then
    pending, lastRequest = nil, nil
    return "WoW could not send the guild request. Try again shortly."
  end
  C_Timer.NewTicker(2, function(ticker)
    if pending ~= import then ticker:Cancel(); return end
    local current = GetTime()
    if current - import.lastActivity >= IDLE_TIMEOUT or
        (import.hadSender and not next(import.active) and current - import.started >= 6) then
      local active = next(import.active)
      pending = nil
      ticker:Cancel()
      local partial = active ~= nil or import.failed
      for _, sender in pairs(import.senders) do
        if sender.expected and sender.count ~= sender.expected then partial = true end
      end
      local message
      if import.received > 0 then
        local saved = import.saved
        if partial then
          message = ("Import incomplete. Saved %d price updates."):format(saved)
        elseif saved == 0 then
          message = "Guild prices received. Existing prices were kept."
        else
          message = ("Guild import complete. Saved %d price updates."):format(saved)
        end
      elseif import.failed then
        message = "A guildmate replied, but WoW could not complete the transfer."
      elseif import.hadSender then
        message = "Guildmates replied, but no compatible price records arrived."
      elseif import.otherMarket then
        message = "Guildmates replied from a different Auction House market."
      elseif import.busy then
        message = "Guildmates are busy sending another import. Try again shortly."
      else
        message = "No guildmates replied. They must be online and running Companion."
      end
      import.progress(message, nil, not partial and import.hadSender == true and next(import.senders) ~= nil)
    end
  end)
  return "Waiting for guild scan history across all items.", true
end

local function ExportRecords()
  local nextKey = Companion.IterateShareableKeys()
  return coroutine.wrap(function()
    for key in nextKey do
      if IsField(key) then
        local name = Companion.GetShareableItemName(key)
        if not IsField(name) then name = "" end
        local records = {}
        for _, day in ipairs(Companion.GetSeries(key, 30, true)) do
          if day.price then
            local source = (day.source == "Your latest scan" or day.source == "PriceTracker latest sample")
              and "S" or "L"
            local record = ("%s%s%.0f"):format(day.key:gsub("-", ""), source, day.price)
            if day.scanTimestamp then record = record .. ("@%.0f"):format(day.scanTimestamp) end
            records[#records + 1] = record
          end
        end
        coroutine.yield(key, name, records)
      else
        coroutine.yield()
      end
    end
    coroutine.yield(false)
  end)
end

local function StartExport(nonce, market)
  if outgoing then
    Send(table.concat({"X", market, nonce, "busy"}, "|"))
    return
  end
  local dataPrefix = table.concat({"D", market, nonce}, "|")
  local begin = table.concat({"B", market, nonce}, "|")
  local iterator = ExportRecords()
  local key, name, records, index
  local packets, complete, announced = {}, false, false
  local sent = 0
  local retryAt, firstFailure, retryDelay
  local lastSignal = GetTime()
  outgoing = true
  Send(begin)

  C_Timer.NewTicker(SEND_INTERVAL, function(ticker)
    local function Stop()
      ticker:Cancel()
      outgoing = nil
    end
    local function Fail()
      Send(table.concat({"X", market, nonce, "failed"}, "|"))
      Stop()
    end
    if not IsInGuild() then Stop(); return end
    local now = GetTime()
    if retryAt and now < retryAt then return end

    if not complete then
      for _ = 1, 16 do
        local header = dataPrefix .. "|" .. (#packets + 1) .. "|"
        local payload = header
        -- Bound the number of database keys examined per tick and the packet size.
        for _ = 1, 40 do
          if not records or index > #records then
            local ok
            ok, key, name, records = pcall(iterator)
            if not ok then Fail(); return end
            index = 1
            if key == false then
              complete = true
              break
            end
          end
          if records and records[index] then
            local rowHeader = key .. "," .. name .. ","
            local sample = records[index]
            if #header + #rowHeader + #sample + 1 > MESSAGE_LIMIT then
              name = ""
              rowHeader = key .. ",,"
            end
            if #header + #rowHeader + #sample + 1 > MESSAGE_LIMIT then
              index = index + 1
            else
              if #payload + #rowHeader + #sample + 1 > MESSAGE_LIMIT then break end
              payload = payload .. rowHeader .. sample
              index = index + 1
              while records[index] and #payload + #records[index] + 2 <= MESSAGE_LIMIT do
                payload = payload .. "," .. records[index]
                index = index + 1
              end
              payload = payload .. ";"
            end
          end
        end
        if payload ~= header then packets[#packets + 1] = payload end
        if complete or payload == header then break end
      end
    end

    local payload
    if complete then
      if not announced then
        payload = begin .. "|" .. #packets
      else
        payload = packets[sent + 1] or table.concat({"E", market, nonce, sent}, "|")
      end
    elseif now - lastSignal >= HEARTBEAT_INTERVAL then
      payload = begin
    end
    if not payload then return end

    if Send(payload) then
      lastSignal = now
      retryAt, firstFailure, retryDelay = nil, nil, nil
      if complete then
        if not announced then
          announced = true
        elseif sent < #packets then
          sent = sent + 1
        else
          Stop()
        end
      end
    else
      firstFailure = firstFailure or now
      if now - firstFailure >= SEND_FAILURE_TIMEOUT then
        Fail()
      else
        retryDelay = math.min(2, (retryDelay or SEND_INTERVAL) * 2)
        retryAt = now + retryDelay
      end
    end
  end)
end

local function ReadPrices(import, data, sender)
  local store = GuildStore()
  if not store then
    return
  end
  local receivedAt = time()
  for key, name, samples in data:gmatch("([^,;]+),([^,;]*),([^;]+);") do
    if IsField(key) and (name == "" or IsField(name)) then
      for record in samples:gmatch("[^,]+") do
        local year, month, day, source, price, timestamp = record:match("^(%d%d%d%d)(%d%d)(%d%d)([SL])(%d+)@?(%d*)$")
        if year then
          local dateKey = year .. "-" .. month .. "-" .. day
          price = tonumber(price)
          timestamp = tonumber(timestamp)
          if timestamp and (timestamp < receivedAt - 32 * 86400 or timestamp > receivedAt + 300) then
            timestamp = nil
          end
          if import.days[dateKey] and Companion.IsPrice(price) then
            import.received = import.received + 1
            local bucket = store.days[dateKey] or {}
            store.days[dateKey] = bucket
            local old = bucket[key]
            local isLow = source == "L"
            local samePrice = old and old.price == price and old.isLow == isLow
            local newer = samePrice and timestamp and (not old.scanTimestamp or timestamp > old.scanTimestamp)
            if not old or IsOwnSender(old.sender) or (old.isLow and not isLow) or (old.isLow == isLow and price < old.price) or newer then
              bucket[key] = {
                price = price, isLow = isLow, name = name ~= "" and name or (old and old.name),
                sender = sender, scanTimestamp = timestamp, receivedAt = receivedAt,
              }
              import.saved = import.saved + 1
            else
              if name ~= "" and not old.name then old.name = name end
              if not old.sender and samePrice then
                old.sender, old.receivedAt = sender, receivedAt
              end
            end
            if indexedStore == store and sharedNames and name ~= "" then sharedNames[key] = name end
            if not import.seen[key] then
              import.seen[key] = {}
              import.itemCount = import.itemCount + 1
            end
            if not import.seen[key][dateKey] then
              import.seen[key][dateKey] = true
              import.priceCount = import.priceCount + 1
            end
          end
        end
      end
    end
  end
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:SetScript("OnEvent", function(self, event, prefix, message, channel, sender)
  if event == "PLAYER_LOGIN" then
    if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix and C_ChatInfo.SendAddonMessage then
      registered = C_ChatInfo.RegisterAddonMessagePrefix(PREFIX)
      if registered then self:RegisterEvent("CHAT_MSG_ADDON") end
    end
    return
  end
  if prefix ~= PREFIX or channel ~= "GUILD" or #message > MESSAGE_LIMIT then
    return
  end
  if not sender or IsOwnSender(sender) then return end
  local kind, market, nonce, data = message:match("^([QBDEX])|([^|]+)|(%x+)|?(.*)$")
  if not nonce or #nonce ~= 12 then
    return
  end
  if kind == "Q" then
    if market == Market() or (data ~= "" and data == ConnectedMarket()) then
      StartExport(nonce, market)
    else
      Send(table.concat({"X", market, nonce, "market"}, "|"))
    end
    return
  end
  local import = pending
  if market ~= Market() or not import or nonce ~= import.nonce then
    return
  end
  if kind == "X" then
    if data == "market" then import.otherMarket = true end
    if data == "busy" then import.busy = true end
    if data == "failed" then
      import.hadSender, import.failed = true, true
      import.active[sender] = nil
    end
    return
  end
  local now = GetTime()
  import.lastActivity = now
  local stream = import.senders[sender] or { count = 0, seen = {} }
  import.senders[sender] = stream
  if kind == "B" then stream.total = tonumber(data) or stream.total end
  if kind == "B" or kind == "D" then
    if not import.hadSender then import.progress("Guildmate connected. Receiving saved prices...") end
    import.hadSender = true
    if not stream.expected then import.active[sender] = true end
  elseif kind == "E" then
    stream.expected = tonumber(data)
    import.active[sender] = nil
  end
  if kind == "D" then
    local index, payload = data:match("^(%d+)|(.+)$")
    index = tonumber(index)
    if not index or stream.seen[index] then
      return
    end
    stream.seen[index] = true
    stream.count = stream.count + 1
    ReadPrices(import, payload, sender)
    if stream.count == 1 or now - import.lastUpdate >= 0.5 then
      import.lastUpdate = now
      local received, total, measurable = 0, 0, true
      for _, peer in pairs(import.senders) do
        local expected = peer.expected or peer.total
        if not expected then
          measurable = false
          break
        end
        received = received + peer.count
        total = total + expected
      end
      local percent = measurable and total > 0 and math.min(99, math.floor(received * 100 / total))
      import.progress("Importing guild scans: " .. CountLabel(import) .. ".", percent)
    end
  end
end)

Companion.GuildTransfer = {
  store = GuildStore, market = Market, connected = ConnectedMarket,
  own = IsOwnSender, validKey = IsField, read = ReadPrices,
}
