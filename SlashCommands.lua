local _, Companion = ...
local prefix = "|cffffd100Auctionator|r |cff80d8edCompanion|r"
local confirmation = "AUCTIONATOR_COMPANION_CLEAR_HISTORY"

function Companion.PrintGuildFetchMessage(text)
  print(prefix .. ": " .. text)
end

local function ClearTable(data, keepKey)
  if type(data) ~= "table" then return end
  for key in pairs(data) do
    if key ~= keepKey then data[key] = nil end
  end
end

local characterHistory = {
  "AUCTIONATOR_HISTORY_COMPANION", "AUCTIONATOR_HISTORY_DAILY_SCANS",
  "AUCTIONATOR_COMPANION_SCAN_TIMES", "AUCTIONATOR_COMPANION_SELLING_HISTORY",
  "AUCTIONATOR_PURCHASE_HISTORY",
}

local function ClearCharacterHistory()
  for _, name in ipairs(characterHistory) do ClearTable(_G[name]) end
  local state = AUCTIONATOR_COMPANION_HISTORY_CLEAR
  local character = UnitGUID("player")
  if state and character then state.characters[character] = true end
end

local function ClearHistory()
  Companion.StopGuildFetch()
  Companion.StopGuildExport()

  local database = Auctionator.Database
  if database and database.ticker then
    database.ticker:Cancel()
    database.ticker = nil
  end
  local registry = AUCTIONATOR_PRICE_DATABASE
  local realm = Auctionator.State.CurrentRealm
  if type(registry) == "table" then
    ClearTable(registry, "__dbversion")
    if realm then registry[realm] = {} end
  end
  if database then
    ClearTable(database.db)
    if realm and type(registry) == "table" and registry[realm] then
      registry[realm] = database.db or {}
    end
  end
  ClearTable(AUCTIONATOR_POSTING_HISTORY, "__dbversion")
  ClearTable(AUCTIONATOR_RECENT_SEARCHES)
  ClearTable(AUCTIONATOR_COMPANION_GUILD_HISTORY)
  ClearTable(AUCTIONATOR_COMPANION_REMOTE_GUILD_CACHE)
  ClearTable(AUCTIONATOR_COMPANION_MARKET_SNAPSHOTS)
  ClearTable(AUCTIONATOR_COMPANION_ACCOUNT_TIMELINES)
  AUCTIONATOR_COMPANION_HISTORY_CLEAR = {characters = {}}
  ClearCharacterHistory()
  if Companion.RefreshAfterHistoryClear then Companion.RefreshAfterHistoryClear() end
  Companion.PrintGuildFetchMessage("Saved Auctionator and Companion history cleared on this account.")
end

-- Auctionator may have a pre-serialized snapshot from when the AH last closed.
-- Restore the live price table after its logout serializer has run.
local logout = CreateFrame("Frame")
local clearedThisSession
logout:SetScript("OnEvent", function(_, event)
  if event == "PLAYER_LOGIN" then
    local reset = AUCTIONATOR_COMPANION_HISTORY_CLEAR
    if reset and not reset.characters[UnitGUID("player")] then ClearCharacterHistory() end
  elseif clearedThisSession then
    local realm = Auctionator.State.CurrentRealm
    if realm and Auctionator.Database and type(AUCTIONATOR_PRICE_DATABASE) == "table" then
      local live = Auctionator.Database.db or {}
      if C_EncodingUtil and C_EncodingUtil.SerializeCBOR then
        local parts, part, count = {serialized = true}, {}, 0
        for key, price in pairs(live) do
          part[key] = price
          count = count + 1
          if count == 10000 then
            parts[#parts + 1] = C_EncodingUtil.SerializeCBOR(part)
            part, count = {}, 0
          end
        end
        if count > 0 or #parts == 0 then parts[#parts + 1] = C_EncodingUtil.SerializeCBOR(part) end
        AUCTIONATOR_PRICE_DATABASE[realm] = parts
      else
        AUCTIONATOR_PRICE_DATABASE[realm] = live
      end
    end
  end
end)
logout:RegisterEvent("PLAYER_LOGIN")

StaticPopupDialogs[confirmation] = {
  text = "Are you sure you wish to clear your saved history?",
  button1 = YES,
  button2 = NO,
  OnAccept = function()
    ClearHistory()
    clearedThisSession = true
    logout:RegisterEvent("PLAYER_LOGOUT")
  end,
  timeout = 0,
  whileDead = true,
  hideOnEscape = true,
  preferredIndex = 3,
}

local function ShowVersion()
  local getMetadata = C_AddOns and C_AddOns.GetAddOnMetadata or GetAddOnMetadata
  local installed = getMetadata and getMetadata("AuctionatorCompanion", "Version")
  Companion.PrintGuildFetchMessage("Installed version: " .. (installed or "unknown") .. ".")
end

local function ShowHelp()
  Companion.PrintGuildFetchMessage("/ah fetch - Open Auctionator - Fetch Data.")
  Companion.PrintGuildFetchMessage("/ah stop - Stop the active fetch and keep prices already saved.")
  Companion.PrintGuildFetchMessage("/ah clear - Clear this account's saved history after confirmation.")
  Companion.PrintGuildFetchMessage("/ah ver - Show your installed version.")
end

SLASH_AUCTIONATORCOMPANIONFETCH1 = "/ah"
SlashCmdList.AUCTIONATORCOMPANIONFETCH = function(input)
  local command, argument = input:lower():match("^%s*(%S+)%s*(.-)%s*$")
  if command == "ver" and argument == "" then
    ShowVersion()
  elseif command == "stop" and argument == "" then
    Companion.PrintGuildFetchMessage(Companion.StopGuildFetch() or "No guild fetch is running.")
  elseif command == "clear" and argument == "" then
    StaticPopup_Show(confirmation)
  elseif command == "fetch" and argument == "" then
    Companion.OpenFetchDataWindow()
  else
    ShowHelp()
  end
end
