-- ============================================================
--   FXRPanel.lua
--   Main panel: TARGET (FX row, then the preset row under the same header since
--   2026-10-13) → ROLL → chips (ALLOW / BLOCK)
--   ROLL section: RANGE + WIDTH sliders (one line each, same style, full
--   width), then the actions RANDOMIZE · MUTATE · UNDO · REDO. The LEARN mode is
--   a toggle at the right end of the chips' toolbar row since 2026-10-10 (drawn
--   by this module on its own row between TARGET and ROLL, drawLearnRow, since 2026-10-27).
--   A single algorithm (uniform draw within ± WIDTH of the current value, bounded
--   by RANGE); MUTATE applies it to some of the allowed parameters (a third by
--   default; right-click on the button to choose, 2026-10-10).
--   RANDOMIZE and MUTATE are greyed while no allowed parameter can move
--   (nothing allowed, every allowed chip frozen, or every allowed parameter
--   filtered out by the scan).
-- ============================================================

local M = {}

local S       = require("FXRState")
local Config  = require("FXRConfig")
local Scan    = require("FXRScan")
local Theme   = require("Theme")
local Widgets = require("Widgets")
local Advanced = require("FXRAdvanced")
local Slider  = require("Slider")
local Logger  = require("Logger")
local Chips   = require("FXRParamChips")
local PresetBar = require("FXRPresetBar")
local Anim    = require("Anim")
local T       = Theme

-- Things that appear / disappear fade (2026-10-09, user request, ReaCurve's spirit):
-- smoothstep alpha over FADE_S, and the in-flow ones (LEARN hint strip) also grow /
-- shrink in height. A new page (other FX or track, blank page) fades in like a
-- ReaCurve tab switch: from PAGE_FADE_FROM to 1 over PAGE_FADE_S, cubic in-out.
local FADE_S         = 0.2
local PAGE_FADE_S    = 0.22
local PAGE_FADE_FROM = 0.30
local fader = Anim.newSectionFader(FADE_S)

local PAL_LIME = { bg = "#1A2408", hov = "#2C3C10", txt = T.C_MRF_BASE, brd = T.C_MRF_SEL }
-- MUTATE = a secondary roll (2026-10-09, "not different enough from RANDOMIZE, and less
-- important"): neutral grey like UNDO / REDO, only its text and its DNA helix icon are lime.
local PAL_MUTATE = { bg = T.C_BG_PANEL2, hov = T.C_CFG_SEL, txt = T.C_MRF_BASE, brd = T.C_BORDER }
local PAL_VI   = { bg = Widgets.VI_BG, hov = Widgets.VI_HOV, txt = T.C_TXT_PRI, brd = Widgets.VI_BRD }
-- UI button while the plugin window is open: light grey (2026-10-09 color code: amber / gold
-- now only means a warning)
local PAL_UI_OPEN = { bg = "#3F454D", hov = "#4B525B", txt = "#FFFFFF", brd = "#D1D5DB" }

local _flash_t      = 0
local _flash_mut_t  = 0

-- ── TARGET ───────────────────────────────────────────────────
-- Header: track name, then "N params · M filtered out" at the right.
-- Row: FX combo (narrowed), UI, then the filter button [funnel M] (M = parameters
-- still filtered out) that opens the window listing the parameters the scan filtered
-- out (FXRAdvanced, FORCE). Replaces the underlined "M filtered out" link of the
-- header (2026-10-09, "too hidden", then a pill in the header that overlapped its
-- rule). Still shown when every filtered-out parameter was forced back (M = 0,
-- dimmed), so they can be unforced; absent when nothing was filtered out. Light
-- grey while the window is open (= PAL_UI_OPEN, like the UI button).
local FUNNEL_S   = 9    -- icon size
local FUNNEL_GAP = 4    -- icon → number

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

-- The first of the texts (longest first) that fits whole in max_w, "" if none does: a hint never shows
-- cut (2026-11-08, user: "cut text is not elegant").
local function pickText(ctx, list, max_w)
  for _, s in ipairs(list) do
    local w = reaper.ImGui_CalcTextSize(ctx, s)
    if w <= max_w then return s end
  end
  return ""
end

-- Track name after "TARGET" (replaces the TRACK row, 2026-10-09): the track the
-- combo lists, i.e. the selected track or the track of a plugin window focused
-- since. Picking another track loads the FX last picked there or gives a blank
-- page (FXRState), so the list and the loaded FX agree. Truncated before max_x.
local function drawTrackName(ctx, dl, sx, sy, max_x)
  local tname = Scan.trackName(S.list_track or S.track)
  local none  = tname == ""
  if none then tname = "no track" end
  local x0 = sx + 4 + reaper.ImGui_CalcTextSize(ctx, "TARGET") + 8
  local dot_w = reaper.ImGui_CalcTextSize(ctx, "· ")
  local txt = fitText(ctx, tname, max_x - 10 - x0 - dot_w)
  if txt == "" then return end
  reaper.ImGui_DrawList_AddText(dl, x0, sy, T.hx("#FFFFFF", 0.30), "·")
  reaper.ImGui_DrawList_AddText(dl, x0 + dot_w, sy, none and T.hx(T.C_DISABLED) or T.hx(T.C_CFG_BASE), txt)
  local tw = reaper.ImGui_CalcTextSize(ctx, txt)
  local fh = reaper.ImGui_GetTextLineHeight(ctx)
  local hov = reaper.ImGui_IsMouseHoveringRect(ctx, x0, sy, x0 + dot_w + tw, sy + fh)
    and reaper.ImGui_IsWindowHovered(ctx)
  Widgets.tooltipNow(ctx, "trackname", hov and ((txt ~= tname and (tname .. "\n\n") or "")
    .. "Track whose FX the list below shows: the selected track,\n"
    .. "or the track of the plugin window you focused last.") or nil)
end

local function drawTargetHeader(ctx, dl)
  local sx, sy = reaper.ImGui_GetCursorScreenPos(ctx)
  local sw     = select(1, reaper.ImGui_GetContentRegionAvail(ctx))
  Widgets.drawSectionSepRight(ctx, dl, "TARGET", nil)
  local right   = sx + sw - 4
  if not S.track then drawTrackName(ctx, dl, sx, sy, right) return end
  local dim   = T.hx(T.C_CFG_BASE, 0.55)
  -- "M filtered out" at the right end, above the filter button (2026-10-09): plain
  -- text, the button below is what opens the list
  local f_txt = ("%d filtered out"):format(S.rejected)
  local fw    = reaper.ImGui_CalcTextSize(ctx, f_txt)
  local fx0   = right - fw
  reaper.ImGui_DrawList_AddText(dl, fx0, sy, S.rejected > 0 and dim or T.hx(T.C_CFG_BASE, 0.30), f_txt)
  local fh  = reaper.ImGui_GetTextLineHeight(ctx)
  local hov = reaper.ImGui_IsMouseHoveringRect(ctx, fx0, sy, right, sy + fh)
    and reaper.ImGui_IsWindowHovered(ctx)
  Widgets.tooltipNow(ctx, "filteredcount", hov and (S.rejected > 0
    and ("%d parameters filtered out by the scan: they never show as chips.\n"
      .. "The funnel button below lists them and lets you FORCE some back."):format(S.rejected)
    or "No parameter filtered out: every one is a chip.") or nil)
  local dot_w = reaper.ImGui_CalcTextSize(ctx, " · ")
  local dot_c = T.hx("#FFFFFF", 0.30)
  reaper.ImGui_DrawList_AddText(dl, fx0 - dot_w, sy, dot_c, " · ")
  local lx = fx0 - dot_w                    -- left edge of what is drawn so far
  local n_txt = ("%d params"):format(#S.params)
  local tw    = reaper.ImGui_CalcTextSize(ctx, n_txt)
  local nx0   = lx - tw
  reaper.ImGui_DrawList_AddText(dl, nx0, sy, dim, n_txt)
  drawTrackName(ctx, dl, sx, sy, nx0)
end

-- Filter button after UI: funnel + number of parameters still filtered out.
-- Always shown (the row never jumps); greyed with no FX (funnel alone; S.skipped
-- is stale after S.clearFX, hence the S.track test) or nothing filtered out ("0"),
-- but kept clickable while the window is open so it can close it.
-- UI and filter buttons have the width of SAVE / SAVE AS (FXRPresetBar.BTN_W,
-- GAP): the FX combo and the preset combo have the same width (2026-10-09).
local function drawFilterButton(ctx, dl, w)
  local open = Advanced.open
  -- nothing filtered out but a category unchecked: still reachable, the window holds the category boxes
  local cut  = false
  for _, r in ipairs(S.rules()) do if not r.on then cut = true end end
  local none = not S.track or (#S.skipped == 0 and not cut)
  local off  = none and not open
  if Widgets.actionButton(ctx, "##filtered", w, 0, open and PAL_UI_OPEN or nil, off) then
    Advanced.open = not open
  end
  local flags = reaper.ImGui_HoveredFlags_AllowWhenDisabled and reaper.ImGui_HoveredFlags_AllowWhenDisabled() or 0
  local hov = reaper.ImGui_IsItemHovered(ctx, flags)
  local bx, by = reaper.ImGui_GetItemRectMin(ctx)
  local _, bh  = reaper.ImGui_GetItemRectSize(ctx)
  local num = S.track and tostring(S.rejected) or nil
  local nw  = num and reaper.ImGui_CalcTextSize(ctx, num) or 0
  local fh  = reaper.ImGui_GetTextLineHeight(ctx)
  local fg  = open and T.hx(PAL_UI_OPEN.txt) or T.hx(T.C_CFG_BASE, off and 0.35 or 1)
  local cw  = FUNNEL_S + (num and FUNNEL_GAP + nw or 0)
  local x0  = bx + math.floor((w - cw) / 2)
  Widgets.drawFunnelIcon(dl, x0 + FUNNEL_S / 2, by + bh / 2, FUNNEL_S, fg)
  if num then
    reaper.ImGui_DrawList_AddText(dl, x0 + FUNNEL_S + FUNNEL_GAP, by + math.floor((bh - fh) / 2),
      (S.rejected > 0 or off) and fg or (fg & 0xFFFFFF00) | math.floor((fg & 0xFF) * 0.5 + 0.5), num)
  end
  local n_forced = #S.skipped - S.rejected
  local tip
  if open then
    tip = "Close the list of filtered-out parameters"
  elseif not S.track then
    tip = "Filtered-out parameters: pick an FX first.\n"
      .. "The scan sets aside parameters with no effect, no text or duplicated names;\n"
      .. "this button lists them and lets you FORCE some back."
  elseif #S.skipped == 0 then
    tip = cut and "The scan filtered out no parameter of this plugin: a category is unchecked.\nClick to see the categories."
      or "The scan filtered out no parameter of this plugin: every one is a chip."
  elseif S.rejected == 0 then
    tip = ("All %d parameters filtered out by the scan were forced back.\n"
      .. "Click to see them and unforce some."):format(#S.skipped)
  else
    tip = ("%d parameters filtered out by the scan\n"
      .. "(no effect detected, no text at any position, duplicates…): they never show as chips.\n"
      .. "Click to review them, the rule behind each one, and FORCE some back."):format(S.rejected)
    if n_forced > 0 then tip = tip .. ("\n%d already forced back."):format(n_forced) end
  end
  Widgets.tooltipNow(ctx, "filtered", hov and tip or nil)
end

local function drawTarget(ctx, dl)
  local aw = select(1, reaper.ImGui_GetContentRegionAvail(ctx))
  -- (the track name is in the TARGET header, drawTrackName)
  local btn_w, gap = PresetBar.BTN_W, PresetBar.GAP
  local x0 = reaper.ImGui_GetCursorPosX(ctx)
  Widgets.pushComboStyle(ctx)
  reaper.ImGui_SetNextItemWidth(ctx, math.min(PresetBar.COMBO_MAX_W, aw - (btn_w + gap) * 2))   -- = preset combo
  local preview = "Select an FX…"
  local same = S.track ~= nil and S.track == S.list_track   -- loaded FX on the listed track
  local listed = false
  for _, fx in ipairs(S.fx_list) do
    if same and fx.idx == S.fx_idx then listed = true end
  end
  if S.track and S.fx_name ~= "" and (S.list_track == nil or listed) then preview = S.fx_name end
  if reaper.ImGui_BeginCombo(ctx, "##fxcombo", preview) then
    -- re-scanned on open: FX added / removed since the track was picked
    if reaper.ImGui_IsWindowAppearing(ctx) then S.refreshFXList() end
    if #S.fx_list == 0 then reaper.ImGui_TextDisabled(ctx, "(no FX on this track)") end
    for i, fx in ipairs(S.fx_list) do
      local sel = same and fx.idx == S.fx_idx
      if reaper.ImGui_Selectable(ctx, fx.name .. "##fx" .. i, sel) then
        S.selectFX(S.list_track, fx.idx)
      end
      if sel then reaper.ImGui_SetItemDefaultFocus(ctx) end
    end
    reaper.ImGui_EndCombo(ctx)
  end
  Widgets.popComboStyle(ctx)
  Widgets.tooltip(ctx, "fxcombo", "The tool follows the plugin window you last touched, and the track you select:\n"
    .. "back on a track, the FX you last picked there returns as you left it;\n"
    .. "a track with no FX, or whose FX you never picked, gives a blank page.\n"
    .. "Pick an FX here to work on it until you focus a different plugin.")
  reaper.ImGui_SameLine(ctx, PresetBar.btnX(x0, aw))   -- right edge, like SAVE / SAVE AS

  local ui_open = S.isFXUIOpen()
  if Widgets.actionButton(ctx, "UI", btn_w, 0, ui_open and PAL_UI_OPEN or nil, not S.track) then S.toggleFXUI() end
  Widgets.tooltip(ctx, "openui", ui_open and "Close the plugin window" or "Open the plugin window")
  reaper.ImGui_SameLine(ctx, 0, gap)
  drawFilterButton(ctx, dl, btn_w)
end

-- ── LEARN ──────────────────────────────────────────────────
-- A mode, not an action. From 2026-10-10 to 2026-10-27 the toggle sat at the right end of the chips
-- toolbar row (through the hooks FXRParamChips.draw takes), its hint strip under that row. Same look
-- since it ended the ROLL row: pill, faders icon, "LEARN", a small switch; armed = red fading in and
-- out, a hint saying what to do, how many parameters were added, OPEN UI when the plugin window is closed.
-- LEARN row (2026-10-27, user: "put the learn button between target and roll … important, but not as much as
-- the global randomize button. Its width must not span the whole window width"; option L1
-- of the mockup): its own row between the preset row and ROLL, the pill at the left edge, the hint (what to
-- do, OPEN UI) on the same row at its right while it is armed, so nothing moves in height.
local LEARN_W     = 180   -- width of the LEARN pill (px): the knob to fine-tune its size
local LEARN_H     = 26    -- its height = the RANDOMIZE row
local LEARN_HINT_GAP = 10 -- pill -> hint
local LEARN_ROW_GAP  = 6  -- above the row (under the preset row)
-- at its right while off, also with no FX: the longest that fits whole (pickText)
local LEARN_IDLE_TXT = {
  "Turn on, then move controls in the plugin window: each one goes to ALLOW.",
  "Turn on, then move controls in the plugin window.",
  "Touched plugin controls go to ALLOW.",
  "Touched controls go to ALLOW.",
}
local UNDO_W   = 56
local REDO_W   = 56
local MUTATE_W = 116         -- 92 until 2026-10-13, 100 until 2026-10-27: room for the amount, then the dropdown part
-- Dropdown part at the right end of MUTATE (2026-10-27 evening, user: "add a sort of triangle for the mutate
-- button since it has a dropdown menu and that is never shown, even if the randomize button shrinks a bit"):
-- a split button, a thin line then a small triangle; a LEFT click on that part opens the amount menu (so the triangle
-- keeps its promise: the chevron tried on 2026-10-13 was rejected because only the right-click opened it), a click
-- on the rest mutates, the right-click anywhere still opens the menu. RANDOMIZE gives up the 16 px.
local MUTATE_DD_W = 16
local MUTATE_ICON     = 14   -- DNA helix on MUTATE (its counterpart of RANDOMIZE's dice)
local MUTATE_ICON_GAP = 6
local MUTATE_AMT_GAP  = 6    -- px between "MUTATE" and the amount in use ("1/3"), dimmed (2026-10-13)
local LEARN_HINT = true
-- LEARN's hue = rose (2026-10-27 evening, option C1 of the mockup; user: "make the learn button stand out and be more
-- visible / attractive"): a hue of its own, worn by the pill from its off state (outline, faders, word at
-- LEARN_OFF_A, full on hover), full and breathing when armed, the hint strip too. Red (2026-10-09 → 2026-10-27)
-- is BLOCK's alone again: one color, one meaning.
local C_LEARN    = "#F472B6"   -- LEARN (pill, switch, hint strip)
local LEARN_OFF_A = 0.75       -- intensity of the pill's hue when off and not hovered
-- the off pill is filled at rest, as RANDOMIZE is (PAL_LIME: a very dark tint of its hue, lighter on hover;
-- 2026-10-27 evening, user: "add a fill like randomize has, without hover")
local LEARN_BG, LEARN_BG_HOV = "#2A0E1C", "#3F1529"
local LEARN_BLINK_HZ = 1.2     -- fades per second while armed (smooth)
local PAL_LEARN_REC = { bg = "#831843", hov = "#9D174D", txt = "#FFFFFF", brd = "#F472B6" }
-- (the "+N" learned since arming at the right of the armed hint went on 2026-11-08, user: "there is a +0
-- shown … I don't understand what it is"; the chips arriving in ALLOW say it)

-- Console faders icon: vertical rails with a fader cap at a different height each.
local FADER_POS = { 0.35, 0.75, 0.20, 0.55 }   -- cap height per fader (0 = bottom, 1 = top)
local function drawConsoleIcon(dl, x, y, col)
  local h, step, cap_w, cap_h = 13, 5, 5, 3
  x, y = math.floor(x), math.floor(y)
  for i, pos in ipairs(FADER_POS) do
    local cx = x + 2 + (i - 1) * step + 0.5
    reaper.ImGui_DrawList_AddLine(dl, cx, y, cx, y + h, col, 1)          -- rail
    local cy = math.floor(y + (1 - pos) * (h - cap_h))
    reaper.ImGui_DrawList_AddRectFilled(dl, cx - 2.5, cy, cx - 2.5 + cap_w, cy + cap_h, col, 0.5)
  end
  return 2 + (#FADER_POS - 1) * step + 3, h   -- width, height
end

-- LEARN is a mode, not an action (2026-10-09): a pill-shaped toggle. Off = outline only, faders
-- icon + "LEARN" + a small switch (knob left). Armed = the whole pill fades red in and out, switch red
-- with the knob right; the hint at its right says what to do (drawLearnRow). At the end of the chips'
-- toolbar row from 2026-10-10 to 2026-10-27, on its own row between TARGET and ROLL since.
local SW_W, SW_H = 20, 10       -- switch track
local function drawLearn(ctx, dl, has, w, bh)
  local fh = reaper.ImGui_GetTextLineHeight(ctx)
  local t  = reaper.time_precise()
  -- progressive blink: smooth sine fade in / out at LEARN_BLINK_HZ (0..1)
  local blink = 0.5 + 0.5 * math.sin(t * LEARN_BLINK_HZ * 2 * math.pi)
  reaper.ImGui_InvisibleButton(ctx, "##learn", w, bh)
  local hov = has and reaper.ImGui_IsItemHovered(ctx)
  if has and reaper.ImGui_IsItemClicked(ctx, 0) then S.setLearn(not S.learn) end
  local bx, by  = reaper.ImGui_GetItemRectMin(ctx)
  local bw, bh2 = reaper.ImGui_GetItemRectSize(ctx)
  local r   = bh2 * 0.5
  local a   = has and 1 or 0.4
  local k   = fader("learn_on", S.learn == true)   -- 0 = off look, 1 = armed look (crossfade)
  -- armed layer
  if k > 0 then
    T.pushAlpha(ctx, k)
    reaper.ImGui_DrawList_AddRectFilled(dl, bx, by, bx + bw, by + bh2, T.hx(PAL_LEARN_REC.bg, 0.55 + 0.45 * blink), r)
    reaper.ImGui_DrawList_AddRect(dl, bx - 1, by - 1, bx + bw + 1, by + bh2 + 1, T.hx(C_LEARN, 0.35 + 0.65 * blink), r + 1, 0, 2)
    T.popAlpha(ctx)
  end
  -- off layer
  if k < 1 then
    T.pushAlpha(ctx, 1 - k)
    reaper.ImGui_DrawList_AddRectFilled(dl, bx, by, bx + bw, by + bh2, T.hx(hov and LEARN_BG_HOV or LEARN_BG, a), r)
    reaper.ImGui_DrawList_AddRect(dl, bx, by, bx + bw, by + bh2, T.hx(C_LEARN, a * (hov and 1 or LEARN_OFF_A) * 0.9), r, 0, 1)
    T.popAlpha(ctx)
  end
  -- icon + label: white when armed, grey when off (drawn twice while fading)
  local col_on, col_off = T.hx("#FFFFFF", k), T.hx(C_LEARN, a * (hov and 1 or LEARN_OFF_A) * (1 - k))
  local iw = drawConsoleIcon(dl, bx + 10, by + (bh2 - 13) * 0.5, col_off)
  if k > 0 then drawConsoleIcon(dl, bx + 10, by + (bh2 - 13) * 0.5, col_on) end
  -- switch at the right end: track red / grey crossfade, knob slides left -> right
  local sx2 = bx + bw - 9 - SW_W
  local sy2 = math.floor(by + (bh2 - SW_H) * 0.5)
  local kr  = SW_H * 0.5 - 2
  reaper.ImGui_DrawList_AddRectFilled(dl, sx2, sy2, sx2 + SW_W, sy2 + SW_H, T.hx("#3A424D", a * (1 - k)), SW_H * 0.5)
  if k > 0 then reaper.ImGui_DrawList_AddRectFilled(dl, sx2, sy2, sx2 + SW_W, sy2 + SW_H, T.hx(C_LEARN, k), SW_H * 0.5) end
  local kx, ky = sx2 + SW_H * 0.5 + (SW_W - SW_H) * k, sy2 + SW_H * 0.5
  reaper.ImGui_DrawList_AddCircleFilled(dl, kx, ky, kr + 0.5, T.hx(T.C_CFG_BASE, 0.8 * a * (1 - k)))
  if k > 0 then
    reaper.ImGui_DrawList_AddCircleFilled(dl, kx, ky, kr + 0.5, T.hx("#FFFFFF", k))
    reaper.ImGui_DrawList_AddCircle(dl, kx, ky, kr + 3, T.hx(C_LEARN, 0.6 * blink * k), 16, 1)
  end
  -- label centered between the icon and the switch
  local lbl = "LEARN"
  local tw  = reaper.ImGui_CalcTextSize(ctx, lbl)
  local x0, x1 = bx + 10 + iw, sx2
  local lx, ly = x0 + math.max(3, (x1 - x0 - tw) * 0.5), by + (bh2 - fh) * 0.5
  reaper.ImGui_DrawList_AddText(dl, lx, ly, col_off, lbl)
  if k > 0 then reaper.ImGui_DrawList_AddText(dl, lx, ly, col_on, lbl) end
  if hov then reaper.ImGui_SetMouseCursor(ctx, reaper.ImGui_MouseCursor_Hand()) end
  Widgets.tooltip(ctx, "learn", S.learn
    and "LEARN is on: every control you move in the plugin window goes to ALLOW.\nClick to switch it off."
    or  "LEARN mode: switch it on, then move controls in the plugin window;\neach one you touch goes to ALLOW.")
end

-- The LEARN row: the pill, then the hint on the same row while LEARN is armed (fades in / out): what to
-- do, OPEN UI when the plugin window is closed (the message crossfades with it).
local function drawLearnRow(ctx, dl)
  local aw = select(1, reaper.ImGui_GetContentRegionAvail(ctx))
  local fh = reaper.ImGui_GetTextLineHeight(ctx)
  local sx, sy = reaper.ImGui_GetCursorScreenPos(ctx)
  drawLearn(ctx, dl, S.preset ~= nil, LEARN_W, LEARN_H)
  local k, vis = fader("learn_hint", LEARN_HINT and S.learn and S.track ~= nil)
  -- off: the same place says in grey what LEARN does (2026-11-08, user: the empty room at its right was
  -- "inelegant"; variant B of the mockup); crossfades
  -- with the armed hint; shown with no FX too, and never cut (a shorter text, 2026-11-08)
  if k < 0.999 then
    local hw = aw - LEARN_W - LEARN_HINT_GAP
    T.pushAlpha(ctx, 1 - k)
    reaper.ImGui_DrawList_AddText(dl, sx + LEARN_W + LEARN_HINT_GAP + 10, sy + math.floor((LEARN_H - fh) * 0.5),
      T.hx(T.C_DISABLED), pickText(ctx, LEARN_IDLE_TXT, hw - 16))
    T.popAlpha(ctx)
  end
  if vis and S.track then
    local hx, hw = sx + LEARN_W + LEARN_HINT_GAP, aw - LEARN_W - LEARN_HINT_GAP
    local h = LEARN_H
    T.pushAlpha(ctx, k)
    local pulse = 0.5 + 0.5 * math.sin(reaper.time_precise() * 5)
    reaper.ImGui_DrawList_AddRectFilled(dl, hx, sy, hx + hw, sy + h, T.hx(C_LEARN, 0.10), 4)
    reaper.ImGui_DrawList_AddRectFilled(dl, hx, sy, hx + 3, sy + h, T.hx(C_LEARN, 0.6 + 0.4 * pulse), 2)
    -- plugin window opened / closed: the message crossfades, OPEN UI fades in / out;
    -- u = 1 when the plugin window is open
    local u  = fader("learn_ui", S.isFXUIOpen())
    local ty = sy + math.floor((h - fh) * 0.5)
    local right = hx + hw - 6
    local bw = 74
    local txt_w = hw - 16 - (bw + 8) * (1 - u)           -- room left for the message (OPEN UI at the right)
    if u < 1 then
      reaper.ImGui_DrawList_AddText(dl, hx + 10, ty, T.hx(T.C_TXT_PRI, 0.9 * (1 - u)),
        pickText(ctx, { "Open the plugin window, then move its controls.", "Open the plugin window.", "Open its window." }, txt_w))
    end
    if u > 0 then
      reaper.ImGui_DrawList_AddText(dl, hx + 10, ty, T.hx(T.C_TXT_PRI, 0.9 * u),
        pickText(ctx, { ("Move controls in %s: each one goes to ALLOW."):format(S.fx_name),
          "Move controls in the plugin: each one goes to ALLOW.", "Move the plugin's controls.", "Move its controls." }, txt_w))
    end
    if u < 1 then
      reaper.ImGui_SetCursorScreenPos(ctx, right - bw, sy + 2)
      T.pushAlpha(ctx, 1 - u)
      -- neutral: an ordinary action, the red stays the sign that LEARN is on (2026-10-09)
      if Widgets.actionButton(ctx, "OPEN UI##learnui", bw, h - 4) and u < 0.5 then S.toggleFXUI() end
      T.popAlpha(ctx)
    end
    T.popAlpha(ctx)
  end
  reaper.ImGui_SetCursorScreenPos(ctx, sx, sy)
  reaper.ImGui_Dummy(ctx, aw, LEARN_H)
end

-- ── RANDOMIZE ────────────────────────────────────────────────
-- Sliders: RANGE and WIDTH, one line each in the same style (label, thin
-- rail, readout at the right, formats "0 – 100 %" and "100 %"), sharing their
-- label and readout columns so both rails line up, over the full width (the
-- DISCRETE / SKIP toggle was removed on 2026-10-08). Then the button row.
local ROW_GAP = 2        -- between the RANGE and WIDTH rows (+ ItemSpacing on each side)
-- RANGE / WIDTH sliders: the look of the Allowed parameters table (FXRSummary
-- THICK / HANDLE / ROW_PAD, readout in C_CFG_BASE), narrower than the window and
-- centred (2026-10-09, user request: full width was ugly)
-- GRAB = reach of a handle in px (Slider opts.grab, 2026-11-12: handles were missed; was 6, band won past it)
local SLD = { THICK = 1.6, HANDLE = 1.0, ROW_PAD = 7, W_FRAC = 0.88, RO_GAP = 8, GRAB = 10 }
local BTN_H   = 26
-- ALLOW chips with their own RANGE (resp. WIDTH) ignore that global slider: the tooltip counts them per axis
-- (the axes are independent, 2026-10-16). The orange dot that said so after the readout (2026-10-13 audit) went
-- on 2026-10-16 (user: "I don't understand what it is for"): the chips' orange corner and bar already say it.

-- Tooltip that also shows on a disabled button (to say why it is disabled).
local function btnTip(ctx, id, text)
  local flags = reaper.ImGui_HoveredFlags_AllowWhenDisabled and reaper.ImGui_HoveredFlags_AllowWhenDisabled() or 0
  Widgets.tooltipNow(ctx, id, reaper.ImGui_IsItemHovered(ctx, flags) and text or nil)
end

-- Why RANDOMIZE / MUTATE are disabled; nil when a roll can move something.
local function rollBlockReason()
  if not S.preset then return "No plugin loaded" end
  if S.counts.active > 0 then return nil end
  if S.counts.allowed == 0 then
    -- ALLOW is not empty but every allowed parameter is filtered out by a rule (a preset can allow
    -- one the rules reject): N = the allowed indexes found in S.skipped and not forced back
    local j = 0
    local al = S.preset.allowed or {}
    for _, sk in ipairs(S.skipped) do
      if al[sk.idx] and not sk.forced then j = j + 1 end
    end
    if j > 0 then
      return ("The %d allowed parameter%s %s filtered out (see the funnel button):\nforce %s back, or allow other parameters."):format(
        j, j == 1 and "" or "s", j == 1 and "is" or "are", j == 1 and "it" or "them")
    end
    return "Nothing to randomize yet: move parameters to ALLOW\n(double-click or drag a chip, or press LEARN)."
  end
  return "Every allowed parameter is frozen: unfreeze some first\n(right-click a chip, or the freeze button of ALLOW)."
end

local function doRandomize() S.randomize() ; if S.counts.active > 0 then _flash_t = reaper.time_precise() end end

-- RANDOMIZE's dice rolls on click (Widgets.DICE_ROLL_BIG, shared with the chip menu's
-- Randomize; an ease-out quad spin stopped early, turning back with the move was rejected).
local function doMutate()    S.mutate()    ; if S.counts.active > 0 then _flash_mut_t = reaper.time_precise() end end

-- MUTATE tooltip: how many parameters it moves now (S.mutateCount) and the amount in use.
local function mutateTip()
  local e, n = S.mutateAmount(), S.counts.active
  return ("Randomize %d of the %d allowed parameter%s that can move, picked at random (%s).\n"
    .. "The on/off and stepped ones it picks always change. Right-click to choose how many."):format(
    S.mutateCount(), n, n == 1 and "" or "s", e.label:lower())
end

-- Right-click menu of MUTATE (2026-10-10): one entry per Config.MUTATE_AMOUNTS with the
-- number it means for the parameters allowed now; the choice is a global setting.
local _mut_menu_req = false     -- harness: open the menu without a right-click
local function drawMutateMenu(ctx)
  local fh = reaper.ImGui_GetTextLineHeight(ctx)
  if _mut_menu_req then _mut_menu_req = false ; reaper.ImGui_OpenPopup(ctx, "##fxr_mutate_amount") end
  Widgets.pushPopupStyle(ctx)
  if reaper.ImGui_BeginPopup(ctx, "##fxr_mutate_amount") then
    reaper.ImGui_TextDisabled(ctx, "MUTATE moves")
    local cur = S.mutateAmount()
    local dl2 = reaper.ImGui_GetWindowDrawList(ctx)
    for _, e in ipairs(Config.MUTATE_AMOUNTS) do
      local on = cur.id == e.id
      if reaper.ImGui_Selectable(ctx, (on and "> " or "   ") .. e.label .. "##fxr_ma_" .. e.id, on, 0, 170, 0) then
        S.setMutateAmount(e.id)
      end
      -- what it means now, at the right of the entry
      local cnt = ("(%d)"):format(S.mutateCount(e))
      local x0, y0 = reaper.ImGui_GetItemRectMin(ctx)
      local w0, h0 = reaper.ImGui_GetItemRectSize(ctx)
      local cw = reaper.ImGui_CalcTextSize(ctx, cnt)
      reaper.ImGui_DrawList_AddText(dl2, x0 + w0 - cw - 4, y0 + (h0 - fh) * 0.5, T.hx(T.C_DISABLED), cnt)
    end
    reaper.ImGui_EndPopup(ctx)
  end
  Widgets.popPopupStyle(ctx)
end

local function drawRandomize(ctx, dl)
  local aw  = select(1, reaper.ImGui_GetContentRegionAvail(ctx))
  local has = S.preset ~= nil
  local p   = S.preset or Config.PRESET_DEFAULTS
  local fh  = reaper.ImGui_GetTextLineHeight(ctx)
  local now = reaper.time_precise()

  reaper.ImGui_Dummy(ctx, 1, 4)

  -- Columns shared by the two sliders, so both rails start and end at the same x
  local sld_w = math.floor(aw * SLD.W_FRAC)
  local row_h = fh + SLD.ROW_PAD
  local lab_w, ro_w
  do
    local w1 = reaper.ImGui_CalcTextSize(ctx, "RANGE")
    local w2 = reaper.ImGui_CalcTextSize(ctx, "WIDTH")
    local w3 = reaper.ImGui_CalcTextSize(ctx, "100 – 100 %")
    lab_w, ro_w = math.max(w1, w2) + 10, w3 + 10
  end
  local sx, sy   = reaper.ImGui_GetCursorScreenPos(ctx)
  sx = sx + math.floor((aw - sld_w) / 2)
  local mouse_up = not reaper.ImGui_IsMouseDown(ctx, 0)
  -- readout drawn here, as the table does (Slider's own one is in C_TXT_PRI); returns its right end
  local function readout(y, text)
    local x = sx + sld_w - ro_w + SLD.RO_GAP
    reaper.ImGui_DrawList_AddText(dl, x, y + (row_h - fh) * 0.5,
      has and T.hx(T.C_CFG_BASE) or T.hx(T.C_DISABLED, 0.55), text)
    local tw = reaper.ImGui_CalcTextSize(ctx, text)
    return x + tw
  end
  local function noText() return "" end
  -- ALLOW chips with their own RANGE (c.lo) / own WIDTH (c.width): the global slider does not move them
  local own_r, own_w = 0, 0
  if has then
    for _, q in ipairs(S.params) do
      if q.allowed then
        local c = S.customOf(q.idx)
        if c then
          if c.lo ~= nil then own_r = own_r + 1 end
          if c.width ~= nil then own_w = own_w + 1 end
        end
      end
    end
  end
  local function ownTip(n, what)
    if n == 0 then return "" end
    return ("\n%d ALLOW chip%s %s own %s (orange corner): this slider does not move %s."):format(
      n, n == 1 and "" or "s", n == 1 and "has its" or "have their", what, n == 1 and "it" or "them")
  end

  -- RANGE: global bounds of every roll (per preset)
  do
    local rlo = math.floor((p.range_lo or 0) * 100 + 0.5)
    local rhi = math.floor((p.range_hi or 1) * 100 + 0.5)
    local nlo, nhi = Slider.drawRange(ctx, "fxr_range", "RANGE", rlo, rhi, 0, 100, sld_w, not has, { 0, 100 },
      { h = row_h, anchor_sx = sx, label_w = lab_w, readout_w = ro_w, thick = SLD.THICK, handle = SLD.HANDLE,
        grab = SLD.GRAB, display_fn = noText })
    if has and (nlo ~= rlo or nhi ~= rhi) then S.setRange(nlo / 100, nhi / 100) end
    readout(sy, nlo .. " – " .. nhi .. " %")
    local hov = mouse_up and reaper.ImGui_IsMouseHoveringRect(ctx, sx, sy, sx + sld_w, sy + row_h)
    local tip = "Where values may end up, as a share of each parameter's travel (0 = min, 100 = max).\n"
      .. "Values are clamped into the band, then snapped to the nearest legal position:\n"
      .. "continuous stay inside, stepped take the nearest step, on/off is forced off below 50 %,\n"
      .. "forced on above 50 %, untouched when the band crosses 50 %.\n"
      .. "Drag a handle; drag the band to move both; Ctrl = fine; double-click = 0 – 100." .. ownTip(own_r, "RANGE")
    Widgets.tooltipNow(ctx, "range", hov and tip or nil)
  end
  reaper.ImGui_Dummy(ctx, 1, ROW_GAP)

  -- WIDTH (preset field `strength`, renamed in the UI on 2026-10-08)
  do
    local _, wy = reaper.ImGui_GetCursorScreenPos(ctx)
    local cur = math.floor(p.strength * 100 + 0.5)
    local v = Slider.drawInline(ctx, "fxr_strength", "WIDTH", cur, 0, 100, sld_w, not has, math.floor(Config.PRESET_DEFAULTS.strength * 100 + 0.5),
      { h = row_h, anchor_sx = sx, label_w = lab_w, readout_w = ro_w, thick = SLD.THICK, handle = SLD.HANDLE,
        grab = SLD.GRAB, display_fn = noText })
    if has and v ~= cur then S.setPresetField("strength", v / 100) end
    readout(wy, v .. " %")
    local hov = mouse_up and reaper.ImGui_IsMouseHoveringRect(ctx, sx, wy, sx + sld_w, wy + row_h)
    local tip = "How far one roll may move each value from where it is, as a share of its RANGE.\n"
      .. "100 % = anywhere within RANGE, 0 % = nothing moves. Stepped parameters move by up to WIDTH of the\n"
      .. "positions inside RANGE (rounded: none below half a position), on/off parameters flip with a\n"
      .. "probability of WIDTH / 2 (100 % = coin flip); MUTATE always changes the on/off and stepped ones it picks.\n"
      .. ("Drag; Ctrl = fine; double-click = %d %%."):format(math.floor(Config.PRESET_DEFAULTS.strength * 100 + 0.5)) .. ownTip(own_w, "WIDTH")
    Widgets.tooltipNow(ctx, "width", hov and tip or nil)
  end
  reaper.ImGui_Dummy(ctx, 1, 4)

  -- Buttons: RANDOMIZE · MUTATE · UNDO · REDO (LEARN left this row on 2026-10-10)
  local bh       = BTN_H
  local why      = rollBlockReason()       -- nil = a roll can move something
  local can_roll = why == nil
  local rnd_w    = aw - MUTATE_W - UNDO_W - REDO_W - 12
  local flash    = math.max(0, 1 - (now - _flash_t) / 0.25)
  if Widgets.actionButton(ctx, "##randomize", rnd_w, bh, PAL_LIME, not can_roll, 5) then doRandomize() end
  do
    local bx, by  = reaper.ImGui_GetItemRectMin(ctx)
    local bw, bh2 = reaper.ImGui_GetItemRectSize(ctx)
    if flash > 0 then
      reaper.ImGui_DrawList_AddRectFilled(dl, bx, by, bx + bw, by + bh2, T.hx(T.C_MRF_SEL, 0.35 * flash), 5)
    end
    local a = can_roll and 1 or 0.4
    -- no count on the label: live counts are in the ALLOW header only (2026-10-09)
    local lbl = "RANDOMIZE"
    local lw  = reaper.ImGui_CalcTextSize(ctx, lbl)
    local lx  = bx + (bw - lw) * 0.5 + 8
    local room = Widgets.diceRollRoom(bx + 4, 26, bh2, lx)
    Widgets.drawDiceIcon(dl, bx + 4, by, 26, bh2, T.hx(T.C_MRF_SEL, a), nil,
      Widgets.diceRoll(_flash_t, now, Widgets.DICE_ROLL_BIG, room))
    reaper.ImGui_DrawList_AddText(dl, lx, by + (bh2 - fh) * 0.5, T.hx(T.C_MRF_BASE, a), lbl)
  end
  btnTip(ctx, "rnd", can_roll
    and ("Randomize the %d allowed parameter%s that %s not frozen"):format(
      S.counts.active, S.counts.active == 1 and "" or "s", S.counts.active == 1 and "is" or "are")
    or why)
  reaper.ImGui_SameLine(ctx, 0, 4)
  do
    local mflash = math.max(0, 1 - (now - _flash_mut_t) / 0.25)
    local m_clicked = Widgets.actionButton(ctx, "##mutate", MUTATE_W, bh, PAL_MUTATE, not can_roll, 5)
    local bx, by  = reaper.ImGui_GetItemRectMin(ctx)
    local bw, bh2 = reaper.ImGui_GetItemRectSize(ctx)
    -- the dropdown part (right end): a left click there opens the menu instead of mutating, also while greyed
    local m_flags = reaper.ImGui_HoveredFlags_AllowWhenDisabled and reaper.ImGui_HoveredFlags_AllowWhenDisabled() or 0
    local m_hov   = reaper.ImGui_IsItemHovered(ctx, m_flags)
    local dd_x    = bx + bw - MUTATE_DD_W
    local dd_hov  = m_hov and select(1, reaper.ImGui_GetMousePos(ctx)) >= dd_x
    if has and dd_hov and reaper.ImGui_IsMouseClicked(ctx, 0) then
      reaper.ImGui_OpenPopup(ctx, "##fxr_mutate_amount")
    elseif m_clicked and not dd_hov then
      doMutate()
    end
    -- right-click, also while greyed: how many parameters MUTATE moves (menu below)
    if has and m_hov and reaper.ImGui_IsMouseClicked(ctx, 1) then
      reaper.ImGui_OpenPopup(ctx, "##fxr_mutate_amount")
    end
    if mflash > 0 then
      reaper.ImGui_DrawList_AddRectFilled(dl, bx, by, bx + bw, by + bh2, T.hx(T.C_MRF_SEL, 0.30 * mflash), 5)
    end
    -- DNA helix + label + the amount in use, centered together (the helix is MUTATE's dice). The amount
    -- ("1/3", "1"…, Config.MUTATE_AMOUNTS.short), dimmed after the word, is the only sign on the button that
    -- it is a setting (2026-10-13 audit: nothing told it is set by right-click; a chevron was tried the same
    -- evening and rejected by the user: a chevron promises a left-click menu)
    local a   = can_roll and 1 or 0.4
    local lbl = "MUTATE"
    local lw  = reaper.ImGui_CalcTextSize(ctx, lbl)
    local amt = S.mutateAmount().short or ""
    local aw2 = amt ~= "" and (MUTATE_AMT_GAP + reaper.ImGui_CalcTextSize(ctx, amt)) or 0
    local x0  = bx + (bw - MUTATE_DD_W - (MUTATE_ICON + MUTATE_ICON_GAP + lw + aw2)) * 0.5   -- centered left of the dropdown part
    do  -- the dropdown part: a thin separator, then a small triangle pointing down (brighter on hover)
      local da = has and (dd_hov and 1 or 0.7) or 0.35
      reaper.ImGui_DrawList_AddLine(dl, dd_x + 0.5, by + 5, dd_x + 0.5, by + bh2 - 5, T.hx(T.C_BORDER, da), 1)
      if dd_hov and has then
        reaper.ImGui_DrawList_AddRectFilled(dl, dd_x + 1, by + 1, bx + bw - 1, by + bh2 - 1, T.hx("#FFFFFF", 0.06), 4)
      end
      local tcx, tcy = dd_x + MUTATE_DD_W * 0.5, by + bh2 * 0.5
      reaper.ImGui_DrawList_AddTriangleFilled(dl, tcx - 3.5, tcy - 1.5, tcx + 3.5, tcy - 1.5, tcx, tcy + 2.5, T.hx(T.C_CFG_BASE, da))
    end
    -- the click spins the helix once around its axis (Widgets.HELIX_SPIN)
    local spin = Widgets.diceRoll(_flash_mut_t, now, Widgets.HELIX_SPIN)
    Widgets.drawHelixIcon(dl, x0 + MUTATE_ICON * 0.5, by + bh2 * 0.5, MUTATE_ICON, T.hx(T.C_MRF_SEL, a),
      nil, spin and spin.ang)
    local ty = by + (bh2 - fh) * 0.5
    reaper.ImGui_DrawList_AddText(dl, x0 + MUTATE_ICON + MUTATE_ICON_GAP, ty, T.hx(T.C_MRF_BASE, a), lbl)
    if amt ~= "" then
      reaper.ImGui_DrawList_AddText(dl, x0 + MUTATE_ICON + MUTATE_ICON_GAP + lw + MUTATE_AMT_GAP, ty,
        T.hx(T.C_CFG_BASE, 0.75 * a), amt)
    end
    btnTip(ctx, "mut", dd_hov and "How many parameters MUTATE moves (also right-click on the button)"
      or (can_roll and mutateTip() or why))
  end
  drawMutateMenu(ctx)
  reaper.ImGui_SameLine(ctx, 0, 4)
  -- UNDO / REDO follow REAPER's history: greyed when it has nothing to undo / redo
  local undo_lbl, redo_lbl = S.canUndo(), S.canRedo()
  if Widgets.actionButton(ctx, "UNDO", UNDO_W, bh, nil, not undo_lbl, 5) then S.undo() end
  btnTip(ctx, "undo", undo_lbl
    and ("REAPER undo (Ctrl+Z): reverts rolls, chips, freezes and settings.\nNext: " .. tostring(undo_lbl))
    or  "Nothing to undo")
  reaper.ImGui_SameLine(ctx, 0, 4)
  if Widgets.actionButton(ctx, "REDO", REDO_W, bh, nil, not redo_lbl, 5) then S.redo() end
  btnTip(ctx, "redo", redo_lbl
    and ("REAPER redo (Ctrl+Y or Ctrl+Shift+Z).\nNext: " .. tostring(redo_lbl))
    or  "Nothing to redo")
end

-- ── Keyboard shortcuts ───────────────────────────────────────
local function handleKeys(ctx)
  if not reaper.ImGui_IsWindowFocused(ctx, reaper.ImGui_FocusedFlags_RootAndChildWindows()) then return end
  -- ReaImGui forwards keys it does not capture to REAPER's global shortcuts:
  -- without this, Ctrl+Z would undo twice.
  reaper.ImGui_SetNextFrameWantCaptureKeyboard(ctx, true)
  if reaper.ImGui_IsAnyItemActive(ctx) then return end
  -- No shortcut while a popup or modal (preset bar) is open
  if reaper.ImGui_IsPopupOpen and reaper.ImGui_PopupFlags_AnyPopupId
     and reaper.ImGui_IsPopupOpen(ctx, "", reaper.ImGui_PopupFlags_AnyPopupId()) then return end
  local mods  = reaper.ImGui_GetKeyMods(ctx)
  local ctrl  = (mods & reaper.ImGui_Mod_Ctrl()) ~= 0
  local shift = (mods & reaper.ImGui_Mod_Shift()) ~= 0
  -- Space no longer rolls (2026-10-09, user request): captured with the rest of the
  -- keyboard, so it is handed back to REAPER's Transport: Play/stop.
  if not ctrl and not shift and reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_Space(), false) then
    reaper.Main_OnCommand(40044, 0)
  elseif ctrl and reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_Z(), false) then
    if shift then S.redo() else S.undo() end
  elseif ctrl and reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_Y(), false) then
    S.redo()
  end
end

-- ── Main ─────────────────────────────────────────────────────
-- Status bar: transient (2026-10-09). Messages fade after a few seconds, so a stale one
-- (e.g. counts from the load) never contradicts the live counts; hovering the bar shows
-- the last message again. Since 2026-10-13 (audit) the message does not vanish: it stays
-- at STATUS_OPTS.rest of its brightness until the next one ("Stuck: Drive (WIDTH at 0)"
-- went in six seconds, and nothing said a hover would bring it back).
local STATUS_GAP  = 6      -- px between the zones and the status bar
local STATUS_H    = 22     -- height of Widgets.drawStatusBar
local STATUS_OPTS = { ttl = 6, err_ttl = 12, fade = 1.5, rest = 0.3 }

local _page_key, _page_t = nil, -100
local _lost_seen = 0     -- S.lost_t last handled
-- Alpha of the page under the TARGET row: fades in when the FX, the track or the
-- blank page changes (and at launch), like a ReaCurve tab switch.
local function pageAlpha()
  local key = tostring(S.track) .. "|" .. tostring(S.fx_idx) .. "|" .. tostring(S.fx_ident)
  local now = reaper.time_precise()
  if key ~= _page_key then _page_key, _page_t = key, now end
  local t = math.min(1, (now - _page_t) / PAGE_FADE_S)
  if t >= 1 then return 1 end
  local e = t < 0.5 and 4 * t * t * t or 1 - (-2 * t + 2) ^ 3 / 2   -- cubic in-out (ReaCurve)
  return PAGE_FADE_FROM + (1 - PAGE_FADE_FROM) * e
end

function M.drawUI(ctx)
  local dl = reaper.ImGui_GetWindowDrawList(ctx)
  S.frame()
  -- a chip's own RANGE / WIDTH released at the global value follows the global slider again (2026-11-08)
  if not reaper.ImGui_IsMouseDown(ctx, 0) then S.settleCustom() end
  -- the loaded FX (or its track) was deleted: the State is back to a blank page with
  -- LEARN off; close the separate window too (it fades out). The right-click menu
  -- and the preset modals close themselves once their plugin is gone.
  if S.lost_t ~= _lost_seen then
    _lost_seen = S.lost_t
    Advanced.open = false
  end
  handleKeys(ctx)

  reaper.ImGui_Dummy(ctx, 1, 2)
  drawTargetHeader(ctx, dl)
  drawTarget(ctx, dl)

  local pa = pageAlpha()
  if pa < 1 then T.pushAlpha(ctx, pa) end
  -- the preset row right under the FX row, under the same TARGET header (2026-10-13 audit, user choice:
  -- three section headers and two identical combo rows stood between the top and the chips; the preset
  -- belongs to the FX above it, its "PRESET" header said nothing the combo does not)
  reaper.ImGui_Dummy(ctx, 1, 1)
  PresetBar.draw(ctx, dl)
  -- LEARN on its own row, between the preset row and ROLL (2026-10-27)
  reaper.ImGui_Dummy(ctx, 1, LEARN_ROW_GAP)
  drawLearnRow(ctx, dl)

  reaper.ImGui_Dummy(ctx, 1, 4)
  Widgets.drawSectionSep(ctx, dl, "ROLL")      -- was "RANDOMIZE", same word as the button (2026-10-09)
  drawRandomize(ctx, dl)

  reaper.ImGui_Dummy(ctx, 1, 8)
  -- the PARAMETERS area (the zones, or the table view) fills the height down to the status bar: gap + bar + their
  -- spacing; the toolbar row (view switch, Find, Show, Sort) and the area are FXRParamChips'
  local sp_y = select(2, reaper.ImGui_GetStyleVar(ctx, reaper.ImGui_StyleVar_ItemSpacing()))
  Chips.draw(ctx, dl, STATUS_GAP + sp_y + STATUS_H + 1, nil)   -- (LEARN left the toolbar row on 2026-10-27)
  if pa < 1 then T.popAlpha(ctx) end

  reaper.ImGui_Dummy(ctx, 1, STATUS_GAP)
  Widgets.drawStatusBar(ctx, dl, STATUS_OPTS)

  Advanced.draw(ctx)   -- separate window, no-op while closed
end

-- Self-test hook: start the RANDOMIZE dice roll animation without rolling.
function M._rollDice() _flash_t = reaper.time_precise() ; _flash_mut_t = _flash_t end
-- Self-test hook: open the MUTATE amount menu without a right-click.
function M._openMutateMenu() _mut_menu_req = true end

return M
