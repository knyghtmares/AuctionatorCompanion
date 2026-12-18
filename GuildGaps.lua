local _, Companion = ...
local guild = Companion.GuildTransfer
local PREFIX = "ACompGaps4"
local LIMIT = 230
local current, serving, registered, sourceSearch
local sourceNames = {}
local alphabet = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz-_"
local digits = {}
for i = 1, #alphabet do digits[alphabet:sub(i, i)] = i - 1 end

-- Five payload bits per printable character. Bit 5 means another digit follows.
local function Encode(value)
  local result = ""
  repeat
    local digit = value % 32
    value = math.floor(value / 32)
    if value > 0 then digit = digit + 32 end
    result = result .. alphabet:sub(digit + 1, digit + 1)
  until value == 0
  return result
end

local function Decode(text, pos)
  local value, factor = 0, 1
  for i = pos, math.min(#text, pos + 9) do
    local digit = digits[text:sub(i, i)]
    if not digit then return end
    value = value + digit % 32 * factor
    if digit < 32 then return value, i + 1 end
    factor = factor * 32
  end
end

local function Send(msg)
  if #msg > LIMIT then return false end
  local result = C_ChatInfo.SendAddonMessage(PREFIX, msg, "GUILD")
  if type(result) ~= "number" then return result ~= false end
  local codes = Enum and Enum.SendAddonMessageResult
  return result == (codes and codes.Success or 0)
end

local function ValidNameQuery(query)
  return type(query) == "string" and #query >= 2 and #query <= 120
    and query:find("[^%s*]") and not query:find("[%c|]")
end

local function Token()
  return ("%04x%04x"):format(math.random(0, 65535), math.random(0, 65535))
end

-- Build the same daily prices used by the original exporter in short slices.
local function Build(job)
  local nextKey
  if job.target then
    local key = job.target
    nextKey = function()
      local result = key
      key = nil
      return result
    end
  else
    nextKey = Companion.IterateShareableKeys()
  end
  local query = job.nameQuery and Companion.CreateFetchMatcher(job.nameQuery)
  local days = {}
  local requestedDays = Companion.GetDays(time(), job.range)
  for _, day in ipairs(requestedDays) do
    days[day.key] = {keys = {}, prices = {}, hash = 0}
  end
  local function Slice()
    if job ~= current and job ~= serving then return end
    for i = 1, 60 do
      local key = nextKey()
      if not key then
        job.index = days
        return
      end
      if guild.validKey(key) and (not query or query(key, Companion.GetShareableItemName)) then
        if job.timed then
          if job.target or query then
            local ok, series = pcall(Companion.GetSeries, key, job.range, true)
            if ok then
              for _, row in ipairs(series) do
                local day = days[row.key]
                if day and Companion.IsPrice(row.price) then
                  local summary = "0:" .. key
                  day.keys[#day.keys + 1] = summary
                  day.prices[summary] = Encode(row.price * 2) .. "0"
                    .. Encode(row.supply and math.floor(row.supply) + 1 or 0)
                    .. Encode(row.low or row.price) .. Encode(row.high or row.price)
                end
              end
            else
              job.skipped = true
            end
          end
          for _, entry in ipairs(requestedDays) do
            local day = days[entry.key]
            local ok, scans = pcall(Companion.GetScanTimeline, key, entry, true, true)
            if not ok then
              job.skipped = true
            else
              for _, scan in ipairs(scans) do
                local wireKey = scan.timestamp .. ":" .. key
                if guild.validKey(wireKey) then
                  local supply = scan.supply and math.floor(scan.supply) + 1 or 0
                  day.keys[#day.keys + 1] = wireKey
                  day.prices[wireKey] = Encode(scan.price * 2 + 1) .. Encode(scan.timestamp) .. Encode(supply)
                else
                  job.skipped = true
                end
              end
            end
          end
        else
          local ok, series = pcall(Companion.GetSeries, key, job.range, true)
          if not ok then
            job.skipped = true
          else
            for _, row in ipairs(series) do
              local day = days[row.key]
              if day and Companion.IsPrice(row.price) then
                local scan = row.source == "Your latest scan" or row.source == "PriceTracker latest sample"
                day.keys[#day.keys + 1] = key
                day.prices[key] = Encode(row.price * 2 + (scan and 1 or 0))
                  .. Encode(math.max(0, math.floor(row.scanTimestamp or 0)))
              end
            end
          end
        end
      end
    end
    C_Timer.After(0, Slice)
  end
  Slice()
end

local function Prepare(day)
  if day.signature then return end
  table.sort(day.keys, function(a, b)
    local x, y = tonumber(a), tonumber(b)
    if x and y and x ~= y then return x < y end
    if (x ~= nil) ~= (y ~= nil) then return x ~= nil end
    return a < b
  end)
  local hash = 0
  for _, key in ipairs(day.keys) do
    local text = key .. "," .. day.prices[key] .. ";"
    for i = 1, #text do hash = (hash * 131 + text:byte(i)) % 4294967291 end
  end
  day.signature = Encode(hash) .. Encode(#day.keys)
end

-- Sorted item IDs usually need only one character. Preserve exact variant keys.
local function KeyPage(day, first, limit)
  local data, last, count = "", 0, 0
  for i = first, math.min(first + 119, #day.keys) do
    local key = day.keys[i]
    local id = tonumber(key)
    local field
    if id and id > last and id < 2147483648 and tostring(id) == key and id % 1 == 0 then
      field = Encode(id - last)
      last = id
    else
      field = "0" .. Encode(#key) .. key
    end
    if #data + #field > limit then break end
    data, count = data .. field, count + 1
  end
  return data, count
end

local function ReadKeys(data)
  local keys, last, pos = {}, 0, 1
  while pos <= #data do
    local start = pos
    local delta
    delta, pos = Decode(data, pos)
    if not delta then return nil, "Invalid item ID at byte " .. start end
    local key
    if delta == 0 then
      local size
      size, pos = Decode(data, pos)
      if not size or size > 100 or pos + size - 1 > #data then return nil, "Invalid item key length at byte " .. start end
      key = data:sub(pos, pos + size - 1)
      pos = pos + size
    else
      last = last + delta
      key = tostring(last)
    end
    if not guild.validKey(key) then return nil, "Invalid item key at byte " .. start end
    keys[#keys + 1] = key
  end
  return keys
end

local function Reply(job, seq, command, args)
  local prefix = job.token .. "|" .. seq .. "|"
  if not job.index then return prefix .. "W" end
  local dateKey, offset, mask = args:match("^(%d%d%d%d%-%d%d%-%d%d),(%d+),(.*)$")
  local day = job.index[dateKey]
  offset = tonumber(offset)
  if not day or not offset or offset < 1 or offset > #day.keys + 1 then return end
  Prepare(day)
  if command == "H" then
    return prefix .. "H" .. #day.keys .. "," .. day.signature .. (job.skipped and "!" or "")
  elseif command == "K" then
    local page = KeyPage(day, offset, math.max(104, math.min(165, tonumber(mask) or 165)))
    return prefix .. "K" .. page
  elseif command == "P" then
    local packet, previous = prefix .. "P", nil
    if #mask > 20 then return end
    local bits = {}
    for i = 1, #mask do
      local digit = digits[mask:sub(i, i)]
      if not digit then return end
      for bit = 0, 5 do bits[#bits + 1] = math.floor(digit / 2^bit) % 2 end
    end
    for i = 1, #bits do
      if bits[i] == 1 then
        local value = day.prices[day.keys[offset + i - 1]]
        if not value then return end
        -- Consecutive items from a full scan often share a timestamp.
        local _, start = Decode(value, 1)
        local _, afterStamp = Decode(value, start)
        local stamp = value:sub(start, afterStamp - 1)
        if stamp == previous then value = value:sub(1, start - 1) .. "." .. value:sub(afterStamp) end
        previous = stamp
        if #packet + #value > LIMIT then break end
        packet = packet .. value
      end
    end
    return packet
  end
end

local function Ask(job, command, args)
  job.gotPage, job.pageError, job.preparing = false, nil, false
  job.seq = job.seq + 1
  job.request = job.peer.token .. "|" .. job.seq .. "|" .. command .. args
  job.command, job.tries, job.nextTry = command, 0, 0
end

local function AskDay(job, command, mask)
  Ask(job, command, job.day .. "," .. job.offset .. "," .. (mask or ""))
end

local function Advance(job)
  if job.offset <= job.total then
    if not job.peer.skipped then
      job.history[job.day] = {signature = job.signature, offset = job.offset}
    end
    AskDay(job, "K")
    return
  end
  if not job.peer.skipped then job.history[job.day] = job.signature end
  job.dayIndex = job.dayIndex + 1
  job.day = job.order[job.dayIndex]
  job.offset, job.total = 1, 0
  if job.day then
    AskDay(job, "H")
  else
    Send("F|" .. job.peer.token)
    job.request, job.peer = nil, nil
  end
end

local function RequestMissing(job)
  local mask = table.concat(job.mask)
  if mask:find("1", 1, true) then
    local packed = ""
    for first = 1, #mask, 6 do
      local digit = 0
      for bit = 0, 5 do
        if job.mask[first + bit] == "1" then digit = digit + 2^bit end
      end
      packed = packed .. alphabet:sub(digit + 1, digit + 1)
    end
    AskDay(job, "P", packed)
  else
    job.offset = job.offset + #job.keys
    Advance(job)
  end
end

local function HandlePage(job, kind, data)
  if kind == "W" then
    if GetTime() - job.peer.started > 180 then return end
    job.preparing = true
    job.tries = 0
    job.nextTry = GetTime() + 2
    return
  end
  if kind ~= job.command then return end
  job.gotPage = true
  if kind == "H" then
    local total, signature, skipped = data:match("^(%d+),([%w_%-]+)(!?)$")
    total = tonumber(total)
    if not total or total > 500000 then return end
    if not job.peer.fetchAnnounced then
      job.peer.fetchAnnounced = true
      if job.chatProgress and Companion.PrintGuildFetchMessage then
        Companion.PrintGuildFetchMessage(("%dD guild fetch started with %s."):format(job.range, job.peer.name))
      end
    end
    job.total, job.signature = total, signature
    job.peer.skipped = skipped == "!"
    if job.peer.skipped then job.partial = true end
    local saved = job.history[job.day]
    if type(saved) == "table" and saved.signature == signature and not job.peer.skipped then
      job.offset = saved.offset
    elseif saved == signature and not job.peer.skipped then
      job.offset = total + 1
    end
    Advance(job)
  elseif kind == "K" then
    local keys, why = ReadKeys(data)
    if not keys then
      job.pageError = why
      return
    end
    if #keys > 120 or #keys == 0 or job.offset + #keys - 1 > job.total then
      job.pageError = ("Unexpected page size (%d items, %d bytes, %d expected remaining)"):format(
        #keys, #data, job.total - job.offset + 1)
      return
    end
    job.keys, job.mask = keys, {}
    local shared = job.store.days[job.day] or {}
    for i, key in ipairs(keys) do
      if job.timed then
        local timed = job.store.timed[job.day]
        job.mask[i] = key:sub(1, 2) ~= "0:" and (job.index[job.day].prices[key] or (timed and timed[key])) and "0" or "1"
      else
      local own = job.index[job.day].prices[key]
      if not own and Companion.GetAccountScanRange then
        own = Companion.GetAccountScanRange(job.day, key)
      end
      job.mask[i] = (own or shared[key]) and "0" or "1"
      end
    end
    RequestMissing(job)
  elseif kind == "P" then
    local pos, rows, previous = 1, {}, nil
    for i, key in ipairs(job.keys) do
      if job.mask[i] == "1" and pos <= #data then
        local value, stamp
        value, pos = Decode(data, pos)
        if not value or not Companion.IsPrice(math.floor(value / 2)) then return end
        if data:sub(pos, pos) == "." then
          stamp, pos = previous, pos + 1
        else
          stamp, pos = Decode(data, pos)
        end
        previous = stamp
        if not stamp or stamp > time() + 300 then return end
        if job.timed then
          local keyTime, itemKey = key:match("^(%d+):(.+)$")
          if not keyTime or tonumber(keyTime) ~= stamp
              or (job.target and itemKey ~= job.target)
              or (stamp == 0 and not job.target and not job.nameQuery)
              or (stamp > 0 and date("%Y-%m-%d", stamp) ~= job.day) then
            job.pageError = "Timed price does not match the requested date"
            return
          end
          local supply
          supply, pos = Decode(data, pos)
          if not supply then job.pageError = "Missing scan supply field"; return end
          local low, high
          if stamp == 0 then
            low, pos = Decode(data, pos)
            if not Companion.IsPrice(low) then job.pageError = "Invalid daily low"; return end
            high, pos = Decode(data, pos)
            if not Companion.IsPrice(high) or high < low then job.pageError = "Invalid daily high"; return end
          end
          rows[#rows + 1] = {i, itemKey, stamp, math.floor(value / 2), supply > 0 and supply - 1 or nil, low, high}
        else
        local name = Companion.GetShareableItemName(key, true)
        if not guild.validKey(name) then name = "" end
        local sample = job.day:gsub("-", "") .. (value % 2 == 1 and "S" or "L") .. math.floor(value / 2)
        if stamp > 0 then sample = sample .. "@" .. stamp end
        rows[#rows + 1] = {i, key .. "," .. name .. "," .. sample .. ";"}
        end
      end
    end
    if #rows == 0 or pos <= #data then return end
    for _, row in ipairs(rows) do
      local key = job.keys[row[1]]
      local before = job.saved
      if job.timed then
        local bucket = job.store.timed[job.day] or {}
        job.store.timed[job.day] = bucket
        if row[3] == 0 then
          bucket.summaries = bucket.summaries or {}
          local old = bucket.summaries[row[2]]
          local price, supply, low, high = row[4], row[5], row[6], row[7]
          if not old or old.price ~= price or old.supply ~= supply or old.low ~= low or old.high ~= high then
            bucket.summaries[row[2]] = {price = price, supply = supply, low = low, high = high, character = job.peer.name}
            job.saved = job.saved + 1
          end
        elseif not bucket[key] then
          bucket.byItem = bucket.byItem or {}
          local scans = bucket.byItem[row[2]] or {}
          bucket.byItem[row[2]] = scans
          local scan = {timestamp = row[3], price = row[4], supply = row[5], character = job.peer.name, source = "Guild scan"}
          scans[#scans + 1] = scan
          bucket[key] = true
          job.saved = job.saved + 1
        end
        key = row[2]
      else
        local received = job.received
        guild.read(job, row[2], job.peer.name)
        if job.received == received then job.partial, job.peer.skipped = true, true end
      end
      if job.saved > before then
        job.savedItems[key] = true
        if Companion.OnPriceUpdated then Companion.OnPriceUpdated(key) end
      end
      job.mask[row[1]] = "0"
      if Companion.LearnScannedItem then Companion.LearnScannedItem(key) end
    end
    RequestMissing(job)
  end
end

local function DiscoveryRequest(job)
  local request = "Q|" .. job.nonce .. "|" .. guild.market() .. "|" .. guild.connected() .. "|" .. job.range
  if job.target then return request .. "|" .. job.target end
  if job.nameQuery then
    local kind = Companion.IsFetchFilter(job.nameQuery) and "|C|" or "|N|"
    return request .. kind .. job.nameQuery
  end
  return request
end

local function Discover(job)
  Send(DiscoveryRequest(job))
end

local function SameMarket(market, connected)
  return market == guild.market() or (connected ~= "" and connected == guild.connected())
end

function Companion.ListGuildSources(callback)
  if not registered or not IsInGuild() or not guild.store() then
    callback({}, "Guild messaging is unavailable.")
    return
  end
  if sourceSearch then
    sourceSearch.callbacks[#sourceSearch.callbacks + 1] = callback
    return
  end
  local search = {nonce = Token(), names = {}, callbacks = {callback}}
  sourceSearch = search
  local request = "L|" .. search.nonce .. "|" .. guild.market() .. "|" .. guild.connected()
  Send(request)
  C_Timer.After(1.25, function() if sourceSearch == search then Send(request) end end)
  C_Timer.After(3, function()
    if sourceSearch ~= search then return end
    sourceSearch = nil
    sourceNames = {}
    for name in pairs(search.names) do sourceNames[#sourceNames + 1] = name end
    table.sort(sourceNames)
    for _, listener in ipairs(search.callbacks) do listener(sourceNames) end
  end)
end

function Companion.ResolveGuildSource(query)
  local folded = query:lower()
  local candidate
  for _, name in ipairs(sourceNames) do
    if name:lower() == folded then return name end
    if name:lower():match("^[^ %-]+") == folded then
      if candidate then return nil, "More than one guildmate matches. Use the full name from the list." end
      candidate = name
    end
  end
  return candidate or query
end

local function Receive(msg, sender)
  if not sender or guild.own(sender) or #msg > LIMIT then return end
  local probe, probeMarket, probeConnected = msg:match("^L|(%x+)|([^|]+)|([^|]*)$")
  if probe then
    if #probe == 8 and SameMarket(probeMarket, probeConnected) then Send("A|" .. probe) end
    return
  end
  local available = msg:match("^A|(%x+)$")
  if available then
    if sourceSearch and available == sourceSearch.nonce then sourceSearch.names[sender] = true end
    return
  end
  local now, job = GetTime(), current
  local nonce, market, connected, range = msg:match("^Q|(%x+)|([^|]+)|([^|]*)|(%d+)$")
  local target
  if not nonce then
    nonce, market, connected, range, target = msg:match("^Q|(%x+)|([^|]+)|([^|]*)|(%d+)|([^|]+)$")
    if target and not guild.validKey(target) then return end
  end
  local nameQuery
  if not nonce then
    nonce, market, connected, range, nameQuery = msg:match("^Q|(%x+)|([^|]+)|([^|]*)|(%d+)|[NC]|([^|]+)$")
    if nameQuery and not ValidNameQuery(nameQuery) then return end
  end
  range = tonumber(range)
  if nonce and #nonce == 8 and range and range >= 1 and range <= 30 then
    if not SameMarket(market, connected) then return end
    if serving and serving.name ~= sender and now - serving.last < 45 then return end
    if not serving or serving.nonce ~= nonce or serving.name ~= sender then
      serving = {range = range, target = target, nameQuery = nameQuery, timed = range == 1 or target ~= nil or nameQuery ~= nil, name = sender, nonce = nonce, token = Token(), last = now, store = guild.store()}
    end
    Send("O|" .. nonce .. "|" .. serving.token)
    return
  end
  if serving and serving.name == sender and msg == "F|" .. serving.token then
    serving = nil
    return
  end
  local id, offer = msg:match("^O|(%x+)|(%x+)$")
  if job and id == job.nonce and #offer == 8 and job.source and job.source:lower() ~= sender:lower() then
    Send("F|" .. offer)
    return
  end
  if job and not job.ready and id == job.nonce and #offer == 8 and not job.byName[sender] then
    job.byName[sender] = true
    if job.chatProgress and Companion.PrintGuildFetchMessage then
      Companion.PrintGuildFetchMessage(("%dD guild fetch connected to %s."):format(job.range, sender))
    end
    job.peers[#job.peers + 1] = {name = sender, token = offer}
    if not job.building then
      job.building = true
      Build(job)
    end
    return
  end
  local token, seq, kind, args = msg:match("^(%x+)|(%d+)|([A-Z])(.*)$")
  if not token or #seq > 9 then return end
  if serving and sender == serving.name and token == serving.token then
    if not kind:match("^[HKP]$") or serving.store ~= guild.store() then return end
    if serving.building and now - serving.last < 0.1 then return end
    serving.last = now
    if not serving.building then
      serving.building = true
      Build(serving)
      local active = serving
      C_Timer.NewTicker(30, function(timer)
        if active ~= serving then timer:Cancel()
        elseif GetTime() - active.last > 60 then
          serving = nil
          timer:Cancel()
        end
      end)
    end
    local reply = Reply(serving, seq, kind, args)
    if reply then Send(reply) end
  elseif job and job.peer and token == job.peer.token and sender == job.peer.name
      and tonumber(seq) == job.seq and job.store == guild.store() then
    local ok, err = pcall(HandlePage, job, kind, args)
    if not ok then
      job.pageError = tostring(err):gsub("^.*GuildGaps.lua:", "GuildGaps.lua:")
    end
  end
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:SetScript("OnEvent", function(self, event, prefix, msg, channel, sender)
  if event == "PLAYER_LOGIN" then
    if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then
      registered = C_ChatInfo.RegisterAddonMessagePrefix(PREFIX)
      if registered then self:RegisterEvent("CHAT_MSG_ADDON") end
    end
  elseif prefix == PREFIX and channel == "GUILD" then
    Receive(msg, sender)
  end
end)

local function NextPeer(job)
  job.peerIndex = job.peerIndex + 1
  job.peer = job.peers[job.peerIndex]
  if not job.peer then return end
  job.peer.started = GetTime()
  local history = job.store.gapHistory
  local id = UnitGUID("player") .. ":" .. job.peer.name .. (job.range == 1 and ":timed" or "")
  if job.target or job.nameQuery then
    job.history = {}
  else
    history[id] = history[id] or {}
    job.history = history[id]
  end
  job.dayIndex, job.day, job.offset, job.total = 1, job.order[1], 1, 0
  AskDay(job, "H")
end

local report
local function ShowFailures(failures)
  if not report then
    report = CreateFrame("Frame", nil, UIParent, "DialogBoxFrame")
    report:SetSize(650, 360)
    report:SetPoint("CENTER")
    report:SetFrameStrata("DIALOG")
    local title = report:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOP", 0, -20)
    title:SetText("Guild Scan Diagnostics - Compatibility Fix")
    local scroll = CreateFrame("ScrollFrame", nil, report, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", 24, -52)
    scroll:SetPoint("BOTTOMRIGHT", -44, 52)
    local body = CreateFrame("Frame", nil, scroll)
    body:SetSize(580, 1)
    scroll:SetScrollChild(body)
    local lines = body:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    lines:SetPoint("TOPLEFT")
    lines:SetWidth(580)
    lines:SetJustifyH("LEFT")
    report.SetFailures = function(_, entries)
      lines:SetText(table.concat(entries, "\n\n"))
      body:SetHeight(math.max(1, lines:GetStringHeight()))
      scroll:SetVerticalScroll(0)
    end
  end
  report:SetFailures(failures)
  report:Show()
end

local function Tick(job, ticker)
  local now = GetTime()
  if guild.store() ~= job.store then
    ticker:Cancel()
    current = nil
    job.callback("Guild changed. Fetch again.", nil, false)
    return
  end
  if not job.ready then
    if #job.peers == 0 then
      if now - job.start > 4 then
        ticker:Cancel()
        current = nil
        local message = job.source and ("No reply from " .. job.source .. ".") or "No compatible guildmates replied."
        if job.nameQuery then message = message .. " Both clients need a compatible Companion version for filtered fetches (1.4.56 for categories and wildcards)." end
        job.callback(message, nil, false)
      elseif now - job.start > 2 and not job.repeated then
        job.repeated = true
        Discover(job)
      end
      return
    end
    if not job.index or now - job.start < 2 then return end
    job.ready = true
    local counts = {}
    for day in pairs(job.days) do
      counts[day] = #job.index[day].keys
      for _ in pairs(job.store.days[day] or {}) do counts[day] = counts[day] + 1 end
    end
    table.sort(job.order, function(a, b)
      if counts[a] == counts[b] then return a > b end
      return counts[a] < counts[b]
    end)
  end
  if not job.peer then
    NextPeer(job)
    if not job.peer then
      ticker:Cancel()
      current = nil
      local status = job.partial and "Incomplete. Fetch again to resume." or "Guild history checked."
      if job.failure then
        status = "Could not check every date. Last unanswered request (" .. job.failure .. ")."
      elseif job.partial then
        status = "Some history could not be exported or saved."
      end
      job.callback(status .. " Saved " .. job.saved .. " missing prices.", nil, not job.partial)
      if #job.failures > 0 then ShowFailures(job.failures) end
      return
    end
  end
  if now >= job.nextTry and now >= job.nextSend then
    if job.tries >= 5 then
      local stages = {H = "day summary", K = "item list", P = "prices"}
      job.failure = ("%s, %s, %s at entry %d"):format(job.peer.name, job.day, stages[job.command], job.offset)
      local reason = job.pageError or (job.gotPage and "Could not decode or validate reply" or "No reply")
      job.failures[#job.failures + 1] = job.failure .. " - " .. reason
      job.partial, job.peer.skipped = true, true
      job.offset = job.total + 1
      Advance(job)
      return
    end
    job.tries = job.tries + 1
    job.nextTry, job.nextSend = now + math.min(5, job.tries + 1), now + 0.2
    local request = job.request
    if job.command == "K" and job.tries >= 2 then request = request .. "104" end
    Send(request)
  end
  if job.peer and now >= job.report then
    job.report = now + 0.5
    local fraction = (job.offset - 1) / math.max(1, job.total)
    local days = job.dayIndex - 1 + fraction
    local percent = 100 * (job.peerIndex - 1 + days / #job.order) / #job.peers
    if job.preparing then
      job.callback(("Preparing %dD scan history from %s..."):format(job.range, job.peer.name))
    else
      job.callback(("Checking %s from %s. Saved %d missing prices."):format(job.day, job.peer.name, job.saved), percent)
    end
  end
end

function Companion.RequestShared(callback, range, target, targetName, source, chatProgress, nameQuery)
  range = range or 30
  if type(range) ~= "number" or range < 1 or range > 30 or range % 1 ~= 0 then
    return "Enter a range from 1 to 30 days."
  end
  if target and not guild.validKey(target) then return "This item cannot be requested by guild fetch." end
  if nameQuery and (target or not ValidNameQuery(nameQuery)) then
    return "Enter at least two characters and shorten the item search if needed."
  end
  if current then return "A guild import is already running." end
  local store = guild.store()
  if not registered or not store or not IsInGuild() then return "Guild messaging is unavailable." end
  local job = {
    store = store, nonce = Token(), range = range, target = target, nameQuery = nameQuery, source = source, chatProgress = chatProgress, timed = range == 1 or target ~= nil or nameQuery ~= nil, start = GetTime(),
    savedItems = {},
    seq = 0, report = 0, nextSend = 0, peerIndex = 0, peers = {}, byName = {},
    days = {}, order = {}, failures = {}, received = 0, saved = 0, seen = {}, itemCount = 0, priceCount = 0,
  }
  local nextMilestone = 10
  if #DiscoveryRequest(job) > LIMIT then return "The item search is too long for guild messaging." end
  local label = targetName or target or nameQuery
  local subject = label or "All items"
  job.callback = function(message, percent, finished)
    local progress = finished == true and 100 or (percent and math.min(99, percent))
    if progress and job.chatProgress and Companion.PrintGuildFetchMessage then
      while nextMilestone <= progress do
        Companion.PrintGuildFetchMessage(("%dD guild fetch (%s): %d%% complete."):format(range, subject, nextMilestone))
        nextMilestone = nextMilestone + 10
      end
    end
    if finished ~= nil and not job.stopped then
      local items = 0
      for _ in pairs(job.savedItems) do items = items + 1 end
      message = ("%dD guild fetch: %s %s"):format(range,
        finished and (job.saved == 0 and "No new history found." or "Complete.") or "Incomplete.",
        ("%d prices saved across %d items. %s"):format(job.saved, items, finished and "" or message))
    end
    callback((label and (label .. " - ") or "") .. message, percent, finished, job.stopped)
  end
  for _, day in ipairs(Companion.GetDays(time(), range)) do
    job.days[day.key] = true
    job.order[#job.order + 1] = day.key
  end
  local retained = {}
  for _, day in ipairs(Companion.GetDays(time(), 30)) do retained[day.key] = true end
  store.gapHistory = store.gapHistory or {}
  store.timed = store.timed or {}
  for day in pairs(store.timed) do if not retained[day] then store.timed[day] = nil end end
  for id, history in pairs(store.gapHistory) do
    for day in pairs(history) do if not retained[day] then history[day] = nil end end
    if not next(history) then store.gapHistory[id] = nil end
  end
  current = job
  local message = ("Looking for %dD guild history%s..."):format(range, label and (" for " .. label) or "")
  if source then message = message .. " Source: " .. source .. "." end
  if job.chatProgress and Companion.PrintGuildFetchMessage then Companion.PrintGuildFetchMessage(message) end
  Discover(job)
  job.ticker = C_Timer.NewTicker(0.05, function(ticker)
    if current == job then Tick(job, ticker) else ticker:Cancel() end
  end)
  return message, true
end









function Companion.GetGuildDailySummary(day, key)
  local store = guild.store()
  local bucket = store and store.timed and store.timed[day]
  return bucket and bucket.summaries and bucket.summaries[key]
end

function Companion.GetGuildTimedScans(day, key)
  local store = guild.store()
  local bucket = store and store.timed and store.timed[day]
  local items = bucket and bucket.byItem
  return items and items[key]
end

function Companion.GetRecentGuildPrice(key, now, days, database)
  local freshest
  for _, day in ipairs(days) do
    for _, scan in ipairs(Companion.GetGuildTimedScans(day.key, key) or {}) do
      if scan.timestamp > now - 86400 and scan.timestamp <= now
          and (not freshest or scan.timestamp > freshest.timestamp) then
        freshest = scan
      end
    end
  end
  if not freshest then return end

  local latestLocal
  for _, day in ipairs(days) do
    local scans = Companion.GetScanTimeline(key, day, true, true)
    local last = scans[#scans]
    if last then latestLocal = math.max(latestLocal or 0, last.timestamp) end
  end
  if latestLocal and latestLocal >= freshest.timestamp then return end
  if not latestLocal and date("%Y-%m-%d", freshest.timestamp) ~= days[#days].key
      and database:GetPriceAge(key) == 0 then return end
  return freshest.price
end

function Companion.StopGuildFetch()
  local job = current
  if not job then return nil end
  current = nil
  if job.ticker then job.ticker:Cancel() end
  for _, peer in ipairs(job.peers) do Send("F|" .. peer.token) end
  local message = ("%dD guild fetch stopped. Kept %d saved prices."):format(job.range, job.saved)
  job.stopped = true
  job.callback(message, nil, false)
  return message
end

function Companion.StopGuildExport()
  serving = nil
end
