"""Pure presentation model for the Headmouse main window and menu bar icon.

Everything here is plain Python so it can be unit-tested without AppKit or a running
application. The AppKit layer (:mod:`headmouse.main_window`) only renders these snapshots.
"""

from __future__ import annotations

import re
from collections.abc import Callable
from dataclasses import dataclass, replace

from .controller import Controller, State
from .permissions import PermissionSnapshot, privacy_settings_url

# Tone names used by the AppKit renderer to pick system colours / symbols.
TONE_NORMAL = "normal"
TONE_ACTIVE = "active"
TONE_WARNING = "warning"
TONE_ERROR = "error"
TONE_MUTED = "muted"

_CALIBRATION_STEPS = {
    "Look at the CENTER of the screen": "画面中央を見てください",
    "Turn your head to look at the LEFT edge": "画面の左端を見てください",
    "Turn your head to look at the RIGHT edge": "画面の右端を見てください",
    "Tilt your head to look at the TOP edge": "画面上端を見てください",
    "Tilt your head to look at the BOTTOM edge": "画面下端を見てください",
}


@dataclass(frozen=True)
class HeaderInfo:
    """Top of the main window: icon, app name, current state and the main button."""

    title: str
    detail: str
    symbol: str
    tone: str
    state_key: str
    button_title: str
    button_symbol: str
    button_enabled: bool
    pause_hotkey: str


@dataclass(frozen=True)
class StatusRow:
    key: str
    title: str
    value: str
    symbol: str
    tone: str
    description: str = ""


STATUS_DESCRIPTIONS: dict[str, str] = {
    "calibration": "頭の向きと画面位置の対応づけ",
    "light": "暗いときに自動で一時停止",
    "cornix": "右手スペースの fine mode 連携",
    "fine": "押している間だけゆっくり動かす",
    "guard": "他の入力で一時停止",
    "magnet": "近くの押せる要素に吸着",
    "camera": "カメラと顔の検出状態",
}


@dataclass(frozen=True)
class SidebarCategory:
    """One selectable row in the settings-style sidebar."""

    key: str
    title: str
    symbol: str
    keywords: tuple[str, ...]


SIDEBAR_CATEGORIES: tuple[SidebarCategory, ...] = (
    SidebarCategory(
        "general",
        "一般",
        "gearshape",
        (
            "設定",
            "状態",
            "一時停止",
            "再開",
            "pause",
            "resume",
            "reload",
            "config",
            "設定ファイル",
            "終了",
            "quit",
            "calibration",
            "light",
            "cornix",
            "fine",
            "guard",
            "magnet",
            "camera",
            "face",
            "headmouse",
        ),
    ),
    SidebarCategory(
        "controls",
        "操作",
        "cursorarrow.rays",
        (
            "入力",
            "操作",
            "マグネット",
            "吸着",
            "magnet",
            "入力ガード",
            "guard",
            "fine",
            "微調整",
            "fine mode",
            "ポインタ",
        ),
    ),
    SidebarCategory(
        "calibration",
        "キャリブレーション",
        "scope",
        (
            "キャリブレーション",
            "calibration",
            "リセンター",
            "recenter",
            "simple",
            "full",
            "5点",
            "5 点",
            "中央",
            "測定",
        ),
    ),
    SidebarCategory(
        "permissions",
        "権限",
        "lock.shield",
        (
            "権限",
            "許可",
            "カメラ",
            "camera",
            "アクセシビリティ",
            "accessibility",
            "入力監視",
            "input monitoring",
            "プライバシー",
            "システム設定",
        ),
    ),
    SidebarCategory(
        "about",
        "このアプリについて",
        "info.circle",
        (
            "このアプリについて",
            "about",
            "バージョン",
            "version",
            "ライセンス",
            "license",
            "モデル",
            "model",
            "github",
            "著作権",
            "headmouse",
        ),
    ),
)


def filter_sidebar_categories(query: str) -> tuple[str, ...]:
    """Return sidebar category keys matching *query* (empty query returns all)."""
    needle = query.strip().casefold()
    if not needle:
        return tuple(category.key for category in SIDEBAR_CATEGORIES)
    matches: list[str] = []
    for category in SIDEBAR_CATEGORIES:
        haystacks = (category.title, category.symbol, *category.keywords)
        if any(needle in text.casefold() for text in haystacks):
            matches.append(category.key)
    return tuple(matches)


@dataclass(frozen=True)
class PermissionRow:
    key: str
    title: str
    detail: str
    value: str
    symbol: str
    tone: str
    granted: bool | None
    settings_url: str | None


@dataclass(frozen=True)
class WindowSnapshot:
    header: HeaderInfo
    rows: tuple[StatusRow, ...]
    permissions: tuple[PermissionRow, ...]
    magnet_enabled: bool
    magnet_caption: str
    guard_enabled: bool
    guard_caption: str
    fine_mode_on: bool
    fine_hotkey: str
    simple_hotkey: str
    recenter_hotkey: str
    can_control: bool


@dataclass(frozen=True)
class WindowActions:
    """Callbacks the main window invokes for user initiated commands."""

    toggle_pause: Callable[[], None]
    set_magnet: Callable[[bool], None]
    set_guard: Callable[[bool], None]
    set_fine_mode: Callable[[bool], None]
    simple_calibrate: Callable[[], None]
    recenter: Callable[[], None]
    full_calibrate: Callable[[], None]
    reload_config: Callable[[], None]
    open_config: Callable[[], None]
    quit: Callable[[], None]
    open_privacy_settings: Callable[[str], bool]
    open_project: Callable[[], None]


# Matches the existing English status labels the controller exposes.
_LUX_RE = re.compile(r"^Light: (.+?) lux(?: \((too dark|resumes at (.+))\))?$")
_MAGNET_SNAPPED_RE = re.compile(r"^Magnet: on, snapped \((\d+) nearby\)$")
_MAGNET_ON_RE = re.compile(r"^Magnet: on \((\d+) nearby\)$")
_PAUSE_SECONDS_RE = re.compile(r"\(([^()]*)\)$")
_CALIBRATING_RE = re.compile(r"^Calibrating (\d+)/(\d+): (.+)$")


def _warning_reason(raw: str, prefix: str) -> str | None:
    """Extract the reason from ``⚠️ Prefix: unavailable (reason)`` style labels."""
    marker = prefix + " ("
    if marker in raw:
        end = raw.rfind(")")
        if end > raw.find(marker) + len(marker):
            return raw[raw.find(marker) + len(marker) : end]
    return None


def translate_prompt(prompt: str) -> str:
    return _CALIBRATION_STEPS.get(prompt, prompt)


def translate_calibration_status(status: str) -> str:
    match = _CALIBRATING_RE.match(status)
    if match:
        n, total, prompt = match.groups()
        return f"{n}/{total} — {translate_prompt(prompt)}"
    if status.startswith("Simple calibrating:"):
        return "画面中央を見てください（まもなく完了します）"
    if status.startswith("Auto-recenter:"):
        if "waiting" in status:
            return "顔が安定するのを待っています"
        return "画面中央を見てください"
    if status.startswith("Recentering:"):
        return "画面中央を見てください"
    if status == "Waiting for stable face…":
        return "顔が安定するのを待っています"
    return status


def translate_camera_notice(notice: str) -> str:
    """Short Japanese description of a camera problem reported by the tracking loop."""
    text = notice.strip().splitlines()[0] if notice.strip() else ""
    if text.startswith("cannot open camera "):
        match = re.match(r"cannot open camera (\d+)", text)
        index = match.group(1) if match else ""
        where = f"カメラ {index} を開けません" if index else "カメラを開けません"
        return f"{where}（カメラの許可を確認してください）"
    if text.startswith("camera opened but delivers no frames"):
        return (
            "カメラは開きましたが映像が届きません"
            "（許可、または他のアプリが使用中か確認してください）"
        )
    return text


def _dark_lux(status: str) -> str | None:
    match = re.search(r"\(([^()]+ lux)\)", status)
    return match.group(1) if match else None


def header_info(
    controller: Controller,
    *,
    fatal: str | None = None,
    notice: str | None = None,
) -> HeaderInfo:
    state = controller.state
    paused = state == State.PAUSED
    hk = controller.config.hotkeys
    sampling = state in (
        State.CALIBRATING,
        State.SIMPLE_CALIBRATING,
        State.RECENTERING,
    )

    if fatal:
        first_line = fatal.strip().splitlines()[0] if fatal.strip() else fatal
        return HeaderInfo(
            title="停止しました",
            detail=f"エラー: {first_line}",
            symbol="exclamationmark.triangle.fill",
            tone=TONE_ERROR,
            state_key="stopped",
            button_title="再開" if paused else "一時停止",
            button_symbol="play.fill" if paused else "pause.fill",
            button_enabled=False,
            pause_hotkey=hk.pause,
        )

    state_key = state.value
    if state == State.RUNNING:
        if controller.status == "Waiting for stable face…":
            title = "顔を検出中"
            detail = "顔が安定するのを待っています"
            symbol = "person.crop.circle"
            tone = TONE_ACTIVE
        else:
            title = "動作中"
            detail = "頭の向きに合わせてカーソルを動かしています"
            symbol = "checkmark.circle.fill"
            tone = TONE_NORMAL
    elif state == State.PAUSED:
        title = "一時停止"
        detail = "手動で一時停止しています（⌃⌥⌘H で再開）"
        symbol = "pause.circle.fill"
        tone = TONE_WARNING
    elif state == State.DARK_PAUSED:
        title = "暗いため一時停止"
        lux = _dark_lux(controller.status)
        suffix = f"（{lux}）" if lux else ""
        detail = f"照度が低いため自動で一時停止しています{suffix}。明るくなると再開します。"
        symbol = "moon.fill"
        tone = TONE_WARNING
    elif state == State.INPUT_GUARDED:
        title = "他入力で一時停止"
        detail = "トラックパッドやマウスの入力を受けて一時停止しています。止めると再開します。"
        symbol = "hand.point.up.left.fill"
        tone = TONE_WARNING
    elif state == State.FACE_LOST:
        title = "顔が見つかりません"
        detail = "顔をカメラに映すと、続きから動かします。"
        symbol = "person.crop.circle.badge.questionmark"
        tone = TONE_WARNING
    elif state == State.CALIBRATING:
        title = "キャリブレーション中"
        detail = translate_calibration_status(controller.status)
        symbol = "viewfinder"
        tone = TONE_ACTIVE
    elif state == State.SIMPLE_CALIBRATING:
        title = "キャリブレーション中"
        detail = translate_calibration_status(controller.status)
        symbol = "viewfinder"
        tone = TONE_ACTIVE
    elif state == State.RECENTERING:
        title = "キャリブレーション中"
        detail = translate_calibration_status(controller.status)
        symbol = "viewfinder"
        tone = TONE_ACTIVE
    else:  # pragma: no cover - defensive for future states
        title = state.value
        detail = controller.status
        symbol = "questionmark.circle"
        tone = TONE_MUTED

    if notice:
        translated = translate_camera_notice(notice)
        if title == "動作中":
            detail = f"{translated}。{detail}"
        else:
            detail = translated
        if tone in (TONE_NORMAL, TONE_ACTIVE):
            tone = TONE_WARNING
        if symbol in ("checkmark.circle.fill", "person.crop.circle"):
            symbol = "video.slash.fill"

    return HeaderInfo(
        title=title,
        detail=detail,
        symbol=symbol,
        tone=tone,
        state_key=state_key,
        button_title="再開" if paused else "一時停止",
        button_symbol="play.fill" if paused else "pause.fill",
        button_enabled=not sampling and state_key != "stopped",
        pause_hotkey=hk.pause,
    )


def menu_bar_symbol(state_key: str, *, fatal: bool = False, notice: bool = False) -> str:
    """SF Symbol name for the template menu bar icon that reflects the current state."""
    if fatal or notice:
        return "exclamationmark.triangle"
    if state_key == "stopped":
        return "exclamationmark.triangle"
    if state_key in (
        State.CALIBRATING.value,
        State.SIMPLE_CALIBRATING.value,
        State.RECENTERING.value,
    ):
        return "viewfinder"
    if state_key in (State.PAUSED.value, State.DARK_PAUSED.value, State.INPUT_GUARDED.value):
        return "pause.circle"
    if state_key == State.FACE_LOST.value:
        return "person.crop.circle.badge.questionmark"
    return "cursorarrow.rays"


def _calibration_row(controller: Controller) -> StatusRow:
    raw = controller.calibration_status
    if raw == "Calibration: saved":
        value = "保存済み"
    elif raw == "Calibration: default":
        value = "既定の範囲"
    elif raw.startswith("Calibration: last simple "):
        value = f"前回の簡易 {raw.removeprefix('Calibration: last simple ')}"
    elif raw.startswith("Calibration: last recenter "):
        value = f"前回のリセンター {raw.removeprefix('Calibration: last recenter ')}"
    else:
        value = raw
    return StatusRow("calibration", "キャリブレーション", value, "scope", TONE_NORMAL)


def _light_row(controller: Controller) -> StatusRow:
    raw = controller.light_status
    if raw == "Light: off":
        return StatusRow("light", "照度", "オフ", "sun.max", TONE_MUTED)
    reason = _warning_reason(raw, "⚠️ Light: unavailable")
    if reason is not None:
        return StatusRow(
            "light", "照度", f"利用できません（{reason}）", "sun.max", TONE_WARNING
        )
    if raw == "Light: starting…":
        return StatusRow("light", "照度", "計測中…", "sun.max", TONE_NORMAL)
    match = _LUX_RE.match(raw)
    if match:
        lux, kind, resume = match.groups()
        if kind == "too dark":
            return StatusRow("light", "照度", f"{lux} lux（暗い）", "sun.max", TONE_WARNING)
        if resume:
            return StatusRow(
                "light",
                "照度",
                f"{lux} lux（{resume} lux で再開）",
                "sun.max",
                TONE_WARNING,
            )
        return StatusRow("light", "照度", f"{lux} lux", "sun.max", TONE_NORMAL)
    return StatusRow("light", "照度", raw, "sun.max", TONE_NORMAL)


def _cornix_row(controller: Controller) -> StatusRow:
    raw = controller.cornix_status
    if raw == "Cornix: off":
        return StatusRow("cornix", "Cornix", "オフ", "keyboard", TONE_MUTED)
    reason = _warning_reason(raw, "⚠️ Cornix: on")
    if reason is not None:
        if reason == "not connected":
            value = "未接続（再接続中）"
        else:
            value = f"利用できません（{reason}）"
        return StatusRow("cornix", "Cornix", value, "keyboard", TONE_WARNING)
    if raw == "Cornix: locked":
        hint = controller.cornix_unlock_hint
        value = f"ロック中（{hint} で解除）" if hint else "ロック中（解除待ち）"
        return StatusRow("cornix", "Cornix", value, "keyboard", TONE_WARNING)
    if raw == "Cornix: on (fine key pressed)":
        return StatusRow("cornix", "Cornix", "接続中（fine キー押下）", "keyboard", TONE_ACTIVE)
    if raw == "Cornix: on":
        return StatusRow("cornix", "Cornix", "接続中", "keyboard", TONE_NORMAL)
    return StatusRow("cornix", "Cornix", raw, "keyboard", TONE_NORMAL)


def _fine_row(controller: Controller) -> StatusRow:
    active = controller.fine_status == "Fine: on"
    return StatusRow(
        "fine",
        "fine mode",
        "オン" if active else "オフ",
        "tortoise",
        TONE_ACTIVE if active else TONE_MUTED,
    )


def _guard_row(controller: Controller) -> StatusRow:
    raw = controller.input_guard_status
    if raw == "Guard: off":
        return StatusRow("guard", "入力ガード", "オフ", "hand.point.up.left", TONE_MUTED)
    reason = _warning_reason(raw, "⚠️ Guard: unavailable")
    if reason is not None:
        return StatusRow(
            "guard", "入力ガード", f"利用できません（{reason}）", "hand.point.up.left", TONE_WARNING
        )
    match = _PAUSE_SECONDS_RE.search(raw)
    secs = match.group(1) if match else ""
    if raw.startswith("Guard: active"):
        value = f"作動中（{secs}）" if secs else "作動中"
        return StatusRow("guard", "入力ガード", value, "hand.point.up.left", TONE_WARNING)
    if raw.startswith("Guard: on"):
        value = f"オン（{secs}）" if secs else "オン"
        return StatusRow("guard", "入力ガード", value, "hand.point.up.left", TONE_NORMAL)
    return StatusRow("guard", "入力ガード", raw, "hand.point.up.left", TONE_NORMAL)


def _magnet_row(controller: Controller) -> StatusRow:
    raw = controller.magnet_status
    if raw == "Magnet: off":
        return StatusRow("magnet", "マグネット吸着", "オフ", "pin", TONE_MUTED)
    if "no Accessibility permission" in raw:
        return StatusRow(
            "magnet",
            "マグネット吸着",
            "アクセシビリティの許可が必要です",
            "pin",
            TONE_WARNING,
        )
    snapped = _MAGNET_SNAPPED_RE.match(raw)
    if snapped:
        return StatusRow(
            "magnet",
            "マグネット吸着",
            f"吸着中（近くに {snapped.group(1)} 件）",
            "pin",
            TONE_ACTIVE,
        )
    nearby = _MAGNET_ON_RE.match(raw)
    if nearby:
        return StatusRow(
            "magnet", "マグネット吸着", f"オン（近くに {nearby.group(1)} 件）", "pin", TONE_NORMAL
        )
    if raw.startswith("⚠️ "):
        return StatusRow("magnet", "マグネット吸着", raw.removeprefix("⚠️ "), "pin", TONE_WARNING)
    return StatusRow("magnet", "マグネット吸着", raw, "pin", TONE_NORMAL)


def _camera_face_row(controller: Controller, fatal: str | None, notice: str | None) -> StatusRow:
    state = controller.state
    if fatal:
        return StatusRow("camera", "カメラ / 顔", "停止しました", "video", TONE_ERROR)
    if notice:
        text = notice.strip().splitlines()[0] if notice.strip() else ""
        if text.startswith("cannot open camera "):
            value = "カメラを開けません"
        elif text.startswith("camera opened but delivers no frames"):
            value = "映像が届きません"
        else:
            value = "問題あり（詳細は上部）"
        return StatusRow("camera", "カメラ / 顔", value, "video", TONE_WARNING)
    if state in (State.PAUSED, State.DARK_PAUSED):
        return StatusRow("camera", "カメラ / 顔", "一時停止中", "video", TONE_MUTED)
    if state in (State.CALIBRATING, State.SIMPLE_CALIBRATING, State.RECENTERING):
        return StatusRow("camera", "カメラ / 顔", "キャリブレーション中", "video", TONE_MUTED)
    if state == State.FACE_LOST:
        return StatusRow("camera", "カメラ / 顔", "顔が見つかりません", "video", TONE_WARNING)
    if controller.status == "Waiting for stable face…":
        return StatusRow("camera", "カメラ / 顔", "顔を探しています", "video", TONE_NORMAL)
    return StatusRow("camera", "カメラ / 顔", "正常", "video", TONE_NORMAL)


def status_rows(
    controller: Controller,
    *,
    fatal: str | None = None,
    notice: str | None = None,
) -> tuple[StatusRow, ...]:
    rows = (
        _calibration_row(controller),
        _light_row(controller),
        _cornix_row(controller),
        _fine_row(controller),
        _guard_row(controller),
        _magnet_row(controller),
        _camera_face_row(controller, fatal, notice),
    )
    return tuple(
        replace(row, description=STATUS_DESCRIPTIONS.get(row.key, "")) for row in rows
    )


_PERMISSION_META = {
    "camera": (
        "カメラ",
        "頭の向きの推定に使用します",
        "camera",
    ),
    "accessibility": (
        "アクセシビリティ",
        "カーソル移動・ホットキー・マグネット吸着に必要です",
        "lock.shield.fill",
    ),
    "input_monitoring": (
        "入力監視",
        "Cornix のキー監視と、他の入力の検出に必要です",
        "keyboard.fill",
    ),
}


def _camera_permission(snapshot: PermissionSnapshot) -> tuple[str, str, bool | None]:
    status = snapshot.camera
    if status == "authorized":
        return "許可済み", TONE_NORMAL, True
    if status == "denied":
        return "未許可", TONE_WARNING, False
    if status == "restricted":
        return "制限されています", TONE_WARNING, False
    if status == "not_determined":
        return "未設定（初回起動時に確認）", TONE_WARNING, None
    return "確認できません", TONE_MUTED, None


def _bool_permission(value: bool | None) -> tuple[str, str, bool | None]:
    if value is True:
        return "許可済み", TONE_NORMAL, True
    if value is False:
        return "未許可", TONE_WARNING, False
    return "確認できません", TONE_MUTED, None


def permission_rows(snapshot: PermissionSnapshot) -> tuple[PermissionRow, ...]:
    values = {
        "camera": _camera_permission(snapshot),
        "accessibility": _bool_permission(snapshot.accessibility),
        "input_monitoring": _bool_permission(snapshot.input_monitoring),
    }
    rows = []
    for key, (title, detail, symbol) in _PERMISSION_META.items():
        value, tone, granted = values[key]
        rows.append(
            PermissionRow(
                key=key,
                title=title,
                detail=detail,
                value=value,
                symbol=symbol,
                tone=tone,
                granted=granted,
                settings_url=privacy_settings_url(key),
            )
        )
    return tuple(rows)


def format_seconds(ms: float) -> str:
    seconds = ms / 1000.0
    return f"{seconds:g} 秒"


def build_window_snapshot(
    controller: Controller,
    *,
    fatal: str | None = None,
    notice: str | None = None,
    permissions: PermissionSnapshot | None = None,
) -> WindowSnapshot:
    header = header_info(controller, fatal=fatal, notice=notice)
    ctx = controller.config
    magnet_hotkey = ctx.hotkeys.magnet_toggle
    if magnet_hotkey:
        magnet_caption = f"近くの押せる要素に吸着（{magnet_hotkey}）"
    else:
        magnet_caption = "近くの押せる要素に吸着"
    guard_caption = f"他の入力で一時停止（{format_seconds(ctx.input_guard.timeout_ms)}）"
    return WindowSnapshot(
        header=header,
        rows=status_rows(controller, fatal=fatal, notice=notice),
        permissions=permission_rows(permissions or PermissionSnapshot()),
        magnet_enabled=bool(controller.magnet_enabled),
        magnet_caption=magnet_caption,
        guard_enabled=bool(ctx.input_guard.enabled),
        guard_caption=guard_caption,
        fine_mode_on=bool(getattr(controller, "fine_requested", False)),
        fine_hotkey=ctx.hotkeys.fine_mode,
        simple_hotkey=ctx.hotkeys.simple_calibrate,
        recenter_hotkey=ctx.hotkeys.recenter,
        can_control=not fatal,
    )
