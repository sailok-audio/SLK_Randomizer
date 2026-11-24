-- ============================================================
--   Logger.lua
--   Centralized message bus.
--   Decouples message production (services) from display (UI).
--   Usage:
--     Logger.ok("✔ Done")       → green status
--     Logger.error("⚠ Failed")  → red blinking status
--     local msg, is_ok = Logger.get()
-- ============================================================

local M = {}

local _msg   = ""
local _is_ok = true
local _seq   = 0     -- bumped on every message, even a repeated one (transient status bars)

-- Set a success / informational message.
function M.ok(msg)
  _msg   = msg or ""
  _is_ok = true
  _seq   = _seq + 1
end

-- Set an error message (UI will display it in red with blink).
function M.error(msg)
  _msg   = msg or ""
  _is_ok = false
  _seq   = _seq + 1
end

-- Returns (message_string, is_ok_boolean, sequence_number).
-- The third value is an addition (SLK_Randomizer); older callers ignore it.
function M.get()
  return _msg, _is_ok, _seq
end

return M
