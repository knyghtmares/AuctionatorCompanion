local _, Companion = ...
local PREFIX = "ACompVersion1"
local installed, newest, notified, registered
local queuedNotice, queuedBroadcast
local lastReply, lastQuery = {}, {}
local channels = {GUILD = true, PARTY = true, RAID = true, INSTANCE_CHAT = true}

local function ParseVersion(value)
  if type(value) ~= "string" or #value > 20 then return end
  local major, minor, patch = value:match("^v?(%d+)%.(%d+)%.(%d+)$")
  if not major then return end
  return {major = tonumber(major), minor = tonumber(minor), patch = tonumber(patch),
    text = major .. "." .. minor .. "." .. patch}
end

local function IsNewer(candidate, original)
  if candidate.major ~= original.major then return candidate.major > original.major end
  if candidate.minor ~= original.minor then return candidate.minor > original.minor end
  return candidate.patch > original.patch
end

local function ConsiderVersion(text)
  local version = ParseVersion(text)
  if not version or not IsNewer(version, installed) then return end
  if not newest or IsNewer(version, newest) then newest = version end
  if queuedNotice or (notified and not IsNewer(newest, notified)) then return end
  queuedNotice = true
  C_Timer.After(2, function()
    queuedNotice = false
    if not notified or IsNewer(newest, notified) then
      notified = newest
      Companion.PrintGuildFetchMessage(("Version %s is available (you have %s). Update on CurseForge."):format(
        notified.text, installed.text))
    end
  end)
end

local function Query(channel)
  local now = GetTime()
  if lastQuery[channel] and now - lastQuery[channel] < 15 then return end
  lastQuery[channel] = now
  C_ChatInfo.SendAddonMessage(PREFIX, "Q|" .. installed.text, channel)
end

local function QueryGroup()
  if LE_PARTY_CATEGORY_INSTANCE and IsInGroup(LE_PARTY_CATEGORY_INSTANCE) then
    Query("INSTANCE_CHAT")
  elseif IsInRaid() then
    Query("RAID")
  elseif IsInGroup() then
    Query("PARTY")
  end
end

local frame = CreateFrame("Frame")
frame:RegisterEvent("PLAYER_LOGIN")
frame:RegisterEvent("GROUP_ROSTER_UPDATE")
frame:SetScript("OnEvent", function(self, event, prefix, message, channel)
  if event == "PLAYER_LOGIN" then
    local getMetadata = C_AddOns and C_AddOns.GetAddOnMetadata or GetAddOnMetadata
    installed = ParseVersion(getMetadata and getMetadata("AuctionatorCompanion", "Version"))
    if not installed or not C_ChatInfo or not C_ChatInfo.RegisterAddonMessagePrefix
        or not C_ChatInfo.SendAddonMessage then return end
    registered = C_ChatInfo.RegisterAddonMessagePrefix(PREFIX)
    if not registered then return end
    self:RegisterEvent("CHAT_MSG_ADDON")
    C_Timer.After(5, function()
      if IsInGuild() then Query("GUILD") end
      QueryGroup()
    end)
  elseif event == "GROUP_ROSTER_UPDATE" and registered and not queuedBroadcast then
    queuedBroadcast = true
    C_Timer.After(2, function()
      queuedBroadcast = false
      QueryGroup()
    end)
  elseif event == "CHAT_MSG_ADDON" and prefix == PREFIX and channels[channel] and type(message) == "string" then
    local kind, version = message:match("^([QR])|(.+)$")
    local peer = ParseVersion(version)
    if not peer then return end
    ConsiderVersion(version)
    if kind == "Q" and IsNewer(installed, peer) then
      local now = GetTime()
      if not lastReply[channel] or now - lastReply[channel] >= 5 then
        lastReply[channel] = now
        C_ChatInfo.SendAddonMessage(PREFIX, "R|" .. installed.text, channel)
      end
    end
  end
end)
