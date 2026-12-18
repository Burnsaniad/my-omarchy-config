-- Screen zoom & click-and-drag pan configuration for Hyprland 0.57.2+
-- Loaded from ~/.config/hypr/hyprland.lua via require("hypr.zoom").
-- Uninstall: run `hypr-zoom-uninstall`, or remove this file and its require line.
--
-- IMPORTANT: This file NEVER calls hl.plugin.load or any blocking subprocesses.
-- A detached loader (~/.local/bin/hypr-zoom-load) loads the plugin once after
-- compositor startup via hl.on("hyprland.start", ...).

local home = os.getenv("HOME")
assert(home and home ~= "", "HOME environment variable is not set")
local hypr_zoom_bin = home .. "/.local/bin/hypr-zoom"
local hypr_zoom_load_bin = home .. "/.local/bin/hypr-zoom-load"
local function sh_quote(s)
  return "'" .. s:gsub("'", "'\\''") .. "'"
end

-- Always use detached camera mode so zoomed viewport stays steady for clicking & panning.
-- Bilinear filtering (zoom_disable_aa = false) chosen in blind comparison.
hl.config({
  cursor = {
    zoom_detached_camera = true,
    zoom_disable_aa = false,
  },
})

-- Keybindings:
-- When hypr-zoom-pan is loaded, it intercepts SUPER+SHIFT+scroll and SUPER+SHIFT+left-drag
-- in-process before keybinds. When the plugin is inactive/disabled/outdated, these binds
-- fall back cleanly to Option B via the flock-protected `hypr-zoom` CLI.
o.bind("SUPER + SHIFT + mouse_up", "Zoom in", hl.dsp.exec_cmd(sh_quote(hypr_zoom_bin) .. " in"))
o.bind("SUPER + SHIFT + mouse_down", "Zoom out", hl.dsp.exec_cmd(sh_quote(hypr_zoom_bin) .. " out"))
o.bind("SUPER + SHIFT + ESCAPE", "Reset zoom", function()
  if hl.plugin and hl.plugin.zoom_pan and hl.plugin.zoom_pan.reset then
    hl.plugin.zoom_pan.reset()
  else
    hl.config({ cursor = { zoom_factor = 1 } })
  end
end)

-- Launch the detached plugin loader once on compositor start (never on reload).
hl.on("hyprland.start", function()
  hl.exec_cmd(sh_quote(hypr_zoom_load_bin))
end)
