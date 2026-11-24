-- ============================================================
--   FXRLearn.lua
--   "Knob Mode" quick assign (from the AudioDice prototype).
--   No parameter-change callback exists in ReaScript, so we poll
--   normalized values each frame and diff them. The parameter
--   the user just touched (in the plugin UI or anywhere else)
--   is reported back through a callback.
-- ============================================================

local M = {}
local Config = require("FXRConfig")

local _prev   = {}
local _armed  = false
local _track, _fx

-- Re-snapshot all values (call after any script-driven change).
function M.sync(track, fx, params)
  _track, _fx = track, fx
  _prev = {}
  if not track or not params then return end
  for _, p in ipairs(params) do
    _prev[p.idx] = reaper.TrackFX_GetParamNormalized(track, fx, p.idx)
  end
end

-- One parameter written by the script (value slider of the chip menu): not a touch.
function M.note(idx, v)
  if _prev[idx] ~= nil then _prev[idx] = v end
end

function M.arm(on)   _armed = on end
function M.armed()   return _armed end

-- Poll once per frame. on_touch(p) is called for each touched param.
function M.poll(track, fx, params, on_touch)
  if not _armed or not track or not params then return end
  if track ~= _track or fx ~= _fx then M.sync(track, fx, params) ; return end
  for _, p in ipairs(params) do
    local v    = reaper.TrackFX_GetParamNormalized(track, fx, p.idx)
    local prev = _prev[p.idx]
    if prev ~= nil and math.abs(v - prev) > Config.LEARN_EPS then
      on_touch(p)
    end
    _prev[p.idx] = v
  end
end

return M
