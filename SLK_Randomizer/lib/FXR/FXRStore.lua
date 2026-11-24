-- ============================================================
--   FXRStore.lua
--   Persistence: Lua-serialized files (same approach as ReaCurve
--   LFO presets). One file per plugin profile + one global file,
--   and one file per named preset.
--
--   <script dir>/FXRProfiles/global.lua
--   <script dir>/FXRProfiles/<safe fx_ident>.lua
--   <script dir>/FXRPresets/<plugin folder>/<sub/folders>/<name>.lua
--
--   <plugin folder> is chosen by FXRState (profile.preset_folder).
--   Preset names are relative to it, "/" separates sub-folders, no extension.
-- ============================================================

local M = {}

local _dir = nil
local _presets_root = nil

-- ── Serializer ───────────────────────────────────────────────
local function isArray(t)
  local n = 0
  for k in pairs(t) do
    if math.type(k) ~= "integer" or k < 1 then return false end
    n = n + 1
  end
  if n ~= #t then return false end
  -- a border can sit past a hole ({[2],[3],[5]}): ipairs would stop at the hole
  for i = 1, n do
    if t[i] == nil then return false end
  end
  return true
end

local function ser(v, ind)
  local tv = type(v)
  if tv == "string" then return string.format("%q", v) end
  if tv == "number" then
    if v ~= v or v == math.huge or v == -math.huge then return "0" end
    if math.type(v) == "integer" then return tostring(v) end
    return string.format("%.17g", v)
  end
  if tv == "boolean" then return tostring(v) end
  if tv ~= "table" then return "nil" end

  ind = ind or ""
  local ind2 = ind .. "  "
  local out = { "{\n" }
  if isArray(v) then
    for _, item in ipairs(v) do
      out[#out + 1] = ind2 .. ser(item, ind2) .. ",\n"
    end
  else
    local keys = {}
    for k in pairs(v) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b)
      local ta, tb = type(a), type(b)
      if ta ~= tb then return ta < tb end
      return a < b
    end)
    for _, k in ipairs(keys) do
      local ks
      if type(k) == "string" then ks = string.format("[%q]", k)
      else ks = "[" .. ser(k) .. "]" end
      out[#out + 1] = ind2 .. ks .. " = " .. ser(v[k], ind2) .. ",\n"
    end
  end
  out[#out + 1] = ind .. "}"
  return table.concat(out)
end

M.serialize = ser

-- ── Paths ────────────────────────────────────────────────────
function M.init(script_dir)
  _dir = script_dir .. "FXRProfiles/"
  reaper.RecursiveCreateDirectory(_dir, 0)
  _presets_root = script_dir .. "FXRPresets/"
  reaper.RecursiveCreateDirectory(_presets_root, 0)
end

function M.dir() return _dir end
function M.presetsRoot() return _presets_root end

-- djb2 hash → short hex, used to keep file names unique after sanitizing.
local function shortHash(s)
  local h = 5381
  for i = 1, #s do
    h = ((h << 5) + h + s:byte(i)) & 0xFFFFFFFF
  end
  return string.format("%08x", h)
end

-- fx_ident → safe file name (2026-11-21): plugin file name without path, UID or
-- extension, + hash of the whole ident ("bubbler_8a010e48.lua"); the hash keeps
-- two plugins with the same file name (WaveShell) apart.
function M.identToFile(ident)
  local base = ident:match("^[^<{]*") or ident
  base = base:match("([^\\/]*)$") or base
  base = base:gsub("%.%w+$", "")
  local clean = base:gsub("[^%w%-_%.]", "_"):gsub("_+", "_"):gsub("^_", ""):gsub("_$", "")
  if #clean > 40 then clean = clean:sub(1, 40) end
  if clean == "" then clean = "plugin" end
  return clean .. "_" .. shortHash(ident) .. ".lua"
end

-- File name used before 2026-11-21 (whole ident, up to 70 chars): read once, then renamed.
local function legacyFile(ident)
  local clean = ident:gsub("[^%w%-_%.]", "_")
  clean = clean:gsub("_+", "_")
  if #clean > 70 then clean = clean:sub(-70) end
  return clean .. "_" .. shortHash(ident) .. ".lua"
end

-- ── Raw read / write ─────────────────────────────────────────
-- A file is never overwritten in place (2026-10-13): the new content goes to
-- `<path>.tmp`, the previous file steps aside as `<path>.bak`, then the temporary
-- file takes the name. A write, close or rename that fails leaves the previous
-- file as it was (put back from .bak when the last step is the one that failed).
-- Returns true, or false + why.
local function writeFile(path, tbl)
  local ok, data = pcall(ser, tbl)
  if not ok then return false, tostring(data) end
  local tmp, bak = path .. ".tmp", path .. ".bak"
  local f, err = io.open(tmp, "w")
  if not f then return false, tostring(err) end
  local wrote, why = f:write("-- SLK_Randomizer data file (auto-generated)\nreturn " .. data .. "\n")
  local closed, close_err = f:close()
  if not wrote or not closed then os.remove(tmp) ; return false, tostring(why or close_err) end
  -- Windows cannot rename over an existing file: the previous version steps aside first
  local had_old = false
  local old = io.open(path, "r")
  if old then
    old:close()
    had_old = true
    local bf = io.open(bak, "r")
    if bf then
      bf:close()
      local removed, rerr = os.remove(bak)
      if not removed then os.remove(tmp) ; return false, tostring(rerr) end
    end
    local moved, merr = os.rename(path, bak)
    if not moved then os.remove(tmp) ; return false, tostring(merr) end
  end
  local installed, ierr = os.rename(tmp, path)
  if not installed then
    local restored, rsterr = true, nil
    if had_old then restored, rsterr = os.rename(bak, path) end
    os.remove(tmp)
    local msg = tostring(ierr)
    if not restored then msg = msg .. "; the previous file is at " .. bak .. " (" .. tostring(rsterr) .. ")" end
    return false, msg
  end
  return true
end

-- Table of a data file, or nil (data files only: profiles, global, presets;
-- empty environment, text chunks).
local function readRaw(path)
  local f = io.open(path, "r")
  if not f then return nil end
  f:close()
  local chunk = loadfile(path, "t", {})
  if not chunk then return nil end
  local ok, res = pcall(chunk)
  if ok and type(res) == "table" then return res end
  return nil
end

-- The file, or its `.bak` when the file is there but cannot be read (damaged,
-- half-written): M.recovered then names the file, for the status line. A missing
-- file is missing (a Default.lua deleted by hand stays deleted), unless a `.tmp`
-- sits next to it: a write stopped between its two renames, the `.bak` is the file.
M.recovered = nil
local function readFile(path)
  local t = readRaw(path)
  if t then return t end
  local f = io.open(path, "r")
  if f then
    f:close()
  else
    local tf = io.open(path .. ".tmp", "r")
    if not tf then return nil end
    tf:close()
  end
  t = readRaw(path .. ".bak")
  if t then M.recovered = path end
  return t
end

-- ── Global ───────────────────────────────────────────────────
function M.loadGlobal()
  return readFile(_dir .. "global.lua")
end

function M.saveGlobal(tbl)
  return writeFile(_dir .. "global.lua", tbl)
end

-- ── Profiles ─────────────────────────────────────────────────
function M.loadProfile(ident)
  local t = readFile(_dir .. M.identToFile(ident))
  if t then return t end
  -- old long name: written under the new name, then removed (kept if the write fails)
  local old = _dir .. legacyFile(ident)
  if old == _dir .. M.identToFile(ident) then return nil end
  t = readFile(old)
  if t and writeFile(_dir .. M.identToFile(ident), t) then
    os.remove(old) ; os.remove(old .. ".bak") ; os.remove(old .. ".tmp")
  end
  return t
end

-- Profile of the same plugin found under another ident (plugin file moved or
-- renamed folder): same file name + UID part. Reads every profile, so call it
-- only when the exact profile is missing. Returns the table or nil; the file is
-- left where it is.
function M.findProfileByStable(ident, stable_of)
  local want = stable_of(ident)
  if not want or not reaper.EnumerateFiles then return nil end
  local dir = _dir
  reaper.EnumerateFiles(dir, -1)
  local names, i = {}, 0
  while true do
    local f = reaper.EnumerateFiles(dir, i)
    if not f or f == "" or f == 0 then break end
    if f:match("%.[Ll][Uu][Aa]$") and f ~= "global.lua" then names[#names + 1] = f end
    i = i + 1
  end
  table.sort(names)
  for _, f in ipairs(names) do
    local p = readRaw(dir .. f)     -- other plugins' files: no .bak fallback, no M.recovered
    if p and type(p.ident) == "string" and p.ident ~= ident and stable_of(p.ident) == want then
      return p
    end
  end
  return nil
end

function M.saveProfile(ident, tbl)
  return writeFile(_dir .. M.identToFile(ident), tbl)
end

function M.deleteProfile(ident)
  os.remove(_dir .. M.identToFile(ident))
  os.remove(_dir .. legacyFile(ident))
end

-- ── Named presets (one file each) ────────────────────────────
-- `dir` = absolute plugin preset folder with a trailing "/".

-- Windows-safe single path segment (folder or file name, no separators).
function M.sanitizeSegment(seg)
  seg = (seg or ""):gsub('[%c\\/:*?"<>|]', "_")
  seg = seg:gsub("^%s+", ""):gsub("[%s%.]+$", "")
  if seg == "" or seg == "." or seg == ".." then return "" end
  return seg
end

-- Preset name: "/"-separated segments, each sanitized, no extension.
function M.sanitizeName(name)
  name = (name or ""):gsub("\\", "/")
  local parts = {}
  for seg in (name .. "/"):gmatch("([^/]*)/") do
    seg = (seg:gsub('[%c:*?"<>|]', "_"):gsub("^%s+", ""):gsub("%s+$", ""))
    if seg ~= "" and seg ~= "." and seg ~= ".." then parts[#parts + 1] = seg end
  end
  return table.concat(parts, "/")
end

local function presetPath(dir, name)
  return dir .. M.sanitizeName(name) .. ".lua"
end

function M.presetExists(dir, name)
  if not dir or not name or M.sanitizeName(name) == "" then return false end
  local f = io.open(presetPath(dir, name), "r")
  if f then f:close() return true end
  return false
end

-- Writes a preset file. Returns the sanitized name, or nil + "exists" / error text.
function M.presetSave(dir, name, tbl, overwrite)
  if not dir then return nil, "No plugin folder" end
  name = M.sanitizeName(name)
  if name == "" then return nil, "Empty name" end
  if not overwrite and M.presetExists(dir, name) then return nil, "exists" end
  local path = presetPath(dir, name)
  local sub = path:match("^(.+[/\\])")
  if sub and reaper.RecursiveCreateDirectory then reaper.RecursiveCreateDirectory(sub, 0) end
  local ok, err = writeFile(path, tbl)
  if not ok then return nil, "Cannot write: " .. path .. " (" .. tostring(err) .. ")" end
  return name
end

-- Returns the raw table of a preset file, or nil + error.
function M.presetLoad(dir, name)
  if not dir or not name then return nil, "No preset" end
  local res = readFile(presetPath(dir, name))
  if not res then return nil, "Cannot read preset" end
  return res
end

function M.presetDelete(dir, name)
  if not dir or not name or M.sanitizeName(name) == "" then return false end
  return os.remove(presetPath(dir, name)) and true or false
end

local function ciLess(a, b)
  local la, lb = a:lower(), b:lower()
  if la ~= lb then return la < lb end
  return a < b
end

-- Sorted preset names under `dir`: sub-folders first (recursively), then the
-- folder's own files, both alphabetical (case-insensitive).
function M.presetList(dir)
  local names = {}
  if not dir or not reaper.EnumerateFiles then return names end
  local function scan(d, prefix, depth)
    -- index -1 forces REAPER to rescan the directory instead of using its cache
    reaper.EnumerateFiles(d, -1)
    if reaper.EnumerateSubdirectories then reaper.EnumerateSubdirectories(d, -1) end
    local files, subs = {}, {}
    local i = 0
    while true do
      local f = reaper.EnumerateFiles(d, i)
      if not f or f == "" or f == 0 then break end
      if f:match("%.[Ll][Uu][Aa]$") then files[#files + 1] = f:sub(1, -5) end
      i = i + 1
    end
    if reaper.EnumerateSubdirectories and depth < 6 then
      local j = 0
      while true do
        local sd = reaper.EnumerateSubdirectories(d, j)
        if not sd or sd == "" or sd == 0 then break end
        subs[#subs + 1] = sd
        j = j + 1
      end
    end
    table.sort(subs, ciLess)
    table.sort(files, ciLess)
    for _, sd in ipairs(subs) do scan(d .. sd .. "/", prefix .. sd .. "/", depth + 1) end
    for _, f in ipairs(files) do names[#names + 1] = prefix .. f end
  end
  scan(dir, "", 0)
  return names
end

return M
