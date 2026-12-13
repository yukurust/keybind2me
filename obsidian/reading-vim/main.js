const { MarkdownView, Plugin } = require("obsidian");

// Obsidian は main.js を eval する。その require は "./ime" を解決できない。
function loadLocal(nodeRequire, file, cache) {
  const path = nodeRequire("path");
  const fs = nodeRequire("fs");
  const resolved = path.resolve(file);
  if (cache.has(resolved)) return cache.get(resolved).exports;
  const source = fs.readFileSync(resolved, "utf8");
  const module = { exports: {} };
  cache.set(resolved, module);
  const dir = path.dirname(resolved);
  const localRequire = (id) => {
    if (id === "." || id.startsWith("./") || id.startsWith("../")) {
      let next = path.resolve(dir, id);
      if (!next.endsWith(".js")) next += ".js";
      return loadLocal(nodeRequire, next, cache);
    }
    return nodeRequire(id);
  };
  const vm = nodeRequire("vm");
  const fn = vm.runInThisContext(
    "(function (require, module, exports) {\n" + source + "\n})",
    { filename: resolved }
  );
  fn(localRequire, module, module.exports);
  return module.exports;
}

function pluginFile(plugin, name) {
  const path = require("path");
  const adapter = plugin.app.vault.adapter;
  const base = typeof adapter.getBasePath === "function" ? adapter.getBasePath() : adapter.basePath;
  return path.join(base, plugin.manifest.dir, name);
}

function traceLoad(message) {
  try {
    const fs = require("fs");
    const os = require("os");
    const path = require("path");
    const file = path.join(os.homedir(), ".config", "keybind2me", "ime-trace.log");
    fs.mkdirSync(path.dirname(file), { recursive: true });
    fs.appendFileSync(file, new Date().toISOString() + " " + message + "\n");
  } catch (err) {
    /* 追跡は本処理を止めない */
  }
}

const CHORD_MS = 1000;

function typingTarget(target) {
  if (!(target instanceof HTMLElement)) return false;
  return Boolean(
    target.closest("input, textarea, select, [contenteditable='true']")
  );
}

function scrollBy(el, top, left) {
  el?.scrollBy({ top, left });
}

function scrollPage(el, direction) {
  if (!el) return;
  el.scrollBy({ top: el.clientHeight * direction });
}

function scrollEdge(el, top) {
  el?.scrollTo({ top });
}

const ReadingVimPlugin = class extends Plugin {
  onload() {
    this.chord = "";
    this.mode = "";
    this.timer = null;
    this.setupModeBadge();
    const onKeydown = (evt) => {
      this.onKeydown(evt);
      window.requestAnimationFrame(() => this.updateModeBadge());
    };
    const onRefreshBadge = () => window.requestAnimationFrame(() => this.updateModeBadge());
    window.addEventListener("keydown", onKeydown, true);
    window.addEventListener("keyup", onRefreshBadge, true);
    window.addEventListener("click", onRefreshBadge, true);
    this.register(() => window.removeEventListener("keydown", onKeydown, true));
    this.register(() => window.removeEventListener("keyup", onRefreshBadge, true));
    this.register(() => window.removeEventListener("click", onRefreshBadge, true));
    this.setupFocusGuardian();
    this.registerEvent(
      this.app.workspace.on("active-leaf-change", (leaf) => {
        this.updateModeBadge();
        this.scheduleFocusCheck("active-leaf-change");
        if (!leaf?.view) return;
        window.setTimeout(() => {
          if (this.app.workspace.activeLeaf !== leaf) return;
          if (this.overlayOpen()) return;
          const active = document.activeElement;
          if (active instanceof Node && leaf.view.containerEl?.contains(active)) return;
          this.focusLeaf(leaf);
        }, 0);
      })
    );
    this.app.workspace.onLayoutReady(() => {
      const focusInitial = () => {
        const active = document.activeElement;
        if (active instanceof Element && active.closest(".modal-container")) return;
        const leaf = this.pickMainLeaf();
        if (!leaf) return;
        if (active instanceof Node && leaf.view?.containerEl?.contains(active)) return;
        this.app.workspace.setActiveLeaf(leaf, { focus: true });
        this.focusLeaf(leaf);
      };
      focusInitial();
      window.setTimeout(focusInitial, 150);
    });
    for (const [id, direction] of [
      ["focus-left", "left"],
      ["focus-down", "bottom"],
      ["focus-up", "top"],
      ["focus-right", "right"],
    ]) {
      this.addCommand({
        id,
        name: `Focus pane ${direction}`,
        callback: () => this.focusDirection(direction),
      });
    }
    try {
      traceLoad("onload ime");
      const ime = loadLocal(require, pluginFile(this, "ime.js"), new Map());
      ime.attachIme(this);
      traceLoad("onload ime ok");
    } catch (err) {
      traceLoad("onload ime fail " + (err && err.message ? err.message : err));
      console.error("keybind2me ime", err);
    }
  }

  // ---- focus guardian: フォーカスが body に落ちたらアクティブリーフへ戻す ----

  setupFocusGuardian() {
    this.focusGuard = null;
    this.focusLast = null;
    this.focusTimers = new Set();
    this.composing = false;
    this.mouseDown = false;
    try {
      this.focusGuard = loadLocal(require, pluginFile(this, "focus-guard.js"), new Map());
    } catch (err) {
      this.traceFocus("load-fail " + (err && err.message ? err.message : err));
      console.error("keybind2me focus-guard", err);
      return;
    }
    const on = (target, type, handler) => {
      target.addEventListener(type, handler, true);
      this.register(() => target.removeEventListener(type, handler, true));
    };
    on(document, "focusout", (evt) => {
      if (evt.relatedTarget) return;
      this.scheduleFocusCheck("focusout");
    });
    on(window, "focus", () => this.scheduleFocusCheck("window-focus"));
    on(window, "blur", () => {
      this.mouseDown = false;
      this.composing = false;
    });
    on(window, "mousedown", () => {
      this.mouseDown = true;
    });
    on(window, "mouseup", () => {
      this.mouseDown = false;
      this.scheduleFocusCheck("mouseup");
    });
    on(window, "compositionstart", () => {
      this.composing = true;
    });
    on(window, "compositionend", () => {
      this.composing = false;
      this.scheduleFocusCheck("compositionend");
    });
    this.registerEvent(
      this.app.workspace.on("layout-change", () => this.scheduleFocusCheck("layout-change"))
    );
    this.register(() => {
      for (const timer of this.focusTimers) window.clearTimeout(timer);
      this.focusTimers.clear();
    });
  }

  traceFocus(message) {
    try {
      const fs = require("fs");
      const os = require("os");
      const path = require("path");
      const now = Date.now();
      if (this.focusGuard && !this.focusGuard.shouldLog(this.focusLast, message, now)) return;
      this.focusLast = { line: message, at: now };
      const file = path.join(os.homedir(), ".config", "keybind2me", "focus-trace.log");
      fs.mkdirSync(path.dirname(file), { recursive: true });
      fs.appendFileSync(file, new Date(now).toISOString() + " " + message + "\n");
    } catch (err) {
      /* 追跡は本処理を止めない */
    }
  }

  describeElement(el) {
    if (!(el instanceof Element)) return "-";
    if (el === document.body) return "body";
    const cls = typeof el.className === "string" ? el.className.trim().split(/\s+/)[0] : "";
    return el.tagName.toLowerCase() + (cls ? "." + cls : "");
  }

  overlayOpen() {
    return Boolean(
      document.querySelector(
        ".modal-container, .modal-bg, .prompt, .suggestion-container, .menu"
      )
    );
  }

  activeLeafForGuard() {
    const workspace = this.app.workspace;
    const leaf = workspace.activeLeaf;
    if (leaf?.view?.containerEl) return leaf;
    const recent = workspace.getMostRecentLeaf?.(workspace.rootSplit);
    if (recent?.view?.containerEl) return recent;
    return this.pickMainLeaf();
  }

  scheduleFocusCheck(why) {
    if (!this.focusGuard) return;
    // Obsidian がレイアウト変更の後でフォーカスを動かすことがあるので、二度見る。
    for (const delay of [0, 80]) {
      const timer = window.setTimeout(() => {
        this.focusTimers.delete(timer);
        this.checkFocus(why);
      }, delay);
      this.focusTimers.add(timer);
    }
  }

  checkFocus(why) {
    const guard = this.focusGuard;
    if (!guard) return false;
    const el = document.activeElement;
    const kind = guard.activeKindOf({
      exists: el instanceof Element,
      isRoot: el === document.body || el === document.documentElement,
      isTyping: el instanceof Element && typingTarget(el),
    });
    if (kind === "other") return false;
    const leaf = this.activeLeafForGuard();
    const decision = guard.decideRefocus({
      hasFocus: document.hasFocus(),
      activeKind: kind,
      overlay: this.overlayOpen(),
      popout: Boolean(leaf?.view?.containerEl && leaf.view.containerEl.ownerDocument !== document),
      composing: this.composing,
      mouseDown: this.mouseDown,
      hasLeaf: Boolean(leaf),
    });
    if (decision.action === "none") return false;
    if (decision.action === "skip") {
      if (kind === "body") this.traceFocus(guard.formatSkip(why, decision.reason));
      return false;
    }
    const from = this.describeElement(el);
    if (leaf !== this.app.workspace.activeLeaf) {
      this.app.workspace.setActiveLeaf(leaf, { focus: true });
    }
    const target = this.focusLeaf(leaf);
    this.traceFocus(
      guard.formatRefocus(why, from, this.describeElement(target), leaf.view?.getViewType?.())
    );
    return true;
  }

  setupModeBadge() {
    const style = document.createElement("style");
    style.id = "keybind2me-reading-vim-style";
    style.textContent = `
      .keybind2me-mode-badge {
        position: fixed;
        top: 8px;
        right: 14px;
        z-index: 9999;
        pointer-events: none;
        padding: 3px 10px;
        border-radius: 4px;
        font-family: var(--font-monospace, monospace);
        font-size: 11px;
        font-weight: 700;
        line-height: 1.4;
        letter-spacing: 0.04em;
        box-shadow: 0 2px 8px rgba(0, 0, 0, 0.25);
        transition: background-color 0.1s ease, color 0.1s ease;
      }
      .keybind2me-mode-badge[data-state="leader"] {
        background: #59c7fa;
        color: #111111;
      }
      .keybind2me-mode-badge[data-state="resize"] {
        background: #ae8b2d;
        color: #ffffff;
      }
      .keybind2me-mode-badge[data-state="insert"] {
        background: rgba(168, 195, 115, 0.92);
        color: #111111;
      }
      .keybind2me-mode-badge[data-state="visual"] {
        background: rgba(158, 134, 200, 0.92);
        color: #111111;
      }
      .keybind2me-mode-badge[data-state="normal"] {
        background: rgba(40, 44, 52, 0.78);
        color: #e5e9f0;
        border: 1px solid rgba(255, 255, 255, 0.14);
      }
    `;
    document.head.appendChild(style);
    const badge = document.createElement("div");
    badge.className = "keybind2me-mode-badge";
    document.body.appendChild(badge);
    this.modeBadge = badge;
    this.register(() => {
      badge.remove();
      style.remove();
    });
    this.updateModeBadge();
  }

  detectModeBadge() {
    if (this.chord === "C-q") {
      return { state: "leader", text: "⌃Q COMMAND" };
    }
    if (this.mode === "resize_pane") {
      return { state: "resize", text: "MODE: resize_pane" };
    }
    const view = this.app.workspace.activeLeaf?.view;
    if (!view) return { state: "normal", text: "" };
    if (view instanceof MarkdownView) {
      if (view.getMode() === "preview") {
        return { state: "normal", text: "READING" };
      }
      const vimState = view.editMode?.editor?.cm?.cm?.state?.vim;
      if (vimState?.insertMode) return { state: "insert", text: "INSERT" };
      if (vimState?.visualMode) return { state: "visual", text: "VISUAL" };
      return { state: "normal", text: "NORMAL" };
    }
    const type = String(view.getViewType?.() ?? "");
    if (type === "hearth-home-view") return { state: "normal", text: "HOME" };
    if (type === "pdf") return { state: "normal", text: "PDF" };
    if (type.toLowerCase().includes("terminal")) return { state: "normal", text: "TERMINAL" };
    return { state: "normal", text: type ? type.toUpperCase() : "" };
  }

  updateModeBadge() {
    if (!this.modeBadge) return;
    const { state, text } = this.detectModeBadge();
    if (!text) {
      this.modeBadge.style.display = "none";
      return;
    }
    this.modeBadge.style.display = "";
    this.modeBadge.dataset.state = state;
    this.modeBadge.textContent = text;
  }

  clearChord() {
    this.chord = "";
    if (this.timer) window.clearTimeout(this.timer);
    this.timer = null;
    this.updateModeBadge();
  }

  armChord(chord) {
    this.chord = chord;
    if (this.timer) window.clearTimeout(this.timer);
    this.timer = window.setTimeout(() => this.clearChord(), CHORD_MS);
    this.updateModeBadge();
  }

  enterResizeMode() {
    this.clearChord();
    this.mode = "resize_pane";
    this.updateModeBadge();
  }

  exitResizeMode() {
    this.mode = "";
    this.updateModeBadge();
  }

  resizePane(direction) {
    const leaf = this.app.workspace.activeLeaf;
    if (!leaf) return;
    const wantDir = direction === "left" || direction === "right" ? "vertical" : "horizontal";
    let node = leaf.parent;
    let split = node?.parent;
    while (split && (split.direction !== wantDir || (split.children?.length ?? 0) < 2)) {
      node = split;
      split = node.parent;
    }
    if (!split || !Array.isArray(split.children)) return;
    const idx = split.children.indexOf(node);
    if (idx < 0) return;

    const isLast = idx === split.children.length - 1;
    const siblingIdx = isLast ? idx - 1 : idx + 1;
    const sibling = split.children[siblingIdx];
    if (!sibling || typeof node.setDimension !== "function" || typeof sibling.setDimension !== "function") {
      return;
    }

    const fallback = 100 / split.children.length;
    const curSelf = typeof node.dimension === "number" ? node.dimension : fallback;
    const curSibling = typeof sibling.dimension === "number" ? sibling.dimension : fallback;
    const step = 5;
    const grow = direction === "right" || direction === "down";
    let delta = grow ? step : -step;
    if (isLast) delta = -delta;

    const minDim = 10;
    const total = curSelf + curSibling;
    const nextSelf = Math.min(total - minDim, Math.max(minDim, curSelf + delta));
    const nextSibling = total - nextSelf;
    node.setDimension(nextSelf);
    sibling.setDimension(nextSibling);
    this.app.workspace.requestSaveLayout?.();
    window.dispatchEvent(new Event("resize"));
  }

  surface() {
    const view = this.app.workspace.activeLeaf?.view;
    if (!view) return null;
    if (view instanceof MarkdownView && view.getMode() === "preview") {
      const container = view.previewMode?.containerEl ?? null;
      if (!container) return null;
      const preview = container.querySelector(".markdown-preview-view");
      if (preview && preview.scrollHeight > preview.clientHeight) return preview;
      if (container.scrollHeight > container.clientHeight) return container;
      return preview ?? container;
    }
    if (view.getViewType?.() === "hearth-home-view") {
      const remembered = view.scrollEl;
      if (remembered?.isConnected) return remembered;
      return view.containerEl?.querySelector(".hearth-scroll") ?? view.containerEl ?? null;
    }
    if (view.getViewType?.() === "pdf") {
      const root = view.containerEl;
      if (!root) return null;
      const candidates = [
        root.querySelector(".pdf-viewer-container"),
        root.querySelector(".pdf-container"),
        root,
      ].filter(Boolean);
      return (
        candidates.find((el) => el.scrollHeight > el.clientHeight) ??
        candidates[0] ??
        null
      );
    }
    return null;
  }

  run(id) {
    this.app.commands.executeCommandById(id);
  }

  enterEditInsertMode() {
    this.run("markdown:toggle-preview");
    const tryEnterInsert = (remaining) => {
      const view = this.app.workspace.activeLeaf?.view;
      if (!(view instanceof MarkdownView) || view.getMode() === "preview") {
        if (remaining > 0) window.setTimeout(() => tryEnterInsert(remaining - 1), 16);
        return;
      }
      view.editor?.focus();
      const cmEditor = view.editMode?.editor?.cm?.cm;
      const vim = window.CodeMirrorAdapter?.Vim;
      if (cmEditor && vim) {
        vim.handleKey(cmEditor, "i", "mapping");
      } else if (remaining > 0) {
        window.setTimeout(() => tryEnterInsert(remaining - 1), 16);
      }
    };
    window.setTimeout(() => tryEnterInsert(10), 0);
  }

  pickMainLeaf() {
    const workspace = this.app.workspace;
    const isRootLeaf = (leaf) => leaf && leaf.getRoot?.() === workspace.rootSplit;
    if (isRootLeaf(workspace.activeLeaf)) return workspace.activeLeaf;
    const recent = workspace.getMostRecentLeaf?.(workspace.rootSplit);
    if (isRootLeaf(recent)) return recent;
    let first = null;
    workspace.iterateRootLeaves?.((leaf) => {
      if (!first) first = leaf;
    });
    return first ?? workspace.activeLeaf ?? null;
  }

  // どのビュータイプでも、リーフ内のどれかの要素へフォーカスを載せる。載せた要素を返す。
  focusLeaf(leaf) {
    const view = leaf?.view;
    if (!view) return null;
    const root = view.containerEl;
    const inLeaf = () => {
      const now = document.activeElement;
      return now instanceof HTMLElement && now !== document.body && root?.contains(now);
    };
    const focusEl = (el) => {
      if (!(el instanceof HTMLElement)) return false;
      if (!el.hasAttribute("tabindex") && !el.matches("input, textarea, select, button, a[href], [contenteditable]")) {
        el.setAttribute("tabindex", "-1");
      }
      el.focus({ preventScroll: true });
      return document.activeElement === el;
    };
    const active = document.activeElement;
    if (active instanceof HTMLElement && !root?.contains(active)) {
      active.blur();
    }
    if (typeof view.focus === "function") view.focus();
    view.emulator?.terminal?.focus?.();
    const xtermInput = root?.querySelector(".xterm-helper-textarea");
    const previewEl = root?.querySelector(".markdown-reading-view");
    const isMarkdown = view instanceof MarkdownView;
    const kind = this.focusGuard
      ? this.focusGuard.pickFocusTarget({
          viewType: view.getViewType?.(),
          isMarkdown,
          mode: isMarkdown ? view.getMode() : "",
          hasEditor: Boolean(view.editor),
          hasXterm: xtermInput instanceof HTMLElement,
          hasPreviewEl: previewEl instanceof HTMLElement,
        })
      : "container";
    if (kind === "terminal") focusEl(xtermInput);
    else if (kind === "editor") view.editor?.focus();
    else if (kind === "preview") focusEl(previewEl);
    // 上の手で載らなかったときや、空リーフ・キャンバス・グラフ・PDF・画像はコンテナへ。
    if (!inLeaf()) focusEl(root);
    return document.activeElement;
  }

  focusDirection(direction) {
    const workspace = this.app.workspace;
    // フォーカスが body にあっても、アクティブリーフを基準に隣を選ぶ。
    const base = this.activeLeafForGuard();
    if (!base) return;
    const current = base.view;
    const next = workspace.getAdjacentLeafInDirection?.(base, direction);
    if (!next) {
      // 隣が無くても、フォーカスは body に残さない。
      this.focusLeaf(base);
      this.scheduleFocusCheck("focus-direction");
      return;
    }
    if (this.focusGuard ? this.focusGuard.isTerminalType(current?.getViewType?.()) : false) {
      const active = document.activeElement;
      if (active instanceof HTMLElement) active.blur();
    }
    workspace.setActiveLeaf(next, { focus: true });
    this.focusLeaf(next);
    this.scheduleFocusCheck("focus-direction");
  }

  terminalView(evt) {
    const view = this.app.workspace.activeLeaf?.view;
    if (!view?.containerEl?.contains(evt.target)) return null;
    const type = String(view.getViewType?.() ?? "");
    if (type.toLowerCase().includes("terminal")) return view;
    if (evt.target instanceof Element && evt.target.closest(".xterm")) return view;
    return null;
  }

  onTerminalKey(evt) {
    const key = evt.key;
    if (this.chord === "C-q") {
      const direction = { h: "left", j: "bottom", k: "top", l: "right" }[key];
      this.clearChord();
      if (!direction) return;
      evt.preventDefault();
      evt.stopPropagation();
      this.focusDirection(direction);
      return;
    }
    if (evt.ctrlKey && key.toLowerCase() === "q") {
      evt.preventDefault();
      evt.stopPropagation();
      this.armChord("C-q");
    }
  }

  onKeydown(evt) {
    if (evt.metaKey || evt.altKey || evt.isComposing) return;
    const key = evt.key;
    if (this.mode === "resize_pane") {
      evt.preventDefault();
      evt.stopPropagation();
      if (key === "Enter" || key === "Escape" || key === "q" || (evt.ctrlKey && key.toLowerCase() === "c")) {
        this.exitResizeMode();
        return;
      }
      const resizeDir = { h: "left", j: "down", k: "up", l: "right" }[key];
      if (resizeDir) this.resizePane(resizeDir);
      return;
    }
    if (this.chord === "C-q") {
      this.clearChord();
      if (key === "s") {
        evt.preventDefault();
        evt.stopPropagation();
        this.enterResizeMode();
        return;
      }
      const direction = { h: "left", j: "bottom", k: "top", l: "right" }[key];
      if (!direction) return;
      evt.preventDefault();
      evt.stopPropagation();
      this.focusDirection(direction);
      return;
    }
    if (!evt.repeat && evt.ctrlKey && key.toLowerCase() === "q") {
      if (evt.target instanceof Element && evt.target.closest(".modal-container")) return;
      evt.preventDefault();
      evt.stopPropagation();
      // body にフォーカスがあるなら、続く h/j/k/l の前にリーフへ戻しておく。
      this.checkFocus("chord");
      this.armChord("C-q");
      return;
    }
    if (this.terminalView(evt)) {
      if (evt.repeat) return;
      this.onTerminalKey(evt);
      return;
    }
    if (typingTarget(evt.target)) return;
    const scroll = this.surface();
    if (!scroll) return;

    if (this.chord === "g") {
      this.clearChord();
      if (key === "g") {
        evt.preventDefault();
        evt.stopPropagation();
        scrollEdge(scroll, 0);
        return;
      }
      if (key === "t" || key === "T") {
        evt.preventDefault();
        evt.stopPropagation();
        this.run(key === "t" ? "workspace:next-tab" : "workspace:previous-tab");
        return;
      }
      return;
    }
    if (this.chord === " ") {
      const command = {
        " ": "switcher:open",
        "/": "global-search:open",
        t: "workspace:new-tab",
        q: "workspace:close",
        Q: "workspace:undo-close-pane",
      }[key];
      this.clearChord();
      if (!command) return;
      evt.preventDefault();
      evt.stopPropagation();
      this.run(command);
      return;
    }

    if (evt.ctrlKey) {
      const distance = { d: 0.5, u: -0.5, f: 1, b: -1 }[key.toLowerCase()];
      if (distance) {
        evt.preventDefault();
        evt.stopPropagation();
        scrollPage(scroll, distance);
        return;
      }
      if (key.toLowerCase() === "o" || key.toLowerCase() === "i") {
        evt.preventDefault();
        evt.stopPropagation();
        this.run(key.toLowerCase() === "o" ? "app:go-back" : "app:go-forward");
      }
      return;
    }
    if (!evt.repeat && (key === "g" || key === " ")) {
      evt.preventDefault();
      evt.stopPropagation();
      this.armChord(key);
      return;
    }
    if (key === "j" || key === "k" || key === "h" || key === "l") {
      evt.preventDefault();
      evt.stopPropagation();
      const step = 64;
      if (key === "j") scrollBy(scroll, step, 0);
      if (key === "k") scrollBy(scroll, -step, 0);
      if (key === "h") scrollBy(scroll, 0, -step);
      if (key === "l") scrollBy(scroll, 0, step);
      return;
    }
    if (!evt.repeat && key === "i") {
      const view = this.app.workspace.activeLeaf?.view;
      if (view instanceof MarkdownView && view.getMode() === "preview") {
        evt.preventDefault();
        evt.stopPropagation();
        this.enterEditInsertMode();
      }
      return;
    }
    if (key === "G") {
      evt.preventDefault();
      evt.stopPropagation();
      scrollEdge(scroll, scroll.scrollHeight);
    }
  }
};
module.exports = ReadingVimPlugin;
module.exports.loadLocal = loadLocal;
