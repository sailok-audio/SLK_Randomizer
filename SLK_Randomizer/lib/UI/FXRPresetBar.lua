-- ============================================================
--   FXRPresetBar.lua
--   PRESET section: combo (folders, > / * markers, right-click menu: Set as
--   Default / Revert / Open presets folder), SAVE (a named preset, or the
--   plugin's Default since 2026-10-10) / SAVE AS, "Unsaved changes" / "Save
--   Preset" / overwrite / "Set as Default" modals.
--   Modelled on ReaCurve's LFO preset bar. Talks to FXRState only.
-- ============================================================

local M = {}

local S       = require("FXRState")
local Theme   = require("Theme")
local Widgets = require("Widgets")
local Logger  = require("Logger")
local T       = Theme

local POPUP_FADE_DUR = 0.15
local BTN_W, GAP     = 68, 4
-- Modal titles, warnings and the confirm button: amber = attention, the color code's warning hue (2026-10-13
-- audit; they were orange "#FF8800" / "#A84800", the hue of a chip's own RANGE / WIDTH)
local C_WARN = "#F0C173"
local PAL_WARN_BTN = { bg = "#6B4E12", hov = "#86621A", act = "#A07522" }   -- dark amber fill, amber border

local POP_ID = {
  unsaved = "##fxr_unsaved",
  save    = "##fxr_savepreset",
  overwrite = "##fxr_overwrite",   -- SAVE confirmation (a named preset, or Default since 2026-10-10)
  setdefault = "##fxr_setdefault", -- "Set as Default" confirmation (combo menu, 2026-10-10; combo list too since 2026-10-13)
  savedefault = "##fxr_savedefault", -- "Save as Default" confirmation (combo list, 2026-10-13: the current state, whatever preset is active)
}

-- Persistent UI state (module level: survives frames)
local _queued      = nil    -- action requested from the combo, handled after EndCombo
local _req_saveas  = false  -- "+ Save as..." clicked inside the combo
local _req_savedef = false  -- "Save as Default..." clicked inside the combo (2026-10-13)
local _req_setdef  = false  -- "Set '<preset>' as Default..." clicked inside the combo (2026-10-13)
local _pending     = nil    -- action waiting for the Unsaved modal answer
local _after_save  = nil    -- action to run once the name modal saved successfully
local _open        = nil    -- "unsaved" | "save": OpenPopup at root level
local _owner       = nil    -- fx_name that was current when a modal opened
local _modal_name  = nil    -- preset name (nil = Default) when the overwrite / set-default modal opened
local _menu_req    = false  -- harness: open the combo's right-click menu without a click
local _name_buf    = ""
local _overwrite   = nil    -- name awaiting overwrite confirmation (name modal)
local _prefill      = nil    -- { name, overwrite } to pre-fill the name modal when it opens
local _save_err     = nil    -- error text shown in the name modal
local _closing     = false
local _close_t     = nil
local _appear_t    = {}     -- { [popup id] = time it opened } fade-in of the modals (2026-10-09)

-- ── Helpers ──────────────────────────────────────────────────
local function ease_out(t) return 1 - (1 - t) * (1 - t) * (1 - t) end

local function runAction(a)
  if not a then return end
  if a.type == "load" then S.switchPreset(a.name)
  elseif a.type == "default" then S.resetToDefault() end
end

local function mark(active)
  return active and (S.modified and "* " or "> ") or "  "
end

local function drawFolderIcon(dl, x, y, h, col)
  local w  = math.floor(h * 1.25)
  local th = math.floor(h * 0.26)
  local tw = math.floor(w * 0.44)
  reaper.ImGui_DrawList_AddRectFilled(dl, x, y + th - 1, x + w, y + h, col, 1.5)
  reaper.ImGui_DrawList_AddRectFilled(dl, x, y,           x + tw, y + th + 1, col, 1.0)
end

-- OS save dialog in the plugin's preset folder.
-- Returns saved_name, or (nil, reason): "no_js_api" | "needs_modal" (name modal must open,
-- _prefill may be set) | "cancelled" | "empty" | error text.
local function saveWithDialog()
  if not reaper.JS_Dialog_BrowseForSaveFile then return nil, "no_js_api" end
  if not S.profile then return nil, "no_plugin" end
  local dir = S.presetDir() or ""
  local initial = S.preset_name and (S.preset_name:match("([^/]+)$") or S.preset_name) or ""
  local ok, path = reaper.JS_Dialog_BrowseForSaveFile("Save SLK_Randomizer preset", dir, initial, "Lua preset\0*.lua\0\0")
  if ok ~= 1 or not path or path == "" then return nil, "cancelled" end
  local rel = S.presetNameFromPath(path)
  if not rel or rel == "" then return nil, "empty" end
  -- Chosen outside the plugin's preset folder: the name is stored at the folder root,
  -- so the OS overwrite confirmation (for another location) does not apply.
  local p, d = path:gsub("\\", "/"), (S.presetDir() or ""):gsub("\\", "/")
  if d ~= "" and d:sub(-1) ~= "/" then d = d .. "/" end
  if p:sub(1, #d):lower() ~= d:lower() then
    if S.presetExists(rel) then
      _prefill = { name = rel, overwrite = true }
      return nil, "needs_modal"
    end
    local saved, err = S.savePresetAs(rel, false)
    if saved then
      Logger.ok("Preset stored in the plugin's preset folder: " .. saved)
      return saved
    end
    if err == "exists" then
      _prefill = { name = rel, overwrite = true }
      return nil, "needs_modal"
    end
    Logger.error("Save failed: " .. tostring(err or "?"))
    return nil, err or "error"
  end
  local saved, err = S.savePresetAs(rel, true)
  if saved then return saved end
  Logger.error("Save failed: " .. tostring(err or "?"))
  return nil, err or "error"
end

-- Start a "save as" flow. `after` (optional) runs once the save succeeded.
local function beginSaveAs(after)
  local saved, reason = saveWithDialog()
  if reason == "no_js_api" or reason == "needs_modal" then
    _after_save = after
    _open = "save"
  elseif saved then
    runAction(after)
  end
  return saved, reason
end

-- ── Modal style (toolkit colors) ─────────────────────────────
local function fadeState()
  if not _closing or not _close_t then return 1.0, false end
  local t = math.min(1.0, (reaper.time_precise() - _close_t) / POPUP_FADE_DUR)
  return 1.0 - ease_out(t), t >= 1.0
end

local function pushModalStyle(ctx, fa)
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ModalWindowDimBg(), T.hx("#FFFFFF", 0.12 * fa))
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_PopupBg(),          T.hx(T.C_BG_MAIN))
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_TitleBg(),          T.hx(T.C_BG_PANEL))
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_TitleBgActive(),    T.hx(T.C_BG_PANEL2))
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Border(),           T.hx(Widgets.VI_BRD, 0.45))
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(),             T.hx(T.C_TXT_PRI))
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_FrameBg(),          T.hx(T.C_BG_PANEL2))
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_FrameBgHovered(),   T.hx(Widgets.VI_HOV, 0.30))
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Button(),           T.hx(T.C_BG_PANEL2))
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ButtonHovered(),    T.hx(Widgets.VI_HOV, 0.55))
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ButtonActive(),     T.hx(Widgets.VI_HOV, 0.72))
  reaper.ImGui_PushStyleVar(ctx, reaper.ImGui_StyleVar_WindowRounding(),  6)
  reaper.ImGui_PushStyleVar(ctx, reaper.ImGui_StyleVar_WindowPadding(),   14, 12)
  reaper.ImGui_PushStyleVar(ctx, reaper.ImGui_StyleVar_FrameRounding(),   4)
  reaper.ImGui_PushStyleVar(ctx, reaper.ImGui_StyleVar_FrameBorderSize(), 1.0)
end

local function popModalStyle(ctx)
  reaper.ImGui_PopStyleColor(ctx, 11)
  reaper.ImGui_PopStyleVar(ctx, 4)
end

-- Thin rule across the modal content (window padding is 14 px).
local function rule(ctx, w)
  local x, y = reaper.ImGui_GetCursorScreenPos(ctx)
  reaper.ImGui_DrawList_AddLine(reaper.ImGui_GetWindowDrawList(ctx), x - 14, y, x + w, y, T.hx(T.C_BORDER, 0.5), 1)
end

local function startFade()
  _closing = true
  _close_t = reaper.time_precise()
end

-- Warm button (destructive / overwrite confirmation): dark amber fill, amber border, white text (the look
-- of the armed LEARN pill, in the warning hue). Returns clicked.
local function warnButton(ctx, label, w)
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Button(),        T.hx(PAL_WARN_BTN.bg))
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ButtonHovered(), T.hx(PAL_WARN_BTN.hov))
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ButtonActive(),  T.hx(PAL_WARN_BTN.act))
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(),          T.hx("#FFFFFF"))
  reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Border(),        T.hx(C_WARN, 0.9))
  reaper.ImGui_PushStyleVar(ctx,   reaper.ImGui_StyleVar_FrameBorderSize(), 1)
  local clicked = reaper.ImGui_Button(ctx, label, w, 0)
  reaper.ImGui_PopStyleColor(ctx, 5)
  reaper.ImGui_PopStyleVar(ctx, 1)
  return clicked
end

-- Generic modal: handles positioning, fade-in / fade-out and style balance.
-- The whole window fades (background too, 2026-10-09; was the body only, on Cancel
-- only): in over POPUP_FADE_DUR when it opens, out the same on every way out except
-- a chained modal (Save first -> name modal) and a plugin change, which close at once.
-- `body(ctx, closing)` draws the content; it may call startFade or CloseCurrentPopup.
local function modal(ctx, id, body)
  local fa, fade_done = fadeState()
  if reaper.ImGui_IsPopupOpen(ctx, id) then
    local now = reaper.time_precise()
    _appear_t[id] = _appear_t[id] or now
    fa = fa * ease_out(math.min(1, (now - _appear_t[id]) / POPUP_FADE_DUR))
  else
    _appear_t[id] = nil
  end
  pushModalStyle(ctx, fa)
  local wx, wy = reaper.ImGui_GetWindowPos(ctx)
  local ww     = reaper.ImGui_GetWindowSize(ctx)
  reaper.ImGui_SetNextWindowPos(ctx, wx + ww * 0.5, wy + 40, reaper.ImGui_Cond_Always(), 0.5, 0.0)
  local flags = reaper.ImGui_WindowFlags_AlwaysAutoResize() | reaper.ImGui_WindowFlags_NoTitleBar()
  -- after pushModalStyle (colors already made): the window fades once
  if fa < 1 then T.pushAlpha(ctx, fa) end
  if reaper.ImGui_BeginPopupModal(ctx, id, nil, flags) then
    if S.fx_name ~= _owner
        or ((id == POP_ID.overwrite or id == POP_ID.setdefault or id == POP_ID.savedefault) and S.preset_name ~= _modal_name) then
      -- The target plugin changed under the modal (or, for the SAVE / Set as Default
      -- confirmations, the selected preset changed, e.g. after Ctrl+Z): drop everything, close.
      _pending, _after_save, _overwrite, _save_err = nil, nil, nil, nil
      _closing, _close_t = false, nil   -- a fade in progress must not carry over to the next modal
      reaper.ImGui_CloseCurrentPopup(ctx)
    elseif _closing and fade_done then
      -- Invisible last frame: close without drawing (no live buttons / Enter)
      reaper.ImGui_CloseCurrentPopup(ctx)
      _closing = false ; _close_t = nil
    else
      body(ctx)
    end
    reaper.ImGui_EndPopup(ctx)
  end
  if fa < 1 then T.popAlpha(ctx) end
  popModalStyle(ctx)
end

-- ── Modal bodies ─────────────────────────────────────────────
local function unsavedBody(ctx)
  reaper.ImGui_TextColored(ctx, T.hx(C_WARN), "Unsaved changes")
  reaper.ImGui_Spacing(ctx)
  rule(ctx, 280)
  reaper.ImGui_Spacing(ctx)
  reaper.ImGui_TextColored(ctx, T.hx(T.C_CFG_BASE, 0.8), "Save before continuing?")
  reaper.ImGui_Spacing(ctx)
  if reaper.ImGui_Button(ctx, "Save first##fxr_uw_s", 104, 0) and not _closing then
    local act = _pending
    if S.preset_name then
      -- Named preset: plain overwrite, then the pending action
      S.savePreset()
      _pending = nil
      runAction(act)
      startFade()
    else
      -- Modified Default: asks a name (OS dialog, or name modal). Writing Default.lua
      -- silently here would be a surprise: that is what SAVE with Default selected does.
      local saved, reason = saveWithDialog()
      if reason == "no_js_api" or reason == "needs_modal" then
        _after_save = act ; _pending = nil
        _open = "save"
        reaper.ImGui_CloseCurrentPopup(ctx)
      elseif saved then
        _pending = nil
        runAction(act)
        startFade()
      end
      -- cancelled in the OS dialog: stay here so the user can pick another option
    end
  end
  reaper.ImGui_SameLine(ctx, 0, 6)
  if reaper.ImGui_Button(ctx, "Discard##fxr_uw_d", 104, 0) and not _closing then
    local act = _pending
    _pending = nil
    runAction(act)
    startFade()
  end
  reaper.ImGui_SameLine(ctx, 0, 6)
  if reaper.ImGui_Button(ctx, "Cancel##fxr_uw_c", 72, 0) and not _closing then
    _pending = nil
    startFade()
  end
end

-- Confirmation before SAVE overwrites the selected preset (files are not undoable).
-- On Default (2026-10-10): the current state becomes the plugin's Default (Default.lua),
-- the start state of its new instances.
local function overwriteBody(ctx)
  local on_default = S.preset_name == nil
  reaper.ImGui_TextColored(ctx, T.hx(C_WARN), on_default and "Save as Default" or "Overwrite preset")
  reaper.ImGui_Spacing(ctx)
  rule(ctx, 280)
  reaper.ImGui_Spacing(ctx)
  if on_default then
    reaper.ImGui_TextColored(ctx, T.hx(T.C_CFG_BASE, 0.9), ("Make the current state the Default for %s?"):format(S.fx_name))
    reaper.ImGui_TextDisabled(ctx, "New instances of the plugin start from it, and the Default entry loads it.\n"
      .. "Factory Default again (everything blocked): delete Default.lua in the preset folder.")
  else
    reaper.ImGui_TextColored(ctx, T.hx(T.C_CFG_BASE, 0.9), "Replace '" .. tostring(S.preset_name) .. "' with the current state?")
    reaper.ImGui_TextDisabled(ctx, "Presets are files: Ctrl+Z will not bring the old one back.")
  end
  reaper.ImGui_Spacing(ctx)
  if warnButton(ctx, (on_default and "Save as Default" or "Overwrite") .. "##fxr_ow_ok", 150) and not _closing then
    S.savePreset()
    startFade()
  end
  reaper.ImGui_SameLine(ctx, 0, 8)
  if reaper.ImGui_Button(ctx, "Cancel##fxr_ow_ca", 120, 0) and not _closing then
    startFade()
  end
end

-- "Set as Default" (right-click menu of the combo, 2026-10-10): the selected preset,
-- as saved on disk, becomes the plugin's Default (Default.lua). With unsaved changes,
-- a second button saves them into the preset first.
local function setDefaultBody(ctx)
  if not S.preset_name then      -- Default itself is selected: nothing to set (the entry is disabled)
    if not _closing then startFade() end
    return
  end
  reaper.ImGui_TextColored(ctx, T.hx(C_WARN), "Use as Default")
  reaper.ImGui_Spacing(ctx)
  rule(ctx, 300)
  reaper.ImGui_Spacing(ctx)
  reaper.ImGui_TextColored(ctx, T.hx(T.C_CFG_BASE, 0.9), ("Make '%s' the Default for %s?"):format(tostring(S.preset_name), S.fx_name))
  reaper.ImGui_TextDisabled(ctx, "New instances of the plugin start from it, and the Default entry loads it.")
  local modified = S.modified     -- read once: the buttons below change it
  if modified then
    reaper.ImGui_TextColored(ctx, T.hx(C_WARN, 0.9), "It has unsaved changes: Default is made from the saved file, without them.")
    reaper.ImGui_TextDisabled(ctx, "\"Save, then set\" overwrites the preset first: Ctrl+Z will not bring the old one back.")
  end
  reaper.ImGui_Spacing(ctx)
  if warnButton(ctx, "Use as Default##fxr_sd_ok", 150) and not _closing then
    S.setAsDefault()
    startFade()
  end
  if modified then
    reaper.ImGui_SameLine(ctx, 0, 8)
    if reaper.ImGui_Button(ctx, "Save, then use##fxr_sd_sv", 130, 0) and not _closing then
      if S.savePreset() then S.setAsDefault() end    -- a failed write keeps the old file out of Default
      startFade()
    end
  end
  reaper.ImGui_SameLine(ctx, 0, 8)
  if reaper.ImGui_Button(ctx, "Cancel##fxr_sd_ca", 90, 0) and not _closing then
    startFade()
  end
end

-- "Save as Default..." (preset list, 2026-10-13): the current state becomes the plugin's Default
-- (Default.lua), whatever preset is selected; on Default itself it is the SAVE confirmation.
local function saveDefaultBody(ctx)
  reaper.ImGui_TextColored(ctx, T.hx(C_WARN), "Save as Default")
  reaper.ImGui_Spacing(ctx)
  rule(ctx, 300)
  reaper.ImGui_Spacing(ctx)
  reaper.ImGui_TextColored(ctx, T.hx(T.C_CFG_BASE, 0.9), ("Make the current state the Default for %s?"):format(S.fx_name))
  reaper.ImGui_TextDisabled(ctx, "New instances of the plugin start from it, and the Default entry loads it.")
  if S.preset_name then
    reaper.ImGui_TextDisabled(ctx, ("'%s' stays selected; its file is not changed."):format(tostring(S.preset_name)))
  else
    reaper.ImGui_TextDisabled(ctx, "Factory Default again (everything blocked): delete Default.lua in the preset folder.")
  end
  reaper.ImGui_Spacing(ctx)
  if warnButton(ctx, "Save as Default##fxr_svd_ok", 150) and not _closing then
    S.saveCurrentAsDefault()
    startFade()
  end
  reaper.ImGui_SameLine(ctx, 0, 8)
  if reaper.ImGui_Button(ctx, "Cancel##fxr_svd_ca", 120, 0) and not _closing then
    startFade()
  end
end

local function saveBody(ctx)
  reaper.ImGui_TextColored(ctx, T.hx(T.C_TXT_PRI), "Save Preset")   -- plain: lime means "randomize" (2026-10-13)
  reaper.ImGui_Spacing(ctx)
  rule(ctx, 254)
  reaper.ImGui_Spacing(ctx)
  reaper.ImGui_TextColored(ctx, T.hx(T.C_CFG_BASE, 0.8), "Preset name:")
  reaper.ImGui_SameLine(ctx, 0, 6)
  reaper.ImGui_TextDisabled(ctx, "(folder/name)")
  reaper.ImGui_SetNextItemWidth(ctx, 240)
  if reaper.ImGui_IsWindowAppearing(ctx) then reaper.ImGui_SetKeyboardFocusHere(ctx) end
  Widgets.pushInputStyle(ctx)
  local ch, buf = reaper.ImGui_InputText(ctx, "##fxr_pname", _name_buf)
  Widgets.popInputStyle(ctx)
  if ch then _name_buf = buf ; _save_err = nil end
  reaper.ImGui_Spacing(ctx)

  local is_ow = _overwrite ~= nil
  local enter = not _closing and not is_ow
    and (reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_Enter(), false)
      or reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_KeypadEnter(), false))

  if is_ow then reaper.ImGui_BeginDisabled(ctx) end
  local save_clicked = reaper.ImGui_Button(ctx, "Save##fxr_ps_ok", 116, 0)
  if is_ow then reaper.ImGui_EndDisabled(ctx) end
  if (save_clicked or enter) and not _closing then
    local name = _name_buf:match("^%s*(.-)%s*$")
    if name ~= "" then
      if not name:find("/", 1, true) and name:lower() == S.DEFAULT_NAME:lower() then
        -- reserved: Default.lua is written by SAVE with Default selected, or "Set as Default"
        _save_err = "'Default' is reserved: select Default and press SAVE, or use 'Set as Default'."
      elseif S.presetExists(name) then
        _overwrite = name
      else
        local saved, err = S.savePresetAs(name, false)
        if saved then
          local act = _after_save ; _after_save = nil
          runAction(act)
          startFade()
        elseif err == "exists" then
          _overwrite = name
        else
          _save_err = tostring(err or "Save failed")
        end
      end
    end
  end
  reaper.ImGui_SameLine(ctx, 0, 8)
  if reaper.ImGui_Button(ctx, "Cancel##fxr_ps_ca", 116, 0) and not _closing then
    _overwrite = nil ; _after_save = nil ; _save_err = nil
    startFade()
  end

  if _save_err then
    reaper.ImGui_Spacing(ctx)
    reaper.ImGui_PushTextWrapPos(ctx, 268)
    reaper.ImGui_TextColored(ctx, T.hx(C_WARN), _save_err)
    reaper.ImGui_PopTextWrapPos(ctx)
  end

  if _overwrite then
    reaper.ImGui_Spacing(ctx)
    rule(ctx, 254)
    reaper.ImGui_Spacing(ctx)
    reaper.ImGui_TextColored(ctx, T.hx(T.C_CFG_BASE, 0.9), "'" .. _overwrite .. "' already exists. Overwrite?")
    reaper.ImGui_Spacing(ctx)
    if warnButton(ctx, "Overwrite##fxr_ps_ow", 240) and not _closing then
      local saved, err = S.savePresetAs(_overwrite, true)
      if saved then
        local act = _after_save ; _after_save = nil
        runAction(act)
        _overwrite = nil
        startFade()
      else
        -- Stay open and show the error
        _save_err = tostring(err or "Save failed")
        _overwrite = nil
      end
    end
  end
end

-- ── Combo content ────────────────────────────────────────────
local function drawComboList(ctx)
  if reaper.ImGui_IsWindowAppearing(ctx) then S.refreshPresets() end

  local function entry(label, id, active)
    if active then reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(), T.hx("#FFFFFF")) end
    local clicked = reaper.ImGui_Selectable(ctx, label .. id, active)
    if active then
      reaper.ImGui_PopStyleColor(ctx)
      reaper.ImGui_SetItemDefaultFocus(ctx)
    end
    return clicked
  end

  -- Default: the plugin's Default.lua when one was saved, else the factory state (2026-10-10)
  if entry(mark(S.preset_name == nil) .. S.DEFAULT_NAME, "##fxr_psD", S.preset_name == nil) then
    _queued = { type = "default" }
  end
  reaper.ImGui_Separator(ctx)

  -- Group by folder (list is already sorted: folders first)
  local names = S.presetNames()
  local root_items, folder_map, folder_order = {}, {}, {}
  for _, name in ipairs(names) do
    local folder = name:match("^(.+)/[^/]+$")
    if folder then
      if not folder_map[folder] then
        folder_map[folder] = {}
        folder_order[#folder_order + 1] = folder
      end
      folder_map[folder][#folder_map[folder] + 1] = name
    else
      root_items[#root_items + 1] = name
    end
  end
  local sel_folder = S.preset_name and S.preset_name:match("^(.+)/[^/]+$") or nil

  local dl2      = reaper.ImGui_GetWindowDrawList(ctx)
  local icon_h   = math.floor(reaper.ImGui_GetFrameHeight(ctx) * 0.52)
  local icon_col = T.hx(T.C_CFG_BASE, 0.55)
  for _, folder in ipairs(folder_order) do
    if reaper.ImGui_BeginMenu(ctx, "     " .. mark(sel_folder == folder) .. folder .. "##fxr_pf_" .. folder) then
      for _, name in ipairs(folder_map[folder]) do
        local disp = name:match("[^/]+$") or name
        local cur  = (name == S.preset_name)
        if entry(mark(cur) .. disp, "##fxr_ps_" .. name, cur) then
          _queued = { type = "load", name = name }
        end
      end
      reaper.ImGui_EndMenu(ctx)
    end
    -- Folder icon over the leading spaces (after BeginMenu so the item rect is valid)
    local bx, by = reaper.ImGui_GetItemRectMin(ctx)
    local _, bh  = reaper.ImGui_GetItemRectSize(ctx)
    drawFolderIcon(dl2, bx + 2, by + math.floor((bh - icon_h) * 0.5), icon_h, icon_col)
  end

  if #folder_order > 0 and #root_items > 0 then reaper.ImGui_Separator(ctx) end
  for _, name in ipairs(root_items) do
    local cur = (name == S.preset_name)
    if entry(mark(cur) .. name, "##fxr_ps_" .. name, cur) then
      _queued = { type = "load", name = name }
    end
  end
  if #names == 0 then reaper.ImGui_TextDisabled(ctx, "(no presets)") end

  reaper.ImGui_Separator(ctx)
  if reaper.ImGui_Selectable(ctx, "+ Save as...##fxr_psas", false) then _req_saveas = true end
  -- Default, in the list itself (2026-10-13, user: "no 'define preset as default' anywhere, no 'save as
  -- default' option": the right-click menu was not found). "Save current state as Default..." = the current
  -- state, whatever preset is active (asks first); "Use '<preset>' as Default..." = the selected preset as
  -- saved (the right-click menu's entry, asks first), shown while a named preset is selected. The wording
  -- since the audit of the same evening: "Save as Default..." / "Set 'X' as Default..." were near twins for
  -- two different things.
  if reaper.ImGui_Selectable(ctx, "Save current state as Default...##fxr_pssd", false) then _req_savedef = true end
  Widgets.tooltip(ctx, "pssd", "The current state becomes this plugin's Default: new instances start from it,\nthe Default entry loads it (asks first). The selected preset stays selected.")
  if S.preset_name then
    local short = S.preset_name:match("[^/]+$") or S.preset_name
    if reaper.ImGui_Selectable(ctx, "Use '" .. short .. "' as Default...##fxr_pssetd", false) then _req_setdef = true end
    Widgets.tooltip(ctx, "pssetd", "The preset as saved on disk becomes this plugin's Default (asks first).")
  end
end

-- Right-click menu of the combo (2026-10-10): the selected preset as Default, revert to
-- the saved state, the preset folder in the OS file browser (where presets are deleted
-- or renamed, and Default.lua removed to get the factory Default back).
local function drawComboMenu(ctx)
  Widgets.pushPopupStyle(ctx)
  if reaper.ImGui_BeginPopup(ctx, "##fxr_preset_menu") then
    local named = S.preset_name ~= nil
    local short = named and (S.preset_name:match("[^/]+$") or S.preset_name) or nil
    if not named then reaper.ImGui_BeginDisabled(ctx) end
    if reaper.ImGui_Selectable(ctx, (named and ("Use '" .. short .. "' as Default") or "Use as Default (pick a preset first)") .. "##fxr_pm_sd") then
      _open = "setdefault"
    end
    if not named then reaper.ImGui_EndDisabled(ctx) end
    Widgets.tooltip(ctx, "pm_sd", "The preset as saved becomes this plugin's Default:\nnew instances start from it, the Default entry loads it (asks first).")
    -- read once: the click flips S.modified between Begin and EndDisabled otherwise
    local can_revert = S.modified
    if not can_revert then reaper.ImGui_BeginDisabled(ctx) end
    if reaper.ImGui_Selectable(ctx, (named and "Revert to saved" or "Revert to Default") .. "##fxr_pm_rv") then
      S.revertPreset()
    end
    if not can_revert then reaper.ImGui_EndDisabled(ctx) end
    Widgets.tooltip(ctx, "pm_rv", named
      and "Reload the preset as saved on disk, dropping the current changes (undoable)."
      or  "Back to the Default state, dropping the current changes (undoable).")
    reaper.ImGui_Separator(ctx)
    if reaper.ImGui_Selectable(ctx, "Open presets folder##fxr_pm_of") then S.openPresetFolder() end
    Widgets.tooltip(ctx, "pm_of", "This plugin's preset folder in the file browser: delete or rename presets there.\nDelete Default.lua to get the factory Default back.")
    reaper.ImGui_EndPopup(ctx)
  end
  Widgets.popPopupStyle(ctx)
end

-- ── Main ─────────────────────────────────────────────────────
-- Button width and gap, shared with the TARGET row (UI + filter buttons) so the
-- FX combo and the preset combo have the same width.
M.BTN_W, M.GAP = BTN_W, GAP
-- Both combos stop at this width (2026-10-09, "shorter", then "not that much"); the
-- buttons stay at the right edge of the row (M.btnX). Their lists still widen to the
-- longest entry.
local COMBO_MAX_W = 400
M.COMBO_MAX_W = COMBO_MAX_W

-- SameLine position of the first of the two buttons, right-aligned: x0 = cursor X
-- at the start of the row, aw = its available width.
function M.btnX(x0, aw)
  return x0 + aw - BTN_W * 2 - GAP
end

function M.draw(ctx, dl)
  local aw  = select(1, reaper.ImGui_GetContentRegionAvail(ctx))
  local x0  = reaper.ImGui_GetCursorPosX(ctx)
  local has = S.profile ~= nil

  local preview
  if not has then
    preview = "—"
  else
    -- "*" only (2026-10-13 audit): ">" means "selected" inside the list, it said nothing on the closed combo
    preview = (S.modified and "* " or "") .. (S.preset_name or S.DEFAULT_NAME)
  end

  Widgets.pushComboStyle(ctx)
  reaper.ImGui_SetNextItemWidth(ctx, math.min(COMBO_MAX_W, aw - (BTN_W + GAP) * 2))
  if not has then reaper.ImGui_BeginDisabled(ctx) end
  local menu_rc = false      -- right-click on the closed combo opens its menu (2026-10-10)
  if reaper.ImGui_BeginCombo(ctx, "##fxr_preset", preview) then
    drawComboList(ctx)
    reaper.ImGui_EndCombo(ctx)
  else
    menu_rc = has and reaper.ImGui_IsItemHovered(ctx) and reaper.ImGui_IsMouseClicked(ctx, 1)
  end
  if not has then reaper.ImGui_EndDisabled(ctx) end
  Widgets.popComboStyle(ctx)
  Widgets.tooltip(ctx, "presetcombo", "Default = this plugin's saved Default ('Save current state as Default...' at the bottom of the list, or SAVE on it), else everything blocked.\n"
    .. "* = the current state differs from the selected preset.\nRight-click: use the preset as Default, revert, open the preset folder.")
  if menu_rc or _menu_req then _menu_req = false ; reaper.ImGui_OpenPopup(ctx, "##fxr_preset_menu") end
  drawComboMenu(ctx)

  -- Actions requested from the combo run now (combo closed: dialogs may block, popups may open)
  if _queued then
    local a = _queued ; _queued = nil
    if S.modified then _pending = a ; _open = "unsaved" else runAction(a) end
  end
  if _req_saveas then
    _req_saveas = false
    beginSaveAs(nil)
  end
  if _req_savedef then _req_savedef = false ; _open = "savedefault" end
  if _req_setdef then _req_setdef = false ; _open = "setdefault" end

  reaper.ImGui_SameLine(ctx, M.btnX(x0, aw))   -- right edge
  -- SAVE works on Default too (2026-10-10): the current state becomes the plugin's Default
  if Widgets.actionButton(ctx, "SAVE", BTN_W, 0, nil, not (has and S.modified)) then _open = "overwrite" end
  Widgets.tooltip(ctx, "save", S.preset_name
    and "Overwrite the selected preset with the current state (asks first)"
    or  "Save the current state as this plugin's Default: new instances start from it (asks first)")
  reaper.ImGui_SameLine(ctx, 0, GAP)
  if Widgets.actionButton(ctx, "SAVE AS", BTN_W, 0, nil, not has) then beginSaveAs(nil) end
  Widgets.tooltip(ctx, "saveas", "Store the current ALLOW / BLOCK split, freezes and settings under a new name")

  -- OpenPopup at root level, after EndCombo, so the ID stack matches BeginPopupModal
  if _open then
    _owner = S.fx_name
    _modal_name = S.preset_name
    _closing = false ; _close_t = nil
    if _open == "save" then
      _name_buf  = _prefill and _prefill.name or ""
      _overwrite = _prefill and _prefill.overwrite and _prefill.name or nil
      _save_err  = nil
      _prefill   = nil
    end
    reaper.ImGui_OpenPopup(ctx, POP_ID[_open])
    _open = nil
  end

  modal(ctx, POP_ID.unsaved, unsavedBody)
  modal(ctx, POP_ID.save,    saveBody)
  modal(ctx, POP_ID.overwrite, overwriteBody)
  modal(ctx, POP_ID.setdefault, setDefaultBody)
  modal(ctx, POP_ID.savedefault, saveDefaultBody)
end

-- Dev harness only: open a modal ("overwrite", "save", "unsaved", "setdefault"), or the
-- combo's right-click menu.
function M._open(kind) _open = kind end
function M._openMenu() _menu_req = true end

return M
