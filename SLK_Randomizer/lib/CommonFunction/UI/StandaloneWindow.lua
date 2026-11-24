-- ============================================================
--   StandaloneWindow.lua
--   Common boilerplate for the standalone loop of each tool.
--   Handles: ImGui window, custom titlebar, dock, collapse, scrollable child.
--
--   Usage:
--     local SW = require("StandaloneWindow")
--     SW.run(ctx, script_name, cfg, draw_ui_fn, opts)
--
--   cfg: {
--     win_w, win_h           -- initial size (FirstUseEver)
--     win_min_w, win_min_h   -- min constraints
--     win_max_w, win_max_h   -- max constraints
--     ext_state_key          -- GetExtState key (e.g. "ReaCurve_LFO")
--   }
--
--   opts (optional): {
--     pre_frame  = function()   -- called before ImGui_Begin (e.g. pollCapture)
--     child_id   = string       -- scrollable BeginChild ID (default auto)
--   }
-- ============================================================

local M = {}

local Theme    = require("Theme")
local TitleBar = require("TitleBar")

local TITLE_H = TitleBar.TITLE_H

-- ── run ──────────────────────────────────────────────────────
function M.run(ctx, script_name, cfg, draw_ui_fn, opts)
  opts = opts or {}

  local COND_FIRST_USE_EVER = reaper.ImGui_Cond_FirstUseEver()
  local T = Theme

  -- Titlebar / dock state (table shared with TitleBar.draw)
  -- "1" = dockable, "0" or absent → non-dockable (disabled by default for standalone)
  local state = {
    collapsed    = false,
    dock_enabled = reaper.GetExtState(cfg.ext_state_key, "dock_en") == "1",
    hover_time   = nil,
  }

  -- Size persisted via ExtState to survive collapse/expand cycles
  local function loadSize()
    local w = tonumber(reaper.GetExtState(cfg.ext_state_key, "win_w"))
    local h = tonumber(reaper.GetExtState(cfg.ext_state_key, "win_h"))
    return (w and w > 0) and w or cfg.win_w,
           (h and h > 0) and h or cfg.win_h
  end
  local saved_w, saved_h = loadSize()
  -- opts.move_from_title (SLK_Randomizer addition, 2026-10-27): the window moves by its title bar only
  -- (WindowFlags_NoMove + a drag of the bar applied with SetNextWindowPos). Without it ImGui moves the
  -- window from any press on a surface with no item (zone headers, margins, the gap between the zones),
  -- which a press meant for a chip or a selection rectangle hit now and then (user: "frustrant").
  local drag = nil     -- { mx, my, wx, wy }: the mouse and the window where the drag of the bar began

  -- 2026-10-16: the size is written once it has settled, not on every frame of a resize.
  -- SetExtState(persist = true) rewrites the whole reaper-extstate.ini (2.5 MB here: ~9 ms a
  -- call, two a frame), which held a resize at 15 fps. saved_w / saved_h still follow the
  -- window every frame (collapse / expand restore); size_t = when they last changed (nil =
  -- nothing waits to be written).
  local SIZE_SAVE_DELAY = 0.5                      -- s without a size change, and the mouse up
  local written_w, written_h = saved_w, saved_h    -- what the ExtState holds
  local size_t = nil
  local function saveSize()
    size_t = nil
    if saved_w ~= written_w or saved_h ~= written_h then
      written_w, written_h = saved_w, saved_h
      reaper.SetExtState(cfg.ext_state_key, "win_w", tostring(saved_w), true)
      reaper.SetExtState(cfg.ext_state_key, "win_h", tostring(saved_h), true)
    end
  end

  local expand_frames = 0   -- remaining frames where restored height is forced
  local initialized   = false
  local COND_ALWAYS   = reaper.ImGui_Cond_Always()

  local child_id = opts.child_id or ("##" .. cfg.ext_state_key .. "_content")

  -- ── Main loop ─────────────────────────────────────────────────
  local function loop()
    if reaper.ImGui_IsValid and not reaper.ImGui_IsValid(ctx) then return end

    if opts.pre_frame then opts.pre_frame() end

    -- Window flags: no native titlebar, no scroll on root
    local win_flags = reaper.ImGui_WindowFlags_NoTitleBar()
                    | reaper.ImGui_WindowFlags_NoCollapse()
                    | reaper.ImGui_WindowFlags_NoScrollbar()
                    | reaper.ImGui_WindowFlags_NoScrollWithMouse()
    if not state.dock_enabled and reaper.ImGui_WindowFlags_NoDocking then
      win_flags = win_flags | reaper.ImGui_WindowFlags_NoDocking()
    end
    if opts.move_from_title then
      win_flags = win_flags | reaper.ImGui_WindowFlags_NoMove()
      if drag then
        if reaper.ImGui_IsMouseDown(ctx, 0) then
          local mx, my = reaper.ImGui_GetMousePos(ctx)
          reaper.ImGui_SetNextWindowPos(ctx, drag.wx + (mx - drag.mx), drag.wy + (my - drag.my), reaper.ImGui_Cond_Always())
        else
          drag = nil
        end
      end
    end

    local min_h = state.collapsed and (TITLE_H + 14) or cfg.win_min_h
    local max_h = state.collapsed and (TITLE_H + 14) or cfg.win_max_h

    -- Size according to state:
    --   collapsed      → force minimum height every frame
    --   expand_frames  → force saved height for N frames (COND_ALWAYS)
    --   init           → COND_FIRST_USE_EVER once only
    --   otherwise      → nothing (ImGui preserves user size)
    if state.collapsed then
      reaper.ImGui_SetNextWindowSize(ctx, saved_w, TITLE_H + 14, COND_ALWAYS)
    elseif expand_frames > 0 then
      reaper.ImGui_SetNextWindowSize(ctx, saved_w, saved_h, COND_ALWAYS)
    elseif not initialized then
      reaper.ImGui_SetNextWindowSize(ctx, saved_w, saved_h, COND_FIRST_USE_EVER)
      initialized = true
    end
    if reaper.ImGui_SetNextWindowSizeConstraints then
      -- During restoration: pin exactly to saved_w x saved_h for this frame
      local cmin_w = expand_frames > 0 and saved_w or cfg.win_min_w
      local cmin_h = expand_frames > 0 and saved_h or min_h
      local cmax_w = expand_frames > 0 and saved_w or cfg.win_max_w
      local cmax_h = expand_frames > 0 and saved_h or max_h
      reaper.ImGui_SetNextWindowSizeConstraints(ctx, cmin_w, cmin_h, cmax_w, cmax_h)
    end

    -- ── Window style ──────────────────────────────────────────────
    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_WindowBg(),
      T.hx(T.C_BG_MAIN))
    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Border(),
      T.hx(T.C_BORDER, 0.45))
    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ResizeGrip(),
      T.hx(T.C_BORDER, 0.20))
    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ResizeGripHovered(),
      T.hx(T.C_CFG_SEL, 0.55))
    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ResizeGripActive(),
      T.hx(T.C_CFG_SEL, 0.90))
    reaper.ImGui_PushStyleVar(ctx, reaper.ImGui_StyleVar_WindowBorderSize(), 1.0)
    reaper.ImGui_PushStyleVar(ctx, reaper.ImGui_StyleVar_WindowPadding(),    8, 6)

    local visible, open = reaper.ImGui_Begin(ctx, script_name, true, win_flags)

    reaper.ImGui_PopStyleColor(ctx, 5)
    reaper.ImGui_PopStyleVar(ctx,   2)

    if visible then
      local dl = reaper.ImGui_GetWindowDrawList(ctx)

      -- Count down forced restore frames
      if expand_frames > 0 then expand_frames = expand_frames - 1 end

      -- Record the actual size when expanded and stable (not during restoration)
      if not state.collapsed and expand_frames == 0 then
        local cw, ch = reaper.ImGui_GetWindowSize(ctx)
        if cw and cw >= cfg.win_min_w and ch and ch > TITLE_H + 20 then
          if cw ~= saved_w or ch ~= saved_h then
            saved_w = cw ; saved_h = ch
            size_t = reaper.time_precise()
          end
        end
      end
      -- Settled (no change for SIZE_SAVE_DELAY, no button held: a pause in the middle of a drag waits)
      if size_t and reaper.time_precise() - size_t >= SIZE_SAVE_DELAY and not reaper.ImGui_IsMouseDown(ctx, 0) then
        saveSize()
      end

      -- a press on the title bar (not on one of its buttons, seen below) starts the drag (opts.move_from_title);
      -- a docked window is moved by REAPER's docker, not here
      local bar_press = false
      if opts.move_from_title and not drag and not (reaper.ImGui_IsWindowDocked and reaper.ImGui_IsWindowDocked(ctx)) then
        if reaper.ImGui_IsWindowHovered(ctx) and reaper.ImGui_IsMouseClicked(ctx, 0) then
          local wx, wy = reaper.ImGui_GetWindowPos(ctx)
          local ww     = reaper.ImGui_GetWindowWidth(ctx)
          local mx, my = reaper.ImGui_GetMousePos(ctx)
          bar_press = mx >= wx and mx < wx + ww and my >= wy and my < wy + TITLE_H + 8
        end
      end

      -- Custom titlebar (outside the child → always visible even when collapsed)
      -- opts.help = { get = fn() -> bool, set = fn(bool) } (SLK_Randomizer addition, 2026-10-27): the "?" button
      if opts.help then state.help = { on = opts.help.get() } end
      local want_close, want_dock, want_collapse, want_help = TitleBar.draw(ctx, dl, script_name, state)

      if bar_press and not (want_close or want_dock or want_collapse or want_help) then
        local wx, wy = reaper.ImGui_GetWindowPos(ctx)
        local mx, my = reaper.ImGui_GetMousePos(ctx)
        drag = { mx = mx, my = my, wx = wx, wy = wy }
      end

      if want_close then open = false end
      if want_help and opts.help then opts.help.set(not state.help.on) end

      if want_dock then
        state.dock_enabled = not state.dock_enabled
        reaper.SetExtState(cfg.ext_state_key, "dock_en",
          state.dock_enabled and "1" or "0", true)
      end

      if want_collapse then
        -- saved_w/h are already up to date (tracked each frame while expanded)
        if state.collapsed then expand_frames = 8 end
        state.collapsed = not state.collapsed
      end

      -- Scrollable content inside a BeginChild
      if not state.collapsed then
        reaper.ImGui_PushStyleVar(ctx, reaper.ImGui_StyleVar_ItemSpacing(), 6, 4)
        reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ChildBg(), T.hx(T.C_BG_MAIN))
        if reaper.ImGui_BeginChild(ctx, child_id, 0, 0, 0, 0) then
          draw_ui_fn(ctx)
          reaper.ImGui_EndChild(ctx)
        end
        reaper.ImGui_PopStyleColor(ctx, 1)
        reaper.ImGui_PopStyleVar(ctx, 1)
      end

      reaper.ImGui_End(ctx)
    end

    if open then reaper.defer(loop) else saveSize() end   -- closing: a pending size is written now
  end

  reaper.defer(loop)
end

return M
