-- ============================================================
--   FXRState.lua
--   Runtime state + orchestration (the "model" of the tool).
--   UI panels only talk to this module.
--
--   Per plugin profile (FXRProfiles/<ident>.lua):
--     { ident, name, current = config, active_preset = name|nil, preset_folder = "Volcano 3 (VST3)" }
--   config:
--     { allowed = {[idx]=true}, locks = {[idx]=true}, strength, range_lo, range_hi,
--       custom = {[idx] = { lo, hi, width }}, order = {[idx] = rank} }
--     (strength = WIDTH, range_* = RANGE in the UI; custom = a chip's own RANGE
--     and / or WIDTH, set from its right-click menu, orange corner on the chip;
--     the two axes are independent: an entry is { lo, hi }, { width } or all three,
--     a missing field follows the global slider;
--     order = place of the ALLOW chips in the "Custom order" sort, ranks 1..n
--     over every allowed index, or empty when it is the plugin order)
--
--   "Default" is the plugin's starting point (2026-10-10; it was a virtual
--   read-only preset before): the reserved file Default.lua at the root of the
--   plugin's preset folder. A new instance of the plugin (no P_EXT state yet)
--   starts from it when it exists, else from the factory state (everything
--   blocked, default settings). SAVE on Default writes the file, "Set as
--   Default" copies a named preset onto it; going back to the factory state =
--   deleting the file in the explorer (no delete in the UI). Default is not a
--   named preset: S.preset_name stays nil while it is active, and it is not
--   in the preset list.
--   `current` is the live config. It is never restored from the profile
--   (only `preset_folder` and `force` are remembered per plugin): a plugin
--   load starts from the FX instance's own state kept in the track P_EXT
--   (the undo mirror, saved with the project), or from Default when there is
--   none. Switching between tracks / FX thus keeps each instance's state.
--   Named presets are copies made with SAVE / SAVE AS and are never modified
--   implicitly.
--
--   Named presets are one file each (config + informative `plugin`, `ident`):
--     FXRPresets/<profile.preset_folder>/<sub/folders>/<name>.lua
--   Names are relative to the plugin folder, "/" = sub-folder. The active
--   preset's config (for Default: the one of Default.lua) is kept in memory
--   (_preset_ref) for the SAVE / modified check.
--   Old profiles with an inline `presets` table are migrated to files on load.
--
--   Parameters filtered out (rules of FXRQualify):
--     S.params      every qualified parameter, plugin order (the rules the user switched off,
--                   global setting rules_off, let their parameters through: p.rule_off = the rule).
--                   Zones, counts, rolls, LEARN, value bars and the tables work on this list
--     S.skipped     the parameters a rule rejected { idx, name, value, rule, forced, copies? },
--                   sorted by idx. Force works on all of them (forced = a chip)
--     S.rejected    the entries of S.skipped that are not forced ("N filtered out")
--     S.rules()     { { id, label, count, on }... } in Qualify.RULE_ORDER: how many parameters each
--                   rule filters out on this plugin (a rule the user switched off: how many it lets
--                   through, the same number: a parameter belongs to the first rule that catches
--                   it and to that one only), and whether the user keeps it on
--     S.setRuleOn(id, on)   global setting S.global.rules_off = { [id] = true }, re-qualifies
--   Nothing leaves or enters the zones during a session: the parameters a rule filters out are
--   decided when the plugin is loaded and at each re-qualification (Force, a rule switched
--   on / off, a re-scan after the plugin renamed its parameters). What the plugin does with its
--   own modules (a band or an LFO switched on or off) changes nothing to the list. The config
--   (ALLOW / BLOCK, freeze, own RANGE / WIDTH) of a filtered-out parameter stays: presets and the
--   undo mirror do not change.
-- ============================================================

local S = {}

local Config  = require("FXRConfig")
local Store   = require("FXRStore")
local Scan    = require("FXRScan")
local Qualify = require("FXRQualify")
local Tagger  = require("FXRTagger")
local Rules   = require("FXRRules")
local Engine  = require("FXREngine")
local Learn   = require("FXRLearn")
local Sig     = require("FXRSig")
local Logger  = require("Logger")

S.DEFAULT_NAME = "Default"

-- ── Public state ─────────────────────────────────────────────
S.track       = nil
S.fx_idx      = -1
S.fx_ident    = ""
S.fx_name     = ""
S.fx_list     = {}
S.list_track  = nil
S.fx_guid     = nil     -- GUID of the loaded FX: followed when it moves in the chain, lost when deleted
S.lost_t      = 0       -- time the loaded FX (or its track) was deleted: the UI closes everything

S.params      = {}      -- every qualified parameter { idx, name, lname, kind, steps, tags, rule_off, allowed, locked, included },
                        -- plugin order: what the zones, the counts, the rolls and LEARN work on
S.counts      = { allowed = 0, blocked = 0, locked = 0, active = 0 }
S.rejected    = 0       -- skipped parameters not forced back
S.skipped     = {}      -- { idx, name, value, rule, forced, copies? } from FXRQualify

S.global      = nil
S.registry    = {}

S.profile     = nil
S.preset      = nil     -- alias of profile.current
S.preset_name = nil     -- active named preset or nil (= Default)
S.modified    = false   -- current differs from the active preset (or from Default)

S.learn       = false
S.learn_touch = {}      -- { [idx] = time } last touch LEARN saw on each parameter,
                        -- already allowed or not; the chips blink from it (UI reads it)
S.sel         = {}      -- selected parameter chips { [idx]=true }
S.last_roll   = { idx = {}, held = {}, t = 0 }   -- indices moved by the last roll, indices MUTATE /
                        -- the dice picked but could not move, and its time (chip flashes in the UI);
                        -- roll = true when a roll set it (not an undo / redo flash): the chips bounce too
S.undo_seq    = 0       -- incremented each time a saved state is applied (an undo / redo, or the one an FX instance
                        -- kept in the project, at its load): it replaces S.sel; read-only for the UI
S.values      = {}      -- { [idx] = normalized value } of the ALLOW parameters, refreshed every
                        -- frame (value bar along the ALLOW chips; read-only for the UI)

-- Freeze ("lock" in this API) belongs to the parameter, in ALLOW and BLOCK, and
-- is kept when a chip changes zone (decision 2026-10-08, tried in FXRUILab).
-- In BLOCK it changes nothing to a roll; it matters once the chip is allowed.
-- false = old rule: lock in ALLOW only, cleared when moved to BLOCK.
S.LOCK_ANYWHERE = true

-- ── Private ──────────────────────────────────────────────────
local _dirty_profile = false
local _dirty_global  = false
local _dirty_t       = 0
local _focus_t       = 0
local _focus_key     = ""
local _rescan_t      = 0
local _last_fx       = {}    -- track GUID -> GUID of the FX last loaded on it (session only)
local _last_proj     = {}    -- project (tostring) -> { track = GUID, fx = GUID } last loaded in that tab
local _proj          = nil   -- current project tab, to detect a switch
local _sel_track     = false -- track selected in REAPER at the last frame (false = not seen yet)
local _fingerprint   = ""   -- param count + names at the last qualification

-- Plugins such as Reaktor rename their parameters when another ensemble or
-- snapshot is loaded; the chips must follow without a manual SCAN.
local function paramFingerprint(track, fx)
  local n = reaper.TrackFX_GetNumParams(track, fx)
  local t = { tostring(n) }
  for i = 0, n - 1 do
    local _, name = reaper.TrackFX_GetParamName(track, fx, i, "")
    t[#t + 1] = name or ""
  end
  return table.concat(t, "\0")
end

local function deepcopy(v)
  if type(v) ~= "table" then return v end
  local o = {}
  for k, x in pairs(v) do o[k] = deepcopy(x) end
  return o
end

-- ── Parameter signatures (plugin updates) ────────────────────
-- Index sets are stored with { id, name } of each referenced parameter (FXRSig)
-- so a plugin update that inserts / removes / reorders parameters does not make
-- a preset hit the wrong one. Read at load / save time, cached per loaded FX.
local _sigs        = {}     -- idx -> signature, current FX (cleared on load / re-scan)
local _nparams     = nil
local _schema      = nil    -- idx -> signature of every chip at the last qualification (rescan remap)
local _schema_n    = 0      -- parameter count then
local _load_notes  = {}     -- messages produced while loading an FX, shown after the "N params" line
local _edit        = nil    -- { idx, v0 } parameter being edited (VALUE slider) and its value before the edit
S.rescan_seq = 0            -- bumped at each live rescan: the UI drops an edit in progress

local function sigTrackOK()
  return S.track ~= nil and S.fx_idx >= 0 and reaper.ValidatePtr2(0, S.track, "MediaTrack*")
end

local function curN()
  if not sigTrackOK() then return 0 end
  if not _nparams then _nparams = reaper.TrackFX_GetNumParams(S.track, S.fx_idx) end
  return _nparams
end

local function curSig(idx)
  local s = _sigs[idx]
  if s ~= nil then return s or nil end
  if not sigTrackOK() or idx < 0 or idx >= curN() or Scan.getIdent(S.track, S.fx_idx) ~= S.fx_ident then
    return nil     -- not cached: the FX behind fx_idx is no longer ours
  end
  s = Scan.paramSig(S.track, S.fx_idx, idx)
  _sigs[idx] = s
  return s
end

local function resetSigCache() _sigs, _nparams = {}, nil end

local function newConfig()
  local d = Config.PRESET_DEFAULTS
  return { allowed = {}, locks = {}, strength = d.strength,
           range_lo = d.range_lo, range_hi = d.range_hi, custom = {}, order = {} }
end

-- ALLOW indices in their custom order: ranked ones by rank, then the others
-- (newcomers, entries lost by a remap) in plugin order.
local function allowSeq(cfg)
  local order, l = cfg.order or {}, {}
  for idx in pairs(cfg.allowed or {}) do l[#l + 1] = idx end
  table.sort(l, function(a, b)
    local ra, rb = order[a], order[b]
    if ra and rb then if ra ~= rb then return ra < rb end return a < b end
    if ra or rb then return ra ~= nil end
    return a < b
  end)
  return l
end

-- Canonical form: ranks 1..n, or empty when the sequence is the plugin order
-- (so a preset without custom order does not look modified).
local function orderFromSeq(seq)
  local o, plain = {}, true
  for k, idx in ipairs(seq) do
    o[idx] = k
    if k > 1 and seq[k - 1] > idx then plain = false end
  end
  return plain and {} or o
end

-- custom[idx] = { lo, hi } | { width } | { lo, hi, width }: a field present = that axis is the chip's own, a
-- field missing = the axis follows the global slider (2026-10-16, user: the two axes are independent; it
-- replaces the 2026-10-13 evening model where an entry was detached from both sliders and carried a copy of
-- the global value of the axis he had not touched). An entry with nothing left is dropped. Partial entries
-- stay partial.
local function cleanCustom(c)
  local out = {}
  if type(c) ~= "table" then return out end
  for idx, e in pairs(c) do
    if math.type(idx) == "integer" and type(e) == "table" then
      local lo, hi, w = tonumber(e.lo), tonumber(e.hi), tonumber(e.width)
      local n = {}
      if lo and hi then
        lo, hi = math.max(0, math.min(1, lo)), math.max(0, math.min(1, hi))
        if lo > hi then lo, hi = hi, lo end
        n.lo, n.hi = lo, hi
      end
      if w then n.width = math.max(0, math.min(1, w)) end
      if next(n) then out[idx] = n end
    end
  end
  return out
end

-- Migration of the data written under the 2026-10-13 model (an entry carried a copy of the global value of
-- the axis the user had not set): an own axis equal to the preset's global (1e-9) becomes a follower again.
-- Applied once per source, only to data that is not marked CUSTOM_MODEL: preset files and Default.lua (field
-- `model`, written by presetFileTable) and undo-mirror snapshots (field `m`, written by undoSnapshot), so
-- that an axis the user set to the value of the global slider on purpose is not erased at each load or
-- undo / redo. A file or snapshot written before the marker existed loses such an axis (it follows the
-- global slider, which has the same value until he moves it).
local CUSTOM_MODEL = 2
local function migrateCustom(p)
  local lo, hi, gw = p.range_lo or 0, p.range_hi or 1, p.strength or Config.PRESET_DEFAULTS.strength
  for idx, e in pairs(p.custom) do
    if e.lo and math.abs(e.lo - lo) <= 1e-9 and math.abs(e.hi - hi) <= 1e-9 then e.lo, e.hi = nil, nil end
    if e.width and math.abs(e.width - gw) <= 1e-9 then e.width = nil end
    if next(e) == nil then p.custom[idx] = nil end
  end
end

local function ensureFields(p)
  local d = Config.PRESET_DEFAULTS
  p.allowed = p.allowed or {}
  p.locks   = p.locks or {}
  p.custom  = cleanCustom(p.custom)
  if type(p.order) ~= "table" then p.order = {} end
  p.order   = orderFromSeq(allowSeq(p))
  if p.strength == nil then p.strength = d.strength end
  if p.range_lo == nil then p.range_lo = d.range_lo end
  if p.range_hi == nil then p.range_hi = d.range_hi end
  -- keys from older file formats
  p.allow, p.block, p.overrides, p.density, p.include_untagged, p.mode = nil, nil, nil, nil, nil, nil
  p.include_discrete = nil   -- DISCRETE / SKIP toggle removed 2026-10-08: every kind takes part
end

-- Config of the active preset as last read / written. For Default it is the config
-- of Default.lua; nil = no such file, the factory state is then the reference.
local _preset_ref   = nil
local _has_default  = false    -- Default.lua exists in the plugin's preset folder (S.hasDefaultFile)
local _preset_names = {}    -- cached listing for the UI
local _dirs_made    = {}    -- preset folders already created this session

-- ── Preset files ─────────────────────────────────────────────
local CONFIG_KEYS = { "allowed", "locks", "strength", "range_lo", "range_hi", "custom", "order" }

local function isReservedName(name)
  return name:lower() == S.DEFAULT_NAME:lower()
end

-- Plugin folder name: original plugin name (renames ignored), vendor suffix
-- dropped, type in brackets: "VST3: Volcano 3 (FabFilter)" -> "Volcano 3 (VST3)".
local function computeFolder(track, fx_idx, ident, fallback_name)
  local raw
  local ok, v = reaper.TrackFX_GetNamedConfigParm(track, fx_idx, "fx_name")
  if ok and type(v) == "string" and v ~= "" then raw = v end
  if not raw then
    local _, n = reaper.TrackFX_GetFXName(track, fx_idx, "")
    if type(n) == "string" and n ~= "" then raw = n end
  end
  local folder = ""
  if raw then
    local kind = raw:match("^([%u%d]+)i?:%s*")
    local base = Scan.cleanName(raw)
    folder = Store.sanitizeSegment(kind and (base .. " (" .. kind .. ")") or base)
  end
  if folder == "" then folder = Store.sanitizeSegment(fallback_name) end
  if folder == "" then folder = (Store.identToFile(ident):gsub("%.lua$", "")) end
  return folder
end

-- Absolute preset folder of a profile ("/" at the end), not created.
local function dirOf(profile)
  local root = Store.presetsRoot()
  if not root or not profile or not profile.preset_folder then return nil end
  return root .. profile.preset_folder .. "/"
end

local function configFromTable(t)
  local c = {}
  for _, k in ipairs(CONFIG_KEYS) do c[k] = deepcopy(t[k]) end
  ensureFields(c)
  return c
end

-- Compares the config fields only: a stray inherited key must not keep "*" on.
local function updateModified()
  if not S.profile or not S.preset then S.modified = false return end
  local ref = _preset_ref or newConfig()    -- the active preset's / Default.lua's config, else the factory state
  S.modified = Store.serialize(configFromTable(S.preset)) ~= Store.serialize(ref)
end

-- Entry of the preset list matching `name` ignoring case (Windows file names
-- are case-insensitive); `name` itself when there is none.
local function canonicalName(name)
  if type(name) ~= "string" then return name end
  local l = name:lower()
  for _, n in ipairs(_preset_names) do
    if n:lower() == l then return n end
  end
  return name
end

-- File content: config + informative metadata.
local function presetFileTable(cfg)
  local t = {}
  for _, k in ipairs(CONFIG_KEYS) do t[k] = deepcopy(cfg[k]) end
  if S.track then      -- signatures of the referenced parameters + parameter count
    local sg = Sig.capture(Sig.union(cfg.allowed, cfg.locks, cfg.custom), curSig)
    if next(sg) then t.sig = sg end
    t.nparams = curN()
  end
  t.plugin = S.fx_name
  t.ident  = S.fx_ident
  t.model  = CUSTOM_MODEL     -- own RANGE / WIDTH axes independent (migrateCustom)
  return t
end

-- Reads a preset file of the current plugin -> config as written (5 fields
-- only) + the raw file table, or nil.
local function readPresetConfig(name)
  local dir = dirOf(S.profile)
  if not dir or not name then return nil end
  local t = Store.presetLoad(dir, name)
  if not t then return nil end
  local c = configFromTable(t)
  if t.model ~= CUSTOM_MODEL then migrateCustom(c) end   -- file of the 2026-10-13 model
  return c, t
end

-- Config as written in the plugin's Default.lua (or in the preset `name`), nil when
-- there is no such file. Reference for the "modified" check; the first value only.
local function loadRef(name)
  local cfg = readPresetConfig(name or S.DEFAULT_NAME)
  return cfg
end

-- Config of a preset file mapped onto the current plugin's parameters (copy).
-- The file is not touched: the caller keeps the raw config as the preset
-- reference, so a remap shows as "modified" until the next SAVE.
-- Returns config, status text (nil when nothing moved / was lost), is_ok.
local function resolvePresetConfig(cfg, t, label)
  local c = deepcopy(cfg)
  if not t or type(t.sig) ~= "table" or not S.track then return c end
  local out, missing, remapped = Sig.resolve({ a = c.allowed, l = c.locks, c = c.custom, o = c.order },
    t.sig, t.nparams, curN(), curSig)
  c.allowed, c.locks, c.custom, c.order = out.a, out.l, out.c, out.o
  ensureFields(c)     -- order: drop lost entries, ranks 1..n again
  local msg, ok = Sig.message(label, missing, remapped)
  return c, msg, (ok == nil) or ok
end

-- ── Undo mirror ──────────────────────────────────────────────
-- The live config (+ active preset name) is serialized into a P_EXT of the
-- track, written inside Undo_BeginBlock/EndBlock. REAPER restores P_EXT on
-- undo/redo; frame() notices the ext-state differs from what we last wrote
-- and applies it back. Changes are debounced so a slider drag or a
-- multi-chip move produces one undo point.
local _undo_key     = nil   -- "P_EXT:FXR_<fxguid>" for the current FX
local _undo_last    = ""    -- last snapshot written / applied
local _undo_pending = nil   -- description of the queued undo point
local _undo_t       = 0
local _undo_psc     = -1    -- project state change count at the last poll
local _undo_base    = ""    -- snapshot at FX load = state "before the mirror existed"
local _sel_sig      = ""    -- chip selection as last seen by frame() (selection is undoable)

-- Compact, single-line snapshot: index sets become sorted arrays.
local function idxList(set)
  local l = {}
  for k in pairs(set or {}) do l[#l + 1] = k end
  table.sort(l)
  return l
end

-- custom { [idx] = { lo, hi, width } } -> sorted array { { i, lo, hi, w } } (nil when empty)
local function customList(custom)
  local l = {}
  for _, i in ipairs(idxList(custom)) do
    local e = custom[i]
    l[#l + 1] = { i = i, lo = e.lo, hi = e.hi, w = e.width }
  end
  return (#l > 0) and l or nil
end

-- The categories switched off (global setting), as a sorted list of ids (nil when none).
local function rulesOffList()
  local ro = S.global and S.global.rules_off
  if not ro or next(ro) == nil then return nil end
  local l = {}
  for id in pairs(ro) do l[#l + 1] = id end
  table.sort(l)
  return l
end

local function undoSnapshot()
  local p = S.preset
  local force = S.profile and S.profile.force or {}
  local sg = sigTrackOK() and Sig.capture(Sig.union(p.allowed, p.locks, S.sel, p.custom, force), curSig) or {}
  local s = Store.serialize({
    a = idxList(p.allowed), l = idxList(p.locks), strength = p.strength,
    rlo = p.range_lo, rhi = p.range_hi,
    c = customList(p.custom), m = CUSTOM_MODEL,    -- m: independent own axes (migrateCustom)
    o = next(p.order or {}) and allowSeq(p) or nil,   -- custom order of ALLOW (nil = plugin order)
    active_preset = S.preset_name,
    sel = idxList(S.sel),
    -- FORCE of the plugin and the categories switched off (2026-10-27 evening, user: "there is no ctrl z for the
    -- changes to the filtered out parameters"): in the snapshot so that a change of them is an undo point; an undo
    -- applies them only when the step it undoes changed them (applyUndoSnapshot), never at load
    f = next(force) and idxList(force) or nil,
    ro = rulesOffList(),
    -- signatures (FXRSig): deterministic, keys sorted by the serializer
    sg = next(sg) and sg or nil, n = sigTrackOK() and curN() or nil,
  })
  return (s:gsub("\n%s*", ""))
end

local function selSig() return table.concat(idxList(S.sel), ",") end

local function undoTrackOK()
  return S.track ~= nil and _undo_key ~= nil and reaper.ValidatePtr2(0, S.track, "MediaTrack*")
end

local function undoExtGet()
  local _, v = reaper.GetSetMediaTrackInfo_String(S.track, _undo_key, "", false)
  return v or ""
end

local function undoExtSet(v)
  reaper.GetSetMediaTrackInfo_String(S.track, _undo_key, v, true)
end

local function queueUndo(desc)
  if not S.preset then return end
  _undo_pending = _undo_pending or desc
  _undo_t = reaper.time_precise()
end

-- Turns the queued change into a REAPER undo point (no-op if nothing changed).
-- If REAPER undid/redid something meanwhile, the pending change is dropped and
-- pollUndo() applies the restored state instead.
local function flushUndo()
  local desc = _undo_pending
  _undo_pending = nil
  if not desc or not S.preset or not undoTrackOK() then return end
  local cur = undoExtGet()
  if cur == "" then undoExtSet(_undo_last)      -- mirror gone (undo past its creation): re-seed it
  elseif cur ~= _undo_last then return end      -- REAPER undo/redo pending: pollUndo() wins
  local snap = undoSnapshot()
  if snap == _undo_last then return end
  reaper.Undo_BeginBlock()
  undoExtSet(snap)
  reaper.Undo_EndBlock("SLK_Randomizer: " .. desc, 1)   -- UNDO_STATE_TRACKCFG
  _undo_last = snap
end

-- Relabels the queued undo point (nothing queued = nothing to do; the first label queued wins otherwise).
-- The UI uses it when a double-click restores the selection its first click had just narrowed and moves
-- it: the point is the move, not the "select" the first click queued (2026-10-13).
function S.setUndoLabel(desc)
  if _undo_pending then _undo_pending = desc end
end

-- A snapshot string parsed (nil when unreadable).
local function parseSnapshot(str)
  local chunk = load("return " .. (str or ""), "fxr_undo", "t", {})
  local ok, t = pcall(chunk or function() end)
  if ok and type(t) == "table" then return t end
  return nil
end

local function listKey(l) return table.concat(type(l) == "table" and l or {}, ",") end

-- `prev` (an undo / redo, pollUndo): the snapshot being left. FORCE (f) and the categories switched off (ro) are
-- applied only when they differ between the two, i.e. when the step undone or redone changed them: FORCE is the
-- plugin's (every instance) and the categories are global, so an older snapshot of this instance must not bring
-- back what another instance or another plugin set since. At load (no `prev`) they are never applied.
local function applyUndoSnapshot(str, report, prev)
  local t = parseSnapshot(str)
  if not t or not S.profile then return false end
  local pt = prev and parseSnapshot(prev) or nil
  local set_force = pt ~= nil and listKey(t.f) ~= listKey(pt.f)
  local set_rules = pt ~= nil and listKey(t.ro) ~= listKey(pt.ro)
  local allowed, locks = {}, {}
  for _, i in ipairs(t.a or {}) do allowed[i] = true end
  for _, i in ipairs(t.l or {}) do locks[i] = true end
  local sel = {}
  for _, i in ipairs(t.sel or {}) do sel[i] = true end
  local custom = {}
  for _, e in ipairs(type(t.c) == "table" and t.c or {}) do
    if type(e) == "table" and e.i then custom[e.i] = { lo = e.lo, hi = e.hi, width = e.w } end
  end
  local order = {}
  for k, i in ipairs(type(t.o) == "table" and t.o or {}) do order[i] = k end
  local force = {}
  for _, i in ipairs(type(t.f) == "table" and t.f or {}) do force[i] = true end
  -- Map the indices onto the plugin as it is now (snapshots without `sg`: as is).
  -- A snapshot written this session matches in place; only one written before
  -- a plugin update moves things.
  local note, note_ok
  if type(t.sg) == "table" and S.track then
    local out, missing, remapped = Sig.resolve({ a = allowed, l = locks, s = sel, c = custom, o = order, f = force },
      t.sg, t.n, curN(), curSig)
    allowed, locks, sel, custom, order = out.a, out.l, out.s, out.c or custom, out.o or order
    force = out.f or force
    if report then
      note, note_ok = Sig.message(t.active_preset and ("Preset " .. t.active_preset) or "Settings", missing, remapped)
    end
  end
  S.profile.current = {
    allowed = allowed, locks = locks,
    strength = t.strength,                  -- an old `include_discrete` is ignored (toggle removed)
    range_lo = t.rlo, range_hi = t.rhi,     -- nil in snapshots written before RANGE: defaults
    custom = custom,                        -- a chip's own RANGE / WIDTH (none in older snapshots)
    order = order,                          -- custom order of ALLOW (none in older snapshots)
  }
  ensureFields(S.profile.current)
  if t.m ~= CUSTOM_MODEL then migrateCustom(S.profile.current) end   -- snapshot of the 2026-10-13 model
  local name = canonicalName(t.active_preset)
  local ref = name and readPresetConfig(name) or nil
  if not ref then name = nil ; ref = loadRef(nil) end   -- preset file gone: Default (Default.lua when saved)
  _preset_ref = ref
  S.profile.active_preset = name
  S.preset, S.preset_name = S.profile.current, name
  S.sel = sel
  S.undo_seq = S.undo_seq + 1     -- the one place a saved state lands (pollUndo, resetUndoMirror)
  _sel_sig = selSig()
  if set_force then
    S.profile.force = force
    if next(force) then S.profile.force_sig, S.profile.force_nparams = Sig.capture(force, curSig), curN()
    else S.profile.force_sig, S.profile.force_nparams = nil, nil end
  end
  if set_rules then
    local ro = {}
    for _, id in ipairs(type(t.ro) == "table" and t.ro or {}) do if Qualify.RULES[id] then ro[id] = true end end
    S.setGlobalField("rules_off", next(ro) and ro or nil)   -- (S.rebuildParams below drops the rules cache)
  end
  if set_force or set_rules then S.rebuildParams() end    -- re-qualified (resolves too)
  S.resolve() ; S.markDirty()
  if note then _load_notes[#_load_notes + 1] = { text = note, ok = note_ok ~= false } end
  return true
end

-- Detects an undo/redo that changed the mirrored state and applies it.
-- Only re-reads the ext-state when the project state counter moved.
local function pollUndo()
  if _undo_pending or not S.preset or not undoTrackOK() then return false end
  local psc = reaper.GetProjectStateChangeCount(0)
  if psc == _undo_psc then return false end
  _undo_psc = psc
  local v = undoExtGet()
  if v == "" then v = _undo_base end   -- undone past the mirror's creation: back to load state
  if v == "" or v == _undo_last then return false end
  local prev = _undo_last
  _undo_last = v
  if applyUndoSnapshot(v, false, prev) then return true end
  Logger.error("Undo: could not read the restored settings.")
  return false
end

-- ── Undo / redo flash (2026-10-09, asked by the user) ─────────
-- The chips whose value, own RANGE or own WIDTH an undo / redo changed flash
-- white like after a roll (S.last_roll). Values: only for UNDO / REDO done in
-- the tool (a REAPER undo elsewhere cannot be told from automation or a hand
-- move in the plugin). Own RANGE / WIDTH: also for an undo from REAPER, seen by
-- pollUndo in S.frame. The global sliders flash nothing (every chip would).
local VALUE_EPS = 1e-6

local function customSnap()
  local out = {}
  for idx, c in pairs(S.preset and S.preset.custom or {}) do
    out[idx] = tostring(c.lo) .. "|" .. tostring(c.hi) .. "|" .. tostring(c.width)
  end
  return out
end

-- Every qualified parameter, BLOCK included (a chip moved to BLOCK after a roll still
-- gets its value back): one read each, once per undo / redo.
local function valueSnap()
  local out = {}
  if not S.track then return out end
  for _, p in ipairs(S.params) do
    out[p.idx] = reaper.TrackFX_GetParamNormalized(S.track, S.fx_idx, p.idx)
  end
  return out
end

local function flashChanged(vals, cust, ident)
  if ident ~= S.fx_ident or not S.preset then return end   -- the FX changed meanwhile
  local seen, list = {}, {}
  local function add(idx) if not seen[idx] then seen[idx] = true ; list[#list + 1] = idx end end
  if vals then
    local now_v = valueSnap()
    for idx, v in pairs(vals) do
      local n = now_v[idx]
      if n and math.abs(n - v) > VALUE_EPS then add(idx) end
    end
  end
  local now_c = customSnap()
  for idx, c in pairs(cust) do if now_c[idx] ~= c then add(idx) end end
  for idx, c in pairs(now_c) do if cust[idx] ~= c then add(idx) end end
  if #list > 0 then S.last_roll = { idx = list, held = {}, t = reaper.time_precise() } end
end

-- Dev harness only: the undo flash diff on made-up "before" data (no undo is run,
-- only S.last_roll changes). True when exactly the two faked chips flash.
function S._undoFlashTest()
  if not S.preset or #S.params < 2 then return nil, 0 end
  local a, b = S.params[1].idx, S.params[2].idx
  local vals = valueSnap()
  vals[a] = (vals[a] or 0) < 0.5 and 1 or 0     -- as if the undo had moved its value
  local cust = customSnap()
  cust[b] = "fake"                               -- as if its own RANGE / WIDTH had changed
  flashChanged(vals, cust, S.fx_ident)
  local got = {}
  for _, i in ipairs(S.last_roll.idx or {}) do got[i] = true end
  return got[a] == true and got[b] == true and #S.last_roll.idx == 2, #S.last_roll.idx
end

-- Dev harness only.
function S._undoDebug()
  return { key = _undo_key, last = _undo_last, pending = _undo_pending,
           ext = (S.track and _undo_key) and undoExtGet() or nil }
end

-- Called when an FX is (re)loaded. The FX instance's ext-state, when it
-- exists, is the source of truth (state kept per instance, with the project);
-- otherwise the plugin's Default (Default.lua when one was saved, else the
-- factory state) is applied and written as the mirror (silently, no undo point).
local function resetUndoMirror()
  _undo_pending, _undo_psc = nil, -1
  _undo_key, _undo_last, _undo_base = nil, "", ""
  if not S.preset or not S.track then return end
  local guid = (reaper.TrackFX_GetFXGUID(S.track, S.fx_idx) or ""):gsub("[{}%-]", "")
  if guid == "" then return end
  _undo_key = Config.UNDO_EXT_PREFIX .. guid
  local ext = undoExtGet()
  if ext ~= "" and applyUndoSnapshot(ext, true) then
    -- the base (undo past the mirror's creation) is the state as loaded, with the plugin's FORCE and the
    -- categories as they are now, not as this instance last wrote them
    _undo_last, _undo_base = ext, undoSnapshot()
    return
  end
  -- No state for this instance yet: it starts from the plugin's saved Default
  -- (Default.lua), when there is one, else from the factory Default (2026-10-10).
  local cfg, ft = readPresetConfig(S.DEFAULT_NAME)
  if cfg then
    local cur, note, note_ok = resolvePresetConfig(cfg, ft, "Default")
    S.profile.current = cur
    S.preset, _preset_ref = cur, cfg
    S.resolve() ; updateModified()
    if note then _load_notes[#_load_notes + 1] = { text = note, ok = note_ok ~= false } end
  end
  _sel_sig   = selSig()
  _undo_last = undoSnapshot()
  _undo_base = _undo_last
  if ext ~= _undo_last then undoExtSet(_undo_last) end
end

-- ── Global settings ──────────────────────────────────────────
-- Entry of Config.MUTATE_AMOUNTS with this id, nil when unknown.
local function amountById(id)
  for _, e in ipairs(Config.MUTATE_AMOUNTS) do
    if e.id == id then return e end
  end
  return nil
end

function S.init(script_dir)
  Store.init(script_dir)
  local g = Store.loadGlobal() or {}
  -- setting of the micro-probe, gone with the read-only rule (2026-10-16); written away with
  -- the next real change, not marked dirty
  g.probe = nil
  -- a rule switched off that no longer exists (the "readonly" one) would stay forever
  if g.rules_off then
    for id in pairs(g.rules_off) do
      if not Qualify.RULES[id] then g.rules_off[id] = nil end
    end
    if next(g.rules_off) == nil then g.rules_off = nil end
  end
  -- "No sorting" = the user's own order (id "custom") and the default since
  -- 2026-10-09; it was the plugin order before: an old "plugin" moves over once.
  if g.chip_sort == nil or (g.chip_sort == "plugin" and not g.chip_sort_v) then g.chip_sort = "custom" end
  g.chip_sort_v = 2
  -- one Sort for the chips and the table (2026-10-16): the table's own `table_sort` is gone; `view` = "chips" |
  -- "table", what the PARAMETERS section shows (chips by default). Not marked dirty, written with the next real change.
  g.table_sort = nil
  if g.view ~= "chips" and g.view ~= "table" then g.view = "chips" end
  -- MUTATE amount (right-click on the button, 2026-10-10): an unknown or missing id falls
  -- back to the default; not marked dirty, it is written with the next real change.
  if not amountById(g.mutate_amount) then g.mutate_amount = Config.MUTATE_DEFAULT end
  S.global = g
  S.registry = Tagger.buildRegistry()
  Engine.reseed()
  Logger.ok("Open a plugin UI or pick an FX from the list.")
  if Store.recovered then      -- global.lua was damaged: its .bak was read (FXRStore)
    Logger.error("Read from backup (.bak), the file was unreadable: global.lua")
    Store.recovered = nil
  end
end

-- ── Dirty / autosave ─────────────────────────────────────────
function S.markDirty(what)
  if what == "global" then _dirty_global = true
  else _dirty_profile = true ; updateModified() end
  _dirty_t = reaper.time_precise()
end

function S.setGlobalField(key, value)
  if not S.global or S.global[key] == value then return end
  S.global[key] = value
  S.markDirty("global")
end

-- Writes what changed. A write that fails (FXRStore keeps the previous file) is said on the
-- status line (once per distinct error); what failed stays dirty in memory: the autosave tries
-- again after Config.SAVE_RETRY_S, a new change right away (2026-10-13). Returns true when
-- everything is on disk.
local _save_err = nil
function S.saveNow()
  local err
  if _dirty_profile and S.profile and S.fx_ident ~= "" then
    local ok, e = Store.saveProfile(S.fx_ident, S.profile)
    if ok then _dirty_profile = false else err = e end
  else
    _dirty_profile = false
  end
  if _dirty_global and S.global then
    local ok, e = Store.saveGlobal(S.global)
    if ok then _dirty_global = false else err = err or e end
  else
    _dirty_global = false
  end
  if err then
    _dirty_t = reaper.time_precise() + Config.SAVE_RETRY_S
    if tostring(err) ~= _save_err then Logger.error("Cannot save the settings: " .. tostring(err)) end
    _save_err = tostring(err)
  else
    _save_err = nil
  end
  return err == nil
end

-- ── Presets ──────────────────────────────────────────────────
-- Cached list (names relative to the plugin folder, "/" = sub-folder).
-- Call S.refreshPresets() to rescan the disk.
function S.presetNames()
  return _preset_names
end

-- Rescans the plugin's preset folder. If the active preset's file is gone,
-- falls back to Default; otherwise re-reads it as the reference config. With
-- Default active (no named preset) the reference is Default.lua, re-read too.
-- Also notes whether Default.lua exists (S.hasDefaultFile).
function S.refreshPresets()
  local dir = dirOf(S.profile)
  if not dir then
    _preset_names = {}
    _has_default = false
    return _preset_names
  end
  local names = {}
  for _, n in ipairs(Store.presetList(dir)) do
    if not isReservedName(n) then names[#names + 1] = n end
  end
  _preset_names = names
  _has_default = Store.presetExists(dir, S.DEFAULT_NAME)
  if S.preset_name then
    local ref = readPresetConfig(S.preset_name)
    if ref then
      _preset_ref = ref
      updateModified()
    else
      S.preset_name = nil
      _preset_ref = loadRef(nil)      -- back to Default: Default.lua when there is one
      S.profile.active_preset = nil
      S.markDirty()      -- also updates S.modified
    end
  else
    _preset_ref = loadRef(nil)
    updateModified()
  end
  return _preset_names
end

-- Absolute folder of the current plugin's presets ("/" at the end), created
-- if needed. nil when no plugin is loaded.
function S.presetDir()
  local dir = dirOf(S.profile)
  if not dir then return nil end
  if not _dirs_made[dir] then
    reaper.RecursiveCreateDirectory(dir, 0)
    _dirs_made[dir] = true
  end
  return dir
end

-- Opens the plugin's preset folder (created if needed) in the OS file explorer: that
-- is where presets are renamed / deleted by hand, and Default.lua removed to go back
-- to the factory Default (2026-10-10).
function S.openPresetFolder()
  local dir = S.presetDir()
  if not dir then Logger.error("No plugin loaded.") return end
  local os_name = reaper.GetOS() or ""
  local win = os_name:match("^Win") ~= nil
  local path = dir
  if win then
    path = dir:gsub("/", "\\")
    path = path:gsub("\\+$", "")      -- backslashes, no trailing separator
  end
  if reaper.CF_ShellExecute then
    reaper.CF_ShellExecute(path)
  elseif win then
    reaper.ExecProcess('explorer.exe "' .. path .. '"', -1)
  elseif os_name:match("^OSX") or os_name:match("^macOS") then
    reaper.ExecProcess('open "' .. dir .. '"', -1)
  else
    reaper.ExecProcess('xdg-open "' .. dir .. '"', -1)
  end
  Logger.ok("Preset folder: " .. dir)
end

function S.presetExists(name)
  if not S.profile or not name then return false end
  return Store.presetExists(dirOf(S.profile), name)
end

-- True when the plugin has a saved Default (Default.lua in its preset folder).
-- Cached: noted when the plugin loads, on S.refreshPresets() and when it is written.
function S.hasDefaultFile()
  return _has_default == true
end

-- Absolute path from the OS save dialog -> preset name relative to the plugin
-- folder (or the bare file name if it lies elsewhere). nil if empty.
function S.presetNameFromPath(path)
  if type(path) ~= "string" then return nil end
  local p = path:gsub("\\", "/")
  local rel
  local dir = S.presetDir()
  if dir then
    local d = dir:gsub("\\", "/")
    if p:sub(1, #d):lower() == d:lower() then rel = p:sub(#d + 1) end
  end
  rel = rel or p:match("([^/]*)$") or ""
  rel = rel:gsub("%.[Ll][Uu][Aa]$", "")
  rel = rel:gsub("^/+", "")
  if rel == "" then return nil end
  return rel
end

-- Back to the plugin's Default: Default.lua when one was saved (2026-10-10), else the
-- factory state (everything blocked, default settings).
function S.resetToDefault()
  if not S.profile then return end
  local cfg, ft = readPresetConfig(S.DEFAULT_NAME)
  local cur, note, note_ok
  if cfg then cur, note, note_ok = resolvePresetConfig(cfg, ft, "Default")
  else cur = newConfig() end
  S.profile.current = cur
  S.profile.active_preset = nil
  S.preset, S.preset_name, _preset_ref = cur, nil, cfg
  S.sel = {}
  S.resolve() ; S.markDirty() ; queueUndo("preset Default")
  if note then
    if note_ok then Logger.ok(note) else Logger.error(note) end
  elseif cfg then
    Logger.ok("Default: as saved for " .. S.fx_name .. ".")
  else
    Logger.ok("Default: everything blocked.")
  end
end

function S.switchPreset(name)
  if not S.profile then return end
  if not name or isReservedName(name) then S.resetToDefault() return end
  name = canonicalName(name)
  local cfg, ft = readPresetConfig(name)
  if not cfg then
    Logger.error("Could not read preset: " .. tostring(name))
    S.refreshPresets()
    return
  end
  local cur, note, note_ok = resolvePresetConfig(cfg, ft, "Preset " .. name)
  S.profile.current = cur
  S.profile.active_preset = name
  S.preset, S.preset_name, _preset_ref = S.profile.current, name, cfg
  S.sel = {}
  S.resolve() ; S.markDirty() ; queueUndo("preset " .. name)
  if note then
    if note_ok then Logger.ok(note) else Logger.error(note) end
  else
    Logger.ok("Preset: " .. name)
  end
end

-- Overwrites the active named preset with the current config. With no named preset
-- active, writes the plugin's Default (Default.lua, 2026-10-10: new instances start
-- from it); the UI asks for confirmation before calling.
-- Returns true when the file was written.
function S.savePreset()
  if not S.profile then return false end
  local name = S.preset_name or S.DEFAULT_NAME
  local saved, err = Store.presetSave(dirOf(S.profile), name, presetFileTable(S.preset), true)
  if not saved then
    Logger.error((S.preset_name and "Preset" or "Default") .. " not saved: " .. tostring(err))
    return false
  end
  _preset_ref = configFromTable(S.preset)
  if not S.preset_name then _has_default = true end
  S.markDirty()
  if S.saveNow() then      -- a profile that could not be written keeps its red line
    if S.preset_name then
      Logger.ok("Preset saved: " .. S.preset_name)
    else
      Logger.ok(("Default saved for %s: new instances start from it."):format(S.fx_name))
    end
  end
  return true
end

-- Writes the current config as a new preset and makes it the active one.
-- Returns the sanitized name, or nil + error ("exists" if the file exists and
-- `overwrite` is not true).
function S.savePresetAs(name, overwrite)
  if not S.profile then return nil, "No plugin loaded" end
  name = Store.sanitizeName(name)
  if name == "" then return nil, "Empty name" end
  if not name:find("/", 1, true) and isReservedName(name) then return nil, "'Default' is reserved" end
  local saved, err = Store.presetSave(dirOf(S.profile), name, presetFileTable(S.preset), overwrite and true or false)
  if not saved then return nil, err end
  S.profile.active_preset = saved
  S.preset_name = saved
  _preset_ref = configFromTable(S.preset)
  S.refreshPresets()
  -- "foo" overwrote an existing "Foo.lua" on a case-insensitive disk: use the listed spelling
  saved = canonicalName(saved)
  S.profile.active_preset = saved
  S.preset_name = saved
  S.markDirty()
  local written = S.saveNow()
  queueUndo("save preset as " .. saved)
  if written then Logger.ok("Preset saved: " .. saved) end
  return saved
end

-- Makes the active named preset the plugin's Default: its FILE is copied onto
-- Default.lua (signatures included). The live state and the active preset do not
-- change. Returns true, or nil + error text (also on the status line).
function S.setAsDefault()
  if not (S.profile and S.preset_name) then return nil, "No preset selected" end
  local dir = dirOf(S.profile)
  local t = Store.presetLoad(dir, S.preset_name)
  if not t then
    local msg = "Could not read preset: " .. tostring(S.preset_name)
    Logger.error(msg)
    return nil, msg
  end
  local saved, err = Store.presetSave(dir, S.DEFAULT_NAME, t, true)
  if not saved then Logger.error("Default not saved: " .. tostring(err)) return nil, err end
  _has_default = true
  Logger.ok(("'%s' is now the Default for %s."):format(S.preset_name, S.fx_name))
  return true
end

-- Writes the current state as the plugin's Default (Default.lua), whatever preset is active
-- ("Save as Default..." entry of the preset list, 2026-10-13: the user found no way to save the
-- current state as Default from a named preset). On Default itself it is the plain SAVE. With a
-- named preset active, that preset stays selected and its modified flag is left alone: only the
-- plugin's start state changes.
function S.saveCurrentAsDefault()
  if not S.profile then return false end
  if not S.preset_name then return S.savePreset() end
  local saved, err = Store.presetSave(dirOf(S.profile), S.DEFAULT_NAME, presetFileTable(S.preset), true)
  if not saved then
    Logger.error("Default not saved: " .. tostring(err))
    return false
  end
  _has_default = true
  Logger.ok(("Default saved for %s: new instances start from it ('%s' stays selected)."):format(S.fx_name, S.preset_name))
  return true
end

-- Reloads the active preset from its file, dropping the unsaved changes. With no
-- named preset active: Default (Default.lua when saved, else the factory state).
function S.revertPreset()
  if not S.profile then return end
  if S.preset_name then S.switchPreset(S.preset_name) else S.resetToDefault() end
end

function S.deletePreset(name)
  if not S.profile or not name or name == "" then return end
  if not Store.presetDelete(dirOf(S.profile), name) then
    Logger.error("Could not delete preset: " .. name)
    S.refreshPresets()
    return
  end
  if S.preset_name == name then
    S.profile.active_preset = nil
    S.preset_name, _preset_ref = nil, loadRef(nil)
    S.markDirty() ; S.saveNow()
  end
  S.refreshPresets()
  Logger.ok("Preset deleted: " .. name)
end

-- ── FX selection ─────────────────────────────────────────────
local function trackValid(tr)
  return tr ~= nil and reaper.ValidatePtr2(0, tr, "MediaTrack*")
end

-- Live normalized values of the allowed parameters: the ALLOW chips draw a value
-- bar from them (S.values). Only ALLOW is read, so the cost follows what the user
-- allowed, not the size of the plugin.
local function refreshValues()
  if not S.track then return end
  for _, p in ipairs(S.params) do
    if p.allowed then S.values[p.idx] = reaper.TrackFX_GetParamNormalized(S.track, S.fx_idx, p.idx) end
  end
end

function S.refreshFXList(track)
  track = track or S.list_track or reaper.GetSelectedTrack(0, 0)
  if not trackValid(track) then track = nil end
  S.list_track = track
  S.fx_list = Scan.listFX(track)   -- this track only, folder or not (hierarchy removed 2026-10-09)
end

-- ── Filtering rules: shared state ────────────────────────────
local _info_cache = nil  -- S.rules() list (see "Filtering rules" below), rebuilt when S.skipped changes

local function ruleSwitchedOff(id)
  local ro = S.global and S.global.rules_off
  return ro and ro[id] and true or false
end

function S.clearFX()
  flushUndo()
  S.saveNow()   -- the profile goes away below: write its pending changes first
  S.track, S.fx_idx, S.fx_ident, S.fx_name, S.fx_guid = nil, -1, "", "", nil
  -- LEARN without a plugin means nothing: off (2026-10-09, it stayed armed on a blank page)
  if S.learn then S.learn = false ; Learn.arm(false) end
  S.params, _info_cache = {}, nil
  S.profile, S.preset, S.preset_name = nil, nil, nil
  _preset_ref, _preset_names, _has_default = nil, {}, false
  resetSigCache()
  _schema, _schema_n, _edit = nil, 0, nil
  S.sel, S.modified, S.learn_touch = {}, false, {}
  S.last_roll = { idx = {}, t = 0 }
  S.values = {}
  S.counts = { allowed = 0, blocked = 0, locked = 0, active = 0 }
  Learn.sync(nil, nil, nil)
  resetUndoMirror()
end

-- Returns the profile and whether it was changed on load (needs saving).
local function loadProfile(ident, name, track, fx_idx)
  local p = Store.loadProfile(ident)
  local changed = false
  if not p then
    -- plugin file moved (ident holds the full path): same file name + UID elsewhere
    p = Store.findProfileByStable(ident, Sig.stableIdent)
    if p then changed = true end      -- saved under the new ident; the old file stays
    p = p or {}
  end
  p.ident = ident
  p.name = name
  -- Never restored from the profile: the instance's state (track P_EXT)
  -- or Default is applied afterwards by resetUndoMirror.
  p.current = newConfig()
  p.active_preset = nil
  p.force = p.force or {}     -- skipped parameters forced back in, per plugin
  if type(p.force_sig) == "table" and next(p.force) then
    local out, missing, remapped = Sig.resolve({ f = p.force }, p.force_sig, p.force_nparams, curN(), curSig)
    p.force = out.f
    local msg, ok = Sig.message("Forced params", missing, remapped)
    if msg then
      changed = true
      p.force_sig, p.force_nparams = nil, nil      -- re-stamped just below
      _load_notes[#_load_notes + 1] = { text = msg, ok = ok ~= false }
    end
  end
  if next(p.force) and not p.force_sig and S.track then
    p.force_sig, p.force_nparams = Sig.capture(p.force, curSig), curN()
    changed = true
  end
  if not p.preset_folder or p.preset_folder == "" then
    p.preset_folder = computeFolder(track, fx_idx, ident, name)
    changed = true
  end
  -- migrate from the inline `presets` table: one file per preset, never
  -- overwriting an existing file. The table is dropped once all are written.
  if type(p.presets) == "table" then
    local dir, all_ok = dirOf(p), true
    for pname, cfg in pairs(p.presets) do
      if type(cfg) == "table" and not isReservedName(pname) then   -- old fake "Default" preset: dropped
        local saved, err = Store.presetSave(dir, pname, {
          allowed = cfg.allowed or {}, locks = cfg.locks or {},
          strength = cfg.strength,
          plugin = name, ident = ident,
        }, false)
        if not saved and err ~= "exists" then
          all_ok = false
          Logger.error("Preset migration failed for '" .. tostring(pname) .. "': " .. tostring(err))
        end
      end
    end
    if all_ok then
      p.presets = nil
      if p.active_preset then p.active_preset = Store.sanitizeName(p.active_preset) end
      changed = true
    end
  end
  if p.active_preset == "" then p.active_preset = nil end
  return p, changed
end

function S.selectFX(track, fx_idx)
  if not trackValid(track) then S.clearFX() ; return end
  flushUndo()
  S.saveNow()
  local _, raw = reaper.TrackFX_GetFXName(track, fx_idx, "")
  if not raw or raw == "" then S.clearFX() ; return end

  Store.recovered = nil     -- only the files read for this load count (reported below)
  S.track, S.fx_idx = track, fx_idx
  local tguid, fguid = reaper.GetTrackGUID(track), reaper.TrackFX_GetFXGUID(track, fx_idx)
  S.fx_guid = fguid
  _last_fx[tguid] = fguid
  _last_proj[tostring(reaper.EnumProjects(-1))] = { track = tguid, fx = fguid }
  S.fx_ident = Scan.getIdent(track, fx_idx)
  S.fx_name  = Scan.cleanName(raw)
  S.list_track = track
  S.fx_list = Scan.listFX(track)
  S.sel = {}
  S.last_roll = { idx = {}, t = 0 }
  S.values = {}
  resetSigCache()
  _schema, _schema_n, _edit = nil, 0, nil
  _load_notes = {}

  local changed
  S.profile, changed = loadProfile(S.fx_ident, S.fx_name, track, fx_idx)
  S.preset      = S.profile.current
  S.preset_name = S.profile.active_preset
  _preset_ref   = nil
  S.refreshPresets()          -- list + validates active_preset against the disk
  if changed then S.markDirty() end

  S.rebuildParams()
  updateModified()
  resetUndoMirror()
  refreshValues()
  if Store.recovered then      -- a damaged profile / preset file, read from its .bak (FXRStore)
    _load_notes[#_load_notes + 1] = { ok = false,
      text = "Read from backup (.bak), the file was unreadable: " .. (Store.recovered:match("([^/\\]+)$") or Store.recovered) }
    Store.recovered = nil
  end
  Logger.ok(S.fx_name .. " loaded.")   -- no counts: the live ones are in the panel (2026-10-09)
  if #_load_notes > 0 then        -- preset / forced params that did not map cleanly (plugin updated)
    local texts, all_ok = {}, true
    for _, n in ipairs(_load_notes) do texts[#texts + 1] = n.text ; all_ok = all_ok and n.ok end
    local msg = table.concat(texts, ". ")
    if all_ok then Logger.ok(msg) else Logger.error(msg) end
    _load_notes = {}
  end
end

-- Forces a rule-rejected parameter back in (or out). Per plugin, not per preset.
function S.setForce(idx, on)
  S.setForceMany({ idx }, on)
end

function S.setForceMany(list, on)
  if not S.profile or #list == 0 then return end
  for _, idx in ipairs(list) do S.profile.force[idx] = on and true or nil end
  if next(S.profile.force) then      -- signatures follow the forced set (FXRSig)
    S.profile.force_sig, S.profile.force_nparams = Sig.capture(S.profile.force, curSig), curN()
  else
    S.profile.force_sig, S.profile.force_nparams = nil, nil
  end
  S.markDirty()
  S.rebuildParams()
  updateModified()
  queueUndo(on and "force back" or "unforce")
end

-- ── Filtering rules (global switches) ────────────────────────
-- A parameter belongs to one rule only, the first that catches it (Qualify.RULE_ORDER), whether
-- that rule is on or off: the count of a rule does not change when it is switched. Rule on: the
-- parameters it filters out (S.skipped, not forced back). Rule off: the chips it lets through
-- (p.rule_off, not forced back either: a forced one was a chip already). The empty names stay
-- filtered out with their rule (prefix) off, and keep counting for it.
-- The list is cached until S.skipped changes (a re-qualification).
local function ruleList()
  if _info_cache then return _info_cache end
  local count = {}
  if S.track then
    local force = S.profile and S.profile.force or {}
    for _, sk in ipairs(S.skipped) do
      if not sk.forced then count[sk.rule] = (count[sk.rule] or 0) + 1 end
    end
    for _, p in ipairs(S.params) do
      if p.rule_off and not force[p.idx] then count[p.rule_off] = (count[p.rule_off] or 0) + 1 end
    end
  end
  local rules = {}
  for _, id in ipairs(Qualify.RULE_ORDER) do
    rules[#rules + 1] = { id = id, label = Qualify.RULES[id], count = count[id] or 0, on = not ruleSwitchedOff(id) }
  end
  _info_cache = rules
  return rules
end

-- One entry per filtering rule, in the order of Qualify.RULE_ORDER: { id, label, count, on }.
-- count = parameters the rule filters out on this plugin, or lets through when the user
-- switched it off (the same parameters either way, see above); on = false when the user
-- switched the rule off (global setting, kept from one plugin to the next).
function S.rules() return ruleList() end

-- Switches a rule on / off for every plugin; the plugin is re-qualified right away.
function S.setRuleOn(id, on)
  if not S.global or not Qualify.RULES[id] then return end
  local cur = S.global.rules_off or {}
  if (cur[id] and true or false) == (not on) then return end
  local nxt = {}
  for k, v in pairs(cur) do nxt[k] = v end
  nxt[id] = (not on) and true or nil
  if next(nxt) == nil then nxt = nil end
  S.setGlobalField("rules_off", nxt)
  _info_cache = nil
  S.rebuildParams()
  updateModified()
  queueUndo((on and "filter out: " or "let through: ") .. (Qualify.RULES[id] or id))
end

-- The loaded plugin changed its parameters since the last qualification (another Reaktor
-- ensemble, a Kontakt instrument, an update while loaded): every stored index is carried over
-- to the parameter it meant, by signature, in one resolution (FXRSig; IDEAS 13, 2026-10-13):
-- FORCE, ALLOW, freeze, own RANGE / WIDTH, order, selection. _schema holds the signature of
-- every parameter of the plugin as it was, chips or not: an entry that points at a filtered-out
-- parameter is carried too, never guessed from its index. Runs before the qualification, which
-- forces by index. Returns the status text (Sig.message), nil when nothing moved or was lost.
local function rescanRemap()
  local saved, saved_n = _schema, _schema_n
  resetSigCache()                 -- the signatures of the plugin as it is now
  _edit = nil                     -- a VALUE edit in progress could land on another parameter
  S.rescan_seq = S.rescan_seq + 1
  S.last_roll = { idx = {}, t = 0 }
  local p, c = S.profile, S.preset
  if not p or not c then return nil end
  local out, missing, remapped = Sig.resolve(
    { f = p.force, a = c.allowed, l = c.locks, c = c.custom, o = c.order, s = S.sel },
    saved, saved_n, curN(), curSig)
  p.force = out.f
  if next(p.force) then p.force_sig, p.force_nparams = Sig.capture(p.force, curSig), curN()
  else p.force_sig, p.force_nparams = nil, nil end
  c.allowed, c.locks, c.custom, c.order, S.sel = out.a, out.l, out.c, out.o, out.s
  ensureFields(c)                 -- order: lost entries dropped, ranks 1..n again
  _sel_sig = selSig()             -- not a "select" undo point: the selection followed its chips
  return Sig.message(S.fx_name .. " re-scanned", missing, remapped, "parameters changed")
end

function S.rebuildParams()
  if not S.track then return end
  -- parameters changed under the loaded plugin: remap first, whoever asked for the rebuild (the
  -- poll of S.frame, FORCE, a rule switch); then the status line and, when something moved or
  -- was lost, one undo point "rescan" (the mirror gets the new indices and their signatures),
  -- a named preset showing as modified, as after a remap at load
  local changed = _schema ~= nil and paramFingerprint(S.track, S.fx_idx) ~= _fingerprint
  local note, note_ok
  if changed then note, note_ok = rescanRemap() end
  S.learn_touch = {}
  resetSigCache()
  S.params, S.skipped = Qualify.build(S.track, S.fx_idx,
    { force = S.profile and S.profile.force or nil, rules_off = S.global.rules_off })
  S.rejected = 0
  for _, sk in ipairs(S.skipped) do if not sk.forced then S.rejected = S.rejected + 1 end end
  _info_cache = nil
  Tagger.tagParams(S.params, S.registry)
  -- the signature of every parameter, chips or not (FXRSig): rescanRemap maps the stored
  -- indices from this; the cache of curSig is filled on the way
  _schema, _schema_n = {}, curN()
  for i = 0, _schema_n - 1 do
    local s = Scan.paramSig(S.track, S.fx_idx, i)
    _sigs[i], _schema[i] = s, s
  end
  S.resolve()
  Learn.sync(S.track, S.fx_idx, S.params)
  _fingerprint, _rescan_t = paramFingerprint(S.track, S.fx_idx), reaper.time_precise()
  if changed then
    updateModified()
    if note then
      S.markDirty() ; queueUndo("rescan")
      if note_ok == false then Logger.error(note) else Logger.ok(note) end
    else
      Logger.ok(("%s: parameters changed, re-scanned."):format(S.fx_name))
    end
  end
end

function S.resolve()
  if not S.preset then return end
  S.counts = Rules.resolve(S.params, S.preset, S.LOCK_ANYWHERE)
end

local function trackByGUID(guid)
  if not guid then return nil end
  local m = reaper.GetMasterTrack(0)
  if reaper.GetTrackGUID(m) == guid then return m end
  for i = 0, reaper.CountTracks(0) - 1 do
    local tr = reaper.GetTrack(0, i)
    if reaper.GetTrackGUID(tr) == guid then return tr end
  end
  return nil
end

local function fxByGUID(track, guid)
  if not track or not guid then return nil end
  for _, fx in ipairs(Scan.listFX(track)) do
    if reaper.TrackFX_GetFXGUID(track, fx.idx) == guid then return fx.idx end
  end
  return nil
end

-- A track was picked in REAPER: list its FX and load the one last picked on it,
-- as it was left (resetUndoMirror re-applies its P_EXT snapshot); otherwise a
-- blank page (asked 2026-10-08). The loaded FX stays when it sits on that track.
-- A folder track is a track like any other: its own FX only (the folder's whole
-- hierarchy was listed for a day, removed 2026-10-09: click the right track).
local function trackPicked(sel)
  S.refreshFXList(sel)
  if S.track == sel then return end
  local fx = fxByGUID(sel, _last_fx[reaper.GetTrackGUID(sel)])
  if fx then S.selectFX(sel, fx) return end
  if S.track then S.clearFX() end
  Logger.ok(("%s: %s"):format(Scan.trackName(sel),
    #S.fx_list > 0 and "pick an FX in the list, or open a plugin window." or "no FX on this track."))
end

-- Dev harness only: run the track-pick rule on `tr` without touching REAPER's selection.
function S._trackPicked(tr) trackPicked(tr) end

-- The loaded FX (or its track) is gone: blank page and a word on the status line.
local function fxLost(why)
  local name = S.fx_name
  S.clearFX()
  S.lost_t = reaper.time_precise()
  Logger.ok(("%s %s: back to a blank page."):format(name ~= "" and name or "FX", why))
end

-- ── Per-frame work ───────────────────────────────────────────
function S.frame()
  local now = reaper.time_precise()

  -- Project tab switch: the loaded FX belongs to another project (its track
  -- pointer is invalid here, cleared just below); reload what was last used
  -- in this tab, if anything.
  local proj = reaper.EnumProjects(-1)
  local proj_changed = proj ~= _proj and _proj ~= nil
  _proj = proj
  -- (trackValid first, 2026-10-27: closing the project without saving switched to a new project with
  -- S.track pointing at a track that no longer exists; GetTrackGUID on it raised "MediaTrack expected")
  if proj_changed and S.track and not (trackValid(S.track) and trackByGUID(reaper.GetTrackGUID(S.track))) then
    S.clearFX()   -- loaded FX lives in another tab
  end

  -- The loaded FX is followed by its GUID (2026-10-09): moved in the chain = the page
  -- follows it; deleted (or its track) = back to a blank page, LEARN off, and the UI
  -- closes its windows and menus (S.lost_t). An index / ident check alone missed a
  -- deleted FX replaced at its index by another instance of the same plugin.
  if S.track and not trackValid(S.track) then
    fxLost("track deleted")
  elseif S.track then
    if reaper.TrackFX_GetFXGUID(S.track, S.fx_idx) ~= S.fx_guid then
      local moved = fxByGUID(S.track, S.fx_guid)
      if moved then
        S.fx_idx = moved
        S.refreshFXList(S.track)
        Learn.sync(S.track, S.fx_idx, S.params)
        _fingerprint = paramFingerprint(S.track, S.fx_idx)
      else
        fxLost("removed")
      end
    end
  end

  -- Follow the focused FX. Only a *change* of focus loads a plugin, so a
  -- manual pick from the combo stays until another plugin window is focused.
  if now - _focus_t > Config.FOCUS_POLL_S then
    _focus_t = now
    local tr, fx = Scan.getFocusedFX()
    local key = tr and (tostring(tr) .. ":" .. tostring(fx)) or ""
    if key ~= _focus_key then
      _focus_key = key
      if tr and fx and (tr ~= S.track or fx ~= S.fx_idx) then
        S.selectFX(tr, fx)
      end
    end
  end

  if proj_changed then
    local last = _last_proj[tostring(proj)]
    local tr = last and trackByGUID(last.track)
    local fx = tr and fxByGUID(tr, last.fx)
    if fx then
      S.selectFX(tr, fx)
      -- sticky like a combo pick: the tab's currently focused FX does not
      -- override it, only a later change of focus does
      local ftr, ffx = Scan.getFocusedFX()
      _focus_key = ftr and (tostring(ftr) .. ":" .. tostring(ffx)) or ""
    end
  end

  -- The page follows the track picked in REAPER (asked 2026-10-08): the FX last
  -- loaded on that track comes back as it was left; a track with no FX, or whose
  -- FX was never picked this session, gives a blank page instead of keeping the
  -- previous plugin behind "Select an FX…". Only a change of selection counts:
  -- focusing a plugin window of another track still loads it, and the first
  -- frame / a project tab switch keep what was loaded. No selected track keeps
  -- the page as it is.
  local sel = reaper.GetSelectedTrack(0, 0)
  if _sel_track == false or proj_changed then
    _sel_track = sel
    if not S.track and sel then S.refreshFXList(sel) end
  elseif sel ~= _sel_track then
    _sel_track = sel
    if sel then trackPicked(sel) end
  end
  if S.list_track and not trackValid(S.list_track) then S.refreshFXList(nil) end   -- track deleted

  -- Auto re-qualify when the plugin renamed / renumbered its parameters.
  if S.track and now - _rescan_t > Config.RESCAN_POLL_S then
    _rescan_t = now
    if paramFingerprint(S.track, S.fx_idx) ~= _fingerprint then S.rebuildParams() end   -- remaps first
  end

  if S.learn and S.track then
    Learn.poll(S.track, S.fx_idx, S.params, function(p)
      S.learn_touch[p.idx] = now     -- the chip blinks, also when it is already in ALLOW
      if not p.allowed then
        S.setAllowed(p.idx, true)
        Logger.ok("Learned: " .. p.name .. " → ALLOW")
      end
    end)
  end

  -- Chip selection is part of the undo state; the UI edits S.sel directly,
  -- so changes are detected here (a drag-select settles into one point).
  if S.preset then
    local sig = selSig()
    if sig ~= _sel_sig then _sel_sig = sig ; queueUndo("select") end
  end

  -- Undo: commit queued changes, then watch for REAPER undo/redo.
  if _undo_pending and now - _undo_t > Config.UNDO_COMMIT_S then flushUndo() end
  do   -- undo / redo from REAPER: flash the chips whose own RANGE / WIDTH came back
    local cust, ident = customSnap(), S.fx_ident
    if pollUndo() then
      Logger.ok("Undo/redo: settings restored.")
      flashChanged(nil, cust, ident)
    end
  end

  if (_dirty_profile or _dirty_global) and now - _dirty_t > Config.AUTOSAVE_S then
    S.saveNow()
  end

  -- S.values for the value bars of the ALLOW chips: last, so chips that LEARN or an
  -- undo / redo just moved to ALLOW get their value in the same frame.
  refreshValues()
end

function S.setLearn(on)
  S.learn = on and true or false
  S.learn_touch = {}
  Learn.arm(S.learn)
  if S.learn then
    Learn.sync(S.track, S.fx_idx, S.params)
    Logger.ok("LEARN: move controls in the plugin UI to allow them.")
  else
    Logger.ok("Learn off.")
  end
end

-- ── Parameter operations ─────────────────────────────────────
-- Moving a parameter to BLOCK keeps its lock (S.LOCK_ANYWHERE), drops it otherwise.
-- Custom order: chips coming into ALLOW go after the ones already there, in
-- the order of `list`; chips leaving it leave the order.
local function setAllowedList(list, on)
  local cfg = S.preset
  local seq, inseq = allowSeq(cfg), {}
  for _, idx in ipairs(seq) do inseq[idx] = true end
  for _, idx in ipairs(list) do
    if on and not inseq[idx] then seq[#seq + 1] = idx ; inseq[idx] = true end
    cfg.allowed[idx] = on and true or nil
    if not on and not S.LOCK_ANYWHERE then cfg.locks[idx] = nil end
  end
  local kept = {}
  for _, idx in ipairs(seq) do if cfg.allowed[idx] then kept[#kept + 1] = idx end end
  cfg.order = orderFromSeq(kept)
end

function S.setAllowed(idx, on)
  if not S.preset then return end
  setAllowedList({ idx }, on)
  S.resolve() ; S.markDirty() ; queueUndo(on and "allow" or "block")
end

function S.setAllowedMany(list, on)
  if not S.preset then return end
  setAllowedList(list, on)
  S.resolve() ; S.markDirty() ; queueUndo(on and "allow" or "block")
end

-- Custom order: puts `list` (from ALLOW or BLOCK) in ALLOW, just before or
-- just after the chip `anchor` (nil = at the end). The moved chips keep their
-- relative order (ALLOW ones first, as they were; then BLOCK ones, as given).
-- Dropping a chip on itself changes nothing.
function S.placeAllowed(list, anchor, after)
  if not S.preset then return end
  local cfg = S.preset
  local moving, was_allowed = {}, true
  for _, idx in ipairs(list) do
    moving[idx] = true
    if not cfg.allowed[idx] then was_allowed = false end
  end
  if anchor and moving[anchor] then return end
  local seq = allowSeq(cfg)
  local rest, group = {}, {}
  for _, idx in ipairs(seq) do
    if moving[idx] then group[#group + 1] = idx else rest[#rest + 1] = idx end
  end
  for _, idx in ipairs(list) do
    if not cfg.allowed[idx] then group[#group + 1] = idx ; cfg.allowed[idx] = true end
  end
  local at = #rest + 1
  if anchor then
    for k, idx in ipairs(rest) do
      if idx == anchor then at = after and k + 1 or k ; break end
    end
  end
  local new = {}
  for k = 1, at - 1 do new[#new + 1] = rest[k] end
  for _, idx in ipairs(group) do new[#new + 1] = idx end
  for k = at, #rest do new[#new + 1] = rest[k] end
  local before = Store.serialize(cfg.order)
  cfg.order = orderFromSeq(new)
  if was_allowed and Store.serialize(cfg.order) == before then return end   -- same place
  S.resolve() ; S.markDirty() ; queueUndo(was_allowed and "reorder" or "allow")
end

-- { [idx] = position } of the ALLOW chips in the custom order (UI sort).
function S.allowPositions()
  local pos = {}
  if not S.preset then return pos end
  for k, idx in ipairs(allowSeq(S.preset)) do pos[idx] = k end
  return pos
end

function S.setLock(idx, on)
  if not S.preset then return end
  if on and not S.preset.allowed[idx] and not S.LOCK_ANYWHERE then return end   -- ALLOW only unless LOCK_ANYWHERE
  S.preset.locks[idx] = on and true or nil
  S.resolve() ; S.markDirty() ; queueUndo(on and "lock" or "unlock")
end

function S.toggleLock(idx)
  if not S.preset then return end
  S.setLock(idx, not S.preset.locks[idx])
end

-- Lock / unlock several parameters in one undo point (BLOCK ones skipped unless LOCK_ANYWHERE).
function S.setLockMany(list, on)
  if not S.preset then return end
  for _, idx in ipairs(list) do
    if S.preset.allowed[idx] or S.LOCK_ANYWHERE then S.preset.locks[idx] = on and true or nil end
  end
  S.resolve() ; S.markDirty() ; queueUndo(on and "lock" or "unlock")
end

-- Undo point label per field, as the UI names it ("SLK_Randomizer: width" in
-- REAPER's undo history). Field names themselves are unchanged (presets, mirror).
local FIELD_LABEL = { strength = "width", range_lo = "range", range_hi = "range" }

function S.setPresetField(key, value)
  if not S.preset then return end
  if S.preset[key] ~= value then
    S.preset[key] = value
    S.markDirty() ; queueUndo(FIELD_LABEL[key] or key)
  end
end

-- RANGE: both bounds at once (one undo point "range"); lo <= hi, within 0..1.
function S.setRange(lo, hi)
  if not S.preset then return end
  lo = math.max(0, math.min(1, lo or 0))
  hi = math.max(0, math.min(1, hi or 1))
  if lo > hi then lo, hi = hi, lo end
  if S.preset.range_lo == lo and S.preset.range_hi == hi then return end
  S.preset.range_lo, S.preset.range_hi = lo, hi
  S.markDirty() ; queueUndo("range")
end

-- ── Per-parameter RANGE / WIDTH (chip right-click menu, 2026-10-09) ──
-- preset.custom[idx] = { lo, hi } | { width } | { lo, hi, width }: the two axes are independent
-- (2026-10-16). A field present = that axis is the chip's own in every roll (FXREngine.reach), a
-- field missing = that axis follows the global slider, also when the slider moves later. While a
-- slider is held, an axis stays its own even at the global value; on release (S.settleCustom,
-- 2026-11-08) an axis the user just set that shows the global value (same whole percent as the
-- sliders' readouts) follows the global slider again (user: "I land on the same setting as the
-- global range / width, yet it stays orange"). Back to the global slider otherwise: double-click,
-- S.clearParamRange / S.clearParamWidth, both at once: S.clearParamCustom.
local _custom_touched = nil   -- { [idx] = true }: set by S.setParamRange / S.setParamWidth since the last release

-- Width, lo, hi that apply to parameter p (its own, else the global ones).
function S.reach(p)
  if not S.preset then return Config.PRESET_DEFAULTS.strength, 0, 1 end
  return Engine.reach(p, S.preset)
end

-- The parameter's own settings { lo, hi, width } (fields may be nil), or nil. A field is there =
-- that axis is the chip's own. A chip with an entry carries the orange corner and bar.
function S.customOf(idx)
  local c = S.preset and S.preset.custom
  return c and c[idx] or nil
end

-- Which axes of the parameter are its own now: own_range, own_width (both false when it follows the
-- global sliders on both). The menu and the table paint that slider orange, and only that one
-- (2026-10-16, user: with both sliders orange as soon as one was set, nothing said which one he had
-- set). Since the same day an axis is its own when its field is there, whatever its value
-- (before: only when it differed from the global one by more than 1e-9). The orange corner and bar
-- of the chip keep saying "at least one own axis" (S.customOf).
function S.customDiff(idx)
  local c = S.customOf(idx)
  if not c then return false, false end
  return c.lo ~= nil, c.width ~= nil
end

local function setCustom(list, apply, desc)
  if not S.preset then return end
  local custom = S.preset.custom
  local before = Store.serialize(custom)
  for _, idx in ipairs(list) do
    local e = custom[idx] or {}
    apply(e)
    custom[idx] = next(e) and e or nil
  end
  if Store.serialize(custom) == before then return end
  S.markDirty() ; queueUndo(desc)
end

-- Own RANGE of the listed parameters (both bounds). Their WIDTH is not touched.
function S.setParamRange(list, lo, hi)
  if not S.preset then return end
  lo = math.max(0, math.min(1, lo or 0))
  hi = math.max(0, math.min(1, hi or 1))
  if lo > hi then lo, hi = hi, lo end
  setCustom(list, function(e) e.lo, e.hi = lo, hi end, "parameter range")
  _custom_touched = _custom_touched or {}
  for _, idx in ipairs(list) do _custom_touched[idx] = true end
end

-- Own WIDTH of the listed parameters. Their RANGE is not touched.
function S.setParamWidth(list, w)
  if not S.preset then return end
  w = math.max(0, math.min(1, w or 0))
  setCustom(list, function(e) e.width = w end, "parameter width")
  _custom_touched = _custom_touched or {}
  for _, idx in ipairs(list) do _custom_touched[idx] = true end
end

-- Mouse released (the UI calls it every frame the left button is up): the axes set since the last
-- release that show the global value follow the global slider again. Part of the same undo point
-- when that one is still pending (queueUndo keeps the first description).
function S.settleCustom()
  if not _custom_touched then return end
  local touched = _custom_touched
  _custom_touched = nil
  local p = S.preset
  if not p then return end
  local function pc(v) return math.floor((v or 0) * 100 + 0.5) end
  local glo, ghi = pc(p.range_lo or 0), pc(p.range_hi or 1)
  local gw = pc(p.strength or Config.PRESET_DEFAULTS.strength)
  local list = {}
  for idx in pairs(touched) do list[#list + 1] = idx end
  table.sort(list)
  setCustom(list, function(e)
    if e.lo and pc(e.lo) == glo and pc(e.hi) == ghi then e.lo, e.hi = nil, nil end
    if e.width and pc(e.width) == gw then e.width = nil end
  end, "use global range / width")
end

-- Back to the global RANGE (their own WIDTH stays).
function S.clearParamRange(list)
  setCustom(list, function(e) e.lo, e.hi = nil, nil end, "use global range")
end

-- Back to the global WIDTH (their own RANGE stays).
function S.clearParamWidth(list)
  setCustom(list, function(e) e.width = nil end, "use global width")
end

-- Back to the global RANGE and WIDTH.
function S.clearParamCustom(list)
  setCustom(list, function(e) e.lo, e.hi, e.width = nil, nil, nil end, "use global range / width")
end

-- ── Direct value edit (VALUE slider of the chip menu) ────────
-- _edit (declared with the signature state above): { idx, v0 } parameter being edited and its
-- value before the edit; dropped when the FX changes or is re-scanned.

-- Normalized value now (any parameter, ALLOW or BLOCK).
function S.paramValue(idx)
  if not S.track or S.fx_idx < 0 then return nil end
  return reaper.TrackFX_GetParamNormalized(S.track, S.fx_idx, idx)
end

-- The plugin's text for value v (normalized; nil = the value now), or nil.
function S.formatValue(idx, v)
  if not S.track or S.fx_idx < 0 then return nil end
  local cur = reaper.TrackFX_GetParamNormalized(S.track, S.fx_idx, idx)
  if v ~= nil and math.abs(v - cur) > 1e-9 then
    local ok, s = reaper.TrackFX_FormatParamValueNormalized(S.track, S.fx_idx, idx, v, "")
    if ok and s and s ~= "" then return s end
    return nil
  end
  local _, s = reaper.TrackFX_GetFormattedParamValue(S.track, S.fx_idx, idx, "")
  return s
end

-- Writes v to parameter idx. While the slider is held (commit nil) the value is
-- written live, without an undo point; commit = true (release, or an on/off
-- click) writes it inside one undo point "set <name>", only when it differs
-- from the value before the edit. LEARN does not take it as a touch.
function S.setParamValue(idx, v, commit)
  if not S.track or S.fx_idx < 0 then return end
  v = math.max(0, math.min(1, v or 0))
  if not _edit or _edit.idx ~= idx then
    flushUndo()   -- pending chip/setting changes become their own undo point, before the value moves
    _edit = { idx = idx, v0 = reaper.TrackFX_GetParamNormalized(S.track, S.fx_idx, idx) }
  end
  if commit then
    local v0 = _edit.v0
    _edit = nil
    if math.abs(v - v0) > 1e-9 then
      flushUndo()   -- a change queued during the drag (none expected) goes first
      local name = "#" .. idx
      for _, p in ipairs(S.params) do if p.idx == idx then name = p.name break end end
      -- back to the value before the edit, then the change happens inside the block (as a roll)
      reaper.TrackFX_SetParamNormalized(S.track, S.fx_idx, idx, v0)
      reaper.Undo_BeginBlock()
      reaper.TrackFX_SetParamNormalized(S.track, S.fx_idx, idx, v)
      reaper.Undo_EndBlock("SLK_Randomizer: set " .. name, -1)
    end
  else
    reaper.TrackFX_SetParamNormalized(S.track, S.fx_idx, idx, v)
  end
  local now = reaper.TrackFX_GetParamNormalized(S.track, S.fx_idx, idx)
  Learn.note(idx, now)
  if S.values[idx] ~= nil then S.values[idx] = now end
end

-- ── Selection (UI helper, not persisted) ─────────────────────
function S.clearSel() S.sel = {} end

function S.selectedList()
  local l = {}
  for idx in pairs(S.sel) do l[#l + 1] = idx end
  table.sort(l)
  return l
end

-- ── Actions ──────────────────────────────────────────────────
local function ready()
  if not S.track or S.fx_idx < 0 then
    Logger.error("No plugin loaded.")
    return false
  end
  return true
end

-- Status line after a roll. MUTATE and the dice (opts.report_held) name the picked
-- parameters that could not move at all, grouped by reason, and flag them for the
-- amber chip flash: "MUTATE: 1 moved. Stuck: Cutoff, Drive (WIDTH at 0), Mode (pinned by RANGE)".
-- A parameter that only stayed by chance (plain draw) is not "stuck".
-- RANDOMIZE does not report: an on/off that stays is normal there.
local HELD_WHY = { width = "WIDTH at 0", wsteps = "WIDTH under one position", range = "pinned by RANGE",
                   rejected = "refused by the plugin" }
local HELD_MAX = 3      -- names shown, the others are counted ("+2 more")

local function heldText(held)
  local name = {}
  for _, p in ipairs(S.params) do name[p.idx] = p.name end
  local order, groups, shown = {}, {}, 0
  for _, h in ipairs(held) do
    if not groups[h.why] then groups[h.why] = {} ; order[#order + 1] = h.why end
    if shown < HELD_MAX then
      local g = groups[h.why]
      g[#g + 1] = name[h.idx] or ("#" .. h.idx)
      shown = shown + 1
    end
  end
  local parts = {}
  for _, why in ipairs(order) do
    local g = groups[why]
    if #g > 0 then parts[#parts + 1] = table.concat(g, ", ") .. " (" .. (HELD_WHY[why] or why) .. ")" end
  end
  local s = table.concat(parts, ", ")
  if #held > shown then s = s .. (", +%d more"):format(#held - shown) end
  return s
end

local function rollMessage(what, touched, held)
  if #held > 0 then
    if #touched == 0 then Logger.ok(("%s: nothing moved. Stuck: %s"):format(what, heldText(held)))
    else Logger.ok(("%s: %d moved. Stuck: %s"):format(what, #touched, heldText(held))) end
  elseif #touched == 0 then
    Logger.ok(("%s: no value changed this time (WIDTH at 0, or RANGE pins the values)."):format(what))
  else
    Logger.ok(("%s: %d parameter(s) moved."):format(what, #touched))
  end
end

local function doRoll(opts, what)
  if not ready() then return end
  if S.counts.active == 0 then Logger.error("Nothing to randomize: move some parameters to ALLOW first.") return end
  flushUndo()   -- pending chip/setting changes become their own undo point first
  Engine.reseed()
  local touched, held, err = Engine.roll(S.track, S.fx_idx, S.params, S.preset, opts)
  Learn.sync(S.track, S.fx_idx, S.params)
  held = held or {}
  if not (opts and opts.report_held) then      -- RANDOMIZE names only what the host refused
    local kept = {}
    for _, h in ipairs(held) do if h.why == "rejected" then kept[#kept + 1] = h end end
    held = kept
  end
  local held_idx = {}
  for i, h in ipairs(held) do held_idx[i] = h.idx end
  S.last_roll = { idx = touched, held = held_idx, t = reaper.time_precise(), roll = true }
  if err then     -- the host raised during the writes: Engine put the values back (2026-10-13)
    Logger.error(("%s: the plugin raised an error, values put back. %s"):format(what, tostring(err):match("^[^\n]*")))
  else
    rollMessage(what, touched, held)
  end
end

function S.randomize() doRoll(nil, "RANDOMIZE") end

-- MUTATE amount (right-click on the button, global setting `mutate_amount`,
-- 2026-10-10): the entry { id, label, count | share } of Config.MUTATE_AMOUNTS in use.
function S.mutateAmount()
  return amountById(S.global and S.global.mutate_amount)
      or amountById(Config.MUTATE_DEFAULT) or Config.MUTATE_AMOUNTS[1]
end

-- Picks the amount by id; an unknown id changes nothing.
function S.setMutateAmount(id)
  if amountById(id) then S.setGlobalField("mutate_amount", id) end
end

-- How many parameters the next MUTATE would move (0 when nothing can move), with
-- the amount in use, or with the Config.MUTATE_AMOUNTS entry `e` (the menu lists
-- what each entry means now); `n` = among this many (default: every active parameter).
function S.mutateCount(e, n)
  n = n or S.counts.active
  if n == 0 then return 0 end
  e = e or S.mutateAmount()
  if e.count then return math.min(n, e.count) end
  return math.min(n, math.max(1, math.floor(n * (e.share or 1) + 0.5)))
end

-- Same algorithm on a random part of the allowed parameters: the amount set by the
-- user (S.mutateAmount), a third by default; the on/off and stepped ones it picks
-- always change (asked 2026-10-08). Engine.roll takes `count` before `share`.
function S.mutate()
  local e = S.mutateAmount()
  doRoll({ share = e.share, count = e.count, label = "mutate", must_change = true, report_held = true }, "MUTATE")
end

-- Same draw on the selected ALLOW parameters only (dice button of the ALLOW header).
-- Same plain draw as RANDOMIZE, a real random: an on/off flips with probability
-- WIDTH / 2 (forcing a change here was tried and rejected on 2026-10-08: "not a
-- real random"). Frozen ones stay put. The ones that cannot move at all (WIDTH 0,
-- pinned by RANGE) are named in the status line and flash amber.
function S.randomizeSelected()
  if not ready() then return end
  local only, n = {}, 0
  for _, p in ipairs(S.params) do
    if p.included and S.sel[p.idx] then only[p.idx] = true ; n = n + 1 end
  end
  if n == 0 then Logger.error("Nothing to randomize: select ALLOW parameters that can move first.") return end
  doRoll({ only = only, label = "roll selection", report_held = true }, "RANDOMIZE SELECTION")
end

-- "Randomize" of a chip's right-click menu: the listed parameters (the chip, or
-- the selection it belongs to) that are in ALLOW and not frozen (BLOCK ones were
-- rolled too at first, removed the same day: asked 2026-10-09). Same plain draw
-- with each one's RANGE / WIDTH.
function S.randomizeParams(list)
  if not ready() then return end
  local want = {}
  for _, idx in ipairs(list or {}) do want[idx] = true end
  local only, n, name = {}, 0, nil
  for _, p in ipairs(S.params) do
    if want[p.idx] and p.included then only[p.idx] = true ; n = n + 1 ; name = p.name end
  end
  if n == 0 then Logger.error("Nothing to randomize: only ALLOW parameters that are not frozen can move.") return end
  local label = (n == 1) and ("roll " .. name) or ("roll %d parameters"):format(n)
  doRoll({ only = only, label = label, report_held = true },
    (n == 1) and ("RANDOMIZE " .. name) or "RANDOMIZE")
end

-- MUTATE on the listed parameters only (the table's Mutate on a selection, 2026-10-13): the amount in
-- use picked among the listed ALLOW parameters that are not frozen, forced change as MUTATE.
function S.mutateParams(list)
  if not ready() then return end
  local want = {}
  for _, idx in ipairs(list or {}) do want[idx] = true end
  local only, n = {}, 0
  for _, p in ipairs(S.params) do
    if want[p.idx] and p.included then only[p.idx] = true ; n = n + 1 end
  end
  if n == 0 then Logger.error("Nothing to mutate: only ALLOW parameters that are not frozen can move.") return end
  local e = S.mutateAmount()
  doRoll({ only = only, share = e.share, count = e.count, label = "mutate selection", must_change = true,
    report_held = true }, "MUTATE")
end

-- REAPER undo / redo. Rolls and mirrored settings share the same history,
-- so this reverts whichever came last.
local function afterUndoRedo(what, label)
  if S.track then Learn.sync(S.track, S.fx_idx, S.params) end
  pollUndo()
  if label and label ~= "" then Logger.ok(what .. ": " .. label)
  else Logger.ok("Nothing to " .. what:lower() .. ".") end
end

function S.undo()
  flushUndo()
  local vals, cust, ident = valueSnap(), customSnap(), S.fx_ident
  local label = reaper.Undo_CanUndo2(0)
  if label then reaper.Undo_DoUndo2(0) end
  afterUndoRedo("Undo", label)
  if label then flashChanged(vals, cust, ident) end
end

function S.redo()
  flushUndo()
  local vals, cust, ident = valueSnap(), customSnap(), S.fx_ident
  local label = reaper.Undo_CanRedo2(0)
  if label then reaper.Undo_DoRedo2(0) end
  afterUndoRedo("Redo", label)
  if label then flashChanged(vals, cust, ident) end
end

-- Label of the next undo / redo point in REAPER's history, nil when there is
-- none (the UI greys its buttons). A queued change not yet committed counts
-- as undoable: UNDO commits it first.
function S.canUndo()
  if _undo_pending and S.preset then return "SLK_Randomizer: " .. _undo_pending end
  local label = reaper.Undo_CanUndo2(0)
  if label == "" then return nil end
  return label
end

function S.canRedo()
  local label = reaper.Undo_CanRedo2(0)
  if label == "" then return nil end
  return label
end

function S.isFXUIOpen()
  if not S.track or S.fx_idx < 0 then return false end
  return reaper.TrackFX_GetOpen(S.track, S.fx_idx) == true
end

-- Centers a window on the monitor showing REAPER's main window
-- (js_ReaScriptAPI only; without it REAPER keeps its own placement).
local function centerWindow(hwnd)
  if not (hwnd and reaper.JS_Window_GetRect and reaper.JS_Window_Move
          and reaper.JS_Window_GetViewportFromRect) then return end
  local ok, l, t, r, b = reaper.JS_Window_GetRect(hwnd)
  if not ok then return end
  local mok, ml, mt, mr, mb = reaper.JS_Window_GetRect(reaper.GetMainHwnd())
  if not mok then ml, mt, mr, mb = l, t, r, b end
  local vl, vt, vr, vb = reaper.JS_Window_GetViewportFromRect(ml, mt, mr, mb, true)
  local w, h = r - l, b - t
  reaper.JS_Window_Move(hwnd, vl + ((vr - vl) - w) // 2, vt + ((vb - vt) - h) // 2)
end

-- Toggle the plugin window: floating and centered on screen when opening;
-- closes the floating window, or hides the chain when the FX is shown there.
function S.toggleFXUI()
  if not ready() then return end
  if S.isFXUIOpen() then
    local floating = reaper.TrackFX_GetFloatingWindow(S.track, S.fx_idx)
    reaper.TrackFX_Show(S.track, S.fx_idx, floating and 2 or 0)
  else
    reaper.TrackFX_Show(S.track, S.fx_idx, 3)
    centerWindow(reaper.TrackFX_GetFloatingWindow(S.track, S.fx_idx))
  end
end

function S.shutdown()
  flushUndo()
  if not S.saveNow() and reaper.MB then     -- the status line goes with the window: say it once
    reaper.MB("Some SLK_Randomizer settings could not be saved (the previous files were kept):\n"
      .. tostring(_save_err), "SLK_Randomizer", 0)
  end
end

return S
