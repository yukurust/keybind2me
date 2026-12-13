// フォーカスが document.body に落ちたとき、アクティブリーフへ戻すかどうかと、
// どの要素に戻すかを決める。DOM や Obsidian には触らない。

// activeKind: "body" | "typing" | "other"
//   body   : document.activeElement が body / html / null
//   typing : input / textarea / select / contenteditable に載っている
//   other  : それ以外の要素に載っている（リーフ内など）
function activeKindOf(info) {
  if (!info || !info.exists || info.isRoot) return "body";
  if (info.isTyping) return "typing";
  return "other";
}

// state:
//   hasFocus   : document.hasFocus()
//   activeKind : activeKindOf の結果
//   overlay    : モーダル・設定・コマンドパレット・プロンプト・メニューが開いているか
//   popout     : アクティブリーフがポップアウトウィンドウにあるか
//   composing  : IME 変換中か
//   mouseDown  : マウスボタンが押されている間か
//   hasLeaf    : 戻し先のリーフがあるか
function decideRefocus(state) {
  const s = state || {};
  if (s.activeKind === "other") return { action: "none", reason: "focused" };
  if (s.activeKind === "typing") return { action: "skip", reason: "typing" };
  if (!s.hasFocus) return { action: "skip", reason: "window-inactive" };
  if (s.composing) return { action: "skip", reason: "composing" };
  if (s.overlay) return { action: "skip", reason: "overlay" };
  if (s.popout) return { action: "skip", reason: "popout" };
  if (s.mouseDown) return { action: "skip", reason: "mouse-down" };
  if (!s.hasLeaf) return { action: "skip", reason: "no-leaf" };
  return { action: "refocus", reason: "body" };
}

function isTerminalType(viewType) {
  return String(viewType || "").toLowerCase().includes("terminal");
}

// info:
//   viewType     : view.getViewType()
//   isMarkdown   : MarkdownView か
//   mode         : "source" | "preview" など（Markdown のとき）
//   hasEditor    : view.editor がある
//   hasXterm     : containerEl に .xterm-helper-textarea がある
//   hasPreviewEl : containerEl に .markdown-reading-view がある
// 戻り値: "editor" | "preview" | "terminal" | "container"
function pickFocusTarget(info) {
  const i = info || {};
  if (i.hasXterm) return "terminal";
  if (i.isMarkdown) {
    if (i.mode === "preview") return i.hasPreviewEl ? "preview" : "container";
    return i.hasEditor ? "editor" : "container";
  }
  return "container";
}

function clean(value) {
  const text = String(value === undefined || value === null || value === "" ? "-" : value);
  return text.replace(/\s+/g, "_");
}

function formatRefocus(why, from, to, leaf) {
  return `refocus why=${clean(why)} from=${clean(from)} to=${clean(to)} leaf=${clean(leaf)}`;
}

function formatSkip(why, reason) {
  return `skip why=${clean(why)} reason=${clean(reason)}`;
}

// 同じ行が短時間に続くときは書かない。
function shouldLog(last, line, now, windowMs) {
  if (!last) return true;
  return !(last.line === line && now - last.at < (windowMs === undefined ? 500 : windowMs));
}

module.exports = {
  activeKindOf,
  decideRefocus,
  isTerminalType,
  pickFocusTarget,
  formatRefocus,
  formatSkip,
  shouldLog,
};
