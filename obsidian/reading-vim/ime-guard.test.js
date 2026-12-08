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
assert.strictEqual(result.action, "drop");
assert.strictEqual(result.consume, true);

result = step(state, Object.assign({}, normalJ, { keyCode: 229, now: 10 }));
assert.strictEqual(result.action, "drop");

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
assert.strictEqual(result.action, "drop");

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
