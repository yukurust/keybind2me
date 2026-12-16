"""Programmatic AppKit settings-style main window for Headmouse.

The window follows the macOS Settings layout: a translucent sidebar with search and
category rows on the left, and a scrollable detail pane with a page heading and rounded
card rows on the right. Everything is built with standard AppKit controls, system fonts,
SF Symbols, system colors and NSVisualEffectView materials; light and dark appearances
work automatically. Imported lazily only when the GUI is created, so controller, CLI and
tests run headless.
"""

from __future__ import annotations

import logging
from typing import Any

import AppKit
import Foundation
import objc

from . import __version__, resources
from .ui_model import (
    SIDEBAR_CATEGORIES,
    STATUS_DESCRIPTIONS,
    TONE_ACTIVE,
    TONE_ERROR,
    TONE_MUTED,
    TONE_NORMAL,
    TONE_WARNING,
    WindowActions,
    WindowSnapshot,
    filter_sidebar_categories,
)

log = logging.getLogger(__name__)

_SIDEBAR_WIDTH = 232.0
_WINDOW_WIDTH = 900.0
_WINDOW_HEIGHT = 660.0
_MIN_WINDOW_HEIGHT = 560.0
_PROJECT_URL = "https://github.com/yukurust/keybind2me"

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
_PERMISSION_KEYS = ("camera", "accessibility", "input_monitoring")


class _FlippedStackView(AppKit.NSStackView):
    """Top-to-bottom stack used as a scroll view document view."""

    def isFlipped(self) -> bool:  # pragma: no cover - AppKit callback
        return True


class _HairlineView(AppKit.NSView):
    """A one-point system separator that follows light/dark appearance."""

    def drawRect_(self, _dirty_rect: Any) -> None:  # pragma: no cover - AppKit callback
        AppKit.NSColor.separatorColor().setFill()
        AppKit.NSRectFill(self.bounds())


class _SidebarItemView(AppKit.NSView):
    """A rounded selectable sidebar row (icon + title) with an invisible click button."""

    @objc.python_method
    def configure(self, key: str, title: str, symbol: str, callback: Any) -> None:
        self._key = key
        self._callback = callback
        self._selected = False
        self.setTranslatesAutoresizingMaskIntoConstraints_(False)

        self._icon = _make_icon_view(symbol, 18.0, tint=AppKit.NSColor.secondaryLabelColor())
        self._label = _make_label(
            title,
            size=13.0,
            weight=AppKit.NSFontWeightMedium,
            color=AppKit.NSColor.labelColor(),
        )
        row = _hstack(10.0)
        row.setEdgeInsets_(AppKit.NSEdgeInsetsMake(0.0, 10.0, 0.0, 10.0))
        row.addArrangedSubview_(self._icon)
        row.addArrangedSubview_(self._label)
        row.addArrangedSubview_(_make_spacer(1.0))
        row.setTranslatesAutoresizingMaskIntoConstraints_(False)
        self.addSubview_(row)

        button = AppKit.NSButton.alloc().initWithFrame_(AppKit.NSMakeRect(0.0, 0.0, 10.0, 34.0))
        button.setBordered_(False)
        try:
            button.setTransparent_(True)
        except Exception:
            pass
        button.setTitle_("")
        button.setTarget_(self)
        button.setAction_("onClick:")
        button.setToolTip_(title)
        button.setTranslatesAutoresizingMaskIntoConstraints_(False)
        self.addSubview_(button)
        self._button = button

        AppKit.NSLayoutConstraint.activateConstraints_(
            [
                row.leadingAnchor().constraintEqualToAnchor_(self.leadingAnchor()),
                row.trailingAnchor().constraintEqualToAnchor_(self.trailingAnchor()),
                row.topAnchor().constraintEqualToAnchor_(self.topAnchor()),
                row.bottomAnchor().constraintEqualToAnchor_(self.bottomAnchor()),
                button.leadingAnchor().constraintEqualToAnchor_(self.leadingAnchor()),
                button.trailingAnchor().constraintEqualToAnchor_(self.trailingAnchor()),
                button.topAnchor().constraintEqualToAnchor_(self.topAnchor()),
                button.bottomAnchor().constraintEqualToAnchor_(self.bottomAnchor()),
                self.heightAnchor().constraintEqualToConstant_(34.0),
            ]
        )

    def drawRect_(self, _dirty_rect: Any) -> None:  # pragma: no cover - AppKit callback
        if getattr(self, "_selected", False):
            AppKit.NSColor.selectedContentBackgroundColor().setFill()
            path = AppKit.NSBezierPath.bezierPathWithRoundedRect_xRadius_yRadius_(
                self.bounds(), 7.0, 7.0
            )
            path.fill()

    def onClick_(self, _sender: Any) -> None:
        callback = getattr(self, "_callback", None)
        if callback is not None:
            callback(self._key)

    @objc.python_method
    def set_selected(self, selected: bool) -> None:
        self._selected = bool(selected)
        label = getattr(self, "_label", None)
        icon = getattr(self, "_icon", None)
        if label is not None:
            label.setTextColor_(
                AppKit.NSColor.whiteColor() if selected else AppKit.NSColor.labelColor()
            )
        if icon is not None:
            try:
                icon.setContentTintColor_(
                    AppKit.NSColor.whiteColor()
                    if selected
                    else AppKit.NSColor.secondaryLabelColor()
                )
            except Exception:
                pass
        try:
            self.setNeedsDisplay_(True)
        except Exception:
            pass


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


def _make_link_button(
    title: str,
    *,
    symbol: str | None = None,
    target: Any | None = None,
    action: str | None = None,
    tooltip: str | None = None,
) -> Any:
    button = AppKit.NSButton.alloc().initWithFrame_(AppKit.NSMakeRect(0.0, 0.0, 10.0, 20.0))
    button.setBordered_(False)
    button.setTitle_(title)
    button.setFont_(AppKit.NSFont.systemFontOfSize_(12.0))
    button.setTarget_(target)
    button.setAction_(action)
    if symbol:
        image = _symbol_image(symbol, 12.0)
        if image is not None:
            button.setImage_(image)
            button.setImagePosition_(AppKit.NSImageLeading)
    if tooltip:
        button.setToolTip_(tooltip)
    button.setTranslatesAutoresizingMaskIntoConstraints_(False)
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


def _make_inset_separator(inset: float = 16.0) -> Any:
    container = AppKit.NSView.alloc().initWithFrame_(AppKit.NSMakeRect(0.0, 0.0, 10.0, 1.0))
    container.setTranslatesAutoresizingMaskIntoConstraints_(False)
    sep = AppKit.NSBox.alloc().initWithFrame_(AppKit.NSMakeRect(0.0, 0.0, 10.0, 1.0))
    sep.setBoxType_(AppKit.NSBoxSeparator)
    sep.setTranslatesAutoresizingMaskIntoConstraints_(False)
    container.addSubview_(sep)
    AppKit.NSLayoutConstraint.activateConstraints_(
        [
            sep.leadingAnchor().constraintEqualToAnchor_constant_(container.leadingAnchor(), inset),
            sep.trailingAnchor().constraintEqualToAnchor_constant_(
                container.trailingAnchor(), -inset
            ),
            sep.topAnchor().constraintEqualToAnchor_(container.topAnchor()),
            sep.bottomAnchor().constraintEqualToAnchor_(container.bottomAnchor()),
            container.heightAnchor().constraintEqualToConstant_(1.0),
        ]
    )
    return container


def _make_card() -> tuple[Any, Any]:
    box = AppKit.NSBox.alloc().initWithFrame_(AppKit.NSMakeRect(0.0, 0.0, 100.0, 10.0))
    box.setBoxType_(AppKit.NSBoxCustom)
    box.setTitlePosition_(AppKit.NSNoTitle)
    box.setBorderType_(AppKit.NSLineBorder)
    box.setBorderWidth_(1.0)
    box.setCornerRadius_(12.0)
    box.setFillColor_(AppKit.NSColor.controlBackgroundColor())
    box.setBorderColor_(AppKit.NSColor.separatorColor())
    box.setTranslatesAutoresizingMaskIntoConstraints_(False)
    inner = _vstack(0.0)
    box.addSubview_(inner)
    AppKit.NSLayoutConstraint.activateConstraints_(
        [
            inner.leadingAnchor().constraintEqualToAnchor_(box.leadingAnchor()),
            inner.trailingAnchor().constraintEqualToAnchor_(box.trailingAnchor()),
            inner.topAnchor().constraintEqualToAnchor_constant_(box.topAnchor(), 4.0),
            inner.bottomAnchor().constraintEqualToAnchor_constant_(box.bottomAnchor(), -4.0),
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


def _make_app_icon_view(size: float) -> Any:
    view = AppKit.NSImageView.alloc().initWithFrame_(AppKit.NSMakeRect(0.0, 0.0, size, size))
    view.setImage_(_app_icon_image())
    view.setImageScaling_(AppKit.NSImageScaleProportionallyUpOrDown)
    view.setTranslatesAutoresizingMaskIntoConstraints_(False)
    view.widthAnchor().constraintEqualToConstant_(size).setActive_(True)
    view.heightAnchor().constraintEqualToConstant_(size).setActive_(True)
    return view


class MainWindowController(Foundation.NSObject):
    """Owns the settings-style main window and syncs it with a :class:`WindowSnapshot`."""

    @objc.python_method
    def _setup(self, actions: WindowActions) -> None:
        self._actions = actions
        self._window = None
        self._root = None
        self._scroll = None
        self._pages: dict[str, Any] = {}
        self._current_page_key = "general"
        self._sidebar_rows: dict[str, Any] = {}
        self._sidebar_stack: Any = None
        self._no_results_label: Any = None
        self._search_field: Any = None
        self._row_views: dict[str, list[dict[str, Any]]] = {}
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
        self._about_description: Any = None
        self._wrapping_labels: list[Any] = []
        self._reload_button: Any = None
        self._open_config_button: Any = None
        self._quit_button: Any = None
        self._project_button: Any = None
        self._back_button: Any = None
        self._last_snapshot: WindowSnapshot | None = None
        self._build_window()

    # ------------------------------------------------------------------ window shell
    @objc.python_method
    def _build_window(self) -> None:
        rect = AppKit.NSMakeRect(0.0, 0.0, _WINDOW_WIDTH, _WINDOW_HEIGHT)
        # A fixed-size (non-resizable) full-size-content window: the sidebar material can
        # run under the traffic lights like System Settings, and tiling window managers
        # leave fixed-size windows floating instead of stretching them to the screen.
        style = (
            AppKit.NSWindowStyleMaskTitled
            | AppKit.NSWindowStyleMaskClosable
            | AppKit.NSWindowStyleMaskMiniaturizable
            | AppKit.NSWindowStyleMaskFullSizeContentView
        )
        window = AppKit.NSWindow.alloc().initWithContentRect_styleMask_backing_defer_(
            rect, style, AppKit.NSBackingStoreBuffered, False
        )
        window.setTitle_("Headmouse 設定")
        window.setDelegate_(self)
        window.setReleasedWhenClosed_(False)
        window.setTitlebarAppearsTransparent_(True)
        window.setTitleVisibility_(AppKit.NSWindowTitleHidden)
        try:
            window.setMovableByWindowBackground_(True)
        except Exception:
            pass

        root = AppKit.NSVisualEffectView.alloc().initWithFrame_(rect)
        root.setMaterial_(AppKit.NSVisualEffectMaterialWindowBackground)
        root.setBlendingMode_(AppKit.NSVisualEffectBlendingModeBehindWindow)
        root.setState_(AppKit.NSVisualEffectStateFollowsWindowActiveState)
        root.setAutoresizingMask_(AppKit.NSViewWidthSizable | AppKit.NSViewHeightSizable)
        window.setContentView_(root)
        self._window = window
        self._root = root

        sidebar = self._build_sidebar()
        detail = self._build_detail()
        sidebar.setTranslatesAutoresizingMaskIntoConstraints_(False)
        detail.setTranslatesAutoresizingMaskIntoConstraints_(False)
        divider = _HairlineView.alloc().initWithFrame_(
            AppKit.NSMakeRect(_SIDEBAR_WIDTH, 0.0, 1.0, _WINDOW_HEIGHT)
        )
        divider.setTranslatesAutoresizingMaskIntoConstraints_(False)
        root.addSubview_(sidebar)
        root.addSubview_(detail)
        root.addSubview_(divider)
        AppKit.NSLayoutConstraint.activateConstraints_(
            [
                sidebar.leadingAnchor().constraintEqualToAnchor_(root.leadingAnchor()),
                sidebar.topAnchor().constraintEqualToAnchor_(root.topAnchor()),
                sidebar.bottomAnchor().constraintEqualToAnchor_(root.bottomAnchor()),
                sidebar.widthAnchor().constraintEqualToConstant_(_SIDEBAR_WIDTH),
                divider.leadingAnchor().constraintEqualToAnchor_(sidebar.trailingAnchor()),
                divider.topAnchor().constraintEqualToAnchor_(root.topAnchor()),
                divider.bottomAnchor().constraintEqualToAnchor_(root.bottomAnchor()),
                divider.widthAnchor().constraintEqualToConstant_(1.0),
                detail.leadingAnchor().constraintEqualToAnchor_(divider.trailingAnchor()),
                detail.trailingAnchor().constraintEqualToAnchor_(root.trailingAnchor()),
                detail.topAnchor().constraintEqualToAnchor_(root.topAnchor()),
                detail.bottomAnchor().constraintEqualToAnchor_(root.bottomAnchor()),
            ]
        )

        width = _WINDOW_WIDTH
        height = _WINDOW_HEIGHT
        try:
            screen = AppKit.NSScreen.mainScreen()
            if screen is not None:
                visible = screen.visibleFrame()
                width = min(width, max(780.0, float(visible.size.width) - 40.0))
                height = min(height, max(_MIN_WINDOW_HEIGHT, float(visible.size.height) - 40.0))
        except Exception:
            log.debug("could not read screen size", exc_info=True)
        window.setContentSize_(AppKit.NSMakeSize(width, height))
        window.setMaxSize_(AppKit.NSMakeSize(width, height))
        window.center()
        self.select_page("general")
        window.contentView().layoutSubtreeIfNeeded()
        self._layout_scroll_content()

    # ------------------------------------------------------------------ sidebar
    @objc.python_method
    def _build_sidebar(self) -> Any:
        sidebar = AppKit.NSVisualEffectView.alloc().initWithFrame_(
            AppKit.NSMakeRect(0.0, 0.0, _SIDEBAR_WIDTH, _WINDOW_HEIGHT)
        )
        sidebar.setMaterial_(AppKit.NSVisualEffectMaterialSidebar)
        sidebar.setBlendingMode_(AppKit.NSVisualEffectBlendingModeBehindWindow)
        sidebar.setState_(AppKit.NSVisualEffectStateFollowsWindowActiveState)

        heading = _make_label(
            "設定",
            size=21.0,
            weight=AppKit.NSFontWeightBold,
            color=AppKit.NSColor.labelColor(),
        )
        sidebar.addSubview_(heading)

        search = AppKit.NSSearchField.alloc().initWithFrame_(
            AppKit.NSMakeRect(0.0, 0.0, 180.0, 28.0)
        )
        search.setPlaceholderString_("検索")
        try:
            search.setSendsSearchStringImmediately_(True)
            search.setSendsWholeSearchString_(False)
            search.setFont_(AppKit.NSFont.systemFontOfSize_(13.0))
        except Exception:
            log.debug("could not configure sidebar search field", exc_info=True)
        search.setTarget_(self)
        search.setAction_("onSearch:")
        search.setToolTip_("設定項目を検索")
        search.setTranslatesAutoresizingMaskIntoConstraints_(False)
        try:
            search.setContentHuggingPriority_forOrientation_(1.0, 0)
        except Exception:
            pass
        self._search_field = search

        search_row = _hstack(6.0)
        search_row.addArrangedSubview_(search)
        shortcut = _make_label(
            "⌘K",
            size=11.0,
            color=AppKit.NSColor.secondaryLabelColor(),
            alignment=AppKit.NSTextAlignmentRight,
        )
        search_row.addArrangedSubview_(shortcut)
        sidebar.addSubview_(search_row)

        categories = _vstack(2.0)
        sidebar.addSubview_(categories)
        self._sidebar_stack = categories
        for category in SIDEBAR_CATEGORIES:
            row = _SidebarItemView.alloc().init()
            row.configure(category.key, category.title, category.symbol, self.select_page)
            self._sidebar_rows[category.key] = row
            _add_fill(categories, row)

        no_results = _make_label(
            "一致する項目はありません",
            size=11.0,
            color=AppKit.NSColor.secondaryLabelColor(),
        )
        no_results.setHidden_(True)
        sidebar.addSubview_(no_results)
        self._no_results_label = no_results

        back_button = _make_link_button(
            "メニューバーに戻る",
            symbol="chevron.left",
            target=self,
            action="onBackToApp:",
            tooltip="ウィンドウを閉じてメニューバー常駐に戻る",
        )
        sidebar.addSubview_(back_button)
        self._back_button = back_button

        AppKit.NSLayoutConstraint.activateConstraints_(
            [
                heading.leadingAnchor().constraintEqualToAnchor_constant_(
                    sidebar.leadingAnchor(), 20.0
                ),
                heading.topAnchor().constraintEqualToAnchor_constant_(
                    sidebar.topAnchor(), 46.0
                ),
                heading.trailingAnchor().constraintLessThanOrEqualToAnchor_constant_(
                    sidebar.trailingAnchor(), -16.0
                ),
                search_row.leadingAnchor().constraintEqualToAnchor_constant_(
                    sidebar.leadingAnchor(), 16.0
                ),
                search_row.trailingAnchor().constraintEqualToAnchor_constant_(
                    sidebar.trailingAnchor(), -16.0
                ),
                search_row.topAnchor().constraintEqualToAnchor_constant_(
                    heading.bottomAnchor(), 12.0
                ),
                search.heightAnchor().constraintGreaterThanOrEqualToConstant_(26.0),
                categories.leadingAnchor().constraintEqualToAnchor_constant_(
                    sidebar.leadingAnchor(), 10.0
                ),
                categories.trailingAnchor().constraintEqualToAnchor_constant_(
                    sidebar.trailingAnchor(), -10.0
                ),
                categories.topAnchor().constraintEqualToAnchor_constant_(
                    search_row.bottomAnchor(), 10.0
                ),
                no_results.leadingAnchor().constraintEqualToAnchor_constant_(
                    sidebar.leadingAnchor(), 20.0
                ),
                no_results.trailingAnchor().constraintLessThanOrEqualToAnchor_constant_(
                    sidebar.trailingAnchor(), -16.0
                ),
                no_results.topAnchor().constraintEqualToAnchor_constant_(
                    categories.bottomAnchor(), 12.0
                ),
                back_button.leadingAnchor().constraintEqualToAnchor_constant_(
                    sidebar.leadingAnchor(), 14.0
                ),
                back_button.bottomAnchor().constraintEqualToAnchor_constant_(
                    sidebar.bottomAnchor(), -12.0
                ),
            ]
        )
        return sidebar

    # ------------------------------------------------------------------ detail pane
    @objc.python_method
    def _build_detail(self) -> Any:
        detail = AppKit.NSView.alloc().initWithFrame_(
            AppKit.NSMakeRect(0.0, 0.0, _WINDOW_WIDTH - _SIDEBAR_WIDTH, _WINDOW_HEIGHT)
        )
        scroll = AppKit.NSScrollView.alloc().initWithFrame_(
            AppKit.NSMakeRect(0.0, 0.0, _WINDOW_WIDTH - _SIDEBAR_WIDTH, _WINDOW_HEIGHT)
        )
        scroll.setDrawsBackground_(False)
        scroll.setHasVerticalScroller_(True)
        scroll.setAutohidesScrollers_(True)
        scroll.setBorderType_(AppKit.NSNoBorder)
        scroll.setTranslatesAutoresizingMaskIntoConstraints_(False)
        detail.addSubview_(scroll)
        AppKit.NSLayoutConstraint.activateConstraints_(
            [
                scroll.leadingAnchor().constraintEqualToAnchor_(detail.leadingAnchor()),
                scroll.trailingAnchor().constraintEqualToAnchor_(detail.trailingAnchor()),
                scroll.topAnchor().constraintEqualToAnchor_(detail.topAnchor()),
                scroll.bottomAnchor().constraintEqualToAnchor_(detail.bottomAnchor()),
            ]
        )
        self._scroll = scroll

        self._pages["general"] = self._build_general_page()
        self._pages["controls"] = self._build_controls_page()
        self._pages["calibration"] = self._build_calibration_page()
        self._pages["permissions"] = self._build_permissions_page()
        self._pages["about"] = self._build_about_page()
        return detail

    @objc.python_method
    def _make_page_stack(self) -> Any:
        stack = _FlippedStackView.alloc().initWithFrame_(
            AppKit.NSMakeRect(0.0, 0.0, _WINDOW_WIDTH - _SIDEBAR_WIDTH, 10.0)
        )
        stack.setOrientation_(AppKit.NSUserInterfaceLayoutOrientationVertical)
        stack.setAlignment_(AppKit.NSLayoutAttributeLeading)
        stack.setSpacing_(14.0)
        stack.setEdgeInsets_(AppKit.NSEdgeInsetsMake(52.0, 32.0, 28.0, 32.0))
        return stack

    @objc.python_method
    def _make_page_heading(self, title: str, subtitle: str) -> Any:
        header = _vstack(4.0)
        title_label = _make_label(
            title,
            size=26.0,
            weight=AppKit.NSFontWeightBold,
            color=AppKit.NSColor.labelColor(),
        )
        subtitle_label = _make_label(
            subtitle, size=13.0, color=AppKit.NSColor.secondaryLabelColor()
        )
        header.addArrangedSubview_(title_label)
        header.addArrangedSubview_(subtitle_label)
        _pin_width(subtitle_label, header)
        return header

    @objc.python_method
    def _add_page_item(self, page: Any, view: Any) -> None:
        page.addArrangedSubview_(view)
        _pin_width(view, page, -64.0)

    @objc.python_method
    def _add_page_section(self, page: Any, heading: str | None, card: Any) -> None:
        section = _vstack(7.0)
        if heading:
            row = _hstack(0.0)
            row.setEdgeInsets_(AppKit.NSEdgeInsetsMake(0.0, 4.0, 0.0, 0.0))
            label = _make_label(
                heading,
                size=12.0,
                weight=AppKit.NSFontWeightSemibold,
                color=AppKit.NSColor.secondaryLabelColor(),
            )
            row.addArrangedSubview_(label)
            row.addArrangedSubview_(_make_spacer(1.0))
            section.addArrangedSubview_(row)
            _pin_width(row, section)
        section.addArrangedSubview_(card)
        _pin_width(card, section)
        self._add_page_item(page, section)

    @objc.python_method
    def _make_row(
        self,
        title: str,
        description: str,
        *,
        symbol: str | None = None,
        accessory: Any | None = None,
        wraps: bool = False,
        min_height: float = 46.0,
        title_size: float = 14.0,
    ) -> tuple[Any, Any, Any, Any]:
        row = _hstack(10.0)
        row.setEdgeInsets_(AppKit.NSEdgeInsetsMake(8.0, 16.0, 8.0, 16.0))
        row.heightAnchor().constraintGreaterThanOrEqualToConstant_(min_height).setActive_(True)
        icon = None
        if symbol:
            icon = _make_icon_view(symbol, 18.0, tint=AppKit.NSColor.secondaryLabelColor())
            row.addArrangedSubview_(icon)
        text_stack = _vstack(1.0)
        title_label = _make_label(
            title,
            size=title_size,
            weight=AppKit.NSFontWeightSemibold,
            color=AppKit.NSColor.labelColor(),
        )
        desc_label = _make_label(
            description,
            size=11.0,
            color=AppKit.NSColor.secondaryLabelColor(),
            wraps=wraps,
            max_lines=0 if wraps else 1,
        )
        desc_label.setToolTip_(description)
        text_stack.addArrangedSubview_(title_label)
        text_stack.addArrangedSubview_(desc_label)
        _pin_width(desc_label, text_stack)
        if wraps:
            try:
                text_stack.setContentHuggingPriority_forOrientation_(1.0, 0)
            except Exception:
                pass
            self._wrapping_labels.append(desc_label)
        row.addArrangedSubview_(text_stack)
        if not wraps:
            row.addArrangedSubview_(_make_spacer(8.0))
        elif accessory is not None:
            row.addArrangedSubview_(_make_spacer(8.0))
        if accessory is not None:
            row.addArrangedSubview_(accessory)
        return row, title_label, desc_label, icon

    @objc.python_method
    def _make_status_row(self, key: str) -> Any:
        value_label = _make_label(
            "",
            size=13.0,
            weight=AppKit.NSFontWeightMedium,
            color=AppKit.NSColor.secondaryLabelColor(),
            alignment=AppKit.NSTextAlignmentRight,
        )
        value_label.setContentCompressionResistancePriority_forOrientation_(
            AppKit.NSLayoutPriorityDefaultHigh, 0
        )
        row, title_label, desc_label, icon = self._make_row(
            _STATUS_TITLES.get(key, key),
            STATUS_DESCRIPTIONS.get(key, ""),
            symbol="circle",
            accessory=value_label,
        )
        self._row_views.setdefault(key, []).append(
            {
                "title": title_label,
                "description": desc_label,
                "value": value_label,
                "icon": icon,
            }
        )
        return row

    @objc.python_method
    def _make_switch_row(
        self, key: str, title: str, description: str, symbol: str, action: str
    ) -> Any:
        switch = AppKit.NSSwitch.alloc().initWithFrame_(AppKit.NSMakeRect(0.0, 0.0, 40.0, 22.0))
        switch.setTranslatesAutoresizingMaskIntoConstraints_(False)
        switch.setTarget_(self)
        switch.setAction_(action)
        row, _title_label, desc_label, _icon = self._make_row(
            title, description, symbol=symbol, accessory=switch
        )
        self._switches[key] = switch
        self._switch_captions[key] = desc_label
        return row

    @objc.python_method
    def _make_action_row(
        self,
        key: str,
        symbol: str,
        title: str,
        description: str,
        action: str,
        tooltip: str,
    ) -> Any:
        button = _make_button("開始", target=self, action=action, tooltip=tooltip, min_width=64.0)
        row, _title_label, desc_label, _icon = self._make_row(
            title, description, symbol=symbol, accessory=button
        )
        self._cal_buttons.append(button)
        self._cal_captions[key] = desc_label
        return row

    @objc.python_method
    def _make_link_value_row(self, title: str, description: str, value: str) -> Any:
        value_label = _make_label(
            value,
            size=12.0,
            color=AppKit.NSColor.secondaryLabelColor(),
            alignment=AppKit.NSTextAlignmentRight,
        )
        row, _t, _d, _i = self._make_row(title, description, accessory=value_label)
        return row

    @objc.python_method
    def _make_note_card(self, title: str, text: str, symbol: str = "info.circle") -> Any:
        box, inner = _make_card()
        row, _title_label, desc_label, _icon = self._make_row(
            title, text, symbol=symbol, wraps=True, min_height=44.0, title_size=13.0
        )
        _add_fill(inner, row)
        desc_label.setPreferredMaxLayoutWidth_(460.0)
        return box

    @objc.python_method
    def _build_hero_row(self) -> Any:
        hero = _hstack(14.0)
        hero.setEdgeInsets_(AppKit.NSEdgeInsetsMake(14.0, 16.0, 14.0, 16.0))
        icon = _make_app_icon_view(52.0)
        text_stack = _vstack(2.0)
        try:
            text_stack.setContentHuggingPriority_forOrientation_(1.0, 0)
        except Exception:
            pass
        name = _make_label(
            "Headmouse",
            size=16.0,
            weight=AppKit.NSFontWeightSemibold,
            color=AppKit.NSColor.labelColor(),
        )
        status_row = _hstack(6.0)
        self._header_symbol = _make_icon_view(
            "checkmark.circle.fill", 17.0, tint=_tone_color(TONE_NORMAL)
        )
        self._header_status = _make_label(
            "動作中",
            size=13.0,
            weight=AppKit.NSFontWeightSemibold,
            color=AppKit.NSColor.labelColor(),
        )
        status_row.addArrangedSubview_(self._header_symbol)
        status_row.addArrangedSubview_(self._header_status)
        status_row.addArrangedSubview_(_make_spacer(1.0))
        text_stack.addArrangedSubview_(name)
        text_stack.addArrangedSubview_(status_row)
        _pin_width(status_row, text_stack)
        self._header_detail = _make_label(
            "",
            size=11.0,
            color=AppKit.NSColor.secondaryLabelColor(),
            wraps=True,
            max_lines=3,
        )
        self._header_detail.setPreferredMaxLayoutWidth_(320.0)
        text_stack.addArrangedSubview_(self._header_detail)
        _pin_width(self._header_detail, text_stack)
        hero.addArrangedSubview_(icon)
        hero.addArrangedSubview_(text_stack)

        action_stack = _vstack(4.0, alignment=AppKit.NSLayoutAttributeCenterX)
        self._pause_button = _make_button(
            "一時停止",
            symbol="pause.fill",
            target=self,
            action="onPause:",
            tooltip="一時停止 / 再開",
            control_size=AppKit.NSControlSizeRegular,
            min_width=104.0,
        )
        action_stack.addArrangedSubview_(self._pause_button)
        self._pause_hotkey = _make_label(
            "",
            size=11.0,
            color=AppKit.NSColor.secondaryLabelColor(),
            alignment=AppKit.NSTextAlignmentCenter,
        )
        action_stack.addArrangedSubview_(self._pause_hotkey)
        hero.addArrangedSubview_(action_stack)
        return hero

    # ------------------------------------------------------------------ pages
    @objc.python_method
    def _build_general_page(self) -> Any:
        page = self._make_page_stack()
        self._add_page_item(
            page,
            self._make_page_heading("一般", "Headmouse の状態と基本操作を確認します。"),
        )
        hero_box, hero_inner = _make_card()
        _add_fill(hero_inner, self._build_hero_row())
        self._add_page_item(page, hero_box)

        status_box, status_inner = _make_card()
        for index, key in enumerate(_STATUS_KEYS):
            if index:
                _add_fill(status_inner, _make_inset_separator())
            _add_fill(status_inner, self._make_status_row(key))
        self._add_page_section(page, "状態", status_box)

        config_box, config_inner = _make_card()
        self._reload_button = _make_button(
            "再読み込み",
            target=self,
            action="onReload:",
            tooltip="設定ファイルとホットキーを読み込み直します",
            min_width=108.0,
        )
        reload_row, _t, _d, _i = self._make_row(
            "設定を再読み込み",
            "設定ファイルとホットキーを読み込み直します",
            symbol="arrow.clockwise",
            accessory=self._reload_button,
        )
        _add_fill(config_inner, reload_row)
        _add_fill(config_inner, _make_inset_separator())
        self._open_config_button = _make_button(
            "開く",
            target=self,
            action="onOpenConfig:",
            tooltip="config.json をテキストエディタで開きます",
            min_width=72.0,
        )
        open_row, _t, _d, _i = self._make_row(
            "設定ファイルを開く",
            "config.json をテキストエディタで開きます",
            symbol="doc.text",
            accessory=self._open_config_button,
        )
        _add_fill(config_inner, open_row)
        _add_fill(config_inner, _make_inset_separator())
        self._quit_button = _make_button(
            "終了",
            target=self,
            action="onQuit:",
            tooltip="Headmouse を終了します",
            min_width=72.0,
        )
        quit_row, _t, _d, _i = self._make_row(
            "Headmouse を終了",
            "カーソル制御を止めてアプリを終了します",
            symbol="power",
            accessory=self._quit_button,
        )
        _add_fill(config_inner, quit_row)
        self._add_page_section(page, "設定ファイル", config_box)
        return page

    @objc.python_method
    def _build_controls_page(self) -> Any:
        page = self._make_page_stack()
        self._add_page_item(
            page,
            self._make_page_heading(
                "操作", "マグネット吸着や入力ガードなど、実行中の動作を切り替えます。"
            ),
        )
        box, inner = _make_card()
        _add_fill(
            inner,
            self._make_switch_row(
                "magnet",
                "マグネット吸着",
                "近くの押せる要素に吸着",
                "pin",
                "onMagnetSwitch:",
            ),
        )
        _add_fill(inner, _make_inset_separator())
        _add_fill(
            inner,
            self._make_switch_row(
                "guard",
                "入力ガード",
                "他の入力で一時停止（2 秒）",
                "hand.point.up.left",
                "onGuardSwitch:",
            ),
        )
        _add_fill(inner, _make_inset_separator())
        _add_fill(
            inner,
            self._make_switch_row(
                "fine",
                "fine mode",
                "押している間だけゆっくり動かします",
                "tortoise",
                "onFineSwitch:",
            ),
        )
        self._add_page_section(page, "実行時トグル", box)
        self._add_page_section(
            page,
            None,
            self._make_note_card(
                "実行時トグルについて",
                "ここでの切り替えは実行中のみ有効で、設定ファイルには保存されません。"
                "Reload config または再起動で設定ファイルの値に戻ります。",
            ),
        )
        return page

    @objc.python_method
    def _build_calibration_page(self) -> Any:
        page = self._make_page_stack()
        self._add_page_item(
            page,
            self._make_page_heading(
                "キャリブレーション",
                "画面中央と可動域を測定して、頭の向きとカーソル位置を合わせます。",
            ),
        )
        status_box, status_inner = _make_card()
        _add_fill(status_inner, self._make_status_row("calibration"))
        self._add_page_section(page, "現在の状態", status_box)

        action_box, action_inner = _make_card()
        _add_fill(
            action_inner,
            self._make_action_row(
                "simple",
                "viewfinder",
                "簡易キャリブレーション",
                "画面中央を見て中立と範囲を合わせます",
                "onSimpleCalibrate:",
                "画面中央を見て中立と角度範囲を合わせます",
            ),
        )
        _add_fill(action_inner, _make_inset_separator())
        _add_fill(
            action_inner,
            self._make_action_row(
                "recenter",
                "scope",
                "リセンター",
                "角度範囲を保ったまま中立だけを合わせます",
                "onRecenter:",
                "角度範囲を保ったまま中立だけを合わせます",
            ),
        )
        _add_fill(action_inner, _make_inset_separator())
        _add_fill(
            action_inner,
            self._make_action_row(
                "full",
                "target",
                "5 点キャリブレーション",
                "中央・左右・上下の 5 点を測定します",
                "onFullCalibrate:",
                "中央・左右・上下の 5 点を測定して保存します",
            ),
        )
        self._add_page_section(page, "キャリブレーションを実行", action_box)
        self._add_page_section(
            page,
            None,
            self._make_note_card(
                "計測中の動作",
                "計測中はカーソル制御を一時停止します。音声と画面の案内に従って、"
                "中央や各端を見てください。",
            ),
        )
        return page

    @objc.python_method
    def _make_permission_row(
        self, key: str, title: str, detail: str, symbol: str
    ) -> Any:
        value_label = _make_label(
            "",
            size=12.0,
            weight=AppKit.NSFontWeightMedium,
            color=AppKit.NSColor.secondaryLabelColor(),
            alignment=AppKit.NSTextAlignmentRight,
        )
        button = _make_button(
            "システム設定を開く",
            target=self,
            action="onOpenPermission:",
            tooltip="システム設定のプライバシーとセキュリティを開きます",
            min_width=124.0,
        )
        button.setTag_(_PERMISSION_KEYS.index(key))
        access = _hstack(8.0)
        access.addArrangedSubview_(value_label)
        access.addArrangedSubview_(button)
        row, title_label, desc_label, icon = self._make_row(
            title, detail, symbol=symbol, accessory=access
        )
        self._permission_views[key] = {
            "title": title_label,
            "description": desc_label,
            "value": value_label,
            "icon": icon,
            "button": button,
        }
        return row

    @objc.python_method
    def _build_permissions_page(self) -> Any:
        page = self._make_page_stack()
        self._add_page_item(
            page,
            self._make_page_heading(
                "権限", "カメラやアクセシビリティなど、Headmouse が必要とする許可を確認します。"
            ),
        )
        box, inner = _make_card()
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
                _add_fill(inner, _make_inset_separator())
            _add_fill(inner, self._make_permission_row(key, title, detail, symbol))
        self._add_page_section(page, "許可の状態", box)
        self._add_page_section(
            page,
            None,
            self._make_note_card(
                "初回起動時の許可",
                "初回起動時はカメラとアクセシビリティの許可が必要です。許可を変更したあとは "
                "Headmouse を再起動してください。Headmouse.app から起動した場合は Headmouse "
                "アプリに、ターミナルから起動した場合は実行元のターミナルアプリに許可が必要です。",
            ),
        )
        return page

    @objc.python_method
    def _build_about_page(self) -> Any:
        page = self._make_page_stack()
        self._add_page_item(
            page,
            self._make_page_heading(
                "このアプリについて", "Headmouse のバージョンとライセンス情報です。"
            ),
        )
        hero = _vstack(6.0, alignment=AppKit.NSLayoutAttributeCenterX)
        hero.addArrangedSubview_(_make_app_icon_view(128.0))
        hero.addArrangedSubview_(
            _make_label(
                "Headmouse",
                size=24.0,
                weight=AppKit.NSFontWeightBold,
                color=AppKit.NSColor.labelColor(),
                alignment=AppKit.NSTextAlignmentCenter,
            )
        )
        hero.addArrangedSubview_(
            _make_label(
                f"バージョン {__version__}",
                size=12.0,
                color=AppKit.NSColor.secondaryLabelColor(),
                alignment=AppKit.NSTextAlignmentCenter,
            )
        )
        self._about_description = _make_label(
            "頭の向き（yaw / pitch）で macOS のカーソルを画面上の絶対位置に動かすアプリです。"
            "動かすのはカーソルだけで、クリックやスクロールは行いません。",
            size=12.0,
            color=AppKit.NSColor.secondaryLabelColor(),
            alignment=AppKit.NSTextAlignmentCenter,
            wraps=True,
            max_lines=0,
        )
        self._about_description.setPreferredMaxLayoutWidth_(440.0)
        hero.addArrangedSubview_(self._about_description)
        self._add_page_item(page, hero)

        info_box, info_inner = _make_card()
        _add_fill(
            info_inner,
            self._make_link_value_row("バージョン", "アプリのビルドバージョン", __version__),
        )
        _add_fill(info_inner, _make_inset_separator())
        _add_fill(
            info_inner,
            self._make_link_value_row(
                "顔モデル", "MediaPipe Face Landmarker（face_landmarker.task を同梱）", "MediaPipe"
            ),
        )
        _add_fill(info_inner, _make_inset_separator())
        _add_fill(
            info_inner,
            self._make_link_value_row(
                "ライセンス", "依存ライブラリはそれぞれのライセンスに従います", "オープンソース"
            ),
        )
        self._add_page_section(page, "アプリ情報", info_box)

        link_box, link_inner = _make_card()
        self._project_button = _make_button(
            "GitHub を開く",
            symbol="link",
            target=self,
            action="onOpenProject:",
            tooltip="GitHub のプロジェクトページをブラウザで開きます",
            min_width=108.0,
        )
        row, _t, _d, _i = self._make_row(
            "GitHub プロジェクト",
            "ソースコードや更新情報をブラウザで開きます",
            symbol="globe",
            accessory=self._project_button,
        )
        _add_fill(link_inner, row)
        self._add_page_section(page, "リンク", link_box)
        self._add_page_section(
            page,
            None,
            self._make_note_card(
                "プライバシー",
                "顔の映像と頭の向きはこの Mac 上だけで処理され、保存や送信は行いません。",
            ),
        )
        return page

    # ------------------------------------------------------------------ navigation
    @objc.python_method
    def select_page(self, key: str) -> None:
        page = self._pages.get(key)
        if page is None:
            return
        self._current_page_key = key
        for row_key, row in self._sidebar_rows.items():
            row.set_selected(row_key == key)
        scroll = self._scroll
        if scroll is not None:
            scroll.setDocumentView_(page)
            try:
                clip = scroll.contentView()
                clip.scrollToPoint_(AppKit.NSMakePoint(0.0, 0.0))
                scroll.reflectScrolledClipView_(clip)
            except Exception:
                log.debug("could not scroll the detail page to top", exc_info=True)
        self._layout_page(page)

    @objc.python_method
    def _prepare_page_widths(self, width: float) -> None:
        hero_text_width = max(180.0, width - 64.0 - 32.0 - 52.0 - 14.0 - 104.0 - 14.0)
        if self._header_detail is not None:
            self._header_detail.setPreferredMaxLayoutWidth_(hero_text_width)
        if self._about_description is not None:
            self._about_description.setPreferredMaxLayoutWidth_(
                max(240.0, min(460.0, width - 64.0 - 80.0))
            )
        note_width = max(200.0, width - 64.0 - 32.0 - 18.0 - 10.0)
        for label in self._wrapping_labels:
            try:
                label.setPreferredMaxLayoutWidth_(note_width)
            except Exception:
                pass

    @objc.python_method
    def _layout_page(self, page: Any | None) -> None:
        if page is None or self._scroll is None:
            return
        try:
            clip = self._scroll.contentView()
            width = max(320.0, float(clip.bounds().size.width))
            if width <= 320.0 and self._window is not None:
                width = max(320.0, float(self._window.frame().size.width) - _SIDEBAR_WIDTH)
            self._prepare_page_widths(width)
            page.setFrameSize_(AppKit.NSMakeSize(width, max(10.0, page.frame().size.height)))
            page.layoutSubtreeIfNeeded()
            fitted = float(page.fittingSize().height)
            page.setFrameSize_(AppKit.NSMakeSize(width, max(1.0, fitted)))
            page.layoutSubtreeIfNeeded()
        except Exception:
            log.debug("could not lay out the detail page", exc_info=True)

    @objc.python_method
    def _layout_scroll_content(self) -> None:
        if self._window is None:
            return
        try:
            self._window.contentView().layoutSubtreeIfNeeded()
        except Exception:
            log.debug("could not lay out the window", exc_info=True)
        self._layout_page(self._pages.get(self._current_page_key))

    @objc.python_method
    def _sidebar_filter(self, query: str) -> None:
        allowed = set(filter_sidebar_categories(query))
        for key, row in self._sidebar_rows.items():
            row.setHidden_(key not in allowed)
        if self._no_results_label is not None:
            self._no_results_label.setHidden_(bool(allowed) or not query.strip())
        if allowed and self._current_page_key not in allowed:
            for category in SIDEBAR_CATEGORIES:
                if category.key in allowed:
                    self.select_page(category.key)
                    break

    # ------------------------------------------------------------------ AppKit window delegate
    def windowDidResize_(self, _notification: Any) -> None:  # pragma: no cover - AppKit
        self._layout_scroll_content()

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
            self._header_symbol.setImage_(_symbol_image(header.symbol, 15.0))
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
            image = _symbol_image(header.button_symbol, 13.0)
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
            views = self._row_views.get(row.key, [])
            for entry in views:
                entry["title"].setStringValue_(row.title)
                entry["description"].setStringValue_(row.description)
                entry["description"].setToolTip_(row.description)
                entry["value"].setStringValue_(row.value)
                entry["value"].setTextColor_(_value_color(row.tone))
                entry["value"].setToolTip_(row.value)
                icon = entry["icon"]
                if icon is not None:
                    icon.setImage_(_symbol_image(row.symbol, 15.0))
                    try:
                        icon.setContentTintColor_(_row_icon_color(row.tone))
                    except Exception:
                        pass

    @objc.python_method
    def _apply_actions(self, snapshot: WindowSnapshot) -> None:
        can_control = bool(snapshot.can_control)
        magnet_switch = self._switches.get("magnet")
        if magnet_switch is not None:
            magnet_switch.setState_(1 if snapshot.magnet_enabled else 0)
            magnet_switch.setEnabled_(can_control)
        guard_switch = self._switches.get("guard")
        if guard_switch is not None:
            guard_switch.setState_(1 if snapshot.guard_enabled else 0)
            guard_switch.setEnabled_(can_control)
        fine_switch = self._switches.get("fine")
        if fine_switch is not None:
            fine_switch.setState_(1 if snapshot.fine_mode_on else 0)
            fine_switch.setEnabled_(can_control)

        magnet_caption = self._switch_captions.get("magnet")
        if magnet_caption is not None:
            magnet_caption.setStringValue_(snapshot.magnet_caption)
            magnet_caption.setToolTip_(snapshot.magnet_caption)
        guard_caption = self._switch_captions.get("guard")
        if guard_caption is not None:
            guard_caption.setStringValue_(snapshot.guard_caption)
            guard_caption.setToolTip_(snapshot.guard_caption)
        fine_caption = self._switch_captions.get("fine")
        if fine_caption is not None:
            text = "押している間だけゆっくり動かします"
            if snapshot.fine_hotkey:
                text = f"{text}（{snapshot.fine_hotkey}）"
            fine_caption.setStringValue_(text)
            fine_caption.setToolTip_(text)

        for button in self._cal_buttons:
            button.setEnabled_(can_control)
        simple = self._cal_captions.get("simple")
        recenter = self._cal_captions.get("recenter")
        simple_text = "画面中央を見て中立と範囲を合わせます"
        recenter_text = "角度範囲を保ったまま中立だけを合わせます"
        if snapshot.simple_hotkey:
            simple_text = f"{simple_text}（{snapshot.simple_hotkey}）"
        if snapshot.recenter_hotkey:
            recenter_text = f"{recenter_text}（{snapshot.recenter_hotkey}）"
        if simple is not None:
            simple.setStringValue_(simple_text)
            simple.setToolTip_(simple_text)
        if recenter is not None:
            recenter.setStringValue_(recenter_text)
            recenter.setToolTip_(recenter_text)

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
            icon = views.get("icon")
            if icon is not None:
                try:
                    icon.setContentTintColor_(
                        AppKit.NSColor.secondaryLabelColor()
                        if row.granted is True
                        else _row_icon_color(row.tone)
                    )
                except Exception:
                    pass
            button = views["button"]
            button.setEnabled_(bool(row.settings_url))
            if not row.settings_url:
                button.setTitle_("利用できません")
            else:
                button.setTitle_("システム設定を開く")
                button.setToolTip_("システム設定のプライバシーとセキュリティを開きます")

    # ------------------------------------------------------------------ AppKit actions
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

    def onFineSwitch_(self, sender: Any) -> None:
        try:
            enabled = bool(sender.state())
        except Exception:
            enabled = False
        self._invoke(self._actions.set_fine_mode, enabled)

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

    def onOpenProject_(self, _sender: Any) -> None:
        self._invoke(self._actions.open_project)

    def onBackToApp_(self, _sender: Any) -> None:
        try:
            if self._window is not None:
                self._window.performClose_(None)
        except Exception:
            log.debug("could not close the main window", exc_info=True)

    def onSearch_(self, sender: Any) -> None:
        try:
            query = str(sender.stringValue() or "")
        except Exception:
            query = ""
        self._sidebar_filter(query)


def create_main_window(actions: WindowActions) -> MainWindowController:
    """Construct the AppKit settings window (must be called on the main thread)."""
    controller = MainWindowController.alloc().init()
    controller._setup(actions)
    return controller
