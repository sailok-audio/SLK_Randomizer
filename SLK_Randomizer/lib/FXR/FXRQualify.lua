-- ============================================================
--   FXRQualify.lua
--   Technical qualification pipeline (from prototype v2):
--   decides which parameters are usable at all, and whether
--   they are continuous, stepped or toggles.
--   Semantic decisions (allow/block) are NOT made here.
-- ============================================================

local M = {}
local Config = require("FXRConfig")

-- Names that are never usable
local INVALID_PREFIX    = { "{", "[", "#", "~", "!", "@", "$", "%", "^", "&", "*" }
-- Value texts that carry no information. A parameter is rejected only when
-- EVERY sampled position shows one of them (its current value alone proves
-- nothing: "None" or "Unused" is often one legit position among others).
local INVALID_FORMATTED = { "^n/a$", "^none$", "^%-+$", "^n%.a%.$", "^unused$", "^$" }
local MIDI_PATTERNS     = {
  "^cc%s*%d+", "midi%s*cc", "midi%s*ch", "pitchbend", "pitch%s*bend",
  "aftertouch", "poly%s*pressure", "program%s*ch",
  "note%s*on", "note%s*off", "sysex",
  "^param%s*%d+$", "^parameter%s*%d+$", "^unknown%s*%d*$", "^unassigned", "^unused",
  "^midi$", "channel%s*pressure", "^spec%s*%d+$", "^not mapped$", "^legacy",
}
local REAPER_META = { bypass = true, wet = true, delta = true }
local OWN_BYPASS  = { bypass = true, ["host bypass"] = true }   -- the plugin's own bypass switch

local function hasInvalidPrefix(name)
  local first = name:sub(1, 1)
  for _, c in ipairs(INVALID_PREFIX) do if first == c then return true end end
  return false
end

local function isMidiOrGeneric(lname)
  for _, pat in ipairs(MIDI_PATTERNS) do
    if lname:find(pat) then return true end
  end
  return false
end

local function trim(s) return (s:match("^%s*(.-)%s*$")) end

-- Rules decided by the name alone (pure, testable outside REAPER: dev/rules_test.py):
-- "prefix" (empty name or technical prefix), "midi" (MIDI / generic name), else nil.
function M.nameRule(name)
  name = name or ""
  if name == "" or hasInvalidPrefix(name) then return "prefix" end
  if isMidiOrGeneric(trim(name:lower())) then return "midi" end
  return nil
end

-- True when every text is empty or matches INVALID_FORMATTED, unless the
-- plugin gives no text at all (some formats do not format values: no
-- information is not a rejection).
local function allTextsInvalid(texts)
  local any = false
  for _, txt in ipairs(texts) do
    local f = trim(txt:lower())
    if f ~= "" then any = true end
    local bad = false
    for _, pat in ipairs(INVALID_FORMATTED) do
      if f:match(pat) then bad = true break end
    end
    if not bad then return false end
  end
  return any
end

-- Formatted text at `samples` + 1 evenly spaced points: the number of
-- distinct non-empty texts and the list of texts ("" when the plugin gives none).
local function sampleTexts(track, fx, idx, samples)
  local seen, distinct, list = {}, 0, {}
  for s = 0, samples do
    local ok, txt = reaper.TrackFX_FormatParamValueNormalized(track, fx, idx, s / samples, "")
    txt = (ok and txt) or ""
    list[#list + 1] = txt
    if txt ~= "" and not seen[txt] then seen[txt] = true ; distinct = distinct + 1 end
  end
  return distinct, list
end

-- Number of positions a parameter shows in its value text, or nil when the
-- text looks continuous or says nothing. Stepped parameters show plateaus:
-- the same text for neighbouring values. Pass 1 (11 points, `d1` distinct
-- texts): no duplicate at all → continuous (a selector with more than ~10
-- positions passes as continuous, harmless for the roll); one text or none
-- → unknown. Otherwise pass 2 samples four times finer: a stepped parameter
-- reveals no new text (every plateau was already hit) and its distinct count
-- is its number of positions, e.g. the 9 of "octave" in ++bubbler (-4..4);
-- a continuous parameter with a coarse display reveals many new texts.
local SAMPLES_COARSE, SAMPLES_FINE = 10, 40
local function textPositions(d1, track, fx, idx)
  if d1 <= 1 or d1 > SAMPLES_COARSE then return nil end
  local d2 = sampleTexts(track, fx, idx, SAMPLES_FINE)
  if d2 <= d1 + 1 then return d2 end
  return nil
end

-- Kind of a parameter that stays in the list: on/off = 2 positions, stepped = 3 or more,
-- else continuous. Positions come from the plugin's declared step sizes, else from the value
-- text (d1 = distinct texts of the coarse sampling), else the parameter is continuous: nothing
-- is written to the plugin to find out. The span is absolute: a JSFX can declare a reversed
-- range (slider5:ratio=20<32,1,1>).
-- Returns kind, steps.
local function kindOf(track, fx, idx, minv, maxv, d1)
  local _, step, _, _, istoggle = reaper.TrackFX_GetParameterStepSizes(track, fx, idx)
  local positions
  if istoggle then positions = 2
  elseif step and step > 0 then
    positions = math.floor(math.abs((maxv or 1) - (minv or 0)) / step + 0.5) + 1
  end
  if not positions then positions = textPositions(d1, track, fx, idx) end
  if positions and positions <= 2 then return "toggle", 1 end
  if positions then return "stepped", positions - 1 end
  return "continuous", nil
end

-- Human-readable labels of the rejection rules (shown in the Filtered-out window).
M.RULES = {
  prefix    = "technical prefix ({ [ # ~ ! @ $ % ^ & *)",
  meta      = "bypass / wet / delta that REAPER adds to every FX (not the plugin's own controls)",
  bypass    = "the plugin's own bypass switch (a parameter named Bypass or Host Bypass): randomized, it bypasses the plugin",
  midi      = "MIDI or generic name (CC n, Param n, unused…)",
  duplicate = "duplicate name in a large plugin",
  range     = "zero range",
  notauto   = "hidden by the plugin (its own flag: not meant for the host, like MIDI, internal or display-only parameters)",
  text      = "value text says nothing at any position (n/a, none, unused, -, empty)",
}
-- The rules in the order they are evaluated, which is also the order the UI lists them. A
-- parameter belongs to the FIRST rule that catches it and to that one only (a rule switched
-- off gives back exactly its own parameters, nothing falls through to the next rule).
-- Certain facts first: an empty name or a technical prefix, the three parameters REAPER adds,
-- the plugin's own bypass switch. Then the names: MIDI before "zero range", because the CCs JUCE emulates have a null range
-- too; duplicate before the plugin's flag, because a name repeated 16 times (one per channel)
-- says more than "hidden by the plugin". Then the plugin's own flag, which takes what the
-- names do not explain. Last the one heuristic, the empty value text: it
-- only keeps the doubtful cases, so it is a small category that can safely be switched off.
M.RULE_ORDER = { "prefix", "meta", "bypass", "midi", "duplicate", "range", "notauto", "text" }

-- The plugin's own "automatable" flag of a parameter: false only when it says 0.
local function notAutomatable(track, fx, idx)
  local ok, v = reaper.TrackFX_GetNamedConfigParm(track, fx, "param." .. idx .. ".automatable")
  return ok and tonumber(v) == 0
end

-- Builds the qualified parameter list for one FX. It only reads the plugin: no parameter is
-- written (the micro-nudge and its read-only rule went on 2026-10-16).
-- opts.force ({[idx]=true}) keeps those parameters whatever the rules say.
-- opts.rules_off ({[rule]=true}) switches rules off. Each parameter belongs to the first rule
-- (in RULE_ORDER) that catches it, and to that one only: a rule that is on rejects it, a rule
-- that is off keeps it as a normal parameter (p.rule_off = that rule) and no later rule is asked
-- about it. So the category of a parameter does not depend on which rules are on, and the count
-- of a category is the same on or off. An empty name is rejected whatever the rules (prefix).
-- Returns:
--   params  = list of { idx, name, lname, kind="toggle"|"stepped"|"continuous", steps=n|nil,
--             forced=true|nil, rule_off=rule|nil }
--   skipped = list of { idx, name, value, rule, forced, copies } for every parameter a rule
--             rejected (forced ones are also in `params`).
function M.build(track, fx, opts)
  opts = opts or {}
  local force     = opts.force or {}
  local rules_off = opts.rules_off or {}
  local params    = {}
  local skipped   = {}
  local entries   = {}     -- one per parameter; e.rule (rejected) or e.rule_off (kept) = its category
  local n = reaper.TrackFX_GetNumParams(track, fx)

  -- The rule r takes the parameter, for good: it is its category. Rule on: the parameter is
  -- rejected (e.rule); rule off: it stays (e.rule_off).
  local function categorize(e, r)
    if rules_off[r] then e.rule_off = r else e.rule = r end
  end
  local function undecided(e) return not (e.rule or e.rule_off) end   -- no rule took it yet
  local function kept(e) return not e.rule or force[e.idx] end

  -- What the plugin says about one parameter: range, automatable flag, value text.
  -- Only a parameter that stays (not rejected, or forced back) is looked at, and only an
  -- undecided one is judged; the others just get their kind. Sampling is the slow part: it
  -- runs for no parameter a rule has already taken and rejected.
  local function inspect(e)
    if not kept(e) then return end
    local i = e.idx
    local _, minv, maxv = reaper.TrackFX_GetParam(track, fx, i)
    -- only an equal min and max is a zero range: a JSFX can declare a reversed one (see kindOf)
    if undecided(e) and (maxv or 0) == (minv or 0) then categorize(e, "range") end
    if undecided(e) and notAutomatable(track, fx, i) then categorize(e, "notauto") end
    if not kept(e) then return end
    local d1, texts = sampleTexts(track, fx, i, SAMPLES_COARSE)
    if undecided(e) and allTextsInvalid(texts) then categorize(e, "text") end
    if not kept(e) then return end
    e.kind, e.steps = kindOf(track, fx, i, minv, maxv, d1)
  end

  -- Pass 1, the certain facts: the name and the position alone (prefix, meta, bypass, midi).
  for i = 0, n - 1 do
    local ok, name = reaper.TrackFX_GetParamName(track, fx, i, "")
    name = (ok and name) or ""
    local e = { idx = i, name = name, lname = trim(name:lower()) }
    if name == "" then e.rule = "prefix"          -- never usable: rejected even with the rule off
    elseif hasInvalidPrefix(name) then categorize(e, "prefix")
    -- REAPER adds Bypass / Wet / Delta as the last three parameters of every FX: only those
    elseif i >= n - 3 and REAPER_META[e.lname] then categorize(e, "meta")
    -- the plugin's own bypass switch, by its exact name, anywhere else (VST3 gives one to most
    -- plugins: 7 of the 9 dumps in dev/fixtures; FabFilter has both): randomized, it bypasses
    -- the plugin. A category apart from REAPER's three (user request, 2026-10-16)
    elseif OWN_BYPASS[e.lname] then categorize(e, "bypass")
    elseif isMidiOrGeneric(e.lname) then categorize(e, "midi") end
    entries[#entries + 1] = e
  end

  -- Pass 2, duplicate names: only in large plugins, where repeats are generic slots. The names
  -- are counted among the parameters no rule has taken yet.
  if n >= Config.DUP_MIN_PARAMS then
    local names = {}      -- lname -> count
    for _, e in ipairs(entries) do
      if undecided(e) then names[e.lname] = (names[e.lname] or 0) + 1 end
    end
    for _, e in ipairs(entries) do
      if undecided(e) and names[e.lname] >= Config.DUP_MIN_COPIES then
        categorize(e, "duplicate")
        e.copies = names[e.lname]
      end
    end
  end

  -- Pass 3, what the plugin says (range, flag, value text), and the kind.
  for _, e in ipairs(entries) do inspect(e) end

  for _, e in ipairs(entries) do
    if kept(e) then
      params[#params + 1] = { idx = e.idx, name = e.name, lname = e.lname, kind = e.kind, steps = e.steps, forced = e.rule and true or nil, rule_off = e.rule_off }
    end
    if e.rule then
      local _, fval = reaper.TrackFX_GetFormattedParamValue(track, fx, e.idx, "")
      skipped[#skipped + 1] = { idx = e.idx, name = e.name, value = fval or "", rule = e.rule, copies = e.copies, forced = force[e.idx] and true or false }
    end
  end

  return params, skipped
end

return M
