-- ============================================================
--   FXRTagger.lua
--   Category registry and automatic parameter categorization by
--   name. Categories are only used to SELECT groups of parameters.
-- ============================================================

local M = {}
local Config = require("FXRConfig")

-- Returns the ordered category list { name, keywords } and a by-name map.
function M.buildRegistry()
  local list, map = {}, {}
  for _, t in ipairs(Config.CATEGORIES) do
    local e = { name = t.name, keywords = t.keywords }
    list[#list + 1] = e ; map[t.name] = e
  end
  return list, map
end

local function matches(lname, kw)
  local ok, res = pcall(string.find, lname, kw)
  if ok and res then return true end
  return lname:find(kw, 1, true) ~= nil
end

-- Returns the list of category names matching a lower-cased parameter name.
function M.autoTags(lname, registry)
  local out = {}
  for _, t in ipairs(registry) do
    for _, kw in ipairs(t.keywords) do
      if kw ~= "" and matches(lname, kw) then
        out[#out + 1] = t.name
        break
      end
    end
  end
  return out
end

-- Sets p.tags on every parameter.
function M.tagParams(params, registry)
  for _, p in ipairs(params) do
    p.tags = M.autoTags(p.lname, registry)
  end
end

return M
