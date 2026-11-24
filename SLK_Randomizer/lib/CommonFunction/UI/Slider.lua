-- ============================================================
--   CommonFunction/Slider.lua
--   Shared custom DrawList slider (morph-style).
--   Shared by: LFOPanel, RANDPanel, SCULPTPanel.
--
--   Usage:
--     local Slider = require("Slider")
--     local v = Slider.draw(ctx, id, label, value, v_min, v_max, fmt, w,
--                           disabled, is_int, default_val, opts)
--     -- opts = {
--     --   sld_h       = number,  -- slider height (default 24)
--     --   gap         = number,  -- margin between min/max labels and track (default 6)
--     --   alpha       = number,  -- DrawList alpha multiplier (default 1.0)
--     --   anchor_sx   = number,  -- if set, repositions cursor X before label
--     --   return_active = bool,  -- if true, returns (nv, act) instead of nv alone
--     -- }
--     local v = Slider.drawInt(ctx, id, label, value, v_min, v_max, w, disabled, default_val, opts)
--     local v = Slider.drawFloat(ctx, id, label, value, v_min, v_max, fmt, w, disabled, default_val, opts)
--     Slider.drawPair(ctx, avw, gap, fn_a, fn_b)
--     -- one-line variants (label left, thin rail, readout right), see below:
--     local lo, hi = Slider.drawRange(ctx, id, label, lo, hi, v_min, v_max, w, disabled, defaults, opts)
--     local v      = Slider.drawInline(ctx, id, label, value, v_min, v_max, w, disabled, default_val, opts)
-- ============================================================

local M = {}

local Theme = require("Theme")
local T     = Theme

-- ── Module-level state (shared across all tools via Lua cache) ───────────
-- Slider IDs must be globally unique (should include a tool prefix).
local _sld_reset      = {}
local _sld_editing    = {}
local _sld_edit_buf   = {}
local _sld_edit_frame = {}
local _sld_committed  = {}
local _sld_drag_start = {}

-- ── draw ─────────────────────────────────────────────────────
-- Returns new_val (with opts.return_active: new_val, is_active)
function M.draw(ctx, id, label, value, v_min, v_max, fmt, w, disabled, is_int, default_val, opts)
  opts = opts or {}

  local sld_h   = opts.sld_h   or 24
  local gap     = opts.gap     or 6
  local alpha   = opts.alpha   or 1.0
  local anc_sx  = opts.anchor_sx

  -- Alpha wrapper for DrawList colors
  local function hxa(col, a)
    return T.hx(col, (a or 1.0) * alpha)
  end

  local dl = reaper.ImGui_GetWindowDrawList(ctx)
  local fh = reaper.ImGui_GetTextLineHeight(ctx)

  -- X anchor function (LFO: aligned columns)
  local function pin()
    if anc_sx then
      local _, cy = reaper.ImGui_GetCursorScreenPos(ctx)
      reaper.ImGui_SetCursorScreenPos(ctx, anc_sx, cy)
    end
  end

  -- Title centered above the slider
  if label and label ~= "" then
    pin()
    local tw     = reaper.ImGui_CalcTextSize(ctx, label)
    local tx, ty = reaper.ImGui_GetCursorScreenPos(ctx)
    local tc = disabled and hxa(T.C_DISABLED) or hxa(T.C_TXT_PRI, 0.88)
    reaper.ImGui_DrawList_AddText(dl, tx + math.floor((w - tw) * 0.5), ty, tc, label)
    reaper.ImGui_Dummy(ctx, w, fh)
  end

  pin()

  -- Lateral min/max labels (opts.min_label / opts.max_label override the auto value)
  local min_str = opts.min_label or (is_int and tostring(math.floor(v_min))
                          or string.format(fmt or "%.2f", v_min))
  local max_str = opts.max_label or (is_int and tostring(math.floor(v_max))
                          or string.format(fmt or "%.2f", v_max))
  local min_w   = reaper.ImGui_CalcTextSize(ctx, min_str)
  local max_w   = reaper.ImGui_CalcTextSize(ctx, max_str)
  local mar_l   = min_w + gap
  local mar_r   = max_w + gap

  local sx_full, sy = reaper.ImGui_GetCursorScreenPos(ctx)
  local sld_w = math.max(20, w - mar_l - mar_r)
  local sx    = sx_full + mar_l

  -- Zone de hit
  if disabled then reaper.ImGui_BeginDisabled(ctx) end
  reaper.ImGui_InvisibleButton(ctx, "##sld_"..id, w, sld_h)
  local hovered = reaper.ImGui_IsItemHovered(ctx)
  local active  = reaper.ImGui_IsItemActive(ctx)
  if disabled then reaper.ImGui_EndDisabled(ctx) end

  -- Value committed from InputText previous frame
  local new_val = _sld_committed[id] or value
  _sld_committed[id] = nil

  if _sld_reset[id] then
    if not reaper.ImGui_IsMouseDown(ctx, 0) then _sld_reset[id] = nil end
  elseif hovered and not disabled and default_val ~= nil
      and reaper.ImGui_IsMouseDoubleClicked(ctx, 0) then
    new_val = default_val ; _sld_reset[id] = true
  elseif active and not disabled and not _sld_editing[id] then
    local mx, my = reaper.ImGui_GetMousePos(ctx)
    local ctrl   = reaper.ImGui_IsKeyDown(ctx, reaper.ImGui_Mod_Ctrl())
    local shift  = reaper.ImGui_IsKeyDown(ctx, reaper.ImGui_Mod_Shift())
    if ctrl then
      if not _sld_drag_start[id] or _sld_drag_start[id].mode ~= "ctrl" then
      _sld_drag_start[id] = {mode="ctrl", mx=mx, val=new_val}
    end
      local ds = _sld_drag_start[id]
      new_val = ds.val + ((mx - ds.mx) / sld_w * 0.05) * (v_max - v_min)
    elseif shift then
      if not _sld_drag_start[id] or _sld_drag_start[id].mode ~= "shift" then
  _sld_drag_start[id] = {mode="shift", my=my, val=new_val}
    end
      local ds = _sld_drag_start[id]
      new_val = ds.val + ((ds.my - my) / 150) * (v_max - v_min)
    else
      _sld_drag_start[id] = nil
      new_val = v_min + math.max(0, math.min(1, (mx - sx) / sld_w)) * (v_max - v_min)
    end
  elseif not active then
    _sld_drag_start[id] = nil
  end

  if is_int then new_val = math.floor(new_val + 0.5) end
  new_val = math.max(v_min, math.min(v_max, new_val))

  -- Dessin track + fill + grab
  local norm   = (v_max > v_min) and ((new_val - v_min) / (v_max - v_min)) or 0
  local gb     = 12
  local fill_x = sx + gb * 0.5 + norm * (sld_w - gb)
  local trk_h  = active and 10 or (hovered and 8 or 6)
  local trk_y  = sy + math.floor((sld_h - trk_h) * 0.5)

  local grab_col = disabled and hxa(T.C_DISABLED)
    or (active  and hxa(T.C_MORPH_GRAB_HV)
    or (hovered and hxa(T.C_MORPH_GRAB, 0.95)
    or               hxa(T.C_MORPH_GRAB, 0.80)))

  reaper.ImGui_DrawList_AddRectFilled(dl, sx, trk_y, sx+sld_w, trk_y+trk_h,
    disabled and hxa(T.C_BG_MAIN) or hxa(T.C_SLD_TRK), 4)
  if not disabled then
    local fa = active and 0.75 or (hovered and 0.68 or 0.55)
    reaper.ImGui_DrawList_AddRectFilled(dl, sx, trk_y, fill_x, trk_y+trk_h,
      hxa(T.C_MRF_SEL, fa), 4)
    local gw  = active and 16 or 14
    local gx1 = math.max(sx,       fill_x - gw * 0.5)
    local gx2 = math.min(sx+sld_w, fill_x + gw * 0.5)
    reaper.ImGui_DrawList_AddRectFilled(dl, gx1, sy+4, gx2, sy+sld_h-4, grab_col, 3)
  end

  local ba  = disabled and 0.18 or (active and 0.90 or (hovered and 0.65 or 0.40))
  reaper.ImGui_DrawList_AddRect(dl, sx, sy, sx+sld_w, sy+sld_h,
    disabled and hxa(T.C_BORDER, ba) or hxa(T.C_MORPH_GRAB, ba), 4, 0, 1.5)

  -- Min/max labels vertically centered
  local cy = sy + (sld_h - fh) * 0.5
  local sc = disabled and hxa(T.C_DISABLED, 0.50) or hxa(T.C_CFG_BASE, 0.90)
  reaper.ImGui_DrawList_AddText(dl, sx_full + math.floor((mar_l - min_w) * 0.5), cy, sc, min_str)
  reaper.ImGui_DrawList_AddText(dl, sx + sld_w + math.floor((mar_r - max_w) * 0.5), cy, sc, max_str)

  -- Value centered below track: double-click → inline InputText (no extra space added)
  -- opts.display_fn(raw_int) overrides the displayed value string
  local val_str = (opts.display_fn and opts.display_fn(math.floor(new_val + 0.5)))
               or (is_int and tostring(math.floor(new_val + 0.5))
                          or string.format(fmt or "%.2f", new_val))
  local vw    = reaper.ImGui_CalcTextSize(ctx, val_str)
  local val_x = sx + (sld_w - vw) * 0.5
  local val_y = sy + sld_h + 1
  local end_y = val_y + fh - 2

  if _sld_editing[id] then
    reaper.ImGui_SetCursorScreenPos(ctx, val_x - 5, val_y - 2)
    reaper.ImGui_SetNextItemWidth(ctx, vw + 10)
    if _sld_edit_buf[id] == nil then _sld_edit_buf[id] = val_str end
    _sld_edit_frame[id] = (_sld_edit_frame[id] or 0) + 1
    if _sld_edit_frame[id] == 1 then reaper.ImGui_SetKeyboardFocusHere(ctx) end

    local changed2, buf2 = reaper.ImGui_InputText(ctx, "##ed_"..id, _sld_edit_buf[id])
    if changed2 then _sld_edit_buf[id] = buf2 end

    local enter = reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_Enter(), false)
              or  reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_KeypadEnter(), false)
    local clicked_outside = reaper.ImGui_IsMouseClicked(ctx, 0)
                        and not reaper.ImGui_IsItemHovered(ctx)
                        and _sld_edit_frame[id] > 2
    if reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_Escape(), false) then
      _sld_editing[id] = nil ; _sld_edit_buf[id] = nil ; _sld_edit_frame[id] = nil
    elseif enter or clicked_outside then
      local p = tonumber(_sld_edit_buf[id])
      if p then
        new_val = math.max(v_min, math.min(v_max, p))
        if is_int then new_val = math.floor(new_val + 0.5) end
        _sld_committed[id] = new_val
      end
      _sld_editing[id] = nil ; _sld_edit_buf[id] = nil ; _sld_edit_frame[id] = nil
    end
    -- Reposition cursor below the widget; Dummy(0,0) registers the position
    -- so BeginGroup/EndGroup can correctly track extended boundaries.
    reaper.ImGui_SetCursorScreenPos(ctx, sx_full, end_y)
    reaper.ImGui_Dummy(ctx, 0, 0)
  else
    local vc = disabled and hxa(T.C_DISABLED, 0.55)
            or hxa(T.C_TXT_PRI, active and 1.0 or 0.82)
    reaper.ImGui_DrawList_AddRectFilled(dl,
      val_x - 3, val_y, val_x + vw + 3, val_y + fh + 1,
      hxa(T.C_BG_MAIN, 0.75), 2)
    reaper.ImGui_DrawList_AddText(dl, val_x, val_y + 1, vc, val_str)
    -- InvisibleButton bottom = val_y + (fh-2) = end_y → no phantom height tracked
    reaper.ImGui_SetCursorScreenPos(ctx, val_x - 10, val_y)
    reaper.ImGui_InvisibleButton(ctx, "##vclick_"..id, vw + 20, fh - 2)
    if not disabled and reaper.ImGui_IsItemHovered(ctx)
        and reaper.ImGui_IsMouseDoubleClicked(ctx, 0) then
      _sld_editing[id] = true ; _sld_edit_buf[id] = val_str ; _sld_edit_frame[id] = 0
    end
    -- Dummy(0,0) registers the final cursor position so groups track boundaries correctly.
    reaper.ImGui_SetCursorScreenPos(ctx, sx_full, end_y)
    reaper.ImGui_Dummy(ctx, 0, 0)
  end

  if opts.return_active then return new_val, active end
  return new_val
end

-- ── Raccourcis ──────────────────────────────────────────────────

function M.drawInt(ctx, id, label, value, v_min, v_max, w, disabled, default_val, opts)
  local v = M.draw(ctx, id, label, value, v_min, v_max, nil, w, disabled, true, default_val, opts)
  if type(v) == "number" then return math.floor(v + 0.5) end
  return math.floor(v + 0.5)  -- return_active not supported for drawInt (use draw directly)
end

function M.drawFloat(ctx, id, label, value, v_min, v_max, fmt, w, disabled, default_val, opts)
  return M.draw(ctx, id, label, value, v_min, v_max, fmt, w, disabled, false, default_val, opts)
end

-- ── drawRange ───────────────────────────────────────────────────
-- Compact two-handle range selector, one text line high:
--   LABEL  |──[██████]────|  lo – hi
-- A thin rail with two tick handles (not a fader), the span between them
-- filled, end marks at both limits, the readout at the right.
--   local lo, hi = Slider.drawRange(ctx, id, label, lo, hi, v_min, v_max, w,
--                                   disabled, defaults, opts)
--   defaults = { lo, hi } restored by a double-click on the rail (nil = none)
--   opts: h (row height, default text height + 4), alpha, anchor_sx,
--         label_w (left column), readout_w (right column),
--         display_fn(lo, hi) -> string, min_span (default 0: handles may meet),
--         thick (default 1: scale of the rail thickness and handle size),
--         handle (default = thick: scale of the handle and end mark height only),
--         col (hex, optional: hue of the span and the handles instead of the
--         theme's; SLK_Randomizer addition, a chip's own value is drawn orange),
--         grab (px, optional, SLK_Randomizer: precise handle grab, see below)
-- Drag a handle to move it, drag the span between them to move both (span
-- kept), Ctrl = fine drag. Integer values. Returns new_lo, new_hi.
local _rng_drag  = {}
local _rng_reset = {}

-- Shared by drawRange / drawInline: label column (left), readout column
-- (right), rail between them. Returns sx (rail x), rail_w.
local function lineColumns(ctx, dl, label, w, opts, disabled, hxa, sx0, ty, readout_sample)
  local lab_w = 0
  if label and label ~= "" then
    lab_w = opts.label_w or (reaper.ImGui_CalcTextSize(ctx, label) + 10)
    reaper.ImGui_DrawList_AddText(dl, sx0, ty, disabled and hxa(T.C_DISABLED) or hxa(T.C_TXT_PRI, 0.88), label)
  end
  local ro_w = opts.readout_w or (reaper.ImGui_CalcTextSize(ctx, readout_sample) + 10)
  return sx0 + lab_w, math.max(20, w - lab_w - ro_w)
end

-- Thin rail with an end mark at both limits (k = opts.thick, size scale;
-- kh = opts.handle, height scale of the end marks, default k).
local function drawRail(dl, hxa, sx, rail_w, pad, cy, rt, disabled, k, kh)
  k = k or 1
  kh = kh or k
  reaper.ImGui_DrawList_AddRectFilled(dl, sx + pad, cy - rt, sx + rail_w - pad, cy + rt,
    disabled and hxa(T.C_BG_MAIN) or hxa(T.C_SLD_TRK), rt)
  local mc = disabled and hxa(T.C_DISABLED, 0.35) or hxa(T.C_CFG_BASE, 0.45)
  reaper.ImGui_DrawList_AddLine(dl, sx + pad, cy - 4 * kh, sx + pad, cy + 4 * kh, mc, 1)
  reaper.ImGui_DrawList_AddLine(dl, sx + rail_w - pad, cy - 4 * kh, sx + rail_w - pad, cy + 4 * kh, mc, 1)
end

-- Filled part of the rail (x1..x2) and the tick handles at `xs`
-- (kh = height scale of the handles, default k; col = hue of the span and the
-- handles instead of the theme's, SLK_Randomizer addition 2026-10-13: a slider
-- whose value is a chip's own one is drawn in the "own setting" orange).
-- hot (SLK_Randomizer, opts.grab only): nil = everything lit together (ReaCurve);
-- otherwise the part under the mouse or dragged: tick index, "band" or false.
local function drawSpanAndTicks(dl, hxa, x1, x2, xs, cy, rt, active, hovered, disabled, k, kh, col, hot)
  k = k or 1
  kh = kh or k
  if disabled then
    for _, gx in ipairs(xs) do
      reaper.ImGui_DrawList_AddRectFilled(dl, gx - k, cy - 5 * kh, gx + k, cy + 5 * kh, hxa(T.C_DISABLED, 0.5), 1)
    end
    return
  end
  local fa
  if hot == nil then fa = active and 0.95 or (hovered and 0.85 or 0.70)
  elseif hot == "band" then fa = active and 0.95 or 0.88
  else fa = (active or hovered) and 0.78 or 0.70 end
  if x2 > x1 then
    reaper.ImGui_DrawList_AddRectFilled(dl, x1, cy - rt, x2, cy + rt, hxa(col or T.C_MRF_SEL, fa), rt)
  end
  for i, gx in ipairs(xs) do
    local on, lit = active, hovered
    if hot ~= nil then on, lit = (hot == i), (hot == "band") end
    local hw = (on and 2 or 1.5) * k     -- half handle width
    local hh = (on and 7 or 6) * kh      -- half handle height
    local hc
    if col then hc = hxa(col, (on or lit) and 1.0 or 0.9)
    else hc = on and hxa(T.C_MORPH_GRAB_HV) or hxa(T.C_MORPH_GRAB, lit and 1.0 or 0.85) end
    reaper.ImGui_DrawList_AddRectFilled(dl, gx - hw, cy - hh, gx + hw, cy + hh, hc, 1)
  end
end

function M.drawRange(ctx, id, label, lo, hi, v_min, v_max, w, disabled, defaults, opts)
  opts = opts or {}
  local alpha    = opts.alpha or 1.0
  local span_min = opts.min_span or 0
  local function hxa(col, a) return T.hx(col, (a or 1.0) * alpha) end
  local dl = reaper.ImGui_GetWindowDrawList(ctx)
  local fh = reaper.ImGui_GetTextLineHeight(ctx)
  local h  = opts.h or (fh + 4)
  if opts.anchor_sx then
    local _, cy0 = reaper.ImGui_GetCursorScreenPos(ctx)
    reaper.ImGui_SetCursorScreenPos(ctx, opts.anchor_sx, cy0)
  end
  local sx0, sy = reaper.ImGui_GetCursorScreenPos(ctx)
  local cy = sy + h * 0.5
  local ty = sy + (h - fh) * 0.5
  local function fmt(a, b) return (opts.display_fn and opts.display_fn(a, b)) or (a .. " – " .. b) end

  -- label column (left), readout column (right), rail between them
  local sx, rail_w = lineColumns(ctx, dl, label, w, opts, disabled, hxa, sx0, ty, fmt(v_max, v_max))
  local k      = opts.thick or 1
  local pad    = math.floor(4 * k)
  local range  = math.max(1e-9, v_max - v_min)
  local inner  = rail_w - 2 * pad
  local function toX(v) return sx + pad + ((v - v_min) / range) * inner end
  local function toV(x) return v_min + math.max(0, math.min(1, (x - sx - pad) / inner)) * range end

  -- opts.grab (SLK_Randomizer, 2026-11-12: missed handles): reach of a handle in px.
  -- A handle wins over the band (inside the band it keeps up to a third of it, so a
  -- band stays movable by its middle), is grabbed where it is (no jump under the
  -- mouse), the part under the mouse is lit with its own cursor (handle = <->,
  -- band = move), and the hit zone reaches past both end marks. nil = ReaCurve.
  local G   = opts.grab
  local ext = G and math.max(0, G - pad) or 0
  -- precise pick: "lo" / "hi" / "band" + offset handle - mouse, nil = empty rail
  local function pick(mx)
    local xl, xh = toX(lo), toX(hi)
    local inl = math.min(G, (xh - xl) / 3)
    if mx >= xl - G and mx <= xl + inl and not (xl == xh and mx > xl) then return "lo", xl - mx end
    if mx >= xh - inl and mx <= xh + G then return "hi", xh - mx end
    if mx > xl and mx < xh then return "band", 0 end
    return nil, 0
  end

  -- hit zone over the rail only
  reaper.ImGui_SetCursorScreenPos(ctx, sx - ext, sy)
  if disabled then reaper.ImGui_BeginDisabled(ctx) end
  reaper.ImGui_InvisibleButton(ctx, "##rng_" .. id, rail_w + 2 * ext, h)
  local hovered = reaper.ImGui_IsItemHovered(ctx)
  local active  = reaper.ImGui_IsItemActive(ctx)
  local pressed = reaper.ImGui_IsItemActivated(ctx)
  if disabled then reaper.ImGui_EndDisabled(ctx) end

  local new_lo, new_hi = lo, hi
  local ds = _rng_drag[id]
  if _rng_reset[id] then
    if not reaper.ImGui_IsMouseDown(ctx, 0) then _rng_reset[id] = nil end
  elseif hovered and not disabled and defaults and reaper.ImGui_IsMouseDoubleClicked(ctx, 0) then
    new_lo, new_hi = defaults[1], defaults[2]
    if opts.on_default then opts.on_default() end    -- optional (SLK_Randomizer): tells the caller it was a reset
    _rng_reset[id] = true ; _rng_drag[id] = nil
  elseif active and not disabled then
    local mx   = reaper.ImGui_GetMousePos(ctx)
    local ctrl = reaper.ImGui_IsKeyDown(ctx, reaper.ImGui_Mod_Ctrl())
    if pressed or not ds then
      local which, off = nil, 0
      if G then
        -- precise: the part under the mouse; on the empty rail the handle on that side jumps there
        which, off = pick(mx)
        if not which then which, off = (mx < toX(lo)) and "lo" or "hi", 0 end
      else
        -- what was grabbed: a handle within reach (overlapping handles: left side
        -- = lo, right side = hi), the span between them, or the nearest handle
        local xl, xh = toX(lo), toX(hi)
        local dlo, dhi = math.abs(mx - xl), math.abs(mx - xh)
        if dlo <= 6 and dhi <= 6 and xl == xh then which = (mx < xl) and "lo" or "hi"
        elseif dlo <= 6 and dlo <= dhi then which = "lo"
        elseif dhi <= 6 then which = "hi"
        elseif mx > xl and mx < xh then which = "band"
        else which = (dlo < dhi) and "lo" or "hi" end
      end
      ds = { which = which, mx = mx, lo = lo, hi = hi, fine = ctrl, off = off }
      _rng_drag[id] = ds
    elseif ds.fine ~= ctrl then
      -- Ctrl pressed or released mid-drag: re-anchor so nothing jumps
      ds.mx, ds.lo, ds.hi, ds.fine = mx, lo, hi, ctrl
      if G then ds.off = ((ds.which == "lo") and toX(lo) or toX(hi)) - mx end
    end
    local d = (mx - ds.mx) / inner * range * (ctrl and 0.05 or 1)
    if ds.which == "band" then
      d = math.max(v_min - ds.lo, math.min(v_max - ds.hi, d))   -- keep the whole span inside
      new_lo, new_hi = ds.lo + d, ds.hi + d
    elseif ds.which == "lo" then
      new_lo = ctrl and (ds.lo + d) or toV(mx + ds.off)
    else
      new_hi = ctrl and (ds.hi + d) or toV(mx + ds.off)
    end
  elseif not active then
    _rng_drag[id] = nil
  end

  -- precise: part under the mouse (or dragged), lit and given its cursor
  local hot = nil
  if G then
    hot = false
    if not disabled then
      local part
      if active and _rng_drag[id] then part = _rng_drag[id].which
      elseif hovered then part = pick((reaper.ImGui_GetMousePos(ctx))) end
      if part == "lo" or part == "hi" then
        hot = (part == "lo") and 1 or 2
        reaper.ImGui_SetMouseCursor(ctx, reaper.ImGui_MouseCursor_ResizeEW())
      elseif part == "band" then
        hot = "band"
        reaper.ImGui_SetMouseCursor(ctx, reaper.ImGui_MouseCursor_ResizeAll())
      end
    end
  end

  new_lo = math.floor(math.max(v_min, math.min(v_max, new_lo)) + 0.5)
  new_hi = math.floor(math.max(v_min, math.min(v_max, new_hi)) + 0.5)
  if new_lo > new_hi - span_min then
    if ds and ds.which == "hi" then new_hi = math.min(v_max, new_lo + span_min)
    else new_lo = math.max(v_min, new_hi - span_min) end
  end

  -- rail, end marks, span, two tick handles
  local xl, xh = toX(new_lo), toX(new_hi)
  local rt     = ((active or hovered) and 2 or 1.5) * k    -- half rail thickness
  drawRail(dl, hxa, sx, rail_w, pad, cy, rt, disabled, k, opts.handle)
  drawSpanAndTicks(dl, hxa, xl, xh, { xl, xh }, cy, rt, active, hovered, disabled, k, opts.handle, opts.col, hot)

  -- readout at the right
  local vc = disabled and hxa(T.C_DISABLED, 0.55) or hxa(T.C_TXT_PRI, active and 1.0 or 0.82)
  reaper.ImGui_DrawList_AddText(dl, sx + rail_w + 8, ty, vc, fmt(new_lo, new_hi))

  reaper.ImGui_SetCursorScreenPos(ctx, sx0, sy + h)
  reaper.ImGui_Dummy(ctx, 0, 0)
  return new_lo, new_hi
end

-- ── drawInline ──────────────────────────────────────────────────
-- One-value counterpart of drawRange, same look and same row height:
--   LABEL  |████●────────|  value
-- Integer values. Drag the handle (or press anywhere on the rail), Ctrl =
-- fine drag, double-click on the rail = default_val (nil = none).
--   local v = Slider.drawInline(ctx, id, label, value, v_min, v_max, w,
--                               disabled, default_val, opts)
--   opts: h, alpha, anchor_sx, label_w, readout_w, thick, handle, col, grab (as drawRange),
--         display_fn(v) -> string, fill (default true: rail filled from the
--         left limit to the handle), return_active
local _inl_drag  = {}
local _inl_reset = {}

function M.drawInline(ctx, id, label, value, v_min, v_max, w, disabled, default_val, opts)
  opts = opts or {}
  local alpha = opts.alpha or 1.0
  local function hxa(col, a) return T.hx(col, (a or 1.0) * alpha) end
  local dl = reaper.ImGui_GetWindowDrawList(ctx)
  local fh = reaper.ImGui_GetTextLineHeight(ctx)
  local h  = opts.h or (fh + 4)
  if opts.anchor_sx then
    local _, cy0 = reaper.ImGui_GetCursorScreenPos(ctx)
    reaper.ImGui_SetCursorScreenPos(ctx, opts.anchor_sx, cy0)
  end
  local sx0, sy = reaper.ImGui_GetCursorScreenPos(ctx)
  local cy = sy + h * 0.5
  local ty = sy + (h - fh) * 0.5
  local function fmt(v) return (opts.display_fn and opts.display_fn(v)) or tostring(v) end

  local sx, rail_w = lineColumns(ctx, dl, label, w, opts, disabled, hxa, sx0, ty, fmt(v_max))
  local k     = opts.thick or 1
  local pad   = math.floor(4 * k)
  local range = math.max(1e-9, v_max - v_min)
  local inner = rail_w - 2 * pad
  local function toX(v) return sx + pad + ((v - v_min) / range) * inner end
  local function toV(x) return v_min + math.max(0, math.min(1, (x - sx - pad) / inner)) * range end

  -- opts.grab (SLK_Randomizer, 2026-11-12, as drawRange): within that many px of the
  -- handle it is grabbed where it is (no jump), lit, <-> cursor; elsewhere a press
  -- still sets the value under the mouse. nil = ReaCurve.
  local G   = opts.grab
  local ext = G and math.max(0, G - pad) or 0

  -- hit zone over the rail only
  reaper.ImGui_SetCursorScreenPos(ctx, sx - ext, sy)
  if disabled then reaper.ImGui_BeginDisabled(ctx) end
  reaper.ImGui_InvisibleButton(ctx, "##inl_" .. id, rail_w + 2 * ext, h)
  local hovered = reaper.ImGui_IsItemHovered(ctx)
  local active  = reaper.ImGui_IsItemActive(ctx)
  local pressed = reaper.ImGui_IsItemActivated(ctx)
  if disabled then reaper.ImGui_EndDisabled(ctx) end

  local new_val = value
  local ds = _inl_drag[id]
  if _inl_reset[id] then
    if not reaper.ImGui_IsMouseDown(ctx, 0) then _inl_reset[id] = nil end
  elseif hovered and not disabled and default_val ~= nil and reaper.ImGui_IsMouseDoubleClicked(ctx, 0) then
    new_val = default_val
    if opts.on_default then opts.on_default() end    -- optional (SLK_Randomizer): tells the caller it was a reset
    _inl_reset[id] = true ; _inl_drag[id] = nil
  elseif active and not disabled then
    local mx   = reaper.ImGui_GetMousePos(ctx)
    local ctrl = reaper.ImGui_IsKeyDown(ctx, reaper.ImGui_Mod_Ctrl())
    if pressed or not ds then
      local off = 0
      if G and math.abs(mx - toX(value)) <= G then off = toX(value) - mx end
      ds = { mx = mx, val = value, fine = ctrl, off = off }
      _inl_drag[id] = ds
    elseif ds.fine ~= ctrl then
      -- Ctrl pressed or released mid-drag: re-anchor so nothing jumps
      ds.mx, ds.val, ds.fine = mx, value, ctrl
      if G then ds.off = toX(value) - mx end
    end
    if ctrl then
      new_val = ds.val + (mx - ds.mx) / inner * range * 0.05
    else
      new_val = toV(mx + ds.off)
    end
  elseif not active then
    _inl_drag[id] = nil
  end
  new_val = math.floor(math.max(v_min, math.min(v_max, new_val)) + 0.5)

  -- rail, end marks, fill from the left limit, one tick handle
  local xv = toX(new_val)
  -- precise: the handle is lit (and <-> cursor) while dragged or within reach of the mouse
  local hot = nil
  if G then
    hot = false
    if not disabled and (active or (hovered and math.abs(reaper.ImGui_GetMousePos(ctx) - xv) <= G)) then
      hot = 1
      reaper.ImGui_SetMouseCursor(ctx, reaper.ImGui_MouseCursor_ResizeEW())
    end
  end
  local rt = ((active or hovered) and 2 or 1.5) * k
  drawRail(dl, hxa, sx, rail_w, pad, cy, rt, disabled, k, opts.handle)
  local x1 = (opts.fill ~= false) and (sx + pad) or xv
  drawSpanAndTicks(dl, hxa, x1, xv, { xv }, cy, rt, active, hovered, disabled, k, opts.handle, opts.col, hot)

  -- readout at the right
  local vc = disabled and hxa(T.C_DISABLED, 0.55) or hxa(T.C_TXT_PRI, active and 1.0 or 0.82)
  reaper.ImGui_DrawList_AddText(dl, sx + rail_w + 8, ty, vc, fmt(new_val))

  reaper.ImGui_SetCursorScreenPos(ctx, sx0, sy + h)
  reaper.ImGui_Dummy(ctx, 0, 0)
  if opts.return_active then return new_val, active end
  return new_val
end

-- ── drawPair ────────────────────────────────────────────────────
-- Place two sliders side by side while managing the cursor manually.
-- fn_a(w, anchor_sx) / fn_b(w, anchor_sx) receive the width and X anchor.
function M.drawPair(ctx, avw, gap, fn_a, fn_b)
  gap = gap or 4
  local half    = math.floor((avw - gap) / 2)
  local sx, sy  = reaper.ImGui_GetCursorScreenPos(ctx)
  local col2_sx = sx + half + gap

  fn_a(half, nil)
  local _, sy_a = reaper.ImGui_GetCursorScreenPos(ctx)

  reaper.ImGui_SetCursorScreenPos(ctx, col2_sx, sy)
  fn_b(half, col2_sx)
  local _, sy_b = reaper.ImGui_GetCursorScreenPos(ctx)

  -- Dummy(0,0) registers the final position so any enclosing group tracks the full height.
  reaper.ImGui_SetCursorScreenPos(ctx, sx, math.max(sy_a, sy_b))
  reaper.ImGui_Dummy(ctx, 0, 0)
end

return M
