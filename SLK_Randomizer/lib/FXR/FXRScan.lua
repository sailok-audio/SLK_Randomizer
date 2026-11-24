-- ============================================================
--   FXRScan.lua
--   Track FX chain scanning (containers included) and the
--   focused-FX follow helper.
-- ============================================================

local M = {}

-- Technical plugin identifier (survives user renames in the chain).
function M.getIdent(track, fx_idx)
  local ok, ident = reaper.TrackFX_GetNamedConfigParm(track, fx_idx, "fx_ident")
  if ok and ident and ident ~= "" then return ident end
  local _, name = reaper.TrackFX_GetFXName(track, fx_idx, "")
  return name or "unknown"
end

-- Signature of a parameter: { id, name }. `id` = TrackFX_GetParamIdent (stable
-- parameter ID in VST3, the index in text for Volcano-like plugins), "" when the API is
-- missing. Called at load / save time only, never per frame.
function M.paramSig(track, fx, idx)
  local id = ""
  if reaper.TrackFX_GetParamIdent then
    local ok, a, b = pcall(reaper.TrackFX_GetParamIdent, track, fx, idx, "")
    if ok then
      if type(a) == "string" then id = a elseif type(b) == "string" then id = b end
      -- REAPER 7.81 returns (true, "<index>:<id>"): the index prefix moves with the
      -- parameter, only the part after it is the plugin's own ID
      id = id:match("^%-?%d+:(.*)$") or id
    end
  end
  local _, name = reaper.TrackFX_GetParamName(track, fx, idx, "")
  return { id = id, name = type(name) == "string" and name or "" }
end

-- Display name without the "VST3: " style prefix and vendor suffix.
function M.cleanName(name)
  local n = name:gsub("^[%u%d]+i?:%s*", "")
  n = n:gsub("%s*%(.-%)%s*$", "")
  return n
end

local function isContainer(track, idx)
  local ok, cnt = reaper.TrackFX_GetNamedConfigParm(track, idx, "container_count")
  return ok and cnt ~= "" and tonumber(cnt) ~= nil
end

local function scanChildren(track, parent_idx, depth, prefix, out)
  if depth > 4 then return end
  local ok, cnt_s = reaper.TrackFX_GetNamedConfigParm(track, parent_idx, "container_count")
  if not ok or cnt_s == "" then return end
  local count = tonumber(cnt_s) or 0
  for c = 0, count - 1 do
    local iok, item = reaper.TrackFX_GetNamedConfigParm(track, parent_idx, "container_item." .. c)
    local child = iok and tonumber(item)
    if child then
      local nok, name = reaper.TrackFX_GetFXName(track, child, "")
      if nok and name ~= "" then
        if isContainer(track, child) then
          scanChildren(track, child, depth + 1, prefix .. M.cleanName(name) .. " / ", out)
        else
          out[#out + 1] = { idx = child, name = prefix .. M.cleanName(name), raw = name, ident = M.getIdent(track, child) }
        end
      end
    end
  end
end

-- Returns an ordered list of { idx, name, raw, ident } for a track.
function M.listFX(track)
  local out = {}
  if not track then return out end
  local n = reaper.TrackFX_GetCount(track)
  for i = 0, n - 1 do
    local ok, name = reaper.TrackFX_GetFXName(track, i, "")
    if ok and name ~= "" then
      if isContainer(track, i) then
        scanChildren(track, i, 1, M.cleanName(name) .. " / ", out)
      else
        out[#out + 1] = { idx = i, name = M.cleanName(name), raw = name, ident = M.getIdent(track, i) }
      end
    end
  end
  return out
end

-- Focused / last-touched FX. Returns track, fx_idx or nil.
-- Take FX are ignored (track FX only in this version).
function M.getFocusedFX()
  if reaper.GetTouchedOrFocusedFX then
    local ok, trackidx, itemidx, takeidx, fxidx = reaper.GetTouchedOrFocusedFX(1)
    if ok and itemidx == -1 and fxidx >= 0 then
      local track = (trackidx == -1) and reaper.GetMasterTrack(0) or reaper.GetTrack(0, trackidx)
      if track then return track, fxidx end
    end
    return nil
  end
  if reaper.GetFocusedFX2 then
    local rv, tracknumber, itemnumber, fxnumber = reaper.GetFocusedFX2()
    if (rv & 3) == 1 then
      local track = (tracknumber == 0) and reaper.GetMasterTrack(0) or reaper.GetTrack(0, tracknumber - 1)
      if track then return track, fxnumber end
    end
  end
  return nil
end

-- "3: Drums" (track number first: several tracks may share a name), "MASTER",
-- "" for nil or a deleted track (the pointer is validated).
function M.trackName(track)
  if not track or not reaper.ValidatePtr2(0, track, "MediaTrack*") then return "" end
  if track == reaper.GetMasterTrack(0) then return "MASTER" end
  local num = math.floor(reaper.GetMediaTrackInfo_Value(track, "IP_TRACKNUMBER") or 0)
  local _, name = reaper.GetTrackName(track)
  return ("%d: %s"):format(num, name or "")
end

return M
