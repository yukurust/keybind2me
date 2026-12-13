const childProcess = require("child_process");
const fs = require("fs");
const os = require("os");
const path = require("path");
const { MarkdownView } = require("obsidian");
const {
  compositionBeforeInput,
  compositionEdit,
  dispatchSyntheticKey,
  initialImeState,
  isComposingEvent,
  isSyntheticKey,
  inputSourceForMode,
  needsAbc,
  reduceImeKey,
  sourceId,
} = require("./ime-guard");

const ADDON = path.join(os.homedir(), ".config", "keybind2me", "input-source.node");
const CLI = path.join(os.homedir(), ".config", "keybind2me", "input-source");
const TRACE = path.join(os.homedir(), ".config", "keybind2me", "ime-trace.log");

function trace(message) {
  try {
    fs.mkdirSync(path.dirname(TRACE), { recursive: true });
    fs.appendFileSync(TRACE, new Date().toISOString() + " " + message + "\n");
  } catch (err) {
    /* 追跡は本処理を止めない */
  }
}

function watchKey(evt) {
  return Boolean(evt && (evt.code === "KeyJ" || evt.isComposing || evt.keyCode === 229));
}

function loadInputSource(box) {
  if (box.loaded) return box.api;
  box.loaded = true;
  if (!fs.existsSync(ADDON)) {
    console.error("keybind2me input-source がありません: " + ADDON);
    box.api = null;
    trace("dlopen missing " + ADDON);
    return null;
  }
  try {
    const mod = { exports: {} };
    process.dlopen(mod, ADDON);
    box.api = mod.exports;
    trace("dlopen ok " + (typeof box.api.current === "function" ? box.api.current() : "no-current"));
  } catch (err) {
    console.error("keybind2me input-source", err);
    box.api = null;
    trace("dlopen fail " + (err && err.message ? err.message : err));
  }
  return box.api;
}

function callInputSource(box, name) {
  const api = loadInputSource(box);
  if (!api || typeof api[name] !== "function") return "";
  try {
    return api[name]() || "";
  } catch (err) {
    console.error("keybind2me input-source", name, err && err.message ? err.message : err);
    return "";
  }
}

function vimOn(plugin) {
  return typeof plugin.app.isVimEnabled !== "function" || plugin.app.isVimEnabled();
}

function activeEdit(plugin) {
  const view = plugin.app.workspace.getActiveViewOfType(MarkdownView);
  if (!view || view.getMode() === "preview") return null;
  return view;
}

function adapterOf(view) {
  const editor = view && view.editMode && view.editMode.editor;
  return (editor && editor.cm && editor.cm.cm) || null;
}

function vimModeOf(cm) {
  const vim = cm && cm.state && cm.state.vim;
  if (!vim) return "";
  const named = typeof vim.mode === "string" ? vim.mode : "";
  if (named === "replace") return "replace";
  if (named.startsWith("visual") || vim.visualMode) return "visual";
  if (vim.insertMode || named === "insert") return "insert";
  return "normal";
}

function isEditorTarget(view, target) {
  let el = target;
  if (!el) return false;
  if (el.nodeType === 3) el = el.parentElement;
  if (!el || typeof el.closest !== "function") return false;
  if (el.closest("input, textarea, select")) return false;
  const editor = view.containerEl && view.containerEl.querySelector(".cm-editor");
  return Boolean(editor && editor.contains(el));
}

function snapshot(view) {
  const editor = view.editor;
  if (!editor || typeof editor.getValue !== "function" || typeof editor.getCursor !== "function") return null;
  return { value: editor.getValue(), cursor: editor.getCursor() };
}

function undoComposition(editor, snap) {
  if (!editor || !snap || typeof editor.getValue !== "function") return;
  const edit = compositionEdit(snap.value, editor.getValue());
  if (!edit || typeof editor.replaceRange !== "function") return;
  editor.replaceRange(edit.text, edit.from, edit.to);
  if (snap.cursor && typeof editor.setCursor === "function") editor.setCursor(snap.cursor);
}

function leaveInsert(view) {
  const cm = adapterOf(view);
  const vim = window.CodeMirrorAdapter && window.CodeMirrorAdapter.Vim;
  if (view.editor && typeof view.editor.focus === "function") view.editor.focus();
  if (!cm || !vim) return;
  if (typeof vim.handleKey === "function") vim.handleKey(cm, "<Esc>", "mapping");
  const still = cm.state && cm.state.vim && cm.state.vim.insertMode;
  if (still && typeof vim.exitInsertMode === "function") vim.exitInsertMode(cm, false);
}

function applyInputSource(box, mode) {
  const which = inputSourceForMode(mode);
  if (which === "abc") {
    box.snap = null;
    const now = callInputSource(box, "abc");
    if (now && now.indexOf("\tascii") === -1 && !box.warnedAbc) {
      box.warnedAbc = true;
      console.error("keybind2me input-source が ABC のままになりません: " + now);
    }
  } else if (which === "kana") {
    callInputSource(box, "restore");
  }
}

// いまの入力ソースを返す。Obsidian のプロセス内の TISCopyCurrentKeyboardInputSource は、
// 外からの切替(かなキーなど)を拾わず古い値を返し続けることがある。
// そのため別プロセスの input-source current で毎回読み直し、読めないときだけ in-process の値を使う。
function freshCurrent(box) {
  try {
    if (fs.existsSync(CLI)) {
      const out = childProcess.execFileSync(CLI, ["current"], { timeout: 500, encoding: "utf8" }).trim();
      if (out) {
        box.lastSource = out;
        return { value: out, via: "cli" };
      }
    }
  } catch (err) {
    /* 下の in-process 値へ */
  }
  const cached = callInputSource(box, "current");
  if (cached) box.lastSource = cached;
  return { value: cached, via: "cache" };
}

function describeSource(cur) {
  return (sourceId(cur.value) || "unknown") + "(" + cur.via + ")";
}

// ノーマル/ビジュアルで入力ソースがかなのままなら、その場で ABC へ戻す。
// force は、キーが IME に吸われたと分かっているとき。現在値が ABC と言っていても切り替える。
// 判断の根拠は毎回 trace に残す。
function resyncAbc(box, why, mode, opts) {
  const force = Boolean(opts && opts.force);
  const before = (opts && opts.before) || freshCurrent(box);
  const wanted = needsAbc(mode, before.value);
  if (!wanted && !force) {
    let reason = "no-need";
    if (inputSourceForMode(mode) !== "abc") reason = "mode-not-command";
    else if (!before.value) reason = "source-unknown";
    else reason = "already-ascii";
    trace("resync skip " + why + " mode=" + mode + " before=" + describeSource(before) + " reason=" + reason);
    return false;
  }
  box.snap = null;
  callInputSource(box, "abc");
  let after = freshCurrent(box);
  let kicked = false;
  if (needsAbc(mode, after.value)) {
    // 切替が効いていない。一度かなへ戻してから ABC を選び直す。
    kicked = true;
    callInputSource(box, "restore");
    callInputSource(box, "abc");
    after = freshCurrent(box);
  }
  trace(
    "resync " + why + " mode=" + mode + " forced=" + force + " kicked=" + kicked +
      " from=" + describeSource(before) + " to=" + describeSource(after)
  );
  if (needsAbc(mode, after.value)) trace("resync abc-failed " + why + " source=" + describeSource(after));
  return true;
}

function editorFocused(view) {
  if (typeof document === "undefined" || !document.hasFocus()) return false;
  return isEditorTarget(view, document.activeElement);
}

// 外からの入力ソース変更やフォーカス移動のあと、編集画面にフォーカスがあれば ABC に揃える。
function resyncActive(plugin, box, why, before) {
  if (!vimOn(plugin)) return;
  const view = activeEdit(plugin);
  if (!view) {
    trace("resync skip " + why + " reason=no-edit");
    return;
  }
  if (!editorFocused(view)) {
    trace("resync skip " + why + " reason=editor-not-focused");
    return;
  }
  const mode = vimModeOf(adapterOf(view));
  if (!mode) {
    trace("resync skip " + why + " reason=no-mode");
    return;
  }
  resyncAbc(box, why, mode, { before: before });
}

function onSourceEvent(plugin, box) {
  box.watchEvents += 1;
  if (box.watchTimer) return;
  box.watchTimer = window.setTimeout(() => {
    box.watchTimer = null;
    const events = box.watchEvents;
    box.watchEvents = 0;
    const prev = box.lastSource;
    const cur = freshCurrent(box);
    trace("watch changed from=" + (sourceId(prev) || "unknown") + " to=" + describeSource(cur) + " events=" + events);
    resyncActive(plugin, box, "source-changed", cur);
  }, 30);
}

function runUndo(view, snap) {
  try {
    undoComposition(view.editor, snap);
  } catch (err) {
    console.error("keybind2me ime restore", err);
  }
}

function flushCleanup(box) {
  const pending = box.cleanup;
  box.cleanup = null;
  if (pending) runUndo(pending.view, pending.snap);
}

// IME に吸われたキーは、コマンドとして Vim へ合成して渡す。切替の成否には頼らない。
// 吸われたキーが未確定文字(「い」など)としてノートに入った場合は、コマンドの結果を基準に戻す。
function handleImeCommandKey(plugin, box, view, evt, mode) {
  flushCleanup(box);
  const sent = dispatchSyntheticKey(evt.target, evt, window.KeyboardEvent);
  const after = vimModeOf(adapterOf(view)) || mode;
  trace(
    "synth code=" + evt.code + " key=" + (sent ? JSON.stringify(sent.key) : "none") +
      " handled=" + Boolean(sent && sent.handled) + " mode=" + mode + "->" + after
  );
  const snap = snapshot(view);
  const token = { view: view, snap: snap };
  box.cleanup = token;
  const undo = () => {
    if (box.cleanup === token) runUndo(view, snap);
  };
  const content = view.containerEl && view.containerEl.querySelector(".cm-content");
  if (content && typeof content.addEventListener === "function") {
    const onEnd = () => {
      content.removeEventListener("compositionend", onEnd, true);
      window.setTimeout(undo, 0);
    };
    content.addEventListener("compositionend", onEnd, true);
    window.setTimeout(() => content.removeEventListener("compositionend", onEnd, true), 400);
  }
  if (inputSourceForMode(after) === "abc") {
    resyncAbc(box, "composing-key", after, { force: true });
    window.setTimeout(undo, 0);
    window.setTimeout(undo, 50);
    window.setTimeout(() => {
      undo();
      if (box.cleanup === token) box.cleanup = null;
    }, 150);
    return;
  }
  // i などでインサートに入った。吸われたかなの未確定文字を捨てるため、ABC を挟んでからかなへ戻す。
  callInputSource(box, "abc");
  window.setTimeout(undo, 0);
  window.setTimeout(() => {
    undo();
    if (box.cleanup === token) box.cleanup = null;
    const nowMode = vimModeOf(adapterOf(view));
    trace("synth restore mode=" + nowMode);
    if (inputSourceForMode(nowMode) === "kana") callInputSource(box, "restore");
  }, 40);
}

function cancelAndLeave(plugin, box, view, snap) {
  const editor = view.editor;
  const content = view.containerEl && view.containerEl.querySelector(".cm-content");
  let left = false;
  const finish = () => {
    try {
      undoComposition(editor, snap);
    } catch (err) {
      console.error("keybind2me ime restore", err);
    }
    if (left) return;
    left = true;
    try {
      leaveInsert(view);
    } catch (err) {
      console.error("keybind2me ime leave", err);
    }
    if (typeof plugin.updateModeBadge === "function") plugin.updateModeBadge();
  };
  if (content && typeof content.addEventListener === "function") {
    const onEnd = () => {
      content.removeEventListener("compositionend", onEnd, true);
      window.setTimeout(finish, 0);
    };
    content.addEventListener("compositionend", onEnd, true);
    window.setTimeout(() => content.removeEventListener("compositionend", onEnd, true), 300);
  }
  // 変換中の jj は IME が先に j を取る。このプロセスで ABC にすると未確定の「じ」「っ」が落ちる。
  callInputSource(box, "abc");
  try {
    undoComposition(editor, snap);
  } catch (err) {
    console.error("keybind2me ime restore", err);
  }
  window.setTimeout(finish, 0);
  window.setTimeout(finish, 50);
}

function handleKey(plugin, box, evt) {
  if (isSyntheticKey(evt)) return;
  const watch = watchKey(evt);
  if (!vimOn(plugin)) {
    if (watch) trace("key skip vim-off");
    return;
  }
  const view = activeEdit(plugin);
  if (!view || !isEditorTarget(view, evt.target)) {
    if (watch) trace("key skip target");
    return;
  }
  const mode = vimModeOf(adapterOf(view));
  if (!mode) {
    if (watch) trace("key skip no-mode");
    return;
  }
  const result = reduceImeKey(box.state, {
    code: evt.code,
    keyCode: evt.keyCode,
    isComposing: evt.isComposing,
    repeat: evt.repeat,
    metaKey: evt.metaKey,
    ctrlKey: evt.ctrlKey,
    altKey: evt.altKey,
    shiftKey: evt.shiftKey,
    vimMode: mode,
    now: Date.now(),
  });
  box.state = result.state;
  if (watch) {
    trace(
      "key code=" +
        evt.code +
        " keyCode=" +
        evt.keyCode +
        " composing=" +
        Boolean(evt.isComposing) +
        " mode=" +
        mode +
        " action=" +
        result.action
    );
  }
  if (result.action === "resync") {
    evt.preventDefault();
    evt.stopPropagation();
    handleImeCommandKey(plugin, box, view, evt, mode);
    return;
  }
  if (box.cleanup && !isComposingEvent(evt)) box.cleanup = null;
  if (result.action === "arm" && result.state.jCount === 1) box.snap = snapshot(view);
  if (result.action === "pass" && result.state.jCount === 0) box.snap = null;
  if (result.consume) {
    evt.preventDefault();
    evt.stopPropagation();
  }
  if (result.action === "leave") {
    const snap = box.snap;
    box.snap = null;
    cancelAndLeave(plugin, box, view, snap);
  }
}

function handleBefore(plugin, evt) {
  if (!vimOn(plugin)) return;
  const view = activeEdit(plugin);
  if (!view || !isEditorTarget(view, evt.target)) return;
  if (!compositionBeforeInput(evt)) return;
  if (inputSourceForMode(vimModeOf(adapterOf(view))) !== "abc") return;
  evt.preventDefault();
  evt.stopPropagation();
}

function bindMode(plugin, box, cm) {
  if (!cm || typeof cm.on !== "function" || typeof cm.off !== "function" || box.bound.has(cm)) return;
  const handler = (event) => {
    if (adapterOf(activeEdit(plugin)) !== cm) return;
    const mode = event && typeof event.mode === "string" ? event.mode : vimModeOf(cm);
    trace("vim-mode-change " + mode);
    applyInputSource(box, mode);
  };
  cm.on("vim-mode-change", handler);
  trace("bind vim-mode-change");
  box.bound.add(cm);
  plugin.register(() => {
    try {
      cm.off("vim-mode-change", handler);
    } catch (err) {
      /* エディタが先に破棄されている */
    }
  });
}

function syncActive(plugin, box) {
  if (!vimOn(plugin)) {
    trace("sync skip vim-off");
    return;
  }
  const view = activeEdit(plugin);
  if (!view) {
    trace("sync skip no-edit");
    return;
  }
  const cm = adapterOf(view);
  if (!cm) {
    trace("sync skip no-cm");
    return;
  }
  bindMode(plugin, box, cm);
  const mode = vimModeOf(cm);
  trace("sync mode " + (mode || "empty"));
  if (mode) applyInputSource(box, mode);
}

function attachIme(plugin) {
  trace("attach");
  const box = {
    state: initialImeState(),
    snap: null,
    bound: new WeakSet(),
    loaded: false,
    api: null,
    warnedAbc: false,
    lastSource: "",
    watchEvents: 0,
    watchTimer: null,
    cleanup: null,
  };
  const onKeydown = (evt) => handleKey(plugin, box, evt);
  const onBefore = (evt) => handleBefore(plugin, evt);
  window.addEventListener("keydown", onKeydown, true);
  window.addEventListener("beforeinput", onBefore, true);
  plugin.register(() => window.removeEventListener("keydown", onKeydown, true));
  plugin.register(() => window.removeEventListener("beforeinput", onBefore, true));
  const api = loadInputSource(box);
  if (api && typeof api.watch === "function") {
    try {
      api.watch(() => onSourceEvent(plugin, box));
      trace("watch input source");
      plugin.register(() => {
        try {
          api.unwatch();
        } catch (err) {
          /* 解除済み */
        }
      });
    } catch (err) {
      trace("watch fail " + (err && err.message ? err.message : err));
    }
  }
  const onFocus = () => resyncActive(plugin, box, "focus");
  window.addEventListener("focusin", onFocus, true);
  window.addEventListener("focus", onFocus, true);
  plugin.register(() => window.removeEventListener("focusin", onFocus, true));
  plugin.register(() => window.removeEventListener("focus", onFocus, true));
  const sync = () => {
    syncActive(plugin, box);
    window.setTimeout(() => resyncActive(plugin, box, "leaf-change"), 100);
  };
  plugin.registerEvent(plugin.app.workspace.on("active-leaf-change", sync));
  plugin.registerEvent(plugin.app.workspace.on("file-open", sync));
  plugin.app.workspace.onLayoutReady(() => {
    sync();
    window.setTimeout(sync, 300);
  });
}

module.exports = { attachIme: attachIme };
