const fs = require("fs");
const os = require("os");
const path = require("path");
const { MarkdownView } = require("obsidian");
const {
  compositionBeforeInput,
  compositionEdit,
  initialImeState,
  inputSourceForMode,
  needsAbc,
  reduceImeKey,
} = require("./ime-guard");

const ADDON = path.join(os.homedir(), ".config", "keybind2me", "input-source.node");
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

// ノーマル/ビジュアルで入力ソースがかなのままなら、その場で ABC へ戻す。
function resyncAbc(box, why, mode) {
  const before = callInputSource(box, "current");
  if (!needsAbc(mode, before)) return false;
  box.snap = null;
  const after = callInputSource(box, "abc");
  trace("resync " + why + " mode=" + mode + " from=" + before.split("\t")[0] + " to=" + after.split("\t")[0]);
  return true;
}

function editorFocused(view) {
  if (typeof document === "undefined" || !document.hasFocus()) return false;
  return isEditorTarget(view, document.activeElement);
}

// 外からの入力ソース変更やフォーカス移動のあと、編集画面にフォーカスがあれば ABC に揃える。
function resyncActive(plugin, box, why) {
  if (!vimOn(plugin)) return;
  const view = activeEdit(plugin);
  if (!view || !editorFocused(view)) return;
  const mode = vimModeOf(adapterOf(view));
  if (!mode) return;
  resyncAbc(box, why, mode);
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
  if (result.action === "resync") resyncAbc(box, "composing-key", mode);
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
      api.watch(() => resyncActive(plugin, box, "source-changed"));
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
