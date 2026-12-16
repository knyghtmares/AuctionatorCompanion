local _, Companion = ...
local PAGE_SIZE = 12
local popup

local function Refresh(frame)
  local report = frame.report
  frame.status:SetText(frame.message or "")
  local count = report and #report.saved or 0
  local received = report and report.received or 0
  local names = {}
  for sender in pairs(report and report.responders or {}) do
    names[#names + 1] = sender
  end
  table.sort(names)
  local responders = #names == 0 and "No guildmates have replied" or "Replies: " .. table.concat(names, ", ")
  frame.summary:SetText(("Received: %d   Saved: %d   Kept existing: %d"):format(received, count, received - count))
  frame.responders:SetText(responders)
  frame.empty:SetShown(count == 0)

  local pages = math.max(1, math.ceil(count / PAGE_SIZE))
  frame.page = math.min(frame.page, pages)
  frame.previous:SetEnabled(frame.page > 1)
  frame.nextPage:SetEnabled(frame.page < pages)
  frame.pageLabel:SetText(("%d / %d"):format(frame.page, pages))
  for i, row in ipairs(frame.rows) do
    local index = (frame.page - 1) * PAGE_SIZE + i
    local entry = report and report.saved[index]
    row:SetShown(entry ~= nil)
    if entry then
      row.item:SetText(entry.name or Companion.GetShareableItemName(entry.key, true) or ("Item " .. entry.key))
      row.day:SetText(entry.day)
      row.price:SetText(GetMoneyString(entry.price, true))
      row.sender:SetText(entry.sender)
    end
  end
end

local function Column(parent, font, width, left, y)
  local label = parent:CreateFontString(nil, "OVERLAY", font)
  label:SetPoint("TOPLEFT", left, y)
  label:SetWidth(width)
  label:SetJustifyH("LEFT")
  label:SetWordWrap(false)
  return label
end

local function CreateReport(parent)
  local frame = CreateFrame("Frame", nil, parent, BackdropTemplateMixin and "BackdropTemplate")
  frame:SetSize(700, 427)
  frame:SetPoint("CENTER")
  frame:SetFrameStrata("DIALOG")
  frame:SetClampedToScreen(true)
  frame:EnableMouse(true)
  if frame.SetBackdrop then
    frame:SetBackdrop({
      bgFile = "Interface\\Buttons\\WHITE8X8",
      edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
      edgeSize = 14,
      insets = {left = 4, right = 4, top = 4, bottom = 4},
    })
    frame:SetBackdropColor(0.08, 0.075, 0.065, 0.99)
    frame:SetBackdropBorderColor(0.78, 0.67, 0.49, 1)
  end
  local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
  close:SetPoint("TOPRIGHT", -3, -3)
  close:SetScript("OnClick", function() frame:Hide() end)
  Column(frame, "GameFontNormalLarge", 640, 18, -16):SetText("Guild Scan Import")
  frame.status = Column(frame, "GameFontHighlight", 664, 18, -45)
  frame.summary = Column(frame, "GameFontNormal", 664, 18, -66)
  frame.responders = Column(frame, "GameFontHighlightSmall", 664, 18, -85)

  local columns = {
    {"item", "Item", 244, 18},
    {"day", "Scan date", 94, 270},
    {"price", "Saved unit price", 115, 370},
    {"sender", "Shared by", 190, 491},
  }
  for _, column in ipairs(columns) do
    Column(frame, "GameFontNormalSmall", column[3], column[4], -114):SetText(column[2])
  end

  frame.rows = {}
  for index = 1, PAGE_SIZE do
    local row = CreateFrame("Frame", nil, frame)
    row:SetPoint("TOPLEFT", 0, -135 - (index - 1) * 20)
    row:SetSize(700, 20)
    local background = row:CreateTexture(nil, "BACKGROUND")
    background:SetPoint("TOPLEFT", 13, 1)
    background:SetPoint("BOTTOMRIGHT", -13, 0)
    background:SetColorTexture(1, 1, 1, index % 2 == 0 and 0.04 or 0.015)
    for _, column in ipairs(columns) do
      row[column[1]] = Column(row, "GameFontHighlightSmall", column[3], column[4], -3)
    end
    frame.rows[index] = row
  end
  frame.empty = Column(frame, "GameFontDisable", 664, 18, -145)
  frame.empty:SetText("No prices saved in this fetch.")

  local function PageButton(label, offset, step)
    local button = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    button:SetSize(86, 24)
    button:SetPoint("BOTTOM", frame, "BOTTOM", offset, 12)
    button:SetText(label)
    button:SetScript("OnClick", function()
      frame.page = frame.page + step
      Refresh(frame)
    end)
    return button
  end
  frame.previous = PageButton("Previous", -100, -1)
  frame.nextPage = PageButton("Next", 100, 1)
  frame.pageLabel = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  frame.pageLabel:SetPoint("BOTTOM", 0, 20)
  return frame
end

function Companion.ShowGuildImportReport(parent, message, report)
  popup = popup or CreateReport(parent)
  if not report and popup:IsShown() and popup.report and not popup.report.finished then
    return
  end
  popup.message, popup.report, popup.page = message, report, 1
  Refresh(popup)
  popup:Show()
end

function Companion.UpdateGuildImportReport(message, report)
  if popup and popup.report == report then
    popup.message = message
    Refresh(popup)
  end
end

