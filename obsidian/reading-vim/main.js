const { MarkdownView, Plugin } = require("obsidian");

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

module.exports = class ReadingVimPlugin extends Plugin {
  onload() {
    this.chord = "";
    this.timer = null;
    const onKeydown = (evt) => this.onKeydown(evt);
    window.addEventListener("keydown", onKeydown, true);
    this.register(() => window.removeEventListener("keydown", onKeydown, true));
    this.registerEvent(
      this.app.workspace.on("active-leaf-change", (leaf) => {
        if (!leaf?.view) return;
        window.setTimeout(() => {
          if (this.app.workspace.activeLeaf !== leaf) return;
          const active = document.activeElement;
          if (active instanceof Element && active.closest(".modal-container")) return;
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
  }

  clearChord() {
    this.chord = "";
    if (this.timer) window.clearTimeout(this.timer);
    this.timer = null;
  }

  armChord(chord) {
    this.chord = chord;
    if (this.timer) window.clearTimeout(this.timer);
    this.timer = window.setTimeout(() => this.clearChord(), CHORD_MS);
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

  focusLeaf(leaf) {
    const view = leaf?.view;
    if (!view) return;
    const active = document.activeElement;
    if (active instanceof HTMLElement && !view.containerEl?.contains(active)) {
      active.blur();
    }
    if (typeof view.focus === "function") view.focus();
    view.emulator?.terminal?.focus?.();
    const xtermInput = view.containerEl?.querySelector(".xterm-helper-textarea");
    if (xtermInput instanceof HTMLElement) xtermInput.focus();
    if (view instanceof MarkdownView && view.getMode() !== "preview") {
      view.editor?.focus();
    }
  }

  focusDirection(direction) {
    const workspace = this.app.workspace;
    const current = workspace.activeLeaf?.view;
    const next = workspace.getAdjacentLeafInDirection?.(workspace.activeLeaf, direction);
    if (!next) return;
    if (String(current?.getViewType?.() ?? "").toLowerCase().includes("terminal")) {
      const active = document.activeElement;
      if (active instanceof HTMLElement) active.blur();
    }
    workspace.setActiveLeaf(next, { focus: true });
    this.focusLeaf(next);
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
    if (this.chord === "C-q") {
      const direction = { h: "left", j: "bottom", k: "top", l: "right" }[key];
      this.clearChord();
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
