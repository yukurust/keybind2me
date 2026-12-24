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
    let parsed = Guide.vimium("# sheet: タブ\n# gt | 次へ\nmap unrelated command")
    precondition(parsed == "タブ\ngt    次へ")
    precondition(Guide.builtins(home: directory).count == 5)
    try "alt-k = 'focus left'".write(
      to: directory.appendingPathComponent(".aerospace.toml"), atomically: true, encoding: .utf8)
    precondition(Guide.builtins(home: directory)[0].body.contains("k t n s"))
    print("DockMemo and guide tests passed")
  }
}
