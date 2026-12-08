#!/bin/bash
# obsidian/.obsidian.vimrc と閲覧モード用プラグインを各保管庫へ反映する。
# 入力ソースを切り替えるコマンドも ~/.config/keybind2me/input-source に置く。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="${ROOT}/obsidian/.obsidian.vimrc"
PLUGIN="${ROOT}/obsidian/reading-vim"
SOURCE_C="${ROOT}/obsidian/input-source.c"
SOURCE_ADDON="${ROOT}/obsidian/input-source-addon.c"
CONFIG="${HOME}/Library/Application Support/obsidian/obsidian.json"
BIN_DIR="${HOME}/.config/keybind2me"
BIN="${BIN_DIR}/input-source"
ADDON="${BIN_DIR}/input-source.node"

if [[ ! -f "$SRC" ]]; then
    echo "Obsidian vimrc not found: $SRC" >&2
    exit 1
fi
if [[ ! -f "$PLUGIN/manifest.json" || ! -f "$PLUGIN/main.js" ]]; then
    echo "Reading vim plugin not found: $PLUGIN" >&2
    exit 1
fi
if [[ ! -f "$SOURCE_C" || ! -f "$SOURCE_ADDON" ]]; then
    echo "Input source command not found: $SOURCE_C" >&2
    exit 1
fi
if ! command -v clang >/dev/null 2>&1; then
    echo "clang が無いので入力ソースのコマンドを作れません。" >&2
    exit 1
fi
if ! command -v node >/dev/null 2>&1; then
    echo "node が無いので Obsidian 用の入力ソースモジュールを作れません。" >&2
    exit 1
fi
NODE_PREFIX="$(cd "$(dirname "$(node -p process.execPath)")/.." && pwd)"
NODE_INCLUDE="${NODE_PREFIX}/include/node"
if [[ ! -f "${NODE_INCLUDE}/node_api.h" ]]; then
    echo "node_api.h がありません: ${NODE_INCLUDE}" >&2
    exit 1
fi
mkdir -p "$BIN_DIR"
echo "==> 入力ソースのコマンドをコンパイルします。"
clang -framework Carbon -O2 -Wall "$SOURCE_C" -o "$BIN"
clang -bundle -undefined dynamic_lookup -framework Carbon -O2 -Wall \
    -DINPUT_SOURCE_ADDON -I"$NODE_INCLUDE" \
    "$SOURCE_C" "$SOURCE_ADDON" -o "$ADDON"

if [[ ! -f "$CONFIG" ]]; then
    echo "==> Obsidian の保管庫一覧が無いので、vimrc は反映しません。"
    exit 0
fi

python3 - "$SRC" "$PLUGIN" "$CONFIG" <<'PY'
import json
import pathlib
import sys

src, plugin, config_path = sys.argv[1:]
plugin_path = pathlib.Path(plugin)
plugin_id = json.loads((plugin_path / "manifest.json").read_text(encoding="utf-8"))["id"]
config = json.loads(pathlib.Path(config_path).read_text(encoding="utf-8"))
vaults = config.get("vaults") or {}
seen = 0

def same_bytes(dest, data):
    return dest.is_file() and not dest.is_symlink() and dest.read_bytes() == data

def deploy_file(source, dest):
    data = source.read_bytes()
    if dest.is_symlink():
        dest.unlink()
        dest.symlink_to(source)
        print(f"==> {dest} -> {source}")
        return
    if dest.exists() and dest.is_file():
        if same_bytes(dest, data):
            print(f"==> 正本と同じなのでそのまま: {dest}")
            return
        dest.write_bytes(data)
        print(f"==> 正本の内容で更新しました: {dest}")
        return
    if dest.exists():
        sys.exit(f"反映先がファイルではありません: {dest}")
    dest.symlink_to(source)
    print(f"==> {dest} -> {source}")

def deploy_plugin(source, dest):
    if dest.is_symlink():
        dest.unlink()
        dest.symlink_to(source, target_is_directory=True)
        print(f"==> {dest} -> {source}")
        return
    if dest.exists() and dest.is_dir():
        updated = 0
        for child in sorted(source.iterdir()):
            if not child.is_file() or child.name.endswith(".test.js"):
                continue
            target = dest / child.name
            data = child.read_bytes()
            if target.is_symlink() or not same_bytes(target, data):
                if target.is_symlink() or target.exists():
                    target.unlink()
                target.write_bytes(data)
                updated += 1
                print(f"==> 正本の内容で更新しました: {target}")
        if updated == 0:
            print(f"==> 正本と同じなのでそのまま: {dest}")
        return
    if dest.exists():
        sys.exit(f"反映先がディレクトリではありません: {dest}")
    dest.parent.mkdir(parents=True, exist_ok=True)
    dest.symlink_to(source, target_is_directory=True)
    print(f"==> {dest} -> {source}")

for vault in vaults.values():
    raw = vault.get("path")
    if not raw:
        continue
    root = pathlib.Path(raw).expanduser()
    if not root.is_dir():
        print(f"==> 保管庫が見つからないので飛ばします: {root}")
        continue
    seen += 1
    deploy_file(pathlib.Path(src), root / ".obsidian.vimrc")
    plugin_dest = root / ".obsidian" / "plugins" / plugin_id
    plugin_dest.parent.mkdir(parents=True, exist_ok=True)
    deploy_plugin(plugin_path, plugin_dest)
    plugins_file = root / ".obsidian" / "community-plugins.json"
    enabled = []
    if plugins_file.exists():
        enabled = json.loads(plugins_file.read_text(encoding="utf-8"))
    if plugin_id not in enabled:
        enabled.append(plugin_id)
        plugins_file.write_text(json.dumps(enabled, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
        print(f"==> {plugin_id} を有効にしました: {plugins_file}")
if seen == 0:
    sys.exit("反映した保管庫がありません。")
print("==> Obsidian を再起動すると、編集画面は .obsidian.vimrc と入力ソース切替、閲覧画面は reading vim を読みます。")
PY
