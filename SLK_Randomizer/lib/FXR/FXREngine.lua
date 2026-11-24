-- ============================================================
--   FXREngine.lua
--   Randomization engine. Works on normalized values [0,1].
--
--   One algorithm, driven by RANGE and WIDTH (no mode choice). MUTATE = same
--   algorithm on a share (opts.share) or a fixed number (opts.count) of the
--   allowed parameters; it forces a change on the on/off and stepped
--   parameters it picks (opts.must_change).
--   The selection dice (opts.only) keeps the plain draw.
--   Strength: amplitude of the move (0..1), shown as WIDTH in the UI: a share
--             of RANGE (2026-10-10), 100 % = anywhere in RANGE, 0 = no move
--   Range   : [lo, hi], share of each parameter's travel (preset.range_lo /
--             range_hi, shown as RANGE). A new value is clamped into it, then
--             snapped back to the parameter's kind: stepped → nearest position,
--             on/off → on above 50 %.
--   Per parameter (preset.custom[idx] = { lo, hi } | { width } | { lo, hi, width },
--   right-click menu of a chip): its own RANGE and / or WIDTH override the global
--   ones (M.reach); the two axes are independent, a missing field follows the global.
-- ============================================================

local M = {}

-- Width and range that apply to parameter p, axis by axis: its own (preset.custom[p.idx])
-- when that field is there, the global one otherwise. Returns width, lo, hi.
function M.reach(p, preset)
  local c  = preset.custom and preset.custom[p.idx]
  local w  = (c and c.width) or preset.strength or 1.0   -- = FXRConfig.PRESET_DEFAULTS.strength (this module requires nothing)
  local lo = (c and c.lo) or preset.range_lo or 0
  local hi = (c and c.hi) or preset.range_hi or 1
  return w, lo, hi
end

-- ── Continuous: uniform draw within ± WIDTH of the current value, clamped to [lo, hi] ──
-- WIDTH is a share of RANGE (2026-10-10, user decision: a narrow RANGE made any WIDTH
-- sweep the whole band), so the reach is s * (hi - lo): 100 % = anywhere in RANGE.
local function newContinuous(cur, s, lo, hi)
  lo, hi = lo or 0, hi or 1
  local function clampr(v) return math.max(lo, math.min(hi, v)) end
  local w = s * (hi - lo)
  local a, b = clampr(cur - w), clampr(cur + w)
  return a + math.random() * (b - a)
end

-- Stepped: the positions a value can land on once it is clamped into [lo, hi]
-- and snapped to the nearest step = indices round(lo * n) .. round(hi * n).
-- Never empty; a narrow band may pin one position.
local function stepWindow(n, lo, hi)
  local slo = math.floor((lo or 0) * n + 0.5)
  local shi = math.floor((hi or 1) * n + 0.5)
  if shi < slo then slo, shi = shi, slo end
  return math.max(0, slo), math.min(n, shi)
end

-- The reach is ± round(WIDTH * positions inside RANGE), with no minimum (2026-10-10:
-- "at least one" moved stepped parameters at WIDTH 0): 0 = the parameter stays.
-- change = true (MUTATE): never the current position while the
-- window holds another one; RANGE pinning a single position still wins.
local function newStepped(cur, steps, s, lo, hi, change)
  local n  = math.max(1, steps)
  local slo, shi = stepWindow(n, lo, hi)
  local cs = math.floor(cur * n + 0.5)
  local r  = math.floor(s * (shi - slo) + 0.5)
  local a  = math.max(slo, math.min(shi, cs - r))
  local b  = math.max(slo, math.min(shi, cs + r))
  if change and a < b and cs >= a and cs <= b then
    local k = math.random(a, b - 1)       -- one of the other positions, uniformly
    if k >= cs then k = k + 1 end
    return k / n
  end
  return math.random(a, b) / n
end

-- On/off: flip probability = width * 0.5 (width 1 = coin flip); change = true
-- (MUTATE) always flips. The new state is clamped into [lo, hi]
-- like any value, then back to on / off at 50 %: a band entirely below 50 % forces
-- off, entirely above forces on, otherwise no effect.
local function newToggle(cur, s, lo, hi, change)
  local on = cur > 0.5
  local v
  if change or math.random() < s * 0.5 then v = on and 0 or 1 else v = on and 1 or 0 end
  v = math.max(lo or 0, math.min(hi or 1, v))
  return (v > 0.5) and 1 or 0
end

-- Why a picked parameter could not leave its value, or nil when it could have and
-- only stayed by chance (plain draw): "width" = continuous at WIDTH 0, "range" =
-- RANGE leaves this value / position / state only.
local function heldReason(p, cur, s, lo, hi)
  lo, hi = lo or 0, hi or 1
  if p.kind == "toggle" then
    local on = cur > 0.5
    local other = math.max(lo, math.min(hi, on and 0 or 1)) > 0.5   -- the other state, through RANGE
    return (other == on) and "range" or nil
  end
  if p.kind == "stepped" then
    local slo, shi = stepWindow(math.max(1, p.steps or 1), lo, hi)
    if slo == shi then return "range" end
    if math.floor((s or 0) * (shi - slo) + 0.5) == 0 then return "wsteps" end   -- under one position
    return nil
  end
  if hi - lo < 1e-9 then return "range" end
  if (s or 0) <= 0 then return "width" end
  return nil
end

-- Does the new value change what the plugin shows: a stepped position, an on/off
-- side, a continuous value? A re-snapped position can differ from the plugin's own
-- value by float noise: written, it flashed the chip at WIDTH 0 (2026-10-10).
local function changes(p, cur, nv)
  if p.kind == "stepped" then
    local n = math.max(1, p.steps or 1)
    return math.floor(nv * n + 0.5) ~= math.floor(cur * n + 0.5)
  end
  if p.kind == "toggle" then return (nv > 0.5) ~= (cur > 0.5) end
  return math.abs(nv - cur) > 1e-9
end

-- change = true: a picked on/off or stepped parameter lands on another state
-- (a continuous one moves anyway, unless WIDTH is 0).
function M.nextValue(p, cur, width, lo, hi, change)
  if p.kind == "toggle"  then return newToggle(cur, width, lo, hi, change) end
  if p.kind == "stepped" then return newStepped(cur, p.steps or 1, width, lo, hi, change) end
  return newContinuous(cur, width, lo, hi)
end

-- Moves the included parameters. opts = {
--   share       = 0..1 (default 1): k = max(1, round(n * share)) distinct parameters,
--                 drawn at random (MUTATE)
--   count       = integer >= 1: k = min(n, count) distinct parameters, drawn at random,
--                 used instead of share (MUTATE with a fixed amount, 2026-10-10)
--   only        = { [idx] = true }: restricts the draw to these parameters (selection roll)
--   must_change = true: the picked on/off and stepped parameters always change (MUTATE)
--   label       = undo label suffix: "roll" | "mutate" | "roll selection" | "roll <name>" }
-- WIDTH and RANGE are taken per parameter (M.reach).
-- Values are drawn first and written only when one changes: a roll that changes
-- nothing leaves no (empty) undo point. Returns touched (indices moved), held:
-- { idx, why } of the picked parameters that could not move, why = "width"
-- (continuous at WIDTH 0), "range" (RANGE leaves this value only) or "rejected"
-- (the host refused the write), and an error text when the host raised one (the
-- values written before it are put back, touched is then empty).
function M.roll(track, fx, params, preset, opts)
  opts = opts or {}
  local share    = opts.share or 1.0
  local label    = opts.label or "roll"
  local only     = opts.only
  local change   = opts.must_change == true
  local touched  = {}

  local list = {}
  for _, p in ipairs(params) do
    if p.included and (not only or only[p.idx]) then list[#list + 1] = p end
  end
  local k = #list
  if opts.count then k = math.max(1, math.min(#list, math.floor(opts.count)))
  elseif share < 1 then k = math.max(1, math.floor(#list * share + 0.5)) end
  if k < #list then
    for i = 1, math.min(k, #list) do               -- partial Fisher-Yates
      local j = math.random(i, #list)
      list[i], list[j] = list[j], list[i]
    end
    for i = #list, k + 1, -1 do list[i] = nil end
  end

  local moves, held = {}, {}
  for _, p in ipairs(list) do
    local cur = reaper.TrackFX_GetParamNormalized(track, fx, p.idx)
    local width, lo, hi = M.reach(p, preset)
    local nv  = M.nextValue(p, cur, width, lo, hi, change)
    if changes(p, cur, nv) then moves[#moves + 1] = { idx = p.idx, v = nv, v0 = cur }
    else
      local why = heldReason(p, cur, width, lo, hi)
      if why then held[#held + 1] = { idx = p.idx, why = why } end
    end
  end
  if #moves == 0 then return touched, held end

  -- One transaction (2026-10-13): the undo block and the UI-refresh hold are released
  -- whatever happens inside. A host error (the FX gone mid-write, an index the plugin no
  -- longer has) puts the values already written back and comes out as the third result;
  -- a write the host refuses (false) is reported as held ("rejected"), the others stay.
  -- Written = touched, the value is not read back: a plugin that applies it a frame
  -- later (Omnisphere, IDEAS 14) would look stuck.
  reaper.Undo_BeginBlock()
  reaper.PreventUIRefresh(1)
  local ok, err = xpcall(function()
    for _, m in ipairs(moves) do
      if reaper.TrackFX_SetParamNormalized(track, fx, m.idx, m.v) == false then
        held[#held + 1] = { idx = m.idx, why = "rejected" }
      else
        touched[#touched + 1] = m.idx
      end
    end
  end, debug.traceback)
  if not ok then     -- every move back, the one that raised included (it may be half written)
    for _, m in ipairs(moves) do pcall(reaper.TrackFX_SetParamNormalized, track, fx, m.idx, m.v0) end
    touched = {}
  end
  reaper.PreventUIRefresh(-1)
  reaper.Undo_EndBlock("SLK_Randomizer: " .. label .. (ok and "" or " (failed, values put back)"), -1)
  return touched, held, (not ok) and err or nil
end

function M.reseed()
  math.randomseed(math.floor(reaper.time_precise() * 1000) % 2147483647)
end

return M
