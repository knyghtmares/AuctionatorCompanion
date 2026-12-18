local _, Companion = ...

-- Trade goods subclasses from the item metadata returned by GetItemInfoInstant.
local categories = {
  ["trade goods"] = {}, ["materials"] = {}, ["crafting materials"] = {},
  ["crafting supplies"] = {}, ["tradegoods"] = {},
  ["cloth"] = {5}, ["leather"] = {6}, ["leathers"] = {6},
  ["metal & stone"] = {7}, ["metals"] = {7}, ["stone"] = {7},
  ["cooking"] = {8}, ["cooking materials"] = {8},
  ["herb"] = {9}, ["herbs"] = {9},
  ["elemental"] = {10}, ["elementals"] = {10}, ["elemental materials"] = {10},
  ["enchanting"] = {12}, ["enchanting materials"] = {12},
  ["jewelcrafting"] = {4}, ["parts"] = {1}, ["explosives"] = {2}, ["devices"] = {3},
  ["materials and supplies"] = {13}, ["other trade goods"] = {11},
  ["ore"] = {7, "ore"}, ["ores"] = {7, "ore"},
  ["bar"] = {7, "bar"}, ["bars"] = {7, "bar"},
}

function Companion.IsFetchFilter(query)
  query = query:match("^%s*(.-)%s*$"):lower()
  return categories[query] ~= nil or (query:find("*", 1, true) and query:find("[^%s*|]") ~= nil)
end

function Companion.CreateFetchMatcher(query)
  query = query:lower()
  local category = categories[query]
  if category then
    return function(key, getName)
      local id = tonumber(key) or tonumber(key:match("^g[r]?:(%d+)"))
      if not id then return false end
      local _, _, _, _, _, class, subclass = C_Item.GetItemInfoInstant(id)
      if not category[1] then return class == 7 or class == 5 end
      if class ~= 7 or subclass ~= category[1] then return false end
      if not category[2] then return true end
      local name = getName(key)
      return name and name:lower():find("%f[%a]" .. category[2] .. "%f[%A]") ~= nil
    end
  end
  if query:find("*", 1, true) then
    local pattern = query:gsub("([%(%)%.%%%+%-%?%[%]%^%$])", "%%%1"):gsub("%*+", ".*")
    return function(key, getName)
      local name = getName(key)
      return name and name:lower():match("^" .. pattern .. "$") ~= nil
    end
  end
  return function(key, getName)
    local name = getName(key)
    return name and name:lower():find(query, 1, true) ~= nil
  end
end
