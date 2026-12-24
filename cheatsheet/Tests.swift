import Cocoa

@main
struct Tests {
    static func main() {
        precondition(GuideModel.usesOnishi("alt-k = 'focus left'"))
        precondition(!GuideModel.usesOnishi("alt-h = 'focus left'"))
        let model = GuideModel()
        model.vimium = VimiumSheet.parse("# sheet: Test\n# a | test\n# | broken")
        precondition(model.rows.count == 9)
        model.move(100)
        precondition(model.selection == 8)
        model.query = "vimium TEST"
        precondition(model.rows.count == 1 && model.selection == 0)
        model.query = "該当なし"
        model.move(1)
        precondition(model.rows.isEmpty && model.selection == 0)
        let sections = Shortcuts.sections(onishi: true)
        precondition(sections[1].items[2].key == "S → k/t/n/s")
        precondition(GuideRow(id: 0, section: "AeroSpace", item: sections[0].items[0], group: 0)
            .matches("ktns フォーカス"))
        print("Guide tests passed")
    }
}
