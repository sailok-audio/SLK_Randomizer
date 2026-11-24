-- ============================================================
--   FXRSig.lua
--   Parameter signatures: keeps presets / profiles / undo snapshots right
--   when a plugin update inserts, removes or reorders parameters.
--
--   Index sets (allowed, locks, force, sel) stay the stored form; next to them
--   a `sig = { [idx] = { id = "...", name = "..." } }` (only the referenced
--   indices) and the plugin's parameter count say what each index meant when it
--   was written. At load, resolve() maps every index to the parameter it meant.
--
--   Pure module (no reaper calls): the caller gives `getSig(idx) -> {id, name}`
--   for the CURRENT plugin, so it can be tested outside REAPER.
-- ============================================================

local M = {}

-- An id says something only when it is not just the index written as text
-- (VST2 / JSFX return the index, which moves with the update).
local function informative(id, idx)
  return type(id) == "string" and id ~= "" and id ~= tostring(idx)
end

local function sortedKeys(set)
  local l = {}
  for k in pairs(set or {}) do l[#l + 1] = k end
  table.sort(l)
  return l
end

-- Union of index sets -> new set.
function M.union(...)
  local u = {}
  for _, s in ipairs({ ... }) do
    for k in pairs(s or {}) do u[k] = true end
  end
  return u
end

-- Signatures of the indices of `set` (nil entries from getSig are skipped).
function M.capture(set, getSig)
  local out = {}
  for idx in pairs(set or {}) do
    local s = getSig(idx)
    if s then out[idx] = { id = s.id or "", name = s.name or "" } end
  end
  return out
end

-- sets: { key = {[idx]=value}, ... } (e.g. allowed / locks / sel / custom resolved
-- together); values are carried over to the new index.
-- saved: recorded signatures, saved_n: recorded parameter count (may be nil),
-- cur_n: parameter count now, getSig(idx): signature of parameter idx now.
-- Returns out (same keys, new sets), missing (names not found, unique, in index
-- order), remapped (number of distinct indices that moved).
-- No usable `saved` (old files): the sets come back unchanged.
function M.resolve(sets, saved, saved_n, cur_n, getSig)
  local out, missing, seen_missing, moved = {}, {}, {}, {}
  local nmoved = 0
  if type(saved) ~= "table" or next(saved) == nil then
    for k, set in pairs(sets) do
      local c = {}
      for i, v in pairs(set or {}) do c[i] = v end
      out[k] = c
    end
    return out, missing, 0
  end

  local cache = {}
  local function cur(i)
    if i < 0 or i >= cur_n then return nil end
    local c = cache[i]
    if c == nil then c = getSig(i) or false ; cache[i] = c end
    return c or nil
  end

  local function matches(si, s, i)
    local c = cur(i)
    if not c then return false end
    if informative(s.id, si) and informative(c.id, i) then return s.id == c.id end
    return (s.name or "") == (c.name or "")
  end

  -- slow path, built once and only if an index did not match in place
  local by_id, by_name
  local function build()
    by_id, by_name = {}, {}
    for i = 0, cur_n - 1 do
      local c = cur(i)
      if c then
        if informative(c.id, i) then
          local l = by_id[c.id] ; if not l then l = {} ; by_id[c.id] = l end
          l[#l + 1] = i
        end
        local nm = c.name or ""
        if nm ~= "" then
          local l = by_name[nm] ; if not l then l = {} ; by_name[nm] = l end
          l[#l + 1] = i
        end
      end
    end
  end

  local verdict = {}     -- si -> target index or false (decided once, shared by all sets)
  local function target(si)
    local v = verdict[si]
    if v ~= nil then return v end
    local s = saved[si]
    if type(s) ~= "table" then v = si                       -- no signature: as before
    elseif matches(si, s, si) then v = si
    else
      if not by_id then build() end
      v = false
      if informative(s.id, si) then
        local l = by_id[s.id]
        if l and #l == 1 then v = l[1] end
      end
      if v == false and (s.name or "") ~= "" then
        local l = by_name[s.name]
        if l and #l == 1 then v = l[1] end
      end
    end
    verdict[si] = v
    return v
  end

  local order = {}
  for k, set in pairs(sets) do
    local c = {}
    out[k] = c
    for _, si in ipairs(sortedKeys(set)) do
      order[si] = true
      local t = target(si)
      if t then
        c[t] = set[si]
        if t ~= si and not moved[si] then moved[si] = true ; nmoved = nmoved + 1 end
      end
    end
  end
  for _, si in ipairs(sortedKeys(order)) do
    if verdict[si] == false then
      local nm = saved[si] and saved[si].name or ""
      if nm == "" then nm = "#" .. si end
      if not seen_missing[nm] then seen_missing[nm] = true ; missing[#missing + 1] = nm end
    end
  end
  return out, missing, nmoved
end

-- Status line text, or nil when nothing was lost or moved. why = the guess after
-- "remapped", "plugin updated?" when nil, none when "".
-- "Preset test: 2 params not found (Drive, Mix)" / "Preset test: 3 params remapped (plugin updated?)"
local MAX_NAMES = 3
function M.message(label, missing, remapped, why)
  local nmiss = #missing
  if nmiss == 0 and (remapped or 0) == 0 then return nil end
  local function plural(n) return n == 1 and "param" or "params" end
  if nmiss > 0 then
    local shown = {}
    for i = 1, math.min(nmiss, MAX_NAMES) do shown[i] = missing[i] end
    local names = table.concat(shown, ", ")
    if nmiss > MAX_NAMES then names = names .. (", +%d more"):format(nmiss - MAX_NAMES) end
    local s = ("%s: %d %s not found (%s)"):format(label, nmiss, plural(nmiss), names)
    if (remapped or 0) > 0 then s = s .. (", %d remapped"):format(remapped) end
    return s, false
  end
  if why == nil then why = "plugin updated?" end
  return ("%s: %d %s remapped%s"):format(label, remapped, plural(remapped),
    why ~= "" and (" (" .. why .. ")") or ""), true
end

-- Identifier part that survives moving the plugin file: file name without folder
-- + the "<..." UID part, e.g. "C:\VST\a\Foo.vst3<123{ABC" -> "Foo.vst3<123{ABC".
-- nil when the ident has no "<" (JSFX and others: no fallback).
function M.stableIdent(ident)
  if type(ident) ~= "string" then return nil end
  local path, rest = ident:match("^(.-)(<.*)$")
  if not path or rest == "" then return nil end
  local base = path:match("([^/\\]*)$") or path
  if base == "" then return nil end
  return base:lower() .. rest
end

return M
