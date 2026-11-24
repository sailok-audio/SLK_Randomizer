-- ============================================================
--   FXRConfig.lua
--   Constants, defaults and the built-in category dictionary.
-- ============================================================

local M = {}

-- ── Window ───────────────────────────────────────────────────
-- Minimum width 520 (2026-10-16 evening, user: 720 was too wide; 600 first, then 520 on the user's go). Under the
-- width their labels need, the zone headers and the table's first row compact in steps (FXRParamChips, DD.fitLevel:
-- the word "select:", then "randomize", then the freeze words, then the word "frozen" of the count go; the tooltips
-- keep the full text), the toolbar row drops its "Show:" label when the Find field would be under DD.FIND_MIN, and
-- the table's readouts always leave a slider rail (FXRSummary, MIN_RAIL). 720 = the minimum of the table view with
-- full labels (2026-10-16 noon), 660 before (the ALLOW header, 2026-10-13); the harness logs the widths at WIN_MIN_W.
-- The default width cannot be under the minimum.
M.WIN_W,     M.WIN_H     = 720, 720
M.WIN_MIN_W, M.WIN_MIN_H = 520, 480
M.WIN_MAX_W, M.WIN_MAX_H = 1400, 2400
M.EXT_STATE_KEY = "SLK_Randomizer"

M.MUTATE_RATE = 0.33   -- share of allowed parameters moved by the MUTATE button

-- MUTATE: how many allowed parameters one press moves (right-click on the button,
-- global setting `mutate_amount`, 2026-10-10). `count` = fixed number, `share` = share
-- of the allowed parameters (k = max(1, round(n * share))).
-- `short` = the amount as the MUTATE button shows it after the word (2026-10-13), ASCII only.
M.MUTATE_AMOUNTS = {
  { id = "1",   label = "1 parameter",  short = "1",   count = 1 },
  { id = "2",   label = "2 parameters", short = "2",   count = 2 },
  { id = "3",   label = "3 parameters", short = "3",   count = 3 },
  { id = "p10", label = "10 %",         short = "10%", share = 0.10 },
  { id = "p25", label = "A quarter",    short = "1/4", share = 0.25 },
  { id = "p33", label = "A third",      short = "1/3", share = 0.33 },
  { id = "p50", label = "Half",         short = "1/2", share = 0.50 },
}
M.MUTATE_DEFAULT = "p33"

-- ── Preset defaults (per plugin) ─────────────────────────────
-- Chip ordering inside the ALLOW / BLOCK zones (global setting `chip_sort`);
-- `short` = text of the Sort combo preview (one toolbar row with the filter)
M.CHIP_SORTS = {
  { id = "custom", label = "No sorting",          short = "No sorting", tip = "ALLOW: your own order. Chips stay in the order they came in (new ones at the end);\ndrag a chip between two others to move it.\nBLOCK keeps the plugin order." },
  { id = "plugin", label = "Plugin order",        short = "Plugin order", tip = "Same order as the plugin's parameter list (REAPER's generic FX view)" },
  { id = "alpha",  label = "Name, A to Z",        short = "A to Z",     tip = "Alphabetical by parameter name" },
  { id = "length", label = "Shortest name first", short = "Shortest",   tip = "By name length, shortest first (ties: A to Z)" },
}

M.PRESET_DEFAULTS = {
  strength         = 1.0,    -- "WIDTH" in the UI: 100 % by default (2026-10-27 evening, user; 35 % until then)
  range_lo         = 0,      -- RANGE: global bounds of every roll (share of each parameter's travel)
  range_hi         = 1,
}
M.DEFAULT_PRESET_NAME = "Default"

-- ── Built-in categories ──────────────────────────────────────
-- Used to SELECT groups of parameters by name. Keywords are Lua patterns
-- matched against the lower-cased parameter name. A parameter can match
-- several categories.
M.CATEGORIES = {
  { name = "gain",       keywords = { "gain", "volume", "%f[%a]vol%f[%A]", "level", "trim", "output", "input", "^out%f[%A]", "^in%f[%A]", "makeup", "master", "^lvl" } },
  { name = "mix",        keywords = { "%f[%a]mix%f[%A]", "%f[%a]wet%f[%A]", "%f[%a]dry%f[%A]", "blend", "dry/wet", "wet/dry" } },
  { name = "dynamics",   keywords = { "thresh", "%f[%a]ratio", "attack", "release", "knee", "%f[%a]hold%f[%A]", "compress", "expand", "%f[%a]gate%f[%A]", "limit", "ceiling", "punch", "transient" } },
  { name = "filter",     keywords = { "cutoff", "freq", "%f[%a]hz%f[%A]", "reso", "%f[%a]q%f[%A]", "lowpass", "highpass", "bandpass", "low pass", "high pass", "band pass", "%f[%a]lp%f[%A]", "%f[%a]hp%f[%A]", "%f[%a]bp%f[%A]", "low cut", "high cut", "lo cut", "hi cut", "filter", "tilt", "slope" } },
  { name = "eq",         keywords = { "%f[%a]band%s*%d", "shelf", "%f[%a]bell%f[%A]", "%f[%a]peak%f[%A]", "%f[%a]eq%f[%A]", "%f[%a]low%f[%A]", "%f[%a]mid%f[%A]", "%f[%a]high%f[%A]", "%f[%a]bass%f[%A]", "treble", "presence", "%f[%a]air%f[%A]" } },
  { name = "time",       keywords = { "delay", "%f[%a]time%f[%A]", "feedback", "%f[%a]fb%f[%A]", "division", "%f[%a]ms%f[%A]", "length", "predelay", "pre%-delay", "pre delay", "%f[%a]tap%f[%A]", "echo" } },
  { name = "modulation", keywords = { "%f[%a]rate%f[%A]", "depth", "%f[%a]lfo", "%f[%a]mod%f[%A]", "modul", "phase", "shape", "%f[%a]wave", "speed", "chorus", "flang", "vibrato", "tremolo", "wobble", "smooth" } },
  { name = "space",      keywords = { "%f[%a]room%f[%A]", "%f[%a]size%f[%A]", "decay", "reverb", "damp", "diffus", "early", "%f[%a]late%f[%A]", "width", "stereo", "%f[%a]pan%f[%A]", "spread", "distance", "%f[%a]er%f[%A]" } },
  { name = "pitch",      keywords = { "pitch", "detune", "%f[%a]tune%f[%A]", "semi", "%f[%a]cent", "octave", "transpose", "formant", "shift", "harmon" } },
  { name = "drive",      keywords = { "drive", "satur", "%f[%a]sat%f[%A]", "distor", "%f[%a]dist%f[%A]", "warm", "%f[%a]tube%f[%A]", "%f[%a]tape%f[%A]", "crush", "%f[%a]bit", "fold", "%f[%a]heat%f[%A]", "color", "colour", "character", "grit", "fuzz", "clip" } },
  { name = "envelope",   keywords = { "%f[%a]env%f[%A]", "envelope", "adsr", "sustain", "%f[%a]ar%f[%A]" } },
  { name = "routing",    keywords = { "bypass", "enable", "power", "on/off", "on %- off", "active", "midi", "%f[%a]cc%f[%A]", "learn", "channel", "route", "oversampl", "quality", "latency", "%f[%a]link%f[%A]", "%f[%a]solo%f[%A]", "%f[%a]mute%f[%A]", "listen", "sidechain", "%f[%a]sc%f[%A]", "mode%f[%A]", "select", "preset", "program", "%f[%a]ui%f[%A]", "view", "zoom", "scale", "mono", "stereo link", "phase inv", "polarity" } },
}

-- ── Qualification / polling ──────────────────────────────────
-- Duplicate-name rule: only in large plugins (generic slots like 16 × "Reaktor"),
-- small plugins keep their legit repeats (4-band EQ with four "Gain").
M.DUP_MIN_PARAMS = 200    -- rule active when the FX exposes at least this many parameters
M.DUP_MIN_COPIES = 3      -- ... and a name appears at least this many times among usable ones
M.LEARN_EPS     = 0.0008  -- normalized delta that counts as "touched"
M.FOCUS_POLL_S  = 0.25    -- seconds between focused-FX polls
M.RESCAN_POLL_S = 1.5     -- seconds between checks that the FX renamed its parameters (auto re-qualify)
M.AUTOSAVE_S    = 0.6     -- debounce for profile autosave
M.SAVE_RETRY_S  = 10      -- a save that failed (disk) is tried again after this, a new change sooner

-- ── Undo ─────────────────────────────────────────────────────
-- The live config is mirrored into a track ext-state (P_EXT) inside a REAPER
-- undo point, so Ctrl+Z / Ctrl+Y in REAPER revert chips, locks and settings
-- like any other edit. Project ext-state is NOT undoable; track P_EXT is.
M.UNDO_COMMIT_S   = 0.35        -- debounce before a change becomes an undo point
M.UNDO_EXT_PREFIX = "P_EXT:FXR_" -- + FX GUID

return M
