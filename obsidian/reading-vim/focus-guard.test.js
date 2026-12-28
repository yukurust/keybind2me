const assert = require("assert");
const fs = require("fs");
const path = require("path");
const guard = require("./focus-guard");

function state(partial) {
  return Object.assign(
    {
      hasFocus: true,
      activeKind: "body",
      overlay: false,
      popout: false,
      composing: false,
      mouseDown: false,
      hasLeaf: true,
    },
    partial
  );
}

// activeKindOf
assert.strictEqual(guard.activeKindOf({ exists: false }), "body");
assert.strictEqual(guard.activeKindOf(null), "body");
assert.strictEqual(guard.activeKindOf({ exists: true, isRoot: true }), "body");
assert.strictEqual(guard.activeKindOf({ exists: true, isRoot: false, isTyping: true }), "typing");
assert.strictEqual(guard.activeKindOf({ exists: true, isRoot: false, isTyping: false }), "other");

// 戻す場面
let d = guard.decideRefocus(state());
assert.deepStrictEqual(d, { action: "refocus", reason: "body" });

// すでにどこかへ載っているなら何もしない
d = guard.decideRefocus(state({ activeKind: "other" }));
assert.strictEqual(d.action, "none");

// 入力中は奪わない
d = guard.decideRefocus(state({ activeKind: "typing" }));
assert.deepStrictEqual(d, { action: "skip", reason: "typing" });

// ウィンドウが非アクティブ
d = guard.decideRefocus(state({ hasFocus: false }));
assert.deepStrictEqual(d, { action: "skip", reason: "window-inactive" });

// IME 変換中
d = guard.decideRefocus(state({ composing: true }));
assert.deepStrictEqual(d, { action: "skip", reason: "composing" });

// モーダル・設定・コマンドパレット・メニュー
d = guard.decideRefocus(state({ overlay: true }));
assert.deepStrictEqual(d, { action: "skip", reason: "overlay" });

// ポップアウト
d = guard.decideRefocus(state({ popout: true }));
assert.deepStrictEqual(d, { action: "skip", reason: "popout" });

// ドラッグ中
d = guard.decideRefocus(state({ mouseDown: true }));
assert.deepStrictEqual(d, { action: "skip", reason: "mouse-down" });

// 戻し先が無い
d = guard.decideRefocus(state({ hasLeaf: false }));
assert.deepStrictEqual(d, { action: "skip", reason: "no-leaf" });

// 入力中はウィンドウ非アクティブより優先して理由を返す（奪わないことが目的）
d = guard.decideRefocus(state({ activeKind: "typing", hasFocus: false }));
assert.strictEqual(d.action, "skip");

// フォーカス先
const md = { isMarkdown: true, hasEditor: true, hasPreviewEl: true };
assert.strictEqual(guard.pickFocusTarget(Object.assign({}, md, { mode: "source" })), "editor");
assert.strictEqual(guard.pickFocusTarget(Object.assign({}, md, { mode: "preview" })), "preview");
assert.strictEqual(
  guard.pickFocusTarget({ isMarkdown: true, mode: "preview", hasEditor: true, hasPreviewEl: false }),
  "container"
);
assert.strictEqual(
  guard.pickFocusTarget({ isMarkdown: true, mode: "source", hasEditor: false, hasPreviewEl: true }),
  "container"
);
assert.strictEqual(guard.pickFocusTarget({ isMarkdown: false, hasXterm: true, viewType: "terminal:terminal" }), "terminal");
for (const viewType of ["canvas", "graph", "pdf", "image", "empty", "hearth-home-view"]) {
  assert.strictEqual(guard.pickFocusTarget({ viewType, isMarkdown: false }), "container", viewType);
}
assert.strictEqual(guard.pickFocusTarget(null), "container");
assert.strictEqual(guard.pickFocusTarget({}), "container");

assert.strictEqual(guard.isTerminalType("terminal:terminal"), true);
assert.strictEqual(guard.isTerminalType("Terminal"), true);
assert.strictEqual(guard.isTerminalType("canvas"), false);
assert.strictEqual(guard.isTerminalType(undefined), false);

// トレース行
assert.strictEqual(
  guard.formatRefocus("layout-change", "body", "div.view-content", "canvas"),
  "refocus why=layout-change from=body to=div.view-content leaf=canvas"
);
assert.strictEqual(
  guard.formatRefocus("focusout", "", null, "a b"),
  "refocus why=focusout from=- to=- leaf=a_b"
);
assert.strictEqual(guard.formatSkip("focusout", "overlay"), "skip why=focusout reason=overlay");

// 重複ログの抑制
assert.strictEqual(guard.shouldLog(null, "x", 0), true);
assert.strictEqual(guard.shouldLog({ line: "x", at: 0 }, "x", 100), false);
assert.strictEqual(guard.shouldLog({ line: "x", at: 0 }, "x", 600), true);
assert.strictEqual(guard.shouldLog({ line: "x", at: 0 }, "y", 100), true);

// main.js が focus-guard を読み込み、focus-trace.log に書く
const main = fs.readFileSync(path.join(__dirname, "main.js"), "utf8");
assert.ok(main.includes("focus-guard.js"));
assert.ok(main.includes("focus-trace.log"));
assert.ok(!/focus[^\n]*ime-trace\.log/.test(main));

console.log("focus-guard ok");
