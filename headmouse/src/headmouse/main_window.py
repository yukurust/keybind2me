"""Programmatic AppKit main window for Headmouse (system-native look and controls).

This module is imported lazily only when the GUI is created. All AppKit calls live here so
the controller, CLI and unit tests can run headless; every failure is caught by the app
layer and never stops the cursor-control loop.
"""

from __future__ import annotations

import logging
from typing import Any

import AppKit
import Foundation
import objc

from . import resources
from .ui_model import (
    TONE_ACTIVE,
    TONE_ERROR,
    TONE_MUTED,
    TONE_NORMAL,
    TONE_WARNING,
    WindowActions,
    WindowSnapshot,
)

log = logging.getLogger(__name__)

_PERMISSION_KEYS = ("camera", "accessibility", "input_monitoring")
_STATUS_KEYS = ("calibration", "light", "cornix", "fine", "guard", "magnet", "camera")
_STATUS_TITLES = {
    "calibration": "キャリブレーション",
    "light": "照度",
    "cornix": "Cornix",
    "fine": "fine mode",
    "guard": "入力ガード",
    "magnet": "マグネット吸着",
    "camera": "カメラ / 顔",
}


class _FlippedStackView(AppKit.NSStackView):
    """Top-to-bottom stack used as a scroll view document view."""

    def isFlipped(self) -> bool:  # pragma: no cover - AppKit callback
        return True


def _tone_color(tone: str) -> Any:
    if tone == TONE_NORMAL:
        return AppKit.NSColor.systemGreenColor()
    if tone == TONE_ACTIVE:
        return AppKit.NSColor.controlAccentColor()
    if tone == TONE_WARNING:
        return AppKit.NSColor.systemOrangeColor()
    if tone == TONE_ERROR:
        return AppKit.NSColor.systemRedColor()
    return AppKit.NSColor.secondaryLabelColor()


def _row_icon_color(tone: str) -> Any:
    if tone == TONE_ACTIVE:
        return AppKit.NSColor.controlAccentColor()
    if tone == TONE_WARNING:
        return AppKit.NSColor.systemOrangeColor()
    if tone == TONE_ERROR:
        return AppKit.NSColor.systemRedColor()
    if tone == TONE_MUTED:
        return AppKit.NSColor.tertiaryLabelColor()
    return AppKit.NSColor.secondaryLabelColor()


def _value_color(tone: str) -> Any:
    if tone == TONE_ACTIVE:
        return AppKit.NSColor.labelColor()
    if tone == TONE_WARNING:
        return AppKit.NSColor.systemOrangeColor()
    if tone == TONE_ERROR:
        return AppKit.NSColor.systemRedColor()
    if tone == TONE_MUTED:
        return AppKit.NSColor.tertiaryLabelColor()
    return AppKit.NSColor.secondaryLabelColor()


def _symbol_image(name: str, size: float = 14.0) -> Any | None:
    image = AppKit.NSImage.imageWithSystemSymbolName_accessibilityDescription_(name, None)
    if image is None:
        image = AppKit.NSImage.imageWithSystemSymbolName_accessibilityDescription_(
            "questionmark.circle", None
        )
    if image is None:
        return None
    try:
        config = AppKit.NSImageSymbolConfiguration.configurationWithPointSize_weight_(size, 0.0)
        if config is not None:
            configured = image.imageWithSymbolConfiguration_(config)
            if configured is not None:
                image = configured
    except Exception:
        log.debug("could not configure symbol %s", name, exc_info=True)
    try:
        image.setTemplate_(True)
    except Exception:
        pass
    return image


def _make_label(
    text: str = "",
    *,
    size: float = 13.0,
    weight: float = AppKit.NSFontWeightRegular,
    color: Any | None = None,
    alignment: int = AppKit.NSTextAlignmentLeft,
    wraps: bool = False,
    selectable: bool = False,
    max_lines: int = 1,
) -> Any:
    field = AppKit.NSTextField.alloc().initWithFrame_(AppKit.NSMakeRect(0.0, 0.0, 10.0, 10.0))
    field.setStringValue_(text)
    field.setBezeled_(False)
    field.setDrawsBackground_(False)
    field.setEditable_(False)
    field.setSelectable_(selectable)
    field.setAlignment_(alignment)
    field.setFont_(AppKit.NSFont.systemFontOfSize_weight_(size, weight))
    field.setTextColor_(color or AppKit.NSColor.labelColor())
    if wraps:
        field.setLineBreakMode_(AppKit.NSLineBreakByWordWrapping)
        field.setMaximumNumberOfLines_(max_lines)
        try:
            field.cell().setWraps_(True)
        except Exception:
            pass
    else:
        field.setLineBreakMode_(AppKit.NSLineBreakByTruncatingTail)
        field.setMaximumNumberOfLines_(1)
    field.setTranslatesAutoresizingMaskIntoConstraints_(False)
    return field


def _make_spacer(min_width: float = 8.0) -> Any:
    view = AppKit.NSView.alloc().initWithFrame_(AppKit.NSMakeRect(0.0, 0.0, min_width, 1.0))
    view.setTranslatesAutoresizingMaskIntoConstraints_(False)
    try:
        view.setContentHuggingPriority_forOrientation_(
            1.0, AppKit.NSLayoutConstraintOrientationHorizontal
        )
    except Exception:
        pass
    view.widthAnchor().constraintGreaterThanOrEqualToConstant_(min_width).setActive_(True)
    return view


def _make_button(
    title: str,
    *,
    symbol: str | None = None,
    target: Any | None = None,
    action: str | None = None,
    tooltip: str | None = None,
    control_size: int = AppKit.NSControlSizeRegular,
    min_width: float | None = None,
) -> Any:
    button = AppKit.NSButton.buttonWithTitle_target_action_(title, target, action)
    try:
        button.setBezelStyle_(AppKit.NSBezelStyleRounded)
    except Exception:
        pass
    button.setControlSize_(control_size)
    button.setTranslatesAutoresizingMaskIntoConstraints_(False)
    if symbol:
        image = _symbol_image(symbol, 13.0)
        if image is not None:
            button.setImage_(image)
            button.setImagePosition_(AppKit.NSImageLeading)
    if tooltip:
        button.setToolTip_(tooltip)
    if min_width is not None:
        button.widthAnchor().constraintGreaterThanOrEqualToConstant_(min_width).setActive_(True)
    return button


def _vstack(spacing: float = 0.0, alignment: int = AppKit.NSLayoutAttributeLeading) -> Any:
    stack = AppKit.NSStackView.alloc().initWithFrame_(AppKit.NSMakeRect(0.0, 0.0, 100.0, 10.0))
    stack.setOrientation_(AppKit.NSUserInterfaceLayoutOrientationVertical)
    stack.setAlignment_(alignment)
    stack.setSpacing_(spacing)
    stack.setDetachesHiddenViews_(True)
    stack.setTranslatesAutoresizingMaskIntoConstraints_(False)
    return stack


def _hstack(spacing: float = 8.0, alignment: int = AppKit.NSLayoutAttributeCenterY) -> Any:
    stack = AppKit.NSStackView.alloc().initWithFrame_(AppKit.NSMakeRect(0.0, 0.0, 100.0, 20.0))
    stack.setOrientation_(AppKit.NSUserInterfaceLayoutOrientationHorizontal)
    stack.setAlignment_(alignment)
    stack.setDistribution_(AppKit.NSStackViewDistributionFill)
    stack.setSpacing_(spacing)
    stack.setTranslatesAutoresizingMaskIntoConstraints_(False)
    return stack


def _pin_width(view: Any, stack: Any, offset: float = 0.0) -> None:
    AppKit.NSLayoutConstraint.activateConstraints_(
        [view.widthAnchor().constraintEqualToAnchor_constant_(stack.widthAnchor(), offset)]
    )


def _add_fill(stack: Any, view: Any) -> None:
    stack.addArrangedSubview_(view)
    _pin_width(view, stack)


def _make_icon_view(symbol: str, size: float = 16.0, tint: Any | None = None) -> Any:
    view = AppKit.NSImageView.alloc().initWithFrame_(AppKit.NSMakeRect(0.0, 0.0, size, size))
    view.setImage_(_symbol_image(symbol, max(10.0, size - 3.0)))
    view.setImageScaling_(AppKit.NSImageScaleProportionallyUpOrDown)
    view.setTranslatesAutoresizingMaskIntoConstraints_(False)
    view.widthAnchor().constraintEqualToConstant_(size).setActive_(True)
    view.heightAnchor().constraintEqualToConstant_(size).setActive_(True)
    if tint is not None:
        try:
            view.setContentTintColor_(tint)
        except Exception:
            pass
    return view


def _make_separator() -> Any:
    sep = AppKit.NSBox.alloc().initWithFrame_(AppKit.NSMakeRect(0.0, 0.0, 10.0, 1.0))
    sep.setBoxType_(AppKit.NSBoxSeparator)
    sep.setTranslatesAutoresizingMaskIntoConstraints_(False)
    return sep


def _make_card() -> tuple[Any, Any]:
    box = AppKit.NSBox.alloc().initWithFrame_(AppKit.NSMakeRect(0.0, 0.0, 100.0, 10.0))
    box.setBoxType_(AppKit.NSBoxCustom)
    box.setTitlePosition_(AppKit.NSNoTitle)
    box.setBorderType_(AppKit.NSLineBorder)
    box.setBorderWidth_(1.0)
    box.setCornerRadius_(10.0)
    box.setFillColor_(AppKit.NSColor.controlBackgroundColor())
    box.setBorderColor_(AppKit.NSColor.separatorColor())
    box.setTranslatesAutoresizingMaskIntoConstraints_(False)
    inner = _vstack(0.0)
    box.addSubview_(inner)
    AppKit.NSLayoutConstraint.activateConstraints_(
        [
            inner.leadingAnchor().constraintEqualToAnchor_constant_(box.leadingAnchor(), 16.0),
            inner.trailingAnchor().constraintEqualToAnchor_constant_(box.trailingAnchor(), -16.0),
            inner.topAnchor().constraintEqualToAnchor_constant_(box.topAnchor(), 6.0),
            inner.bottomAnchor().constraintEqualToAnchor_constant_(box.bottomAnchor(), -6.0),
        ]
    )
    return box, inner


def _app_icon_image() -> Any | None:
    for parts in (("assets", "AppIcon.icns"), ("assets", "icon-1024.png")):
        path = resources.find_resource(*parts)
        if path is None:
            continue
        image = AppKit.NSImage.alloc().initWithContentsOfFile_(str(path))
        if image is not None:
            return image
    return AppKit.NSImage.imageWithSystemSymbolName_accessibilityDescription_(
        "cursorarrow.rays", "Headmouse"
    )


class MainWindowController(Foundation.NSObject):
    """Owns the single Headmouse main window and syncs it with a :class:`WindowSnapshot`."""

    WIDTH = 700.0
    MAX_HEIGHT = 800.0
    MIN_HEIGHT = 420.0


    # ------------------------------------------------------------------ setup
    @objc.python_method
    def _setup(self, actions: WindowActions) -> None:
        self._actions = actions
        self._window = None
        self._scroll = None
        self._content_stack = None
        self._last_snapshot: WindowSnapshot | None = None
        self._row_views: dict[str, dict[str, Any]] = {}
        self._permission_views: dict[str, dict[str, Any]] = {}
        self._switches: dict[str, Any] = {}
        self._switch_captions: dict[str, Any] = {}
        self._cal_buttons: list[Any] = []
        self._cal_captions: dict[str, Any] = {}
        self._header_symbol: Any = None
        self._header_status: Any = None
        self._header_detail: Any = None
        self._pause_button: Any = None
        self._pause_hotkey: Any = None
        self._permission_hint: Any = None
        self._reload_button: Any = None
        self._open_config_button: Any = None
        self._quit_button: Any = None
        self._build_window()

    @objc.python_method
    def _build_window(self) -> None:
        rect = AppKit.NSMakeRect(0.0, 0.0, self.WIDTH, 760.0)
        # A fixed-size, content-fit window. Resizable windows get tiled to the full
        # screen height by tiling window managers, which made the header drift away
        # from the status card; a settings-style compact window stays centered.
        style = (
            AppKit.NSWindowStyleMaskTitled
            | AppKit.NSWindowStyleMaskClosable
            | AppKit.NSWindowStyleMaskMiniaturizable
        )
        window = AppKit.NSWindow.alloc().initWithContentRect_styleMask_backing_defer_(
            rect, style, AppKit.NSBackingStoreBuffered, False
        )
        window.setTitle_("Headmouse")
        window.setDelegate_(self)
        window.setReleasedWhenClosed_(False)

        root = AppKit.NSVisualEffectView.alloc().initWithFrame_(rect)
        root.setMaterial_(AppKit.NSVisualEffectMaterialWindowBackground)
        root.setBlendingMode_(AppKit.NSVisualEffectBlendingModeBehindWindow)
        root.setState_(AppKit.NSVisualEffectStateFollowsWindowActiveState)
        root.setAutoresizingMask_(AppKit.NSViewWidthSizable | AppKit.NSViewHeightSizable)
        window.setContentView_(root)

        scroll = AppKit.NSScrollView.alloc().initWithFrame_(rect)
        scroll.setDrawsBackground_(False)
        scroll.setHasVerticalScroller_(True)
        scroll.setAutohidesScrollers_(True)
        scroll.setBorderType_(AppKit.NSNoBorder)
        scroll.setAutoresizingMask_(AppKit.NSViewWidthSizable | AppKit.NSViewHeightSizable)
        root.addSubview_(scroll)
        self._scroll = scroll

        content = _FlippedStackView.alloc().initWithFrame_(
            AppKit.NSMakeRect(0.0, 0.0, self.WIDTH, 10.0)
        )
        content.setOrientation_(AppKit.NSUserInterfaceLayoutOrientationVertical)
        content.setAlignment_(AppKit.NSLayoutAttributeLeading)
        content.setSpacing_(10.0)
        content.setEdgeInsets_(AppKit.NSEdgeInsetsMake(16.0, 24.0, 16.0, 24.0))
        scroll.setDocumentView_(content)
        self._content_stack = content

        self._add_header(content)
        self._add_status_section(content)
        self._add_actions_section(content)
        self._add_permissions_section(content)
        self._add_footer(content)
        self._window = window
        self._fit_window_to_content(window, root)

    # ------------------------------------------------------------------ layout helpers
    @objc.python_method
    def _add_top_level(self, stack: Any, view: Any) -> None:
        stack.addArrangedSubview_(view)
        _pin_width(view, stack, -48.0)

    @objc.python_method
    def _add_section_heading(self, stack: Any, title: str) -> None:
        row = _hstack(0.0)
        row.setEdgeInsets_(AppKit.NSEdgeInsetsMake(0.0, 4.0, 0.0, 0.0))
        label = _make_label(
            title,
            size=12.0,
            weight=AppKit.NSFontWeightSemibold,
            color=AppKit.NSColor.secondaryLabelColor(),
        )
        row.addArrangedSubview_(label)
        spacer = _make_spacer(1.0)
        row.addArrangedSubview_(spacer)
        stack.addArrangedSubview_(row)
        _pin_width(row, stack, -48.0)

    @objc.python_method
    def _add_header(self, stack: Any) -> None:
        header = _hstack(16.0)
        header.setAlignment_(AppKit.NSLayoutAttributeCenterY)

        icon_view = AppKit.NSImageView.alloc().initWithFrame_(
            AppKit.NSMakeRect(0.0, 0.0, 72.0, 72.0)
        )
        icon_view.setImage_(_app_icon_image())
        icon_view.setImageScaling_(AppKit.NSImageScaleProportionallyUpOrDown)
        icon_view.setTranslatesAutoresizingMaskIntoConstraints_(False)
        icon_view.widthAnchor().constraintEqualToConstant_(72.0).setActive_(True)
        icon_view.heightAnchor().constraintEqualToConstant_(72.0).setActive_(True)
        header.addArrangedSubview_(icon_view)

        text_stack = _vstack(3.0)
        text_stack.setContentHuggingPriority_forOrientation_(AppKit.NSLayoutPriorityDefaultLow, 0)
        name = _make_label(
            "Headmouse",
            size=22.0,
            weight=AppKit.NSFontWeightBold,
            color=AppKit.NSColor.labelColor(),
        )
        text_stack.addArrangedSubview_(name)

        status_row = _hstack(6.0)
        self._header_symbol = _make_icon_view(
            "checkmark.circle.fill", 17.0, tint=_tone_color(TONE_NORMAL)
        )
        status_row.addArrangedSubview_(self._header_symbol)
        self._header_status = _make_label(
            "動作中",
            size=14.0,
            weight=AppKit.NSFontWeightSemibold,
            color=AppKit.NSColor.labelColor(),
        )
        status_row.addArrangedSubview_(self._header_status)
        status_spacer = _make_spacer(1.0)
        status_row.addArrangedSubview_(status_spacer)
        text_stack.addArrangedSubview_(status_row)
        _pin_width(status_row, text_stack)

        self._header_detail = _make_label(
            "", size=12.0, color=AppKit.NSColor.secondaryLabelColor(), wraps=True, max_lines=3
        )
        self._header_detail.setPreferredMaxLayoutWidth_(360.0)
        text_stack.addArrangedSubview_(self._header_detail)
        _pin_width(self._header_detail, text_stack)
        header.addArrangedSubview_(text_stack)

        action_stack = _vstack(4.0, alignment=AppKit.NSLayoutAttributeCenterX)
        self._pause_button = _make_button(
            "一時停止",
            symbol="pause.fill",
            target=self,
            action="onPause:",
            tooltip="一時停止 / 再開",
            control_size=AppKit.NSControlSizeLarge,
            min_width=112.0,
        )
        action_stack.addArrangedSubview_(self._pause_button)
        self._pause_hotkey = _make_label(
            "",
            size=11.0,
            color=AppKit.NSColor.secondaryLabelColor(),
            alignment=AppKit.NSTextAlignmentCenter,
        )
        action_stack.addArrangedSubview_(self._pause_hotkey)
        header.addArrangedSubview_(action_stack)

        spacer = _make_spacer(8.0)
        # Put the flexible spacer before the button stack so the text column can grow.
        header.insertArrangedSubview_atIndex_(spacer, header.arrangedSubviews().count() - 1)
        self._add_top_level(stack, header)

    @objc.python_method
    def _add_status_section(self, stack: Any) -> None:
        self._add_section_heading(stack, "状態")
        box, card = _make_card()
        for index, key in enumerate(_STATUS_KEYS):
            if index:
                sep = _make_separator()
                _add_fill(card, sep)
            row, title_label, icon, value_label = self._build_status_row(
                key, _STATUS_TITLES.get(key, key)
            )
            _add_fill(card, row)
            self._row_views[key] = {
                "row": row,
                "title": title_label,
                "icon": icon,
                "value": value_label,
            }
        self._add_top_level(stack, box)

    @objc.python_method
    def _build_status_row(self, key: str, title: str) -> tuple[Any, Any, Any, Any]:
        row = _hstack(8.0)
        row.heightAnchor().constraintGreaterThanOrEqualToConstant_(26.0).setActive_(True)
        icon = _make_icon_view("circle", 18.0, tint=AppKit.NSColor.secondaryLabelColor())
        row.addArrangedSubview_(icon)
        title_label = _make_label(
            title, size=13.0, weight=AppKit.NSFontWeightRegular, color=AppKit.NSColor.labelColor()
        )
        row.addArrangedSubview_(title_label)
        spacer = _make_spacer(8.0)
        row.addArrangedSubview_(spacer)
        value_label = _make_label(
            "",
            size=13.0,
            color=AppKit.NSColor.secondaryLabelColor(),
            alignment=AppKit.NSTextAlignmentRight,
        )
        value_label.setContentCompressionResistancePriority_forOrientation_(
            AppKit.NSLayoutPriorityDefaultHigh, 0
        )
        row.addArrangedSubview_(value_label)
        return row, title_label, icon, value_label

    @objc.python_method
    def _build_switch_row(
        self, key: str, title: str, caption: str, tooltip: str | None = None
    ) -> tuple[Any, Any, Any]:
        row = _hstack(8.0)
        row.heightAnchor().constraintGreaterThanOrEqualToConstant_(36.0).setActive_(True)
        icon = _make_icon_view(
            "pin" if key == "magnet" else "hand.point.up.left",
            18.0,
            tint=AppKit.NSColor.secondaryLabelColor(),
        )
        row.addArrangedSubview_(icon)
        text_stack = _vstack(1.0)
        title_label = _make_label(title, size=13.0, color=AppKit.NSColor.labelColor())
        caption_label = _make_label(caption, size=11.0, color=AppKit.NSColor.secondaryLabelColor())
        text_stack.addArrangedSubview_(title_label)
        text_stack.addArrangedSubview_(caption_label)
        _pin_width(caption_label, text_stack)
        row.addArrangedSubview_(text_stack)
        spacer = _make_spacer(8.0)
        row.addArrangedSubview_(spacer)
        switch = AppKit.NSSwitch.alloc().initWithFrame_(AppKit.NSMakeRect(0.0, 0.0, 40.0, 22.0))
        switch.setTranslatesAutoresizingMaskIntoConstraints_(False)
        switch.setTarget_(self)
        switch.setAction_("onMagnetSwitch:" if key == "magnet" else "onGuardSwitch:")
        if tooltip:
            switch.setToolTip_(tooltip)
        row.addArrangedSubview_(switch)
        self._switches[key] = switch
        self._switch_captions[key] = caption_label
        return row, icon, switch

    @objc.python_method
    def _build_action_row(
        self, key: str, symbol: str, title: str, caption: str, tooltip: str | None = None
    ) -> Any:
        row = _hstack(8.0)
        row.heightAnchor().constraintGreaterThanOrEqualToConstant_(36.0).setActive_(True)
        icon = _make_icon_view(symbol, 18.0, tint=AppKit.NSColor.secondaryLabelColor())
        row.addArrangedSubview_(icon)
        text_stack = _vstack(1.0)
        title_label = _make_label(title, size=13.0, color=AppKit.NSColor.labelColor())
        caption_label = _make_label(caption, size=11.0, color=AppKit.NSColor.secondaryLabelColor())
        text_stack.addArrangedSubview_(title_label)
        text_stack.addArrangedSubview_(caption_label)
        _pin_width(caption_label, text_stack)
        row.addArrangedSubview_(text_stack)
        spacer = _make_spacer(8.0)
        row.addArrangedSubview_(spacer)
        actions = {
            "simple": "onSimpleCalibrate:",
            "recenter": "onRecenter:",
            "full": "onFullCalibrate:",
        }
        button = _make_button(
            "開始",
            target=self,
            action=actions[key],
            tooltip=tooltip,
            min_width=64.0,
        )
        row.addArrangedSubview_(button)
        self._cal_buttons.append(button)
        self._cal_captions[key] = caption_label
        return row

    @objc.python_method
    def _add_actions_section(self, stack: Any) -> None:
        self._add_section_heading(stack, "操作")
        box, card = _make_card()
        magnet_row, _icon, _switch = self._build_switch_row(
            "magnet",
            "マグネット吸着",
            "近くの押せる要素に吸着",
            tooltip="マグネット吸着のオン / オフ",
        )
        _add_fill(card, magnet_row)
        _add_fill(card, _make_separator())
        guard_row, _icon, _switch = self._build_switch_row(
            "guard",
            "入力ガード",
            "他の入力で一時停止（2 秒）",
            tooltip="トラックパッドやマウスの入力で一時停止する",
        )
        _add_fill(card, guard_row)
        _add_fill(card, _make_separator())
        simple_row = self._build_action_row(
            "simple",
            "viewfinder",
            "簡易キャリブレーション",
            "画面中央を見て中立と範囲を合わせます",
            tooltip="画面中央を見て中立と角度範囲を合わせます",
        )
        _add_fill(card, simple_row)
        _add_fill(card, _make_separator())
        recenter_row = self._build_action_row(
            "recenter",
            "scope",
            "リセンター",
            "角度範囲を保ったまま中立だけを合わせます",
            tooltip="角度範囲を保ったまま中立だけを合わせます",
        )
        _add_fill(card, recenter_row)
        _add_fill(card, _make_separator())
        full_row = self._build_action_row(
            "full",
            "target",
            "5 点キャリブレーション",
            "中央・左右・上下の 5 点を測定します",
            tooltip="中央・左右・上下の 5 点を測定して保存します",
        )
        _add_fill(card, full_row)
        self._add_top_level(stack, box)

    @objc.python_method
    def _build_permission_row(self, key: str, title: str, detail: str, symbol: str) -> Any:
        row = _hstack(8.0)
        row.heightAnchor().constraintGreaterThanOrEqualToConstant_(36.0).setActive_(True)
        icon = _make_icon_view(symbol, 18.0, tint=AppKit.NSColor.secondaryLabelColor())
        row.addArrangedSubview_(icon)
        text_stack = _vstack(1.0)
        title_label = _make_label(title, size=13.0, color=AppKit.NSColor.labelColor())
        detail_label = _make_label(detail, size=11.0, color=AppKit.NSColor.secondaryLabelColor())
        text_stack.addArrangedSubview_(title_label)
        text_stack.addArrangedSubview_(detail_label)
        _pin_width(detail_label, text_stack)
        row.addArrangedSubview_(text_stack)
        spacer = _make_spacer(8.0)
        row.addArrangedSubview_(spacer)
        value_label = _make_label(
            "",
            size=12.0,
            color=AppKit.NSColor.secondaryLabelColor(),
            alignment=AppKit.NSTextAlignmentRight,
        )
        row.addArrangedSubview_(value_label)
        button = _make_button(
            "システム設定を開く",
            target=self,
            action="onOpenPermission:",
            tooltip="システム設定のプライバシーとセキュリティを開く",
        )
        button.setTag_(_PERMISSION_KEYS.index(key))
        row.addArrangedSubview_(button)
        self._permission_views[key] = {
            "row": row,
            "icon": icon,
            "value": value_label,
            "button": button,
        }
        return row

    @objc.python_method
    def _add_permissions_section(self, stack: Any) -> None:
        self._add_section_heading(stack, "権限と初期設定")
        box, card = _make_card()
        hint = _make_label(
            "初回起動時はカメラとアクセシビリティの許可が必要です。"
            "許可を変更したあとは Headmouse を再起動してください。",
            size=11.0,
            color=AppKit.NSColor.secondaryLabelColor(),
            wraps=True,
            max_lines=3,
        )
        hint.setPreferredMaxLayoutWidth_(520.0)
        self._permission_hint = hint
        _add_fill(card, hint)
        _add_fill(card, _make_separator())
        rows = (
            ("camera", "カメラ", "頭の向きの推定に使用します", "camera"),
            (
                "accessibility",
                "アクセシビリティ",
                "カーソル移動・ホットキー・マグネット吸着に必要です",
                "lock.shield.fill",
            ),
            (
                "input_monitoring",
                "入力監視",
                "Cornix のキー監視と、他の入力の検出に必要です",
                "keyboard.fill",
            ),
        )
        for index, (key, title, detail, symbol) in enumerate(rows):
            if index:
                _add_fill(card, _make_separator())
            row = self._build_permission_row(key, title, detail, symbol)
            _add_fill(card, row)
        self._add_top_level(stack, box)

    @objc.python_method
    def _add_footer(self, stack: Any) -> None:
        footer = _hstack(10.0)
        self._reload_button = _make_button(
            "設定を再読み込み",
            symbol="arrow.clockwise",
            target=self,
            action="onReload:",
            tooltip="設定ファイルとホットキーを読み込み直す",
        )
        self._open_config_button = _make_button(
            "設定ファイルを開く",
            symbol="doc.text",
            target=self,
            action="onOpenConfig:",
            tooltip="config.json をテキストエディタで開く",
        )
        self._quit_button = _make_button(
            "終了",
            symbol="power",
            target=self,
            action="onQuit:",
            tooltip="Headmouse を終了する",
        )
        footer.addArrangedSubview_(self._reload_button)
        footer.addArrangedSubview_(self._open_config_button)
        footer.addArrangedSubview_(_make_spacer(8.0))
        footer.addArrangedSubview_(self._quit_button)
        self._add_top_level(stack, footer)

    # ------------------------------------------------------------------ sizing
    @objc.python_method
    def _prepare_content_width(self, width: float) -> None:
        # Wrapping labels need a preferred width before their height is measured.
        text_width = max(240.0, width - 48.0 - 72.0 - 16.0 - 150.0 - 16.0)
        if self._header_detail is not None:
            self._header_detail.setPreferredMaxLayoutWidth_(text_width)
        if self._permission_hint is not None:
            self._permission_hint.setPreferredMaxLayoutWidth_(max(260.0, width - 48.0 - 32.0))

    @objc.python_method
    def _fitting_content_height(self, width: float) -> float:
        content = self._content_stack
        self._prepare_content_width(width)
        content.setFrameSize_(AppKit.NSMakeSize(width, max(10.0, content.frame().size.height)))
        content.layoutSubtreeIfNeeded()
        return float(content.fittingSize().height)

    @objc.python_method
    def _fit_window_to_content(self, window: Any, root: Any) -> None:
        """Size the fixed window to its content, capped to the visible screen height."""
        try:
            content_height = self._fitting_content_height(self.WIDTH)
            titlebar = max(0.0, float(window.frame().size.height) - float(root.frame().size.height))
            visible = AppKit.NSScreen.mainScreen()
            visible_height = (
                float(visible.visibleFrame().size.height) if visible is not None else 1000.0
            )
            max_frame_height = min(
                self.MAX_HEIGHT, max(self.MIN_HEIGHT + titlebar, visible_height - 40.0)
            )
            max_content_height = max(self.MIN_HEIGHT, max_frame_height - titlebar)
            final_height = min(max(content_height, self.MIN_HEIGHT), max_content_height)
            window.setContentSize_(AppKit.NSMakeSize(self.WIDTH, final_height))
            window.setMaxSize_(AppKit.NSMakeSize(self.WIDTH, final_height + titlebar))
            window.center()
            self._layout_scroll_content()
        except Exception:
            log.debug("could not fit main window to content", exc_info=True)

    @objc.python_method
    def _layout_scroll_content(self) -> None:
        if self._window is None or self._scroll is None or self._content_stack is None:
            return
        try:
            clip = self._scroll.contentView()
            width = max(320.0, float(clip.bounds().size.width))
            content = self._content_stack
            # The document view is exactly as tall as its content: extra window height
            # must stay empty below the content, never as a gap inside the stack.
            fitted = self._fitting_content_height(width)
            content.setFrameSize_(AppKit.NSMakeSize(width, max(1.0, fitted)))
            content.layoutSubtreeIfNeeded()
        except Exception:
            log.debug("could not lay out main window content", exc_info=True)

    # ------------------------------------------------------------------ public API
    @objc.python_method
    def is_visible(self) -> bool:
        try:
            return bool(self._window is not None and self._window.isVisible())
        except Exception:
            return False

    @objc.python_method
    def show(self) -> None:
        if self._window is None:
            return
        app = AppKit.NSApplication.sharedApplication()
        try:
            if self._window.isMiniaturized():
                self._window.deminiaturize_(None)
        except Exception:
            log.debug("could not deminiaturize main window", exc_info=True)
        self._window.makeKeyAndOrderFront_(None)
        try:
            app.activateIgnoringOtherApps_(True)
        except Exception:
            try:
                app.activate()
            except Exception:
                log.debug("could not activate app", exc_info=True)
        self._layout_scroll_content()

    @objc.python_method
    def hide(self) -> None:
        if self._window is not None:
            self._window.orderOut_(None)

    @objc.python_method
    def apply(self, snapshot: WindowSnapshot) -> None:
        """Render a new snapshot. Never raises: UI update failures are logged and ignored."""
        self._last_snapshot = snapshot
        try:
            self._apply_header(snapshot)
            self._apply_rows(snapshot)
            self._apply_actions(snapshot)
            self._apply_permissions(snapshot)
            self._layout_scroll_content()
        except Exception:
            log.exception("could not update main window state")

    @objc.python_method
    def _apply_header(self, snapshot: WindowSnapshot) -> None:
        header = snapshot.header
        if self._header_symbol is not None:
            self._header_symbol.setImage_(_symbol_image(header.symbol, 14.0))
            try:
                self._header_symbol.setContentTintColor_(_tone_color(header.tone))
            except Exception:
                pass
        if self._header_status is not None:
            self._header_status.setStringValue_(header.title)
            self._header_status.setTextColor_(
                AppKit.NSColor.systemRedColor()
                if header.tone == TONE_ERROR
                else AppKit.NSColor.labelColor()
            )
        if self._header_detail is not None:
            self._header_detail.setStringValue_(header.detail)
            self._header_detail.setToolTip_(header.detail)
        if self._pause_button is not None:
            self._pause_button.setTitle_(header.button_title)
            image = _symbol_image(header.button_symbol, 14.0)
            if image is not None:
                self._pause_button.setImage_(image)
            self._pause_button.setEnabled_(bool(header.button_enabled))
            shortcut = f"（{header.pause_hotkey}）" if header.pause_hotkey else ""
            self._pause_button.setToolTip_(f"一時停止 / 再開{shortcut}")
        if self._pause_hotkey is not None:
            self._pause_hotkey.setStringValue_(header.pause_hotkey or "")

    @objc.python_method
    def _apply_rows(self, snapshot: WindowSnapshot) -> None:
        for row in snapshot.rows:
            views = self._row_views.get(row.key)
            if views is None:
                continue
            views["title"].setStringValue_(row.title)
            views["value"].setStringValue_(row.value)
            views["value"].setTextColor_(_value_color(row.tone))
            views["value"].setToolTip_(row.value)
            icon = views["icon"]
            icon.setImage_(_symbol_image(row.symbol, 15.0))
            try:
                icon.setContentTintColor_(_row_icon_color(row.tone))
            except Exception:
                pass

    @objc.python_method
    def _apply_actions(self, snapshot: WindowSnapshot) -> None:
        magnet_switch = self._switches.get("magnet")
        if magnet_switch is not None:
            magnet_switch.setState_(1 if snapshot.magnet_enabled else 0)
            magnet_switch.setEnabled_(bool(snapshot.can_control))
        guard_switch = self._switches.get("guard")
        if guard_switch is not None:
            guard_switch.setState_(1 if snapshot.guard_enabled else 0)
            guard_switch.setEnabled_(bool(snapshot.can_control))
        magnet_caption = self._switch_captions.get("magnet")
        if magnet_caption is not None:
            magnet_caption.setStringValue_(snapshot.magnet_caption)
        guard_caption = self._switch_captions.get("guard")
        if guard_caption is not None:
            guard_caption.setStringValue_(snapshot.guard_caption)
        for button in self._cal_buttons:
            button.setEnabled_(bool(snapshot.can_control))

        simple = self._cal_captions.get("simple")
        recenter = self._cal_captions.get("recenter")
        full = self._cal_captions.get("full")
        simple_text = "画面中央を見て中立と範囲を合わせます"
        recenter_text = "角度範囲を保ったまま中立だけを合わせます"
        if snapshot.simple_hotkey:
            simple_text = f"{simple_text}（{snapshot.simple_hotkey}）"
        if snapshot.recenter_hotkey:
            recenter_text = f"{recenter_text}（{snapshot.recenter_hotkey}）"
        if simple is not None:
            simple.setStringValue_(simple_text)
        if recenter is not None:
            recenter.setStringValue_(recenter_text)
        if full is not None:
            full.setStringValue_("中央・左右・上下の 5 点を測定します")

    @objc.python_method
    def _apply_permissions(self, snapshot: WindowSnapshot) -> None:
        for row in snapshot.permissions:
            views = self._permission_views.get(row.key)
            if views is None:
                continue
            views["value"].setStringValue_(row.value)
            if row.granted is True:
                color = AppKit.NSColor.systemGreenColor()
            elif row.tone == TONE_WARNING:
                color = AppKit.NSColor.systemOrangeColor()
            else:
                color = AppKit.NSColor.secondaryLabelColor()
            views["value"].setTextColor_(color)
            views["value"].setToolTip_(row.value)
            try:
                views["icon"].setContentTintColor_(
                    AppKit.NSColor.secondaryLabelColor()
                    if row.granted is True
                    else _row_icon_color(row.tone)
                )
            except Exception:
                pass
            button = views["button"]
            button.setEnabled_(bool(row.settings_url))
            button.setToolTip_("システム設定のプライバシーとセキュリティを開く")
            if not row.settings_url:
                button.setTitle_("利用できません")
            else:
                button.setTitle_("システム設定を開く")

    # ------------------------------------------------------------------ AppKit callbacks
    def windowDidResize_(self, _notification: Any) -> None:  # pragma: no cover - AppKit
        self._layout_scroll_content()

    @objc.python_method
    def _invoke(self, callback: Any, *args: Any) -> None:
        try:
            callback(*args)
        except Exception:
            log.exception("main window action failed")

    def onPause_(self, _sender: Any) -> None:
        self._invoke(self._actions.toggle_pause)

    def onMagnetSwitch_(self, sender: Any) -> None:
        try:
            enabled = bool(sender.state())
        except Exception:
            enabled = False
        self._invoke(self._actions.set_magnet, enabled)

    def onGuardSwitch_(self, sender: Any) -> None:
        try:
            enabled = bool(sender.state())
        except Exception:
            enabled = False
        self._invoke(self._actions.set_guard, enabled)

    def onSimpleCalibrate_(self, _sender: Any) -> None:
        self._invoke(self._actions.simple_calibrate)

    def onRecenter_(self, _sender: Any) -> None:
        self._invoke(self._actions.recenter)

    def onFullCalibrate_(self, _sender: Any) -> None:
        self._invoke(self._actions.full_calibrate)

    def onReload_(self, _sender: Any) -> None:
        self._invoke(self._actions.reload_config)

    def onOpenConfig_(self, _sender: Any) -> None:
        self._invoke(self._actions.open_config)

    def onQuit_(self, _sender: Any) -> None:
        self._invoke(self._actions.quit)

    def onOpenPermission_(self, sender: Any) -> None:
        try:
            index = int(sender.tag())
            key = _PERMISSION_KEYS[index]
        except Exception:
            return
        self._invoke(self._actions.open_privacy_settings, key)


def create_main_window(actions: WindowActions) -> MainWindowController:
    """Construct the AppKit main window (must be called on the main thread)."""
    controller = MainWindowController.alloc().init()
    controller._setup(actions)
    return controller
