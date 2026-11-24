-- ============================================================
--   FXRRules.lua
--   Decides which parameters take part in a roll.
--     p.allowed  : preset.allowed[idx] == true   (default: nothing)
--     p.locked   : preset.locks[idx] == true ("freeze" in the UI; never
--                  moves). With lock_anywhere (default since 2026-10-08) a
--                  lock belongs to the parameter in ALLOW and BLOCK and is
--                  kept across zone moves; otherwise it only exists in ALLOW.
--     p.included : allowed and not locked; every kind takes part (the
--                  DISCRETE / SKIP toggle was removed on 2026-10-08)
-- ============================================================

local M = {}

-- Returns counts { allowed, blocked, locked, active }.
function M.resolve(params, preset, lock_anywhere)
  local allowed = preset.allowed or {}
  local locks   = preset.locks or {}
  local counts  = { allowed = 0, blocked = 0, locked = 0, active = 0 }
  for _, p in ipairs(params) do
    p.allowed = allowed[p.idx] == true
    p.locked  = (lock_anywhere or p.allowed) and locks[p.idx] == true
    local inc = p.allowed and not p.locked
    p.included = inc
    if p.allowed then counts.allowed = counts.allowed + 1 else counts.blocked = counts.blocked + 1 end
    if p.locked then counts.locked = counts.locked + 1 end
    if inc then counts.active = counts.active + 1 end
  end
  return counts
end

return M
