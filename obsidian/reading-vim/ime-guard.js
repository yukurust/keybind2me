// 編集画面のキーを、Vim に渡すか捨てるかを決める。DOM や入力ソースには触らない。

const DUPLICATE_MS = 20;
const JJ_MS = 1000;
const SUPPRESS_MS = 50;

function initialImeState() {
  return {
    lastCode: "",
    lastAt: 0,
    jCount: 0,
    jAt: 0,
    suppressCode: "",
    suppressUntil: 0,
  };
}

function isComposingEvent(evt) {
  return Boolean(evt.isComposing) || evt.keyCode === 229;
}

function plainKey(evt) {
  return !evt.metaKey && !evt.ctrlKey && !evt.altKey && !evt.shiftKey;
}

function isCommandMode(mode) {
  return mode === "normal" || mode === "visual" || (typeof mode === "string" && mode.startsWith("visual"));
}

function isTypingMode(mode) {
  return mode === "insert" || mode === "replace";
}

function inputSourceForMode(mode) {
  if (isCommandMode(mode)) return "abc";
  if (isTypingMode(mode)) return "kana";
  return null;
}

// ネイティブの current() は "<id>\t<ascii|ime>"。ノーマル/ビジュアルで ASCII 以外なら ABC へ戻す。
function needsAbc(mode, current) {
  if (inputSourceForMode(mode) !== "abc") return false;
  if (typeof current !== "string" || !current) return false;
  return current.split("\t")[1] !== "ascii";
}

function reduceImeKey(state, evt) {
  const now = evt.now;
  const mode = evt.vimMode;

  if (isTypingMode(mode)) {
    if (!plainKey(evt)) {
      return { action: "pass", consume: false, state: Object.assign({}, state, { jCount: 0, jAt: 0 }) };
    }
    const composing = isComposingEvent(evt);
    const pending = state.jCount > 0 && now - state.jAt <= JJ_MS;
    if (evt.code !== "KeyJ" || (!composing && !pending)) {
      return { action: "pass", consume: false, state: Object.assign({}, state, { jCount: 0, jAt: 0 }) };
    }
    const count = pending ? state.jCount + 1 : 1;
    if (count >= 2) {
      return {
        action: "leave",
        consume: true,
        state: Object.assign({}, state, {
          jCount: 0,
          jAt: 0,
          suppressCode: "KeyJ",
          suppressUntil: now + SUPPRESS_MS,
        }),
      };
    }
    return {
      action: "arm",
      consume: false,
      state: Object.assign({}, state, { jCount: count, jAt: now }),
    };
  }

  if (isCommandMode(mode)) {
    if (isComposingEvent(evt)) {
      // かなのまま来たキー。落として、呼び出し側が ABC へ戻す。次のキーは通常どおり 1 回で動く。
      return { action: "resync", consume: true, state: state };
    }
    if (evt.code && evt.code === state.suppressCode && now < state.suppressUntil) {
      return { action: "drop", consume: true, state: state };
    }
    if (
      !evt.repeat &&
      evt.code &&
      evt.code === state.lastCode &&
      now - state.lastAt >= 0 &&
      now - state.lastAt < DUPLICATE_MS
    ) {
      return { action: "drop", consume: true, state: state };
    }
    return {
      action: "pass",
      consume: false,
      state: Object.assign({}, state, { lastCode: evt.code || "", lastAt: now }),
    };
  }

  return { action: "pass", consume: false, state: state };
}

function restoreRange(before, after) {
  if (before === after) return null;
  let start = 0;
  while (start < before.length && start < after.length && before[start] === after[start]) start++;
  let beforeEnd = before.length;
  let afterEnd = after.length;
  while (beforeEnd > start && afterEnd > start && before[beforeEnd - 1] === after[afterEnd - 1]) {
    beforeEnd--;
    afterEnd--;
  }
  return {
    beforeStart: start,
    beforeEnd: beforeEnd,
    afterStart: start,
    afterEnd: afterEnd,
    replacement: before.slice(start, beforeEnd),
  };
}

function offsetToPos(text, offset) {
  let line = 0;
  let lineStart = 0;
  const end = Math.max(0, Math.min(offset, text.length));
  for (let i = 0; i < end; i++) {
    if (text[i] === "\n") {
      line++;
      lineStart = i + 1;
    }
  }
  return { line: line, ch: end - lineStart };
}

function compositionEdit(before, after) {
  const change = restoreRange(before, after);
  if (!change) return null;
  return {
    from: offsetToPos(after, change.afterStart),
    to: offsetToPos(after, change.afterEnd),
    text: change.replacement,
  };
}

function compositionBeforeInput(evt) {
  if (evt.isComposing) return true;
  const type = typeof evt.inputType === "string" ? evt.inputType : "";
  return type.indexOf("Composition") !== -1;
}

module.exports = {
  DUPLICATE_MS: DUPLICATE_MS,
  JJ_MS: JJ_MS,
  SUPPRESS_MS: SUPPRESS_MS,
  initialImeState: initialImeState,
  inputSourceForMode: inputSourceForMode,
  needsAbc: needsAbc,
  reduceImeKey: reduceImeKey,
  restoreRange: restoreRange,
  offsetToPos: offsetToPos,
  compositionEdit: compositionEdit,
  compositionBeforeInput: compositionBeforeInput,
  isComposingEvent: isComposingEvent,
};
