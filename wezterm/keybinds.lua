local wezterm = require("wezterm")
local act = wezterm.action

local is_linux = wezterm.target_triple:find("linux") ~= nil
local ime_was_active = {}

-- Linux (fcitx5) で日本語入力 ON のまま Leader に入った時、
-- 元の状態を記憶してから一時的に直接入力へ切り替える
local function suspend_ime_if_needed(window)
  if not is_linux then
    return
  end
  local ok, success, stdout = pcall(wezterm.run_child_process, { "fcitx5-remote" })
  if ok and success and stdout and stdout:match("^2") then
    ime_was_active[window:window_id()] = true
    pcall(wezterm.run_child_process, { "fcitx5-remote", "-c" })
  end
end

-- Leader / 各モード終了後、元が日本語入力だった場合だけ日本語へ戻す
local function restore_ime_if_needed(window)
  if not is_linux then
    return
  end
  local win_id = window:window_id()
  if ime_was_active[win_id] then
    ime_was_active[win_id] = nil
    wezterm.background_child_process({ "fcitx5-remote", "-o" })
  end
end

-- 右上ステータスに現在のモードを表示する
local function render_mode_status(window, mode)
  if mode == "leader" then
    window:set_right_status(wezterm.format({
      { Background = { Color = "#59c7fa" } },
      { Foreground = { Color = "#111111" } },
      { Attribute = { Intensity = "Bold" } },
      { Text = "  ⌃Q COMMAND  " },
    }))
  elseif mode then
    window:set_right_status(wezterm.format({
      { Background = { Color = "#ae8b2d" } },
      { Foreground = { Color = "#ffffff" } },
      { Attribute = { Intensity = "Bold" } },
      { Text = "  MODE: " .. mode .. "  " },
    }))
  else
    window:set_right_status("")
  end
end

wezterm.on("update-right-status", function(window, pane)
  local mode = window:leader_is_active() and "leader" or window:active_key_table()
  if not mode then
    restore_ime_if_needed(window)
  end
  render_mode_status(window, mode)
end)

-- leader テーブルを構築する:
-- 1. fcitx5 解除直後に届く Composed("") で勝手に終了しないよう one_shot = false で運用し、
--    コマンド実行前に PopKeyTable を自動挿入して 1 回で抜ける
-- 2. Ctrl+Q 直後に Ctrl を離し切る前に次キーを押しても反応するよう CTRL 付きも許可する
-- 3. 単発コマンド実行後（別モードへ遷移しない場合）は即座に元の IME 状態へ戻す
local function build_leader_table(entries)
  local out = {}
  for _, e in ipairs(entries) do
    local inner = e.action
    local keep_ime_off = e.keep_ime_off == true
    local action = wezterm.action_callback(function(window, pane)
      window:perform_action(act.PopKeyTable, pane)
      if inner ~= "PopKeyTable" and inner ~= act.PopKeyTable then
        window:perform_action(inner, pane)
      end
      if not keep_ime_off then
        restore_ime_if_needed(window)
      end
    end)

    table.insert(out, { key = e.key, mods = e.mods, action = action })
    if e.mods == "NONE" and e.key ~= "Escape" then
      table.insert(out, { key = e.key, mods = "CTRL", action = action })
    end
  end
  return out
end

local rename_workspace = act.PromptInputLine({
  description = "(wezterm) Set workspace title:",
  action = wezterm.action_callback(function(win, pane, line)
    if line then
      wezterm.mux.rename_workspace(wezterm.mux.get_active_workspace(), line)
    end
  end),
})

local create_workspace = act.PromptInputLine({
  description = "(wezterm) Create new workspace:",
  action = wezterm.action_callback(function(window, pane, line)
    if line then
      window:perform_action(act.SwitchToWorkspace({ name = line }), pane)
    end
  end),
})

return {
  keys = {
    -- Leader (Ctrl+Q): IME を一時 OFF にしてから leader キーテーブルを起動
    {
      key = "q",
      mods = "CTRL",
      action = wezterm.action_callback(function(window, pane)
        suspend_ime_if_needed(window)
        window:perform_action(
          act.ActivateKeyTable({
            name = "leader",
            one_shot = false,
            until_unknown = false,
            prevent_fallback = true,
            timeout_milliseconds = 2000,
            replace_current = true,
          }),
          pane
        )
        render_mode_status(window, "leader")
      end),
    },

    -- コマンドパレット表示
    { key = "p", mods = "SUPER", action = act.ActivateCommandPalette },
    { key = "p", mods = "SHIFT|CTRL", action = act.ActivateCommandPalette },
    -- 設定再読み込み
    { key = "r", mods = "SHIFT|CTRL", action = act.ReloadConfiguration },

    -- Tab操作
    { key = "Tab", mods = "CTRL", action = act.ActivateTabRelative(1) },
    { key = "Tab", mods = "SHIFT|CTRL", action = act.ActivateTabRelative(-1) },
    { key = "t", mods = "SUPER", action = act({ SpawnTab = "CurrentPaneDomain" }) },
    { key = "w", mods = "SUPER", action = act({ CloseCurrentTab = { confirm = true } }) },
    { key = "1", mods = "SUPER", action = act.ActivateTab(0) },
    { key = "2", mods = "SUPER", action = act.ActivateTab(1) },
    { key = "3", mods = "SUPER", action = act.ActivateTab(2) },
    { key = "4", mods = "SUPER", action = act.ActivateTab(3) },
    { key = "5", mods = "SUPER", action = act.ActivateTab(4) },
    { key = "6", mods = "SUPER", action = act.ActivateTab(5) },
    { key = "7", mods = "SUPER", action = act.ActivateTab(6) },
    { key = "8", mods = "SUPER", action = act.ActivateTab(7) },
    { key = "9", mods = "SUPER", action = act.ActivateTab(-1) },

    -- 画面フルスクリーン切り替え
    { key = "Enter", mods = "ALT", action = act.ToggleFullScreen },

    -- コピー / 貼り付け
    { key = "c", mods = "SUPER", action = act.CopyTo("Clipboard") },
    { key = "v", mods = "SUPER", action = act.PasteFrom("Clipboard") },

    -- Neovim へ渡す Cmd ショートカット（F18/F19 は英数/かな切替が取るのでやり直しは F20）
    { key = "s", mods = "SUPER", action = act.SendKey({ key = "F13" }) },
    { key = "/", mods = "SUPER", action = act.SendKey({ key = "F14" }) },
    { key = "z", mods = "SUPER", action = act.SendKey({ key = "F15" }) },
    { key = "f", mods = "SUPER", action = act.SendKey({ key = "F16" }) },
    { key = "b", mods = "SUPER", action = act.SendKey({ key = "F17" }) },
    { key = "z", mods = "SUPER|SHIFT", action = act.SendKey({ key = "F20" }) },

    -- Pane選択
    { key = "[", mods = "CTRL|SHIFT", action = act.PaneSelect },

    -- フォントサイズ切替
    { key = "+", mods = "CTRL", action = act.IncreaseFontSize },
    { key = "-", mods = "CTRL", action = act.DecreaseFontSize },
    { key = "0", mods = "CTRL", action = act.ResetFontSize },
  },

  -- キーテーブル
  -- https://wezfurlong.org/wezterm/config/key-tables.html
  key_tables = {
    -- Leader コマンド (Ctrl+Q)
    leader = build_leader_table({
      -- Workspace
      { key = "w", mods = "NONE", action = act.ShowLauncherArgs({ flags = "WORKSPACES", title = "Select workspace" }) },
      { key = "$", mods = "NONE", action = rename_workspace },
      { key = "$", mods = "SHIFT", action = rename_workspace },
      { key = "W", mods = "SHIFT", action = create_workspace },

      -- Tab入れ替え
      { key = "{", mods = "NONE", action = act({ MoveTabRelative = -1 }) },
      { key = "{", mods = "SHIFT", action = act({ MoveTabRelative = -1 }) },
      { key = "}", mods = "NONE", action = act({ MoveTabRelative = 1 }) },
      { key = "}", mods = "SHIFT", action = act({ MoveTabRelative = 1 }) },

      -- コピーモード
      { key = "[", mods = "NONE", action = act.ActivateCopyMode, keep_ime_off = true },

      -- Pane作成 / 閉じる / 移動 / ズーム
      { key = "d", mods = "NONE", action = act.SplitVertical({ domain = "CurrentPaneDomain" }) },
      { key = "r", mods = "NONE", action = act.SplitHorizontal({ domain = "CurrentPaneDomain" }) },
      { key = "x", mods = "NONE", action = act({ CloseCurrentPane = { confirm = true } }) },
      { key = "h", mods = "NONE", action = act.ActivatePaneDirection("Left") },
      { key = "l", mods = "NONE", action = act.ActivatePaneDirection("Right") },
      { key = "k", mods = "NONE", action = act.ActivatePaneDirection("Up") },
      { key = "j", mods = "NONE", action = act.ActivatePaneDirection("Down") },
      { key = "z", mods = "NONE", action = act.TogglePaneZoomState },

      -- キーテーブル起動
      { key = "s", mods = "NONE", action = act.ActivateKeyTable({ name = "resize_pane", one_shot = false }), keep_ime_off = true },
      { key = "a", mods = "NONE", action = act.ActivateKeyTable({ name = "activate_pane", timeout_milliseconds = 1000 }), keep_ime_off = true },

      -- キャンセル（Ctrl+Q は fcitx5 の IME 切替直後に二重入力されることがあるため Escape のみ）
      { key = "Escape", mods = "NONE", action = "PopKeyTable" },
    }),

    -- Paneサイズ調整 leader + s
    resize_pane = {
      { key = "h", action = act.AdjustPaneSize({ "Left", 1 }) },
      { key = "l", action = act.AdjustPaneSize({ "Right", 1 }) },
      { key = "k", action = act.AdjustPaneSize({ "Up", 1 }) },
      { key = "j", action = act.AdjustPaneSize({ "Down", 1 }) },
      { key = "Escape", action = "PopKeyTable" },
      { key = "Enter", action = "PopKeyTable" },
    },

    activate_pane = {
      { key = "h", action = act.ActivatePaneDirection("Left") },
      { key = "l", action = act.ActivatePaneDirection("Right") },
      { key = "k", action = act.ActivatePaneDirection("Up") },
      { key = "j", action = act.ActivatePaneDirection("Down") },
    },

    -- copyモード leader + [
    copy_mode = {
      -- 移動
      { key = "h", mods = "NONE", action = act.CopyMode("MoveLeft") },
      { key = "j", mods = "NONE", action = act.CopyMode("MoveDown") },
      { key = "k", mods = "NONE", action = act.CopyMode("MoveUp") },
      { key = "l", mods = "NONE", action = act.CopyMode("MoveRight") },
      -- 最初と最後に移動
      { key = "^", mods = "NONE", action = act.CopyMode("MoveToStartOfLineContent") },
      { key = "$", mods = "NONE", action = act.CopyMode("MoveToEndOfLineContent") },
      -- 左端に移動
      { key = "0", mods = "NONE", action = act.CopyMode("MoveToStartOfLine") },
      { key = "o", mods = "NONE", action = act.CopyMode("MoveToSelectionOtherEnd") },
      { key = "O", mods = "NONE", action = act.CopyMode("MoveToSelectionOtherEndHoriz") },
      { key = ";", mods = "NONE", action = act.CopyMode("JumpAgain") },
      -- 単語ごと移動
      { key = "w", mods = "NONE", action = act.CopyMode("MoveForwardWord") },
      { key = "b", mods = "NONE", action = act.CopyMode("MoveBackwardWord") },
      { key = "e", mods = "NONE", action = act.CopyMode("MoveForwardWordEnd") },
      -- ジャンプ機能 t f
      { key = "t", mods = "NONE", action = act.CopyMode({ JumpForward = { prev_char = true } }) },
      { key = "f", mods = "NONE", action = act.CopyMode({ JumpForward = { prev_char = false } }) },
      { key = "T", mods = "NONE", action = act.CopyMode({ JumpBackward = { prev_char = true } }) },
      { key = "F", mods = "NONE", action = act.CopyMode({ JumpBackward = { prev_char = false } }) },
      -- 一番下 / 一番上
      { key = "G", mods = "NONE", action = act.CopyMode("MoveToScrollbackBottom") },
      { key = "g", mods = "NONE", action = act.CopyMode("MoveToScrollbackTop") },
      -- viewport
      { key = "H", mods = "NONE", action = act.CopyMode("MoveToViewportTop") },
      { key = "L", mods = "NONE", action = act.CopyMode("MoveToViewportBottom") },
      { key = "M", mods = "NONE", action = act.CopyMode("MoveToViewportMiddle") },
      -- スクロール
      { key = "b", mods = "CTRL", action = act.CopyMode("PageUp") },
      { key = "f", mods = "CTRL", action = act.CopyMode("PageDown") },
      { key = "d", mods = "CTRL", action = act.CopyMode({ MoveByPage = 0.5 }) },
      { key = "u", mods = "CTRL", action = act.CopyMode({ MoveByPage = -0.5 }) },
      -- 範囲選択モード
      { key = "v", mods = "NONE", action = act.CopyMode({ SetSelectionMode = "Cell" }) },
      { key = "v", mods = "CTRL", action = act.CopyMode({ SetSelectionMode = "Block" }) },
      { key = "V", mods = "NONE", action = act.CopyMode({ SetSelectionMode = "Line" }) },
      -- コピー
      { key = "y", mods = "NONE", action = act.CopyTo("Clipboard") },
      -- コピーモードを終了
      {
        key = "Enter",
        mods = "NONE",
        action = act.Multiple({ { CopyTo = "ClipboardAndPrimarySelection" }, { CopyMode = "Close" } }),
      },
      { key = "Escape", mods = "NONE", action = act.CopyMode("Close") },
      { key = "c", mods = "CTRL", action = act.CopyMode("Close") },
      { key = "q", mods = "NONE", action = act.CopyMode("Close") },
    },
  },
}
