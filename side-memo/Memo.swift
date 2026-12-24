import Foundation

struct Memo {
  let directory: URL
  var file: URL { directory.appendingPathComponent("Memo.txt") }

  func read() throws -> String {
    do { return try String(contentsOf: file, encoding: .utf8) } catch CocoaError.fileReadNoSuchFile
    { return "" }
  }

  func write(_ text: String) throws {
    try FileManager.default.createDirectory(
      at: directory, withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700])
    try text.write(to: file, atomically: true, encoding: .utf8)
  }
}

struct Guide {
  let name: String
  let body: String

  static func vimium(_ source: String) -> String {
    source.components(separatedBy: .newlines).compactMap { line -> String? in
      if line.hasPrefix("# sheet: ") { return "\n" + line.dropFirst(9) }
      guard line.hasPrefix("# "), let bar = line.firstIndex(of: "|") else { return nil }
      return String(line[line.index(line.startIndex, offsetBy: 2)..<bar]) + "  "
        + line[line.index(after: bar)...]
    }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
  }

  static func builtins(home: URL) -> [Guide] {
    func local(_ path: String) -> String {
      (try? String(contentsOf: home.appendingPathComponent(path), encoding: .utf8)) ?? ""
    }
    let config = local(".aerospace.toml").filter { !$0.isWhitespace && $0 != "'" && $0 != "\"" }
    let directions = config.contains("alt-k=focusleft") ? "k t n s" : "h j k l"
    let wez = local(".config/wezterm/keybinds.lua")
    let panes =
      wez.contains("key = \"k\", mods = \"LEADER\", action = act.ActivatePaneDirection(\"Left\")")
      ? "k t n s" : "h j k l"
    let browser = vimium(local(".config/aerospace/vimium-key-mappings"))
    return [
      Guide(
        name: "AeroSpace",
        body: """
          ウインドウ
          ⌥ \(directions)    左・下・上・右へ移動
          ⌥⇧ \(directions)    位置を入れ替える
          ⌥ − / ;    縮小 / 拡大
          ⌥⇧ −    サイズをそろえる

          レイアウト
          ⌥ F    フローティング
          ⌥ Z    フルスクリーン
          ⌥⇧ Z    横アコーディオン
          """),
      Guide(
        name: "WezTerm",
        body: """
          ペイン　⌃Q のあとに入力
          d / r    上下 / 左右に分割
          \(panes)    左・下・上・右へ移動
          z    最大化を切り替える
          x    閉じる

          タブ
          ⌘ T    新しいタブ
          ⌘ W    タブを閉じる
          ⌃ Tab    次のタブ
          ⌃⇧ Tab    前のタブ
          """),
      Guide(
        name: "Vimium",
        body: browser.isEmpty
          ? """
          ページ
          j / k    下 / 上にスクロール
          gg / G    先頭 / 末尾
          ⌃D / ⌃U    半ページ
          f / F    リンクを開く

          タブ
          Space t    新しいタブ
          gt / gT    次 / 前のタブ
          Space q / Q    閉じる / 復元
          """ : browser),
      Guide(
        name: "Obsidian",
        body: """
          モード
          jj    ノーマルに戻る
          i    閲覧から編集へ
          ⌘ E    編集 / 閲覧
          ⌘⇧ E    ソースモード

          閲覧
          gg / G    先頭 / 末尾
          gt / gT    次 / 前のタブ
          Space Space    クイックスイッチャー
          Space /    保管庫全体を検索
          """),
      Guide(
        name: "Homerow",
        body: """
          操作
          ⌃ F    文字でクリック
          ⌘⇧ Space    検索してクリック
          ⌃ J    スクロール
          Esc    終了
          """),
    ]
  }
}
