-- ============================================================
--   FXRSummary.lua
--   The table view of the PARAMETERS section (one row per chip). Born on 2026-10-09 as a separate
--   "Allowed parameters" window (one row per ALLOW chip, from the chip_visual mockup), extended to
--   every chip on 2026-10-13 evening, and moved INTO the main window on 2026-10-16 (user: "a button
--   to switch IN THE SAME MAIN WINDOW between the chip view and the table view", validated on a
--   mockup): chips and table are two views of the same model, same rules, same selection, same undo.
--   FXRParamChips draws the switch (chips | table) at the start of its toolbar row and, in the table
--   view, calls M.drawEmbedded(ctx, w, h) in place of the two zones (same top, same bottom).
--   Find, Show (type glyphs) and Sort are the toolbar's, for both views.
--   First row (drawHead): the header of a zone of the chips view, transposed (2026-10-16): the same widgets
--   (FXRParamChips.hdr), order, sizes and rules, in the same band: the view tabs all · ALLOW · BLOCK (in the zone
--   colors), the count, the select group, freeze (N) / unfreeze (N) / unfreeze all (N), the dice
--   randomize (n) (not in BLOCK). Then the rows:
--     ALLOW  a check box: checked = the parameter is in ALLOW; click = move it to
--            the other zone (with the whole selection when the row is selected)
--     PARAMETER  type glyph + name (snowflake when frozen; dimmed on a BLOCK row,
--            as a BLOCK chip is grey)
--     VALUE  ALLOW rows: the parameter now, editable (slider by type, on/off = a
--            lime switch), written live, one undo point at the release, as the
--            VALUE of the chip menu. BLOCK rows: the plugin's text only.
--     RANGE / WIDTH  ALLOW rows: as they apply to the parameter (its own, else the
--            global ones); dragging gives the chip its own value on that axis only (the
--            axes are independent, 2026-10-16), the own slider turning orange
--            (S.customDiff); double-click = that axis follows the global again. On a selected
--            row they apply to every selected chip that is not frozen (as the menu).
--            BLOCK rows: empty.
--   The global RANGE / WIDTH sliders, UNDO / REDO, RANDOMIZE / MUTATE, the Find field, the Sort
--   combo and the type tabs of the old window are the panel's own now (ROLL section, toolbar row).
--   Smooth changes (2026-10-16, user: "a smooth transition rather than an abrupt click"): a change of the view tabs
--   dissolves the rows (the header row stays), applies, fades the new ones in (_pend, viewFader); so does a
--   change of Show (the toolbar's type tabs: FXRParamChips.showAlpha); a row that changes zone cross-fades
--   in place (box, name, editors: rowFader "al"), a row that left the list collapses where it stood
--   (_ghost), a row that arrived fades in (_arrive).
--   The rows a roll moved flash white, amber for the ones picked but stuck (the chips'
--   flash, S.last_roll). Click a name = select its chip alone (a lone selected row
--   clicked again is deselected), Shift = add / remove, rectangle from a name or from
--   the empty space under the rows (Shift at the start = add). Esc clears and Ctrl+F is the panel's;
--   Ctrl+A (M.selectAll, called by the panel) = every listed row. Rows out of
--   view are laid out only (a plugin can have 900 chips). Fixed column widths.
--   Talks to FXRState only (+ drawing helpers and the zone header's widgets of FXRParamChips).
-- ============================================================

local M = {}
local S        = require("FXRState")
local T        = require("Theme")
local Widgets  = require("Widgets")
local Slider   = require("Slider")
local Anim     = require("Anim")

M.view = "all"             -- "all" | "allow" | "block": the rows listed (the view tabs); session memory

local PAD_X, PAD_Y = 8, 6      -- window padding of the table's frame
-- Row layout (2026-10-27, option T2 of the mockup; user: "the value & range & width text take way
-- too much room compared to the slider. parameter name truncated. allow column takes way too much width";
-- then "let's center the value text under the slider"): every slider fills its cell, in a RAIL_H band at the top
-- of the row, its readout centered UNDER it on a text line (as a chip: the name above, the bar below). The
-- row is RAIL_H + a text line (31 px; 24 before, with the readout at the right of a shortened rail). The
-- ALLOW column is the box alone (CHECK_W 24, was 40, the word in the header's tooltip), the PARAMETER
-- column gets NAME_MIN px before the sliders share the rest. Short readouts: "0–100", "100%".
local RAIL_H    = 18       -- band of the slider at the top of a row (rail + handles)
local ROW_PAD   = 0        -- row height = RAIL_H + text line + this
local NAME_MIN  = 150      -- px the PARAMETER column gets before the sliders share the rest
local THICK     = 1.6      -- slider rail / handle scale (Slider opts.thick)
local HANDLE    = 1.0      -- handle height scale (Slider opts.handle)
local NOTCH_W, NOTCH_H, NOTCH_GAP = 2, 2, 4   -- stepped VALUE notches
local GLYPH_S   = 10       -- type glyph size (as on the chips)
local GLYPH_COL_W = 20     -- glyph slot before the name
local FREEZE_TXT_A = 0.55  -- text alpha of a frozen row (= a frozen chip)
local BLOCK_TXT_A  = 0.85  -- text alpha of a BLOCK row (= a BLOCK chip, ZC.block.txta)
local SEL_TXT   = "#DDD6FE"   -- selected row text (= a selected chip)
local VIEW_FADE_S = 0.15   -- Show change (view / type): the rows dissolve, then the new ones fade in
local COLLAPSE_S  = 0.2    -- a row that left the list collapses where it stood
local ARRIVE_S    = 0.2    -- a row that arrived fades in
local GHOST_MAX   = 40     -- more rows gone at once (a preset, Block on a big selection): no ghosts, the list just changes
local ROW_FADE_S  = 0.2    -- per-row faders (frozen overlay, zone change); renewed with the plugin
local STEP_DOTS = 32       -- stepped VALUE: a notch per position up to this many
local SW_W, SW_H = 26, 14  -- on/off switch (as LEARN's, a bit larger)
local SW_ON     = T.C_MRF_SEL -- its track when on: lime, "the same green as the others" (user, 2026-10-13 evening;
                              -- a neutral grey and the ALLOW green were tried that day)
local FROZEN_FILL_A, FROZEN_HATCH_A = 0.07, 0.16   -- frozen overlay over the editors
local CHECK_W   = 24       -- ALLOW column: the check box alone (40 with the word until 2026-10-27)
local BOX, BOX_R = 13, 3   -- check box side and rounding (the Filtered-out categories' box)
-- The zones' colors, as on the chips (user, 2026-10-13 evening: "bring back the color for the zones of the
-- chips"): the name in the ALLOW chip green or the BLOCK chip grey, the box green when checked and a
-- red outline (the BLOCK zone's frame) when not; the ALLOW / BLOCK view tabs and the Allow / Block
-- button follow. A green / red tint of the whole row was tried and rejected ("too strong").
local ALLOW_COL = "#22C55E"   -- the ALLOW zone (frame, dot, checked box)
local BLOCK_COL = "#EF4444"   -- the BLOCK zone (frame, dot, unchecked box)
-- roll flash on the rows: the chips' white flash, amber for the ones picked but stuck
local FLASH_S, HELD_FLASH_S = 0.7, 1.2
local FLASH_COL, HELD_COL   = "#FFFFFF", "#F0C173"
local FLASH_A,  HELD_A      = 0.22, 0.22
-- view tabs: the zone colors of the old window's tabs, kept as they were (user, 2026-10-16: "keeping the
-- color and overlay of the current table for show")
local TOG_ON_TINT = 0.09       -- the "all" tab lit (the other tab measures are the zone header's: Chips.hdr)
local VIEW_ALL_COL = "#B8C4D0"   -- the dot and the name of the "all" view (no zone: the chips' neutral text)
local VIEWS = {
  { id = "all",   label = "all",   tip = "Every chip in one stable order (the plugin's, or Sort's): the box says the zone" },
  { id = "allow", label = "ALLOW", tip = "The ALLOW chips only, in the order of the zone", col = ALLOW_COL },
  { id = "block", label = "BLOCK", tip = "The BLOCK chips only, in the order of the zone", col = BLOCK_COL },
}

M.VIEWS = VIEWS            -- drawn by the toolbar's Show group (FXRParamChips.DD.drawShowTabs) since 2026-10-27
local _tip_last = nil
local _val_drag = nil      -- { idx, v } while a VALUE slider is held (one undo point at release)
local _edit_key = nil      -- FX GUID + rescan count the drag belongs to (drawEmbedded drops it on a change)
-- Rectangle selection over the rows: { x, oy (start y relative to the first row's
-- top, so it follows the scroll), base (selection kept: Shift at the start),
-- moved (past the drag threshold, or started on the empty space) }
local _box      = nil
local _box_last = nil      -- { x1, y1, x2, y2, clip = { x0, y0, x1, y1 }, t } last rectangle (fade-out)
local BOX_DRAG  = 4        -- px before a press on a name becomes a rectangle
local BOX_SCROLL = 0.25    -- auto-scroll speed while the rectangle is past the top / bottom (× px outside)
local _last_filter = ""    -- the panel's name filter as last seen (a change sends the table back to its top)
local _last_sort   = nil   -- Sort as last seen (same)
local _last_seq    = nil   -- FXRParamChips.showSeq() as last seen (a Show type change replaces the whole list)
local _last_frame  = -10   -- ImGui frame the table was last drawn in (not drawn since: its row states are stale)
local _top      = false    -- the view, the filter, Sort or Show changed: the table goes back to its top row
local _flash    = { t = 0, set = {}, held = {} }   -- S.last_roll as last seen: the rows that flash
local _pend     = nil      -- { view }: a view-tab change waiting for the rows' fade-out (drawContent applies it)
-- The view as it will be (the tab lights up at the click) and a change request, for the toolbar's Show group.
function M.viewNow() return _pend and _pend.view or M.view end
function M.requestView(id) if id ~= M.viewNow() then _pend = { view = id } end end
local _listed, _order = {}, {}   -- the rows of last frame, { [idx] = i } and their order (ghosts, arrivals)
local _ghost    = {}       -- { anchor = idx | nil, t }: rows gone, collapsing before the row `anchor` (nil = the end)
local _arrive   = {}       -- { [idx] = time }: rows that arrived, fading in
local _rows_last = {}      -- the rows listed in the last frame (Ctrl+A)
local _vis       = nil     -- { first, last } index of the rows drawn (in view) last frame: the readout widths are measured around them
M._head = { need = 0, has = 0, tight = false }   -- harness: width the first row needs (at its compaction level `lv`,
                                                  -- `full` = with every label) / has; tight = compacted
M._cols = {}                                      -- harness: width of the VALUE / RANGE / WIDTH cells last drawn

local function pct(v) return math.floor((v or 0) * 100 + 0.5) end

-- Readout of a cell: centered under the slider band, cut with "…" when wider than the cell.
-- `mid`: centered in the row's height instead (the BLOCK rows, which have no slider; 2026-10-27 evening)
local function roText(ctx, dl, x, w, y, text, col, mid)
  local fit = text
  local tw = reaper.ImGui_CalcTextSize(ctx, fit)
  if tw > w - 4 then
    local n = #fit
    while n > 1 do
      n = n - 1
      fit = text:sub(1, n) .. "…"
      tw = reaper.ImGui_CalcTextSize(ctx, fit)
      if tw <= w - 4 then break end
    end
  end
  reaper.ImGui_DrawList_AddText(dl, math.floor(x + (w - tw) * 0.5),
    mid and (y + math.floor((RAIL_H + ROW_PAD) * 0.5)) or (y + RAIL_H), col, fit)
end

-- Longest prefix of s (+ "…") that fits in max_w px.
local function fitText(ctx, s, max_w)
  local w = reaper.ImGui_CalcTextSize(ctx, s)
  if w <= max_w then return s end
  for n = #s - 1, 1, -1 do
    if (s:byte(n + 1) or 0) & 0xC0 ~= 0x80 then    -- never cut inside a UTF-8 character
      local t = s:sub(1, n) .. "…"
      local tw = reaper.ImGui_CalcTextSize(ctx, t)
      if tw <= max_w then return t end
    end
  end
  return ""
end

-- RANGE / WIDTH as FXREngine applies them to p. Returns a short RANGE readout
-- ("20–80 %", "2–4 of 5", "off · on" / "off only" / "on only"), out (value now
-- outside RANGE), width, lo, hi, and for a stepped one its positions and the
-- move WIDTH allows (± r positions, 0 = it stays).
local function reach(p, v)
  local w, lo, hi = S.reach(p)
  lo, hi = math.max(0, math.min(1, lo)), math.max(0, math.min(1, hi))
  if lo > hi then lo, hi = hi, lo end
  local rng, out, cnt, r
  if p.kind == "toggle" then
    local off_ok, on_ok = lo <= 0.5, hi > 0.5
    rng = (off_ok and on_ok) and "off · on" or (off_ok and "off only" or "on only")
    if v then out = (v > 0.5 and not on_ok) or (v <= 0.5 and not off_ok) end
  elseif p.kind == "stepped" then
    local n   = math.max(1, p.steps or 1)
    local slo = math.floor(lo * n + 0.5)
    local shi = math.floor(hi * n + 0.5)
    cnt = n + 1
    rng = (slo == shi) and ("%d of %d"):format(slo + 1, cnt) or ("%d–%d of %d"):format(slo + 1, shi + 1, cnt)
    r = math.floor(w * (shi - slo) + 0.5)      -- WIDTH of the positions inside RANGE, no minimum (2026-10-10)
    if v then local pos = math.floor(v * n + 0.5) ; out = pos < slo or pos > shi end
  else
    rng = ("%d–%d"):format(pct(lo), pct(hi))      -- short (2026-10-27): the header says RANGE, the tooltip has the %
    if v then out = v < lo - 1e-6 or v > hi + 1e-6 end
  end
  return rng, out == true, w, lo, hi, cnt, r
end

local function kindText(p)
  if p.kind == "toggle" then return "on / off" end
  if p.kind == "stepped" then return ("stepped, %d positions"):format((p.steps or 1) + 1) end
  return "continuous"
end

-- Same as a click on the chip: plain = this chip only, Shift = add / remove. A lone selected
-- row clicked again is deselected (2026-10-13 evening, user: no way to deselect a row).
local function clickRow(ctx, idx)
  local shift = (reaper.ImGui_GetKeyMods(ctx) & reaper.ImGui_Mod_Shift()) ~= 0
  if shift then
    S.sel[idx] = (not S.sel[idx]) or nil
  elseif S.sel[idx] and next(S.sel, next(S.sel)) == nil then
    S.clearSel()
  else
    S.clearSel()
    S.sel[idx] = true
  end
end

-- Chips an own RANGE / WIDTH edit of row p applies to: the selected chips that
-- are not frozen when p is selected (as the chip menu: the whole selection, the rows the view or Show hides
-- included, the same rule in both views), else p alone.
local function editList(p)
  if not S.sel[p.idx] then return { p.idx } end
  local l = {}
  for _, q in ipairs(S.params) do
    if S.sel[q.idx] and q.included then l[#l + 1] = q.idx end
  end
  return #l > 0 and l or { p.idx }
end

-- Light blue hatch over a disabled cell of a frozen row (the menu's frozen overlay),
-- k = its fade (Freeze / Unfreeze fade it in / out, 2026-10-09).
local function frozenOverlay(dl, col, x0, y0, x1, y1, k)
  reaper.ImGui_DrawList_AddRectFilled(dl, x0, y0, x1, y1, T.hx(col, FROZEN_FILL_A * k), 3)
  Widgets.drawHatch(dl, x0, y0, x1, y1, T.hx(col, FROZEN_HATCH_A * k), 6, 1.2)
end
local rowFader  = Anim.newSectionFader(ROW_FADE_S)
local viewFader = Anim.newSectionFader(VIEW_FADE_S)

-- "#RRGGBB" blend, k = the share of c2 (a row changing zone: BLOCK grey -> ALLOW green).
local function mixHex(c1, c2, k)
  if k <= 0.001 then return c1 elseif k >= 0.999 then return c2 end
  local r1, g1, b1 = tonumber(c1:sub(2, 3), 16), tonumber(c1:sub(4, 5), 16), tonumber(c1:sub(6, 7), 16)
  local r2, g2, b2 = tonumber(c2:sub(2, 3), 16), tonumber(c2:sub(4, 5), 16), tonumber(c2:sub(6, 7), 16)
  return ("#%02X%02X%02X"):format(math.floor(r1 + (r2 - r1) * k + 0.5),
    math.floor(g1 + (g2 - g1) * k + 0.5), math.floor(b1 + (b2 - b1) * k + 0.5))
end

-- On/off: a small switch centered over the rail area (knob right = on, lime track).
-- Returns true when clicked.
local function drawSwitch(ctx, dl, x, y, row_h, on, off)
  local sy = math.floor(y + (row_h - SW_H) * 0.5)
  reaper.ImGui_SetCursorScreenPos(ctx, x, sy)
  if off then reaper.ImGui_BeginDisabled(ctx) end
  local clicked = reaper.ImGui_InvisibleButton(ctx, "##sw", SW_W, SW_H)
  local hov = reaper.ImGui_IsItemHovered(ctx)
  if off then reaper.ImGui_EndDisabled(ctx) end
  local r, kr = SW_H * 0.5, SW_H * 0.5 - 2.5
  local a = off and 0.45 or 1
  if on then
    reaper.ImGui_DrawList_AddRectFilled(dl, x, sy, x + SW_W, sy + SW_H, T.hx(SW_ON, (hov and 0.95 or 0.8) * a), r)
    reaper.ImGui_DrawList_AddCircleFilled(dl, x + SW_W - r, sy + r, kr, T.hx("#FFFFFF", a))
  else
    reaper.ImGui_DrawList_AddRectFilled(dl, x, sy, x + SW_W, sy + SW_H, T.hx(hov and "#4B5563" or "#3A424D", a), r)
    reaper.ImGui_DrawList_AddCircleFilled(dl, x + r, sy + r, kr, T.hx(T.C_CFG_BASE, 0.85 * a))
  end
  if hov and not off then reaper.ImGui_SetMouseCursor(ctx, reaper.ImGui_MouseCursor_Hand()) end
  return clicked and not off
end

-- ALLOW check box of a row: green and ticked when the parameter is in ALLOW, a red outline (the
-- BLOCK zone's frame) when it is in BLOCK. (x, y) = top-left corner. k (optional, 0..1, default = on) =
-- how far it is in ALLOW: between the two, both are drawn and cross-fade (a row changing zone, 2026-10-16).
local function drawCheck(dl, x, y, on, hov, a, k)
  k = k or (on and 1 or 0)
  if k < 0.999 then
    local ka = (1 - k) * a
    if hov then reaper.ImGui_DrawList_AddRectFilled(dl, x, y, x + BOX, y + BOX, T.hx(BLOCK_COL, 0.12 * (1 - k)), BOX_R) end
    reaper.ImGui_DrawList_AddRect(dl, x, y, x + BOX, y + BOX, T.hx(BLOCK_COL, (hov and 0.95 or 0.6) * ka), BOX_R, 0, 1)
  end
  if k > 0.001 then
    local ka = k * a
    reaper.ImGui_DrawList_AddRectFilled(dl, x, y, x + BOX, y + BOX, T.hx(ALLOW_COL, (hov and 0.95 or 0.8) * ka), BOX_R)
    reaper.ImGui_DrawList_PathLineTo(dl, x + BOX * 0.23, y + BOX * 0.50)
    reaper.ImGui_DrawList_PathLineTo(dl, x + BOX * 0.43, y + BOX * 0.70)
    reaper.ImGui_DrawList_PathLineTo(dl, x + BOX * 0.77, y + BOX * 0.31)
    reaper.ImGui_DrawList_PathStroke(dl, T.hx("#FFFFFF", ka), 0, 1.6)
  end
end

-- VALUE readout: the plugin's text now ("NN %" when it has none).
local function valueText(p)
  local s = S.formatValue(p.idx) or ""
  if s == "" then s = pct(S.paramValue(p.idx)) .. " %" end
  return s
end

-- VALUE cell of an ALLOW row: slider (continuous 0..1000, stepped one notch per position) or
-- the on/off switch. The readout is drawn here (plugin text, amber outside RANGE).
-- Returns true while the slider is held.
local function drawValueCell(ctx, dl, p, w, row_h, off, txt_col)
  local x, y = reaper.ImGui_GetCursorScreenPos(ctx)
  local cur = S.paramValue(p.idx) or 0
  local act = false
  if p.kind == "toggle" then
    local sw_x = math.floor(x + (w - SW_W) * 0.5)   -- centered in the cell, in the slider band
    if drawSwitch(ctx, dl, sw_x, y, RAIL_H, cur > 0.5, off) then
      S.setParamValue(p.idx, cur > 0.5 and 0 or 1, true)
    end
  else
    local scale = (p.kind == "stepped") and math.max(1, p.steps or 1) or 1000
    local iv = math.floor(cur * scale + 0.5)
    local nv
    nv, act = Slider.drawInline(ctx, "v" .. p.idx, "", iv, 0, scale, w, off, nil,
      { h = RAIL_H, readout_w = 0, thick = THICK, handle = HANDLE, return_active = true, display_fn = function() return "" end })
    if act and not off then
      -- only a real move writes (a click that does not move keeps the plugin's exact value)
      if nv ~= iv then
        S.setParamValue(p.idx, nv / scale)
        _val_drag = { idx = p.idx, v = nv / scale }
      end
    elseif _val_drag and _val_drag.idx == p.idx then
      S.setParamValue(p.idx, _val_drag.v, true)     -- released: one undo point
      _val_drag = nil
    end
    if p.kind == "stepped" and scale + 1 <= STEP_DOTS then
      -- a notch for every position, under the handle so it never hides one
      local pad   = math.floor(4 * THICK)
      local inner = math.max(20, w) - 2 * pad
      local by    = math.floor(y + RAIL_H * 0.5 + 6 * HANDLE + 1)     -- right under the handle, above the readout
      for i = 0, scale do
        local nx = math.floor(x + pad + inner * i / scale + 0.5)
        reaper.ImGui_DrawList_AddRectFilled(dl, nx - NOTCH_W * 0.5, by, nx + NOTCH_W * 0.5, by + NOTCH_H,
          T.hx(T.C_CFG_BASE, (i == nv and 1.0 or 0.65) * (off and 0.4 or 1)))
      end
    end
  end
  roText(ctx, dl, x, w, y, valueText(p), txt_col)
  return act and not off
end

-- The rows listed: the view tab, then the toolbar's Show types and Find (the chips' rule, one field and one
-- type filter for the chips and the table; FXRParamChips.matchesFilter). "all" = every chip in ONE stable
-- order (the Sort setting; the plugin's order with "No sorting"), the box telling the zone in place: ticking
-- a row must not make it jump to another part of the table (user, 2026-10-13: the ALLOW rows came
-- first, "jumping rows, not logical in a table"). "ALLOW" / "BLOCK" = that zone's
-- chips in the zone's own order ("No sorting": the zone's own ALLOW order, the plugin's for BLOCK). One Sort for the
-- chips and the table since 2026-10-16 (`chip_sort`; the table had its own `table_sort` from the 13th).
-- Also returns the ALLOW and BLOCK totals and whether every chip is listed.
local function rowList(Chips)
  local al, bl, every = {}, {}, {}
  for _, p in ipairs(S.params) do
    every[#every + 1] = p
    if p.allowed then al[#al + 1] = p else bl[#bl + 1] = p end
  end
  local mode, src = S.global and S.global.chip_sort or "custom"
  -- The table has no "No sorting" (2026-10-27 evening, user: "in no sort: if I untick an allow, it disappears"
  -- when the all view listed ALLOW in its own order then BLOCK, tried that afternoon; "the table should
  -- drop no sort and use plugin order or something else"): the setting stays the chips', and the table reads
  -- it as Plugin order (the Sort combo says so in the table view, FXRParamChips.drawSortCombo).
  if mode == "custom" then mode = "plugin" end
  if M.view == "all" then src = every ; Chips.sortBy(src, "block", mode)
  elseif M.view == "allow" then src = al ; Chips.sortBy(src, "allow", mode)
  else src = bl ; Chips.sortBy(src, "block", mode) end
  local rows = {}
  for _, p in ipairs(src) do if Chips.matchesFilter(p) then rows[#rows + 1] = p end end
  return rows, #al, #bl, #rows == #al + #bl
end

-- ── First row ───────────────────────────────────────────────
-- The zone header transposed (2026-10-16, user: "I want the same layout when I switch from chip to table"):
-- the same widgets, in the same order, sizes, labels and rules as the header of a zone of the chips view
-- (FXRParamChips.hdr: the functions and constants are the zone header's own, not copies), from the same origin
-- (PAD_X, PAD_Y under the frame) in the same band, so that the switch moves nothing but the content:
--   the zone's dot and name, the name being a chooser (all · ALLOW · BLOCK: a word and a chevron, a popup;
--   2026-10-27, P1 of the mockup, after tabs there from the 16th and an hour in the toolbar's Show group:
--   "not a big fan of putting allow & block on a separate line") · the count "12 · 1 frozen" ·
--   the select group (all + the three types, over the rows listed) · freeze (N) / unfreeze (N) / unfreeze all (N) ·
--   the dice "randomize (n)" (ALLOW and all, not BLOCK, as the BLOCK header has none).
-- Freeze and the dice act on the whole selection, the rows the view tab or Show hides included; their tooltips
-- count the hidden ones. Mutate has no place here (it is global, as for the chips), nor has "use global" (a
-- double-click on a RANGE / WIDTH slider) nor Allow / Block (the box of the row does it).
local function drawHead(ctx, Chips, rows, rows_a)
  local H   = Chips.hdr
  local dl  = reaper.ImGui_GetWindowDrawList(ctx)
  local fh  = reaper.ImGui_GetTextLineHeight(ctx)
  local ox, oy = reaper.ImGui_GetWindowPos(ctx)
  local ww  = select(1, reaper.ImGui_GetWindowSize(ctx))
  local sx, sy = ox + H.PAD_X, oy + H.PAD_Y          -- origin of a zone header
  local aw  = ww - 2 * H.PAD_X
  local view = M.view
  local hy1, hy2 = H.bandY(sy, fh)                   -- click areas: the whole header band
  local ty1, ty2 = sy - 1, sy + fh + 1               -- drawn tabs

  -- what the row counts: the chips of the view, its frozen ones, the selected ALLOW chips the rows hide
  local inrows
  if next(S.sel) ~= nil then
    inrows = {}
    for _, p in ipairs(rows) do inrows[p.idx] = true end
  end
  local n_view, n_frz, hid_allow = 0, 0, 0
  for _, p in ipairs(S.params) do
    if view == "all" or p.allowed == (view == "allow") then
      n_view = n_view + 1
      if p.locked then n_frz = n_frz + 1 end
    end
    if inrows and p.allowed and S.sel[p.idx] and not inrows[p.idx] then hid_allow = hid_allow + 1 end
  end

  -- the zone's dot and its name, which is the chooser (2026-10-27, P1): the word (all / ALLOW / BLOCK) and a
  -- chevron open a popup with the three views and their counts; dot, name and the frame (drawEmbedded) wear the
  -- zone's color, neutral for all. The name lights up at the click (viewNow), the rows follow after their fade.
  local view_now = M.viewNow()
  local vdef = VIEWS[1]
  for _, v in ipairs(VIEWS) do if v.id == view_now then vdef = v end end
  local vcol   = vdef.col or VIEW_ALL_COL
  local nw     = reaper.ImGui_CalcTextSize(ctx, vdef.label)
  local CHEV   = 7
  -- as wide as the longest of the three names: the count and the groups never move with the view (2026-10-27
  -- evening, user: "the transition is not smooth when I change from allow to block or to all because of the counter")
  local nw_max = 0
  for _, v in ipairs(VIEWS) do nw_max = math.max(nw_max, (reaper.ImGui_CalcTextSize(ctx, v.label))) end
  local pick_w = 13 + nw_max + 4 + CHEV + 2
  reaper.ImGui_SetCursorScreenPos(ctx, sx, hy1)
  reaper.ImGui_InvisibleButton(ctx, "##sum_zone_pick", pick_w, hy2 - hy1)
  local pick_hov = reaper.ImGui_IsItemHovered(ctx)
  if reaper.ImGui_IsItemClicked(ctx, 0) then reaper.ImGui_OpenPopup(ctx, "##sum_zone_menu") end
  Widgets.tooltip(ctx, "sum_zone_pick", vdef.tip .. "\nClick: show all, ALLOW or BLOCK")
  if pick_hov then
    reaper.ImGui_SetMouseCursor(ctx, reaper.ImGui_MouseCursor_Hand())
    reaper.ImGui_DrawList_AddRectFilled(dl, sx - 2, ty1, sx + pick_w, ty2, T.hx("#FFFFFF", H.TOG_HOV_TINT), H.TOG_ROUND)
  end
  reaper.ImGui_DrawList_AddCircleFilled(dl, sx + 4, sy + fh * 0.5, 3.5, T.hx(vcol))
  reaper.ImGui_DrawList_AddText(dl, sx + 13, sy, T.hx(vcol), vdef.label)
  do  -- the chevron: a small "v" after the name
    local chx, chy = sx + 13 + nw + 4, sy + fh * 0.5 - 1
    reaper.ImGui_DrawList_AddLine(dl, chx, chy - 1.5, chx + CHEV * 0.5, chy + 2, T.hx(vcol, 0.8), 1.3)
    reaper.ImGui_DrawList_AddLine(dl, chx + CHEV * 0.5, chy + 2, chx + CHEV, chy - 1.5, T.hx(vcol, 0.8), 1.3)
  end
  Widgets.pushPopupStyle(ctx)
  if reaper.ImGui_BeginPopup(ctx, "##sum_zone_menu") then
    for _, v in ipairs(VIEWS) do
      local n = v.id == "all" and #S.params or (v.id == "allow" and S.counts.allowed or S.counts.blocked)
      if v.col then reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(), T.hx(v.col)) end
      if reaper.ImGui_MenuItem(ctx, ("%s   %d##sv_%s"):format(v.label, n, v.id), nil, view_now == v.id) then M.requestView(v.id) end
      if v.col then reaper.ImGui_PopStyleColor(ctx) end
      Widgets.tooltip(ctx, "sv_" .. v.id, v.tip)
    end
    reaper.ImGui_EndPopup(ctx)
  end
  Widgets.popPopupStyle(ctx)

  -- the count, as in a zone header ("12 · 1 frozen", the filters make it "5/12"), drawn once the compaction level
  -- is known (its level 4 shortens it)
  local d = { list = rows, total = n_view, frozen = n_frz, table = true, name = "this view" }
  local cx0 = sx + pick_w + H.COUNT_GAP
  local has_dice = view ~= "block"
  local dn, dsel, dtot = H.rollable()   -- also in the BLOCK view: its width is reserved (below)
  -- the zone header's compaction levels when the row is short of room (H.fitLevel, 2026-10-16 evening: the window
  -- can be 520 wide): the count, the select group, freeze and the dice, with their frames and gaps
  -- Room of the count and of the freeze button: the widest of the three views (all, ALLOW, BLOCK), so that a
  -- change of view moves nothing; the count itself fades with the rows and changes while they are invisible
  -- (2026-10-27 evening, "not smooth … because of the row counter": the count jumped at the click and the
  -- groups after it slid by its change of width)
  local tot = { all = 0, allow = 0, block = 0 }
  local frz = { all = 0, allow = 0, block = 0 }
  for _, p in ipairs(S.params) do
    local z = p.allowed and "allow" or "block"
    tot.all, tot[z] = tot.all + 1, tot[z] + 1
    if p.locked then frz.all, frz[z] = frz.all + 1, frz[z] + 1 end
  end
  local filt = Chips.filtering()
  local function countRoom(lv)
    local m = 0
    for _, v in ipairs(VIEWS) do
      local cs_v = filt and (tot[v.id] .. "/" .. tot[v.id]) or tostring(tot[v.id])
      local fz_v = (lv or 0) >= 4 and (" · %d"):format(frz[v.id]) or (" · %d frozen"):format(frz[v.id])
      local a, b = H.countWidth(ctx, cs_v, fz_v, lv)
      m = math.max(m, a + b)
    end
    return m
  end
  local function lockRoom(lv)
    local m = 0
    for _, v in ipairs(VIEWS) do m = math.max(m, H.lockWidth(ctx, tot[v.id], frz[v.id], lv)) end
    return m
  end
  local function need(lv)
    local _, sa  = H.selLayout(ctx, lv)
    return math.ceil(cx0 + countRoom(lv) + H.SEL_GAP + 2 * H.GROUP_PAD_X - sx + sa
      + lockRoom(lv) + 2 * H.GROUP_PAD_X + H.GROUP_GAP
      + H.diceWidth(ctx, dtot, lv) + 2 * H.GROUP_PAD_X + H.GROUP_GAP)
    -- the dice's width counts in the BLOCK view too, where it is not drawn (2026-10-27 evening, user: "when I
    -- switch to block in table view I don't want it to say select: I want the same layout as the others"):
    -- the room it left let the labels come back ("select:", the freeze words), so the row changed with the view
  end
  local lv, fits, full = H.fitLevel(aw, need)
  local cs, fz = H.countTexts(d, lv)
  local ca = rows_a or 1
  if ca < 0.999 then T.pushAlpha(ctx, ca) end       -- the count fades with the rows (it is theirs)
  local cw, fw = H.count(ctx, dl, "tbl", cx0, sy, cs, fz, n_frz, lv)
  if ca < 0.999 then T.popAlpha(ctx) end
  if reaper.ImGui_IsMouseHoveringRect(ctx, cx0, sy, cx0 + cw + fw, sy + fh) then
    local nm = view == "all" and "ALLOW and BLOCK" or (view == "allow" and "ALLOW" or "BLOCK")
    H.tip("sum_cnt", (Chips.filtering() and ("%d of the %d chips of %s match the filters"):format(#rows, n_view, nm)
      or ("%d chip%s in %s"):format(n_view, n_view == 1 and "" or "s", nm))
      .. (n_frz > 0 and ("\n%d frozen: they keep their value through every roll"):format(n_frz) or ""))
  end

  -- then the groups, the zone header's way: select, freeze, the dice (not in BLOCK)
  local next_x = cx0 + countRoom(lv) + H.SEL_GAP + H.GROUP_PAD_X     -- the reserved room, not the text drawn
  local _, sa_w = H.selLayout(ctx, lv)
  H.select(ctx, dl, view, d, next_x, sy, lv)
  next_x = next_x + sa_w + H.GROUP_PAD_X + H.GROUP_GAP + H.GROUP_PAD_X
  local lock_w = lockRoom(lv)
  H.lock(ctx, dl, view, next_x, sy, n_view, n_frz, rows, lv)
  -- the dice fades out / in with the view (2026-10-27 evening, user: "same smooth for the disappearance and appearance
  -- of the randomize button"): keyed on the view as it will be (the name lights up at the click), drawn while it fades
  local dice_a = viewFader("dice", M.viewNow() ~= "block")
  if dice_a > 0.001 then
    next_x = next_x + lock_w + H.GROUP_PAD_X + H.GROUP_GAP + H.GROUP_PAD_X
    if dice_a < 0.999 then T.pushAlpha(ctx, dice_a) end
    H.dice(ctx, dl, next_x, sy, H.diceWidth(ctx, dtot, lv), has_dice and dn or 0, dsel, hid_allow, lv)
    if dice_a < 0.999 then T.popAlpha(ctx) end
  end
  M._head.need, M._head.has, M._head.tight, M._head.lv, M._head.full = fits, aw, lv > 0, lv, full

  reaper.ImGui_SetCursorScreenPos(ctx, sx, sy)
  reaper.ImGui_Dummy(ctx, aw, fh + 6)       -- the zone header's band (room for the dice's frame)
end

-- The rows the last roll moved (white) or picked but could not move (amber): S.last_roll.
local function updateFlash()
  local lr = S.last_roll
  if lr and lr.t ~= _flash.t then
    _flash.t, _flash.set, _flash.held = lr.t, {}, {}
    for _, i in ipairs(lr.idx or {}) do _flash.set[i] = true end
    for _, i in ipairs(lr.held or {}) do _flash.held[i] = true end
  end
end

-- Row background of the roll flash: color (packed) or nil.
local function flashColor(idx, now)
  local k
  if _flash.held[idx] then
    k = math.max(0, 1 - (now - _flash.t) / HELD_FLASH_S) ; k = k * k
    if k > 0 then return T.hx(HELD_COL, HELD_A * k) end
  elseif _flash.set[idx] then
    k = math.max(0, 1 - (now - _flash.t) / FLASH_S) ; k = k * k
    if k > 0 then return T.hx(FLASH_COL, FLASH_A * k) end
  end
  return nil
end

local function drawContent(ctx, Chips)
  local ZC  = Chips.ZC
  local COL = Chips.COL
  local pr  = S.preset
  local fh  = reaper.ImGui_GetTextLineHeight(ctx)
  local now = reaper.time_precise()
  updateFlash()
  -- the whole list changes (filter, Sort, Show types, view tabs, another plugin): back to the top, no ghosts
  local filter = Chips.filterText()
  if filter ~= _last_filter then _last_filter = filter ; _top = true end
  local sort = S.global and S.global.chip_sort or "custom"
  if sort ~= _last_sort then _last_sort = sort ; _top = true end
  local seq = Chips.showSeq()
  if seq ~= _last_seq then _last_seq = seq ; _top = true end
  -- a view-tab change waiting (_pend): the rows dissolve first, then the change applies and the new rows fade
  -- in (2026-10-16, user: "a smooth transition rather than an abrupt click"); the tabs read _pend and light up at once
  if _pend and viewFader("rows", false) <= 0.001 then
    M.view = _pend.view
    _pend = nil ; _top = true
    -- the selection follows the zone shown (2026-10-27 evening, user: "if I selected allow &
    -- block rows and activate only block, I keep the block rows selected and I deselect the rows
    -- that were allow"): the selected chips of the other zone are deselected (Show does the same for the
    -- types, FXRParamChips.DD.pruneSel)
    if M.view ~= "all" then
      for _, p in ipairs(S.params) do
        if S.sel[p.idx] and p.allowed ~= (M.view == "allow") then S.sel[p.idx] = nil end
      end
    end
  end
  -- ...and a Show type change dissolves them too (the toolbar's tabs, Chips.showAlpha)
  local rows_a = viewFader("rows", _pend == nil) * Chips.showAlpha()
  local rows = rowList(Chips)
  _rows_last = rows
  local glo, ghi, gw = pct(pr.range_lo), pct(pr.range_hi), pct(pr.strength)
  local tip_id, tip_text
  local hovflags = reaper.ImGui_HoveredFlags_AllowWhenDisabled and reaper.ImGui_HoveredFlags_AllowWhenDisabled() or 0
  local function tipf(id, text)
    if reaper.ImGui_IsItemHovered(ctx, hovflags) then tip_id, tip_text = id, text end
  end
  -- end of the frame, also when no row is listed (the first row keeps its tooltips):
  -- a held VALUE slider whose row is gone (undo, another plugin…) is committed anyway; one tooltip id per
  -- cell, a new cell restarts the hover delay
  local function finish(held)
    if _val_drag and held ~= _val_drag.idx and not reaper.ImGui_IsMouseDown(ctx, 0) then
      S.setParamValue(_val_drag.idx, _val_drag.v, true)
      _val_drag = nil
    end
    if _tip_last and _tip_last ~= tip_id then Widgets.tooltipNow(ctx, _tip_last, nil) end
    _tip_last = tip_id
    if tip_id and not reaper.ImGui_IsMouseDown(ctx, 0) then Widgets.tooltipNow(ctx, tip_id, tip_text) end
  end

  drawHead(ctx, Chips, rows, rows_a)

  if #rows == 0 then
    reaper.ImGui_TextColored(ctx, T.hx(T.C_DISABLED), (#S.params == 0) and "No parameter."
      or (Chips.filtering() and "No row matches the filter." or "Nothing in this view."))
    _listed, _order, _ghost, _arrive = {}, {}, {}, {}     -- nothing listed: no ghost, no false arrival when rows come back
    _vis = nil
    finish(nil)
    return
  end

  if _top then _vis = nil end
  -- readout text, orange when the value is the chip's own
  local function readout(dl, x, cw, y, text, own_v, a)
    roText(ctx, dl, x, cw, y, text, T.hx(own_v and COL.custom or T.C_CFG_BASE, a))
  end
  -- fixed column widths: not Resizable (2026-10-09, user request)
  local flags = reaper.ImGui_TableFlags_RowBg() | reaper.ImGui_TableFlags_BordersInnerH()
              | reaper.ImGui_TableFlags_ScrollY()
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_TableHeaderBg(),    T.hx(T.C_BG_PANEL2))
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_TableRowBgAlt(),    T.hx(T.C_BG_PANEL, 0.6))
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_TableBorderLight(), T.hx(T.C_BORDER, 0.5))
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Header(),           T.hx(Widgets.VI_BG, 0.42))   -- selected = violet, as the chips
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_HeaderHovered(),    T.hx(T.C_CFG_SEL, 0.35))
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_HeaderActive(),     T.hx(Widgets.VI_BG, 0.60))
  local held = nil         -- idx whose VALUE slider is held this frame
  local checked = nil      -- { list, on } a check box clicked (applied after the loop: the rows are rebuilt)
  local list_reset = _top  -- the whole list changes this frame (view, type, filter, sort): no ghosts, no arrivals
  -- PARAMETER gets NAME_MIN px (a third of the width when that is more), VALUE / RANGE / WIDTH share the rest
  -- 1.1 : 1 : 0.8 (2026-10-27; the stretch weights are the pixel widths wanted, ImGui scales them)
  local tbl_w  = select(1, reaper.ImGui_GetContentRegionAvail(ctx)) - 14      -- minus the scrollbar
  local name_w = math.max(NAME_MIN, (tbl_w - CHECK_W) * 0.33)
  local unit   = math.max(1, (tbl_w - CHECK_W - name_w) / 2.9)
  if reaper.ImGui_BeginTable(ctx, "##params", 5, flags, 0, 0) then
    if _top then reaper.ImGui_SetScrollY(ctx, 0) ; _top = false end
    reaper.ImGui_TableSetupScrollFreeze(ctx, 0, 1)
    reaper.ImGui_TableSetupColumn(ctx, "ALLOW",     reaper.ImGui_TableColumnFlags_WidthFixed(), CHECK_W)
    reaper.ImGui_TableSetupColumn(ctx, "PARAMETER", reaper.ImGui_TableColumnFlags_WidthStretch(), name_w)
    reaper.ImGui_TableSetupColumn(ctx, "VALUE",     reaper.ImGui_TableColumnFlags_WidthStretch(), 1.1 * unit)
    reaper.ImGui_TableSetupColumn(ctx, "RANGE",     reaper.ImGui_TableColumnFlags_WidthStretch(), 1.0 * unit)
    reaper.ImGui_TableSetupColumn(ctx, "WIDTH",     reaper.ImGui_TableColumnFlags_WidthStretch(), 0.8 * unit)
    local dl    = reaper.ImGui_GetWindowDrawList(ctx)
    local pad_y = select(2, reaper.ImGui_GetStyleVar(ctx, reaper.ImGui_StyleVar_CellPadding()))
    local hdr_bottom          -- screen y under the (frozen) header row
    -- header row: ImGui headers without text (background), the names drawn over them,
    -- every one centered in its column, PARAMETER too (2026-10-16, user: "the parameter column is not
    -- centered"; it was left-aligned over the names since 2026-10-09)
    reaper.ImGui_TableNextRow(ctx, reaper.ImGui_TableRowFlags_Headers())
    for i, h in ipairs({ "ALLOW", "PARAMETER", "VALUE", "RANGE", "WIDTH" }) do
      reaper.ImGui_TableSetColumnIndex(ctx, i - 1)
      local hx, hy = reaper.ImGui_GetCursorScreenPos(ctx)
      hdr_bottom = hy + fh + pad_y
      local hw = select(1, reaper.ImGui_GetContentRegionAvail(ctx))
      reaper.ImGui_TableHeader(ctx, "##h" .. i)
      if i == 1 then
        -- the ALLOW column is 24 px (2026-10-27): a small box stands for the word, the tooltip says it
        local b = 11
        local bx0, by0 = math.floor(hx + (hw - b) * 0.5), math.floor(hy + (fh - b) * 0.5)
        reaper.ImGui_DrawList_AddRect(dl, bx0, by0, bx0 + b, by0 + b, T.hx(T.C_DISABLED), 2, 0, 1)
        Widgets.tooltip(ctx, "sum_hdr_allow", "ALLOW: a ticked box = the chip is in ALLOW (a roll can move it),\nunticked = in BLOCK. Click a box to move the chip to the other zone.")
      else
        local tw = reaper.ImGui_CalcTextSize(ctx, h)
        local tx = math.floor(hx + (hw - tw) * 0.5)
        reaper.ImGui_DrawList_AddText(dl, tx, hy, T.hx(T.C_DISABLED), h)
      end
    end
    -- a Show change: the rows dissolve, the new ones fade in; the header row above stays as it is (user,
    -- 2026-10-16: "I don't want it to blink, I want it to stay fixed"). Popped right before EndTable.
    T.pushAlpha(ctx, rows_a)

    local row_h = RAIL_H + fh + ROW_PAD     -- the slider band, then the readout line (2026-10-27)
    local mouse_up = not reaper.ImGui_IsMouseDown(ctx, 0)
    local selflags = reaper.ImGui_SelectableFlags_SpanAllColumns() | reaper.ImGui_SelectableFlags_AllowOverlap()
    local function hovering(x, y, w) return mouse_up and reaper.ImGui_IsMouseHoveringRect(ctx, x, y, x + w, y + row_h) end
    local function guide(sel, off, what)
      return off and "\nFrozen: unfreeze the chip to change it"
        or ("\n" .. what
          .. (sel and "\nSelected row: changes every selected chip that is not frozen" or ""))
    end
    -- RANGE / WIDTH tooltips: this axis is the row's own, or follows the global slider (independent axes, 2026-10-16)
    local function ownText(is_own)
      return is_own and " (own: the global slider does not move it; double-click = follow it again)" or " (global)"
    end

    local ry = {}            -- { [i] = screen y of row i's content } (every row is laid out)
    -- press that may start a rectangle; now = true starts it at once (empty space:
    -- the selection is replaced right away, as on the chip zones' background)
    local function boxStart(now_)
      local shift = (reaper.ImGui_GetKeyMods(ctx) & reaper.ImGui_Mod_Shift()) ~= 0
      local base = {}
      if shift then for idx in pairs(S.sel) do base[idx] = true end end
      local mx, my = reaper.ImGui_GetMousePos(ctx)
      _box = { x = mx, oy = my - ry[1], base = base, moved = now_ }
      if now_ then
        S.clearSel()
        for idx in pairs(base) do S.sel[idx] = true end
      end
    end
    local wx, wy = reaper.ImGui_GetWindowPos(ctx)          -- the table's scrolling window
    local ww, wh = reaper.ImGui_GetWindowSize(ctx)

    -- Smooth list changes (2026-10-16, user: "when I activate or deactivate: have a smooth transition rather
    -- than an abrupt click"): a row gone since last frame (moved to the other zone while its view is shown, an undo…)
    -- leaves a ghost that collapses where it stood (_ghost, COLLAPSE_S: the rows below slide up); a row that
    -- arrived fades in (_arrive). Not when the whole list changed (view, type, filter, sort: list_reset, the
    -- table then fades as a whole), nor on the first frame of a list (_listed empty).
    local listed_now = {}
    for i, p in ipairs(rows) do listed_now[p.idx] = i end
    if not list_reset and next(_listed) ~= nil then
      local gone = {}
      for k, idx in ipairs(_order) do
        if not listed_now[idx] then
          local anchor          -- the next row of last frame's order still listed (nil = the end)
          for j = k + 1, #_order do
            if listed_now[_order[j]] then anchor = _order[j] ; break end
          end
          gone[#gone + 1] = { anchor = anchor, t = now }
        end
      end
      if #gone <= GHOST_MAX then        -- a preset, Block on a big selection: no ghosts, the list just changes
        for _, g in ipairs(gone) do _ghost[#_ghost + 1] = g end
      end
      for idx in pairs(listed_now) do
        if not _listed[idx] then _arrive[idx] = now end
      end
    else
      _ghost, _arrive = {}, {}
    end
    _listed, _order = listed_now, {}
    for i, p in ipairs(rows) do _order[i] = p.idx end
    local ghost_at = {}       -- { [i] = { ghosts } } drawn before row i (#rows + 1 = after the last)
    do
      local keep = {}
      for _, g in ipairs(_ghost) do
        if now - g.t < COLLAPSE_S then
          keep[#keep + 1] = g
          local pos = (g.anchor and listed_now[g.anchor]) or (#rows + 1)
          ghost_at[pos] = ghost_at[pos] or {}
          table.insert(ghost_at[pos], g)
        end
      end
      _ghost = keep
    end
    local function drawGhosts(pos)         -- returns the height they take
      local gl = ghost_at[pos]
      if not gl then return 0 end
      local total = 0
      for _, g in ipairs(gl) do
        local k = Anim.easeInOut(math.min(1, (now - g.t) / COLLAPSE_S))
        local h = math.floor(row_h * (1 - k) + 0.5)
        reaper.ImGui_TableNextRow(ctx, 0, h)
        reaper.ImGui_TableSetBgColor(ctx, reaper.ImGui_TableBgTarget_RowBg1(), T.hx(FLASH_COL, 0.10 * (1 - k)))
        reaper.ImGui_TableNextColumn(ctx)
        reaper.ImGui_Dummy(ctx, 1, h)
        total = total + h + 2 * pad_y
      end
      return total
    end

    -- several chips selected (2026-10-27): the VALUE cell of a selected row is masked (violet), as the VALUE
    -- row of the chip menu is: a value is set one chip at a time
    local n_sel = 0
    for _ in pairs(S.sel) do n_sel = n_sel + 1 end
    local multi_sel = n_sel > 1
    local vis_lo, vis_hi
    for i, p in ipairs(rows) do
      drawGhosts(i)
      reaper.ImGui_TableNextRow(ctx, 0, row_h)
      -- the roll flash over the stripes while it lasts
      local fcol = flashColor(p.idx, now)
      if fcol then reaper.ImGui_TableSetBgColor(ctx, reaper.ImGui_TableBgTarget_RowBg1(), fcol) end
      reaper.ImGui_TableNextColumn(ctx)
      local x, y = reaper.ImGui_GetCursorScreenPos(ctx)
      ry[i] = y
      if y + row_h < wy or y > wy + wh then
        -- out of view (a plugin can have 900 chips): laid out only, for the rectangle
        reaper.ImGui_Dummy(ctx, 1, row_h)
        rowFader("al" .. p.idx, p.allowed == true)       -- its zone fade stays current (none when it scrolls in)
      else
        reaper.ImGui_PushID(ctx, "sr" .. p.idx)
        vis_lo = vis_lo or i
        vis_hi = i
        local sel     = S.sel[p.idx] == true
        local allowed = p.allowed == true
        local off     = p.locked == true                  -- frozen: keeps its value and settings
        local fz      = rowFader("fz" .. p.idx, off)     -- fade of its frozen overlay
        local ka      = rowFader("al" .. p.idx, allowed) -- 1 = ALLOW, 0 = BLOCK, between: changing zone (cross-fade)
        local ar      = _arrive[p.idx]                   -- a row that arrived fades in
        local aa      = ar and math.min(1, (now - ar) / ARRIVE_S) or 1
        if aa >= 1 then _arrive[p.idx] = nil else T.pushAlpha(ctx, Anim.easeInOut(aa)) end
        local a       = off and FREEZE_TXT_A or (BLOCK_TXT_A + (1 - BLOCK_TXT_A) * ka)
        local txt     = sel and SEL_TXT or T.C_TXT_PRI                       -- readouts
        local zcol    = mixHex(ZC.block.txt, ZC.allow.txt, ka)             -- the chip's color, blended while it changes zone
        local ncol    = sel and SEL_TXT or zcol                            -- the name
        local v       = S.values and S.values[p.idx]
        local cy      = y + row_h * 0.5
        local ty      = math.floor(cy - fh * 0.5)

        -- ALLOW: the row's Selectable (spanning every column, under the editors and the box), then
        -- the check box over it (submitted after it: it wins the hover)
        local cw = select(1, reaper.ImGui_GetContentRegionAvail(ctx))
        if reaper.ImGui_Selectable(ctx, "##row", sel, selflags, 0, row_h)
           and not (_box and _box.moved) then clickRow(ctx, p.idx) end
        if reaper.ImGui_IsItemClicked(ctx, 1) then
          -- right-click: the chip's menu (2026-10-27): VALUE, Randomize, own RANGE / WIDTH, Use global, Freeze,
          -- Move; on the selection when the row is selected, else on this row alone (as on a chip)
          if not sel then S.clearSel() ; S.sel[p.idx] = true end
          Chips.openContext(p.idx)
        end
        if reaper.ImGui_IsItemActivated(ctx) then boxStart(false) end
        local row_hov = reaper.ImGui_IsItemHovered(ctx)
        local bx = math.floor(x + (cw - BOX) * 0.5)
        local by = math.floor(cy - BOX * 0.5)
        reaper.ImGui_SetCursorScreenPos(ctx, bx - 4, y)
        reaper.ImGui_InvisibleButton(ctx, "##chk", BOX + 8, row_h)
        local chk_hov = reaper.ImGui_IsItemHovered(ctx)
        if reaper.ImGui_IsItemClicked(ctx, 0) and not checked then
          local list = { p.idx }
          if sel then
            list = {}
            for _, q in ipairs(S.params) do if S.sel[q.idx] then list[#list + 1] = q.idx end end   -- the whole selection
          end
          checked = { list = list, on = not allowed }
        end
        drawCheck(dl, bx, by, allowed, chk_hov, off and 0.6 or 1, ka)
        if chk_hov then
          reaper.ImGui_SetMouseCursor(ctx, reaper.ImGui_MouseCursor_Hand())
          tip_id = "sumc" .. p.idx
          tip_text = (allowed and "In ALLOW: click to move it to BLOCK" or "In BLOCK: click to move it to ALLOW")
            .. (sel and "\nSelected row: moves every selected row" or "")
        end

        -- PARAMETER: type glyph, snowflake when frozen (like the chip), name
        reaper.ImGui_TableNextColumn(ctx)
        x = reaper.ImGui_GetCursorScreenPos(ctx)
        cw = select(1, reaper.ImGui_GetContentRegionAvail(ctx))
        Chips.drawKindGlyphs(dl, { p.kind }, x + 2, cy, GLYPH_S, T.hx(ncol, 0.75 * a))
        local nx, nw = x + GLYPH_COL_W, cw - GLYPH_COL_W
        if off then
          Widgets.drawSnowflakeIcon(dl, nx + 4, cy, 9, T.hx(COL.freeze, sel and 1 or 0.8))
          nx, nw = nx + 13, nw - 13
        end
        reaper.ImGui_DrawList_AddText(dl, nx, ty, T.hx(ncol, a), fitText(ctx, p.name, nw - 2))
        if row_hov and not chk_hov then
          tip_id = "sumn" .. p.idx
          tip_text = p.name .. "   [" .. kindText(p) .. "]" .. (allowed and "" or "   in BLOCK")
            .. (off and "\nFrozen: no roll moves it and its settings are locked (right-click the chip to unfreeze)" or "")
            .. "\n\nClick: select its chip (again: deselect)   Shift-click: add to / remove from the selection"
            .. "\nRight-click: menu (randomize, own RANGE / WIDTH, use global, freeze, move)"
            .. "\nDrag from a name: select every row the rectangle crosses (Shift = add)"
        end

        -- VALUE
        reaper.ImGui_TableNextColumn(ctx)
        x, y = reaper.ImGui_GetCursorScreenPos(ctx)
        cw = select(1, reaper.ImGui_GetContentRegionAvail(ctx))
        M._cols[1] = cw
        if allowed then
          local fading = ka < 0.999                      -- just allowed: the editors fade in over the BLOCK text
          if fading then T.pushAlpha(ctx, ka) end
          local _, out = reach(p, v)
          local vcol = T.hx((out and p.included) and COL.out or txt, a)
          local multi = sel and multi_sel                  -- one of several selected rows: VALUE masked
          local ms = rowFader("ms" .. p.idx, multi)
          if drawValueCell(ctx, dl, p, cw, row_h, off or multi, vcol) then held = p.idx end
          if fz > 0 then frozenOverlay(dl, COL.freeze, x - 2, y, x + cw + 2, y + row_h, fz) end
          if ms > 0 then frozenOverlay(dl, Widgets.VI_BRD, x - 2, y, x + cw + 2, y + row_h, ms) end
          if hovering(x, y, cw) then
            tip_id = "sumv" .. p.idx
            tip_text = p.name .. "  =  " .. (S.formatValue(p.idx) or "")
              .. ((out and p.included) and "\nOutside RANGE: the next roll brings it back in" or "")
              .. (multi and ("\n%d rows selected: a VALUE is set one parameter at a time.\nClick the row alone (no Shift) to set it."):format(n_sel)
                   or off and "\nFrozen: unfreeze the chip to change it"
                   or (p.kind == "toggle" and "\nClick the switch to turn it on / off (one undo point)"
                       or "\nDrag to set it (Ctrl = fine): one undo point at the release"))
          end
          if fading then
            T.popAlpha(ctx)
            roText(ctx, dl, x, cw, y, valueText(p), T.hx(txt, a * (1 - ka)), true)
          end
        else
          -- BLOCK: the plugin's text only, centered in the row (no slider above it; 2026-10-27 evening, user: "for
          -- the block rows: I would like to try centering the value in the middle"), fading in when it has just left ALLOW
          roText(ctx, dl, x, cw, y, valueText(p), T.hx(txt, a * (1 - ka)), true)
          if hovering(x, y, cw) then
            tip_id = "sumv" .. p.idx
            tip_text = p.name .. "  =  " .. (S.formatValue(p.idx) or "") .. "\nIn BLOCK: no roll moves it; tick its box to allow it"
          end
        end

        -- RANGE and WIDTH (ALLOW rows): its own, else the global one; double-click = that axis follows the
        -- global one again (S.clearParamRange / S.clearParamWidth). An own axis draws the slider's span and
        -- handles in orange (Slider opts.col, 2026-10-13; independent axes, 2026-10-16: S.customDiff)
        reaper.ImGui_TableNextColumn(ctx)
        x, y = reaper.ImGui_GetCursorScreenPos(ctx)
        cw = select(1, reaper.ImGui_GetContentRegionAvail(ctx))
        M._cols[2] = cw
        if allowed then
          if ka < 0.999 then T.pushAlpha(ctx, ka) end     -- just allowed: its sliders fade in
          local c = S.customOf(p.idx)
          local own_r, own_w = S.customDiff(p.idx)
          do
            local _, lo, hi = S.reach(p)
            local rlo, rhi = pct(lo), pct(hi)
            local dbl = false
            local nlo, nhi = Slider.drawRange(ctx, "r" .. p.idx, "", rlo, rhi, 0, 100, cw, off, { glo, ghi },
              { h = RAIL_H, readout_w = 0, thick = THICK, handle = HANDLE, display_fn = function() return "" end,
                col = own_r and COL.custom or nil, on_default = function() dbl = true end })
            if not off then
              if dbl then S.clearParamRange(editList(p))
              elseif nlo ~= rlo or nhi ~= rhi then S.setParamRange(editList(p), nlo / 100, nhi / 100) end
            end
          end
          c = S.customOf(p.idx)
          own_r, own_w = S.customDiff(p.idx)
          local rng, _, w, lo, hi, cnt, r = reach(p, v)
          readout(dl, x, cw, y, rng, own_r, a)
          if fz > 0 then frozenOverlay(dl, COL.freeze, x - 2, y, x + cw + 2, y + row_h, fz) end
          if hovering(x, y, cw) then
            local fa, fb = S.formatValue(p.idx, lo), S.formatValue(p.idx, hi)
            local what
            if p.kind == "toggle" then what = "On/off: forced off when RANGE is below 50 %, forced on above, free across 50 %"
            elseif p.kind == "stepped" then what = ("Positions %s that the next roll can land on"):format(rng)
            else what = (fa and fb) and ("From " .. fa .. " to " .. fb) or nil end
            tip_id = "sumr" .. p.idx
            tip_text = ("RANGE %d – %d %%"):format(pct(lo), pct(hi)) .. ownText(own_r)
              .. (what and ("\n" .. what) or "")
              .. guide(sel, off, "Drag a handle, or the band to move both (Ctrl = fine)")
          end

          reaper.ImGui_TableNextColumn(ctx)
          x, y = reaper.ImGui_GetCursorScreenPos(ctx)
          cw = select(1, reaper.ImGui_GetContentRegionAvail(ctx))
          M._cols[3] = cw
          do
            local iw = pct(w)
            local dbl = false
            local nw2 = Slider.drawInline(ctx, "w" .. p.idx, "", iw, 0, 100, cw, off, gw,
              { h = RAIL_H, readout_w = 0, thick = THICK, handle = HANDLE, display_fn = function() return "" end,
                col = own_w and COL.custom or nil, on_default = function() dbl = true end })
            if not off then
              if dbl then S.clearParamWidth(editList(p))
              elseif nw2 ~= iw then S.setParamWidth(editList(p), nw2 / 100) end
            end
          end
          c = S.customOf(p.idx)
          _, own_w = S.customDiff(p.idx)
          _, _, w, _, _, cnt, r = reach(p, v)
          readout(dl, x, cw, y, pct(w) .. "%", own_w, a)
          if fz > 0 then frozenOverlay(dl, COL.freeze, x - 2, y, x + cw + 2, y + row_h, fz) end
          if hovering(x, y, cw) then
            local what
            if p.kind == "toggle" then
              what = ("On/off: RANDOMIZE switches it with a chance of WIDTH / 2, here %d %%\n(100 %% = a coin toss). MUTATE always switches it."):format(math.floor(w * 50 + 0.5))
            elseif p.kind == "stepped" then
              what = r > 0 and ("Stepped: moves by up to %d position%s (WIDTH of the positions inside RANGE, rounded)"):format(r, r == 1 and "" or "s")
                or "Stepped: WIDTH is under one position, it does not move"
            else
              what = "How far one roll may move the value from where it is, as a share of its RANGE"
            end
            tip_id = "sumw" .. p.idx
            tip_text = ("WIDTH %d %%"):format(pct(w)) .. ownText(own_w) .. "\n" .. what
              .. guide(sel, off, "Drag (Ctrl = fine)")
          end
          if ka < 0.999 then T.popAlpha(ctx) end
        elseif ka > 0.001 then
          -- just blocked: its sliders fade out, disabled (RANGE here, WIDTH in the next column)
          T.pushAlpha(ctx, ka)
          local w0, lo, hi = S.reach(p)
          Slider.drawRange(ctx, "r" .. p.idx, "", pct(lo), pct(hi), 0, 100, cw, true, { glo, ghi },
            { h = RAIL_H, readout_w = 0, thick = THICK, handle = HANDLE, display_fn = function() return "" end })
          reaper.ImGui_TableNextColumn(ctx)
          cw = select(1, reaper.ImGui_GetContentRegionAvail(ctx))
          Slider.drawInline(ctx, "w" .. p.idx, "", pct(w0), 0, 100, cw, true, gw,
            { h = RAIL_H, readout_w = 0, thick = THICK, handle = HANDLE, display_fn = function() return "" end })
          T.popAlpha(ctx)
        else
          reaper.ImGui_TableNextColumn(ctx)      -- WIDTH: empty too on a BLOCK row
        end

        if aa < 1 then T.popAlpha(ctx) end       -- the arrival fade
        reaper.ImGui_PopID(ctx)
      end
    end
    if vis_lo then _vis = { vis_lo, vis_hi } end
    local end_gh = drawGhosts(#rows + 1)     -- their height comes off the filler row below

    -- empty space under the rows (when they do not fill the table): a press there
    -- starts a rectangle at once, as on the chip zones' background (one invisible
    -- button per column: a cell clips its items); measured unscrolled (2026-10-12)
    local rest = math.floor(wy + wh - (ry[#rows] + row_h + pad_y) - 2 * pad_y - 6 - end_gh - reaper.ImGui_GetScrollY(ctx))
    if rest > 4 then
      reaper.ImGui_TableNextRow(ctx, 0, rest)
      reaper.ImGui_TableSetBgColor(ctx, reaper.ImGui_TableBgTarget_RowBg0(), 0)   -- no stripe
      for c = 0, 4 do
        reaper.ImGui_TableSetColumnIndex(ctx, c)
        local fw = select(1, reaper.ImGui_GetContentRegionAvail(ctx))
        reaper.ImGui_InvisibleButton(ctx, "##fill" .. c, math.max(1, fw), rest)
        if reaper.ImGui_IsItemActivated(ctx) then boxStart(true) end
      end
    end

    -- rectangle: every row it crosses is selected (+ the selection kept with Shift);
    -- past the header / the bottom, the table scrolls
    if _box then
      local mx, my = reaper.ImGui_GetMousePos(ctx)
      local y0 = ry[1] + _box.oy
      if reaper.ImGui_IsMouseDown(ctx, 0) then
        if not _box.moved and (math.abs(mx - _box.x) > BOX_DRAG or math.abs(my - y0) > BOX_DRAG) then
          _box.moved = true
          S.clearSel()
          for idx in pairs(_box.base) do S.sel[idx] = true end
        end
        if _box.moved then
          local y1, y2 = math.min(y0, my), math.max(y0, my)
          for j, q in ipairs(rows) do
            local hit = ry[j] - pad_y < y2 and ry[j] + row_h + pad_y > y1
            S.sel[q.idx] = (hit or _box.base[q.idx]) or nil
          end
          local sy = reaper.ImGui_GetScrollY(ctx)
          if my < hdr_bottom then
            reaper.ImGui_SetScrollY(ctx, math.max(0, sy - math.max(2, (hdr_bottom - my) * BOX_SCROLL)))
          elseif my > wy + wh then
            reaper.ImGui_SetScrollY(ctx, sy + math.max(2, (my - wy - wh) * BOX_SCROLL))
          end
          _box_last = { math.min(_box.x, mx), y1, math.max(_box.x, mx), y2,
                        clip = { wx, hdr_bottom, wx + ww, wy + wh }, t = reaper.time_precise() }
        end
      else
        _box = nil   -- released (this frame's row clicks have already seen it)
      end
    end
    -- the rectangle, in the table's window, out of the cell's clip, fading out after the release
    if _box_last then
      local b = _box_last
      local k = 1 - (reaper.time_precise() - b.t) / Chips.BOX_FADE_S
      local x1, y1 = math.max(b[1], b.clip[1]), math.max(b[2], b.clip[2])
      local x2, y2 = math.min(b[3], b.clip[3]), math.min(b[4], b.clip[4])
      if k <= 0 then
        _box_last = nil
      elseif x2 > x1 and y2 > y1 then
        reaper.ImGui_DrawList_PushClipRect(dl, b.clip[1], b.clip[2], b.clip[3], b.clip[4], false)
        T.pushAlpha(ctx, math.min(1, k))
        Chips.paintBox(dl, x1, y1, x2, y2)
        T.popAlpha(ctx)
        reaper.ImGui_DrawList_PopClipRect(dl)
      end
    end
    T.popAlpha(ctx)                        -- the rows' Show fade
    reaper.ImGui_EndTable(ctx)
  end
  reaper.ImGui_PopStyleColor(ctx, 6)
  if checked then S.setAllowedMany(checked.list, checked.on) end
  finish(held)
end

-- Ctrl+A (called by the panel in the table view): every row listed joins the selection, as the "all" tab of
-- a zone does for its chips.
function M.selectAll()
  for _, p in ipairs(_rows_last) do S.sel[p.idx] = true end
end

-- The table, in a bordered child of w x h px (the place of the two zones: same top, same bottom). Called by
-- FXRParamChips.draw each frame the table view is shown, with a plugin loaded.
function M.drawEmbedded(ctx, w, h)
  -- an edit in progress belongs to the previous plugin, or to its previous parameter numbering
  -- (a live rescan, S.rescan_seq): dropped, never committed onto another parameter (2026-10-13)
  local ek = tostring(S.fx_guid) .. "|" .. tostring(S.rescan_seq)
  local fc = reaper.ImGui_GetFrameCount(ctx)
  local back = fc ~= _last_frame + 1          -- not drawn in the frame before (chips view, blank page): stale states
  _last_frame = fc
  if ek ~= _edit_key then
    _edit_key, _val_drag = ek, nil
    back = true
  end
  if back then
    _listed, _order, _ghost, _arrive = {}, {}, {}, {}     -- another list: nothing to collapse or fade in
    rowFader  = Anim.newSectionFader(ROW_FADE_S)           -- the per-row fades belonged to the previous list
    viewFader = Anim.newSectionFader(VIEW_FADE_S)
    _pend, _top = nil, true
  end
  local Chips = require("FXRParamChips")   -- here, not at the top: FXRParamChips requires this module
  reaper.ImGui_PushStyleVar(ctx, reaper.ImGui_StyleVar_ChildRounding(),   8)
  reaper.ImGui_PushStyleVar(ctx, reaper.ImGui_StyleVar_ChildBorderSize(), 1)
  reaper.ImGui_PushStyleVar(ctx, reaper.ImGui_StyleVar_WindowPadding(),   PAD_X, PAD_Y)
  -- the frame and its tint wear the zone's color in the ALLOW / BLOCK views (as the zones of the chips view),
  -- the neutral border in the all view (2026-10-27)
  local vn = M.viewNow()
  if vn == "allow" then
    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Border(),  T.hx(ALLOW_COL, 0.30))
    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ChildBg(), T.hx(ALLOW_COL, 0.05))
  elseif vn == "block" then
    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Border(),  T.hx(BLOCK_COL, 0.30))
    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ChildBg(), T.hx(BLOCK_COL, 0.04))
  else
    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Border(),  T.hx(T.C_BORDER, 0.55))
    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ChildBg(), T.hx(T.C_BG_MAIN, 0))
  end
  local cflags = reaper.ImGui_ChildFlags_Borders and reaper.ImGui_ChildFlags_Borders() or 0
  local wflags = reaper.ImGui_WindowFlags_NoScrollbar() | reaper.ImGui_WindowFlags_NoScrollWithMouse()
  local visible = reaper.ImGui_BeginChild(ctx, "##sum_embed", w, h, cflags, wflags)
  reaper.ImGui_PopStyleColor(ctx, 2)
  reaper.ImGui_PopStyleVar(ctx, 3)
  if visible then
    if S.track and S.preset then drawContent(ctx, Chips)
    else reaper.ImGui_TextColored(ctx, T.hx(T.C_DISABLED), "No plugin loaded.") end
    reaper.ImGui_EndChild(ctx)
  end
end

return M
