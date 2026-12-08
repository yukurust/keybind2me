const assert = require("assert");
const fs = require("fs");
const path = require("path");
const guard = require("./ime-guard");

function evt(partial) {
  return Object.assign(
    {
      code: "",
      keyCode: 0,
      isComposing: false,
      repeat: false,
      metaKey: false,
      ctrlKey: false,
      altKey: false,
      shiftKey: false,
      vimMode: "normal",
      now: 0,
    },
    partial
  );
}

function step(state, partial) {
  return guard.reduceImeKey(state, evt(partial));
}

const normalJ = { code: "KeyJ", keyCode: 74, vimMode: "normal" };
const insertJ = { code: "KeyJ", keyCode: 74, vimMode: "insert" };
const composing = { isComposing: true, keyCode: 229 };

let state = guard.initialImeState();
let result = step(state, Object.assign({}, normalJ, composing, { now: 10 }));
assert.strictEqual(result.action, "resync");
assert.strictEqual(result.consume, true);

result = step(state, Object.assign({}, normalJ, { keyCode: 229, now: 10 }));
assert.strictEqual(result.action, "resync");
assert.strictEqual(result.consume, true);

// 再同期のあと、次のキーは 1 回の移動として通る（resync は重複判定の状態を汚さない）
result = step(result.state, Object.assign({}, normalJ, { now: 30 }));
assert.strictEqual(result.action, "pass");
assert.strictEqual(result.consume, false);
// かなのまま j / k / i が続けて来ても、毎回その場で再同期する
for (const code of ["KeyJ", "KeyK", "KeyI"]) {
  result = step(guard.initialImeState(), { code: code, keyCode: 229, vimMode: "normal", now: 5 });
  assert.strictEqual(result.action, "resync");
}

result = step(state, Object.assign({}, normalJ, { now: 100 }));
assert.strictEqual(result.action, "pass");
result = step(result.state, Object.assign({}, normalJ, { now: 105 }));
assert.strictEqual(result.action, "drop");
result = step(state, Object.assign({}, normalJ, { now: 100 }));
result = step(result.state, Object.assign({}, normalJ, { now: 140 }));
assert.strictEqual(result.action, "pass");

result = step(state, Object.assign({}, normalJ, { now: 100 }));
result = step(result.state, Object.assign({}, normalJ, { repeat: true, now: 110 }));
assert.strictEqual(result.action, "pass");

result = step(state, { code: "KeyJ", keyCode: 229, isComposing: true, vimMode: "visual", now: 1 });
assert.strictEqual(result.action, "resync");
result = step(state, { code: "KeyJ", keyCode: 229, isComposing: true, vimMode: "visual block", now: 1 });
assert.strictEqual(result.action, "resync");

// インサート/リプレースの変換中は resync しない（文字入力を邪魔しない）
for (const vimMode of ["insert", "replace"]) {
  result = step(guard.initialImeState(), { code: "KeyA", keyCode: 229, isComposing: true, vimMode: vimMode, now: 1 });
  assert.notStrictEqual(result.action, "resync");
  assert.strictEqual(result.consume, false);
}

// 入力ソースの通知: ノーマル/ビジュアルでかななら ABC へ戻す。インサート/リプレース/不明は触らない
const kana = "com.apple.inputmethod.Kotoeri.RomajiTyping.Japanese\time";
const abc = "com.apple.keylayout.ABC\tascii";
assert.strictEqual(guard.needsAbc("normal", kana), true);
assert.strictEqual(guard.needsAbc("visual", kana), true);
assert.strictEqual(guard.needsAbc("visual block", kana), true);
assert.strictEqual(guard.needsAbc("normal", abc), false);
assert.strictEqual(guard.needsAbc("insert", kana), false);
assert.strictEqual(guard.needsAbc("replace", kana), false);
assert.strictEqual(guard.needsAbc("", kana), false);
assert.strictEqual(guard.needsAbc("normal", ""), false);
assert.strictEqual(guard.needsAbc("normal", undefined), false);

state = guard.initialImeState();
result = step(state, Object.assign({}, insertJ, { now: 0 }));
assert.strictEqual(result.action, "pass");
assert.strictEqual(result.consume, false);
assert.strictEqual(result.state.jCount, 0);
result = step(result.state, Object.assign({}, insertJ, { now: 40 }));
assert.strictEqual(result.action, "pass");
assert.strictEqual(result.state.jCount, 0);

state = guard.initialImeState();
result = step(state, Object.assign({}, insertJ, composing, { now: 0 }));
assert.strictEqual(result.action, "arm");
assert.strictEqual(result.consume, false);
result = step(result.state, Object.assign({}, insertJ, composing, { now: 180 }));
assert.strictEqual(result.action, "leave");
assert.strictEqual(result.consume, true);
assert.strictEqual(result.state.suppressCode, "KeyJ");
result = step(result.state, Object.assign({}, normalJ, { now: 200 }));
assert.strictEqual(result.action, "drop");
result = step(result.state, Object.assign({}, normalJ, { now: 260 }));
assert.strictEqual(result.action, "pass");

state = guard.initialImeState();
result = step(state, Object.assign({}, insertJ, composing, { now: 0 }));
result = step(result.state, Object.assign({}, insertJ, composing, { now: 1200 }));
assert.strictEqual(result.action, "arm");

state = guard.initialImeState();
result = step(state, Object.assign({}, insertJ, composing, { now: 0 }));
result = step(result.state, {
  code: "KeyA",
  keyCode: 229,
  isComposing: true,
  vimMode: "insert",
  now: 40,
});
assert.strictEqual(result.action, "pass");
assert.strictEqual(result.state.jCount, 0);

state = guard.initialImeState();
result = step(state, Object.assign({}, insertJ, composing, { now: 0 }));
result = step(result.state, Object.assign({}, insertJ, { vimMode: "replace", now: 50 }));
assert.strictEqual(result.action, "leave");

assert.strictEqual(guard.inputSourceForMode("normal"), "abc");
assert.strictEqual(guard.inputSourceForMode("visual"), "abc");
assert.strictEqual(guard.inputSourceForMode("visual block"), "abc");
assert.strictEqual(guard.inputSourceForMode("insert"), "kana");
assert.strictEqual(guard.inputSourceForMode("replace"), "kana");
assert.strictEqual(guard.inputSourceForMode(""), null);

const inserted = guard.compositionEdit("あ", "あじ");
assert.deepStrictEqual(inserted, {
  from: { line: 0, ch: 1 },
  to: { line: 0, ch: 2 },
  text: "",
});
const smallTsu = guard.compositionEdit("見", "見っ");
assert.strictEqual(smallTsu.text, "");
assert.deepStrictEqual(smallTsu.from, { line: 0, ch: 1 });
assert.deepStrictEqual(smallTsu.to, { line: 0, ch: 2 });
const multiline = guard.compositionEdit("a\nb", "a\nbっじ");
assert.deepStrictEqual(multiline.from, { line: 1, ch: 1 });
assert.deepStrictEqual(multiline.to, { line: 1, ch: 3 });
assert.strictEqual(guard.compositionEdit("同じ", "同じ"), null);

assert.strictEqual(guard.compositionBeforeInput({ isComposing: true, inputType: "insertText" }), true);
assert.strictEqual(
  guard.compositionBeforeInput({ isComposing: false, inputType: "insertCompositionText" }),
  true
);
assert.strictEqual(guard.compositionBeforeInput({ isComposing: false, inputType: "insertText" }), false);

// 合成キー: IME に吸われた 229 のキーから、Vim へ渡す本来のキーを求める
const synth = (partial) => guard.syntheticKeyInit(Object.assign({ code: "", shiftKey: false }, partial));
const expectKey = {
  KeyI: ["i", 73],
  KeyA: ["a", 65],
  KeyO: ["o", 79],
  KeyJ: ["j", 74],
  KeyK: ["k", 75],
  KeyH: ["h", 72],
  KeyL: ["l", 76],
  KeyD: ["d", 68],
  KeyX: ["x", 88],
};
for (const code of Object.keys(expectKey)) {
  const init = synth({ code: code, keyCode: 229 });
  assert.strictEqual(init.key, expectKey[code][0]);
  assert.strictEqual(init.keyCode, expectKey[code][1]);
  assert.strictEqual(init.isComposing, false);
  assert.strictEqual(init.bubbles, true);
  assert.strictEqual(init.cancelable, true);
}
assert.strictEqual(synth({ code: "KeyG", shiftKey: true }).key, "G");
assert.strictEqual(synth({ code: "Semicolon", shiftKey: true }).key, ":");
assert.strictEqual(synth({ code: "Digit4", shiftKey: true }).key, "$");
assert.strictEqual(synth({ code: "Digit0" }).key, "0");
assert.strictEqual(synth({ code: "Slash" }).key, "/");
assert.strictEqual(synth({ code: "Escape" }).key, "Escape");
assert.strictEqual(synth({ code: "KeyD", ctrlKey: true }).ctrlKey, true);
assert.strictEqual(synth({ code: "Lang1" }), null);
assert.strictEqual(synth({ code: "" }), null);

class FakeKeyboardEvent {
  constructor(type, init) {
    this.type = type;
    Object.assign(this, init);
    this.keyCode = 0; // init の keyCode を拾わない環境を想定
    this.which = 0;
    this.defaultPrevented = false;
  }
}
const sentEvents = [];
const fakeTarget = {
  dispatchEvent(ev) {
    sentEvents.push(ev);
    if (ev.key === "i") ev.defaultPrevented = true;
    return true;
  },
};
let sent = guard.dispatchSyntheticKey(fakeTarget, { code: "KeyI", keyCode: 229, isComposing: false }, FakeKeyboardEvent);
assert.strictEqual(sent.key, "i");
assert.strictEqual(sent.handled, true);
assert.strictEqual(sentEvents.length, 1);
assert.strictEqual(sentEvents[0].type, "keydown");
assert.strictEqual(sentEvents[0].keyCode, 73);
assert.strictEqual(sentEvents[0].which, 73);
assert.strictEqual(guard.isSyntheticKey(sentEvents[0]), true);
assert.strictEqual(guard.isSyntheticKey({ code: "KeyI", keyCode: 73 }), false);
sent = guard.dispatchSyntheticKey(fakeTarget, { code: "KeyJ", keyCode: 229 }, FakeKeyboardEvent);
assert.strictEqual(sent.handled, false);
assert.strictEqual(guard.dispatchSyntheticKey(fakeTarget, { code: "Lang1", keyCode: 229 }, FakeKeyboardEvent), null);
assert.strictEqual(guard.dispatchSyntheticKey(null, { code: "KeyI" }, FakeKeyboardEvent), null);
assert.strictEqual(sentEvents.length, 2);

// 現在値の判定は id と ascii/ime の組で見る
assert.strictEqual(guard.sourceId(kana), "com.apple.inputmethod.Kotoeri.RomajiTyping.Japanese");
assert.strictEqual(guard.sourceId(abc), "com.apple.keylayout.ABC");
assert.strictEqual(guard.sourceId(undefined), "");
// 通知が来ない・切替が効かない場合でも、229 は必ず resync(合成で通す)になり、現在値に依存しない
for (const vimMode of ["normal", "visual"]) {
  for (const code of ["KeyI", "KeyA", "KeyO", "KeyJ", "KeyK", "KeyD", "KeyX"]) {
    const r = step(guard.initialImeState(), { code: code, keyCode: 229, vimMode: vimMode, now: 9 });
    assert.strictEqual(r.action, "resync");
    assert.strictEqual(r.consume, true);
  }
}

// ime.js が再同期・通知購読・フォーカス再同期を持つ
const imeSource = fs.readFileSync(path.join(__dirname, "ime.js"), "utf8");
assert.ok(imeSource.includes('result.action === "resync"'));
assert.ok(imeSource.includes("api.watch("));
assert.ok(imeSource.includes('"focusin"'));
assert.ok(imeSource.includes('trace("resync '));
assert.ok(imeSource.includes("dispatchSyntheticKey(evt.target, evt, window.KeyboardEvent)"));
assert.ok(imeSource.includes("if (isSyntheticKey(evt)) return;"));
assert.ok(imeSource.includes('"watch changed from="'));
assert.ok(imeSource.includes('"input-source", "current"') || imeSource.includes('["current"]'));
assert.ok(imeSource.includes("function freshCurrent"));
assert.ok(imeSource.includes("reason="));

const main = fs.readFileSync(path.join(__dirname, "main.js"), "utf8");
assert.ok(main.includes("if (evt.metaKey || evt.altKey || evt.isComposing) return;"));
assert.ok(!main.includes('require("./ime")'));

function pluginRequire(id) {
  if (id === "obsidian") return { MarkdownView: function MarkdownView() {}, Plugin: class Plugin {} };
  return require(id);
}
assert.throws(
  () => {
    const broken = eval('(function anonymous(require, module, exports){ return require("./ime"); })');
    broken(pluginRequire, { exports: {} }, {});
  },
  (err) => err && err.code === "MODULE_NOT_FOUND"
);
const host = { exports: {} };
const loaded = eval("(function anonymous(require, module, exports){\n" + main + "\n})");
loaded(pluginRequire, host, host.exports);
const ime = host.exports.loadLocal(pluginRequire, path.join(__dirname, "ime.js"), new Map());
assert.strictEqual(typeof ime.attachIme, "function");

console.log("ime-guard ok");
