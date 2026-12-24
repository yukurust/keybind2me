import CoreGraphics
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

enum Placement: String, Codable, CaseIterable {
  case left = "左"
  case center = "中央"
  case right = "右"
  case fill = "均等"

  func frames(in area: CGRect, count: Int) -> [CGRect] {
    let gap = area.width * 0.014
    let usable = area.width - gap * CGFloat(count - 1)
    let width =
      self == .fill
      ? usable / CGFloat(count) : min(usable / CGFloat(count) * 0.8, area.width * 0.46)
    let remainder = usable - CGFloat(count) * width
    let start = area.minX + (self == .right ? remainder : self == .center ? remainder / 2 : 0)
    return (0..<count).map { i in
      CGRect(x: start + CGFloat(i) * (width + gap), y: area.minY, width: width, height: area.height)
    }
  }
}

enum Ink: String, Codable, CaseIterable {
  case auto = "自動"
  case ocean = "青"
  case forest = "緑"
  case berry = "紫"
  case rust = "赤"
}

struct Note: Codable, Identifiable, Equatable {
  var id = UUID()
  var columns = [""]
  var size = 18
  var ink = Ink.auto
  var placement = Placement.fill
  var modified = Date()
  var title: String {
    for column in columns {
      if let line = column.split(whereSeparator: \.isNewline).first {
        return String(line.prefix(60))
      }
    }
    return "新しいメモ"
  }
}

struct Library: Codable, Equatable {
  var version = 1
  var notes: [Note]
  var active: Int
  var leftID: UUID?
  var rightID: UUID?

  func index(left: Bool) -> Int? {
    let id = left ? leftID : rightID
    return notes.firstIndex { $0.id == id }
  }

  mutating func prepareSides(preferLeft: Bool) {
    guard leftID == nil && rightID == nil else { return }
    notes.append(Note())
    leftID = preferLeft ? note.id : notes.last!.id
    rightID = preferLeft ? notes.last!.id : note.id
  }

  mutating func assign(_ index: Int, left: Bool) {
    active = index
    if self.index(left: !left) == index {
      swap(&leftID, &rightID)
    } else if left {
      leftID = note.id
    } else {
      rightID = note.id
    }
  }

  var note: Note {
    get { notes[active] }
    set { notes[active] = newValue }
  }
  mutating func create() {
    notes.insert(Note(), at: 0)
    active = 0
  }
}

extension Memo {
  var archive: URL { directory.appendingPathComponent("Library.json") }

  func load() throws -> Library {
    let data: Data
    do { data = try Data(contentsOf: archive) } catch CocoaError.fileReadNoSuchFile {
      let library = Library(notes: [Note(columns: [try read()])], active: 0)
      try store(library)
      return library
    }
    let library = try JSONDecoder().decode(Library.self, from: data)
    guard library.version == 1, library.notes.indices.contains(library.active),
      (library.leftID == nil && library.rightID == nil)
        || (library.index(left: true) != nil && library.index(left: false) != nil
          && library.leftID != library.rightID
          && [library.leftID, library.rightID].contains(library.note.id)),
      Set(library.notes.map(\.id)).count == library.notes.count,
      library.notes.allSatisfy({ (1...6).contains($0.columns.count) && (12...36).contains($0.size) }
      )
    else { throw CocoaError(.fileReadCorruptFile) }
    return library
  }

  func store(_ library: Library) throws {
    try FileManager.default.createDirectory(
      at: directory, withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700])
    try JSONEncoder().encode(library).write(to: archive, options: .atomic)
  }
}

struct MemoFrames {
  let edge: CGRect
  let center: CGRect
  init(screen: CGRect, area: CGRect, dock: CGRect?, left: Bool) {
    let band = area.minY - screen.minY
    let height = min(max(0, band - 1), dock?.height ?? max(0, band - 6))
    let bottom = min(area.minY - 1 - height, max(screen.minY, (dock?.minY ?? screen.minY + 6) - 1))
    let available = dock.map { left ? $0.minX - screen.minX : screen.maxX - $0.maxX }
    let width = max(0, available ?? min(380, screen.width / 3))
    edge = CGRect(
      x: left ? screen.minX : screen.maxX - width, y: bottom, width: width, height: height)
    let w = min(area.width - 48, 2100)
    let h = min(area.height - 48, max(320, w * height / max(1, width)))
    center = CGRect(x: area.midX - w / 2, y: area.midY - h / 2, width: w, height: h)
  }
}
