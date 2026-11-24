-- ============================================================
--   Widgets.lua  (SLK_Randomizer subset of the ReaCurve toolkit)
--   Reusable, stateless ImGui drawing components.
--   Every widget owns its full style push/pop cycle.
--   Kept API-compatible with the ReaCurve Widgets.lua so the
--   tool can be merged into the hub later.
-- ============================================================

local M = {}

local Theme  = require("Theme")
local Logger = require("Logger")
local T      = Theme

-- ── Violet select palette (shared across all panels) ─────────
M.VI_BG  = "#4A32A8"  -- active button fill
M.VI_HOV = "#5C3DC8"  -- active button hover
M.VI_BRD = "#7B5CE0"  -- active button border

local VI_HOV = M.VI_HOV
local VI_BG  = M.VI_BG

-- ── Section separator ─────────────────────────────────────────
-- Standard separator: label + horizontal line.
-- alpha: [0,1] for conditional section fades (default 1.0).
function M.drawSectionSep(ctx, dl, label, alpha)
  alpha = alpha or 1.0
  local function apS(col)
    if alpha >= 0.999 then return col end
    return (col & 0xFFFFFF00) | math.floor((col & 0xFF) * alpha + 0.5)
  end
  local sx, sy = reaper.ImGui_GetCursorScreenPos(ctx)
  local sw     = select(1, reaper.ImGui_GetContentRegionAvail(ctx))
  reaper.ImGui_DrawList_AddText(dl, sx + 4, sy, apS(T.hx("#FFFFFF", 0.55)), label)
  reaper.ImGui_Dummy(ctx, 1, 9)
  local lx, ly = reaper.ImGui_GetCursorScreenPos(ctx)
  reaper.ImGui_DrawList_AddLine(dl, lx, ly, lx + sw, ly, apS(T.hx("#FFFFFF", 0.18)))
  reaper.ImGui_Dummy(ctx, 1, 2)
end

-- Section separator with a right-aligned secondary text (counts, hints).
function M.drawSectionSepRight(ctx, dl, label, right_text)
  local sx, sy = reaper.ImGui_GetCursorScreenPos(ctx)
  local sw     = select(1, reaper.ImGui_GetContentRegionAvail(ctx))
  reaper.ImGui_DrawList_AddText(dl, sx + 4, sy, T.hx("#FFFFFF", 0.55), label)
  if right_text and right_text ~= "" then
    local tw = reaper.ImGui_CalcTextSize(ctx, right_text)
    reaper.ImGui_DrawList_AddText(dl, sx + sw - tw - 4, sy, T.hx(T.C_CFG_BASE, 0.55), right_text)
  end
  reaper.ImGui_Dummy(ctx, 1, 9)
  local lx, ly = reaper.ImGui_GetCursorScreenPos(ctx)
  reaper.ImGui_DrawList_AddLine(dl, lx, ly, lx + sw, ly, T.hx("#FFFFFF", 0.18))
  reaper.ImGui_Dummy(ctx, 1, 2)
end

-- ── Status bar ────────────────────────────────────────────────
local _sb_err_t   = nil
local _sb_prev_ok = true

local BLINK_DUR = 4.0
local function _warnAlpha(t)
  if not t then return 1.0 end
  local e = reaper.time_precise() - t
  if e >= BLINK_DUR then return 1.0 end
  local fade = 1.0 - e / BLINK_DUR
  local p    = (math.sin(e * math.pi * 2 * 1.4) + 1) * 0.5
  return 1.0 - (1.0 - 0.38) * (1 - p) * fade
end

-- Transient mode (opts, SLK_Randomizer addition; nil = message stays forever as before):
-- opts.ttl / opts.err_ttl = seconds a message / an error stays fully visible, then it
-- fades out over opts.fade seconds, down to opts.rest of its alpha (default 0: it goes;
-- 2026-10-13). A new message (Logger sequence) restarts the clock, even when it repeats
-- the previous text; hovering the bar shows the last message again at full brightness.
local _sb_seq, _sb_t = nil, 0

function M.drawStatusBar(ctx, dl, opts)
  local sx, sy = reaper.ImGui_GetCursorScreenPos(ctx)
  local sw     = select(1, reaper.ImGui_GetContentRegionAvail(ctx))
  reaper.ImGui_DrawList_AddRectFilled(dl, sx - 8, sy, sx + sw + 8, sy + 22, T.hx(T.C_BG_MAIN))
  reaper.ImGui_DrawList_AddRectFilled(dl, sx - 8, sy, sx + sw + 8, sy + 1,  T.hx(T.C_BORDER))
  local msg, is_ok, seq = Logger.get()
  local txt_col
  if is_ok then
    if not _sb_prev_ok then _sb_err_t = nil ; _sb_prev_ok = true end
    txt_col = T.hx(T.C_INFO)
  else
    if _sb_prev_ok then _sb_err_t = reaper.time_precise() ; _sb_prev_ok = false end
    txt_col = T.hx("#FF6060", _warnAlpha(_sb_err_t))
  end
  if opts then
    local now = reaper.time_precise()
    if seq ~= _sb_seq then _sb_seq, _sb_t = seq, now end
    if reaper.ImGui_IsMouseHoveringRect(ctx, sx - 8, sy, sx + sw + 8, sy + 22)
       and reaper.ImGui_IsWindowHovered(ctx) then
      _sb_t = now
    end
    local ttl  = (is_ok and opts.ttl or opts.err_ttl) or 5
    local fade = opts.fade or 1
    local rest = opts.rest or 0     -- alpha the message keeps after the fade (0 = it goes; SLK_Randomizer addition, 2026-10-13)
    local e    = now - _sb_t - ttl
    local k    = (e <= 0) and 1 or math.max(rest, 1 - e / fade)
    if k <= 0 then msg = ""
    elseif k < 1 then txt_col = (txt_col & 0xFFFFFF00) | math.floor((txt_col & 0xFF) * k + 0.5) end
  end
  local fh = reaper.ImGui_GetTextLineHeight(ctx)
  if msg ~= "" then reaper.ImGui_DrawList_AddText(dl, sx, sy + (22 - fh) * 0.5, txt_col, msg) end
  reaper.ImGui_Dummy(ctx, 1, 22)
end

-- ── Combo style (violet) ──────────────────────────────────────
function M.pushComboStyle(ctx)
  reaper.ImGui_PushStyleVar(ctx,   reaper.ImGui_StyleVar_FrameRounding(),   4)
  reaper.ImGui_PushStyleVar(ctx,   reaper.ImGui_StyleVar_FrameBorderSize(), 0)
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_FrameBg(),         T.hx(T.C_BG_PANEL2))
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_FrameBgHovered(),  T.hx(VI_HOV, 0.38))
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_FrameBgActive(),   T.hx(VI_BG,  0.65))
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(),            T.hx(T.C_CFG_BASE))
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Border(),          T.hx(T.C_BORDER, 0.35))
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_PopupBg(),         T.hx(T.C_BG_MAIN))
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Header(),          T.hx(VI_BG,  0.65))
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_HeaderHovered(),   T.hx(VI_HOV, 0.42))
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_HeaderActive(),    T.hx(VI_HOV, 0.60))
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Button(),          T.hx(T.C_BG_PANEL2))
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ButtonHovered(),   T.hx(VI_HOV, 0.55))
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ButtonActive(),    T.hx(VI_BG,  0.80))
end

function M.popComboStyle(ctx)
  reaper.ImGui_PopStyleColor(ctx, 12)
  reaper.ImGui_PopStyleVar(ctx,   2)
end

-- ── Input text style (dark, violet focus) ─────────────────────
function M.pushInputStyle(ctx)
  reaper.ImGui_PushStyleVar(ctx,   reaper.ImGui_StyleVar_FrameRounding(),   4)
  reaper.ImGui_PushStyleVar(ctx,   reaper.ImGui_StyleVar_FrameBorderSize(), 1)
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_FrameBg(),        T.hx(T.C_BG_PANEL2))
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_FrameBgHovered(), T.hx(T.C_BG_PANEL2))
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_FrameBgActive(),  T.hx(T.C_BG_PANEL2))
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Border(),         T.hx(M.VI_BRD, 0.35))
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(),           T.hx(T.C_TXT_PRI))
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_TextSelectedBg(), T.hx(VI_BG, 0.6))
end

function M.popInputStyle(ctx)
  reaper.ImGui_PopStyleColor(ctx, 6)
  reaper.ImGui_PopStyleVar(ctx,   2)
end


-- ── Popup / modal style ───────────────────────────────────────
function M.pushPopupStyle(ctx)
  reaper.ImGui_PushStyleVar(ctx,   reaper.ImGui_StyleVar_WindowRounding(),  6)
  reaper.ImGui_PushStyleVar(ctx,   reaper.ImGui_StyleVar_WindowPadding(),   12, 10)
  reaper.ImGui_PushStyleVar(ctx,   reaper.ImGui_StyleVar_WindowBorderSize(), 1)
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_PopupBg(),        T.hx(T.C_BG_PANEL))
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Border(),         T.hx(M.VI_BRD, 0.45))
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(),           T.hx(T.C_TXT_PRI))
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Header(),         T.hx(VI_BG,  0.65))
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_HeaderHovered(),  T.hx(VI_HOV, 0.42))
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_HeaderActive(),   T.hx(VI_HOV, 0.60))
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_CheckMark(),      T.hx(T.C_MRF_BASE))
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_FrameBg(),        T.hx(T.C_BG_PANEL2))
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_FrameBgHovered(), T.hx(VI_HOV, 0.38))
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_FrameBgActive(),  T.hx(VI_BG,  0.65))
end

function M.popPopupStyle(ctx)
  reaper.ImGui_PopStyleColor(ctx, 10)
  reaper.ImGui_PopStyleVar(ctx,   3)
end

-- ── Generic VI-palette select button row ─────────────────────
-- items    : [{ id, label [, get_label] [, draw_fn] [, on_click] [, tip] [, palette={bg,hov,brd}] }]
-- opts     : bh, gap, rounding, border, prefix, disabled, width
-- Returns new active_id.
function M.drawViButtonRow(ctx, dl, items, active_id, opts)
  local bh       = opts and opts.bh       or 26
  local gap      = opts and opts.gap      or 3
  local rounding = opts and opts.rounding or 4
  local border   = opts and opts.border   or 1.0
  local prefix   = opts and opts.prefix   or "##vbr"
  local disabled = opts and opts.disabled or false
  local width    = opts and opts.width

  local n   = #items
  local avw = width or select(1, reaper.ImGui_GetContentRegionAvail(ctx))
  local bw  = math.floor((avw - gap * (n - 1)) / n)
  local fh  = reaper.ImGui_GetTextLineHeight(ctx)
  local new_active = active_id

  reaper.ImGui_PushStyleVar(ctx, reaper.ImGui_StyleVar_FrameRounding(),   rounding)
  reaper.ImGui_PushStyleVar(ctx, reaper.ImGui_StyleVar_FrameBorderSize(), border)

  for i, item in ipairs(items) do
    local active = (active_id == item.id)
    local pal = item.palette
    if active then
      reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Button(),        T.hx(pal and pal.bg  or M.VI_BG))
      reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ButtonHovered(), T.hx(pal and pal.bg  or M.VI_BG))
      reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ButtonActive(),  T.hx(pal and pal.hov or M.VI_HOV))
      reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(),          T.hx(T.C_TXT_PRI))
      reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Border(),        T.hx(pal and pal.brd or M.VI_BRD))
    else
      reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Button(),        T.hx(T.C_BG_PANEL2))
      reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ButtonHovered(), T.hx(T.C_CFG_SEL))
      reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ButtonActive(),  T.hx(T.C_CFG_SEL))
      reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(),          T.hx(T.C_CFG_BASE))
      reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Border(),        T.hx(T.C_BORDER))
    end

    if reaper.ImGui_Button(ctx, prefix .. i, bw, bh) and not disabled then
      if item.on_click then item.on_click()
      else               new_active = item.id end
    end
    if item.tip then M.tooltip(ctx, prefix .. i, item.tip) end

    do
      local bx2, by2 = reaper.ImGui_GetItemRectMin(ctx)
      local bw2, bh2 = reaper.ImGui_GetItemRectSize(ctx)
      if item.draw_fn then
        item.draw_fn(dl, ctx, bx2, by2, bw2, bh2, active)
      else
        local text = (item.get_label and item.get_label()) or item.label or ""
        if text ~= "" then
          local tc = disabled                  and T.hx(T.C_DISABLED, 0.45)
                     or (active and T.hx(T.C_TXT_PRI) or T.hx(T.C_CFG_BASE, 0.85))
          local tw = reaper.ImGui_CalcTextSize(ctx, text)
          reaper.ImGui_DrawList_AddText(dl,
            math.floor(bx2 + (bw2 - tw) * 0.5),
            math.floor(by2 + (bh2 - fh) * 0.5), tc, text)
        end
      end
      if disabled then
        reaper.ImGui_DrawList_AddRectFilled(dl, bx2, by2, bx2+bw2, by2+bh2,
          T.hx(T.C_BG_MAIN, 0.58), rounding)
      end
    end

    reaper.ImGui_PopStyleColor(ctx, 5)
    if i < n then reaper.ImGui_SameLine(ctx, 0, gap) end
  end

  reaper.ImGui_PopStyleVar(ctx, 2)
  return new_active
end

-- ── Flat action button (hex palette) ─────────────────────────
-- pal = { bg, hov, txt, brd }  (hex strings). Returns clicked.
function M.actionButton(ctx, label, w, h, pal, disabled, rounding)
  pal = pal or { bg = T.C_BG_PANEL2, hov = T.C_CFG_SEL, txt = T.C_CFG_BASE, brd = T.C_BORDER }
  reaper.ImGui_PushStyleVar(ctx, reaper.ImGui_StyleVar_FrameRounding(),   rounding or 4)
  reaper.ImGui_PushStyleVar(ctx, reaper.ImGui_StyleVar_FrameBorderSize(), 1.0)
  local n = T.pushButtonHex(ctx, pal.bg, pal.hov, pal.txt, pal.brd or T.C_BORDER)
  if disabled then reaper.ImGui_BeginDisabled(ctx) end
  local clicked = reaper.ImGui_Button(ctx, label, w or 0, h or 0)
  if disabled then reaper.ImGui_EndDisabled(ctx) end
  reaper.ImGui_PopStyleColor(ctx, n)
  reaper.ImGui_PopStyleVar(ctx, 2)
  if disabled then
    local dl = reaper.ImGui_GetWindowDrawList(ctx)
    local bx, by = reaper.ImGui_GetItemRectMin(ctx)
    local bw, bh = reaper.ImGui_GetItemRectSize(ctx)
    reaper.ImGui_DrawList_AddRectFilled(dl, bx, by, bx+bw, by+bh, T.hx(T.C_BG_MAIN, 0.58), rounding or 4)
  end
  return clicked and not disabled
end

-- ── Tooltip with hover delay ─────────────────────────────────
local _tip_times  = {}
local TIP_DELAY   = 0.35
local TIP_FADE    = 0.15   -- fade-in after the delay (SLK_Randomizer addition, smoothstep)
M.tips_enabled    = true   -- false = no tooltip from M.tooltip / M.tooltipNow (SLK_Randomizer addition, 2026-10-27:
                           -- the "?" button of the title bar; the title bar's own tooltips are not gated)

-- Tooltip window with the theme colors, faded in over TIP_FADE after the delay.
local function showTip(ctx, text, shown_s)
  local k = math.min(1, math.max(0, shown_s / TIP_FADE))
  k = k * k * (3 - 2 * k)
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_PopupBg(), T.hx(T.C_BG_PANEL2))
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Border(),  T.hx(T.C_BORDER))
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(),    T.hx(T.C_CFG_BASE))
  -- after the colors (already made): StyleVar_Alpha fades them once, not twice
  if k < 1 then T.pushAlpha(ctx, k) end
  reaper.ImGui_SetTooltip(ctx, text)
  if k < 1 then T.popAlpha(ctx) end
  reaper.ImGui_PopStyleColor(ctx, 3)
end
function M.tooltip(ctx, id, text)
  if not M.tips_enabled then return end
  if reaper.ImGui_IsItemHovered(ctx) then
    if not _tip_times[id] then _tip_times[id] = reaper.time_precise() end
    local el = reaper.time_precise() - _tip_times[id]
    if el > TIP_DELAY then showTip(ctx, text, el - TIP_DELAY) end
  else
    _tip_times[id] = nil
  end
end

-- Same, but the caller already knows the target is hovered (e.g. an item
-- inside a child window, with the tooltip drawn after EndChild).
-- Call it every frame while hovered; pass nil/false to reset the delay.
function M.tooltipNow(ctx, id, text)
  if not text or not M.tips_enabled then _tip_times[id] = nil return end
  if not _tip_times[id] then _tip_times[id] = reaper.time_precise() end
  local el = reaper.time_precise() - _tip_times[id]
  if el > TIP_DELAY then showTip(ctx, text, el - TIP_DELAY) end
end

-- ── Icons (DrawList) ─────────────────────────────────────────
-- Pip layouts of the six faces, in fractions of the die side.
local DICE_FACES = {
  { {0.50,0.50} },
  { {0.25,0.25}, {0.75,0.75} },
  { {0.25,0.25}, {0.50,0.50}, {0.75,0.75} },
  { {0.25,0.25}, {0.75,0.25}, {0.25,0.75}, {0.75,0.75} },
  { {0.25,0.25}, {0.75,0.25}, {0.50,0.50}, {0.25,0.75}, {0.75,0.75} },
  { {0.25,0.25}, {0.75,0.25}, {0.25,0.50}, {0.75,0.50}, {0.25,0.75}, {0.75,0.75} },
}

-- Die rotated by `ang` (radians) around (cx, cy), side m, showing `face` (1..6).
local function drawDiceRotated(dl, cx, cy, m, col, fg, ang, face)
  local h  = m * 0.5
  local r  = m * 0.18
  local c  = h - r
  local ca, sa = math.cos(ang), math.sin(ang)
  local function rot(x, y) return cx + x * ca - y * sa, cy + x * sa + y * ca end
  -- rounded square as four arcs (screen y down: top-left → top-right → bottom-right → bottom-left)
  local corners = { { -c, -c, math.pi }, { c, -c, math.pi * 1.5 }, { c, c, 0 }, { -c, c, math.pi * 0.5 } }
  local function path()
    for _, k in ipairs(corners) do
      local x, y = rot(k[1], k[2])
      reaper.ImGui_DrawList_PathArcTo(dl, x, y, r, k[3] + ang, k[3] + ang + math.pi * 0.5, 4)
    end
  end
  path() ; reaper.ImGui_DrawList_PathFillConvex(dl, col)
  path() ; reaper.ImGui_DrawList_PathStroke(dl, fg, reaper.ImGui_DrawFlags_Closed(), 1.0)
  local dot = math.max(1, m * 0.10)
  for _, p in ipairs(DICE_FACES[face] or DICE_FACES[5]) do
    local x, y = rot((p[1] - 0.5) * m, (p[2] - 0.5) * m)
    reaper.ImGui_DrawList_AddCircleFilled(dl, x, y, dot, fg)
  end
end

-- Dice "roll" on click, for drawDiceIcon's `anim` argument; nil once over (or before t0).
-- o = { dur = s, turns = n (negative = counterclockwise), dx = px out and back (+ = right),
--       hop = px up and back, faces = { … } flicked through, slowing with the spin,
--       ease = "ramp" (speed jumps up over the first `attack` share, then falls in a
--       straight line to 0), "long" (speed ∝ 1 - k², stays high most of the way, still
--       turning on the way back) or ease-out quad by default,
--       roll = true: the angle follows the out-and-back move instead (`turns` on the way
--       out, back the other way on the return: a die rolling, never sliding) }.
-- Whole quarter turns end on the resting look.
-- Small dice: rotation only, slower than the big one but turning to the end like it
-- (a ¾ turn in 0.7 s with a ramp-down speed came before: it stopped too soon).
M.DICE_ROLL_SOFT = { dur = 1.0, turns = 1, ease = "long" }
-- MUTATE's DNA helix on click: one turn around its vertical axis (drawHelixIcon's phase).
M.HELIX_SPIN = { dur = 0.8, turns = 1, ease = "long" }
-- Big Randomize buttons (main RANDOMIZE, the chip menu's Randomize): to the right and back
-- (to the left it overflowed the frame) while spinning clockwise the whole time, still
-- turning on the way back; faces flick before landing back on 5. No hop: tilted 45° the
-- die nearly fills a 26 px button, a hop pushed its corner out of the frame.
-- 0.55 s, one turn (2026-10-09: 0.9 s was "too long", then two turns in 0.55 s spun too fast).
M.DICE_ROLL_BIG = { dur = 0.55, turns = 1, dx = 40, ease = "long", faces = { 3, 6, 2, 4, 1, 6, 2, 5 } }
M.DICE_ROLL_PAD = 6   -- px kept between the die's tilted corner and the label

-- Room for the move of a die drawn by drawDiceIcon in the box (ix, iw, ih) before a label
-- starting at lx: from the die's tilted right corner (half diagonal) to the label.
function M.diceRollRoom(ix, iw, ih, lx)
  local m = math.floor(math.min(iw, ih) * 0.68)
  return lx - M.DICE_ROLL_PAD - (ix + iw * 0.5 + m * 0.71)
end

-- room (optional): caps the move dx to that many px (M.diceRollRoom).
function M.diceRoll(t0, now, o, room)
  local k = (now - t0) / o.dur
  if k < 0 or k >= 1 then return nil end
  local e
  if o.ease == "ramp" then
    -- triangle speed profile (0 → peak at `attack` → 0 at the end), integrated
    local a = o.attack or 0.15
    e = k < a and k * k / a or 1 - (1 - k) ^ 2 / (1 - a)
  elseif o.ease == "long" then
    e = (3 * k - k ^ 3) / 2
  else
    e = 1 - (1 - k) ^ 2
  end
  local b = math.sin(math.pi * k)
  local f = o.faces
  return { ang  = (o.roll and b or e) * (o.turns or 1) * 2 * math.pi,
           dx   = math.min(o.dx or 0, math.max(0, room or math.huge)) * b,
           dy   = -(o.hop or 0) * b,
           face = f and f[math.min(#f, math.floor(e * #f) + 1)] or 5 }
end

-- fg (optional): color of the border and pips, white by default (ReaCurve API unchanged).
-- anim (optional, SLK_Randomizer): { ang = radians, face = 1..6, dx, dy = px } draws the
-- die rotated around its center, showing that face, shifted by dx / dy (M.diceRoll).
function M.drawDiceIcon(dl, bx, by, bw, bh, col, fg, anim)
  fg = fg or 0xFFFFFFFF
  if anim then
    local m = math.floor(math.min(bw, bh) * 0.68)
    drawDiceRotated(dl, bx + bw * 0.5 + (anim.dx or 0), by + bh * 0.5 + (anim.dy or 0), m, col, fg,
      anim.ang or 0, anim.face or 5)
    return
  end
  local m  = math.floor(math.min(bw, bh) * 0.68)
  local rx = math.floor(bx + (bw - m) * 0.5)
  local ry = math.floor(by + (bh - m) * 0.5)
  local r  = math.floor(m * 0.18)
  reaper.ImGui_DrawList_AddRectFilled(dl, rx, ry, rx+m, ry+m, col, r)
  reaper.ImGui_DrawList_AddRect(dl, rx, ry, rx+m, ry+m, fg, r, 0, 1.0)
  local dot = math.max(1, math.floor(m * 0.10))
  local function dot2(fx, fy)
    reaper.ImGui_DrawList_AddCircleFilled(dl, rx + math.floor(m*fx), ry + math.floor(m*fy), dot, fg)
  end
  dot2(0.25,0.25); dot2(0.75,0.25); dot2(0.50,0.50); dot2(0.25,0.75); dot2(0.75,0.75)
end

-- Padlock icon centered on (cx, cy), size s. locked=true → closed shackle.
function M.drawLockIcon(dl, cx, cy, s, col, locked)
  local bw, bh = s, s * 0.72
  local bx, by = cx - bw * 0.5, cy - bh * 0.5 + s * 0.2
  reaper.ImGui_DrawList_AddRectFilled(dl, bx, by, bx + bw, by + bh, col, 1.5)
  local r = s * 0.3
  if locked then
    reaper.ImGui_DrawList_PathArcTo(dl, cx, by, r, math.pi, math.pi * 2)
  else
    reaper.ImGui_DrawList_PathArcTo(dl, cx + r * 0.85, by, r, math.pi, math.pi * 2)
  end
  reaper.ImGui_DrawList_PathStroke(dl, col, 0, 1.6)
end

-- Rounded rectangle outline drawn with dashes (ImGui has no dashed stroke).
-- dash / gap in px along the perimeter; r = corner rounding.
function M.drawDashedRect(dl, x0, y0, x1, y1, col, r, thick, dash, gap)
  thick, dash, gap = thick or 1, dash or 3, gap or 2
  r = math.max(0, math.min(r or 0, (x1 - x0) * 0.5, (y1 - y0) * 0.5))
  local pts = {}
  local function arc(cx, cy, a0, a1)
    local n = (r > 0) and 6 or 0
    for i = 0, n do
      local a = a0 + (a1 - a0) * (n > 0 and i / n or 0)
      pts[#pts + 1] = { cx + math.cos(a) * r, cy + math.sin(a) * r }
    end
  end
  -- screen space (y down): left → top → right → bottom, clockwise
  arc(x0 + r, y0 + r, math.pi,       math.pi * 1.5)
  arc(x1 - r, y0 + r, math.pi * 1.5, math.pi * 2)
  arc(x1 - r, y1 - r, 0,             math.pi * 0.5)
  arc(x0 + r, y1 - r, math.pi * 0.5, math.pi)
  pts[#pts + 1] = pts[1]
  local on, left = true, dash
  for i = 1, #pts - 1 do
    local ax, ay, bx, by = pts[i][1], pts[i][2], pts[i + 1][1], pts[i + 1][2]
    local seg = math.sqrt((bx - ax) ^ 2 + (by - ay) ^ 2)
    local t = 0
    while seg - t > 1e-6 do
      local step = math.min(left, seg - t)
      if on then
        local f0, f1 = t / seg, (t + step) / seg
        reaper.ImGui_DrawList_AddLine(dl, ax + (bx - ax) * f0, ay + (by - ay) * f0,
                                          ax + (bx - ax) * f1, ay + (by - ay) * f1, col, thick)
      end
      t, left = t + step, left - step
      if left <= 1e-6 then on = not on ; left = on and dash or gap end
    end
  end
end

-- Diagonal hatch fill "///" inside a rectangle (clipped to it, inset by 1 px).
function M.drawHatch(dl, x0, y0, x1, y1, col, spacing, thick)
  spacing, thick = spacing or 5, thick or 1
  local h = y1 - y0
  reaper.ImGui_DrawList_PushClipRect(dl, x0 + 1, y0 + 1, x1 - 1, y1 - 1, true)
  local k = x0 - h
  while k < x1 do
    reaper.ImGui_DrawList_AddLine(dl, k, y1, k + h, y0, col, thick)
    k = k + spacing
  end
  reaper.ImGui_DrawList_PopClipRect(dl)
end

-- Snowflake icon centered on (cx, cy), size s: six arms with a small "V" on each.
function M.drawSnowflakeIcon(dl, cx, cy, s, col, thick)
  thick = thick or 1.2
  local r  = s * 0.5
  local br = r * 0.38            -- branch length
  local bp = r * 0.55            -- branch position along the arm
  for i = 0, 5 do
    local a  = i * math.pi / 3 + math.pi / 2
    local dx, dy = math.cos(a), -math.sin(a)
    reaper.ImGui_DrawList_AddLine(dl, cx, cy, cx + dx * r, cy + dy * r, col, thick)
    local px, py = cx + dx * bp, cy + dy * bp
    for _, side in ipairs({ -1, 1 }) do
      local b = a + side * math.pi / 4
      reaper.ImGui_DrawList_AddLine(dl, px, py, px + math.cos(b) * br, py - math.sin(b) * br, col, thick)
    end
  end
end

-- Funnel ("filter") icon centered on (cx, cy), size s: a filled cone over a short stem.
function M.drawFunnelIcon(dl, cx, cy, s, col)
  local hw  = s * 0.5            -- half width of the mouth
  local sw  = math.max(1, s * 0.13)  -- half width of the stem
  local y0  = math.floor(cy - s * 0.45 + 0.5)
  local ym  = y0 + s * 0.5
  local y1  = math.floor(cy + s * 0.45 + 0.5)
  reaper.ImGui_DrawList_PathLineTo(dl, cx - hw, y0)
  reaper.ImGui_DrawList_PathLineTo(dl, cx + hw, y0)
  reaper.ImGui_DrawList_PathLineTo(dl, cx + sw, ym)
  reaper.ImGui_DrawList_PathLineTo(dl, cx - sw, ym)
  reaper.ImGui_DrawList_PathFillConvex(dl, col)
  reaper.ImGui_DrawList_AddRectFilled(dl, cx - sw, ym - 0.5, cx + sw, y1, col)
end

-- DNA helix icon ("mutate") centered on (cx, cy), size s: two strands twisting once
-- around each other, a rung across each lobe; the strand behind is drawn dimmer.
-- phase (optional, radians): turns the helix around its vertical axis (the click spin);
-- a whole turn (2π) looks like the resting icon.
function M.drawHelixIcon(dl, cx, cy, s, col, thick, phase)
  thick, phase = thick or 1.5, phase or 0
  local hw, h = s * 0.34, s * 0.5
  col = math.floor(col)
  local back = (col & 0xFFFFFF00) | math.floor((col & 0xFF) * 0.45)
  -- rungs (behind the strands): span between the two strands at that height
  for _, f in ipairs({ 0.25, 0.75 }) do
    local y  = cy - h + f * 2 * h
    local dx = hw * 0.85 * math.sin(f * 2 * math.pi + phase)
    reaper.ImGui_DrawList_AddLine(dl, cx - dx, y, cx + dx, y, back, 1)
  end
  local N = 18
  local function pt(i, side)
    local f = i / N
    return cx + side * hw * math.sin(f * 2 * math.pi + phase), cy - h + f * 2 * h
  end
  -- depth of a strand = side · cos(θ + phase): > 0 in front (drawn last, full color)
  for pass = 1, 2 do
    for i = 0, N - 1 do
      local zc = math.cos((i + 0.5) / N * 2 * math.pi + phase)
      for _, side in ipairs({ 1, -1 }) do
        if (pass == 2) == (side * zc > 0) then
          local x0, y0 = pt(i, side)
          local x1, y1 = pt(i + 1, side)
          reaper.ImGui_DrawList_AddLine(dl, x0, y0, x1, y1, pass == 2 and col or back, thick)
        end
      end
    end
  end
end

-- Learn icon: dot with two concentric arcs (a "listening" ear).
function M.drawLearnIcon(dl, cx, cy, s, col)
  reaper.ImGui_DrawList_AddCircleFilled(dl, cx - s * 0.18, cy, s * 0.14, col)
  reaper.ImGui_DrawList_PathArcTo(dl, cx - s * 0.18, cy, s * 0.32, -math.pi * 0.3, math.pi * 0.3)
  reaper.ImGui_DrawList_PathStroke(dl, col, 0, 1.4)
  reaper.ImGui_DrawList_PathArcTo(dl, cx - s * 0.18, cy, s * 0.52, -math.pi * 0.3, math.pi * 0.3)
  reaper.ImGui_DrawList_PathStroke(dl, col, 0, 1.4)
end

-- Stepped-parameter glyph centered on (cx, cy), size s.
-- style "levels" (default): three filled bars of rising height (signal-bars look)
--       "stairs": outlined staircase · "lines": three horizontal lines (≡)
function M.drawStepsIcon(dl, cx, cy, s, col, style)
  if style == "lines" then
    local w = math.floor(s * 0.5)
    for i = -1, 1 do
      local y = math.floor(cy + i * s * 0.32) + 0.5
      reaper.ImGui_DrawList_AddLine(dl, cx - w, y, cx + w, y, col, 1.5)
    end
    return
  end
  if style == "stairs" then
    local dx, dy = s / 3, s / 3
    local x0, y0 = cx - s * 0.5, cy + s * 0.5
    reaper.ImGui_DrawList_PathLineTo(dl, x0, y0)
    for i = 1, 3 do
      reaper.ImGui_DrawList_PathLineTo(dl, x0 + dx * (i - 1), y0 - dy * i)
      reaper.ImGui_DrawList_PathLineTo(dl, x0 + dx * i,       y0 - dy * i)
    end
    reaper.ImGui_DrawList_PathStroke(dl, col, 0, 1.6)
    return
  end
  -- levels: 3 bars, pixel-aligned, bottom-aligned
  local bw  = math.max(2, math.floor(s * 0.22 + 0.5))
  local gap = math.max(1, math.floor(s * 0.14 + 0.5))
  local tot = bw * 3 + gap * 2
  local x   = math.floor(cx - tot * 0.5)
  local bot = math.floor(cy + s * 0.5)
  for i = 1, 3 do
    local h = math.floor(s * (0.25 + 0.375 * (i - 1)) + 0.5)
    reaper.ImGui_DrawList_AddRectFilled(dl, x, bot - h, x + bw, bot, col, 0)
    x = x + bw + gap
  end
end

-- Continuous-parameter glyph centered on (cx, cy), size s.
-- style "wave" (default): one smooth sine period · "ramp": smooth S-curve rising left to right.
function M.drawContinuousIcon(dl, cx, cy, s, col, style)
  local n, w, a = 14, s * 0.55, s * 0.32
  for i = 0, n do
    local t = i / n
    local y
    if style == "ramp" then y = cy + a - 2 * a * (t * t * (3 - 2 * t))
    else y = cy - a * math.sin(t * 2 * math.pi) end
    reaper.ImGui_DrawList_PathLineTo(dl, cx - w + 2 * w * t, y)
  end
  reaper.ImGui_DrawList_PathStroke(dl, col, 0, 1.6)
end

-- On/off glyph centered on (cx, cy), size s.
-- style "pill" (default): toggle switch, rounded outline + filled knob (on = knob right,
--       on == false = knob left) · "power": power symbol (open arc + bar)
function M.drawSwitchIcon(dl, cx, cy, s, col, style, on)
  if style == "power" then
    local r   = s * 0.42
    local cy2 = cy + s * 0.06
    local gap = math.pi * 0.28
    reaper.ImGui_DrawList_PathArcTo(dl, cx, cy2, r, -math.pi * 0.5 + gap, math.pi * 1.5 - gap)
    reaper.ImGui_DrawList_PathStroke(dl, col, 0, 1.6)
    reaper.ImGui_DrawList_AddLine(dl, cx, cy2 - r - s * 0.12, cx, cy2 - r * 0.1, col, 1.6)
    return
  end
  local w = math.floor(s * 1.5 + 0.5)
  local h = math.floor(s * 0.8 + 0.5)
  local x = math.floor(cx - w * 0.5)
  local y = math.floor(cy - h * 0.5)
  local r = h * 0.5
  reaper.ImGui_DrawList_AddRect(dl, x, y, x + w, y + h, col, r, 0, 1.0)
  local kx = (on == false) and (x + r) or (x + w - r)
  reaper.ImGui_DrawList_AddCircleFilled(dl, kx, y + r, r - 2, col)
end

-- Drawn width (px) of the glyph above for a parameter kind
-- ("continuous" | "stepped" | "toggle") at size s, with its style.
function M.kindGlyphWidth(kind, s, style)
  if kind == "toggle" then
    if style == "power" then return math.floor(s * 0.84 + 0.5) end
    return math.floor(s * 1.5 + 0.5)
  elseif kind == "stepped" then
    if style == "lines" then return 2 * math.floor(s * 0.5) end
    if style == "stairs" then return s end
    local bw  = math.max(2, math.floor(s * 0.22 + 0.5))
    local gap = math.max(1, math.floor(s * 0.14 + 0.5))
    return bw * 3 + gap * 2
  end
  return math.floor(s * 1.1 + 0.5)
end

-- Camera / snapshot icon.
function M.drawSnapIcon(dl, cx, cy, s, col)
  local w, h = s, s * 0.7
  local x, y = cx - w * 0.5, cy - h * 0.5 + s * 0.05
  reaper.ImGui_DrawList_AddRect(dl, x, y, x + w, y + h, col, 2, 0, 1.4)
  reaper.ImGui_DrawList_AddCircle(dl, cx, cy + s * 0.05, s * 0.2, col, 0, 1.4)
  reaper.ImGui_DrawList_AddRectFilled(dl, x + w * 0.3, y - s * 0.14, x + w * 0.7, y, col, 1)
end

return M
