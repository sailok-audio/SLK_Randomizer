-- ============================================================
--   FXRAdvanced.lua
--   Separate "Filtered-out parameters" window, same custom title bar as
--   the main window, opened by the filter button after UI (FXRPanel): the
--   parameters the qualification filtered out, the rule behind each one,
--   and FORCE to bring some back as chips, per plugin.
--   Reworked on 2026-10-09 on the model of the "Allowed parameters" table
--   (FXRSummary), user request ("the color code is not respected"):
--     - filter row like the chips': "Find by name…" (every typed word must
--       be in the name, Esc clears it, × fades in); the "Rule:" combo that doubled the
--       "Filter out:" row below went on 2026-10-13 (audit: one control for one state);
--     - toolbar: one Force / Unforce toggle that follows the selection (the
--       selected rows, or every listed row when none is: "(3)" / "(all)");
--     - rows: selected = violet (as the chips and the table), plain click =
--       this row, Shift = add / remove, rectangle from a name or from the
--       empty space under the rows (Shift at the start = add), Esc clears;
--       a small switch per row in FORCE (on a selected row it switches the
--       whole selection). No more violet buttons, no Ctrl / range click.
--   Under the title (2026-10-13): the "Filter out:" row, one check box per category of FXRQualify
--   (the eight of Qualify.RULE_ORDER, read through S.rules(); global setting). Checked = the
--   category is filtered out; unchecked = exactly its parameters are chips. Next to each box: the
--   category name (a tab: click = list its parameters, click again = all; lit like the Show tabs
--   of the chips' toolbar) and the number of parameters of this
--   plugin it holds. The selection here is UI-only (these parameters are not chips).
--   While a category is listed (evening of 2026-10-13, "not pronounced enough to understand that
--   only this category is shown"): its tab is stronger than the Show tabs (white fill 0.16, white
--   name, solid 2 px bar), every other name and count drops to the dimmed level of an unchecked
--   category (boxes stay plain), and the title ends with "· showing <category>".
--   Talks to FXRState only (+ drawing helpers of FXRParamChips).
-- ============================================================

local M = {}
local S        = require("FXRState")
local Qualify  = require("FXRQualify")
local T        = require("Theme")
local Widgets  = require("Widgets")
local TitleBar = require("TitleBar")
local Anim     = require("Anim")

M.open = false

local WIN_TITLE = "SLK_Randomizer — Filtered-out parameters"
local WIN_W, WIN_H = 680, 440
local ROW_PAD   = 7          -- row height = text line + this (= the table)
local SEL_TXT   = "#DDD6FE"  -- selected row text (= a selected chip)
local GAP       = 4
local BAR_H_PAD = 8          -- toolbar button height = text line + this
local FORCE_W   = 56         -- FORCE column
local SW_W, SW_H = 26, 14    -- FORCE switch (= the table's on/off switch, neutral colors:
                             -- lime means "randomize", 2026-10-09 color code)
local SW_ON     = "#9CA3AF"
local BOX_DRAG  = 4          -- px before a press on a name becomes a rectangle
local BOX_SCROLL = 0.25      -- auto-scroll speed past the top / bottom (× px outside)

-- Short category names ("Filter out:" row, RULE column, the title's "showing"); the full text of
-- Qualify.RULES is the tooltip. The order of the row is Qualify.RULE_ORDER (through S.rules()).
local RULE_SHORT = {
  prefix    = "Technical prefix",
  meta      = "REAPER bypass / wet / delta",   -- REAPER's three only (2026-10-16)
  bypass    = "Plugin bypass",                 -- the plugin's own, a category apart (2026-10-16)
  midi      = "MIDI / generic name",
  notauto   = "Hidden by the plugin",
  text      = "Says nothing",
  range     = "Zero range",
  duplicate = "Duplicate name",
}
-- "Filter out:" row, one item per category: check box (BOX px, neutral like the table's switch),
-- name + count as a tab (TAB_PAD each side). GAP between items, BOX_GAP box -> tab, TXT_GAP name ->
-- count, PAD = row height - text line, DIM = opacity of the name and the count when the category is
-- unchecked, and, while a category is listed, of every other one (one level, never stacked),
-- BOX_ON (BOX_ON_HOV hovered) = fill of a checked box. The tab of the category listed is stronger
-- than the Show tabs (2026-10-13 evening): SHOWN_TINT = opacity of its white fill, SHOWN_TXT = color
-- of its name, SHOWN_BAR = opacity of its 2 px bar (T.C_TXT_PRI).
local RL = { GAP = 11, BOX = 13, BOX_R = 3, BOX_GAP = 2, TAB_PAD = 5, TXT_GAP = 5, PAD = 4, DIM = 0.45,
             BOX_ON = "#2B3340", BOX_ON_HOV = "#364152",
             SHOWN_TINT = 0.16, SHOWN_TXT = "#FFFFFF", SHOWN_BAR = 1 }
-- The tab look of a category name = the Show tabs of the chips' toolbar (FXRParamChips drawTab with
-- no zone, TOG_* there; drawn again here, that file is not touched), except the tab of the category
-- listed (RL.SHOWN_*): hover tint, corner radius and bar height are theirs.
local TOG_ROUND, TOG_HOV_TINT, TOG_BAR_H = 2, 0.06, 2

local _filter  = ""
local _words   = { neg = {} }   -- _filter lower-cased, split on whitespace; .neg = "-word" exclusions
local _rule    = "all"       -- the category listed (a name of the "Filter out:" row; "all" = every one)
-- Forced filter (2026-10-27 evening, user: "a filter to show only the parameters that are forced or those that
-- are not"): three exclusive tabs after the Find field, all · forced · filtered out (the not forced).
local _forced  = "all"       -- "all" | "forced" | "out"
-- A change of the category listed or of the forced filter waits in _pend while the rows dissolve, then applies and
-- the new rows fade in (2026-10-27 evening, user: "the same smooth transition principle for the filtered out
-- parameters", as the table's views); the tabs read _pend and light up at the click. Find stays immediate (as the
-- chips' name filter).
local _pend    = nil         -- { rule, forced }
local rowsFade = Anim.newSectionFader(0.15)
local FORCED_VIEWS = {
  { id = "all",    label = "all",          tip = "Every parameter of the list" },
  { id = "forced", label = "forced",       tip = "Only the parameters forced back as chips" },
  { id = "out",    label = "filtered out", tip = "Only the parameters still filtered out (not chips)" },
}
-- A forced row stands out (same evening, user: "that the rows that are forced be highlighted in another
-- color", then "make it a green highlight"): a light tint over the whole row and a bar at its left edge, in
-- the green of ALLOW / an active chip (a light grey of a BLOCK chip for an hour: not visible enough).
local FORCED_COL   = "#22C55E"   -- = the ALLOW green (ZC.allow)
local FORCED_TINT  = 0.22        -- row fill (0.10 on the first evening: "too dark, hard to see")
local FORCED_TXT   = "#86EFAC"   -- the name of a forced row: the text green of an ALLOW chip
local FORCED_BAR_W = 3           -- bar at the left edge of the row (px)
local _sel     = {}          -- { [idx] = true } selected rows (UI only)
local _box      = nil        -- rectangle in progress { x, oy, base, moved } (as FXRSummary)
local _box_last = nil        -- last rectangle, fading out after the release
local _top      = false      -- the filter or the category listed changed: the table goes back to its top row
local _tip_last = nil
local _state   = { collapsed = false, dock_enabled = false, hover_time = nil }
local _saved_h = WIN_H
local _expand  = 0
local fade     = Anim.newSectionFader(0.2)

local function ruleShort(r) return RULE_SHORT[r] or r end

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

-- fitText on a .. b, returned as the two pieces to draw in two colors: head .. tail == fitText(a .. b).
-- The cut (and its "…") stays where fitText puts it: in a (tail empty) or in b.
local function fitTwo(ctx, a, b, max_w)
  local t = fitText(ctx, a .. b, max_w)
  if t == a .. b then return a, b end
  local kept = #t - #"…"                   -- bytes of a .. b kept before the "…" (< 0: nothing fits)
  if kept <= #a then return t, "" end
  return a, t:sub(#a + 1)
end

local function setFilter(text)
  _filter = text
  _words = { neg = {} }
  for w in text:lower():gmatch("%S+") do
    -- "-word" excludes (2026-10-10, same rule as the chips' filter); a lone "-" is ignored
    if w:sub(1, 1) == "-" then
      if #w > 1 then _words.neg[#_words.neg + 1] = w:sub(2) end
    else
      _words[#_words + 1] = w
    end
  end
  _sel = {}
  _top = true     -- the matches start at the top (2026-10-12, as the chip zones)
end

-- Lists one category ("all" = every category), from the combo or from a name of the "Filter out:"
-- row. Same as a filter change: no selection, the table back to its top row.
local function setRule(id)
  _rule = id
  _sel = {}
  _top = true
end

-- The category and the forced filter as they will be (a change waiting for the rows' dissolve), and the requests.
local function ruleNow()   return _pend and _pend.rule or _rule end
local function forcedNow() return _pend and _pend.forced or _forced end
local function requestRule(id)
  if id ~= ruleNow() then _pend = { rule = id, forced = forcedNow() } end
end
local function requestForced(id)
  if id ~= forcedNow() then _pend = { rule = ruleNow(), forced = id } end
end

-- The forced filter: the selected rows it hides are deselected, the others stay (the rule of the chips and
-- the table since 2026-10-27 evening: the selection follows the filters).
local function setForced(id)
  if id == _forced then return end
  _forced = id
  for _, sk in ipairs(S.skipped) do
    if _sel[sk.idx] and not ((id == "all") or (id == "forced") == (sk.forced == true)) then _sel[sk.idx] = nil end
  end
  _top = true
end

-- Every typed word must be in the name, anywhere, none of the "-words" (the chips'
-- filter), and the rule must be the one picked in "Rule:".
local function matches(sk)
  if _rule ~= "all" and sk.rule ~= _rule then return false end
  if _forced == "forced" and not sk.forced then return false end
  if _forced == "out" and sk.forced then return false end
  local name = sk.name:lower()
  for _, w in ipairs(_words) do
    if not name:find(w, 1, true) then return false end
  end
  for _, w in ipairs(_words.neg) do
    if name:find(w, 1, true) then return false end
  end
  return true
end

local function visibleList()
  local l = {}
  for _, sk in ipairs(S.skipped) do if matches(sk) then l[#l + 1] = sk end end
  return l
end

local function selectedIdx(rows)
  local l = {}
  for _, sk in ipairs(rows) do if _sel[sk.idx] then l[#l + 1] = sk.idx end end
  return l
end

-- Same as a click on a chip: plain = this row only, Shift = add / remove.
local function clickRow(ctx, idx)
  if (reaper.ImGui_GetKeyMods(ctx) & reaper.ImGui_Mod_Shift()) ~= 0 then
    _sel[idx] = (not _sel[idx]) or nil
  else
    _sel = { [idx] = true }
  end
end

-- Switch of the FORCE column (knob right = on = forced back as a chip). Returns true when clicked.
-- (The "Filter out:" row has check boxes instead: there, checked = filtered out, the opposite of
-- a chip, and two meanings of one switch in one window read badly.)
local function drawSwitch(ctx, dl, x, y, row_h, on)
  local sy = math.floor(y + (row_h - SW_H) * 0.5)
  reaper.ImGui_SetCursorScreenPos(ctx, x, sy)
  local clicked = reaper.ImGui_InvisibleButton(ctx, "##sw", SW_W, SW_H)
  local hov = reaper.ImGui_IsItemHovered(ctx)
  local r, kr = SW_H * 0.5, SW_H * 0.5 - 2.5
  if on then
    reaper.ImGui_DrawList_AddRectFilled(dl, x, sy, x + SW_W, sy + SW_H, T.hx(SW_ON, hov and 1 or 0.85), r)
    reaper.ImGui_DrawList_AddCircleFilled(dl, x + SW_W - r, sy + r, kr, T.hx("#FFFFFF"))
  else
    reaper.ImGui_DrawList_AddRectFilled(dl, x, sy, x + SW_W, sy + SW_H, T.hx(hov and "#4B5563" or "#3A424D"), r)
    reaper.ImGui_DrawList_AddCircleFilled(dl, x + r, sy + r, kr, T.hx(T.C_CFG_BASE, 0.85))
  end
  if hov then reaper.ImGui_SetMouseCursor(ctx, reaper.ImGui_MouseCursor_Hand()) end
  return clicked
end

-- ── "Filter out:" row (2026-10-13) ──────────────────────────
-- Items follow each other on a line and wrap when the width runs out. st = { used, line_w }.
local function flowStart(ctx, st, w)
  if st.used > 0 and st.used + RL.GAP + w <= st.line_w then
    reaper.ImGui_SameLine(ctx, 0, RL.GAP)
    st.used = st.used + RL.GAP + w
  else
    st.used = w      -- first item, or no room left: a new line
  end
end

local function plural(n, one, many) return n == 1 and one or many end

-- Check box of a category: BOX px, rounded, neutral like the table's switch (lime means "randomize").
-- Unchecked = empty box with an SW_ON border; checked = dark fill, base-colored border, white tick.
-- A faint fill on hover. (x, y) = its top-left corner.
local function drawCheck(dl, x, y, on, hov)
  local B = RL.BOX
  if on then
    reaper.ImGui_DrawList_AddRectFilled(dl, x, y, x + B, y + B, T.hx(hov and RL.BOX_ON_HOV or RL.BOX_ON), RL.BOX_R)
    reaper.ImGui_DrawList_AddRect(dl, x, y, x + B, y + B, T.hx(T.C_CFG_BASE), RL.BOX_R, 0, 1)
    reaper.ImGui_DrawList_PathLineTo(dl, x + B * 0.23, y + B * 0.50)
    reaper.ImGui_DrawList_PathLineTo(dl, x + B * 0.43, y + B * 0.70)
    reaper.ImGui_DrawList_PathLineTo(dl, x + B * 0.77, y + B * 0.31)
    reaper.ImGui_DrawList_PathStroke(dl, T.hx("#FFFFFF"), 0, 1.6)
  else
    if hov then reaper.ImGui_DrawList_AddRectFilled(dl, x, y, x + B, y + B, T.hx("#FFFFFF", TOG_HOV_TINT), RL.BOX_R) end
    reaper.ImGui_DrawList_AddRect(dl, x, y, x + B, y + B, T.hx(SW_ON, hov and 1 or 0.85), RL.BOX_R, 0, 1)
  end
end

-- Highlight of a category name = drawTab of the chips' toolbar with no zone (the Show tabs): hover =
-- faint white fill and base-colored text; shown (the category listed) = stronger than a Show tab:
-- white fill RL.SHOWN_TINT, white name, a solid 2 px bar under it (x + 2 .. x + w - 2). Otherwise
-- the text is the base color at opacity a (RL.DIM when the category is unchecked or another one is
-- listed), back to full on hover. Returns the text color.
local function drawNameTab(dl, x, y1, w, y2, shown, hov, a)
  if shown or hov then
    reaper.ImGui_DrawList_AddRectFilled(dl, x, y1, x + w, y2, T.hx("#FFFFFF", shown and RL.SHOWN_TINT or TOG_HOV_TINT), TOG_ROUND)
  end
  if shown then
    reaper.ImGui_DrawList_AddRectFilled(dl, x + 2, y2 - TOG_BAR_H, x + w - 2, y2, T.hx(T.C_TXT_PRI, RL.SHOWN_BAR), 1)
    return T.hx(RL.SHOWN_TXT)
  end
  return hov and T.hx(T.C_CFG_BASE) or T.hx(T.C_CFG_BASE, a)
end

-- Tooltip of a category: what the rule is, how many parameters it holds, what the box does.
local function ruleTip(r, shown)
  local n = r.count
  return (Qualify.RULES[r.id] or r.label or r.id) .. "\n\n"
    .. (n == 0 and "none in this plugin" or ("%d %s in this category"):format(n, plural(n, "parameter", "parameters")))
    .. "\nChecked: filtered out · unchecked: chips (every plugin)\n"
    .. (shown and "Click again for all categories" or "Click the name to list them")
end

-- One category: check box + name + count. The box (true when clicked) checks / unchecks the
-- category; the name or the count lists its parameters at once. r = an entry of S.rules().
local function ruleItem(ctx, dl, st, r)
  local row_h = reaper.ImGui_GetTextLineHeight(ctx) + RL.PAD
  local label = ruleShort(r.id)
  local cs    = tostring(r.count)
  local lw    = reaper.ImGui_CalcTextSize(ctx, label)
  local cw    = reaper.ImGui_CalcTextSize(ctx, cs)
  local box_w = RL.BOX + RL.BOX_GAP
  local tab_w = RL.TAB_PAD * 2 + lw + RL.TXT_GAP + cw
  local w     = box_w + tab_w
  flowStart(ctx, st, w)
  local x, y = reaper.ImGui_GetCursorScreenPos(ctx)
  -- hit areas first, drawing after (the tab is lit as it is after the click)
  reaper.ImGui_PushID(ctx, "rule_" .. r.id)
  local clicked = reaper.ImGui_InvisibleButton(ctx, "##box", box_w, row_h)
  local box_hov = reaper.ImGui_IsItemHovered(ctx)
  reaper.ImGui_SetCursorScreenPos(ctx, x + box_w, y)
  local tab_clicked = reaper.ImGui_InvisibleButton(ctx, "##tab", tab_w, row_h)
  local tab_hov = reaper.ImGui_IsItemHovered(ctx)
  reaper.ImGui_PopID(ctx)
  if tab_clicked then requestRule(ruleNow() == r.id and "all" or r.id) end
  if box_hov or tab_hov then reaper.ImGui_SetMouseCursor(ctx, reaper.ImGui_MouseCursor_Hand()) end
  reaper.ImGui_SetCursorScreenPos(ctx, x, y)
  reaper.ImGui_Dummy(ctx, w, row_h)

  local shown = ruleNow() == r.id
  -- a = opacity of the name and the count: RL.DIM when the category is unchecked, and also while
  -- another category is listed (one level, no stacking); the box stays plain and clickable
  local a  = (r.on and (shown or ruleNow() == "all")) and 1 or RL.DIM
  local tx = x + box_w
  drawCheck(dl, x, y + math.floor((row_h - RL.BOX) * 0.5), r.on, box_hov)
  local ncol = drawNameTab(dl, tx, y, tab_w, y + row_h, shown, tab_hov, a)
  local ty = y + math.floor(RL.PAD * 0.5)
  reaper.ImGui_DrawList_AddText(dl, tx + RL.TAB_PAD, ty, ncol, label)
  reaper.ImGui_DrawList_AddText(dl, tx + RL.TAB_PAD + lw + RL.TXT_GAP, ty,
    T.hx(T.C_DISABLED, r.count == 0 and a * 0.6 or a), cs)
  local hov = reaper.ImGui_IsMouseHoveringRect(ctx, x, y, x + w, y + row_h) and reaper.ImGui_IsWindowHovered(ctx)
  Widgets.tooltipNow(ctx, "rl_" .. r.id, hov and ruleTip(r, shown) or nil)
  return clicked
end

-- The "Filter out:" row: one check box per category (global setting), in the order of
-- Qualify.RULE_ORDER. Drawn even when nothing is filtered out: an unchecked category must be
-- checkable again.
local function drawRuleLines(ctx)
  local dl = reaper.ImGui_GetWindowDrawList(ctx)
  reaper.ImGui_TextColored(ctx, T.hx(T.C_DISABLED, 0.9), "Filter out:")
  Widgets.tooltip(ctx, "rl_row", "A parameter goes to the first category that matches, left to right.\n"
    .. "Checked = filtered out, for every plugin. Click a name to list its parameters.")
  local st = { used = 0, line_w = select(1, reaper.ImGui_GetContentRegionAvail(ctx)) }
  local click
  for _, r in ipairs(S.rules()) do
    if ruleItem(ctx, dl, st, r) then click = { id = r.id, on = not r.on } end
  end
  if click then S.setRuleOn(click.id, click.on) end    -- after the loop: the list is rebuilt
  reaper.ImGui_Dummy(ctx, 1, 4)
end

-- ── Filter row: the name filter ─────────────────────────────
-- (The "Rule:" combo that stood after it until 2026-10-13 listed one category, which the names of the
-- "Filter out:" row do as well: one control for one state, the row stays.)
-- Returns true while the name filter is being typed in.
local function drawFilterRow(ctx)
  -- a category picked in the row stays picked while it holds nothing (unchecked, or none in this
  -- plugin); a stale id (a rule this window does not know) goes back to "all"
  local order = {}
  for _, r in ipairs(S.rules()) do order[r.id] = true end
  if _rule ~= "all" and not order[_rule] then _rule = "all" end

  local avail_w = select(1, reaper.ImGui_GetContentRegionAvail(ctx))
  local clear_a = fade("fclear", _filter ~= "")
  local clear_w = (_filter ~= "" or clear_a > 0.001) and 24 or 0
  -- the forced filter's tabs at the right end of the row (their width, counts included)
  local n_forced, n_out = 0, 0
  for _, sk in ipairs(S.skipped) do if sk.forced then n_forced = n_forced + 1 else n_out = n_out + 1 end end
  local counts = { all = #S.skipped, forced = n_forced, out = n_out }
  local tabs, tabs_w = {}, 8
  for i, v in ipairs(FORCED_VIEWS) do
    local lw = reaper.ImGui_CalcTextSize(ctx, v.label)
    local cw = reaper.ImGui_CalcTextSize(ctx, tostring(counts[v.id]))
    tabs[i] = { v = v, lw = lw, cw = cw, w = 2 * RL.TAB_PAD + lw + RL.TXT_GAP + cw }
    tabs_w = tabs_w + tabs[i].w + (i > 1 and GAP or 0)
  end
  local filt_w  = avail_w - (clear_w > 0 and clear_w + GAP or 0) - tabs_w - GAP
  local iflags = reaper.ImGui_InputTextFlags_EscapeClearsAll and reaper.ImGui_InputTextFlags_EscapeClearsAll() or 0
  Widgets.pushInputStyle(ctx)
  reaper.ImGui_SetNextItemWidth(ctx, math.max(40, filt_w))
  -- "Find", as the chips' field (2026-10-13): "filter" is the word of the qualification in this window
  local changed, buf = reaper.ImGui_InputTextWithHint(ctx, "##advfilter", "Find by name…", _filter, iflags)
  local typing = reaper.ImGui_IsItemActive(ctx)
  Widgets.popInputStyle(ctx)
  if changed then setFilter(buf) end
  Widgets.tooltip(ctx, "advfilter", "Show only the parameters whose name contains every word typed here.\nA word starting with - excludes: \"freq -lfo\". Esc clears it.\nClick a category name above to list one category.")
  if clear_w > 0 then
    reaper.ImGui_SameLine(ctx, 0, GAP)
    T.pushAlpha(ctx, clear_a)
    if Widgets.actionButton(ctx, "×##advfclear", clear_w, 0) and _filter ~= "" then setFilter("") end
    T.popAlpha(ctx)
  end
  -- all · forced · filtered out: exclusive tabs in a frame as tall as the field, the look of the category
  -- names above (drawNameTab: the tab listed is lit, the others dim); each with its count
  reaper.ImGui_SameLine(ctx, 0, GAP)
  do
    local dl = reaper.ImGui_GetWindowDrawList(ctx)
    local fh = reaper.ImGui_GetTextLineHeight(ctx)
    local fr_h = reaper.ImGui_GetFrameHeight(ctx)
    local x0, y0 = reaper.ImGui_GetCursorScreenPos(ctx)
    reaper.ImGui_DrawList_AddRectFilled(dl, x0, y0, x0 + tabs_w, y0 + fr_h, T.hx(T.C_BG_PANEL2, 0.6), 3)
    reaper.ImGui_DrawList_AddRect(dl, x0, y0, x0 + tabs_w, y0 + fr_h, T.hx(T.C_BORDER), 3, 0, 1)
    local y1 = y0 + math.floor((fr_h - fh - 2) * 0.5)
    local y2 = y1 + fh + 2
    local x = x0 + 4
    for i, t in ipairs(tabs) do
      if i > 1 then x = x + GAP end
      reaper.ImGui_SetCursorScreenPos(ctx, x, y1)
      reaper.ImGui_InvisibleButton(ctx, "##advforced_" .. t.v.id, t.w, y2 - y1)
      local hov = reaper.ImGui_IsItemHovered(ctx)
      if reaper.ImGui_IsItemClicked(ctx, 0) then requestForced(t.v.id) end
      if hov then reaper.ImGui_SetMouseCursor(ctx, reaper.ImGui_MouseCursor_Hand()) end
      Widgets.tooltip(ctx, "advforced_" .. t.v.id, ("%s: %d"):format(t.v.tip, counts[t.v.id]))
      local shown = forcedNow() == t.v.id
      local col = drawNameTab(dl, x, y1, t.w, y2, shown, hov, 0.7)
      reaper.ImGui_DrawList_AddText(dl, x + RL.TAB_PAD, y1 + 1, col, t.v.label)
      reaper.ImGui_DrawList_AddText(dl, x + RL.TAB_PAD + t.lw + RL.TXT_GAP, y1 + 1,
        T.hx(T.C_DISABLED, shown and 1 or 0.8), tostring(counts[t.v.id]))
      x = x + t.w
    end
    reaper.ImGui_SetCursorScreenPos(ctx, x0, y0)
    reaper.ImGui_Dummy(ctx, tabs_w, fr_h)
  end
  reaper.ImGui_Dummy(ctx, 1, 2)
  return typing
end

-- ── Toolbar: Force / Unforce, following the selection ─────────
local function drawToolbar(ctx, rows)
  local fh = reaper.ImGui_GetTextLineHeight(ctx)
  local targets = selectedIdx(rows)
  local all = #targets == 0
  if all then for _, sk in ipairs(rows) do targets[#targets + 1] = sk.idx end end
  local forced = {}
  for _, sk in ipairs(rows) do forced[sk.idx] = sk.forced end
  local all_forced = #targets > 0
  for _, idx in ipairs(targets) do if not forced[idx] then all_forced = false break end end
  local scope = all and "(all)" or ("(" .. #targets .. ")")
  local whom  = all and (#rows == #S.skipped and "every row (no row selected)"
                                             or "every listed row (no row selected)")
                    or (("the %d selected row%s"):format(#targets, #targets == 1 and "" or "s"))
  local lbl = (all_forced and "Unforce " or "Force ") .. scope
  local bw  = reaper.ImGui_CalcTextSize(ctx, lbl) + 22
  if Widgets.actionButton(ctx, lbl .. "##advforce", bw, fh + BAR_H_PAD, nil, #targets == 0, 4) then
    S.setForceMany(targets, not all_forced)
  end
  local flags = reaper.ImGui_HoveredFlags_AllowWhenDisabled and reaper.ImGui_HoveredFlags_AllowWhenDisabled() or 0
  if reaper.ImGui_IsItemHovered(ctx, flags) then
    Widgets.tooltipNow(ctx, "advforce", #targets == 0 and "Nothing listed: change the filter"
      or all_forced and ("Unforce " .. whom .. ": they leave the chips and are filtered out again")
      or ("Force " .. whom .. " back as chips (they arrive in BLOCK). Saved per plugin."))
  else
    Widgets.tooltipNow(ctx, "advforce", nil)
  end
  reaper.ImGui_Dummy(ctx, 1, 1)
end

-- ── Content ─────────────────────────────────────────────────
-- Title line: plugin and counts, then, while one category is listed, "· showing <category>" in the
-- brighter color (2026-10-13 evening: the lit tab alone did not say that the table holds only that
-- category). Two colors = the two pieces of one truncated text (fitTwo), one item for the tooltip.
local function drawTitle(ctx)
  local fh = reaper.ImGui_GetTextLineHeight(ctx)
  local aw = select(1, reaper.ImGui_GetContentRegionAvail(ctx))
  local n_forced = #S.skipped - S.rejected
  local base = ("%s — %d filtered out"):format(S.fx_name, S.rejected)
    .. (n_forced > 0 and (" · %d forced back"):format(n_forced) or "")
  local view = _rule ~= "all" and (" · showing " .. ruleShort(_rule)) or ""
  local head, tail = fitTwo(ctx, base, view, aw)
  local dl = reaper.ImGui_GetWindowDrawList(ctx)
  local x, y = reaper.ImGui_GetCursorScreenPos(ctx)
  local hw = reaper.ImGui_CalcTextSize(ctx, head)
  local tw = reaper.ImGui_CalcTextSize(ctx, tail)
  reaper.ImGui_Dummy(ctx, hw + tw, fh)
  reaper.ImGui_DrawList_AddText(dl, x, y, T.hx(T.C_CFG_BASE), head)
  if tail ~= "" then reaper.ImGui_DrawList_AddText(dl, x + hw, y, T.hx(T.C_TXT_PRI), tail) end
  Widgets.tooltip(ctx, "advtitle", "The scan filters these parameters out: they never show as chips.\n"
    .. "FORCE brings one back as a chip (in BLOCK). Saved per plugin.\n"
    .. "The boxes below turn a category off for every plugin.")
  reaper.ImGui_Dummy(ctx, 1, 2)
end

local function drawSkipped(ctx, Chips)
  local fh = reaper.ImGui_GetTextLineHeight(ctx)

  drawTitle(ctx)
  drawRuleLines(ctx)
  if #S.skipped == 0 then
    reaper.ImGui_TextColored(ctx, T.hx(T.C_DISABLED), "The scan filtered out no parameter of this plugin.")
    return
  end

  local typing = drawFilterRow(ctx)
  -- a change waiting: the rows dissolve first, then it applies and the new ones fade in
  if _pend and rowsFade("rows", false) <= 0.001 then
    if _pend.rule ~= _rule then setRule(_pend.rule) end
    if _pend.forced ~= _forced then setForced(_pend.forced) end
    _pend = nil
  end
  local rows_a = rowsFade("rows", _pend == nil)
  local rows = visibleList()
  -- selection = listed rows only (a filter change clears it; a rebuild may drop rows)
  local listed = {}
  for _, sk in ipairs(rows) do listed[sk.idx] = true end
  for idx in pairs(_sel) do if not listed[idx] then _sel[idx] = nil end end
  drawToolbar(ctx, rows)

  if not typing and reaper.ImGui_IsWindowFocused(ctx, reaper.ImGui_FocusedFlags_RootAndChildWindows())
      and reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_Escape(), false) then
    _sel = {}
  end
  -- Ctrl+Z / Ctrl+Y (Ctrl+Shift+Z) here too (2026-10-27 evening): FORCE and the categories are undo points now;
  -- the keyboard is kept from REAPER (else Ctrl+Z would undo twice), as in the main window (FXRPanel.handleKeys)
  if not typing and reaper.ImGui_IsWindowFocused(ctx, reaper.ImGui_FocusedFlags_RootAndChildWindows()) then
    reaper.ImGui_SetNextFrameWantCaptureKeyboard(ctx, true)
    local mods = reaper.ImGui_GetKeyMods(ctx)
    local ctrl, shift = (mods & reaper.ImGui_Mod_Ctrl()) ~= 0, (mods & reaper.ImGui_Mod_Shift()) ~= 0
    if ctrl and reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_Z(), false) then
      if shift then S.redo() else S.undo() end
    elseif ctrl and reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_Y(), false) then
      S.redo()
    end
  end

  if #rows == 0 then
    T.pushAlpha(ctx, rows_a)
    reaper.ImGui_TextColored(ctx, T.hx(T.C_DISABLED), "No filtered-out parameter matches the filter.")
    T.popAlpha(ctx)
    return
  end

  local tip_id, tip_text
  local flags = reaper.ImGui_TableFlags_RowBg() | reaper.ImGui_TableFlags_BordersInnerH()
              | reaper.ImGui_TableFlags_ScrollY()
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_TableHeaderBg(),    T.hx(T.C_BG_PANEL2))
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_TableRowBgAlt(),    T.hx(T.C_BG_PANEL, 0.6))
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_TableBorderLight(), T.hx(T.C_BORDER, 0.5))
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Header(),           T.hx(Widgets.VI_BG, 0.42))   -- selected = violet
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_HeaderHovered(),    T.hx(T.C_CFG_SEL, 0.35))
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_HeaderActive(),     T.hx(Widgets.VI_BG, 0.60))
  if reaper.ImGui_BeginTable(ctx, "##skipped", 4, flags, 0, 0) then
    if _top then reaper.ImGui_SetScrollY(ctx, 0) ; _top = false end   -- applied next frame
    reaper.ImGui_TableSetupScrollFreeze(ctx, 0, 1)
    reaper.ImGui_TableSetupColumn(ctx, "PARAMETER", reaper.ImGui_TableColumnFlags_WidthStretch(), 1.0)
    reaper.ImGui_TableSetupColumn(ctx, "VALUE",     reaper.ImGui_TableColumnFlags_WidthStretch(), 0.45)
    reaper.ImGui_TableSetupColumn(ctx, "RULE",      reaper.ImGui_TableColumnFlags_WidthStretch(), 0.6)
    reaper.ImGui_TableSetupColumn(ctx, "FORCE",     reaper.ImGui_TableColumnFlags_WidthFixed(), FORCE_W)
    local dl    = reaper.ImGui_GetWindowDrawList(ctx)
    local pad_y = select(2, reaper.ImGui_GetStyleVar(ctx, reaper.ImGui_StyleVar_CellPadding()))
    local hdr_bottom
    -- header row: names drawn over empty ImGui headers, centered except PARAMETER (= the table)
    reaper.ImGui_TableNextRow(ctx, reaper.ImGui_TableRowFlags_Headers())
    for i, h in ipairs({ "PARAMETER", "VALUE", "RULE", "FORCE" }) do
      reaper.ImGui_TableSetColumnIndex(ctx, i - 1)
      local hx, hy = reaper.ImGui_GetCursorScreenPos(ctx)
      hdr_bottom = hy + fh + pad_y
      local hw = select(1, reaper.ImGui_GetContentRegionAvail(ctx))
      reaper.ImGui_TableHeader(ctx, "##h" .. i)
      local tw = reaper.ImGui_CalcTextSize(ctx, h)
      local tx = (i == 1) and hx or math.floor(hx + (hw - tw) * 0.5)
      reaper.ImGui_DrawList_AddText(dl, tx, hy, T.hx(T.C_DISABLED), h)
    end
    -- the rows dissolve / fade in on a change of category or forced filter; the header row stays (popped before EndTable)
    T.pushAlpha(ctx, rows_a)

    local row_h = fh + ROW_PAD
    local mouse_up = not reaper.ImGui_IsMouseDown(ctx, 0)
    local selflags = reaper.ImGui_SelectableFlags_SpanAllColumns() | reaper.ImGui_SelectableFlags_AllowOverlap()
    local ry = {}
    local function boxStart(now)
      local base = {}
      if (reaper.ImGui_GetKeyMods(ctx) & reaper.ImGui_Mod_Shift()) ~= 0 then
        for idx in pairs(_sel) do base[idx] = true end
      end
      local mx, my = reaper.ImGui_GetMousePos(ctx)
      _box = { x = mx, oy = my - ry[1], base = base, moved = now }
      if now then
        _sel = {}
        for idx in pairs(base) do _sel[idx] = true end
      end
    end
    local switched = nil     -- { list, on } applied after the loop (S.skipped is rebuilt)
    local wx, wy = reaper.ImGui_GetWindowPos(ctx)          -- the table's scrolling window
    local ww, wh = reaper.ImGui_GetWindowSize(ctx)
    for i, sk in ipairs(rows) do
      reaper.ImGui_TableNextRow(ctx, 0, row_h)
      reaper.ImGui_TableNextColumn(ctx)
      local x, y = reaper.ImGui_GetCursorScreenPos(ctx)
      ry[i] = y
      if y + row_h < wy or y > wy + wh then
        -- out of view (a plugin can filter out thousands): laid out only, for the rectangle
        reaper.ImGui_Dummy(ctx, 1, row_h)
      else
        reaper.ImGui_PushID(ctx, "ar" .. sk.idx)
        local sel = _sel[sk.idx] == true
        local txt = sel and SEL_TXT or (sk.forced and FORCED_TXT or T.C_CFG_BASE)
        if sk.forced and not sel then
          -- forced back: a light tint over the row and a bar at its left edge (the selection's violet wins)
          reaper.ImGui_TableSetBgColor(ctx, reaper.ImGui_TableBgTarget_RowBg1(), T.hx(FORCED_COL, FORCED_TINT))
          reaper.ImGui_DrawList_AddRectFilled(dl, x - 4, y, x - 4 + FORCED_BAR_W, y + row_h, T.hx(FORCED_COL), 1)
        end

        -- PARAMETER: the row's Selectable (every column, under the switch), index, name
        local cw = select(1, reaper.ImGui_GetContentRegionAvail(ctx))
        if reaper.ImGui_Selectable(ctx, "##row", sel, selflags, 0, row_h)
           and not (_box and _box.moved) then clickRow(ctx, sk.idx) end
        if reaper.ImGui_IsItemActivated(ctx) then boxStart(false) end
        local row_hov = reaper.ImGui_IsItemHovered(ctx)
        local ty = math.floor(y + (row_h - fh) * 0.5)
        local num = tostring(sk.idx)
        local nw  = reaper.ImGui_CalcTextSize(ctx, "0000")
        local numw = reaper.ImGui_CalcTextSize(ctx, num)
        reaper.ImGui_DrawList_AddText(dl, x + nw - numw, ty, T.hx(T.C_DISABLED, sel and 1 or 0.8), num)
        local name = sk.name ~= "" and sk.name or "(empty name)"
        reaper.ImGui_DrawList_AddText(dl, x + nw + 8, ty, T.hx(txt), fitText(ctx, name, cw - nw - 10))
        if row_hov and mouse_up then
          tip_id = "advn" .. sk.idx
          tip_text = name .. ("   [#%d]"):format(sk.idx)
            .. (sk.forced and "\nForced back: it is a chip" or "\nFiltered out: not a chip")
            .. "\n\nClick: select   Shift-click: add to / remove from the selection"
            .. "\nDrag from a name: select every row the rectangle crosses (Shift = add)"
        end

        -- VALUE: the plugin's text when scanned
        reaper.ImGui_TableNextColumn(ctx)
        x = reaper.ImGui_GetCursorScreenPos(ctx)
        cw = select(1, reaper.ImGui_GetContentRegionAvail(ctx))
        reaper.ImGui_DrawList_AddText(dl, x, ty, T.hx(sel and SEL_TXT or T.C_CFG_BASE, 0.8),
          fitText(ctx, sk.value or "", cw - 2))

        -- RULE: short name (× copies for a duplicate), full text in the tooltip
        reaper.ImGui_TableNextColumn(ctx)
        x = reaper.ImGui_GetCursorScreenPos(ctx)
        cw = select(1, reaper.ImGui_GetContentRegionAvail(ctx))
        local rtxt, ra = sel and SEL_TXT or T.C_DISABLED, sel and 0.8 or 1
        local rule = ruleShort(sk.rule) .. (sk.copies and (" (×%d)"):format(sk.copies) or "")
        reaper.ImGui_DrawList_AddText(dl, x, ty, T.hx(rtxt, ra), fitText(ctx, rule, cw - 2))
        if mouse_up and reaper.ImGui_IsMouseHoveringRect(ctx, x, y, x + cw, y + row_h) then
          tip_id = "advr" .. sk.idx
          tip_text = (Qualify.RULES[sk.rule] or sk.rule)
            .. (sk.copies and ("\n%d parameters share this name"):format(sk.copies) or "")
        end

        -- FORCE: switch, centered; on a selected row it switches the whole selection
        reaper.ImGui_TableNextColumn(ctx)
        x = reaper.ImGui_GetCursorScreenPos(ctx)
        cw = select(1, reaper.ImGui_GetContentRegionAvail(ctx))
        local sx = math.floor(x + (cw - SW_W) * 0.5)
        if drawSwitch(ctx, dl, sx, y, row_h, sk.forced) and not switched then
          switched = { list = sel and selectedIdx(rows) or { sk.idx }, on = not sk.forced }
        end
        if mouse_up and reaper.ImGui_IsMouseHoveringRect(ctx, sx, y, sx + SW_W, y + row_h) then
          tip_id = "advf" .. sk.idx
          local many = sel and #selectedIdx(rows) > 1
          tip_text = (sk.forced and "Forced back: click to filter it out again" or "Filtered out: click to force it back as a chip")
            .. (many and "\nSelected row: switches every selected row" or "")
        end
        reaper.ImGui_PopID(ctx)
      end
    end

    -- empty space under the rows: a press there starts a rectangle at once (= the table);
    -- measured unscrolled, else rows that shrink while scrolled stay above the view (2026-10-12)
    local rest = math.floor(wy + wh - (ry[#rows] + row_h + pad_y) - 2 * pad_y - 6 - reaper.ImGui_GetScrollY(ctx))
    if rest > 4 then
      reaper.ImGui_TableNextRow(ctx, 0, rest)
      reaper.ImGui_TableSetBgColor(ctx, reaper.ImGui_TableBgTarget_RowBg0(), 0)   -- no stripe
      for c = 0, 3 do
        reaper.ImGui_TableSetColumnIndex(ctx, c)
        local fw = select(1, reaper.ImGui_GetContentRegionAvail(ctx))
        reaper.ImGui_InvisibleButton(ctx, "##fill" .. c, math.max(1, fw), rest)
        if reaper.ImGui_IsItemActivated(ctx) then boxStart(true) end
      end
    end

    -- rectangle: every row it crosses is selected (+ the kept selection with Shift);
    -- past the header / the bottom, the table scrolls
    if _box then
      local mx, my = reaper.ImGui_GetMousePos(ctx)
      local y0 = ry[1] + _box.oy
      if reaper.ImGui_IsMouseDown(ctx, 0) then
        if not _box.moved and (math.abs(mx - _box.x) > BOX_DRAG or math.abs(my - y0) > BOX_DRAG) then
          _box.moved = true
          _sel = {}
          for idx in pairs(_box.base) do _sel[idx] = true end
        end
        if _box.moved then
          local y1, y2 = math.min(y0, my), math.max(y0, my)
          for j, q in ipairs(rows) do
            local hit = ry[j] - pad_y < y2 and ry[j] + row_h + pad_y > y1
            _sel[q.idx] = (hit or _box.base[q.idx]) or nil
          end
          local scy = reaper.ImGui_GetScrollY(ctx)
          if my < hdr_bottom then
            reaper.ImGui_SetScrollY(ctx, math.max(0, scy - math.max(2, (hdr_bottom - my) * BOX_SCROLL)))
          elseif my > wy + wh then
            reaper.ImGui_SetScrollY(ctx, scy + math.max(2, (my - wy - wh) * BOX_SCROLL))
          end
          _box_last = { math.min(_box.x, mx), y1, math.max(_box.x, mx), y2,
                        clip = { wx, hdr_bottom, wx + ww, wy + wh }, t = reaper.time_precise() }
        end
      else
        _box = nil
      end
    end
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
    T.popAlpha(ctx)                        -- the rows' fade
    reaper.ImGui_EndTable(ctx)
    if switched then S.setForceMany(switched.list, switched.on) end
  end
  reaper.ImGui_PopStyleColor(ctx, 6)

  -- one tooltip id per cell: a new cell restarts the hover delay
  if _tip_last and _tip_last ~= tip_id then Widgets.tooltipNow(ctx, _tip_last, nil) end
  _tip_last = tip_id
  if tip_id and not reaper.ImGui_IsMouseDown(ctx, 0) then Widgets.tooltipNow(ctx, tip_id, tip_text) end
end

-- Call once per frame from the main panel; draws nothing while closed.
-- Opens / closes progressively (2026-10-09): alpha fade over FADE_S, drawn while it
-- fades out (no input then).
local FADE_S = 0.2
local fader  = Anim.newSectionFader(FADE_S)

function M.draw(ctx)
  local fa, fvis = fader("win", M.open == true)
  if not fvis then return end
  local Chips = require("FXRParamChips")   -- here, not at the top (as FXRSummary)
  local TITLE_H = TitleBar.TITLE_H
  local COND_ALWAYS = reaper.ImGui_Cond_Always()

  if _state.collapsed then
    reaper.ImGui_SetNextWindowSize(ctx, WIN_W, TITLE_H + 14, COND_ALWAYS)
  elseif _expand > 0 then
    reaper.ImGui_SetNextWindowSize(ctx, WIN_W, _saved_h, COND_ALWAYS)
  else
    reaper.ImGui_SetNextWindowSize(ctx, WIN_W, WIN_H, reaper.ImGui_Cond_FirstUseEver())
  end
  local min_h = _state.collapsed and (TITLE_H + 14) or 200
  local max_h = _state.collapsed and (TITLE_H + 14) or 2400
  reaper.ImGui_SetNextWindowSizeConstraints(ctx, 420, min_h, 1600, max_h)

  local flags = reaper.ImGui_WindowFlags_NoTitleBar() | reaper.ImGui_WindowFlags_NoCollapse()
              | reaper.ImGui_WindowFlags_NoScrollbar() | reaper.ImGui_WindowFlags_NoScrollWithMouse()
  if not _state.dock_enabled and reaper.ImGui_WindowFlags_NoDocking then
    flags = flags | reaper.ImGui_WindowFlags_NoDocking()
  end

  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_WindowBg(),          T.hx(T.C_BG_MAIN))
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Border(),            T.hx(T.C_BORDER, 0.45))
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ResizeGrip(),        T.hx(T.C_BORDER, 0.20))
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ResizeGripHovered(), T.hx(T.C_CFG_SEL, 0.55))
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ResizeGripActive(),  T.hx(T.C_CFG_SEL, 0.90))
  reaper.ImGui_PushStyleVar(ctx, reaper.ImGui_StyleVar_WindowBorderSize(), 1.0)
  reaper.ImGui_PushStyleVar(ctx, reaper.ImGui_StyleVar_WindowPadding(),    8, 6)
  -- fading out: no input any more (the window is on its way out)
  if not M.open and reaper.ImGui_WindowFlags_NoInputs then flags = flags | reaper.ImGui_WindowFlags_NoInputs() end
  if fa < 1 then T.pushAlpha(ctx, fa) end   -- after the colors: the window fades once
  local visible, open = reaper.ImGui_Begin(ctx, WIN_TITLE, true, flags)
  reaper.ImGui_PopStyleVar(ctx, 2)
  reaper.ImGui_PopStyleColor(ctx, 5)

  if visible then
    local dl = reaper.ImGui_GetWindowDrawList(ctx)
    if _expand > 0 then _expand = _expand - 1 end
    if not _state.collapsed and _expand == 0 then
      local _, ch = reaper.ImGui_GetWindowSize(ctx)
      if ch and ch > TITLE_H + 20 then _saved_h = ch end
    end

    local want_close, want_dock, want_collapse = TitleBar.draw(ctx, dl, WIN_TITLE, _state)
    if want_close then open = false end
    if want_dock then _state.dock_enabled = not _state.dock_enabled end
    if want_collapse then
      if _state.collapsed then _expand = 8 end
      _state.collapsed = not _state.collapsed
    end

    if not _state.collapsed then
      reaper.ImGui_PushStyleVar(ctx, reaper.ImGui_StyleVar_ItemSpacing(), 6, 4)
      reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ChildBg(), T.hx(T.C_BG_MAIN))
      if reaper.ImGui_BeginChild(ctx, "##adv_content", 0, 0, 0, 0) then
        if S.track then drawSkipped(ctx, Chips)
        else reaper.ImGui_TextColored(ctx, T.hx(T.C_DISABLED), "No plugin loaded.") end
        reaper.ImGui_EndChild(ctx)
      end
      reaper.ImGui_PopStyleColor(ctx, 1)
      reaper.ImGui_PopStyleVar(ctx, 1)
    end
  end
  reaper.ImGui_End(ctx)   -- Begin is the one exception: End always
  if fa < 1 then T.popAlpha(ctx) end
  if not open then M.open = false ; _sel = {} ; _box = nil end
end

return M
