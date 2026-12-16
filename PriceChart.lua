local _, Companion = ...
local TICK_COUNT = 4
local BASELINE = 22
local MIN_AXIS_WIDTH = 36
local AXIS_LABEL_GAP = 6
local PRICE_COLOR = {0.40, 0.86, 0.94}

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

function Companion.CreatePriceOverlay(graph)
  local plot = CreateFrame("Frame", nil, graph, BackdropTemplateMixin and "BackdropTemplate")
  plot:SetPoint("TOPLEFT")
  plot:SetPoint("BOTTOMRIGHT", -MIN_AXIS_WIDTH, 0)
  if plot.SetBackdrop then
    plot:SetBackdrop({ edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 12 })
    plot:SetBackdropBorderColor(0.46, 0.43, 0.37, 1)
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
    line:SetColorTexture(0.63, 0.73, 0.82, 0.12)
    line:SetHeight(1)
    grid[index] = line
    local label = graph:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    labels[index] = label
  end
  local supplyLabel = graph:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  supplyLabel:SetText("Listed supply")
  supplyLabel:SetTextColor(0.56, 0.72, 0.7)
  local divider = graph:CreateTexture(nil, "BORDER")
  divider:SetColorTexture(0.55, 0.65, 0.7, 0.34)
  divider:SetHeight(1)

  local layer = CreateFrame("Frame", nil, graph)
  layer:SetAllPoints()
  layer:SetFrameLevel(graph:GetFrameLevel() + 3)
  local supplyBars, ranges, dots, halos, segments = {}, {}, {}, {}, {}

  local function Texture(pool, index, sublevel, r, g, b, a)
    local texture = pool[index]
    if not texture then
      texture = layer:CreateTexture(nil, "ARTWORK", nil, sublevel)
      texture:SetColorTexture(r, g, b, a)
      pool[index] = texture
    end
    return texture
  end

  local function RenderSeries(series, spacing, bottom, plotHeight, ceiling, maxSupply)
    local dotsUsed, linesUsed = 0, 0
    local lastX, lastY
    local function Plot(x, price)
      local y = bottom + plotHeight * price / ceiling
      dotsUsed = dotsUsed + 1
      local dot = Texture(dots, dotsUsed, 3, PRICE_COLOR[1], PRICE_COLOR[2], PRICE_COLOR[3], 1)
      local halo = Texture(halos, dotsUsed, 2, PRICE_COLOR[1], PRICE_COLOR[2], PRICE_COLOR[3], 0.18)
      halo:SetSize(8, 8)
      halo:SetPoint("CENTER", graph, "BOTTOMLEFT", x, y)
      halo:Show()
      dot:SetSize(4, 4)
      dot:SetPoint("CENTER", graph, "BOTTOMLEFT", x, y)
      dot:Show()
      if lastX and (lastX ~= x or lastY ~= y) then
        linesUsed = linesUsed + 1
        local strokes = segments[linesUsed]
        if not strokes then
          local glow = layer:CreateLine(nil, "ARTWORK", nil, 1)
          glow:SetThickness(5)
          glow:SetColorTexture(PRICE_COLOR[1], PRICE_COLOR[2], PRICE_COLOR[3], 0.15)
          local line = layer:CreateLine(nil, "ARTWORK", nil, 2)
          line:SetThickness(2)
          line:SetColorTexture(unpack(PRICE_COLOR))
          strokes = {glow, line}
          segments[linesUsed] = strokes
        end
        for _, line in ipairs(strokes) do
          line:SetStartPoint("BOTTOMLEFT", graph, lastX, lastY)
          line:SetEndPoint("BOTTOMLEFT", graph, x, y)
          line:Show()
        end
      end
      lastX, lastY = x, y
    end

    for index = 1, 30 do
      local day = series[index]
      local x = (index - 0.5) * spacing
      local supply = day and day.supply
      local bar = Texture(supplyBars, index, 0, 0.28, 0.65, 0.57, 0.8)
      bar:SetShown(supply ~= nil and supply > 0 and maxSupply > 0)
      if bar:IsShown() then
        bar:SetPoint("BOTTOM", graph, "BOTTOMLEFT", x, BASELINE)
        bar:SetSize(math.max(1, math.min(26, spacing * 0.5)), math.max(1, (bottom - BASELINE - 10) * supply / maxSupply))
      end

      local range = ranges[index]
      if not range then
        range = {}
        for part = 1, 3 do
          local mark = layer:CreateTexture(nil, "ARTWORK", nil, 1)
          mark:SetColorTexture(0.96, 0.77, 0.51, 0.74)
          range[part] = mark
        end
        ranges[index] = range
      end
      local hasRange = day and day.low and day.high
      for _, mark in ipairs(range) do mark:SetShown(hasRange ~= nil) end
      if hasRange then
        local lo = bottom + plotHeight * day.low / ceiling
        local hi = bottom + plotHeight * day.high / ceiling
        range[1]:SetPoint("BOTTOM", graph, "BOTTOMLEFT", x, lo)
        range[1]:SetSize(1, math.max(1, hi - lo))
        for part = 2, 3 do
          range[part]:SetPoint("CENTER", graph, "BOTTOMLEFT", x, part == 2 and lo or hi)
          range[part]:SetSize(math.max(1, math.min(10, spacing * 0.45)), 1)
        end
        range[3]:SetShown(hi > lo)
      end

      if day and day.scans and #day.scans > 0 then
        for _, scan in ipairs(day.scans) do
          Plot((index - 1) * spacing + Companion.GetHourlyScanX(spacing, scan.minuteFraction), scan.price)
        end
      elseif day and day.price then
        local offset = spacing / 2
        if day.hourly and day.scanTimestamp then
          offset = Companion.GetHourlyScanX(spacing, (day.scanTimestamp - day.timestamp) / 3600)
        end
        Plot((index - 1) * spacing + offset, day.price)
      else
        lastX, lastY = nil, nil
      end
    end
    for index = dotsUsed + 1, #dots do
      dots[index]:Hide()
      halos[index]:Hide()
    end
    for index = linesUsed + 1, #segments do
      for _, line in ipairs(segments[index]) do line:Hide() end
    end
  end
  return function(series, width, height)
    local maximum, maxSupply, high, low = 0, 0
    for _, day in ipairs(series) do
      maximum = math.max(maximum, day.price or 0, day.high or 0)
      maxSupply = math.max(maxSupply, day.supply or 0)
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
    local bottom = BASELINE
    if maxSupply > 0 then
      bottom = bottom + math.min(88, math.max(34, height * 0.18))
    end
    local plotHeight = math.max(1, height - bottom - 11)
    divider:SetPoint("BOTTOMLEFT", graph, "BOTTOMLEFT", 2, bottom)
    divider:SetWidth(math.max(1, plotWidth - 4))
    divider:SetShown(maxSupply > 0)
    supplyLabel:SetPoint("TOPLEFT", graph, "BOTTOMLEFT", 7, bottom - 4)
    supplyLabel:SetShown(maxSupply > 0)
    local spacing = plotWidth / #series
    for index, line in ipairs(grid) do
      local y = bottom + plotHeight * index / TICK_COUNT
      line:SetPoint("BOTTOMLEFT", graph, "BOTTOMLEFT", 0, y)
      line:SetWidth(plotWidth)
      line:SetShown(maximum > 0)
      local label = labels[index]
      label:SetPoint("LEFT", graph, "BOTTOMLEFT", plotWidth + AXIS_LABEL_GAP, y)
      label:SetShown(maximum > 0)
    end
    RenderSeries(series, spacing, bottom, plotHeight, ceiling, maxSupply)
    return maximum, ceiling, spacing, high, low, bottom, plotHeight
  end
end
