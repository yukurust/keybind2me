local wezterm = require("wezterm")
local config = wezterm.config_builder()

local is_darwin = wezterm.target_triple:find("darwin") ~= nil
local is_linux = wezterm.target_triple:find("linux") ~= nil

config.automatically_reload_config = true
config.use_ime = true
config.window_background_opacity = 0.85
config.status_update_interval = 150

if is_darwin then
  config.font_size = 12.0
  config.font = wezterm.font_with_fallback({
    "Menlo",
    "Hiragino Sans",
  })
  config.macos_window_background_blur = 20
  -- タイトルバーを非表示
  config.window_decorations = "RESIZE"
elseif is_linux then
  config.enable_wayland = true
  config.adjust_window_size_when_changing_font_size = false
  config.font_size = 11.5
  config.font = wezterm.font_with_fallback({
    "UDEV Gothic 35NF",
    "IBM Plex Sans JP",
    "Noto Sans CJK JP",
  })
  -- Wayland (Hyprland 等) で余計な CSD タイトルバー・枠を出さない
  config.window_decorations = "NONE"
  config.integrated_title_buttons = {}
  config.window_padding = {
    left = 12,
    right = 12,
    top = 2,
    bottom = 10,
  }
else
  config.font_size = 12.0
  config.window_decorations = "RESIZE"
end

----------------------------------------------------
-- Tab
----------------------------------------------------
-- タブバーの表示
config.show_tabs_in_tab_bar = true
-- 描画ズレを防ぐためタブバー領域は常に維持し、タブが1つの時は format-tab-title で非表示にする
config.hide_tab_bar_if_only_one_tab = false
-- falseにするとタブバーの透過が効かなくなる
-- config.use_fancy_tab_bar = false

-- タブバーの透過
config.window_frame = {
  inactive_titlebar_bg = "none",
  active_titlebar_bg = "none",
}
if is_linux then
  config.window_frame.font = wezterm.font_with_fallback({
    "UDEV Gothic 35NF",
    "JetBrains Mono",
    "Noto Sans CJK JP",
  })
  config.window_frame.font_size = 11.0
end

-- タブバーを背景色に合わせる
config.window_background_gradient = {
  colors = { "#000000" },
}

-- タブの追加ボタンを非表示
config.show_new_tab_button_in_tab_bar = false
-- nightlyのみ使用可能
-- タブの閉じるボタンを非表示
config.show_close_tab_button_in_tabs = false

-- タブ同士の境界線を非表示（1タブ時にタブ背景が残らないよう active_tab も透過）
config.colors = {
  tab_bar = {
    background = "none",
    inactive_tab_edge = "none",
    active_tab = {
      bg_color = "none",
      fg_color = "#ffffff",
    },
  },
}

-- タブの形をカスタマイズ
-- タブの左側の装飾
local SOLID_LEFT_ARROW = wezterm.nerdfonts.ple_lower_right_triangle
-- タブの右側の装飾
local SOLID_RIGHT_ARROW = wezterm.nerdfonts.ple_upper_left_triangle

wezterm.on("format-tab-title", function(tab, tabs, panes, cfg, hover, max_width)
  -- タブが1つだけの時はタブ本体を表示しない（右上のモード表示専用エリアとして使う）
  if #tabs == 1 then
    return {
      { Background = { Color = "none" } },
      { Text = "" },
    }
  end

  local background = "#5c6d74"
  local foreground = "#FFFFFF"
  local edge_background = "none"
  if tab.is_active then
    background = "#ae8b2d"
    foreground = "#FFFFFF"
  end
  local edge_foreground = background
  local title = "   " .. wezterm.truncate_right(tab.active_pane.title, max_width - 1) .. "   "
  return {
    { Background = { Color = edge_background } },
    { Foreground = { Color = edge_foreground } },
    { Text = SOLID_LEFT_ARROW },
    { Background = { Color = background } },
    { Foreground = { Color = foreground } },
    { Text = title },
    { Background = { Color = edge_background } },
    { Foreground = { Color = edge_foreground } },
    { Text = SOLID_RIGHT_ARROW },
  }
end)

----------------------------------------------------
-- keybinds
----------------------------------------------------
-- Ctrl+Q leader は keybinds.lua 側でキーテーブルとして実装
-- (Linux で IME ON のままでも Ctrl+Q 押下時に fcitx5 を自動 OFF にしてコマンドを受け付けるため)
local keybinds = require("keybinds")
config.disable_default_key_bindings = true
config.keys = keybinds.keys
config.key_tables = keybinds.key_tables

return config
