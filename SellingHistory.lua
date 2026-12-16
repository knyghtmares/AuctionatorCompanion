local _, Companion = ...
local SECONDS_PER_DAY = 86400
local EXPIRY_TOLERANCE = 120
local refreshPanel

local function GetHistory()
  if type(AUCTIONATOR_COMPANION_SELLING_HISTORY) ~= "table" then
    AUCTIONATOR_COMPANION_SELLING_HISTORY = {}
  end
  return AUCTIONATOR_COMPANION_SELLING_HISTORY
end

local function MatchesSubject(subject, format)
  if not format then
    return false
  end
  local start, finish = format:find("%s", 1, true)
  if not start then
    start, finish = format:find("%1$s", 1, true)
  end
  if not start then
    return subject == format
  end
  local prefix, suffix = format:sub(1, start - 1), format:sub(finish + 1)
  return subject:sub(1, #prefix) == prefix and (#suffix == 0 or subject:sub(-#suffix) == suffix)
end

local function ReadAuctionMail(index)
  local _, _, _, subject, money, _, daysLeft, hasItem, _, _, _, canReply = GetInboxHeaderInfo(index)
  if not subject or not daysLeft then
    return
  end

  if money and money > 0 then
    local invoiceType, item, _, _, _, _, _, _, _, _, quantity = GetInboxInvoiceInfo(index)
    if invoiceType == "seller" and item then
      return {status = "Sold", item = item, quantity = quantity and quantity > 0 and quantity or nil,
        total = money}, daysLeft
    end
  end

  if not hasItem or canReply then
    return
  end
  local status
  if MatchesSubject(subject, AUCTION_EXPIRED_MAIL_SUBJECT) then
    status = "Expired"
  elseif MatchesSubject(subject, AUCTION_REMOVED_MAIL_SUBJECT) then
    status = "Cancelled"
  else
    return
  end
  local item, itemID, _, quantity = GetInboxItem(index, 1)
  if item then
    return {status = status, item = GetInboxItemLink(index, 1) or item, itemID = itemID,
      quantity = quantity}, daysLeft
  end
end

local function MailSignature(auction)
  return table.concat({auction.status, auction.itemID or auction.item, auction.quantity or "", auction.total or ""}, "\031")
end

local function ScanMailbox()
  local history = GetHistory()
  local now = time()
  local known, matched = {}, {}
  for _, auction in ipairs(history) do
    if auction.expires >= now - EXPIRY_TOLERANCE then
      local signature = MailSignature(auction)
      known[signature] = known[signature] or {}
      table.insert(known[signature], auction)
    end
  end

  local changed = false
  -- Scan oldest inbox entries first so newly recorded mail appears newest first.
  for index = GetInboxNumItems(), 1, -1 do
    local auction, daysLeft = ReadAuctionMail(index)
    if auction then
      local expires = now + daysLeft * SECONDS_PER_DAY
      local previous, closest
      -- Inbox indexes move as mail is collected. Match by contents and estimated expiry.
      for _, recorded in ipairs(known[MailSignature(auction)] or {}) do
        local distance = math.abs(recorded.expires - expires)
        if not matched[recorded] and distance <= EXPIRY_TOLERANCE and (not closest or distance < closest) then
          previous, closest = recorded, distance
        end
      end
      if previous then
        matched[previous] = true
      else
        auction.timestamp, auction.expires = now, expires
        table.insert(history, 1, auction)
        changed = true
      end
    end
  end
  if changed and refreshPanel then
    refreshPanel()
  end
end

local function AddPostingHistory(rows)
  local postings = AUCTIONATOR_POSTING_HISTORY
  if type(postings) ~= "table" then
    return
  end

  for key, history in pairs(postings) do
    key = tostring(key)
    -- Auctionator can write the same equipment posting to both its base and variant keys.
    if type(history) == "table" and (key:match("^%d+$") or key:match("^p:%d+$")) then
      local speciesID = tonumber(key:match("^p:(%d+)$"))
      local petName = speciesID and C_PetJournal and C_PetJournal.GetPetInfoBySpeciesID(speciesID)
      for _, entry in ipairs(history) do
        if type(entry.time) == "number" then
          rows[#rows + 1] = {
            status = "Posted",
            itemID = tonumber(key),
            item = petName,
            key = key,
            unitPrice = entry.price,
            quantity = entry.quantity,
            timestamp = entry.time,
          }
        end
      end
    end
  end
end

local function GetRows()
  local rows = {}
  for _, auction in ipairs(GetHistory()) do
    rows[#rows + 1] = auction
  end
  AddPostingHistory(rows)
  table.sort(rows, function(left, right) return left.timestamp > right.timestamp end)
  return rows
end

function Companion.SetupSellingHistory(panel)
  refreshPanel = Companion.SetupHistoryPanel(panel, GetRows, "Open a mailbox to import auction results.")
end

local mailbox = CreateFrame("Frame")
mailbox:RegisterEvent("MAIL_SHOW")
mailbox:RegisterEvent("MAIL_INBOX_UPDATE")
mailbox:SetScript("OnEvent", ScanMailbox)

