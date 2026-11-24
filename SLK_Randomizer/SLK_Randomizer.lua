-- @description SLK_Randomizer - randomize the parameters of the focused track FX
-- @author sailok
-- @version 1.0.0
-- @changelog
--   First public release (the tool was called FX Randomizer while in development).
-- @provides
--   [nomain] lib/FXR/*.lua
--   [nomain] lib/UI/*.lua
--   [nomain] lib/CommonFunction/*.lua
--   [nomain] lib/CommonFunction/UI/*.lua
-- @about
--   # SLK_Randomizer
--
--   Randomizes the parameters of the track FX that has the focus. Every parameter
--   is a chip in ALLOW or BLOCK (nothing is allowed by default): double-click or
--   drag the chips, or switch LEARN on and move the controls in the plugin window.
--   RANGE bounds where values may land, WIDTH says how far one roll may move them;
--   RANDOMIZE moves every allowed parameter, MUTATE some of them, the dice of the
--   ALLOW header the selected chips only. Freeze keeps a parameter still, each chip
--   can have its own RANGE / WIDTH, and a table view lists everything with sliders.
--   Presets and a Default per plugin, REAPER undo for every change.
--
--   Requires the ReaImGui extension (ReaTeam Extensions repository in ReaPack).
--   Optional: js_ReaScriptAPI (system Save dialog for the presets).

local script_name = "SLK_Randomizer"

local _script_path = ({reaper.get_action_context()})[2]:match('^.+[/\\]'):gsub('\\', '/')
package.path = _script_path .. "lib/FXR/?.lua;"
            .. _script_path .. "lib/UI/?.lua;"
            .. _script_path .. "lib/CommonFunction/?.lua;"
            .. _script_path .. "lib/CommonFunction/UI/?.lua;"
            .. package.path

-- ── Dependency check ─────────────────────────────────────────
if not reaper.ImGui_CreateContext then
  reaper.MB(script_name .. " requires the ReaImGui extension.\n\n"
    .. "Install it via ReaPack: Extensions > ReaPack > Browse packages > ReaImGui",
    script_name .. " — Missing dependency", 0)
  return
end

local Config = require("FXRConfig")
local S      = require("FXRState")
local Panel  = require("FXRPanel")
local SW     = require("StandaloneWindow")
local Widgets = require("Widgets")

S.init(_script_path)
-- Tooltips on / off: the "?" button of the title bar (2026-10-27), global setting `tips` (on by default)
Widgets.tips_enabled = S.global.tips ~= false

local ctx = reaper.ImGui_CreateContext(script_name)

reaper.atexit(function() S.shutdown() end)

-- Any runtime error is written with its full stack trace to dev/runtime_error.log in the
-- development tree, or to runtime_error.log next to this script in a release (no dev/ folder);
-- REAPER's error box only shows the message. Then raised as before.
local function drawUI(ctx_)
  local ok, err = xpcall(Panel.drawUI, debug.traceback, ctx_)
  if not ok then
    local f = io.open(_script_path .. "dev/runtime_error.log", "a")
           or io.open(_script_path .. "runtime_error.log", "a")
    if f then f:write(os.date("%Y-%m-%d %H:%M:%S"), "\n", tostring(err), "\n\n") ; f:close() end
    error(err, 0)
  end
end

SW.run(ctx, script_name, {
  win_w         = Config.WIN_W,
  win_h         = Config.WIN_H,
  win_min_w     = Config.WIN_MIN_W,
  win_min_h     = Config.WIN_MIN_H,
  win_max_w     = Config.WIN_MAX_W,
  win_max_h     = Config.WIN_MAX_H,
  ext_state_key = Config.EXT_STATE_KEY,
}, drawUI, {
  child_id = "##fxr_content",
  move_from_title = true,   -- the window moves by its title bar only (2026-10-27): no accidental move from the zones
  help = {
    get = function() return S.global.tips ~= false end,
    set = function(on)
      S.setGlobalField("tips", on and true or false)
      Widgets.tips_enabled = on
    end,
  },
})
