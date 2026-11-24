-- ============================================================
--   FXRParamChips.lua
--   Every parameter is a chip, living in ALLOW or BLOCK.
--   - click        : select only this chip; Shift+click adds / removes it (Esc clears). On a chip
--                  of a multi-selection it narrows at once, and the selection it had is kept for the
--                  double-click delay so that a double-click still moves it whole (DD.pend)
--   - double-click : move to the other zone (with the whole selection, kept until then)
--   - drag & drop  : move chip(s) to a zone
--   - drag on empty space: rectangle selection, limited to the zone
--                  where the drag started; Shift held at the start adds
--                  to the current selection instead of replacing it
--   - right-click  : context menu (2026-10-09): VALUE slider of the chip by
--                  type (continuous / stepped / on-off), Randomize, the chip's own
--                  RANGE / WIDTH (an orange corner on the chip and orange in its
--                  value bar when set, 2026-10-12) + "Use global",
--                  freeze / unfreeze ("lock" in the State API, ALLOW and BLOCK)
--                  and move. Everything but VALUE acts on the selection when the
--                  chip is selected; VALUE is then masked (2026-10-27: a value is set
--                  one chip at a time). A frozen or BLOCK chip: VALUE, Randomize and
--                  RANGE / WIDTH disabled under an overlay (blue / red).
--                  Ctrl+click no longer freezes (2026-10-08)
--   - filter field: keyword filter (every word must match), UI-only
--   - Show tabs    : type filter of both zones (2026-10-12; removed on the morning of 2026-10-13, back the
--                  same afternoon): "all" + a glyph tab per type, the types combine; a change keeps the
--                  selection (chips it hides stay selected, the status line says how many; the name filter
--                  clears it); the zone headers' "select" picks among what is shown
--   - reveal       : a click of the zone header "select" group, chips landing in a zone (move, drop)
--                  and an undo / redo that changes the selection scroll the zone to the selection when
--                  none of it is fully in view; "N more" pills at the edges of a zone count the
--                  selected chips out of view and scroll to the next one (2026-10-13)
--   - sort combo   : chip order in both zones and rows of the table view (global setting, persisted); its
--                  preview is the order alone ("No sorting"), without "Sort: " (2026-10-27, user)
--   - view switch  : first control of the toolbar row (2026-10-16): chips | table, two drawn icons in the Show
--                  tabs' look; the PARAMETERS area below shows the two zones or the table (FXRSummary.drawEmbedded,
--                  in the place of the zones); a change dissolves it, then the new view fades in (TB, DD.view_a)
--   - roll flash   : the chips moved by the last roll (S.last_roll) light up; the ones scrolled out of
--                  view blink at the top / bottom edge of the zone, over their columns (2026-10-16)
--                  and fade out, so RANDOMIZE / MUTATE show what they touched;
--                  amber = picked by MUTATE / the dice but could not move
--   - value bar    : every ALLOW chip carries a thin bar along its bottom edge,
--                  where RANGE lets the value go and a caret at the value now
--                  (S.values, refreshed by the State every frame); all orange when
--                  the chip has its own RANGE or WIDTH (2026-10-12)
--   - select group : zone header, next to the count: "select: all · continuous · stepped · on/off"
--                  (2026-10-13); each tab selects / deselects the chips of that type the zone shows (the
--                  name filter applied, the ones scrolled out included; a type click replaces the zone's
--                  selection, Shift adds); lit when they all are selected
--   - dice button  : ALLOW header, after freeze: randomize the
--                  selected ALLOW chips only (S.randomizeSelected); "(n)" = the
--                  selected ALLOW chips that can move; flash + pop on click
--   - freeze button: zone header, freezes / unfreezes the selected chips of the
--                  zone; with none selected, unfreezes every frozen chip of the
--                  zone ("unfreeze all", 2026-10-12)
--
--   A zone is two children (2026-10-12): the outer one (frame, tint, header, fixed height, no scroll)
--   and, under the header, the inner one that holds the chips and scrolls. Tooltips and the context
--   popup are drawn after EndChild, at panel level.
-- ============================================================

local M = {}

local S       = require("FXRState")
local Config  = require("FXRConfig")
local Theme   = require("Theme")
local Widgets = require("Widgets")
local Slider  = require("Slider")
local Toggle  = require("Toggle")
local T       = Theme

local CHIP_H   = 25
-- Zones fill the panel's height (2026-10-09, was a 170 px cap each), half and half: always as tall as each
-- other (2026-10-16, the splitter that shared the height is gone; see zoneHeights)
local ZONE_MIN_H     = 73     -- min height of each zone (header band 27 + 8 + one 28 px row + 8 + borders; 78 with 33 px chips); below, the window scrolls
local ZONE_GAP       = 10     -- space between ALLOW and BLOCK (11 px when the height left is odd)
-- Tighter since 2026-10-13 (with the 28 px ALLOW chips, same mock: "all this should be optimized"): the chips'
-- side padding 8 -> 6, the glyph 6 -> 4 px after the text, chips 9 -> 7 px apart, rows 8 -> 6 px apart.
local CHIP_PAD = 6
local GAP      = 5
local CHIP_GAP_X = 7    -- space between chips on a row
local CHIP_GAP_Y = 6    -- space between chip rows
local MAX_LBL  = 26

-- Zone colours. Chips: bg / brd / txt (+ alphas); zone frame, dot and name: frame / tint /
-- dot; `tag` = the zone word in the chip menu ("in BLOCK"). BLOCK chips are neutral grey
-- since 2026-10-10 (user choice, from a mock): the panel's grey (readouts, UNDO / REDO),
-- so an inert chip reads as an ordinary control and green stays the only chip colour,
-- meaning "active". The zone frame, dot and name keep the red, which keeps its meaning.
-- `hint` = what an empty zone says.
local ZC = {
  allow = { bg = "#22C55E", bga = 0.14, brd = "#22C55E", brda = 0.38, txt = "#86EFAC", txta = 1, tag = "#86EFAC",
            frame = "#22C55E", dot = "#22C55E", name = "ALLOW", tint = "#22C55E", tinta = 0.05,
            hint = "Drag parameters here or double-click them. Or press LEARN and move controls in the plugin." },
  block = { bg = "#B8C4D0", bga = 0.06, brd = "#8B95A3", brda = 0.38, txt = "#B8C4D0", txta = 0.85, tag = "#FCA5A5",
            frame = "#EF4444", dot = "#EF4444", name = "BLOCK", tint = "#EF4444", tinta = 0.04,
            hint = "Everything is allowed." },
}

-- Type glyph at the right end of every chip (IDEAS #5).
local KIND_GLYPH  = true
local CONT_STYLE  = "wave"      -- continuous : "wave" | "ramp"
local STEPS_STYLE = "levels"    -- stepped    : "levels" (rising bars) | "stairs" | "lines" (≡)
local SW_STYLE    = "pill"      -- on/off     : "pill" (toggle switch) | "power"
local GLYPH_GAP   = 4           -- space between the text and the glyph (px; 6 until 2026-10-13)
local GLYPH_S     = 10          -- glyph size

-- Justified chip rows, each row spans the zone width (follows window resize).
-- (one table: main chunk local limit)
local JUSTIFY = {
  CHIP     = false,   -- tried 2026-10-08: rejected, it removes the empty space the rectangle selection starts on
  LAST     = false,   -- also stretch the last row of a zone
  LAST_MIN = 0.75,    -- ...unless it is already this full (ratio of the width)
}
local LOCK_TOGGLE  = true        -- "freeze" toggle at the right of the zone headers
local ROLL_BUTTON  = true        -- dice in the ALLOW header: roll the selected chips only
local DICE_W       = 20          -- side of the dice (px, square; 16 x the text row until 2026-10-13: "too small")
local DICE_COL     = T.C_MRF_SEL -- dice fill, like the RANDOMIZE button
local DICE_TXT_GAP = 5           -- px between the dice and its "randomize (n)" label (2026-10-13: the word was asked for)
local DICE_FLASH_S = 0.4         -- click flash: seconds to fully faded
local DICE_FLASH_A = 0.45        -- lime fill alpha of the frame at the click
local DICE_POP     = 0.35        -- the dice grows by this share at the click, then settles
-- "lock" is shown as "freeze" with a snowflake (State API keeps the lock names).
local FREEZE_ICON_S = 9          -- snowflake size (chips and header button)
local HDR_COUNT_GAP  = 8        -- space between the zone name and its count
local GROUP_GAP      = 9        -- space between two groups of the zone header (14 until 2026-10-13: room for the
                                -- "randomize" and "unfreeze all" labels at WIN_MIN_W; 10 → 9 the same evening with
                                -- the count→select gap 12 → 10: "unfreeze (345)" + "(345)" on Pro-Q 3 needed 627 px for 624)

-- Freeze look. Light blue snowflake; a frozen chip keeps its zone
-- fill and text (green ALLOW / red BLOCK), dimmed, see FREEZE_STYLE.
local C_FREEZE      = "#7DD3FC"   -- light blue (snowflake, header button ON)
-- Frozen chip look, zone colors kept: "none" = no border (hatch only),
-- "dashed" = dashed border, "both" = hatch + dashed. A selected frozen chip keeps
-- the solid violet selection border in every style.
local FREEZE_STYLE  = "none"
local FREEZE_HATCH  = true       -- hatch "///" fill on frozen chips
-- Frozen chips are DIMMED (they will not move): weaker fill and text, so they
-- never look highlighted / selected; hatch + dashes say "frozen".
local FREEZE_DIM       = 0.5      -- multiplier on fill alpha, text alpha = FREEZE_TXT_A
local FREEZE_TXT_A     = 0.55     -- text alpha of a frozen chip
local FREEZE_HATCH_A   = 0.20     -- alpha of the hatch lines (zone color)
local FREEZE_HATCH_GAP = 6        -- px between hatch lines
local FREEZE_HATCH_W   = 1.2      -- hatch line thickness
local FREEZE_DASH_A    = 0.55     -- alpha of the dashed border (zone color)
local FREEZE_DASH_W    = 0.8      -- dashed border thickness
local FREEZE_DASH, FREEZE_GAP = 4, 3   -- dash / gap length (px)

-- Flash of the chips moved by the last roll (IDEAS #2): a bright fill under the
-- text and a glow border, both fading out (DrawList only, no widget).
local ROLL_FLASH   = true
local FLASH_S      = 0.7      -- seconds from the roll to fully faded
local FLASH_COL    = "#FFFFFF"
local FLASH_FILL_A = 0.30     -- fill alpha at the start of the flash
local FLASH_BRD_A  = 0.95     -- border alpha at the start of the flash
-- Chips MUTATE or the dice picked but could not move (S.last_roll.held: WIDTH at 0,
-- or pinned by RANGE) flash amber instead, a bit longer; the status line names them.
local HELD_FLASH_S   = 1.2
local HELD_FLASH_COL = "#F0C173"   -- amber, like the value bar's out-of-RANGE caret
local HELD_FILL_A    = 0.28
local HELD_BRD_A     = 0.95
local _now       = 0       -- reaper.time_precise() at the start of M.draw
local _flash_t   = 0       -- S.last_roll.t the flash set was built from
local _flash_set = {}      -- { [idx] = true } chips moved by that roll
local _held_set  = {}      -- { [idx] = true } chips that roll picked but could not move

-- Blink of a chip whose control is touched while LEARN is armed, also when
-- it is already in ALLOW (feedback that the touch was seen). Same look as the
-- roll flash: fully lit while the control moves, then one ease-out fade.
-- No pulses: LEARN sees a moving control in bursts, not every frame, and each
-- touch restarted the pulse (irregular flicker, tried 2026-10-08, rejected).
-- The hold bridges the gaps between those bursts.
local LEARN_FLASH        = true
local LEARN_FLASH_HOLD   = 0.25      -- seconds fully lit after the last touch
local LEARN_FLASH_S      = 0.6       -- then seconds to fully faded
local LEARN_FLASH_COL    = "#FFFFFF" -- like the roll flash (red over green looked muddy)
local LEARN_FLASH_FILL_A = 0.30      -- fill alpha at full brightness
local LEARN_FLASH_BRD_A  = 0.95      -- border alpha at full brightness

-- Value bar along the bottom edge of every ALLOW chip (IDEAS #2 variant, from the
-- chip_visual mockup; v2 then v3 on 2026-10-10, user choices from a mock). RANGE is
-- the rail (border hue), with a ghost of the track outside it. WIDTH is a lit band
-- with an end stop at each end (text hue): where the next roll can land, the value
-- ± WIDTH of the RANGE width clamped into RANGE exactly as the engine does, so it
-- never leaves the rail (a stop past the rail end read as "WIDTH beats RANGE"), and
-- always its true width: a tiny WIDTH is a sliver under the caret's tip and the
-- stops slide out as it grows (a 10 px floor made them jump and lied); a value
-- outside RANGE gets one stop at the rail end it will be pulled to, until its reach
-- enters the rail. Stepped:
-- one segment per position, ghost outside RANGE, rail inside, lit over the current
-- position ± round(WIDTH · positions inside RANGE) clamped into RANGE (no minimum,
-- as the engine: 0 = stays), stops on the outer edges. On/off: two boxes off | on,
-- the state now a full white box, the other rail when RANGE allows it and ghost when
-- not; WIDTH, the chance to flip, reaches into the other box from the shared edge
-- over WIDTH of its width with a stop at its end (the whole box when RANGE forces the
-- flip). The value now is a white caret above the rail, its tip on the rail (2026-10-12:
-- the 2 px tick looked just like the end stops), amber = value outside RANGE: the next
-- roll pulls it back in. The bar keeps the zone's green on a selected chip: in violet,
-- lit and white could not be told apart. A frozen chip shows its rail and caret only
-- (never amber: no roll moves it).
-- A chip with its own RANGE or WIDTH draws its whole bar in orange (2026-10-12, option O of a
-- mock, with the orange corner of the chip): ghost, rail (VB.OWN_RAIL_A), band (VB.OWN_LIT_A)
-- and stops, on a selected or frozen chip too; the caret keeps its white / amber. Orange =
-- the chip rolls with its own settings, green = it follows the global sliders; which of the
-- two is its own: tooltip, menu, table. Option B the same day (own RANGE = orange rail, own
-- WIDTH = orange band) was dropped: a band covering RANGE hid the rail and there is no band
-- at WIDTH 0 or on a frozen chip, so the orange came and went with the value ("confusing").
-- Rejected on 2026-10-10: v1 (RANGE and window = two lit greens differing by alpha:
-- ambiguous when only one shows), v2 (a free-standing 3 px band: read as a sliding
-- RANGE), v3 (band skipped when RANGE collapsed it: stops came and went; tick in a
-- box for on/off), v4 (bracket clipped to the travel only: stops past the rail end).
-- Rejected on 2026-10-12 for the value mark: the 2 x 6 px tick with a dark halo (same
-- shape as the stops), a round dot, stops drawn as brackets, tick and stops of
-- different heights; a flat 7 x 4 caret (the user wants an isosceles one).
-- Geometry of an ALLOW chip (13 px font), 28 px since 2026-10-13 (option B of a mock: "too big, especially
-- in height"; 33 px from 2026-10-12, 29 before): text 3..16, caret 18..23 (5 px, tip on the rail's center
-- line), rail 22..24, stops 20..26, bottom border 27..28. Rejected in that mock: 25 px like BLOCK with the bar
-- behind the text over the whole chip (fills, vertical lines: the stepped segments became columns under the text).
local VALUE_BAR     = true
local BAR_CHIP_H    = 28       -- height of the chips that carry the bar (ALLOW); BLOCK keeps CHIP_H
local BAR_H         = 2        -- rail thickness (px)
local BAR_BOTTOM    = 4        -- px between the rail and the chip's bottom edge
local BAR_INSET     = 8        -- horizontal inset from the chip edges (px)
local BAR_TEXT_LIFT = 4.5      -- text, snowflake and glyph drawn this much above the chip center (text y = 3, whole)
local VB = {                   -- levels and marks (one table: the chunk is at Lua's 200-locals limit)
  GHOST_A = 0.12,              -- alpha of the track outside RANGE (chip border hue)
  RAIL_A  = 0.45,              -- alpha of the rail = RANGE (chip border hue)
  OWN_RAIL_A = 0.4,            -- ...of the rail when the chip has its own RANGE / WIDTH: the whole bar is orange
                               -- then, so the rail and the band differ by alpha (and the stops) only
  LIT_A   = 0.85,              -- alpha of the WIDTH band (chip text hue), at rail height
  OWN_LIT_A = 0.95,            -- ...of the band when the chip has its own RANGE / WIDTH (orange)
  STOP_W  = 2, STOP_H = 6,     -- end stops of the band (the band's hue, full alpha): "up to here"
  CARET_W = 5, CARET_H = 5,    -- "now" caret, isosceles, pointing down (px; odd base = one-pixel tip; 6 tall until 2026-10-13)
}
local CARET_COL     = "#FFFFFF"
local CARET_OUT_COL = "#F0C173"   -- value outside RANGE (the next roll brings it back in)
local SEG_GAP       = 1        -- px between the segments of a stepped parameter (and the on/off boxes)
local SEG_MIN_W     = 2        -- below this segment width, a stepped bar is drawn like a continuous one

-- Context menu of a chip (right-click): VALUE slider by type, Randomize, the
-- chip's own RANGE / WIDTH. Same one-line sliders as the RANDOMIZE section.
local POP_W        = 296      -- content width of the menu, same for every kind (px)
local POP_PAD_X    = 12       -- horizontal window padding of Widgets.pushPopupStyle
local POP_RO_W     = 118      -- readout column of the sliders: room for the plugin's value texts (px)
-- Randomize button of the menu: same look as RANDOMIZE (lime, dice at the left), flash + dice pop on click
local POP_RND_H    = 26
local POP_RND_PAL  = { bg = "#1A2408", hov = "#2C3C10", txt = T.C_MRF_BASE, brd = T.C_MRF_SEL }
-- Frozen or BLOCK chip: an overlay (fill + hatch "///" + border, the chip's freeze
-- look) over the menu controls it disables (VALUE, Randomize, RANGE / WIDTH + Use
-- global): light blue for a frozen chip, red (the BLOCK zone) for a blocked one
local FROZEN_FILL_A  = 0.10
local FROZEN_HATCH_A = 0.16
local FROZEN_BRD_A   = 0.50
local POP_RND_FLASH_S = 0.4   -- click flash: seconds to fully faded (fill + dice pop, like the ALLOW dice)
local POP_GLOBAL_TXT = " (global)" -- RANGE / WIDTH readout suffix while the chip follows the global value
local POP_STEP_DOTS = 32      -- stepped VALUE slider: a dot per position up to this many positions
-- A chip with its own RANGE / WIDTH wears an orange corner (2026-10-12, user choice from a mock; it
-- was a dot in the same corner from 2026-10-09, and " ***" after the name before, which fought with
-- the type glyph for the end of the label): a right triangle in its top-right corner, CUSTOM_CORNER
-- px along the top and the right edge, cut by the chip's rounding, over the border (a selected
-- chip's violet one too, at full strength there); its value bar is orange as well (drawValueBar).
-- In the right-click menu and the table the slider itself is orange (2026-10-13 evening; the dot that
-- followed their readouts went the same evening: "what is the dot for?").
local CUSTOM_CORNER = 12      -- sides of the corner triangle on the chip (px)
local CUSTOM_COL   = "#FB923C" -- orange = "own setting" (2026-10-09 color code: amber = warning, lime = randomize,
                               -- light blue = frozen, violet = selection); also the menu's own sliders

local _ctx_idx   = nil     -- chip whose context popup is open
local _ctx_open  = false   -- OpenPopup requested this frame
local _val_drag  = nil     -- { idx, v } while the VALUE slider is held (one undo point at release)
local _pop_rnd_t = -100    -- time of the last click on the menu's Randomize button (flash)
local _chip_rects = {}     -- { [idx] = { x0, y0, x1, y1 } } chips visible this frame (menu placement)
local _pop_h      = 300    -- menu height last seen (placement estimate before it is drawn)
local POP_GAP     = 8      -- px between the menu and the chips it must not cover
local _tip_text  = nil     -- tooltip to show after the zones
local _tip_id    = nil
local _last_tip_id = nil
local _filter    = ""      -- keyword filter (UI-only, not persisted)
local _words     = { neg = {} }   -- _filter lower-cased and split on whitespace; .neg = the "-word" exclusions
local _box       = nil     -- rectangle selection in progress { zone, x, y }
-- Drag & drop of chips (2026-10-09: no ImGui yellow target rectangle any more)
local DD = {             -- drag & drop state, one table (main chunk local limit)
  drag      = nil,  -- { set = {[idx]=true}, list } while chips are dragged (read at the top of M.draw)
  slot      = nil,  -- "No sorting" (custom order), ALLOW: { anchor = idx | nil } = the drop lands
                    -- before chip `anchor` (nil = at the end), vis / after = chip and side the
                    -- insertion bar stands by
  slot_seen = false,-- an ALLOW target refreshed DD.slot this frame (else it is dropped)
  zone = nil, zone_next = nil,   -- zone hovered with chips from the other zone (outlined)
  text = nil, text_next = nil,   -- "→ first, before Drive" line of the drag tooltip
  seq_t = nil, seq = {}, seq_pos = {},   -- custom order of ALLOW, cached per frame
  sim = nil,        -- selftest only: { list, anchor } drawn as a drag in progress (M._simDrag)
  cancel = false,   -- Ctrl held during the drag: the drop moves nothing
  bar = nil, bar_t = -1,   -- insertion bar as drawn last { x, y0, y1 } (glides to the slot)
  -- look: the dragged chips dim where they are (not while Ctrl cancels); "No sorting"
  -- (custom order) draws an insertion bar where they will land in ALLOW
  DIM_A      = 0.55,      -- black veil over the dragged chips at their place
  BAR_COL    = "#DDD6FE", -- bar + caps: light violet (the selection being dragged)
  BAR_W      = 2.5,       -- bar width (px)
  BAR_OVER   = 3,         -- bar overshoot above / below the chip (px)
  BAR_CAP_R  = 3,         -- radius of the round caps at both ends
  BAR_GLOW_W = 5,         -- halo half-width
  BAR_GLOW_A = 0.35,      -- halo alpha (breathes a little)
  BAR_SPEED  = 30,        -- glide: 1 - exp(-dt * speed) of the way per frame (~80 ms)
  -- landing bounce of the dropped / moved chips (2026-10-09, after fx_tag_randomizer_v5.html,
  -- stiffer): y = A sin(W t) e^(-DECAY t), the chip moves as one block (sub-pixel: smooth at ~30 fps)
  land = {}, land_t = -100,   -- { [idx] = glide delay (s) } chips of the last drop, bounce start time
  LAND_S        = 0.6,    -- seconds from the bounce start to at rest
  LAND_A        = 6.5,    -- px (eased in by RAMP): dips ~3.5 px down, comes back ~2 px above, one more small dip
  LAND_W        = 22,     -- rad/s of the spring (~3.5 Hz)
  LAND_DECAY    = 7,      -- 1/s, damping
  LAND_DELAY    = 0.085,  -- seconds after the chip's glide starts: it is nearly there (FLIP_S),
                          -- the dip blends with the end of the glide (no stop then kick)
  RAMP          = 0.035,  -- seconds: the bounces (landing and roll) ease in, 1 - e^(-t / RAMP),
                          -- instead of starting at full speed (smoother, same energy)
  -- glide of every chip that changes place when chips move (FLIP, like the mockup): drawn from
  -- its old screen place to the new one, ease-out cubic, instead of jumping there
  pos = {}, pos_prev = {},    -- { [idx] = { x, y } } layout place of the chips, this frame / last frame
  flip = nil,                 -- { trig, t0, n, from = { [idx] = { x, y } }, off = { [idx] = { dx, dy, delay, lift } | false } }
  FLIP_S        = 0.13,   -- seconds of the glide of one chip
  FLIP_STAGGER  = 0.004,  -- cascade: each moving chip starts this much after the previous one (reading order)
  FLIP_STAGGER_MAX = 0.04,-- ...at most
  FLIP_ARC      = 0.12,   -- the path is an arc: lifted by this share of the distance at mid-way
  FLIP_ARC_MAX  = 14,     -- ...at most (px)
  -- light bounce of the chips a roll moved (with their white flash; not on undo / redo flashes,
  -- not on the amber "stuck" ones): a hop up first, in a quick cascade (reading order)
  rb = nil,                   -- { t, n, dly = { [idx] = delay } } bounce of the last roll
  ROLL_A        = -3,     -- px (negative = up first; eased in by RAMP: hop of ~1.4 px)
  ROLL_W        = 24,     -- rad/s
  ROLL_DECAY    = 9,      -- 1/s
  ROLL_S        = 0.45,   -- seconds to at rest
  ROLL_STAGGER  = 0.008,  -- seconds between two chips
  ROLL_STAGGER_MAX = 0.12,-- ...at most
  CULL_PAD      = 4,      -- px around a chip's rect when testing it against the view (the flash borders reach 1 px outside + their anti-aliasing)
  -- progressive appearance (2026-10-09, in the spirit of the ReaCurve tab fade): everything
  -- that shows / hides fades over FADE_S (Anim section fader, smoothstep); keys: "bar", "zf" ..
  -- zone, "veil" .. idx, "frz" .. idx, "cd" .. idx, "fzc" .. zone, "hint" .. zone, "fclear",
  -- "dragtip", "ov?" .. menu counter
  FADE_S     = 0.2,
  BOX_FADE_S = 0.15,    -- selection rectangle: fade-out after the release
  born = {},            -- { [idx] = time } chips fading in (not drawn last frame)
  zrect = {},           -- { [zone] = { x0, y0, x1, y1 } } last yellow target frame (for its fade-out)
  box_last = nil,       -- { zone, x1, y1, x2, y2, t } last selection rectangle drawn
  tip_a = 0,            -- alpha of the drag tooltip this frame
  ctx_t = -100, ctx_seq = 0,   -- time the context menu was opened, and a counter of openings
  -- scroll y the chips of a zone get the next time that zone is drawn (0 = back to the top: a filter changed):
  -- one request per zone, consumed by the BeginChild of its inner child and kept until then, so a zone that is
  -- out of view (small window, page scrolled) does not lose it with the frame (DD.scrollAll)
  scroll_pend = {},     -- { allow = y, block = y }
  -- click on a chip of a multi-selection (2026-10-12, reworked 2026-10-13): the selection narrows to that chip
  -- at once, and what it was is kept for the double-click delay: a double-click on the chip moves the whole of
  -- it (DD.resolvePending drops it after the delay)
  pend = nil,           -- { idx, t, sig, set } the chip clicked, when, the narrowed selection's signature, the one before
  -- no FX (blank page): the zones dim by this share and a centered line says what to do (2026-10-13 audit)
  BLANK_DIM = 0.65,
  undo_seen = 0,        -- S.undo_seq at the last draw (DD.undoCheck)
  -- an edit in progress (VALUE drag, chip menu) belongs to one plugin and one parameter numbering:
  -- FX GUID + S.rescan_seq as last seen; on a change the drag is dropped and the menu closed (2026-10-13)
  edit_key = nil,
  ctx_drop = false,     -- drawContextPopup closes the open menu for real on the next frame
  -- zone layout (2026-10-12): the outer child is the zone (frame, tint, header), the inner one holds the
  -- chips under the header and scrolls. The outer one has a window padding of OUT_PAD = its border (ImGui
  -- clips a child by its border and its padding: with 0 the cursor sits on the border line and the scrollbar
  -- of the inner one is cut), so the header and the inner child are placed by hand where the PAD_X x PAD_Y
  -- padding of the old single child put them; the inner one pads the rest (chips start 10 px from the frame).
  OUT_PAD = 1, PAD_X = 10, PAD_Y = 8,
  -- the types of the "select" group of the zone headers (2026-10-13; `g` = the glyph drawn, `tip` = what
  -- the type is, for the tooltip). Selecting by type takes the chips of the zone the name filter shows,
  -- the ones scrolled out of view included; the zone then scrolls to the selection (reveal).
  KINDS = {
    { id = "continuous", word = "continuous", name = "Continuous", g = { "continuous" },
      tip = "A smooth range: frequency, gain, time, mix…" },
    { id = "stepped",    word = "stepped",    name = "Stepped",    g = { "stepped" },
      tip = "A few fixed positions: filter type, slope, mode…" },
    { id = "toggle",     word = "on/off",     name = "On/Off",     g = { "toggle" },
      tip = "Two states: enable, bypass of a section, link…" },
  },
  -- "Show" type filter of the toolbar row (back on 2026-10-13 afternoon, see DD.drawShowTabs): the kinds
  -- shown, { [kind] = true }, empty = every type ("all" lit)
  show = {},
  -- auto scroll to the selection (reveal) and the "N more" pills (2026-10-13, see drawZone / DD.pillScan)
  reveal = {},          -- { [zone] = true }: the zone scrolls to its selection once its chips are laid out
                        -- (consumed by DD.pillScan in the frame; what is left at the end of M.draw is dropped)
  reveal_next = {},     -- the same, asked in the middle of the chip pass (a move, a drop: the zone's rects are
                        -- stale, or it was drawn already): moved into `reveal` at the start of the next M.draw
  glide  = {},          -- { [zone] = { from, to, t0 } } scroll in progress, applied by the BeginChild of the inner child
  GLIDE_S = 0.15,       -- seconds of that scroll (ease-out cubic, like the chips' glide)
  pill   = {},          -- { [zone] = { up, dn, up_to, dn_to, last_up, last_dn, hov_up, hov_dn } } selected chips out of view
  sel_sig = "",         -- DD.selSig() at the end of the last draw (an undo that changed the selection reveals it)
  simsel = nil,         -- selftest only: { [idx] = true } read instead of S.sel by the reveal and the pills (M._simSel)
  -- the loaded FX as last drawn (track | GUID): on a change the name filter and Show go back to nothing and
  -- the zones to their top (2026-10-13 audit: UI locals, they survived the change and the new page opened on
  -- "no match" and "0/300" counts)
  fx_key = nil,
  zbox   = {},          -- { [zone] = { x0, y0, x1, y1 } } the zone's frame on screen (Ctrl+A picks the hovered one)
  focus_filter = false, -- Ctrl+F: the name filter field takes the keyboard focus when it is next drawn
  -- (a name filter change has no feedback of its own, 2026-10-13 evening: a lit field, a blinking field, a
  -- blinking zone, a quick glide, a slow glide, then a dissolve of the hidden chips with a fade-in of the
  -- moved ones were all tried and rejected, the last one as "not needed"; the hidden chips just go, the
  -- ones that come back get the general fade-in of DD.born)
}
local _dice_flash_t = -100 -- time of the last click on the ALLOW dice (flash)
DD.fade = require("Anim").newSectionFader(DD.FADE_S)
DD.ease = require("Anim").easeInOut
-- Show change (2026-10-16, user: "a smooth transition rather than an abrupt click"): the chips of both zones dissolve, the
-- type filter changes, the new ones fade in. DD.showClick stores the target set in show_pend (the tabs light
-- up at once: DD.showLit reads it), M.draw applies it (DD.applyShow) once the fade-out is done and the
-- fade-in starts; drawZone draws the chips under show_a. The name filter keeps no transition (2026-10-13:
-- "too much movement at every letter"); Show is a click.
DD.SHOW_FADE_S = 0.15
DD.showFade = require("Anim").newSectionFader(DD.SHOW_FADE_S)
DD.show_pend = nil      -- { set = { [kind] = true } }: the Show set waiting for the fade-out
DD.show_a = 1           -- alpha of the chips of both zones this frame
DD.show_seq = 0         -- +1 whenever the Show set changes for good (DD.applyShow, the FX change): the table view (FXRSummary) sees its whole list change
DD.view_a = 1           -- alpha of the whole area (zones or table) while the chips | table switch dissolves / fades in (TB, M.draw)

-- Asks both zones to scroll their chips to y (nil = no request) when they are next drawn.
function DD.scrollAll(y)
  DD.scroll_pend.allow, DD.scroll_pend.block = y, y
end

-- Vertical span of the click areas of the zone header buttons (select tabs, freeze, table; 2026-10-13 audit):
-- the whole header band, i.e. the dice's frame (DICE_W tall around the text row), whatever the drawn height
-- of the tab (fh + 2 px: 15 px of target was hard to hit).
function DD.bandY(y, fh)
  local y1 = math.floor(y + fh * 0.5 - DICE_W * 0.5 + 0.5)
  return y1, y1 + DICE_W
end

-- Compaction level of a zone header (and of the table view's first row), 2026-10-16 evening, when the minimum
-- window width went from 720 to 600, then 520 (user: "the minimum window width is too high", the labels must
-- stay readable and never overlap): the smallest level whose row fits in `aw` px, `needf(lv)` = the width the row
-- needs at level lv. 0 = every label; 1 = no "select:" label; 2 = no "randomize" word (the dice and "(n)");
-- 3 = the freeze button is the snowflake and "(N)"; 4 = the word "frozen" of the count is the snowflake too
-- ("12 · 1" + snowflake: a 1000+ parameter plugin in the table view at 520). The tooltips keep the full text
-- at every level. Returns the level, the width needed at it, and the width needed with every label (harness).
DD.HDR_LEVELS = 4
-- The toolbar row's own compaction (M.draw): with every label the Find field keeps at least this width; under
-- it the "Show:" label goes (the field then has 65 px at 520, 36 with the clear button).
DD.FIND_MIN = 65
-- A name filter left in the field breathes (2026-11-08, user: "we may miss that the filter is still
-- there"; variant B of the mockup, "not amber, just a neutral
-- white"): while the field holds text and is not being typed in, its border, a soft halo and a faint fill of its
-- background breathe slowly in neutral white; it fades in / out (DD.fade "fbreath"). Never while typing (the blink
-- at each letter was rejected on 2026-10-13).
DD.FB = {
  PERIOD = 3.0,     -- s, one breath
  LO     = 0.25,    -- trough of the breath (share of the peak): never quite off
  A      = 0.6,     -- intensity at the peak
  FILL   = 0.09,    -- background mix toward white at the peak (× A)
  COL    = "#F0F6FC",
  typing = false,   -- the field was active last frame
}
-- this frame's breath alpha (0 = nothing to draw)
function DD.FB.alpha(filtered)
  local b = DD.fade("fbreath", filtered and not DD.FB.typing)
  if b <= 0.001 then return 0 end
  local w = 0.5 - 0.5 * math.cos(2 * math.pi * _now / DD.FB.PERIOD)
  return b * DD.FB.A * (DD.FB.LO + (1 - DD.FB.LO) * w)
end
-- the field's background, slightly toward white (pushed over pushInputStyle's three FrameBg; pop 3)
function DD.FB.pushFill(ctx, a)
  local f = DD.FB.FILL * a
  local function ch(i) return tonumber(T.C_BG_PANEL2:sub(i, i + 1), 16) / 255 end
  local function mix(c) return c + (1 - c) * f end
  local col = reaper.ImGui_ColorConvertDouble4ToU32(mix(ch(2)), mix(ch(4)), mix(ch(6)), T.amul)
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_FrameBg(),        col)
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_FrameBgHovered(), col)
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_FrameBgActive(),  col)
end
-- border + halo over the field just drawn (the last item)
function DD.FB.draw(ctx, dl, a)
  local x1, y1 = reaper.ImGui_GetItemRectMin(ctx)
  local x2, y2 = reaper.ImGui_GetItemRectMax(ctx)
  local halo = { 0.6, 0.35, 0.15 }
  for i = 1, #halo do
    reaper.ImGui_DrawList_AddRect(dl, x1 - i, y1 - i, x2 + i, y2 + i, T.hx(DD.FB.COL, 0.45 * a * halo[i]), 4 + i, 0, 1)
  end
  reaper.ImGui_DrawList_AddRect(dl, x1, y1, x2, y2, T.hx(DD.FB.COL, math.min(1, a)), 4, 0, 1)
end
function DD.fitLevel(aw, needf)
  local need, full
  for lv = 0, DD.HDR_LEVELS do
    need = needf(lv)
    full = full or need
    if need <= aw then return lv, need, full end
  end
  return DD.HDR_LEVELS, need, full
end
DD.SEL_GAP = 10     -- space between a header's count and its select group (the table view's first row uses it too)

-- Ctrl+key chord in the panel (2026-10-13 audit: Ctrl+A selects, Ctrl+F finds): the window has the focus,
-- nothing is being typed or dragged, no popup is open (the guards of FXRPanel.handleKeys), Shift not held.
function DD.chord(ctx, key)
  if not reaper.ImGui_IsWindowFocused(ctx, reaper.ImGui_FocusedFlags_RootAndChildWindows()) then return false end
  if reaper.ImGui_IsAnyItemActive(ctx) then return false end
  if reaper.ImGui_IsPopupOpen and reaper.ImGui_PopupFlags_AnyPopupId
     and reaper.ImGui_IsPopupOpen(ctx, "", reaper.ImGui_PopupFlags_AnyPopupId()) then return false end
  local mods = reaper.ImGui_GetKeyMods(ctx)
  if (mods & reaper.ImGui_Mod_Ctrl()) == 0 or (mods & reaper.ImGui_Mod_Shift()) ~= 0 then return false end
  return reaper.ImGui_IsKeyPressed(ctx, key, false)
end

-- Scrolls the chips of a zone from y `from` to y `to` over DD.GLIDE_S (applied before the inner BeginChild).
function DD.scrollGlide(zone, from, to)
  if math.abs(to - from) < 0.5 then return end
  DD.glide[zone] = { from = from, to = to, t0 = _now }
end

-- Is this chip selected? S.sel, or the set the harness flags (M._simSel) for the reveal and the pills only.
function DD.selOf(idx)
  if DD.simsel then return DD.simsel[idx] == true end
  return S.sel[idx] == true
end

-- Alpha of a chip fading in: it was not drawn last frame (filter, FX loaded, back
-- from a hidden panel). Chips that change zone are in DD.pos_prev: they glide instead.
function DD.bornAlpha(idx)
  if DD.show_a < 0.999 or DD.view_a < 0.999 then return 1 end    -- a Show change, a view switch: the area's own fade carries every chip (no second one on top)
  local b = DD.born[idx]
  if not b and DD.pos_prev[idx] == nil then b = _now ; DD.born[idx] = b end
  if not b then return 1 end
  local k = (_now - b) / DD.FADE_S
  if k >= 1 then DD.born[idx] = nil ; return 1 end
  return DD.ease(math.max(0, k))
end

-- Selection rectangle (clipped to its zone by the caller).
function DD.paintBox(dl, x1, y1, x2, y2)
  reaper.ImGui_DrawList_AddRectFilled(dl, x1, y1, x2, y2, T.hx(Widgets.VI_BG, 0.20), 3)
  reaper.ImGui_DrawList_AddRect(dl, x1, y1, x2, y2, T.hx(Widgets.VI_BRD, 0.90), 3, 0, 1)
end

-- ── Helpers ──────────────────────────────────────────────────
-- Chip text: the (shortened) name (an own RANGE / WIDTH is an orange corner, not text).
local function label(p)
  local s = p.name
  if #s > MAX_LBL then s = s:sub(1, MAX_LBL - 1) .. "…" end
  return s
end

local GLYPH_STYLE = { continuous = CONT_STYLE, stepped = STEPS_STYLE, toggle = SW_STYLE }

local function glyphWidth(p)
  return Widgets.kindGlyphWidth(p.kind, GLYPH_S, GLYPH_STYLE[p.kind])
end

local function chipWidth(ctx, p)
  local w = reaper.ImGui_CalcTextSize(ctx, label(p)) + CHIP_PAD * 2
  if p.locked then w = w + 14 end
  if KIND_GLYPH then w = w + GLYPH_GAP + glyphWidth(p) end
  return w
end

-- ALLOW chips are taller: the value bar runs under their text.
local function chipH(zone)
  return (VALUE_BAR and zone == "allow") and BAR_CHIP_H or CHIP_H
end

-- `harness`: dev harness, S.sel (undo) and the scroll left alone. `keep_sel`: the selection stays (an undo /
-- redo clearing the filters, DD.undoCheck: the selection is part of the undo state, clearing it would make
-- a new undo point and erase the redo), the scroll still goes back to the top.
local function setFilter(text, harness, keep_sel)
  _filter = text
  _words = { neg = {} }
  for w in text:lower():gmatch("%S+") do
    -- "-word" excludes the chips whose name contains it (2026-10-10); a lone "-" is ignored
    if w:sub(1, 1) == "-" then
      if #w > 1 then _words.neg[#_words.neg + 1] = w:sub(2) end
    else
      _words[#_words + 1] = w
    end
  end
  if harness then return end
  if not keep_sel then DD.pruneSel() end     -- the selection follows the filter (2026-10-27 evening)
  -- the matches start at the top of each zone: go back there (2026-10-12, user request:
  -- a zone scrolled down kept them out of view)
  DD.scrollAll(0)
end

-- Orders a zone's chips by the global `chip_sort` (stable: ties keep the
-- plugin order, which is the order of S.params).
local SORT_FN = {
  alpha  = function(a, b)
    if a.lname ~= b.lname then return a.lname < b.lname end
    return a.idx < b.idx
  end,
  length = function(a, b)
    local la, lb = #a.name, #b.name
    if la ~= lb then return la < lb end
    if a.lname ~= b.lname then return a.lname < b.lname end
    return a.idx < b.idx
  end,
}

local function sortMode() return S.global and S.global.chip_sort or "custom" end

-- "Custom order": ALLOW follows the order kept by State (drag a chip onto
-- another one to place it); BLOCK keeps the plugin order.
local function customOrder(zone) return zone == "allow" and sortMode() == "custom" end

-- `mode` (optional) = a Config.CHIP_SORTS id instead of the zones' setting (the table's own Sort, 2026-10-13).
local function sortChips(list, zone, mode)
  mode = mode or sortMode()
  if zone == "allow" and mode == "custom" then
    local pos = S.allowPositions()
    table.sort(list, function(a, b)
      local pa, pb = pos[a.idx] or math.huge, pos[b.idx] or math.huge
      if pa ~= pb then return pa < pb end
      return a.idx < b.idx
    end)
    return
  end
  local fn = SORT_FN[mode]
  if fn then table.sort(list, fn) end
end

local function filtering()
  return #_words > 0 or #_words.neg > 0 or next(DD.show) ~= nil
end

-- Name filter: EVERY typed word must be in the name, anywhere (2026-10-09; was any
-- word, so "freq 1" also kept chips with only one of them). Plain "contains", numbers
-- too: "1 freq" finds Band 1, Band 11, Band 10... Frequency (a whole-number rule was
-- tried the same day and rejected: "1" must find "11").
function DD.matchesName(p)
  for _, w in ipairs(_words) do
    if not p.lname:find(w, 1, true) then return false end
  end
  for _, w in ipairs(_words.neg) do
    if p.lname:find(w, 1, true) then return false end
  end
  return true
end

-- The chips a zone shows: the types lit in Show (none lit = every type) and the name filter.
local function matchesFilter(p)
  if next(DD.show) ~= nil and not DD.show[p.kind] then return false end
  return DD.matchesName(p)
end

-- The selection follows the filters (2026-10-27 evening, user: "I want the select to respond to
-- the filter I activated, for chips and for the table … I keep the block rows selected and I
-- deselect the rows that were allow. same principle if I filter by type"): after a change of Show
-- or of the name filter, the selected chips the filters hide are deselected, the ones still shown stay
-- selected. (Until then the name filter cleared the whole selection, 2026-10-13, and Show kept it.)
-- Returns how many were deselected.
function DD.pruneSel()
  local n = 0
  for _, p in ipairs(S.params) do
    if S.sel[p.idx] and not matchesFilter(p) then S.sel[p.idx] = nil ; n = n + 1 end
  end
  return n
end

-- The State applied a saved state (S.undo_seq moved: an undo / redo, or the state an FX instance kept in the
-- project when it is loaded) and brought a selection back that has chips the filter hides: the filter goes
-- back to nothing so that what is selected is shown (2026-10-12, user choice). S.sel is left
-- alone: it is part of the undo state, changing it would create a new undo point and erase the redo. The
-- chips the plugin switched off (not in S.params) do not count. A click waiting for a double-click (DD.pend)
-- belongs to the selection that has just been replaced: abandoned.
function DD.undoCheck()
  local seq = S.undo_seq or 0
  if seq == DD.undo_seen then return end
  DD.undo_seen = seq
  DD.pend = nil
  -- the selection is not what it was: both zones scroll to it (2026-10-13)
  if DD.selSig() ~= DD.sel_sig then DD.reveal.allow, DD.reveal.block = true, true end
  -- the name filter only: Show keeps the selection by design (2026-10-13), so a selected chip hidden by
  -- Show is a normal state and Show is left alone here
  if #_words == 0 and #_words.neg == 0 then return end
  for _, p in ipairs(S.params) do
    if S.sel[p.idx] and not DD.matchesName(p) then
      setFilter("", false, true)
      require("Logger").ok("Filter cleared to show the restored selection.")
      return
    end
  end
end

-- Move chips and leave exactly them selected: a moved selection stays
-- selected, and a single unselected chip becomes the selection.
local function moveList(list, to_allow)
  S.setAllowedMany(list, to_allow)
  DD.reveal_next[to_allow and "allow" or "block"] = true   -- the chips land out of view? the zone scrolls to them (next frame)
  S.clearSel()
  for _, idx in ipairs(list) do S.sel[idx] = true end
end

local function findParam(idx)
  for _, q in ipairs(S.params) do if q.idx == idx then return q end end
  return nil
end

-- Lock / unlock a chip, or the whole selection when the chip is selected.
-- The clicked chip gives the direction; BLOCK chips are skipped by State.
local function lockSelection(p)
  local list = S.sel[p.idx] and S.selectedList() or { p.idx }
  S.setLockMany(list, not p.locked)
end

-- Does the lock entry apply to this chip (itself or a selected ALLOW chip)?
-- With S.LOCK_ANYWHERE every chip can be frozen, in ALLOW or BLOCK.
local function canLock(p)
  if S.LOCK_ANYWHERE then return true end
  if p.allowed then return true end
  if not S.sel[p.idx] then return false end
  for idx in pairs(S.sel) do
    local q = findParam(idx)
    if q and q.allowed then return true end
  end
  return false
end

local function moveSelection(idx, to_allow)
  local list = S.sel[idx] and S.selectedList() or { idx }
  moveList(list, to_allow)
  DD.landBounce(list)       -- double-click / menu Move: they land like a drop
end

-- Click on a chip that belongs to a multi-selection (2026-10-12): narrowing the selection to that chip at the
-- release left a double-click with the one chip to move, whatever the header of this file promised. From
-- 2026-10-12 to 2026-10-13 the click waited for the double-click delay before narrowing: the user found the
-- wait sluggish. Now the selection narrows at the release, and the one it had is kept in DD.pend = { idx, t,
-- sig, set } for the double-click delay: a double-click on the chip puts it back and moves the whole of it
-- (its undo point relabelled "allow" / "block" by S.setUndoLabel, the first click having queued "select").
-- Any other change of the selection (another click, a drag, Move, the rectangle, Esc, an undo) drops the
-- kept selection; so do a right-click and a Shift+click.
function DD.selSig()
  local l = {}
  for idx in pairs(S.sel) do l[#l + 1] = idx end
  table.sort(l)
  return table.concat(l, ",")
end

function DD.selCount()
  local n = 0
  for _ in pairs(S.sel) do n = n + 1 end
  return n
end

-- ImGui's own double-click time when it can be read, else 0.3 s.
function DD.dclickDelay(ctx)
  local delay = 0.30
  if reaper.ImGui_GetConfigVar and reaper.ImGui_ConfigVar_MouseDoubleClickTime then
    local v = reaper.ImGui_GetConfigVar(ctx, reaper.ImGui_ConfigVar_MouseDoubleClickTime())
    if type(v) == "number" and v > 0 then delay = v end
  end
  return delay
end

-- Called once per frame, after the zones. The kept selection is dropped once the double-click delay has gone
-- by, when the selection changed meanwhile, when a chip is being dragged, and when the chip is no longer there.
function DD.resolvePending(ctx)
  local pd = DD.pend
  if not pd then return end
  if DD.drag or DD.selSig() ~= pd.sig or not findParam(pd.idx) or _now - pd.t > DD.dclickDelay(ctx) then
    DD.pend = nil
  end
end

-- ── Value bar (ALLOW chips) ──────────────────────────────────
-- Along the bottom edge of the chip (v3, 2026-10-10). Three levels, one meaning each,
-- and the reach mirrors FXREngine so "lit = where the next roll can land" is exact:
--   ghost (border hue, faint) : outside RANGE
--   rail  (border hue)        : RANGE, the course the value may travel (S.reach: the
--                               chip's own, else the global one)
--   band + end stops (text hue): where the next roll can land = the engine's window,
--                               value ± WIDTH·(hi - lo) clamped into RANGE
--   white caret above the rail: the value now, the tip on the rail (amber when
--                               outside RANGE: the next roll pulls it back in)
--   orange (CUSTOM_COL, 2026-10-12): a chip with its own RANGE or WIDTH (S.customOf)
--                               draws ghost, rail, band and stops in orange instead of the
--                               zone's hues (rail at VB.OWN_RAIL_A, band at VB.OWN_LIT_A);
--                               the caret keeps its colour. The stepped segments and the
--                               on/off boxes go through the same colours, so they follow.
--   continuous : band as above, true width, inside the rail; none at WIDTH 0; one
--                stop when RANGE reduces the window to a point
--   stepped    : positions round(lo·n)..round(hi·n) on the rail; lit = the current
--                position ± round(WIDTH·(shi - slo)) clamped into them (newStepped;
--                none when that is 0), stops on the outer edges
--   on/off     : two boxes off | on: the state now a full white box (amber when RANGE
--                forces the other state), the other rail when allowed, ghost when
--                not, with WIDTH reaching into it from the shared edge
-- A frozen chip (p.included false: no roll moves it) has no band and never shows
-- amber; the rail and the caret stay.
local function drawValueBar(dl, p, bx, by, w, h, hue_rail, hue_lit, a)
  local x0 = math.floor(bx + BAR_INSET + 0.5)          -- whole pixels: crisp edges
  local x1 = math.floor(bx + w - BAR_INSET + 0.5)
  local bw = x1 - x0
  if bw < 6 then return end
  local y1  = by + h - BAR_BOTTOM
  local y0  = y1 - BAR_H
  local live = p.included == true
  local v  = S.values and S.values[p.idx]
  local wd, lo, hi = S.reach(p)                         -- the chip's own WIDTH / RANGE, else the global ones
  lo, hi = math.max(0, math.min(1, lo)), math.max(0, math.min(1, hi))
  if lo > hi then lo, hi = hi, lo end
  wd = math.max(0, math.min(1, wd or 0))
  -- own RANGE or WIDTH: the whole bar in orange (2026-10-12), so the orange never comes and goes
  local cu  = S.customOf(p.idx)
  local own = cu ~= nil and (cu.lo ~= nil or cu.width ~= nil)
  local c_ghost = T.hx(own and CUSTOM_COL or hue_rail, VB.GHOST_A * a)
  local c_rail  = own and T.hx(CUSTOM_COL, VB.OWN_RAIL_A * a) or T.hx(hue_rail, VB.RAIL_A * a)
  local c_lit   = own and T.hx(CUSTOM_COL, VB.OWN_LIT_A * a) or T.hx(hue_lit, VB.LIT_A * a)
  local c_stop  = T.hx(own and CUSTOM_COL or hue_lit, a)
  local c_now   = T.hx(CARET_COL, a)
  local c_out   = live and T.hx(CARET_OUT_COL, a) or c_now
  local ty = y0 + BAR_H * 0.5                           -- vertical center of the rail
  -- the value now: a caret pointing down, its tip on the rail's center line (2026-10-12:
  -- the 2 px tick looked just like the end stops). Tip on the center of a pixel column
  -- with an odd base: a one-pixel point and crisp base corners. Above the rail it hides
  -- nothing of the band or the stops, so it needs no dark halo; 2 px of air under the text
  local function caret(x, out)
    local tx = math.floor(math.max(x0, math.min(x1 - 1, x))) + 0.5
    local hw = VB.CARET_W * 0.5
    reaper.ImGui_DrawList_AddTriangleFilled(dl, tx - hw, ty - VB.CARET_H, tx + hw, ty - VB.CARET_H, tx, ty,
      out and c_out or c_now)   -- clockwise on screen: the anti-aliased fringe goes outward
  end
  local function rect(ax, bx2, col) reaper.ImGui_DrawList_AddRectFilled(dl, ax, y0, bx2, y1, col, 1) end
  -- end stops on the outer edges of the reach: "up to here"
  local function stops(ax, bx2)
    ax, bx2 = math.floor(ax + 0.5), math.floor(bx2 + 0.5)
    local sy0, sy1 = ty - VB.STOP_H * 0.5, ty + VB.STOP_H * 0.5
    reaper.ImGui_DrawList_AddRectFilled(dl, ax, sy0, math.min(ax + VB.STOP_W, bx2), sy1, c_stop, 1)
    reaper.ImGui_DrawList_AddRectFilled(dl, math.max(bx2 - VB.STOP_W, ax), sy0, bx2, sy1, c_stop, 1)
  end
  -- The WIDTH reach: a lit band with an end stop at each end, where the next roll can
  -- land = the engine's window clamped into RANGE, so it never leaves the rail (a stop
  -- past the rail end read as "WIDTH beats RANGE", 2026-10-10). Always its true width:
  -- a tiny WIDTH sits under the caret's tip and the stops slide out as it grows (a 10 px
  -- floor made them jump out and lied about the reach, 2026-10-10). A window RANGE
  -- reduces to a point (value outside RANGE) is one stop at that point.
  local function bracket(px0, px1, rx0, rx1)
    px0, px1 = math.max(rx0, px0), math.min(rx1, px1)
    if px1 < px0 then return end
    if px1 - px0 < VB.STOP_W then
      local sx = math.max(rx0, math.min(rx1 - VB.STOP_W, (px0 + px1) * 0.5 - VB.STOP_W * 0.5))
      sx = math.floor(sx + 0.5)
      reaper.ImGui_DrawList_AddRectFilled(dl, sx, ty - VB.STOP_H * 0.5, sx + VB.STOP_W, ty + VB.STOP_H * 0.5, c_stop, 1)
      return
    end
    rect(px0, px1, c_lit)
    stops(px0, px1)
  end

  if p.kind == "toggle" then
    -- the engine clamps the new state into [lo, hi] then snaps at 50 %: off stays
    -- reachable while lo <= 0.5, on while hi > 0.5. Two boxes off | on: the state now
    -- is a full white box (amber when RANGE rules it out: the next roll flips it), the
    -- other box is rail when RANGE allows it, ghost when it does not. WIDTH, the
    -- chance to flip (WIDTH / 2), reaches into the other box from the shared edge over
    -- WIDTH of its width, with a stop at its end: the whole box when RANGE forces the
    -- flip, nothing at WIDTH 0 or when RANGE rules the other state out (2026-10-10:
    -- "WIDTH on a toggle, what does it act on? no feedback").
    local on = v and v > 0.5
    local off_ok, on_ok = lo <= 0.5, hi > 0.5
    local mid = x0 + math.floor((bw + SEG_GAP) * 0.5 + 0.5)   -- same split as two stepped segments
    local function box(ax, bx2, cur, ok)
      if cur then rect(ax, bx2, ok and c_now or c_out)        -- the state now
      else rect(ax, bx2, ok and c_rail or c_ghost) end        -- the other state: allowed or not
    end
    box(x0, mid - SEG_GAP, v ~= nil and not on, off_ok)
    box(mid, x1,           v ~= nil and on,     on_ok)
    if live and v ~= nil then
      local other_ok = on and off_ok or (not on and on_ok)
      local forced   = on and not on_ok or (not on and not off_ok)
      local f = forced and 1 or wd
      if other_ok and f > 0 then
        local sy0, sy1 = ty - VB.STOP_H * 0.5, ty + VB.STOP_H * 0.5
        if on then        -- into the off box, leftward from the shared edge
          local bx1 = mid - SEG_GAP
          local bx0 = math.max(x0, math.floor(bx1 - (bx1 - x0) * f + 0.5))
          rect(bx0, bx1, c_lit)
          reaper.ImGui_DrawList_AddRectFilled(dl, bx0, sy0, math.min(bx0 + VB.STOP_W, bx1), sy1, c_stop, 1)
        else              -- into the on box, rightward
          local bx0 = mid
          local bx1 = math.min(x1, math.floor(bx0 + (x1 - bx0) * f + 0.5))
          rect(bx0, bx1, c_lit)
          reaper.ImGui_DrawList_AddRectFilled(dl, math.max(bx1 - VB.STOP_W, bx0), sy0, bx1, sy1, c_stop, 1)
        end
      end
    end
    return
  end

  if p.kind == "stepped" then
    local n   = math.max(1, p.steps or 1)           -- positions - 1, as in FXREngine
    local cnt = n + 1
    local slo = math.floor(lo * n + 0.5)
    local shi = math.floor(hi * n + 0.5)
    if shi < slo then slo, shi = shi, slo end
    local pos = v and math.floor(v * n + 0.5) or nil
    local out = pos and (pos < slo or pos > shi)
    -- reach: the current position ± round(WIDTH · positions inside RANGE), clamped into
    -- RANGE as the engine does (newStepped); 0 = nothing (the parameter stays). A
    -- position outside RANGE gets the one cell it will be pulled to, as long as WIDTH
    -- is not 0: the band never vanishes between two rolls
    local wa, wb
    if live and pos then
      local r = math.floor(wd * (shi - slo) + 0.5)
      if r > 0 then
        wa = math.max(slo, math.min(shi, pos - r))
        wb = math.max(slo, math.min(shi, pos + r))
      end
    end
    local step = (bw + SEG_GAP) / cnt               -- one segment + its gap
    if step - SEG_GAP >= SEG_MIN_W then
      -- segment i spans edge(i) .. edge(i + 1) - gap; edges on whole pixels, so the
      -- segments are crisp and differ by 1 px at most
      local function edge(i) return x0 + math.floor(i * step + 0.5) end
      for i = 0, n do
        local ex, ex1 = edge(i), edge(i + 1) - SEG_GAP
        if wa and i >= wa and i <= wb then rect(ex, ex1, c_lit)            -- where the roll can land
        else rect(ex, ex1, (i >= slo and i <= shi) and c_rail or c_ghost) end
      end
      if wa then stops(edge(wa), edge(wb + 1) - SEG_GAP) end
      if pos then caret((edge(pos) + edge(pos + 1) - SEG_GAP) * 0.5, out) end
    else
      -- too many positions for segments: continuous look, rail and reach at the position edges
      rect(x0, x1, c_ghost)
      local rx0, rx1 = x0 + bw * slo / cnt, x0 + bw * (shi + 1) / cnt
      rect(rx0, rx1, c_rail)
      if wa then bracket(x0 + bw * wa / cnt, x0 + bw * (wb + 1) / cnt, rx0, rx1) end
      if pos then caret(x0 + bw * (pos + 0.5) / cnt, out) end
    end
    return
  end

  -- continuous
  rect(x0, x1, c_ghost)
  local rx0, rx1 = x0 + bw * lo, x0 + bw * hi
  if rx1 - rx0 < 1 then rx0, rx1 = rx0 - 0.5, rx1 + 0.5 end   -- lo == hi: still a visible mark
  rect(rx0, rx1, c_rail)
  if v then
    local out = v < lo - 1e-6 or v > hi + 1e-6
    if live and wd > 0 then
      -- newContinuous: uniform in [v - WIDTH·(hi - lo), v + WIDTH·(hi - lo)] clamped into RANGE
      local reach = wd * (hi - lo)
      local wa = math.max(lo, math.min(hi, v - reach))
      local wb = math.max(lo, math.min(hi, v + reach))
      bracket(x0 + bw * wa, x0 + bw * wb, rx0, rx1)
    end
    caret(x0 + bw * math.max(0, math.min(1, v)), out)
  end
end

-- ── Parameter chip ───────────────────────────────────────────
local function drawChip(ctx, dl, p, zone, w_fit)
  local zc  = ZC[zone]
  local sel = S.sel[p.idx] == true
  local w   = w_fit or chipWidth(ctx, p)
  local h   = chipH(zone)
  local fh  = reaper.ImGui_GetTextLineHeight(ctx)
  local ap  = DD.bornAlpha(p.idx)           -- < 1 while the chip fades in
  if ap < 1 then T.pushAlpha(ctx, ap) end

  reaper.ImGui_InvisibleButton(ctx, "##pc_" .. p.idx, w, h)
  local hov  = reaper.ImGui_IsItemHovered(ctx)
  local rclk = reaper.ImGui_IsItemClicked(ctx, 1)
  local dclk = hov and reaper.ImGui_IsMouseDoubleClicked(ctx, 0)
  local clk = false
  if hov and reaper.ImGui_IsMouseReleased(ctx, 0) then
    local dx, dy = reaper.ImGui_GetMouseDragDelta(ctx, 0, -1)
    clk = (math.abs(dx) + math.abs(dy)) < 4
  end
  local bx, by = reaper.ImGui_GetItemRectMin(ctx)
  local lay_x, lay_y = bx, by           -- layout place (hit rects); the drawing may glide / bounce
  local fl = DD.flip
  if fl and fl.t0 then
    -- glide from the old place (off = old - new, set on the first frame after the move),
    -- in cascade (reading order of the chips that move) along a small arc
    local o = fl.off[p.idx]
    if o == nil then
      local f = fl.from[p.idx]
      o = false
      if f and math.abs(f[1] - bx) + math.abs(f[2] - by) > 0.5 then
        local dx, dy = f[1] - bx, f[2] - by
        local delay = math.min(fl.n * DD.FLIP_STAGGER, DD.FLIP_STAGGER_MAX)
        fl.n = fl.n + 1
        o = { dx, dy, delay, math.min(math.sqrt(dx * dx + dy * dy) * DD.FLIP_ARC, DD.FLIP_ARC_MAX) }
        if DD.land[p.idx] then DD.land[p.idx] = delay end   -- its bounce waits for it too
      end
      fl.off[p.idx] = o
    end
    if o then
      local k = math.max(0, math.min(1, (_now - fl.t0 - o[3]) / DD.FLIP_S))
      local r = (1 - k) ^ 3                 -- ease-out cubic (quart started too abruptly)
      bx = bx + o[1] * r
      by = by + o[2] * r - o[4] * math.sin(math.pi * (1 - r))
    end
  end
  DD.pos[p.idx] = { bx, by }            -- where it is drawn: a new move glides on from there
  local li = DD.land[p.idx]
  if li then
    -- stiff damped spring: dips down, rebounds, settles, once the chip's glide (li =
    -- its cascade delay) is nearly over
    local t = _now - DD.land_t - li
    if t > 0 and t < DD.LAND_S then
      by = by + DD.LAND_A * math.sin(t * DD.LAND_W) * math.exp(-t * DD.LAND_DECAY) * (1 - math.exp(-t / DD.RAMP))
    end
  end
  local rb = DD.rb
  if rb and _flash_set[p.idx] then
    -- roll bounce: delay set the first time the chip is drawn (reading order)
    local d = rb.dly[p.idx]
    if not d then
      d = math.min(rb.n * DD.ROLL_STAGGER, DD.ROLL_STAGGER_MAX)
      rb.n, rb.dly[p.idx] = rb.n + 1, d
    end
    local t = _now - rb.t - d
    if t > 0 and t < DD.ROLL_S then
      by = by + DD.ROLL_A * math.sin(t * DD.ROLL_W) * math.exp(-t * DD.ROLL_DECAY) * (1 - math.exp(-t / DD.RAMP))
    end
  end

  -- 2026-10-16: a chip out of view draws nothing. ImGui does not cull DrawList shapes and a chip is
  -- ~35 ReaImGui calls: with ~750 chips (Volcano 3) Chips.draw took 21 ms of a 26 ms frame, almost all of it
  -- for chips scrolled out of their zone. bx / by are where it is drawn (glide, bounces included), so a chip
  -- gliding into view is drawn; the button above (hit tests, drag source, rects) is the same for every chip.
  local shown = reaper.ImGui_IsRectVisibleEx(ctx, bx - DD.CULL_PAD, by - DD.CULL_PAD, bx + w + DD.CULL_PAD, by + h + DD.CULL_PAD)
  -- the conditions of the three faders of the drawing, shared with the culled path so they cannot diverge
  local frozen  = p.locked
  local frz_on  = frozen == true
  local cus_on  = S.customOf(p.idx) and true or false
  local veil_on = (DD.drag and DD.drag.set[p.idx] and not DD.cancel) and true or false
  if shown then
    local bg, brd, txt, gly, thick
    local bar_hue, bar_txt, bar_a = zc.brd, zc.txt, 1      -- value bar: track hue, span hue, alpha
    if sel then
      bg, brd, txt, thick = T.hx(Widgets.VI_BG, 0.42), T.hx(Widgets.VI_BRD, 0.95), T.hx("#DDD6FE"), 1.8
      gly = T.hx("#DDD6FE", 0.8)
      -- the value bar keeps the zone's green on a selected chip (2026-10-10): in violet,
      -- its light band was indistinguishable from the white "now" mark
    elseif p.locked then
      -- dimmed: same zone hue, less fill, faded text
      bg    = T.hx(zc.bg,  math.min(1, zc.bga * FREEZE_DIM + (hov and 0.06 or 0)))
      brd   = T.hx(zc.brd, math.min(1, zc.brda + (hov and 0.25 or 0)))
      txt   = T.hx(zc.txt, math.min(1, FREEZE_TXT_A + (hov and 0.2 or 0)))
      gly   = T.hx(zc.txt, FREEZE_TXT_A * 0.8)
      thick = 1.0
      bar_a = FREEZE_TXT_A          -- dimmed like the text: frozen, it will not move
    else
      bg    = T.hx(zc.bg,  math.min(1, zc.bga  + (hov and 0.10 or 0)))
      brd   = T.hx(zc.brd, math.min(1, zc.brda + (hov and 0.25 or 0)))
      txt   = T.hx(zc.txt, zc.txta or 1)
      gly   = T.hx(zc.txt, 0.75 * (zc.txta or 1))
      thick = 1.0
    end
    reaper.ImGui_DrawList_AddRectFilled(dl, bx, by, bx + w, by + h, bg, 6)
    -- roll flash: bright at once, quick ease-out fade (k²), drawn under the text
    local fk = 0
    if ROLL_FLASH and _flash_set[p.idx] then
      fk = math.max(0, 1 - (_now - _flash_t) / FLASH_S)
      fk = fk * fk
      if fk > 0 then
        reaper.ImGui_DrawList_AddRectFilled(dl, bx, by, bx + w, by + h, T.hx(FLASH_COL, FLASH_FILL_A * fk), 6)
      end
    end
    -- held flash: picked by MUTATE / the dice but could not move (amber, longer fade)
    local hk = 0
    if ROLL_FLASH and _held_set[p.idx] then
      hk = math.max(0, 1 - (_now - _flash_t) / HELD_FLASH_S)
      hk = hk * hk
      if hk > 0 then
        reaper.ImGui_DrawList_AddRectFilled(dl, bx, by, bx + w, by + h, T.hx(HELD_FLASH_COL, HELD_FILL_A * hk), 6)
      end
    end
    -- learn flash: held while touched, then ease-out fade (k²), drawn under the text
    local lk = 0
    if LEARN_FLASH and S.learn_touch and S.learn_touch[p.idx] then
      local age = _now - S.learn_touch[p.idx] - LEARN_FLASH_HOLD
      lk = (age <= 0) and 1 or math.max(0, 1 - age / LEARN_FLASH_S)
      lk = lk * lk
      if lk > 0 then
        reaper.ImGui_DrawList_AddRectFilled(dl, bx, by, bx + w, by + h, T.hx(LEARN_FLASH_COL, LEARN_FLASH_FILL_A * lk), 6)
      end
    end
    local fza = DD.fade("frz" .. p.idx, frz_on)           -- hatch + snowflake fade with freeze / unfreeze
    if FREEZE_HATCH and fza > 0.001 then
      -- hatch "///" in the chip's own color (zone, or violet when selected)
      local hc = sel and Widgets.VI_BRD or zc.brd
      Widgets.drawHatch(dl, bx, by, bx + w, by + h, T.hx(hc, math.min(1, FREEZE_HATCH_A + (hov and 0.08 or 0)) * fza), FREEZE_HATCH_GAP, FREEZE_HATCH_W)
    end
    if frozen and not sel then
      if FREEZE_STYLE ~= "none" then
        -- dashed border in the zone color, dimmed like the rest of the chip
        local dc = T.hx(zc.brd, math.min(1, FREEZE_DASH_A + (hov and 0.25 or 0)))
        Widgets.drawDashedRect(dl, bx + 0.5, by + 0.5, bx + w - 0.5, by + h - 0.5, dc, 6, FREEZE_DASH_W, FREEZE_DASH, FREEZE_GAP)
      end
    else
      reaper.ImGui_DrawList_AddRect(dl, bx, by, bx + w, by + h, brd, 6, 0, thick)
    end
    if fk > 0 then
      reaper.ImGui_DrawList_AddRect(dl, bx - 1, by - 1, bx + w + 1, by + h + 1, T.hx(FLASH_COL, FLASH_BRD_A * fk), 7, 0, 2)
    end
    if hk > 0 then
      reaper.ImGui_DrawList_AddRect(dl, bx - 1, by - 1, bx + w + 1, by + h + 1, T.hx(HELD_FLASH_COL, HELD_BRD_A * hk), 7, 0, 2)
    end
    if lk > 0 then
      reaper.ImGui_DrawList_AddRect(dl, bx - 1, by - 1, bx + w + 1, by + h + 1, T.hx(LEARN_FLASH_COL, LEARN_FLASH_BRD_A * lk), 7, 0, 2)
    end
    -- ALLOW chips carry the value bar along their bottom edge: text and glyphs sit a bit higher
    local bar = VALUE_BAR and zone == "allow"
    local cy  = by + h * 0.5 - (bar and BAR_TEXT_LIFT or 0)
    local tx = bx + CHIP_PAD
    if p.locked then
      Widgets.drawSnowflakeIcon(dl, tx + 4, cy, FREEZE_ICON_S, T.hx(C_FREEZE, (sel and 1 or 0.8) * fza))
      tx = tx + 14
    end
    reaper.ImGui_DrawList_AddText(dl, tx, cy - fh * 0.5, txt, label(p))
    -- own RANGE / WIDTH: an orange corner (2026-10-12; a dot before). Drawn after the borders, so
    -- it covers them in the corner, the violet one of a selected chip too, and at full strength
    -- there (frozen or not); a frozen chip that is not selected dims it like its text. Clockwise
    -- on screen (the anti-aliasing fringe goes outward): along the top edge, the chip's own corner
    -- arc (rounding 6, as the AddRectFilled above), down the right edge, the diagonal closes it.
    local cda = DD.fade("cd" .. p.idx, cus_on)
    if cda > 0.001 then
      local x1, side, rad = bx + w, CUSTOM_CORNER, 6
      local ccol = T.hx(CUSTOM_COL, (sel and 1 or (p.locked and FREEZE_TXT_A or 1)) * cda)
      reaper.ImGui_DrawList_PathLineTo(dl, x1 - side, by)
      reaper.ImGui_DrawList_PathArcTo(dl, x1 - rad, by + rad, rad, -math.pi * 0.5, 0)
      reaper.ImGui_DrawList_PathLineTo(dl, x1, by + side)
      reaper.ImGui_DrawList_PathFillConvex(dl, ccol)
    end
    if KIND_GLYPH then
      -- glyph centered in its own width, right after the text + GLYPH_GAP
      local gx, gy = bx + w - CHIP_PAD - glyphWidth(p) * 0.5, cy
      if p.kind == "toggle" then Widgets.drawSwitchIcon(dl, gx, gy, GLYPH_S, gly, SW_STYLE)
      elseif p.kind == "stepped" then Widgets.drawStepsIcon(dl, gx, gy, GLYPH_S, gly, STEPS_STYLE)
      else Widgets.drawContinuousIcon(dl, gx, gy, GLYPH_S, gly, CONT_STYLE) end
    end
    if bar then
      drawValueBar(dl, p, bx, by, w, h, bar_hue, bar_txt, bar_a)
    end

    -- being dragged: dimmed at its place (the insertion bar / the other zone shows where it
    -- goes); not while Ctrl cancels the move: it stays where it is
    local va = DD.fade("veil" .. p.idx, veil_on)
    if va > 0.001 then
      reaper.ImGui_DrawList_AddRectFilled(dl, bx, by, bx + w, by + h, T.hx("#000000", DD.DIM_A * va), 6)
    end
  else
    -- out of view: the faders still advance as if it were drawn (a chip frozen while scrolled away
    -- must not fade its snowflake in when it comes back)
    DD.fade("frz" .. p.idx, frz_on)
    DD.fade("cd" .. p.idx, cus_on)
    DD.fade("veil" .. p.idx, veil_on)
  end

  -- the drag tooltip fades in (the alpha must be pushed before the source opens its window).
  -- 2026-10-16: only the active item can be a source (BeginDragDropSource returns false at once when the
  -- last item, this chip's button, is not the active one): the other ~750 chips skip the push / pop pair.
  if reaper.ImGui_IsItemActive(ctx) then
    T.pushAlpha(ctx, DD.tip_a)
    if reaper.ImGui_BeginDragDropSource(ctx, 0) then
      DD.pend = nil       -- a drag abandons the wait of a click on a multi-selection, from its first frame (DD.resolvePending)
      local list = sel and S.selectedList() or { p.idx }
      local ids = {}
      for i, idx in ipairs(list) do ids[i] = tostring(idx) end
      reaper.ImGui_SetDragDropPayload(ctx, "FXR_PARAM", table.concat(ids, ","))
      reaper.ImGui_TextColored(ctx, T.hx(zc.txt), (#list > 1) and ("%d parameters"):format(#list) or p.name)
      if DD.cancel then
        reaper.ImGui_TextColored(ctx, T.hx(T.C_DISABLED), "Cancelled: nothing moves (release Ctrl to move)")
      else
        if DD.text then reaper.ImGui_TextColored(ctx, T.hx("#DDD6FE"), DD.text) end
        reaper.ImGui_TextColored(ctx, T.hx(T.C_DISABLED, 0.8), "Hold Ctrl to cancel")
      end
      reaper.ImGui_EndDragDropSource(ctx)
    end
    T.popAlpha(ctx)
  end

  if hov and not sel then
    local fval = S.formatValue(p.idx)
    _tip_id   = "pc" .. p.idx
    local hint
    if p.locked then hint = "Frozen: keeps its value (right-click to unfreeze)"
    else hint = "Shift-click: add to selection   Double-click: move\nRight-click: value, randomize, own RANGE / WIDTH, freeze" end
    if customOrder(zone) then hint = hint .. "\nDrag it between two chips to move it" end
    local kind
    if p.kind == "toggle" then kind = "on / off"
    elseif p.kind == "stepped" then kind = ("stepped, %d positions"):format((p.steps or 1) + 1)
    else kind = "continuous" end
    local own = ""
    local c = S.customOf(p.idx)
    if c then
      local parts = {}
      if c.lo then parts[#parts + 1] = ("RANGE %d – %d %%"):format(math.floor(c.lo * 100 + 0.5), math.floor(c.hi * 100 + 0.5)) end
      if c.width then parts[#parts + 1] = ("WIDTH %d %%"):format(math.floor(c.width * 100 + 0.5)) end
      own = "\nOwn " .. table.concat(parts, ", ") .. " (instead of the global one)"
    end
    _tip_text = p.name .. "  =  " .. (fval or "") .. "   [" .. kind .. "]" .. own .. "\n" .. hint
  end

  if ap < 1 then T.popAlpha(ctx) end
  return clk, dclk, rclk, lay_x, lay_y, w
end

-- Dropped chips bounce where they land (DD.land, read by drawChip). In DD: main chunk local limit.
function DD.landBounce(list)
  DD.land, DD.land_t = {}, _now + DD.LAND_DELAY
  for _, idx in ipairs(list) do DD.land[idx] = 0 end   -- + its glide delay, once known
  -- glide: every chip starts from where it is now (this frame's place, else last frame's);
  -- the new places are known from the next frame on
  local from = {}
  for idx, q in pairs(DD.pos_prev) do from[idx] = q end
  for idx, q in pairs(DD.pos) do from[idx] = q end
  DD.flip = { trig = _now, n = 0, from = from, off = {} }
end


-- Custom order of ALLOW from State (sequence + positions), once per frame.
local function allowSeqUI()
  if DD.seq_t ~= _now then
    DD.seq_t, DD.seq_pos, DD.seq = _now, S.allowPositions(), {}
    for idx, k in pairs(DD.seq_pos) do DD.seq[k] = idx end
  end
  return DD.seq, DD.seq_pos
end

local function paramName(idx)
  local q = findParam(idx)
  return q and q.name or "?"
end

-- Slot right before chip x (after = false) or right after it (after = true):
-- the anchor is the chip the drop lands before, dragged chips skipped (nil = end).
local function slotFrom(x, after)
  if not after then return x end
  local seq, pos = allowSeqUI()
  for k = (pos[x] or #seq) + 1, #seq do
    if not DD.drag.set[seq[k]] then return seq[k] end
  end
  return nil
end

-- Drag tooltip line for a slot: where in the whole order (filtered chips included). A chip the
-- plugin switched off or a rule filtered out (not in S.params) keeps its place in the order and may be the drop anchor (right: it
-- comes back where it was), but it is not on screen: the neighbours named are the nearest chips
-- that are shown, never a "?" (2026-10-12).
local function slotText(anchor)
  local seq, pos = allowSeqUI()
  local moved, off = DD.drag.set, {}
  do
    local shown = {}
    for _, q in ipairs(S.params) do shown[q.idx] = true end
    for _, idx in ipairs(seq) do if not shown[idx] then off[idx] = true end end
  end
  local prev, nxt
  for k = (anchor and pos[anchor] or #seq + 1) - 1, 1, -1 do
    if not moved[seq[k]] and not off[seq[k]] then prev = seq[k] ; break end
  end
  if anchor and not off[anchor] then
    nxt = anchor
  elseif anchor then               -- anchor switched off: the next chip that is shown after it
    for k = (pos[anchor] or #seq) + 1, #seq do
      if not moved[seq[k]] and not off[seq[k]] then nxt = seq[k] ; break end
    end
  end
  if not prev and not nxt then return "→ ALLOW" end
  if not prev then return "→ first, before " .. paramName(nxt) end
  if not nxt then return "→ last, after " .. paramName(prev) end
  return "→ between " .. paramName(prev) .. " and " .. paramName(nxt)
end

-- Zone-level drop (gaps, empty space): the chip of the hovered row nearest to
-- the mouse and the side; above the first row = before the first chip, below
-- the last one = after the last chip. rects = { { idx, x0, y0, x1, y1 }, ... }
-- in zone order: the chips in view only (drawZone's vrects). The header stays where it is while the
-- chips scroll, so the mouse over it must read as "above the first row shown", never as the row of a
-- chip scrolled out of view that happens to sit at the same height (2026-10-12).
local function nearestSlot(ctx, rects)
  local mx, my = reaper.ImGui_GetMousePos(ctx)
  if my < rects[1][3] - CHIP_GAP_Y * 0.5 then return rects[1], false end
  local hit, after = nil, true
  for _, r in ipairs(rects) do
    if my >= r[3] - CHIP_GAP_Y * 0.5 and my <= r[5] + CHIP_GAP_Y * 0.5 then
      if mx < (r[2] + r[4]) * 0.5 then hit, after = r, false ; break end
      hit, after = r, true
    elseif hit then
      break
    end
  end
  if not hit then hit, after = rects[#rects], true end
  return hit, after
end

-- Slot of a drop next to chip r (after = right side): `anchor` = the chip the
-- drop lands before in the whole order (nil = end), `vis` / `after` = where the
-- insertion bar is drawn (the hovered chip and its side).
local function makeSlot(r, after)
  return { anchor = slotFrom(r[1], after), vis = r[1], after = after }
end

-- Drop target of a chip (chip = { idx, x0, y0, x1, y1 }) or of a whole zone
-- (chip = nil, rects = its chips in order).
-- No ImGui target rectangle on the chips; the zone gets ImGui's yellow frame
-- (drawn in drawZone) when chips come from the other zone.
-- "No sorting" (custom order), ALLOW: hovering sets the slot (left / right half
-- of a chip = before / after it; a dragged chip keeps it), shown by the
-- insertion bar; the drop places the chips there. Otherwise a drop changes the zone.
-- Ctrl held (DD.cancel): no slot, no frame, and the drop moves nothing.
local function dropTarget(ctx, zone, chip, rects)
  if not reaper.ImGui_BeginDragDropTarget(ctx) then return end
  local flags = reaper.ImGui_DragDropFlags_AcceptBeforeDelivery() | reaper.ImGui_DragDropFlags_AcceptNoDrawDefaultRect()
  -- legacy flat API: the payload buffer comes BEFORE the flags ("" in, payload out);
  -- (ctx, type, flags) would take the flags as the buffer and ignore them (seen 2026-10-09)
  local rv, payload = reaper.ImGui_AcceptDragDropPayload(ctx, "FXR_PARAM", "", flags)
  if rv and payload and DD.drag and not DD.cancel then
    local list, has = DD.drag.list, DD.drag.set
    local _, _, _, _, delivery = reaper.ImGui_GetDragDropPayload(ctx)
    local foreign = false         -- chips coming from the other zone
    for _, idx in ipairs(list) do
      local q = findParam(idx)
      if q and q.allowed ~= (zone == "allow") then foreign = true ; break end
    end
    if foreign then DD.zone_next = zone end
    if customOrder(zone) then
      if chip then
        if not has[chip[1]] then
          local mx = reaper.ImGui_GetMousePos(ctx)
          DD.slot = makeSlot(chip, mx > (chip[2] + chip[4]) * 0.5)
        end
      elseif rects and #rects > 0 then
        local r, after = nearestSlot(ctx, rects)
        if not has[r[1]] then DD.slot = makeSlot(r, after) end
      else
        DD.slot = { anchor = nil }  -- empty zone
      end
      if not DD.slot and foreign then DD.slot = { anchor = nil } end
      if DD.slot then
        DD.slot_seen = true
        DD.text_next = slotText(DD.slot.anchor)
        if delivery then
          S.placeAllowed(list, DD.slot.anchor, false)
          DD.reveal_next.allow = true
          S.clearSel()
          for _, idx in ipairs(list) do S.sel[idx] = true end
          DD.slot = nil
          DD.landBounce(list)
        end
      end
    else
      if foreign then DD.text_next = "→ " .. ZC[zone].name end
      if delivery then
        moveList(list, zone == "allow")
        if foreign then DD.landBounce(list) end   -- same zone, sorted: nothing moved, no bounce
      end
    end
  end
  reaper.ImGui_EndDragDropTarget(ctx)
end

-- Insertion bar of the custom order (2026-10-09, replaces a placeholder chip):
-- light violet like the selection being dragged, a soft halo, a round cap at
-- each end; it glides to a new slot instead of jumping (DD.BAR_SPEED).
-- x = center of the gap, y0 / y1 = top / bottom of the chip it stands by.
function DD.paintBar(dl, b)       -- also draws the fading-out bar at its last place
  local top, bot = b.y0 - DD.BAR_OVER, b.y1 + DD.BAR_OVER
  local glow = DD.BAR_GLOW_A * (0.75 + 0.25 * math.sin(_now * 6))
  reaper.ImGui_DrawList_AddRectFilled(dl, b.x - DD.BAR_GLOW_W, top - 2, b.x + DD.BAR_GLOW_W, bot + 2,
    T.hx(Widgets.VI_BRD, glow), DD.BAR_GLOW_W)
  local col = T.hx(DD.BAR_COL)
  reaper.ImGui_DrawList_AddRectFilled(dl, b.x - DD.BAR_W * 0.5, top, b.x + DD.BAR_W * 0.5, bot, col, DD.BAR_W * 0.5)
  for _, cy in ipairs({ top, bot }) do
    reaper.ImGui_DrawList_AddCircleFilled(dl, b.x, cy, DD.BAR_CAP_R, col, 12)
    reaper.ImGui_DrawList_AddCircle(dl, b.x, cy, DD.BAR_CAP_R + 0.5, T.hx("#000000", 0.45), 12, 1)
  end
end

local function drawInsertBar(dl, x, y0, y1)
  local b = DD.bar
  if not b or _now - DD.bar_t > 0.1 then
    b = { x = x, y0 = y0, y1 = y1 }               -- (re)appears in place
  else
    local k = 1 - math.exp(-(_now - DD.bar_t) * DD.BAR_SPEED)
    b.x, b.y0, b.y1 = b.x + (x - b.x) * k, b.y0 + (y0 - b.y0) * k, b.y1 + (y1 - b.y1) * k
  end
  DD.bar, DD.bar_t = b, _now
  DD.paintBar(dl, b)
end

-- Draws the bar of DD.slot in a zone: by the hovered chip when it is in view,
-- after the last chip for the end, at the start of an empty zone.
-- rects = this frame's chips of the zone; x0 / y0 = top-left of the chip area.
local function drawSlotBar(dl, rects, x0, y0, h)
  local s = DD.slot
  if not s then return end
  local r, after
  if s.vis then
    for _, q in ipairs(rects) do if q[1] == s.vis then r = q ; break end end
    after = s.after
  end
  if not r and s.anchor == nil and #rects > 0 then r, after = rects[#rects], true end
  if r then
    if not _chip_rects[r[1]] then return end    -- scrolled out of view
    local x = after and (r[4] + CHIP_GAP_X * 0.5) or (r[2] - CHIP_GAP_X * 0.5)
    drawInsertBar(dl, x, r[3], r[5])
  elseif #rects == 0 then
    drawInsertBar(dl, x0 + 2, y0, y0 + h)
  end
end

-- ── Context popup (panel level) ──────────────────────────────
-- Longest prefix of s (+ "…") that fits in max_w px.
local function fitText(ctx, s, max_w)
  s = s or ""
  local tw = reaper.ImGui_CalcTextSize(ctx, s)
  if tw <= max_w then return s end
  local n = #s
  while n > 1 do
    n = n - 1
    while n > 1 and (s:byte(n + 1) or 0) >= 0x80 and (s:byte(n + 1) or 0) < 0xC0 do n = n - 1 end  -- UTF-8 boundary
    local t = s:sub(1, n) .. "…"
    local w = reaper.ImGui_CalcTextSize(ctx, t)
    if w <= max_w then return t end
  end
  return "…"
end

local function pct(v) return math.floor((v or 0) * 100 + 0.5) end

-- VALUE row: one slider per kind. Continuous = 0..1000 (0.1 % steps), stepped =
-- one notch per position (dots under the rail), on/off = a two-state switch
-- labelled with the plugin's own texts. The value is written live while the
-- slider is held; the release makes one undo point (S.setParamValue commit).
local function drawValueRow(ctx, p, lab_w, row_h, frozen)
  local cur = S.paramValue(p.idx) or 0
  local ro_max = POP_RO_W - 10
  local function fmt(v)
    local s = S.formatValue(p.idx, v)
    if not s or s == "" then s = pct(v) .. " %" end
    return fitText(ctx, s, ro_max)
  end
  local opts = { h = row_h, label_w = lab_w, readout_w = POP_RO_W, return_active = true }

  if p.kind == "toggle" then
    local dl = reaper.ImGui_GetWindowDrawList(ctx)
    local sx, sy = reaper.ImGui_GetCursorScreenPos(ctx)
    local fh = reaper.ImGui_GetTextLineHeight(ctx)
    reaper.ImGui_DrawList_AddText(dl, sx, sy + (row_h - fh) * 0.5, frozen and T.hx(T.C_DISABLED) or T.hx(T.C_TXT_PRI, 0.88), "VALUE")
    local tw = math.max(20, POP_W - lab_w - POP_RO_W)   -- same span as the slider rails
    local half = math.floor((tw - 2) / 2) - 8
    local t_off = fitText(ctx, S.formatValue(p.idx, 0) or "Off", half)
    local t_on  = fitText(ctx, S.formatValue(p.idx, 1) or "On", half)
    if t_off == t_on then t_off, t_on = "Off", "On" end
    reaper.ImGui_SetCursorScreenPos(ctx, sx + lab_w, sy)
    local is_off = cur <= 0.5
    if Toggle.draw(ctx, "fxr_pcv_tog", tw, row_h, t_off, t_on, is_off, { disabled = frozen }) then
      S.setParamValue(p.idx, is_off and 1 or 0, true)
    end
    return
  end

  local sx, sy = reaper.ImGui_GetCursorScreenPos(ctx)
  local nv, act, iv, scale
  if p.kind == "stepped" then
    scale = math.max(1, p.steps or 1)
    iv = math.floor(cur * scale + 0.5)
    opts.display_fn = function(i) return fmt(i / scale) end
    nv, act = Slider.drawInline(ctx, "fxr_pcv", "VALUE", iv, 0, scale, POP_W, frozen, nil, opts)
    if scale + 1 <= POP_STEP_DOTS then
      -- a dot under the rail for every position (same geometry as Slider.drawInline)
      local dl = reaper.ImGui_GetWindowDrawList(ctx)
      local rx, rw = sx + lab_w, math.max(20, POP_W - lab_w - POP_RO_W)
      local inner = rw - 8
      for i = 0, scale do
        local x = math.floor(rx + 4 + inner * i / scale + 0.5)
        reaper.ImGui_DrawList_AddRectFilled(dl, x - 1, sy + row_h - 2, x + 1, sy + row_h, T.hx(T.C_CFG_BASE, (i == nv and 0.95 or 0.45) * (frozen and 0.4 or 1)))
      end
    end
  else
    scale = 1000
    iv = math.floor(cur * scale + 0.5)
    opts.display_fn = function(i) return fmt(i / scale) end
    nv, act = Slider.drawInline(ctx, "fxr_pcv", "VALUE", iv, 0, scale, POP_W, frozen, nil, opts)
  end
  if act and not frozen then
    -- only a real move writes (a click that does not move keeps the plugin's exact value)
    if nv ~= iv then
      S.setParamValue(p.idx, nv / scale)
      _val_drag = { idx = p.idx, v = nv / scale }
    end
  elseif _val_drag and _val_drag.idx == p.idx then
    S.setParamValue(p.idx, _val_drag.v, true)     -- released: one undo point
    _val_drag = nil
  end
end

-- Own RANGE / WIDTH of the chip (or of the selection when the chip is selected).
-- Never dimmed (it looked disabled, 2026-10-09): the readout says "(global)" while the axis
-- follows the global slider. The two axes are independent (2026-10-16, 13 h): dragging a slider
-- gives that axis its own value, the other keeps following the global one. Orange (band and
-- handles) on the axes that are own only (S.customDiff); double-click = that axis follows the
-- global slider again (S.clearParamRange / S.clearParamWidth); "Use global" does both axes.
-- A frozen chip: both sliders disabled (asked 2026-10-09).
local function drawCustomRows(ctx, p, list, lab_w, row_h, frozen)
  local c = S.customOf(p.idx) or {}
  local dr, dw = S.customDiff(p.idx)
  local pr = S.preset
  local glo, ghi, gw = pct(pr.range_lo), pct(pr.range_hi), pct(pr.strength)
  local w, lo, hi = S.reach(p)
  local rlo, rhi = pct(lo), pct(hi)
  -- RANGE readout in the plugin's own units (2026-10-09, "not just a %"): continuous =
  -- its texts at both bounds ("-24.0 dB – +6.0 dB"), stepped = the texts of the first and
  -- last reachable positions, on/off = "Off · On" / "Off only" / "On only" with its texts.
  -- Too long for the readout column: compacted step by step (the unit once at the end
  -- "-144.0 – +24.0 dB", tight dash, trailing decimal zeros dropped "-144–+24 dB"), "%"
  -- only as the last resort or when the plugin gives no text (2026-10-09: a dB range
  -- fell back to "%" as soon as a bound got long). " (global)" follows when it still
  -- fits, else the tooltip says it. a, b = slider percents.
  local ro_max = POP_RO_W - 10
  local function fits(t) local tw = reaper.ImGui_CalcTextSize(ctx, t) ; return tw <= ro_max end
  local function fv(v) local t = S.formatValue(p.idx, v) ; return t and t:match("^%s*(.-)%s*$") or nil end
  local function units(a, b)
    local lo_, hi_ = a / 100, b / 100
    if p.kind == "toggle" then
      local off_t, on_t = fv(0) or "off", fv(1) or "on"
      local off_ok, on_ok = lo_ <= 0.5, hi_ > 0.5
      return (off_ok and on_ok) and (off_t .. " · " .. on_t) or ((off_ok and off_t or on_t) .. " only")
    end
    if p.kind == "stepped" then
      local n = math.max(1, p.steps or 1)
      lo_, hi_ = math.floor(lo_ * n + 0.5) / n, math.floor(hi_ * n + 0.5) / n
    end
    local tl, th = fv(lo_), fv(hi_)
    if not (tl and th) then return nil end
    if math.abs(hi_ - lo_) < 1e-9 then return tl end
    return tl .. " – " .. th, tl, th
  end
  -- "-24.0" -> "-24", "12.50" -> "12.5" (in the number part only)
  local function trimZeros(t)
    return (t:gsub("(%d)%.(%d-)0+(%f[^%d])", function(d, keep) return keep ~= "" and (d .. "." .. keep) or d end))
  end
  -- most readable form of the range that fits the readout column, or nil
  local function compact(full, tl, th)
    if not full then return nil end
    if fits(full) then return full end
    if not tl then return nil end              -- one text (on/off, single position) too long
    -- shared unit: "<num> <unit>" on both sides -> the unit once at the end
    local nl_, ul = tl:match("^(.-)%s*(%a[%a%%/]*)$")
    local nh_, uh = th:match("^(.-)%s*(%a[%a%%/]*)$")
    local cands = {}
    if ul and ul == uh and nl_ ~= "" and nh_ ~= "" then
      cands[#cands + 1] = nl_ .. " – " .. nh_ .. " " .. ul
      cands[#cands + 1] = nl_ .. "–" .. nh_ .. " " .. ul
      cands[#cands + 1] = trimZeros(nl_) .. "–" .. trimZeros(nh_) .. " " .. ul
    else
      cands[#cands + 1] = tl .. "–" .. th
      cands[#cands + 1] = trimZeros(tl) .. "–" .. trimZeros(th)
    end
    for _, t in ipairs(cands) do if fits(t) then return t end end
    return nil
  end
  local function rtext(a, b)
    local u = compact(units(a, b))
    if not u then u = a .. " – " .. b .. " %" end
    if not c.lo and fits(u .. POP_GLOBAL_TXT) then u = u .. POP_GLOBAL_TXT end
    return u
  end
  local x0, y0 = reaper.ImGui_GetCursorScreenPos(ctx)
  -- an own value draws the slider's span and handles in orange (Slider opts.col; 2026-10-13, user: the dot
  -- alone was not visible enough, and it went the same evening)
  local rdbl, wdbl = false, false          -- double-click on the slider: the axis follows the global again
  local nlo, nhi = Slider.drawRange(ctx, "fxr_pcr", "RANGE", rlo, rhi, 0, 100, POP_W, frozen, { glo, ghi },
    { h = row_h, label_w = lab_w, readout_w = POP_RO_W, display_fn = rtext, col = dr and CUSTOM_COL or nil,
      on_default = function() rdbl = true end })
  if not frozen then
    if rdbl then S.clearParamRange(list)
    elseif nlo ~= rlo or nhi ~= rhi then S.setParamRange(list, nlo / 100, nhi / 100) end
  end
  -- tooltip here (the menu is drawn after the zones' tooltip): full text + percents + global / own
  local rtip
  if not reaper.ImGui_IsMouseDown(ctx, 0)
     and reaper.ImGui_IsMouseHoveringRect(ctx, x0, y0, x0 + POP_W, y0 + row_h) then
    local u = units(nlo, nhi)
    rtip = ("RANGE: %s%d – %d %% of its travel\n%s\n"
      .. "Drag a handle, drag the band to move both; Ctrl = fine.")
      :format(u and (u .. "  ·  ") or "", nlo, nhi,
        dr and "Its own RANGE (orange); the global slider does not move it. Double-click: follow the global RANGE again"
        or "Follows the global RANGE")
  end
  Widgets.tooltipNow(ctx, "pcr", rtip)
  reaper.ImGui_Dummy(ctx, 1, 2)
  local cw = pct(w)
  local wx0, wy0 = reaper.ImGui_GetCursorScreenPos(ctx)
  local nw = Slider.drawInline(ctx, "fxr_pcw", "WIDTH", cw, 0, 100, POP_W, frozen, gw,
    { h = row_h, label_w = lab_w, readout_w = POP_RO_W, col = dw and CUSTOM_COL or nil,
      display_fn = function(i) return i .. " %" .. (c.width and "" or POP_GLOBAL_TXT) end,
      on_default = function() wdbl = true end })
  if not frozen then
    if wdbl then S.clearParamWidth(list)
    elseif nw ~= cw then S.setParamWidth(list, nw / 100) end
  end
  local wtip
  if not reaper.ImGui_IsMouseDown(ctx, 0)
     and reaper.ImGui_IsMouseHoveringRect(ctx, wx0, wy0, wx0 + POP_W, wy0 + row_h) then
    wtip = ("WIDTH: %d %% of its RANGE\n%s\nDrag; Ctrl = fine."):format(nw,
      dw and "Its own WIDTH (orange); the global slider does not move it. Double-click: follow the global WIDTH again"
      or "Follows the global WIDTH")
  end
  Widgets.tooltipNow(ctx, "pcw", wtip)
end

-- Randomize button of the menu (styled like RANDOMIZE: lime frame, dice at the
-- left, label centered). Click = flash of the frame + the dice grows then settles.
local function drawRandomizeButton(ctx, label, disabled)
  local clicked = Widgets.actionButton(ctx, "##pc_rnd", POP_W, POP_RND_H, POP_RND_PAL, disabled, 5)
  local dl = reaper.ImGui_GetWindowDrawList(ctx)
  local bx, by = reaper.ImGui_GetItemRectMin(ctx)
  local bw, bh = reaper.ImGui_GetItemRectSize(ctx)
  local fh = reaper.ImGui_GetTextLineHeight(ctx)
  if clicked then _pop_rnd_t = reaper.time_precise() end
  local k = math.max(0, 1 - (reaper.time_precise() - _pop_rnd_t) / POP_RND_FLASH_S)
  k = k * k
  if k > 0 then
    reaper.ImGui_DrawList_AddRectFilled(dl, bx, by, bx + bw, by + bh, T.hx(T.C_MRF_SEL, 0.35 * k), 5)
  end
  local a  = disabled and 0.4 or 1
  -- the dice rolls like RANDOMIZE's (same big button: move right and back + spin, no pop)
  local lw = reaper.ImGui_CalcTextSize(ctx, label)
  local lx = bx + (bw - lw) * 0.5 + 8
  Widgets.drawDiceIcon(dl, bx + 4, by, 26, bh, T.hx(T.C_MRF_SEL, a), nil,
    Widgets.diceRoll(_pop_rnd_t, reaper.time_precise(), Widgets.DICE_ROLL_BIG,
      Widgets.diceRollRoom(bx + 4, 26, bh, lx)))
  reaper.ImGui_DrawList_AddText(dl, lx, by + (bh - fh) * 0.5, T.hx(T.C_MRF_BASE, a), label)
  return clicked
end

-- Menu entry that leaves the menu open (Use global, Freeze / Unfreeze: asked
-- 2026-10-09): a Selectable with the no-auto-close flag (name depends on the
-- ReaImGui version; without either flag the menu closes as a MenuItem would).
local KEEP_OPEN = reaper.ImGui_SelectableFlags_NoAutoClosePopups or reaper.ImGui_SelectableFlags_DontClosePopups
local function keepOpenItem(ctx, label, disabled)
  if disabled then reaper.ImGui_BeginDisabled(ctx) end
  local clicked = reaper.ImGui_Selectable(ctx, label, false, KEEP_OPEN and KEEP_OPEN() or 0)
  if disabled then reaper.ImGui_EndDisabled(ctx) end
  return clicked and not disabled
end

-- Overlay over a disabled block of the menu (drawn on top), in color `col`.
-- `a` (optional, 0..1) = fade of the overlay (it fades with Freeze / Unfreeze in the menu).
local function offOverlay(dl, col, x0, y0, x1, y1, a)
  a = a or 1
  if a <= 0.001 then return end
  x0, y0, x1, y1 = x0 - 4, y0 - 2, x1 + 4, y1 + 2
  reaper.ImGui_DrawList_AddRectFilled(dl, x0, y0, x1, y1, T.hx(col, FROZEN_FILL_A * a), 4)
  Widgets.drawHatch(dl, x0, y0, x1, y1, T.hx(col, FROZEN_HATCH_A * a), FREEZE_HATCH_GAP, FREEZE_HATCH_W)
  reaper.ImGui_DrawList_AddRect(dl, x0, y0, x1, y1, T.hx(col, FROZEN_BRD_A * a), 4, 0, 1)
end

-- Where to open the menu so it covers none of the chips it acts on (the clicked
-- chip, or the selection it belongs to; only the chips visible on screen count),
-- asked 2026-10-09: always BELOW those chips, or at their RIGHT, never above.
-- Below inside the window, else right inside the window, else below anyway (the
-- menu may then leave the window: ReaImGui gives it its own OS window).
-- Returns x, y (screen), or nil to keep ImGui's default.
M._place = nil   -- dev harness: name of the last placement
local function menuPos(ctx, idx)
  local list = S.sel[idx] and S.selectedList() or { idx }
  local X0, Y0, X1, Y1
  for _, i in ipairs(list) do
    local r = _chip_rects[i]
    if r then
      X0 = X0 and math.min(X0, r[1]) or r[1] ; Y0 = Y0 and math.min(Y0, r[2]) or r[2]
      X1 = X1 and math.max(X1, r[3]) or r[3] ; Y1 = Y1 and math.max(Y1, r[4]) or r[4]
    end
  end
  if not X0 then M._place = "default" return nil end
  local w, h = POP_W + 2 * POP_PAD_X, _pop_h
  local vp = reaper.ImGui_GetWindowViewport(ctx)
  local wx, wy = reaper.ImGui_Viewport_GetWorkPos(vp)
  local ww, wh = reaper.ImGui_Viewport_GetWorkSize(vp)
  local mx, my = reaper.ImGui_GetMousePos(ctx)
  local function clampX(x) return math.max(wx, math.min(wx + ww - w, x)) end
  local cands = {
    { "below", clampX(mx), Y1 + POP_GAP },
    { "right", X1 + POP_GAP, math.max(wy, math.min(wy + wh - h, Y0)) },   -- top aligned with the chips
  }
  local function overlap(x, y)
    local ox = math.min(x + w, X1) - math.max(x, X0)
    local oy = math.min(y + h, Y1) - math.max(y, Y0)
    return ox > 0 and oy > 0
  end
  local function inside(x, y)
    return x >= wx - 0.5 and y >= wy - 0.5 and x + w <= wx + ww + 0.5 and y + h <= wy + wh + 0.5
  end
  for _, c in ipairs(cands) do
    if not overlap(c[2], c[3]) and inside(c[2], c[3]) then M._place = c[1] return c[2], c[3] end
  end
  M._place = "below (outside the window)"
  return cands[1][2], cands[1][3]
end

local function drawContextPopup(ctx)
  if _ctx_open then
    local x, y = menuPos(ctx, _ctx_idx)
    if x then reaper.ImGui_SetNextWindowPos(ctx, x, y, reaper.ImGui_Cond_Always()) end
    reaper.ImGui_OpenPopup(ctx, "##pc_ctx")
    DD.ctx_t, DD.ctx_seq = _now, DD.ctx_seq + 1
    _ctx_open = false
  end
  if not _ctx_idx then return end
  local p = findParam(_ctx_idx)
  if not p or DD.ctx_drop then
    -- The chip is gone (the plugin switched its part off, or the FX was deleted), or another plugin /
    -- parameter numbering took its place under the menu (DD.ctx_drop, 2026-10-13): close the popup
    -- for real. Only dropping _ctx_idx left it open in ImGui, no longer drawn, and the panel refuses
    -- Ctrl+Z / Ctrl+Y while any popup is open (FXRPanel.handleKeys) until the next click (2026-10-12).
    -- Begun at the lowest alpha (Theme.pushAlpha never goes under 0.001, so BeginPopup still
    -- returns true) it is invisible for the one frame it takes; same release of the VALUE drag
    -- as when the popup closes by itself, below (none left after a change of plugin: M.draw dropped it).
    _ctx_idx, DD.ctx_drop = nil, false
    if _val_drag then S.setParamValue(_val_drag.idx, _val_drag.v, true) ; _val_drag = nil end
    T.pushAlpha(ctx, 0)
    if reaper.ImGui_BeginPopup(ctx, "##pc_ctx") then
      reaper.ImGui_CloseCurrentPopup(ctx)
      reaper.ImGui_EndPopup(ctx)
    end
    T.popAlpha(ctx)
    return
  end
  -- fades in on open (popAlpha at the end, whether or not the popup is open)
  T.pushAlpha(ctx, DD.ease(math.max(0, math.min(1, (_now - DD.ctx_t) / DD.FADE_S))))
  Widgets.pushPopupStyle(ctx)
  -- fixed width whatever the kind (the slider readouts are drawn outside the
  -- measured items, auto-fit made the menu narrower on sliders); height auto-fits
  reaper.ImGui_SetNextWindowSize(ctx, POP_W + 2 * POP_PAD_X, 0, reaper.ImGui_Cond_Always())
  if reaper.ImGui_BeginPopup(ctx, "##pc_ctx") then
    do
      local _, ph = reaper.ImGui_GetWindowSize(ctx)
      if ph and ph > 50 then _pop_h = ph end
    end
    local fh    = reaper.ImGui_GetTextLineHeight(ctx)
    local row_h = fh + 4
    local lab_w
    do
      local w1 = reaper.ImGui_CalcTextSize(ctx, "RANGE")
      local w2 = reaper.ImGui_CalcTextSize(ctx, "WIDTH")
      local w3 = reaper.ImGui_CalcTextSize(ctx, "VALUE")
      lab_w = math.max(w1, w2, w3) + 10
    end
    local dl = reaper.ImGui_GetWindowDrawList(ctx)
    -- A frozen chip keeps its value and its settings, a BLOCK chip takes no part:
    -- VALUE, Randomize, RANGE / WIDTH and "Use global" are disabled for both (asked
    -- 2026-10-09), under an overlay (blue = frozen, red = BLOCK). On a selection,
    -- only its ALLOW chips that are not frozen are rolled / edited.
    local frozen  = p.locked == true
    local blocked = not p.allowed
    local off     = frozen or blocked
    local off_col = blocked and ZC.block.frame or C_FREEZE    -- the zone red, not the grey of its chips
    -- The chip is part of a multi-selection (2026-10-27, user: setting one chip's value from a selection
    -- of several "is confusing"): the menu then only holds what acts on the whole selection. VALUE is
    -- masked under the selection's violet, and the header counts the selection.
    local list  = S.sel[p.idx] and S.selectedList() or { p.idx }
    local nsel  = #list
    local multi = nsel > 1
    local sfx   = multi and (" (%d selected)"):format(nsel) or ""
    do
      -- name, then the tags: violet "N selected", red "in BLOCK", light blue snowflake + "frozen"
      local tags_w = 0
      local sel_tag = multi and ("%d selected"):format(nsel) or nil
      if sel_tag then tags_w = tags_w + reaper.ImGui_CalcTextSize(ctx, sel_tag) + 10 end
      if blocked then tags_w = tags_w + reaper.ImGui_CalcTextSize(ctx, "in BLOCK") + 10 end
      if frozen then tags_w = tags_w + reaper.ImGui_CalcTextSize(ctx, "frozen") + 24 end
      reaper.ImGui_TextColored(ctx, T.hx(T.C_DISABLED), fitText(ctx, p.name, POP_W - tags_w - 6))
      if sel_tag then
        reaper.ImGui_SameLine(ctx, 0, 10)
        reaper.ImGui_TextColored(ctx, T.hx(DD.BAR_COL), sel_tag)
      end
      if blocked then
        reaper.ImGui_SameLine(ctx, 0, 10)
        reaper.ImGui_TextColored(ctx, T.hx(ZC.block.tag), "in BLOCK")
      end
      if frozen then
        reaper.ImGui_SameLine(ctx, 0, 10)
        local hx, hy = reaper.ImGui_GetCursorScreenPos(ctx)
        Widgets.drawSnowflakeIcon(dl, hx + 5, hy + fh * 0.5, FREEZE_ICON_S, T.hx(C_FREEZE))
        reaper.ImGui_SetCursorScreenPos(ctx, hx + 14, hy)
        reaper.ImGui_TextColored(ctx, T.hx(C_FREEZE), "frozen")
      end
    end
    reaper.ImGui_Separator(ctx)
    local edit = {}
    for _, idx in ipairs(list) do
      local q = findParam(idx)
      if q and q.included then edit[#edit + 1] = idx end
    end

    -- VALUE: this chip only; masked (violet = the selection) while the chip is one of several selected:
    -- a value is set one chip at a time, the tooltip says to click the chip alone
    local vx, vy = reaper.ImGui_GetCursorScreenPos(ctx)
    drawValueRow(ctx, p, lab_w, row_h, off or multi)
    -- overlays fade with Freeze / Unfreeze (the menu stays open); fresh state per opening
    local function ov(key, cond) return (DD.fade(key .. DD.ctx_seq, cond and true or false)) end
    offOverlay(dl, multi and Widgets.VI_BRD or off_col, vx, vy, vx + POP_W, vy + row_h, ov("ovv", off or multi))
    if multi and reaper.ImGui_IsMouseHoveringRect(ctx, vx - 4, vy - 2, vx + POP_W + 4, vy + row_h + 2) then
      Widgets.tooltipNow(ctx, "pcv_multi",
        ("%d chips selected: a VALUE is set one chip at a time.\nClick a chip alone (no Shift) to set its value."):format(nsel))
    else
      Widgets.tooltipNow(ctx, "pcv_multi", nil)
    end
    reaper.ImGui_Separator(ctx)

    -- Randomize: this chip or the ALLOW, not frozen chips of the selection.
    -- The menu stays open: click again to re-roll.
    local movable = #edit
    local rlbl
    if movable == 0 then
      if nsel > 1 then rlbl = "Randomize (none can move)"
      else rlbl = blocked and "Randomize (in BLOCK)" or "Randomize (frozen)" end
    elseif nsel > 1 then rlbl = ("Randomize %d selected"):format(movable)
    else rlbl = "Randomize" end
    reaper.ImGui_Dummy(ctx, 1, 1)
    if drawRandomizeButton(ctx, rlbl, movable == 0) then S.randomizeParams(edit) end
    do
      local rx0, ry0 = reaper.ImGui_GetItemRectMin(ctx)
      local rx1, ry1 = reaper.ImGui_GetItemRectMax(ctx)
      offOverlay(dl, off_col, rx0, ry0 + 2, rx1, ry1 - 2, ov("ovr", movable == 0))
    end
    reaper.ImGui_Dummy(ctx, 1, 1)
    reaper.ImGui_Separator(ctx)

    -- own RANGE / WIDTH
    local why = blocked and " (in BLOCK)" or (frozen and " (frozen)" or sfx)
    reaper.ImGui_TextColored(ctx, T.hx(T.C_DISABLED), "Own RANGE / WIDTH" .. why)
    local cx, cy = reaper.ImGui_GetCursorScreenPos(ctx)
    drawCustomRows(ctx, p, edit, lab_w, row_h, off)
    local any_custom = false
    for _, idx in ipairs(edit) do if S.customOf(idx) then any_custom = true break end end
    local no_global = off or not any_custom
    if keepOpenItem(ctx, "Use global RANGE and WIDTH" .. sfx .. "##pc_glob", no_global) then S.clearParamCustom(edit) end
    do
      local _, gy1 = reaper.ImGui_GetItemRectMax(ctx)     -- bottom of "Use global"
      offOverlay(dl, off_col, cx, cy, cx + POP_W, gy1, ov("ovc", off))
    end
    reaper.ImGui_Separator(ctx)

    if canLock(p) then
      local lbl = p.locked and "Unfreeze" or ((nsel > 1) and "Freeze" or "Freeze (keep its value)")
      if keepOpenItem(ctx, lbl .. sfx .. "##pc_lock", false) then lockSelection(p) end
    end
    if reaper.ImGui_MenuItem(ctx, (p.allowed and "Move to BLOCK" or "Move to ALLOW") .. sfx) then moveSelection(p.idx, not p.allowed) end
    reaper.ImGui_EndPopup(ctx)
  else
    _ctx_idx = nil
    if _val_drag then S.setParamValue(_val_drag.idx, _val_drag.v, true) ; _val_drag = nil end
  end
  Widgets.popPopupStyle(ctx)
  T.popAlpha(ctx)
end

-- ── Type glyphs ────────────────────────────────────────────
-- Draws the glyphs of `kinds` side by side from x (vertical center cy), returns the width used.
local function kindGlyphsWidth(kinds, s)
  local w = 0
  for i, k in ipairs(kinds) do
    w = w + Widgets.kindGlyphWidth(k, s, GLYPH_STYLE[k]) + (i > 1 and 4 or 0)
  end
  return w
end

local function drawKindGlyphs(dl, kinds, x, cy, s, col)
  for i, k in ipairs(kinds) do
    if i > 1 then x = x + 4 end
    local gw = Widgets.kindGlyphWidth(k, s, GLYPH_STYLE[k])
    local gx = x + gw * 0.5
    if k == "toggle" then Widgets.drawSwitchIcon(dl, gx, cy, s, col, SW_STYLE)
    elseif k == "stepped" then Widgets.drawStepsIcon(dl, gx, cy, s, col, STEPS_STYLE)
    else Widgets.drawContinuousIcon(dl, gx, cy, s, col, CONT_STYLE) end
    x = x + gw
  end
end

-- ── Header buttons and tabs ────────────────────────────────
-- The tabs of the "select" group of a zone header share one tab look (drawTab).
local LINK_PAD, LINK_GAP = 6, 4
local TOG_ROUND  = 2
local TOG_HOV_TINT = 0.06        -- zone color alpha behind a hovered toggle
local TOG_BAR_H    = 2           -- underline bar of a Show tab that is ON (px)
local TOG_SEL_A    = 0.55        -- violet fill of a "select" tab that is ON (the selection's violet)

-- Discreet tab look of the toolbar's Show tabs and of the zone headers' "select" group. Returns the content
-- color. Two looks for two meanings (2026-10-13 audit: both had a white / zone-colored tint and an underline
-- bar, and only the words "Show:" / "select:" told them apart):
--   Show (no zone)  = a filter, it hides chips: white tint, bright text and an underline bar when ON
--   select (a zone) = a selection, every chip of its set is selected: the selection's violet fill and light
--                     violet text when ON (what a selected chip wears), no bar; hover = faint zone tint
-- (never a chip: chips are filled, bordered and rounded)
local function drawTab(dl, zone, x, y1, w, y2, on, hov, empty)
  if not zone then
    -- the Show tabs of the toolbar row act on both zones: white tint, bright text and bar
    if on or hov then
      reaper.ImGui_DrawList_AddRectFilled(dl, x, y1, x + w, y2, T.hx("#FFFFFF", on and 0.09 or TOG_HOV_TINT), TOG_ROUND)
    end
    if on then
      reaper.ImGui_DrawList_AddRectFilled(dl, x + 2, y2 - TOG_BAR_H, x + w - 2, y2, T.hx(T.C_TXT_PRI, 0.85), 1)
    end
    return on and T.hx(T.C_TXT_PRI) or (hov and T.hx(T.C_CFG_BASE) or T.hx(T.C_CFG_BASE, 0.55))
  end
  if empty then return T.hx(T.C_DISABLED, 0.45) end
  if on then
    reaper.ImGui_DrawList_AddRectFilled(dl, x, y1, x + w, y2, T.hx(hov and Widgets.VI_HOV or Widgets.VI_BG, TOG_SEL_A), TOG_ROUND)
    return T.hx(DD.BAR_COL)
  end
  if hov then
    -- (the table view's "all" has no zone color: white)
    reaper.ImGui_DrawList_AddRectFilled(dl, x, y1, x + w, y2, T.hx(ZC[zone] and ZC[zone].dot or "#FFFFFF", TOG_HOV_TINT), TOG_ROUND)
  end
  return hov and T.hx(T.C_CFG_BASE) or T.hx(T.C_CFG_BASE, 0.55)
end

-- "freeze" toggle of a zone, for the chips selected in that zone (BLOCK only with S.LOCK_ANYWHERE).
-- ON = every chip it acts on is locked (reflects the lock state, not who made the selection).
-- Click: lock them all, or unlock them all when ON. With no chip of the zone selected it
-- acts on every frozen chip of the zone = "unfreeze all" (2026-10-12, asked): lit as soon
-- as one is frozen, those hidden by the filters included (= the "· N frozen" count of the
-- header); greyed when none is.
-- Returns { list, on, every (= unfreeze all), frozen (in the zone), hidden (frozen, out of
-- the filters), outside (frozen, not selected) }.
-- `rows` (the table view, 2026-10-16): the rows listed; the zone is then the view and the targets are the whole
-- selection (the rows the view or Show hides included, counted in `sel_hidden`), or, with none selected, the
-- frozen LISTED rows.
local function lockTargets(zone, rows)
  local t = { frozen = 0, hidden = 0, outside = 0, sel_hidden = 0 }
  local sel, frz, all_locked = {}, {}, true
  local listed
  if rows then
    listed = {}
    for _, p in ipairs(rows) do listed[p.idx] = true end
  end
  for _, p in ipairs(S.params) do
    if rows then
      if S.sel[p.idx] then
        sel[#sel + 1] = p.idx
        if not p.locked then all_locked = false end
        if not listed[p.idx] then t.sel_hidden = t.sel_hidden + 1 end
      end
      if p.locked and listed[p.idx] then
        frz[#frz + 1] = p.idx
        if not S.sel[p.idx] then t.outside = t.outside + 1 end
      end
    elseif p.allowed == (zone == "allow") then
      if S.sel[p.idx] then
        sel[#sel + 1] = p.idx
        if not p.locked then all_locked = false end
      elseif p.locked then
        t.outside = t.outside + 1
      end
      if p.locked then
        frz[#frz + 1] = p.idx
        if not matchesFilter(p) then t.hidden = t.hidden + 1 end
      end
    end
  end
  t.frozen = #frz
  if #sel > 0 then t.list, t.on = sel, all_locked
  else t.list, t.on, t.every = frz, #frz > 0, true end
  return t
end

-- Group frame ("sub-border") around the header controls: neutral grey, small
-- rounding, no zone color, so a group never reads as a chip.
local GROUP_PAD_X, GROUP_PAD_Y = 4, 2
local function drawGroupBox(dl, x0, y0, x1, y1)
  reaper.ImGui_DrawList_AddRectFilled(dl, x0, y0, x1, y1, T.hx(T.C_BG_PANEL, 0.55), 3)
  reaper.ImGui_DrawList_AddRect(dl, x0, y0, x1, y1, T.hx(T.C_BORDER, 0.95), 3, 0, 1)
end

-- ── "select" group of a zone header ─────────────────────────────
-- One group frame: "select:", then four tabs, "all" (text) and one per type (glyph + word): continuous,
-- stepped, on/off (2026-10-13; since 2026-10-12 the type was a "Show" filter in the toolbar row, and the
-- header only had "select all": the user went back to the selection by type, and the selection that takes
-- chips scrolled out of view is now announced by the reveal and the "N more" pills, see drawZone).
-- Everything is computed from the zone's list d.list (the name filter applied, the chips scrolled out of
-- view included), nothing is kept: a tab is lit when every chip of its set is selected (and the set is not
-- empty), greyed and inert when the set is empty.
--   "all"   : selects the chips of d.list, or deselects them when they all are selected
--   a type  : not lit = select the chips of that type, and nothing else in the zone (Shift: add them);
--             lit = deselect them
-- The other zone is never touched. A click that selects asks the zone to scroll to the selection (reveal).
-- Glyphs only on the type tabs (the words "continuous / stepped / on/off" were drawn after the glyph when
-- both headers had the room, the morning of 2026-10-13, and dropped the same day: "it is useless, keep
-- just the glyphs"); the group never goes away and has one width.

-- Tabs of the group { id, kind (nil for "all"), w }, the width of its content (label + tabs, the frame's
-- padding excluded) and the label width.
-- `lv` = compaction level (DD.fitLevel): from 1 the "select:" label goes and the tabs start at the group's edge.
function DD.selLayout(ctx, lv)
  local lab_w = (lv or 0) >= 1 and 0 or reaper.ImGui_CalcTextSize(ctx, "select:")
  local all_w = reaper.ImGui_CalcTextSize(ctx, "all")
  local items = { { id = "all", w = LINK_PAD * 2 + all_w } }
  local inner = (lab_w > 0 and (2 + lab_w + 2 + LINK_GAP) or 0) + items[1].w
  for _, k in ipairs(DD.KINDS) do
    local w = LINK_PAD * 2 + kindGlyphsWidth(k.g, GLYPH_S)
    items[#items + 1] = { id = k.id, kind = k, w = w }
    inner = inner + LINK_GAP + w
  end
  return items, inner, lab_w
end

-- The chips of the zone's list of one type (all of them for "all"), and how many are selected.
function DD.selSet(list, kind)
  local of, nsel = {}, 0
  for _, p in ipairs(list) do
    if kind == nil or p.kind == kind then
      of[#of + 1] = p
      if S.sel[p.idx] then nsel = nsel + 1 end
    end
  end
  return of, nsel
end

-- Is chip p in the scope of `zone`? "allow" / "block" = that zone, anything else ("all": the table view's
-- every-chip view) = every chip.
function DD.inScope(zone, p)
  if zone ~= "allow" and zone ~= "block" then return true end
  return p.allowed == (zone == "allow")
end

-- Draws the group (inside its own frame) with the left edge of its content at x.
-- The table view's first row draws the same group (2026-10-16, user: "the same layout when I switch from chips to
-- table"): `zone` is then its view ("all" | "allow" | "block"), `d` = { list = the rows listed, total = the
-- chips of the view, table = true, name = "this view" } and the texts say "row" for "chip".
function DD.drawSelect(ctx, dl, zone, d, x, y, lv)
  local fh = reaper.ImGui_GetTextLineHeight(ctx)
  local items, inner, lab_w = DD.selLayout(ctx, lv)
  local y1, y2 = y - 1, y + fh + 1
  local hy1, hy2 = DD.bandY(y, fh)      -- click areas: the whole header band (2026-10-13)
  local zn = d.name or ZC[zone].name
  local noun = d.table and "row" or "chip"
  drawGroupBox(dl, x - GROUP_PAD_X, y - GROUP_PAD_Y, x + inner + GROUP_PAD_X, y + fh + GROUP_PAD_Y)
  if lab_w > 0 then reaper.ImGui_DrawList_AddText(dl, x + 2, y, T.hx(T.C_DISABLED, 0.9), "select:") end
  -- hit areas and clicks first: the tabs are then drawn as they are after the click
  local tx = lab_w > 0 and (x + 2 + lab_w + 2) or (x - LINK_GAP)     -- (the loop adds LINK_GAP before each tab)
  for _, it in ipairs(items) do
    tx = tx + LINK_GAP
    it.x = tx
    reaper.ImGui_SetCursorScreenPos(ctx, tx, hy1)
    if it.kind then
      reaper.ImGui_InvisibleButton(ctx, "##pzs_k_" .. it.id .. "_" .. zone, it.w, hy2 - hy1)
    else
      reaper.ImGui_InvisibleButton(ctx, "##pzs_all_" .. zone, it.w, hy2 - hy1)
    end
    it.hov = reaper.ImGui_IsItemHovered(ctx)
    it.of, it.nsel = DD.selSet(d.list, it.kind and it.id or nil)
    local n = #it.of
    if reaper.ImGui_IsItemClicked(ctx, 0) and n > 0 then
      local on = it.nsel == n
      DD.pend = nil
      if on then
        for _, p in ipairs(it.of) do S.sel[p.idx] = nil end
      else
        local shift = it.kind and (reaper.ImGui_GetKeyMods(ctx) & reaper.ImGui_Mod_Shift()) ~= 0
        if it.kind and not shift then
          -- a type replaces the selection of the zone (all its chips, the ones the filter hides too)
          for _, p in ipairs(S.params) do
            if DD.inScope(zone, p) then S.sel[p.idx] = nil end
          end
        end
        for _, p in ipairs(it.of) do S.sel[p.idx] = true end
        if not d.table then DD.reveal[zone] = true end
      end
      it.of, it.nsel = DD.selSet(d.list, it.kind and it.id or nil)    -- drawn as it is now
    end
    if it.hov then
      n = #it.of
      local plural = n == 1 and "" or "s"
      _tip_id = "pzs_" .. it.id .. "_" .. zone
      if it.kind then
        local k = it.kind
        if n == 0 then
          _tip_text = ("No %s %s in %s"):format(k.word, noun, zn) .. (filtering() and " matching the filters" or "")
        elseif it.nsel == n then
          _tip_text = ("Click: deselect the %d %s %s%s of %s"):format(n, k.word, noun, plural, zn)
        else
          _tip_text = ("Select the %d %s %s%s of %s, and nothing else there\nShift+click: add them to the selection\n%s")
            :format(n, k.word, noun, plural, zn, k.tip)
        end
      elseif n == 0 then
        _tip_text = ("No %ss shown in %s"):format(noun, zn)
      elseif it.nsel == n then
        _tip_text = ("Click: deselect the %d %s%s shown in %s"):format(n, noun, plural, zn)
      else
        _tip_text = ("Select the %d %s%s shown in %s"):format(n, noun, plural, zn)
        if d.total > n then _tip_text = _tip_text .. ("\nThe %d hidden by the filters stay out"):format(d.total - n) end
      end
    end
    tx = tx + it.w
  end
  for _, it in ipairs(items) do
    local n     = #it.of
    local empty = n == 0
    local on    = not empty and it.nsel == n
    local col = drawTab(dl, zone, it.x, y1, it.w, y2, on, it.hov and not empty, empty)
    local gx = it.x + LINK_PAD
    if it.kind then
      drawKindGlyphs(dl, it.kind.g, gx, y + fh * 0.5, GLYPH_S, col)
    else
      reaper.ImGui_DrawList_AddText(dl, gx, y, col, "all")
    end
  end
end

-- ── Show tabs (toolbar row) ────────────────────────────────
-- Type filter of both zones, back on 2026-10-13 afternoon (user: "the filter area must come back:
-- continuous, discrete, toggle to show only some chips"; removed that morning when the type became
-- a selection; both exist now: Show hides chips, the zone headers' "select" group picks among the chips
-- shown). A group frame as tall as the name filter field, "Show:", then "all" (text) and the glyph of each
-- type; neutral look (drawTab without a zone). **Exclusive since 2026-10-27 afternoon** (user: "I would like
-- it to be a filter to show all, continuous or another in 1 click. not categories you activate"):
-- "all" or ONE type is lit, one click = that filter (the tabs that combined types, 2026-10-13 → 2026-10-27
-- morning, and the check boxes of that morning are gone). The same group in both views (the table's zone
-- choice all · ALLOW · BLOCK is the name of its first row, FXRSummary.drawHead; it sat here for an hour on
-- 2026-10-27). A change keeps the selection (DD.showClick) and takes the zones back to the top, like the name
-- filter. The width does not depend on what is lit. DD.show: {} = every type; { [kind] = true } = that type only.
function DD.showLit(id)
  local set = DD.show_pend and DD.show_pend.set or DD.show     -- as it will be after the dissolve
  if id == "all" then return next(set) == nil end
  return set[id] == true
end

-- A click on a tab: the target set waits in DD.show_pend for the chips to fade out (M.draw then calls
-- DD.applyShow). Exclusive: "all", or one type.
function DD.showClick(id)
  local cur = DD.show_pend and DD.show_pend.set or DD.show
  if id == "all" then
    if next(cur) == nil then return end
    DD.show_pend = { set = {} }
  else
    if cur[id] then return end
    DD.show_pend = { set = { [id] = true } }
  end
end

-- The Show set takes effect (after the dissolve).
function DD.applyShow(set)
  DD.show = set
  DD.show_seq = DD.show_seq + 1
  -- The selection is kept (2026-10-13, user: "I would like show … not to affect the previous
  -- selection"; it was cleared like the name filter does): the chips Show hides stay selected and the
  -- actions (freeze, dice, Move, menu) still apply to them, so the status line says how many are hidden.
  -- The selection follows the filter (DD.pruneSel, 2026-10-27 evening): the selected chips Show hides are
  -- deselected, the status line says how many (from 2026-10-13 to then they stayed selected).
  local hidden = DD.pruneSel()
  if hidden > 0 then
    require("Logger").ok(("Show: %d selected chip%s hidden, deselected."):format(hidden, hidden == 1 and "" or "s"))
  end
  DD.scrollAll(0)        -- back to the top of the zones, as for the name filter
end

-- What a tab would show: the parameters of the plugin (the chips that exist, the ones it has switched on)
-- of that type which pass the name filter.
function DD.showCount(id)
  local n = 0
  for _, p in ipairs(S.params) do
    if (id == "all" or p.kind == id) and DD.matchesName(p) then n = n + 1 end
  end
  return n
end

-- Width of "Show:", the tabs (+ their x, set when drawn) and the whole group: 4 px | "Show:" with 2 px on each
-- side | the tabs, LINK_GAP apart | 4 px.
-- `lv` (toolbar compaction, M.draw): from 1 the "Show:" label goes and the tabs start at the group's edge.
function DD.showLayout(ctx, lv)
  local lab_w = (lv or 0) >= 1 and 0 or reaper.ImGui_CalcTextSize(ctx, "Show:")
  local all_w = reaper.ImGui_CalcTextSize(ctx, "all")
  local items = { { id = "all", w = LINK_PAD * 2 + all_w } }
  local total = 2 * GROUP_PAD_X + (lab_w > 0 and (lab_w + 4 + LINK_GAP) or 0) + items[1].w
  for _, k in ipairs(DD.KINDS) do
    local w = LINK_PAD * 2 + kindGlyphsWidth(k.g, GLYPH_S)
    items[#items + 1] = { id = k.id, kind = k, w = w }
    total = total + LINK_GAP + w
  end
  return lab_w, items, total
end

function DD.showWidth(ctx, lv)
  local _, _, total = DD.showLayout(ctx, lv)
  return total
end

-- Draws the group at the cursor, `row_h` tall, and leaves the cursor as a Dummy of its size (SameLine goes on).
function DD.drawShowTabs(ctx, dl, row_h, lv)
  local fh = reaper.ImGui_GetTextLineHeight(ctx)
  local x0, y0 = reaper.ImGui_GetCursorScreenPos(ctx)
  local lab_w, items, gw = DD.showLayout(ctx, lv)
  drawGroupBox(dl, x0, y0, x0 + gw, y0 + row_h)
  local y1 = y0 + math.floor((row_h - (fh + 2)) * 0.5)      -- tabs as tall as the ones of the zone headers
  local y2 = y1 + fh + 2
  if lab_w > 0 then reaper.ImGui_DrawList_AddText(dl, x0 + GROUP_PAD_X + 2, y1 + 1, T.hx(T.C_DISABLED, 0.9), "Show:") end
  -- hit areas and clicks first: the tabs are then drawn as they are after the click
  local x = lab_w > 0 and (x0 + GROUP_PAD_X + 2 + lab_w + 2) or (x0 + GROUP_PAD_X - LINK_GAP)   -- (+ LINK_GAP before each tab)
  for _, it in ipairs(items) do
    x = x + LINK_GAP
    it.x = x
    reaper.ImGui_SetCursorScreenPos(ctx, x, y1)
    reaper.ImGui_InvisibleButton(ctx, "##pshow_" .. it.id, it.w, y2 - y1)
    it.hov = reaper.ImGui_IsItemHovered(ctx)
    local lit = DD.showLit(it.id)
    if reaper.ImGui_IsItemClicked(ctx, 0) then DD.showClick(it.id) end
    local tip
    if it.hov then
      reaper.ImGui_SetMouseCursor(ctx, reaper.ImGui_MouseCursor_Hand())
      -- the count follows the name filter (what the tab would show): it says so while one is set
      local n = DD.showCount(it.id)
      local what = ("%d parameter%s%s"):format(n, n == 1 and "" or "s",
        (#_words > 0 or #_words.neg > 0) and " matching the name filter" or "")
      if it.kind then
        tip = ("%s: %s\n%s\n%s"):format(it.kind.name, what, it.kind.tip,
          lit and "Shown alone now ('all' shows every type again)" or "Click: show this type only")
      else
        tip = "All types: " .. what .. (lit and "" or "\nClick: show every type again")
      end
    end
    Widgets.tooltip(ctx, "pshow_" .. it.id, tip)
    x = x + it.w
  end
  for _, it in ipairs(items) do
    local col = drawTab(dl, nil, it.x, y1, it.w, y2, DD.showLit(it.id), it.hov, false)
    if it.kind then
      drawKindGlyphs(dl, it.kind.g, it.x + LINK_PAD, y1 + 1 + fh * 0.5, GLYPH_S, col)
    else
      reaper.ImGui_DrawList_AddText(dl, it.x + LINK_PAD, y1 + 1, col, "all")
    end
  end
  reaper.ImGui_SetCursorScreenPos(ctx, x0, y0)
  reaper.ImGui_Dummy(ctx, gw, row_h)
end

-- Room for the longest of its labels, so the header does not jump when the label changes with the
-- selection: "unfreeze all (N)" with N = the frozen chips of the zone (2026-10-16; the count changes only
-- when the user freezes / unfreezes, the width with its digits), or "unfreeze (N)" with N = the chips of the
-- zone (as the dice reserves its "(n)", 2026-10-13).
-- `lv` = compaction level (DD.fitLevel): from 3 the words go, the button is the snowflake and "(N)".
local function lockBtnWidth(ctx, total, frozen, lv)
  local words = (lv or 0) < 3
  local w1 = reaper.ImGui_CalcTextSize(ctx, (words and "unfreeze all (" or "(") .. tostring(frozen or 0) .. ")")
  local w2 = reaper.ImGui_CalcTextSize(ctx, (words and "unfreeze (" or "(") .. tostring(total or 0) .. ")")
  return LINK_PAD * 2 + FREEZE_ICON_S + 5 + math.max(w1, w2)
end

-- Draws the lock button (inside its own group frame) with its left edge at x. The label follows the
-- action (2026-10-13, user: the button never said "unfreeze"): "unfreeze (N)" when the N selected chips of
-- the zone are all frozen, "unfreeze all (N)" when nothing is selected in the zone and it would unfreeze
-- the N frozen chips (asked the same day: without "all", the scope was not clear and a misclick was feared;
-- the count since 2026-10-16: "no count of the number of frozen chips"), "freeze (N)" otherwise (the count
-- since the audit of the same evening: the scope was said in the table's toolbar, "(3)" / "(all)", and
-- not here); snowflake + label centered in the fixed width.
-- `rows` (optional): the table view's first row draws it too (the rows listed, see lockTargets).
local function drawLockToggle(ctx, dl, zone, x, y, total, frozen, rows, lv)
  local fh = reaper.ImGui_GetTextLineHeight(ctx)
  local w  = lockBtnWidth(ctx, total, frozen, lv)
  local tg = lockTargets(zone, rows)
  local y1, y2 = y - 1, y + fh + 1
  local hy1, hy2 = DD.bandY(y, fh)      -- click area: the whole header band (2026-10-13)
  drawGroupBox(dl, x - GROUP_PAD_X, y - GROUP_PAD_Y, x + w + GROUP_PAD_X, y + fh + GROUP_PAD_Y)
  reaper.ImGui_SetCursorScreenPos(ctx, x, hy1)
  reaper.ImGui_InvisibleButton(ctx, "##pzs_lock_" .. zone, w, hy2 - hy1)
  if reaper.ImGui_IsItemClicked(ctx, 0) and #tg.list > 0 then
    S.setLockMany(tg.list, not tg.on)
    tg = lockTargets(zone, rows)       -- drawn as it is now (after an unfreeze all: greyed at once)
  end
  local list, on = tg.list, tg.on
  local empty = #list == 0
  local hov = reaper.ImGui_IsItemHovered(ctx) and not empty
  -- disabled: all grey · usable: blue snowflake · hover: light blue highlight · ON: blue text + tint
  if on and not empty then
    reaper.ImGui_DrawList_AddRectFilled(dl, x, y1, x + w, y2, T.hx(C_FREEZE, hov and 0.22 or 0.13), TOG_ROUND)
  elseif hov then
    reaper.ImGui_DrawList_AddRectFilled(dl, x, y1, x + w, y2, T.hx(C_FREEZE, 0.12), TOG_ROUND)
  end
  local col = empty and T.hx(T.C_DISABLED, 0.5)
           or (on and T.hx(C_FREEZE) or (hov and T.hx(T.C_TXT_PRI) or T.hx(T.C_CFG_BASE, 0.9)))
  local flake = empty and col or T.hx(C_FREEZE)   -- blue as soon as the button is usable
  local label
  if (lv or 0) >= 3 then
    label = empty and "" or ("(" .. #list .. ")")      -- compact (narrow window): the snowflake says freeze, the tooltip the rest
  else
    label = empty and "freeze" or (tg.every and on and ("unfreeze all (" .. #list .. ")"))
      or ((on and "unfreeze" or "freeze") .. " (" .. #list .. ")")
  end
  local lw  = label ~= "" and reaper.ImGui_CalcTextSize(ctx, label) or 0
  local gap = label ~= "" and 5 or 0
  local cx = x + math.floor((w - (FREEZE_ICON_S + gap + lw)) * 0.5)
  Widgets.drawSnowflakeIcon(dl, cx + FREEZE_ICON_S * 0.5, y + fh * 0.5, FREEZE_ICON_S, flake)
  if label ~= "" then reaper.ImGui_DrawList_AddText(dl, cx + FREEZE_ICON_S + gap, y, col, label) end
  if reaper.ImGui_IsItemHovered(ctx) then
    _tip_id = "pzs_lock_" .. zone
    local zn = ZC[zone] and ZC[zone].name or ""
    if rows then
      -- the table view: the whole selection, the rows the view or Show hides included; with none selected, the
      -- frozen rows listed
      if empty then
        _tip_text = "Freeze: select rows first (or, with none selected, there is no frozen row listed to unfreeze)"
      elseif tg.every then
        _tip_text = ("Unfreeze all: the %d frozen row%s listed (no row selected)"):format(#list, #list == 1 and "" or "s")
      elseif on then _tip_text = ("Unfreeze the %d selected row%s"):format(#list, #list == 1 and "" or "s")
      else
        _tip_text = ("Freeze the %d selected row%s: they keep their value through every roll"):format(#list, #list == 1 and "" or "s")
      end
      if not tg.every and tg.outside > 0 then
        _tip_text = _tip_text .. ("\nClear the selection (Esc) to unfreeze all %d frozen row%s listed"):format(tg.frozen, tg.frozen == 1 and "" or "s")
      end
      if tg.sel_hidden > 0 then
        _tip_text = _tip_text .. ("\n%d of the selected rows hidden by the view / Show (still selected)"):format(tg.sel_hidden)
      end
      return
    end
    if empty then _tip_text = "Freeze: select " .. zn .. " chips first (or right-click a chip)"
    elseif tg.every then
      _tip_text = ("Unfreeze all: the %d frozen %s chip(s) (no %s chip selected)"):format(#list, zn, zn)
        .. (tg.hidden > 0 and ("\n%d of them hidden by the filters"):format(tg.hidden) or "")
    elseif on then _tip_text = ("Unfreeze the %d selected %s chip(s)"):format(#list, zn)
    elseif zone == "allow" then
      _tip_text = ("Freeze the %d selected ALLOW chip(s): they keep their value through every roll"):format(#list)
    else
      _tip_text = ("Freeze the %d selected BLOCK chip(s).\nBlocked parameters never move anyway; the freeze stays\nif you move them to ALLOW."):format(#list)
    end
    -- a selection in the zone stands in for "unfreeze all": say how to get it
    if not tg.every and tg.outside > 0 then
      _tip_text = _tip_text .. ("\nClear the selection (Esc) to unfreeze all %d frozen %s chip(s)"):format(tg.frozen, zn)
    end
  end
end

-- "roll" dice of the ALLOW header, between the select group and freeze: randomize
-- the selected ALLOW chips only (same plain draw as RANDOMIZE, a real random: an
-- on/off may stay; own undo point). "(n)" next to it = the selected ALLOW chips
-- that can move: frozen ones are not counted. Greyed while none can move. A click
-- flashes the frame and pops the dice.
local function rollableSelection()
  local n, sel_n, total = 0, 0, 0
  for _, p in ipairs(S.params) do
    if p.allowed then
      total = total + 1
      if S.sel[p.idx] then
        sel_n = sel_n + 1
        if p.included then n = n + 1 end
      end
    end
  end
  return n, sel_n, total
end

-- Room for "(n)" sized on the number of ALLOW chips, so the header does not
-- jump while the selection grows.
-- `lv` = compaction level (DD.fitLevel): from 2 the word "randomize" goes, the dice and "(n)" stay.
local function diceBtnWidth(ctx, total, lv)
  local lw = (lv or 0) >= 2 and 0 or (reaper.ImGui_CalcTextSize(ctx, "randomize") + 4)
  local cw = reaper.ImGui_CalcTextSize(ctx, "(" .. total .. ")")
  return LINK_PAD * 2 + DICE_W + DICE_TXT_GAP + lw + cw
end

-- Draws the dice button (inside its own group frame) with its left edge at x.
-- `hid` (optional, the table view): how many of the selected ALLOW chips its rows hide (view / Show); the
-- tooltip counts them.
local function drawDiceButton(ctx, dl, x, y, w, n, sel_n, hid, lv)
  local fh = reaper.ImGui_GetTextLineHeight(ctx)
  local empty = n == 0
  -- taller than the other header groups (2026-10-13): the dice is DICE_W square, centered on the text row;
  -- its frame fills the header band (2 px of air under the zone's top border, the inner child right under it)
  local y1 = math.floor(y + fh * 0.5 - DICE_W * 0.5 + 0.5)
  local y2 = y1 + DICE_W
  local gx0, gy0 = x - GROUP_PAD_X, y1 - GROUP_PAD_Y
  local gx1, gy1 = x + w + GROUP_PAD_X, y2 + GROUP_PAD_Y
  drawGroupBox(dl, gx0, gy0, gx1, gy1)
  reaper.ImGui_SetCursorScreenPos(ctx, x, y1)
  reaper.ImGui_InvisibleButton(ctx, "##pzs_dice", w, y2 - y1)
  local hov = reaper.ImGui_IsItemHovered(ctx) and not empty
  if reaper.ImGui_IsItemClicked(ctx, 0) and not empty then
    _dice_flash_t = _now
    S.randomizeSelected()
  end
  -- click flash: lime frame fill + glow border, ease-out (k²)
  local fk = math.max(0, 1 - (_now - _dice_flash_t) / DICE_FLASH_S)
  fk = fk * fk
  if fk > 0 then
    reaper.ImGui_DrawList_AddRectFilled(dl, gx0, gy0, gx1, gy1, T.hx(DICE_COL, DICE_FLASH_A * fk), 3)
    reaper.ImGui_DrawList_AddRect(dl, gx0 - 1, gy0 - 1, gx1 + 1, gy1 + 1, T.hx(DICE_COL, 0.95 * fk), 4, 0, 2)
  elseif hov then
    reaper.ImGui_DrawList_AddRectFilled(dl, x, y1, x + w, y2, T.hx(DICE_COL, 0.14), TOG_ROUND)
  end
  -- disabled: grey dice · usable: lime dice (like RANDOMIZE), brighter on hover;
  -- the click pops it (grows by DICE_POP, settles back with the flash)
  local lit  = hov or fk > 0
  local fill = empty and T.hx(T.C_DISABLED, 0.35) or T.hx(DICE_COL, lit and 1 or 0.85)
  local fg   = empty and T.hx(T.C_DISABLED, 0.75) or T.hx(T.C_TXT_PRI)
  local grow = 1 + DICE_POP * fk
  local dw, dh = DICE_W * grow, (y2 - y1) * grow
  local dcx, dcy = x + LINK_PAD + DICE_W * 0.5, (y1 + y2) * 0.5
  Widgets.drawDiceIcon(dl, dcx - dw * 0.5, dcy - dh * 0.5, dw, dh, fill, fg,
    Widgets.diceRoll(_dice_flash_t, _now, Widgets.DICE_ROLL_SOFT))
  local ccol = empty and T.hx(T.C_DISABLED, 0.6) or (lit and T.hx(T.C_TXT_PRI) or T.hx(T.C_CFG_BASE, 0.9))
  -- "randomize" in lime like the dice (color code: lime = randomize; the word was asked for on 2026-10-13,
  -- the dice alone did not read as a button), then "(n)" in the usual text grey
  local lx = x + LINK_PAD + DICE_W + DICE_TXT_GAP
  local lw = 0
  if (lv or 0) < 2 then       -- compact (narrow window): the dice and "(n)" only, the tooltip says randomize
    lw = reaper.ImGui_CalcTextSize(ctx, "randomize") + 4
    local lcol = empty and T.hx(T.C_DISABLED, 0.6) or T.hx(DICE_COL, lit and 1 or 0.85)
    reaper.ImGui_DrawList_AddText(dl, lx, y, lcol, "randomize")
  end
  reaper.ImGui_DrawList_AddText(dl, lx + lw, y, ccol, "(" .. n .. ")")
  if reaper.ImGui_IsItemHovered(ctx) then
    _tip_id = "pzs_dice"
    if sel_n == 0 then _tip_text = "Roll the selection: select ALLOW chips first"
    elseif empty then _tip_text = ("Roll the selection: the %d selected chip(s) are frozen"):format(sel_n)
    elseif n < sel_n then
      _tip_text = ("Randomize the %d selected ALLOW chip(s) that are not frozen\n(%d frozen keep their value), with the same RANGE and WIDTH as RANDOMIZE."):format(n, sel_n - n)
    else
      _tip_text = ("Randomize the %d selected ALLOW chip(s) only, with the same RANGE and WIDTH as RANDOMIZE."):format(n)
    end
    if hid and hid > 0 then
      _tip_text = _tip_text .. ("\n%d of the selected ALLOW chips hidden by the view / Show (still selected)"):format(hid)
    end
  end
end

-- ── View switch: chips | table (2026-10-16) ──────────────────
-- Two views of the same model (user, validated on a mockup the same day: "a button to switch IN THE SAME
-- MAIN WINDOW between the chip view and the table view"): the separate "Parameters" window and the "table" button
-- of the zone headers are gone. A two-position switch at the start of the toolbar row picks what the PARAMETERS
-- section shows below it: the two zones, or the table (FXRSummary.drawEmbedded, in the place of the zones). In the
-- look of the Show tabs (drawTab without a zone) with two drawn icons: four small pills on two rows = chips, a
-- 3 x 3 grid = table. The choice is the global setting `view`; a click puts the target in TB.pend, the area
-- dissolves (DD.view_a), M.draw applies it and the new view fades in, as a Show change does.
-- One table for its state and functions (main chunk local limit).
local TB = {
  mod    = require("FXRSummary"),
  FADE_S = 0.15,           -- dissolve, then fade-in (= a Show change)
  pend   = nil,            -- "chips" | "table": a switch waiting for the dissolve
  ICON_W = 14,
  VIEWS  = {
    { id = "chips", tip = "Chips view" },
    { id = "table", tip = "Table view" },
  },
}
TB.fade = require("Anim").newSectionFader(TB.FADE_S)

function TB.cur() return (S.global and S.global.view == "table") and "table" or "chips" end

-- Width of the switch: its frame (GROUP_PAD_X each side) around two tabs.
function TB.width()
  return 2 * GROUP_PAD_X + 2 * (LINK_PAD * 2 + TB.ICON_W) + LINK_GAP
end

-- Four small pills on two rows, centered on (cx, cy): the chips.
function TB.iconChips(dl, cx, cy, col)
  local h, gap = 4, 2
  local y = math.floor(cy - (2 * h + gap) * 0.5 + 0.5)
  local rows = { { 7, 5 }, { 5, 7 } }
  for _, ws in ipairs(rows) do
    local x = math.floor(cx - TB.ICON_W * 0.5 + 0.5)
    for _, w in ipairs(ws) do
      reaper.ImGui_DrawList_AddRectFilled(dl, x, y, x + w, y + h, col, h * 0.5)
      x = x + w + gap
    end
    y = y + h + gap
  end
end

-- A table, 14 x 12, centered on (cx, cy): a frame, its header row filled, one row line and one column line
-- (2026-10-27, option B of the mockup; the 3 x 3 grid of squares read "grid", user: "it should look more
-- like a table").
function TB.iconTable(dl, cx, cy, col)
  local w, h = TB.ICON_W, 12
  local x0 = math.floor(cx - w * 0.5 + 0.5)
  local y0 = math.floor(cy - h * 0.5 + 0.5)
  reaper.ImGui_DrawList_AddRect(dl, x0 + 0.5, y0 + 0.5, x0 + w - 0.5, y0 + h - 0.5, col, 1.5, 0, 1)
  reaper.ImGui_DrawList_AddRectFilled(dl, x0, y0, x0 + w, y0 + 4, col, 1.5)           -- header row
  reaper.ImGui_DrawList_AddLine(dl, x0 + 0.5, y0 + 8, x0 + w - 0.5, y0 + 8, col, 1)   -- a row line
  reaper.ImGui_DrawList_AddLine(dl, x0 + 5, y0 + 4, x0 + 5, y0 + h - 0.5, col, 1)     -- the first column
end

-- Draws the switch at the cursor, `row_h` tall, and leaves the cursor as a Dummy of its size (SameLine goes on).
function TB.draw(ctx, dl, row_h)
  local fh = reaper.ImGui_GetTextLineHeight(ctx)
  local x0, y0 = reaper.ImGui_GetCursorScreenPos(ctx)
  local gw = TB.width()
  drawGroupBox(dl, x0, y0, x0 + gw, y0 + row_h)
  local y1 = y0 + math.floor((row_h - (fh + 2)) * 0.5)      -- tabs as tall as the Show tabs
  local y2 = y1 + fh + 2
  local bw = LINK_PAD * 2 + TB.ICON_W
  local lit = TB.pend or TB.cur()                            -- as it will be: the tab lights up at the click
  local x = x0 + GROUP_PAD_X
  local hov = {}
  for i, v in ipairs(TB.VIEWS) do
    reaper.ImGui_SetCursorScreenPos(ctx, x, y1)
    reaper.ImGui_InvisibleButton(ctx, "##pview_" .. v.id, bw, y2 - y1)
    hov[i] = reaper.ImGui_IsItemHovered(ctx)
    if reaper.ImGui_IsItemClicked(ctx, 0) and lit ~= v.id then TB.pend = v.id ; lit = v.id end
    Widgets.tooltip(ctx, "pview_" .. v.id, v.tip)
    x = x + bw + LINK_GAP
  end
  x = x0 + GROUP_PAD_X
  for i, v in ipairs(TB.VIEWS) do
    local col = drawTab(dl, nil, x, y1, bw, y2, lit == v.id, hov[i], false)
    if hov[i] then reaper.ImGui_SetMouseCursor(ctx, reaper.ImGui_MouseCursor_Hand()) end
    local cx, cy = x + bw * 0.5, (y1 + y2) * 0.5
    if v.id == "chips" then TB.iconChips(dl, cx, cy, col) else TB.iconTable(dl, cx, cy, col) end
    x = x + bw + LINK_GAP
  end
  reaper.ImGui_SetCursorScreenPos(ctx, x0, y0)
  reaper.ImGui_Dummy(ctx, gw, row_h)
end

-- ── Zone ─────────────────────────────────────────────────────
-- Chips of a zone (after the name filter), its total and how many are frozen. S.params only holds
-- the parameters that are chips: the filtered-out ones are in no zone.
local function zoneData(zone)
  local d = { list = {}, total = 0, frozen = 0 }
  for _, p in ipairs(S.params) do
    if p.allowed == (zone == "allow") then
      d.total = d.total + 1
      if p.locked then d.frozen = d.frozen + 1 end
      if matchesFilter(p) then d.list[#d.list + 1] = p end
    end
  end
  return d
end

-- Left part of a zone header: "ALLOW  12 · 1 frozen" (the only live count of the
-- panel, 2026-10-09; shown / total while filtering). `lv` >= 4 (compaction, DD.fitLevel): " · 1" and the
-- snowflake in the place of the word (DD.drawCount draws it).
local function zoneCountTexts(d, lv)
  local cs = filtering() and (#d.list .. "/" .. d.total) or tostring(d.total)
  -- always shown, "· 0 frozen" greyed (2026-10-09, user request: no popping in / out)
  if (lv or 0) >= 4 then return cs, (" · %d"):format(d.frozen) end
  return cs, (" · %d frozen"):format(d.frozen)
end

-- Widths of the two texts of a count (zoneCountTexts), the snowflake of level 4 included in the second.
function DD.countWidth(ctx, cs, fz, lv)
  local cw = reaper.ImGui_CalcTextSize(ctx, cs)
  local fw = reaper.ImGui_CalcTextSize(ctx, fz)
  return cw, fw + ((lv or 0) >= 4 and (3 + FREEZE_ICON_S) or 0)
end

-- The count of a header at (x, y): "12" then " · 1 frozen" (grey <-> light blue as frozen goes 0 <-> more; `key`
-- names its fader). Shared by the zone headers and the table view's first row. Returns the widths of the two texts.
function DD.drawCount(ctx, dl, key, x, y, cs, fz, frozen, lv)
  local fza = DD.fade("fzc" .. key, frozen > 0)
  local cw, fw = DD.countWidth(ctx, cs, fz, lv)
  reaper.ImGui_DrawList_AddText(dl, x, y, T.hx(T.C_DISABLED), cs)
  if fza < 0.999 then reaper.ImGui_DrawList_AddText(dl, x + cw, y, T.hx(T.C_DISABLED, 1 - fza), fz) end
  if fza > 0.001 then reaper.ImGui_DrawList_AddText(dl, x + cw, y, T.hx(C_FREEZE, 0.75 * fza), fz) end
  if (lv or 0) >= 4 then
    -- compact header: the word "frozen" is the snowflake, after the number
    local fh = reaper.ImGui_GetTextLineHeight(ctx)
    local tw = reaper.ImGui_CalcTextSize(ctx, fz)
    local ix = x + cw + tw + 3 + FREEZE_ICON_S * 0.5
    if fza < 0.999 then Widgets.drawSnowflakeIcon(dl, ix, y + fh * 0.5, FREEZE_ICON_S, T.hx(T.C_DISABLED, 1 - fza)) end
    if fza > 0.001 then Widgets.drawSnowflakeIcon(dl, ix, y + fh * 0.5, FREEZE_ICON_S, T.hx(C_FREEZE, 0.75 * fza)) end
  end
  return cw, fw
end

-- Text of a zone with no chip to show (2026-10-12). Chips in the zone that the filters hide:
-- "no match". Nothing lit at all: its hint.
-- In DD: main chunk local limit.
function DD.emptyText(zone, total)
  if total > 0 then return "no match" end
  return ZC[zone].hint
end

-- ── Reveal and "N more" pills (2026-10-13) ────────────────────
-- The selection can hold chips scrolled out of view, and nothing said so. Two answers, both read from the
-- chips' screen rectangles of this frame (the inner child of a zone, after pass 2 of drawZone):
--  - reveal: DD.reveal[zone] is set by what makes chips land in / be selected in a zone (a click of the
--    select group, a move, a drop, an undo that changed the selection; never a click on a chip, a Shift+click,
--    a rectangle, Esc). The zone then scrolls (a glide) so that the topmost selected chip is at the top of the
--    view, unless one selected chip is already entirely in view.
--  - pills "▲ N more" / "▼ N more" at the top / bottom edge of the view, right-aligned on the chips' limit:
--    how many selected chips have their center above / below the view; a click scrolls to the nearest one.
--    The click areas are submitted before the chips (the first item submitted gets the hover: the pill wins
--    over the chips it covers) from last frame's counts; the drawing comes last, over the chips.
function DD.pillOf(zone)
  local pl = DD.pill[zone]
  if not pl then
    pl = { up = 0, dn = 0, up_to = 0, dn_to = 0, last_up = 0, last_dn = 0, hov_up = false, hov_dn = false }
    DD.pill[zone] = pl
  end
  return pl
end

-- Rectangle of a pill: x0, y0, w, h. `right` = its right edge, wy / wh = the view of the inner child. Inset by
-- the zone's padding: at the bottom, the click area then never reaches below the last row at the end of the
-- scroll (an item below it would grow the content by that much for a frame, and the scroll with it).
function DD.pillBox(ctx, n, right, wy, wh, up)
  local fh = reaper.ImGui_GetTextLineHeight(ctx)
  local tw = reaper.ImGui_CalcTextSize(ctx, ("%d more"):format(n))
  local h  = fh + 4
  local w  = 8 + 7 + 5 + tw + 8
  return right - w, up and (wy + DD.PAD_Y) or (wy + wh - DD.PAD_Y - h), w, h
end

-- Click areas of the pills, from the counts of the last frame; the cursor goes back to (kx, ky). None when
-- the zone shows no chip (`empty`): an item placed at the top of a scrolled view keeps the content that
-- tall for a frame, and a list that a filter emptied stayed scrolled one frame longer (harness frame 13,
-- 2026-10-13).
function DD.pillZones(ctx, zone, kx, ky, kw, empty)
  local pl = DD.pillOf(zone)
  pl.hov_up, pl.hov_dn = false, false
  if empty then pl.up, pl.dn = 0, 0 end
  if pl.up <= 0 and pl.dn <= 0 then return end
  local _, wy = reaper.ImGui_GetWindowPos(ctx)
  local _, wh = reaper.ImGui_GetWindowSize(ctx)
  local scroll_y = reaper.ImGui_GetScrollY(ctx)
  for _, up in ipairs({ true, false }) do
    local n = up and pl.up or pl.dn
    if n > 0 then
      local x0, y0, w, h = DD.pillBox(ctx, n, kx + kw, wy, wh, up)
      reaper.ImGui_SetCursorScreenPos(ctx, x0, y0)
      reaper.ImGui_InvisibleButton(ctx, (up and "##pzp_up_" or "##pzp_dn_") .. zone, w, h)
      local hov = reaper.ImGui_IsItemHovered(ctx)
      if up then pl.hov_up = hov else pl.hov_dn = hov end
      if reaper.ImGui_IsItemClicked(ctx, 0) then DD.scrollGlide(zone, scroll_y, up and pl.up_to or pl.dn_to) end
      if hov then
        reaper.ImGui_SetMouseCursor(ctx, reaper.ImGui_MouseCursor_Hand())
        _tip_id = "pzp_" .. (up and "up_" or "dn_") .. zone
        _tip_text = ("%d selected chip%s %s the view\nClick: scroll to the next one"):format(n, n == 1 and "" or "s",
          up and "above" or "below")
      end
    end
  end
  reaper.ImGui_SetCursorScreenPos(ctx, kx, ky)
end

-- After pass 2: the reveal asked for this zone, and the counts / scroll targets of the pills.
-- rects = { idx, x0, y0, x1, y1 } of every chip of the zone (screen), scroll_y = scroll now, wy / wh = the view.
function DD.pillScan(zone, rects, scroll_y, wy, wh)
  local reveal = DD.reveal[zone]
  DD.reveal[zone] = nil
  local pl = DD.pillOf(zone)
  local vb = wy + wh
  local above, below, near_up, near_dn, first, inview = 0, 0, nil, nil, nil, false
  for _, r in ipairs(rects) do
    if DD.selOf(r[1]) then
      if not first or r[3] < first then first = r[3] end
      if r[3] >= wy and r[5] <= vb then inview = true end
      local cy = (r[3] + r[5]) * 0.5
      if cy < wy then above, near_up = above + 1, r[3]
      elseif cy > vb then below, near_dn = below + 1, near_dn or r[3] end
    end
  end
  if reveal and first and not inview then
    DD.scrollGlide(zone, scroll_y, math.max(0, scroll_y + (first - wy) - DD.PAD_Y))
  end
  pl.up, pl.dn = above, below
  if above > 0 then pl.last_up = above ; pl.up_to = math.max(0, scroll_y + (near_up - wy) - DD.PAD_Y) end
  if below > 0 then pl.last_dn = below ; pl.dn_to = math.max(0, scroll_y + (near_dn - wy) - DD.PAD_Y) end
end

-- Draws the pills, last in the inner child (over the chips, clipped by it). They fade in and out; the last
-- count is kept for the fade-out. Every pushAlpha is popped right away.
function DD.pillDraw(ctx, dl, zone, kx, kw)
  local pl = DD.pillOf(zone)
  local fh = reaper.ImGui_GetTextLineHeight(ctx)
  local _, wy = reaper.ImGui_GetWindowPos(ctx)
  local _, wh = reaper.ImGui_GetWindowSize(ctx)
  for _, up in ipairs({ true, false }) do
    local n = up and pl.up or pl.dn
    local a = DD.fade((up and "pup" or "pdn") .. zone, n > 0)
    local shown = n > 0 and n or (up and pl.last_up or pl.last_dn)
    if a > 0.001 and shown > 0 then
      local x0, y0, w, h = DD.pillBox(ctx, shown, kx + kw, wy, wh, up)
      local hov = up and pl.hov_up or pl.hov_dn
      T.pushAlpha(ctx, a)
      local x1, y1 = x0 + w, y0 + h
      reaper.ImGui_DrawList_AddRectFilled(dl, x0, y0, x1, y1, T.hx(hov and Widgets.VI_HOV or Widgets.VI_BG, hov and 0.97 or 0.94), h * 0.5)
      reaper.ImGui_DrawList_AddRect(dl, x0, y0, x1, y1, T.hx(Widgets.VI_BRD, 0.95), h * 0.5, 0, 1)
      local col = hov and T.hx(T.C_TXT_PRI) or T.hx(DD.BAR_COL)
      local cx, cy = x0 + 8 + 3.5, y0 + h * 0.5
      if up then
        reaper.ImGui_DrawList_AddTriangleFilled(dl, cx - 3.5, cy + 2.5, cx + 3.5, cy + 2.5, cx, cy - 2.5, col)
      else
        reaper.ImGui_DrawList_AddTriangleFilled(dl, cx - 3.5, cy - 2.5, cx + 3.5, cy - 2.5, cx, cy + 2.5, col)
      end
      reaper.ImGui_DrawList_AddText(dl, x0 + 8 + 7 + 5, y0 + (h - fh) * 0.5, col, ("%d more"):format(shown))
      T.popAlpha(ctx)
    end
  end
end

-- ── Edge blink of the chips a roll moved out of view (2026-10-16) ────────────────
-- MUTATE on a plugin with many chips moves chips that are scrolled out of view, and nothing said so (user:
-- "we can't see whether it moved out of view. make a blink at the position at the bottom of the border").
-- For every chip of the last roll whose center is above / below the view of the zone, a soft glow pulses
-- along the top / bottom edge of the view, over the chip's columns: a gradient (AddRectFilledMultiColor),
-- bright on the edge and gone EDGE.H px inward, the roll flash's white, amber for a chip picked but stuck
-- (_flash_set / _held_set, so UNDO / REDO flashes pulse too). EDGE.BLINKS sin² pulses over EDGE.S, each from
-- dark to bright to dark, the whole dying out. Same day, in order: a 3 px bar, 1 s, three blinks a second
-- ("lasts too long or there are too many"); 0.6 s and two cosine blinks ("too violent, not smooth enough").
-- Drawn after the chips and under the "N more" pills, clipped by the inner child.
-- The spans are merged per edge and color before drawing: the chips of one column overlap from one row to
-- the next, and drawn one by one twenty of them stacked to a solid bar (review, 2026-10-16); 1 to 4 colors
-- computed, a handful of rectangles whatever the plugin.
DD.EDGE = {
  H      = 6,      -- px: depth of the glow (a gradient, bright on the edge, transparent inward)
  S      = 0.8,    -- seconds from the roll to gone (the chip flash lasts FLASH_S = 0.7)
  BLINKS = 2,      -- soft pulses over S (sin²: dark, bright, dark, bright, dark)
  A      = 0.75,   -- alpha at the brightest
}
function DD.edgeFlash(dl, rects, wy, wh)
  if not ROLL_FLASH then return end
  local age = _now - _flash_t
  if age < 0 or age > DD.EDGE.S then return end
  if next(_flash_set) == nil and next(_held_set) == nil then return end
  local u = age / DD.EDGE.S
  local a = DD.EDGE.A * math.sin(math.pi * DD.EDGE.BLINKS * u) ^ 2 * (1 - 0.4 * u)
  if a <= 0.01 then return end
  local vb = wy + wh
  -- x spans of the chips out of view: 1 = top white, 2 = top amber, 3 = bottom white, 4 = bottom amber
  local spans = { {}, {}, {}, {} }
  for _, r in ipairs(rects) do
    local idx = r[1]
    local held = _held_set[idx]
    if held or _flash_set[idx] then
      local cy = (r[3] + r[5]) * 0.5
      local k = (cy < wy and 1) or (cy > vb and 3) or nil
      if k then
        local s = spans[k + (held and 1 or 0)]
        s[#s + 1] = { r[2], r[4] }
      end
    end
  end
  for k = 1, 4 do
    local s = spans[k]
    if #s > 0 then
      table.sort(s, function(p, q) return p[1] < q[1] end)
      local hex  = (k % 2 == 0) and HELD_FLASH_COL or FLASH_COL     -- amber drawn after white, over it
      local col, col0 = T.hx(hex, a), T.hx(hex, 0)
      local y0, y1 = wy, wy + DD.EDGE.H
      if k > 2 then y0, y1 = vb - DD.EDGE.H, vb end
      -- the glow: bright on the edge of the view, transparent inward
      local function glow(x0, x1)
        if k <= 2 then reaper.ImGui_DrawList_AddRectFilledMultiColor(dl, x0, y0, x1, y1, col, col, col0, col0)
        else reaper.ImGui_DrawList_AddRectFilledMultiColor(dl, x0, y0, x1, y1, col0, col0, col, col) end
      end
      local x0, x1 = s[1][1], s[1][2]
      for i = 2, #s do
        if s[i][1] <= x1 then
          if s[i][2] > x1 then x1 = s[i][2] end
        else
          glow(x0, x1)
          x0, x1 = s[i][1], s[i][2]
        end
      end
      glow(x0, x1)
    end
  end
end

local function drawZone(ctx, dl, zone, zone_h, d)
  local zc = ZC[zone]
  local fh = reaper.ImGui_GetTextLineHeight(ctx)
  local list, total, frozen = d.list, d.total, d.frozen
  sortChips(list, zone)

  -- Two children (2026-10-12: the header no longer scrolls with the chips). The outer one is the zone:
  -- frame, tint, rounded corners, the fixed height of the layout (M.draw), no scroll of its own; it holds the
  -- header. The inner one, right under the header, holds the chips and scrolls. The window padding of the
  -- outer one is DD.OUT_PAD (= its border): the header and the inner child are placed by hand, where the
  -- PAD_X x PAD_Y padding of the old single child put them (see DD).
  reaper.ImGui_PushStyleVar(ctx,   reaper.ImGui_StyleVar_ChildRounding(),   8)
  reaper.ImGui_PushStyleVar(ctx,   reaper.ImGui_StyleVar_ChildBorderSize(), 1)
  reaper.ImGui_PushStyleVar(ctx,   reaper.ImGui_StyleVar_WindowPadding(),   DD.OUT_PAD, DD.OUT_PAD)
  reaper.ImGui_PushStyleVar(ctx,   reaper.ImGui_StyleVar_ItemSpacing(),     CHIP_GAP_X, CHIP_GAP_Y)
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ChildBg(), T.hx(zc.tint, zc.tinta))
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Border(),  T.hx(zc.frame, 0.30))

  local cflags = reaper.ImGui_ChildFlags_Borders and reaper.ImGui_ChildFlags_Borders() or 0
  local wflags = reaper.ImGui_WindowFlags_NoScrollbar() | reaper.ImGui_WindowFlags_NoScrollWithMouse()
  -- fixed height given by the layout (M.draw, half the height left for each zone); the chips scroll in the inner child
  local visible = reaper.ImGui_BeginChild(ctx, "##pz_" .. zone, 0, zone_h, cflags, wflags)
  local rects = {}         -- { idx, x0, y0, x1, y1 } of the chips, in order (selection box, custom-order drop)
  local vrects = {}        -- the ones of them in view: a drop on the zone (the header included) looks for its slot among those
                           -- only, a chip scrolled out of view or under the header is never the target
  if visible then
    local ox, oy = reaper.ImGui_GetWindowPos(ctx)
    local ww, wh = reaper.ImGui_GetWindowSize(ctx)
    local sx, sy = ox + DD.PAD_X, oy + DD.PAD_Y      -- origin of the header
    local aw     = ww - 2 * DD.PAD_X                 -- and its width
    reaper.ImGui_DrawList_AddCircleFilled(dl, sx + 4, sy + fh * 0.5, 3.5, T.hx(zc.dot))
    reaper.ImGui_DrawList_AddText(dl, sx + 13, sy, T.hx(zc.dot), zc.name)
    -- left: count right after the name, drawn once the compaction level is known (its level 4 shortens it)
    local nw  = reaper.ImGui_CalcTextSize(ctx, zc.name)
    local cx0 = sx + 13 + nw + HDR_COUNT_GAP
    -- after the count, in a row (2026-10-09): the select group (2026-10-13), freeze, then the dice (ALLOW)
    local has_lock = LOCK_TOGGLE and (zone == "allow" or S.LOCK_ANYWHERE)
    local has_dice = ROLL_BUTTON and zone == "allow"
    local dn, dsel, dtot
    if has_dice then dn, dsel, dtot = rollableSelection() end
    -- zone width the whole header needs at a compaction level (the count, the select group, freeze and the dice,
    -- with their frames and gaps); the level drawn is the first that fits (DD.fitLevel, 2026-10-16 evening: the
    -- window can be 520 wide). (The table button left the header on 2026-10-16.)
    local function need(lv)
      local cs, fz = zoneCountTexts(d, lv)
      local cw, fw = DD.countWidth(ctx, cs, fz, lv)
      local _, sa  = DD.selLayout(ctx, lv)
      return math.ceil(cx0 + cw + fw + DD.SEL_GAP + 2 * GROUP_PAD_X - sx + sa
        + (has_lock and (lockBtnWidth(ctx, total, frozen, lv) + 2 * GROUP_PAD_X + GROUP_GAP) or 0)
        + (has_dice and (diceBtnWidth(ctx, dtot, lv) + 2 * GROUP_PAD_X + GROUP_GAP) or 0))
    end
    local lv, fits, full = DD.fitLevel(aw, need)
    local cs, fz = zoneCountTexts(d, lv)
    local cw, fw = DD.drawCount(ctx, dl, zone, cx0, sy, cs, fz, frozen, lv)      -- grey "· 0 frozen" <-> light blue
    if reaper.ImGui_IsMouseHoveringRect(ctx, cx0, sy, cx0 + cw + fw, sy + fh) then
      _tip_id = "pz_cnt_" .. zone
      _tip_text = (filtering() and ("%d of the %d chips of %s match the filters"):format(#list, total, zc.name)
        or ("%d chip%s in %s"):format(total, total == 1 and "" or "s", zc.name))
        .. (frozen > 0 and ("\n%d frozen: %s"):format(frozen, zone == "allow"
          and "they keep their value through every roll" or "they stay frozen if moved to ALLOW") or "")
    end
    local next_x = cx0 + cw + fw + DD.SEL_GAP + GROUP_PAD_X      -- 16, then 12 until 2026-10-13 (same reason as GROUP_GAP)
    local _, sa_w = DD.selLayout(ctx, lv)
    local lock_w = lockBtnWidth(ctx, total, frozen, lv)
    DD.drawSelect(ctx, dl, zone, d, next_x, sy, lv)
    -- zone width this whole header needs (at its level, and with every label) vs the width it has (harness)
    M._hdr_need[zone], M._hdr_aw[zone], M._hdr_lv[zone], M._hdr_full[zone] = fits, aw, lv, full
    next_x = next_x + sa_w + GROUP_PAD_X + GROUP_GAP + GROUP_PAD_X
    if has_lock then
      drawLockToggle(ctx, dl, zone, next_x, sy, total, frozen, nil, lv)
      next_x = next_x + lock_w + GROUP_PAD_X + GROUP_GAP + GROUP_PAD_X
    end
    if has_dice then drawDiceButton(ctx, dl, next_x, sy, diceBtnWidth(ctx, dtot, lv), dn, dsel, nil, lv) end
    reaper.ImGui_SetCursorScreenPos(ctx, sx, sy)
    reaper.ImGui_Dummy(ctx, aw, fh + 6)     -- room for the group frames (the dice's, 2 px taller below the row)

    -- The inner child: right under the header, down to the bottom of the frame (inside its border), as
    -- wide as the frame; the chips scroll in it, the header stays where it is.
    local ix, iy = ox + DD.OUT_PAD, sy + fh + 6     -- + 4 until 2026-10-13 (the 20 px dice)
    reaper.ImGui_SetCursorScreenPos(ctx, ix, iy)
    -- a filter changed: back to the top (applied by this BeginChild, not a frame late). The request of this
    -- zone is consumed here and nowhere else: a zone that was not drawn (out of view) keeps it for later.
    local scroll_req = DD.scroll_pend[zone]
    if scroll_req then
      DD.scroll_pend[zone] = nil
      DD.glide[zone] = nil                  -- a request (filter changed) wins over a glide in progress
      if reaper.ImGui_SetNextWindowScroll then reaper.ImGui_SetNextWindowScroll(ctx, -1, scroll_req) end
    else
      -- glide to the selection (reveal, pills): the scroll is set every frame until the end, then dropped
      local g = DD.glide[zone]
      if g and reaper.ImGui_SetNextWindowScroll then
        local k = (_now - g.t0) / DD.GLIDE_S
        local y = g.to
        if k >= 1 then DD.glide[zone] = nil
        else y = g.from + (g.to - g.from) * (1 - (1 - k) ^ 3) end
        reaper.ImGui_SetNextWindowScroll(ctx, -1, y)
      end
    end
    -- Its own style, pushed here and popped right after BeginChild whatever it returns: the padding that
    -- puts the chips PAD_X from the frame (OUT_PAD of the outer child + the rest) and PAD_Y under the header,
    -- and no background (the outer child has the tint).
    local cf_in = reaper.ImGui_ChildFlags_AlwaysUseWindowPadding and reaper.ImGui_ChildFlags_AlwaysUseWindowPadding() or 0
    reaper.ImGui_PushStyleVar(ctx,   reaper.ImGui_StyleVar_WindowPadding(), DD.PAD_X - DD.OUT_PAD, DD.PAD_Y)
    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ChildBg(), T.hx("#000000", 0))
    local vis_in = reaper.ImGui_BeginChild(ctx, "##pzc_" .. zone, ww - 2 * DD.OUT_PAD,
      math.max(1, oy + wh - DD.OUT_PAD - iy), cf_in, 0)
    reaper.ImGui_PopStyleColor(ctx, 1)
    reaper.ImGui_PopStyleVar(ctx, 1)
    if vis_in then
      -- What opens a window inside a child takes the padding in force: the drag tooltip of a chip gets the
      -- zones' padding, not the 1 px of the outer child (popped before EndChild)
      reaper.ImGui_PushStyleVar(ctx, reaper.ImGui_StyleVar_WindowPadding(), DD.PAD_X, DD.PAD_Y)
      T.pushAlpha(ctx, DD.show_a)          -- the dissolve of a Show change (popped before the PopStyleVar)
      local kx, ky = reaper.ImGui_GetCursorScreenPos(ctx)             -- where the chips start (scrolls with them)
      local kw     = select(1, reaper.ImGui_GetContentRegionAvail(ctx))
      DD.pillZones(ctx, zone, kx, ky, kw, #list == 0)     -- click areas of the "N more" pills, before the chips (they win the hover)

      -- Pass 1: break the chips into rows; with JUSTIFY.CHIP, share each row's
      -- leftover width between its chips so the row spans the whole zone.
      local widths, row_start = {}, {}
      do
        local rows, row, roww = {}, {}, 0
        for i, p in ipairs(list) do
          local w = chipWidth(ctx, p)
          if #row > 0 and roww + CHIP_GAP_X + w > kw then
            rows[#rows + 1] = { idx = row, w = roww }
            row, roww = {}, 0
          end
          row[#row + 1] = i
          roww = roww + (#row > 1 and CHIP_GAP_X or 0) + w
          widths[i] = w
        end
        if #row > 0 then rows[#rows + 1] = { idx = row, w = roww, last = true } end
        for _, r in ipairs(rows) do
          row_start[r.idx[1]] = true
          local extra = kw - r.w
          local fill = JUSTIFY.CHIP and extra > 0
          if fill and r.last and not JUSTIFY.LAST then
            fill = (#rows == 1 and false) or (r.w / kw >= JUSTIFY.LAST_MIN)
          end
          if fill then
            local per, used = extra / #r.idx, 0
            for k, i in ipairs(r.idx) do
              if k < #r.idx then
                local add = math.floor(per)
                widths[i] = widths[i] + add ; used = used + add
              else
                widths[i] = widths[i] + (extra - used)   -- last chip absorbs rounding
              end
            end
          end
        end
      end

      -- Pass 2: draw (new row = no SameLine)
      for i, p in ipairs(list) do
        if i > 1 and not row_start[i] then reaper.ImGui_SameLine(ctx, 0, CHIP_GAP_X) end
        local clk, dclk, rclk, bx, by, bw = drawChip(ctx, dl, p, zone, widths[i])
        rects[#rects + 1] = { p.idx, bx, by, bx + bw, by + chipH(zone) }
        if reaper.ImGui_IsItemVisible(ctx) then
          _chip_rects[p.idx] = { bx, by, bx + bw, by + chipH(zone) }
          vrects[#vrects + 1] = rects[#rects]
        end
        dropTarget(ctx, zone, rects[#rects])
        if dclk then
          -- double-click: the whole selection moves; when its first click narrowed a multi-selection to this
          -- chip (DD.pend), that selection comes back first and moves whole, under one "allow" / "block" point
          local pd = DD.pend
          DD.pend = nil
          local back = pd and pd.idx == p.idx and pd.set and DD.selSig() == pd.sig
            and _now - pd.t <= DD.dclickDelay(ctx)
          if back then
            for idx in pairs(pd.set) do if findParam(idx) then S.sel[idx] = true end end
          end
          moveSelection(p.idx, zone ~= "allow")
          if back then S.setUndoLabel(zone ~= "allow" and "allow" or "block") end
        elseif clk then
          -- click = select only this chip; Shift-click = add it / remove it
          local shift = (reaper.ImGui_GetKeyMods(ctx) & reaper.ImGui_Mod_Shift()) ~= 0
          DD.pend = nil
          if shift then
            if S.sel[p.idx] then S.sel[p.idx] = nil else S.sel[p.idx] = true end
          elseif S.sel[p.idx] and DD.selCount() > 1 then
            -- a chip of a multi-selection: this chip alone, at once (2026-10-13); the selection it had is
            -- kept for a double-click that would follow (DD.resolvePending drops it after the delay)
            local keep = {}
            for idx in pairs(S.sel) do keep[idx] = true end
            S.clearSel()
            S.sel[p.idx] = true
            DD.pend = { idx = p.idx, t = _now, sig = DD.selSig(), set = keep }
          else
            S.clearSel()
            S.sel[p.idx] = true
          end
        end
        if rclk then
          -- right-click selects the chip like a click, unless it already belongs to
          -- the selection (the menu then acts on the whole selection), asked 2026-10-09
          DD.pend = nil
          if not S.sel[p.idx] then
            S.clearSel()
            S.sel[p.idx] = true
          end
          _ctx_idx  = p.idx
          _ctx_open = true
        end
      end
      -- the view of the chips, now that every chip rectangle is known: reveal of the selection, "N more" pills
      local scroll_y = reaper.ImGui_GetScrollY(ctx)
      local _, wy = reaper.ImGui_GetWindowPos(ctx)
      local _, wh_in = reaper.ImGui_GetWindowSize(ctx)
      DD.pillScan(zone, rects, scroll_y, wy, wh_in)
      -- custom-order drag: the insertion bar over the chips (ALLOW)
      -- (fades in and out; when it goes, the last bar keeps fading where it stood)
      local bar_on = customOrder(zone) and DD.drag ~= nil and not DD.cancel and DD.slot ~= nil
      local bar_a  = DD.fade("bar" .. zone, bar_on and true or false)
      if bar_on then
        T.pushAlpha(ctx, bar_a)
        drawSlotBar(dl, rects, kx, ky - DD.PAD_Y, chipH(zone))
        T.popAlpha(ctx)
      elseif bar_a > 0.001 and DD.bar and customOrder(zone) then
        T.pushAlpha(ctx, bar_a)
        DD.paintBar(dl, DD.bar)
        T.popAlpha(ctx)
      end
      local hint_a = DD.fade("hint" .. zone, #list == 0)
      if #list == 0 then
        local hx, hy = reaper.ImGui_GetCursorScreenPos(ctx)
        reaper.ImGui_DrawList_AddText(dl, hx, hy, T.hx(T.C_DISABLED, 0.6 * hint_a), S.track and DD.emptyText(zone, total) or "")
        reaper.ImGui_Dummy(ctx, kw, fh)
      end

      -- Background button under the chips (drawn after them, so the chips keep
      -- hover priority): captures press + drag on empty space for the rectangle
      -- selection instead of letting ImGui move the window.
      local _, ey = reaper.ImGui_GetCursorScreenPos(ctx)
      -- starts at the top of the inner child (under the header: a press between the header buttons does not
      -- start a rectangle, which would clear the selection); reaches the bottom of the child when the chips
      -- do not fill it (1 px short of the padding: no scrollbar), the bottom where it stands unscrolled:
      -- taken from the scrolled view, it kept a list that shrinks (filter, chips moved out, smaller plugin)
      -- scrolled down, the chips above the view, creeping up 1 px a frame (2026-10-12)
      local bg_top = ky - DD.PAD_Y
      M._scroll[zone] = scroll_y      -- harness
      ey = math.max(ey, math.floor(wy + wh_in - DD.PAD_Y - scroll_y) - 1)
      reaper.ImGui_SetCursorScreenPos(ctx, kx, bg_top)
      reaper.ImGui_InvisibleButton(ctx, "##pz_bg_" .. zone, math.max(1, kw), math.max(fh, ey - bg_top))
      if reaper.ImGui_IsItemActivated(ctx) then
        -- Shift held at the start: keep the current selection and add to it
        local shift = (reaper.ImGui_GetKeyMods(ctx) & reaper.ImGui_Mod_Shift()) ~= 0
        local base = {}
        if shift then for idx in pairs(S.sel) do base[idx] = true end end
        DD.pend = nil
        S.clearSel()
        for idx in pairs(base) do S.sel[idx] = true end
        local mx, my = reaper.ImGui_GetMousePos(ctx)
        _box = { zone = zone, x = mx, y = my, base = base }
      end
      if _box and _box.zone == zone and reaper.ImGui_IsMouseDown(ctx, 0) then
        local mx, my = reaper.ImGui_GetMousePos(ctx)
        local x1, y1 = math.min(_box.x, mx), math.min(_box.y, my)
        local x2, y2 = math.max(_box.x, mx), math.max(_box.y, my)
        -- the rectangle is clipped to the view of the chips, for the selection as for the drawing: what
        -- is taken is what is shown (a chip scrolled out of view stays out)
        local wx, wy = reaper.ImGui_GetWindowPos(ctx)
        local ww_in, wh_in = reaper.ImGui_GetWindowSize(ctx)
        local cx1, cy1 = math.max(x1, wx), math.max(y1, wy)
        local cx2, cy2 = math.min(x2, wx + ww_in), math.min(y2, wy + wh_in)
        local inside = cx2 > cx1 and cy2 > cy1
        for _, r in ipairs(rects) do
          local hit = inside and r[2] < cx2 and r[4] > cx1 and r[3] < cy2 and r[5] > cy1
          S.sel[r[1]] = (hit or _box.base[r[1]]) or nil
        end
        if inside then
          DD.paintBox(dl, cx1, cy1, cx2, cy2)
          DD.box_last = { zone = zone, cx1, cy1, cx2, cy2, t = _now }
        end
      elseif DD.box_last and DD.box_last.zone == zone then
        -- released: the rectangle fades out where it was
        local b = DD.box_last
        local k = 1 - (_now - b.t) / DD.BOX_FADE_S
        if k > 0 then
          T.pushAlpha(ctx, k)
          DD.paintBox(dl, b[1], b[2], b[3], b[4])
          T.popAlpha(ctx)
        else
          DD.box_last = nil
        end
      end
      DD.edgeFlash(dl, rects, wy, wh_in)     -- the chips a roll moved out of view blink on the edges
      DD.pillDraw(ctx, dl, zone, kx, kw)     -- the "N more" pills, over the chips
      T.popAlpha(ctx)                        -- the Show dissolve
      reaper.ImGui_PopStyleVar(ctx, 1)       -- the drag tooltip padding
      -- ReaImGui convention: EndChild only when BeginChild returned true
      -- (a clipped child is already closed; an extra EndChild closes the parent): the inner one here,
      -- the outer one below
      reaper.ImGui_EndChild(ctx)
    end
    reaper.ImGui_EndChild(ctx)
  end
  reaper.ImGui_PopStyleColor(ctx, 2)
  reaper.ImGui_PopStyleVar(ctx, 4)
  if visible then
    do   -- the zone's frame on screen (the outer child is the last item): Ctrl+A picks the hovered zone
      local x0, y0 = reaper.ImGui_GetItemRectMin(ctx)
      local x1, y1 = reaper.ImGui_GetItemRectMax(ctx)
      DD.zbox[zone] = { x0, y0, x1, y1 }
    end
    dropTarget(ctx, zone, nil, vrects)
    -- chips from the other zone hover this one (on a chip or not): ImGui's yellow
    -- target frame around the whole zone, as ImGui draws it (kept on purpose,
    -- 2026-10-09); the chips themselves never get it
    -- (fades in and out; the last rectangle is kept for the fade-out)
    local za = DD.fade("zf" .. zone, DD.zone == zone)
    if DD.zone == zone then
      local x0, y0 = reaper.ImGui_GetItemRectMin(ctx)
      local x1, y1 = reaper.ImGui_GetItemRectMax(ctx)
      DD.zrect[zone] = { x0, y0, x1, y1 }
    end
    local zr = DD.zrect[zone]
    if za > 0.001 and zr then
      local x0, y0, x1, y1 = zr[1], zr[2], zr[3], zr[4]
      local col = reaper.ImGui_GetColor(ctx, reaper.ImGui_Col_DragDropTarget())
      col = (col & 0xFFFFFF00) | math.floor((col & 0xFF) * za * T.amul + 0.5)
      -- the sides fall in the window padding, which the window clips: lift the
      -- clip for the frame, else only its top and bottom show (2026-10-09)
      reaper.ImGui_DrawList_PushClipRect(dl, x0 - 6, y0 - 6, x1 + 6, y1 + 6, false)
      reaper.ImGui_DrawList_AddRect(dl, x0 - 3.5, y0 - 3.5, x1 + 3.5, y1 + 3.5, col, 0, 0, 2)
      reaper.ImGui_DrawList_PopClipRect(dl)
    end
  end
end

-- Width of the sort combo of the toolbar row: fitted to the longest preview, so the row
-- does not move when the choice changes (Sort: short label).
local function comboChrome(ctx)
  local padx = select(1, reaper.ImGui_GetStyleVar(ctx, reaper.ImGui_StyleVar_FramePadding()))
  local fhf  = reaper.ImGui_GetFrameHeight(ctx)
  return padx * 2 + fhf + 4      -- text padding + arrow square + a little air
end

-- Sort combo of the toolbar row. Its preview shows the order alone ("No sorting", "Plugin order", "A to Z",
-- "Shortest"; 2026-10-27, user: 'I want to keep the sorting but not show "sort : no sorting", just "no
-- sorting"'): the word "Sort" is in the tooltip and in the list (full labels). The width fits the longest
-- short label.
local function sortComboWidth(ctx)
  local w = 0
  for _, o in ipairs(Config.CHIP_SORTS) do
    local tw = reaper.ImGui_CalcTextSize(ctx, o.short or o.label)
    w = math.max(w, tw)
  end
  return math.ceil(w + comboChrome(ctx))
end

local function drawSortCombo(ctx, w)
  local cur = S.global and S.global.chip_sort or "custom"
  -- the table view has no "No sorting" (2026-10-27 evening, FXRSummary.rowList): the combo lists the three
  -- others there, and shows Plugin order while the setting is No sorting (the table reads it so); picking
  -- Plugin order then leaves the setting alone (the chips keep their own order)
  local tbl = S.global and S.global.view == "table"
  local shown = (tbl and cur == "custom") and "plugin" or cur
  local preview = shown
  for _, o in ipairs(Config.CHIP_SORTS) do if o.id == shown then preview = o.short or o.label end end
  Widgets.pushComboStyle(ctx)
  reaper.ImGui_SetNextItemWidth(ctx, w)
  if reaper.ImGui_BeginCombo(ctx, "##psort", preview) then
    for _, o in ipairs(Config.CHIP_SORTS) do
      if not (tbl and o.id == "custom") then
        if reaper.ImGui_Selectable(ctx, o.label .. "##ps_" .. o.id, o.id == shown) and o.id ~= shown then
          S.setGlobalField("chip_sort", o.id)
        end
        Widgets.tooltip(ctx, "ps_" .. o.id, o.tip)
        if o.id == shown then reaper.ImGui_SetItemDefaultFocus(ctx) end
      end
    end
    reaper.ImGui_EndCombo(ctx)
  end
  Widgets.popComboStyle(ctx)
  Widgets.tooltip(ctx, "psort", tbl
    and "Sort: order of the rows (and of the chips, same setting for every plugin).\nThe table has no 'No sorting': your own ALLOW order shows as Plugin order here."
    or  "Sort: order of the chips inside ALLOW and BLOCK, and of the rows of the table view.\nSame setting for every plugin. With No sorting, your own\nALLOW order is kept with the settings (presets, undo); the table then uses Plugin order.")
end

-- ── Zone heights ─────────────────────────────────────────────
-- The two zones share the height left under the toolbar half and half, whatever the size of the window
-- (2026-10-16, user request: "the same height for ALLOW and BLOCK with window resizing
-- and whatever happens"). A draggable splitter set ALLOW's share before (global `zone_split`,
-- now ignored): dragged once, it left the zones uneven for good. An odd pixel goes to the gap, never to
-- one zone. Each zone keeps at least ZONE_MIN_H: below that the main window scrolls instead.
-- Returns the height of each zone and the gap between them, for `total` px.
local function zoneHeights(total)
  local h = math.max(ZONE_MIN_H, math.floor((total - ZONE_GAP) / 2))
  return h, math.max(ZONE_GAP, total - 2 * h)
end

-- ── Public ───────────────────────────────────────────────────
-- hooks (optional, FXRPanel): the LEARN toggle at the right end of the toolbar row
-- (2026-10-10, user choice: LEARN fills ALLOW, so it lives with the tools of the
-- zones, not with the roll actions) = { w, gap, draw(ctx, dl, row_h), below(ctx, dl) };
-- `below` draws its hint strip between the toolbar and the zones, above ALLOW.
function M.draw(ctx, dl, reserve_h, hooks)
  _now = reaper.time_precise()
  -- another FX, or a blank page (2026-10-13 audit): the name filter and Show go back to nothing, the zones to
  -- their top (the inner children are the same ImGui windows for every plugin: the scroll of the previous one
  -- stayed). S.sel is left alone: the instance's own selection was just restored, it is part of the undo state.
  do
    local key = tostring(S.track) .. "|" .. tostring(S.fx_guid)
    if key ~= DD.fx_key then
      if DD.fx_key ~= nil then
        if _filter ~= "" then setFilter("", false, true) else DD.scrollAll(0) end
        DD.show, DD.show_pend = {}, nil
        DD.show_seq = DD.show_seq + 1
      end
      DD.fx_key = key
    end
  end
  -- an edit in progress belongs to the previous plugin, or to its previous parameter numbering (a live
  -- rescan, S.rescan_seq): dropped, never committed onto another parameter, and the menu closes (2026-10-13)
  do
    local ek = tostring(S.fx_guid) .. "|" .. tostring(S.rescan_seq)
    if ek ~= DD.edit_key then
      if DD.edit_key ~= nil then      -- a change, not the first frame (the harness opens a menu before it)
        _val_drag = nil
        if _ctx_idx then DD.ctx_drop = true end
      end
      DD.edit_key = ek
    end
  end
  DD.undoCheck()      -- an undo / redo that brought back a selection the filters hide: the filters go (2026-10-12)
  -- a Show change waiting (DD.showClick): the chips dissolve, then the set applies and they fade back in
  if DD.show_pend and DD.showFade("show", false) <= 0.001 then
    DD.applyShow(DD.show_pend.set)
    DD.show_pend = nil
  end
  DD.show_a = DD.showFade("show", DD.show_pend == nil)
  -- chips | table switch (2026-10-16): a click waits in TB.pend while the area dissolves, then the view changes and
  -- the new one fades in. No FX = the blank page whatever the view: the switch applies at once.
  do
    local blank_now = S.track == nil
    if TB.pend and TB.pend == TB.cur() then TB.pend = nil end
    if TB.pend and (blank_now or TB.fade("view", false) <= 0.001) then
      S.setGlobalField("view", TB.pend)
      TB.pend = nil
    end
    local va = TB.fade("view", TB.pend == nil)
    DD.view_a = blank_now and 1 or va
  end
  -- reveals asked during the last chip pass (moves, drops): this frame, with fresh rects
  for z in pairs(DD.reveal_next) do DD.reveal[z] = true end
  DD.reveal_next = {}
  -- chip places: this frame's are recorded by drawChip; the glide starts on the first
  -- frame after the move (new layout) and ends after FLIP_S
  DD.pos_prev, DD.pos = DD.pos, {}
  for idx in pairs(DD.born) do if not DD.pos_prev[idx] then DD.born[idx] = nil end end   -- fade interrupted
  if DD.flip then
    if not DD.flip.t0 and _now ~= DD.flip.trig then DD.flip.t0 = _now end
    if DD.flip.t0 and _now - DD.flip.t0 >= DD.FLIP_S + DD.FLIP_STAGGER_MAX then DD.flip = nil end
  end
  -- chips moved by the last roll (S.last_roll = { idx = {...}, t }): rebuilt when the roll changes
  local lr = S.last_roll
  if lr and lr.t ~= _flash_t then
    _flash_t, _flash_set, _held_set = lr.t, {}, {}
    for _, idx in ipairs(lr.idx or {}) do _flash_set[idx] = true end
    for _, idx in ipairs(lr.held or {}) do _held_set[idx] = true end
    DD.rb = lr.roll and { t = lr.t, n = 0, dly = {} } or nil
  end
  if DD.rb and _now - DD.rb.t > DD.ROLL_S + DD.ROLL_STAGGER_MAX then DD.rb = nil end

  -- chips being dragged (payload of any FXR_PARAM drag, also outside the zones);
  -- feedback computed by the targets last frame is shown this frame
  DD.drag = nil
  do
    local ok, ptype, payload = reaper.ImGui_GetDragDropPayload(ctx)
    if ok and ptype == "FXR_PARAM" and type(payload) == "string" then
      DD.drag = { set = {}, list = {} }
      for s in payload:gmatch("[^,]+") do
        local idx = tonumber(s)
        if idx then DD.drag.list[#DD.drag.list + 1] = idx ; DD.drag.set[idx] = true end
      end
    end
  end
  if not DD.drag and DD.sim then      -- selftest: a drag without the mouse (M._simDrag)
    DD.drag = { set = {}, list = DD.sim.list }
    for _, idx in ipairs(DD.sim.list) do DD.drag.set[idx] = true end
    DD.slot = { anchor = DD.sim.anchor, vis = DD.sim.anchor, after = false }
    DD.text_next = slotText(DD.sim.anchor)
    DD.zone_next = "allow"
  end
  if not DD.drag then DD.slot = nil end
  -- Ctrl held during a drag = cancel: the chips stay where they are, the drop moves nothing
  DD.cancel = DD.drag ~= nil and (reaper.ImGui_GetKeyMods(ctx) & reaper.ImGui_Mod_Ctrl()) ~= 0
  if DD.cancel then DD.slot, DD.zone_next, DD.text_next = nil, nil, nil end
  DD.zone, DD.zone_next = DD.zone_next, nil
  DD.text, DD.text_next = DD.text_next, nil
  DD.slot_seen = DD.sim ~= nil
  DD.tip_a = DD.fade("dragtip", DD.drag ~= nil)     -- drag tooltip fades in (read by drawChip)

  -- Toolbar, one row (2026-10-09, was two): the view switch, the name filter (takes what is left, clear
  -- button only when a filter is set), Show, Sort (preview = the order alone, 2026-10-27). LEARN left the row
  -- on 2026-10-27 for its own row between TARGET and ROLL (FXRPanel); `hooks` stays for a caller that has some.
  local avail_w = select(1, reaper.ImGui_GetContentRegionAvail(ctx))
  local sw_w    = TB.width()                                 -- chips | table switch, first of the row (2026-10-16)
  local sort_w  = sortComboWidth(ctx)
  -- the "×" fades in / out; its room is kept until the fade-out is over
  local clear_a = DD.fade("fclear", _filter ~= "")
  local clear_w = (_filter ~= "" or clear_a > 0.001) and 24 or 0
  local hook_w  = hooks and (hooks.w + hooks.gap) or 0      -- LEARN at the end of the row
  -- the Find field takes what the fixed widgets leave; when that is under DD.FIND_MIN (the "×" not counted, so
  -- that typing moves nothing), the "Show:" label goes (toolbar compaction, 2026-10-16 evening: the window can be
  -- 520 wide; the "Show" type filter tabs are back since 2026-10-13)
  local show_lv, show_w = 0, DD.showWidth(ctx, 0)
  if avail_w - sw_w - GAP - sort_w - GAP - show_w - GAP - hook_w < DD.FIND_MIN then
    show_lv, show_w = 1, DD.showWidth(ctx, 1)
  end
  local filt_w  = avail_w - sw_w - GAP - sort_w - GAP - show_w - GAP - (clear_w > 0 and clear_w + GAP or 0) - hook_w
  local find_w  = math.max(36, filt_w)                       -- 36 = the field with the "×" at 520 (40 until then)
  M._row.avail, M._row.find, M._row.sw, M._row.show, M._row.sort, M._row.learn, M._row.show_lv =
    avail_w, find_w, sw_w, show_w, sort_w, hook_w, show_lv                 -- harness
  -- the switch first (before Ctrl+F asks the next widget for the keyboard: that one is the Find field)
  TB.draw(ctx, dl, reaper.ImGui_GetFrameHeight(ctx))
  reaper.ImGui_SameLine(ctx, 0, GAP)
  local iflags = reaper.ImGui_InputTextFlags_EscapeClearsAll and reaper.ImGui_InputTextFlags_EscapeClearsAll() or 0
  -- Ctrl+F: the field takes the keyboard (2026-10-13 audit)
  if DD.chord(ctx, reaper.ImGui_Key_F()) then DD.focus_filter = true end
  if DD.focus_filter then DD.focus_filter = false ; reaper.ImGui_SetKeyboardFocusHere(ctx) end
  -- (no feedback while typing: a lit field, then a blinking field, were tried on 2026-10-13 and rejected; a filter
  -- left in the field breathes in neutral white since 2026-11-08, DD.FB)
  local breath_a = DD.FB.alpha(_filter ~= "")
  Widgets.pushInputStyle(ctx)
  if breath_a > 0 then DD.FB.pushFill(ctx, breath_a) end
  reaper.ImGui_SetNextItemWidth(ctx, find_w)
  -- "Find", not "Filter" (2026-10-13 audit): "filter" is the word of the qualification ("filtered out", the
  -- funnel button, the "Filter out:" row), this field only searches the chips
  -- a narrow window: a shorter hint rather than one the field cuts
  local hint = "Find by name…"
  if find_w < reaper.ImGui_CalcTextSize(ctx, hint) + 14 then hint = "Find…" end
  local changed, buf = reaper.ImGui_InputTextWithHint(ctx, "##pfilter", hint, _filter, iflags)
  local typing = reaper.ImGui_IsItemActive(ctx)
  local _, row_h = reaper.ImGui_GetItemRectSize(ctx)       -- the row's frame height (for the hooks)
  if breath_a > 0 then
    reaper.ImGui_PopStyleColor(ctx, 3)
    DD.FB.draw(ctx, dl, breath_a)
  end
  DD.FB.typing = typing
  Widgets.popInputStyle(ctx)
  if changed then setFilter(buf) end
  Widgets.tooltip(ctx, "pfilter", "Show only the chips (and table rows) whose name contains every word typed here (Ctrl+F).\nA word starting with - excludes: \"freq -lfo\". Esc clears it; another plugin clears it too.")
  if clear_w > 0 then
    reaper.ImGui_SameLine(ctx, 0, GAP)
    T.pushAlpha(ctx, clear_a)
    if Widgets.actionButton(ctx, "×##pfclear", clear_w, 0) and _filter ~= "" then setFilter("") end
    T.popAlpha(ctx)
  end
  reaper.ImGui_SameLine(ctx, 0, GAP)
  DD.drawShowTabs(ctx, dl, row_h, show_lv)                   -- as tall as the filter field
  reaper.ImGui_SameLine(ctx, 0, GAP)
  drawSortCombo(ctx, sort_w)
  if hooks then
    reaper.ImGui_SameLine(ctx, 0, hooks.gap)
    hooks.draw(ctx, dl, row_h)                               -- as tall as the filter field
  end
  reaper.ImGui_Dummy(ctx, 1, 2)
  if hooks and hooks.below then hooks.below(ctx, dl) end     -- LEARN hint strip, above ALLOW

  if not typing and reaper.ImGui_IsWindowFocused(ctx, reaper.ImGui_FocusedFlags_RootAndChildWindows())
      and reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_Escape(), false) then
    S.clearSel()
  end
  _tip_text, _tip_id = nil, nil
  _chip_rects = {}

  -- Zones fill the height left above reserve_h (the panel's status bar), half and
  -- half (2026-10-09, was ZONE_MAX_H each; 2026-10-16, no more splitter).
  local zx, zy  = reaper.ImGui_GetCursorScreenPos(ctx)
  local zw      = select(1, reaper.ImGui_GetContentRegionAvail(ctx))
  local total_h = math.floor(select(2, reaper.ImGui_GetContentRegionAvail(ctx)) - (reserve_h or 0))
  local zone_h, zone_gap = zoneHeights(total_h)
  -- Table view (2026-10-16): one table in the place of the two zones, same top, same bottom (a plugin must be loaded;
  -- the blank page is the same in both views). The whole area dissolves / fades in when the view switch changes (DD.view_a).
  local as_table = TB.cur() == "table" and S.track ~= nil
  local da, db                      -- the zones' lists: the chips view only (the table builds its own)
  if not as_table then da, db = zoneData("allow"), zoneData("block") end
  T.pushAlpha(ctx, DD.view_a)
  if as_table then
    TB.mod.drawEmbedded(ctx, zw, 2 * zone_h + zone_gap)
  else
    -- blank page (no FX): the zones dim and a centered line says what to do (2026-10-13 audit: two large
    -- empty frames and a grey hint inside ALLOW did not orient a first opening)
    local blank = DD.fade("blank", S.track == nil)
    if blank > 0.001 then T.pushAlpha(ctx, 1 - DD.BLANK_DIM * blank) end
    drawZone(ctx, dl, "allow", zone_h, da)
    reaper.ImGui_SetCursorScreenPos(ctx, zx, zy + zone_h + zone_gap)
    drawZone(ctx, dl, "block", zone_h, db)
    if blank > 0.001 then
      T.popAlpha(ctx)
      local fh = reaper.ImGui_GetTextLineHeight(ctx)
      local l1 = "Open a plugin window, or pick an FX above."
      local l2 = "The tool follows the plugin you touch and the track you select."
      local w1 = reaper.ImGui_CalcTextSize(ctx, l1)
      local w2 = reaper.ImGui_CalcTextSize(ctx, l2)
      local cx, cy = zx + zw * 0.5, zy + total_h * 0.5
      reaper.ImGui_DrawList_AddText(dl, math.floor(cx - w1 * 0.5), math.floor(cy - fh - 2), T.hx(T.C_TXT_PRI, 0.85 * blank), l1)
      reaper.ImGui_DrawList_AddText(dl, math.floor(cx - w2 * 0.5), math.floor(cy + 2), T.hx(T.C_DISABLED, 0.9 * blank), l2)
    end
  end
  T.popAlpha(ctx)
  -- Ctrl+A (2026-10-13 audit) = the "all" tab of the zone under the mouse: every chip it shows joins the
  -- selection (the ones the filters hide stay out, as with the tab); both zones when the mouse is elsewhere
  if as_table then
    if DD.chord(ctx, reaper.ImGui_Key_A()) then TB.mod.selectAll() end     -- every listed row (the old window's rule)
  elseif DD.chord(ctx, reaper.ImGui_Key_A()) then
    local mx, my = reaper.ImGui_GetMousePos(ctx)
    local zones = {}
    for _, z in ipairs({ "allow", "block" }) do
      local b = DD.zbox[z]
      if b and mx >= b[1] and mx <= b[3] and my >= b[2] and my <= b[4] then zones = { z } end
    end
    if #zones == 0 then zones = { "allow", "block" } end
    DD.pend = nil
    for _, z in ipairs(zones) do
      for _, p in ipairs((z == "allow" and da or db).list) do S.sel[p.idx] = true end
      DD.reveal_next[z] = true
    end
  end
  DD.resolvePending(ctx)     -- after the zones: a double-click of this frame has cancelled the wait by now
  reaper.ImGui_SetCursorScreenPos(ctx, zx, zy + 2 * zone_h + zone_gap)
  if _box and not reaper.ImGui_IsMouseDown(ctx, 0) then _box = nil end
  if not DD.slot_seen then DD.slot = nil end     -- the drag left ALLOW: no insertion bar
  -- a reveal no zone consumed (the zone was not drawn: out of the view, clipped) is dropped: kept, it would
  -- fire later on a selection that may have changed
  DD.reveal = {}

  -- Outside the children: tooltip of the hovered chip, context popup
  if _last_tip_id and _last_tip_id ~= _tip_id then Widgets.tooltipNow(ctx, _last_tip_id, nil) end
  _last_tip_id = _tip_id
  if _tip_text and not reaper.ImGui_IsMouseDown(ctx, 0) then
    Widgets.tooltipNow(ctx, _tip_id, _tip_text)
  end
  drawContextPopup(ctx)
  DD.sel_sig = DD.selSig()     -- the selection as this frame leaves it, the menu's actions included (DD.undoCheck compares)
end

-- Drawing helpers shared with the table view (FXRSummary), so its rows look like the chips: type glyphs,
-- ALLOW order, colors.
M.drawKindGlyphs = drawKindGlyphs
M._hdr_need, M._hdr_aw = {}, {}   -- harness: width the whole header of a zone needs (at its compaction level) / width it has
M._hdr_lv, M._hdr_full = {}, {}   -- harness: its compaction level (DD.fitLevel) / the width it would need with every label
M._row = {}                       -- harness: the toolbar row's widths, { avail, find (Find field), sw, show, sort, learn (0: LEARN has its own row since 2026-10-27) }
M._scroll = {}                    -- harness: { [zone] = scroll y } as last drawn
M.ZC  = ZC
M.COL = { freeze = C_FREEZE, custom = CUSTOM_COL, out = CARET_OUT_COL }
-- The zone header's widgets and measures, for the first row of the table view (FXRSummary.drawHead, 2026-10-16,
-- user: "the same layout when I switch from chips to table"): the same functions and constants, not copies. The row
-- is drawn from the origin of a zone header (PAD_X, PAD_Y under the frame), in the same band.
M.hdr = {
  PAD_X = DD.PAD_X, PAD_Y = DD.PAD_Y, OUT_PAD = DD.OUT_PAD,
  COUNT_GAP = HDR_COUNT_GAP, SEL_GAP = DD.SEL_GAP, GROUP_GAP = GROUP_GAP, GROUP_PAD_X = GROUP_PAD_X,
  LINK_PAD = LINK_PAD, LINK_GAP = LINK_GAP, TOG_ROUND = TOG_ROUND, TOG_HOV_TINT = TOG_HOV_TINT, TOG_BAR_H = TOG_BAR_H,
  bandY = DD.bandY,
  countTexts = zoneCountTexts, count = DD.drawCount, countWidth = DD.countWidth,
  selLayout = DD.selLayout, select = DD.drawSelect, fitLevel = DD.fitLevel,
  lockWidth = lockBtnWidth, lock = drawLockToggle,
  rollable = rollableSelection, diceWidth = diceBtnWidth, dice = drawDiceButton,
  tip = function(id, text) _tip_id, _tip_text = id, text end,     -- the tooltip M.draw shows after the area
}
M.paintBox = DD.paintBox   -- selection rectangle look (the table's row rectangle too)
M.BOX_FADE_S = DD.BOX_FADE_S
function M.sortAllowed(list) sortChips(list, "allow") end
-- The table's rows are ordered by the same Sort as the chips (one setting since 2026-10-16, `chip_sort`):
-- zone = whose "No sorting" applies ("allow" = the ALLOW zone's own order, else the plugin order).
function M.sortBy(list, zone, mode) sortChips(list, zone, mode) end
-- One Find and one Show for the chips and the table (the toolbar's): the table lists the rows that pass the name
-- filter and the Show types (matchesFilter), dissolves with the chips when Show changes (showAlpha) and goes
-- back to its top when it is applied for good (showSeq changed).
M.matchesFilter = matchesFilter
M.filtering = filtering
function M.filterText() return _filter end
function M.showAlpha() return DD.show_a end
function M.showSeq() return DD.show_seq end

-- Dev harness only: the reveal and the pills read `set` ({ [idx] = true }) instead of S.sel (nil = S.sel again);
-- S.sel is never touched. M._reveal(zone) asks that zone to scroll to its selection; M._pill = the pills' counts.
function M._simSel(set) DD.simsel = type(set) == "table" and set or nil end
function M._reveal(zone) DD.reveal[zone] = true end
M._pill = DD.pill
function M._flashDice() _dice_flash_t = reaper.time_precise() end   -- draw the dice click flash
function M._rollMenuDice() _pop_rnd_t = reaper.time_precise() end   -- menu Randomize dice roll
function M._openContext(idx) _ctx_idx, _ctx_open = idx, idx ~= nil end -- open a chip's context menu (no click)
-- The table view (FXRSummary): a right-click on a row opens the chip's menu (2026-10-27, user: "no
-- way to get the parameters back to global range & width with the table"). No chip rect: menuPos
-- leaves the popup where ImGui puts it (at the mouse).
function M.openContext(idx) _ctx_idx, _ctx_open = idx, true end
M._lockTargets = lockTargets   -- what a zone's freeze button acts on (unfreeze all with nothing selected)
-- draw a custom-order drag of `list` landing before `anchor` (nil = end) without the mouse; nil stops it
function M._simLand(list)   -- glide (from 40 px to the left) + landing bounce of a drop, no drop
  DD.landBounce(list)
  for _, q in pairs(DD.flip.from) do q[1] = q[1] - 40 end
end
function M._simDrag(list, anchor) DD.sim = list and { list = list, anchor = anchor } or nil end
-- name filter without touching S.sel (undo) or the scroll / both zones scrolled to y at the next draw
function M._setFilter(text) setFilter(text, true) end
function M._scrollTo(y) DD.scrollAll(y) end
-- Dev harness only: set the Show filter (a type id, or "all") without a click / the selection left alone.
function M._switchView(v) TB.pend = v end   -- the click of the chips | table switch, without the mouse (the dissolve / fade-in runs)
function M._setShow(id)
  DD.show = {}
  DD.show_seq = DD.show_seq + 1
  for _, k in ipairs(DD.KINDS) do if k.id == id then DD.show[id] = true end end
end

return M
