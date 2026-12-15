local _, Companion = ...

local shades = {
  body = { {0.074, 0.063, 0.054}, {0.157, 0.129, 0.100} },
  toolbar = { {0.116, 0.090, 0.068}, {0.192, 0.155, 0.117} },
  plot = { {0.049, 0.064, 0.092}, {0.095, 0.125, 0.172} },
  dateRail = { {0.063, 0.079, 0.108}, {0.111, 0.136, 0.169} },
  menu = { {0.085, 0.071, 0.061}, {0.154, 0.127, 0.099} },
  purchase = { {0.105, 0.085, 0.068}, {0.172, 0.139, 0.107} },
  purchaseAlt = { {0.086, 0.072, 0.061}, {0.140, 0.114, 0.090} },
  scan = { {0.074, 0.307, 0.408}, {0.230, 0.695, 0.830} },
  guild = { {0.220, 0.353, 0.168}, {0.500, 0.722, 0.339} },
  history = { {0.412, 0.267, 0.125}, {0.803, 0.612, 0.321} },
}
local colors = {}

function Companion.Shade(texture, name)
  local bottom, top = unpack(shades[name])
  if texture.SetGradient and CreateColor then
    local gradient = colors[name]
    if not gradient then
      gradient = { CreateColor(bottom[1], bottom[2], bottom[3], 1), CreateColor(top[1], top[2], top[3], 1) }
      colors[name] = gradient
    end
    texture:SetColorTexture(1, 1, 1, 1)
    texture:SetGradient("VERTICAL", gradient[1], gradient[2])
  else
    texture:SetColorTexture(unpack(top))
  end
end

function Companion.PaintBar(column, source)
  column.bar:SetShown(source ~= nil)
  column.barEdge:SetShown(source ~= nil)
  column.barLight:SetShown(source ~= nil)
  if not source then
    return
  end

  local shade
  if source == "Your latest scan" or source == "Your Auctionator scan" then
    shade = "scan"
  elseif source == "Guild scans (lowest received)" or source == "Guild daily low" then
    shade = "guild"
  else
    shade = "history"
  end
  if shade ~= column.barShade then
    column.barShade = shade
    Companion.Shade(column.bar, shade)
  end
end
