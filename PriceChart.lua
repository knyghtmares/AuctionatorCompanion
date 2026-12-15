local _, Companion = ...
local TICK_COUNT = 4
local BASELINE = 22
local MIN_AXIS_WIDTH = 36
local AXIS_LABEL_GAP = 6
local HIGH = {0.98, 0.72, 0.35}
local LOW = {0.42, 0.82, 0.90}

local function TickStep(maximum)
  local target = math.max(1, maximum / TICK_COUNT)
  local magnitude = 10 ^ math.floor(math.log10(target))
  for _, multiple in ipairs({1, 2, 2.5, 5, 10}) do
    local step = math.ceil(multiple * magnitude)
    if step >= target then
      return step
    end
  end
end

local function AxisPrice(value)
  local divisor, suffix, coin = 1, "c", "Copper"
  if value >= 10000 then
    divisor, suffix, coin = 10000, "g", "Gold"
  elseif value >= 100 then
    divisor, suffix, coin = 100, "s", "Silver"
  end
  local amount = ("%.2f"):format(value / divisor):gsub("0+$", ""):gsub("%.$", "")
  return amount .. suffix .. (" |TInterface\\MoneyFrame\\UI-%sIcon:12:12:0:0|t"):format(coin)
end

local function MakeRangeLayer(graph, color)
  local layer = CreateFrame("Frame", nil, graph)
  layer:SetAllPoints()
  layer:SetFrameLevel(graph:GetFrameLevel() + 3)
  local segments, dots = {}, {}
  for index = 1, 30 do
    if index < 30 then
      local segment = layer:CreateLine(nil, "ARTWORK")
      segment:SetThickness(1.8)
      segment:SetColorTexture(unpack(color))
      segments[index] = segment
    end
    local dot = layer:CreateTexture(nil, "OVERLAY")
    dot:SetColorTexture(unpack(color))
    dot:SetSize(4, 4)
    dots[index] = dot
  end
  return segments, dots
end

function Companion.GetPriceSummary(series)
  local latestPrice, previousPrice, supply, supplyTotal, supplyDays = nil, nil, nil, 0, 0
  local latestDay
  for _, day in ipairs(series) do
    if day.price then
      previousPrice, latestPrice = latestPrice, day.price
      latestDay = day
    end
    if day.supply ~= nil then
      supply = day.supply
      supplyTotal = supplyTotal + supply
      supplyDays = supplyDays + 1
    end
  end
  local average = supplyDays > 0 and math.floor(supplyTotal / supplyDays + 0.5) or nil
  local change = previousPrice and (latestPrice - previousPrice) / previousPrice * 100 or nil
  return latestPrice, change, supply, average, latestDay
end

function Companion.GetHourlyScanX(width, minuteFraction)
  local inset = math.min(width / 2, 2)
  return inset + (width - inset * 2) * minuteFraction
end

function Companion.RenderHourlyScans(column, scans, width, height, ceiling)
  local layer = column.hourlyLayer
  if not scans or #scans == 0 then
    if layer then layer:Hide() end
    return
  end

  if not layer then
    layer = CreateFrame("Frame", nil, column)
    layer:SetAllPoints()
    layer:SetFrameLevel(column:GetFrameLevel() + 2)
    layer.markers, layer.segments = {}, {}
    column.hourlyLayer = layer
  end
  layer:Show()
  local previousX, previousY
  for index, scan in ipairs(scans) do
    local x = Companion.GetHourlyScanX(width, scan.minuteFraction)
    local y = BASELINE + math.max(1, height - 33) * scan.price / ceiling
    local marker = layer.markers[index]
    if not marker then
      marker = layer:CreateTexture(nil, "OVERLAY")
      marker:SetColorTexture(0.92, 0.96, 1, 1)
      marker:SetSize(4, 4)
      layer.markers[index] = marker
    end
    marker:SetPoint("CENTER", column, "BOTTOMLEFT", x, y)
    marker:Show()
    if previousX and (x ~= previousX or y ~= previousY) then
      local segment = layer.segments[index - 1]
      if not segment then
        segment = layer:CreateLine(nil, "ARTWORK")
        segment:SetColorTexture(0.88, 0.93, 1, 0.85)
        segment:SetThickness(1.5)
        layer.segments[index - 1] = segment
      end
      segment:SetStartPoint("BOTTOMLEFT", column, previousX, previousY)
      segment:SetEndPoint("BOTTOMLEFT", column, x, y)
      segment:Show()
    elseif index > 1 and layer.segments[index - 1] then
      layer.segments[index - 1]:Hide()
    end
    previousX, previousY = x, y
  end
  for index = #scans + 1, #layer.markers do layer.markers[index]:Hide() end
  for index, segment in pairs(layer.segments) do
    if index >= #scans then segment:Hide() end
  end
end

function Companion.CreatePriceOverlay(graph)
  local plot = CreateFrame("Frame", nil, graph, BackdropTemplateMixin and "BackdropTemplate")
  plot:SetPoint("TOPLEFT")
  plot:SetPoint("BOTTOMRIGHT", -MIN_AXIS_WIDTH, 0)
  if plot.SetBackdrop then
    plot:SetBackdrop({ edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 12 })
    plot:SetBackdropBorderColor(0.62, 0.57, 0.47, 1)
  end
  local shadow = graph:CreateTexture(nil, "BACKGROUND", nil, -2)
  shadow:SetPoint("TOPLEFT", plot, "TOPLEFT", -3, 3)
  shadow:SetPoint("BOTTOMRIGHT", plot, "BOTTOMRIGHT", 5, -5)
  shadow:SetColorTexture(0.012, 0.010, 0.008, 0.68)
  local background = graph:CreateTexture(nil, "BACKGROUND")
  background:SetPoint("TOPLEFT", plot, "TOPLEFT", 2, -2)
  background:SetPoint("BOTTOMRIGHT", plot, "BOTTOMRIGHT", -2, 2)
  Companion.Shade(background, "plot")
  local rail = graph:CreateTexture(nil, "BACKGROUND", nil, 1)
  rail:SetPoint("BOTTOMLEFT", plot, "BOTTOMLEFT", 2, 2)
  rail:SetPoint("BOTTOMRIGHT", plot, "BOTTOMRIGHT", -2, 2)
  rail:SetHeight(BASELINE - 2)
  Companion.Shade(rail, "dateRail")
  local baseline = graph:CreateTexture(nil, "BORDER")
  baseline:SetPoint("BOTTOMLEFT", plot, "BOTTOMLEFT", 2, 21)
  baseline:SetPoint("BOTTOMRIGHT", plot, "BOTTOMRIGHT", -2, 21)
  baseline:SetHeight(1)
  baseline:SetColorTexture(0.55, 0.58, 0.62, 0.7)
  local grid, labels = {}, {}
  for index = 1, TICK_COUNT do
    local line = graph:CreateTexture(nil, "BORDER")
    line:SetColorTexture(0.70, 0.73, 0.78, 0.17)
    line:SetHeight(1)
    grid[index] = line
    local label = graph:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    labels[index] = label
  end
  local highLines, highDots = MakeRangeLayer(graph, HIGH)
  local lowLines, lowDots = MakeRangeLayer(graph, LOW)

  local function RenderRange(series, key, lines, dots, spacing, plotHeight, ceiling)
    local priorX, priorY
    for index, dot in ipairs(dots) do
      local day = series[index]
      local price = day and day[key]
      dot:SetShown(price ~= nil)
      if index > 1 then lines[index - 1]:Hide() end
      if price then
        local x = (index - 0.5) * spacing
        local y = BASELINE + plotHeight * price / ceiling
        dot:SetPoint("CENTER", graph, "BOTTOMLEFT", x, y)
        if priorX then
          local segment = lines[index - 1]
          segment:SetStartPoint("BOTTOMLEFT", graph, priorX, priorY)
          segment:SetEndPoint("BOTTOMLEFT", graph, x, y)
          segment:Show()
        end
        priorX, priorY = x, y
      end
    end
  end

  return function(series, width, height)
    local maximum, high, low = 0
    for _, day in ipairs(series) do
      maximum = math.max(maximum, day.price or 0, day.high or 0)
      if day.high then high = math.max(high or day.high, day.high) end
      if day.low then low = math.min(low or day.low, day.low) end
    end
    local step = TickStep(maximum)
    local ceiling = step * TICK_COUNT
    local axisWidth = MIN_AXIS_WIDTH
    if maximum > 0 then
      for index, label in ipairs(labels) do
        label:SetText(AxisPrice(index * step))
        axisWidth = math.max(axisWidth, math.ceil(label:GetStringWidth()) + AXIS_LABEL_GAP + 2)
      end
    end
    plot:SetPoint("BOTTOMRIGHT", -axisWidth, 0)
    local plotWidth = math.max(1, width - axisWidth)
    local plotHeight = math.max(1, height - 33)
    local spacing = plotWidth / #series
    for index, line in ipairs(grid) do
      local y = BASELINE + plotHeight * index / TICK_COUNT
      line:SetPoint("BOTTOMLEFT", graph, "BOTTOMLEFT", 0, y)
      line:SetWidth(plotWidth)
      line:SetShown(maximum > 0)
      local label = labels[index]
      label:SetPoint("LEFT", graph, "BOTTOMLEFT", plotWidth + AXIS_LABEL_GAP, y)
      label:SetShown(maximum > 0)
    end
    RenderRange(series, "high", highLines, highDots, spacing, plotHeight, ceiling)
    RenderRange(series, "low", lowLines, lowDots, spacing, plotHeight, ceiling)
    return maximum, ceiling, spacing, high, low
  end
end
