import CoreGraphics
import Foundation

@main struct Tests {
  static func main() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
      "DockMemo-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let memo = Memo(directory: directory)
    let empty = try memo.read()
    precondition(empty.isEmpty)
    for sample in ["確認用メモ 📝\n git status\n", "次のコマンド\nls -la", ""] {
      try memo.write(sample)
      let restored = try Memo(directory: directory).read()
      precondition(restored == sample)
    }
    try Data([0xff]).write(to: memo.file)
    do {
      _ = try memo.read()
      fatalError("Invalid data")
    } catch {}
    do {
      _ = try memo.load()
      fatalError("Invalid legacy file must prevent migration")
    } catch {}
    precondition(!FileManager.default.fileExists(atPath: memo.archive.path))
    try memo.write("旧メモ 📝")
    var book = try memo.load()
    precondition(book.note.columns == ["旧メモ 📝"])
    book.note.columns.append("第二列")
    book.note.columns.swapAt(0, 1)
    book.note.size = 23
    book.note.ink = .forest
    let area = CGRect(x: -1600, y: 90, width: 1440, height: 880)
    for placement in Placement.allCases {
      book.note.placement = placement
      try memo.store(book)
      let restored = try memo.load()
      precondition(restored == book)
      let frames = placement.frames(in: area, count: 2)
      precondition(frames[0].maxX < frames[1].minX)
      precondition(frames[0].width == frames[1].width)
      let left = frames[0].minX - area.minX
      let right = area.maxX - frames[1].maxX
      switch placement {
      case .left: precondition(left == 0 && right > 0)
      case .center: precondition(abs(left - right) < 0.001)
      case .right: precondition(left > 0 && abs(right) < 0.001)
      case .fill: precondition(left == 0 && abs(right) < 0.001)
      }
    }
    let old = book.note
    book.create()
    book.note.columns = ["新しい内容"]
    try memo.store(book)
    book = try memo.load()
    precondition(book.note.columns == ["新しい内容"])
    book.active = 1
    try memo.store(book)
    let restored = try memo.load()
    let original = try memo.read()
    precondition(restored.note == old && original == "旧メモ 📝")
    book.prepareSides(preferLeft: true)
    let first = book.leftID
    let second = book.rightID
    book.create()
    book.assign(0, left: false)
    precondition(book.leftID == first && book.rightID != second)
    book.assign(0, left: true)
    try memo.store(book)
    let dual = try memo.load()
    precondition(dual.rightID == first && dual.leftID == dual.note.id && dual == book)
    let screen = CGRect(x: -2294, y: 0, width: 2294, height: 1490)
    let visible = CGRect(x: -2294, y: 77, width: 2294, height: 1364)
    for left in [true, false] {
      let f = MemoFrames(screen: screen, area: visible, dock: nil, left: left)
      precondition(f.edge == CGRect(x: left ? -2294 : -380, y: 5, width: 380, height: 71))
      precondition(f.center.midX == visible.midX && f.center.midY == visible.midY)
      let dock = CGRect(x: -2000, y: 4, width: 1700, height: 70)
      let measured = MemoFrames(screen: screen, area: visible, dock: dock, left: left)
      precondition(!measured.edge.intersects(dock) && measured.edge.maxY < visible.minY)
    }
    book.version = 99
    for bad in [Data([0xff]), try JSONEncoder().encode(book)] {
      try bad.write(to: memo.archive)
      do {
        _ = try memo.load()
        fatalError("Unknown or corrupt archive")
      } catch {}
      let preserved = try Data(contentsOf: memo.archive)
      precondition(preserved == bad)
    }
    let parsed = Guide.vimium("# sheet: タブ\n# gt | 次へ\nmap unrelated command")
    precondition(parsed == "タブ\ngt    次へ")
    precondition(Guide.builtins(home: directory).count == 5)
    try "alt-k = 'focus left'".write(
      to: directory.appendingPathComponent(".aerospace.toml"), atomically: true, encoding: .utf8)
    precondition(Guide.builtins(home: directory)[0].body.contains("k t n s"))
    print("DockMemo and guide tests passed")
  }
}
