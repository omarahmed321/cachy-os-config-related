#!/usr/bin/env python3
"""Interactive GTK4 + Libadwaita monitor alignment tool for Hyprland."""

import argparse
import copy
import json
import os
import re
import subprocess
import sys
from dataclasses import dataclass, field
from typing import Dict, List, Optional, Tuple

import gi

gi.require_version("Gtk", "4.0")
gi.require_version("Adw", "1")
from gi.repository import Adw, Gdk, GLib, Gtk  # noqa: E402

MONITORS_CONF = os.path.expanduser("~/.config/hypr/monitors.conf")
HYPRCTL_BIN = "/usr/bin/hyprctl" if os.path.exists("/usr/bin/hyprctl") else "hyprctl"

CSS_STYLE = """
window {
    background-color: #0e1116;
    color: #e6edf3;
}
.header-title {
    font-size: 17px;
    font-weight: 800;
    color: #f0f6fc;
}
.header-sub {
    font-size: 12px;
    color: #8b949e;
}
.canvas-card {
    background-color: #131821;
    border: 1px solid rgba(139, 148, 158, 0.22);
    border-radius: 14px;
    padding: 8px;
}
.panel-card {
    background-color: #161b24;
    border: 1px solid rgba(139, 148, 158, 0.20);
    border-radius: 14px;
    padding: 12px 14px;
}
.panel-card-anchor {
    background-color: #141d24;
    border: 1px solid rgba(52, 211, 153, 0.42);
    border-radius: 14px;
    padding: 12px 14px;
}
.panel-title {
    font-size: 14px;
    font-weight: 700;
    color: #f0f6fc;
}
.panel-meta {
    font-size: 11px;
    color: #8b949e;
}
.badge-anchor {
    background-color: rgba(52, 211, 153, 0.16);
    color: #34d399;
    border-radius: 999px;
    padding: 2px 9px;
    font-size: 11px;
    font-weight: 700;
}
.badge-side {
    background-color: rgba(56, 189, 248, 0.16);
    color: #38bdf8;
    border-radius: 999px;
    padding: 2px 9px;
    font-size: 11px;
    font-weight: 700;
}
.offset-readout {
    font-family: monospace;
    font-size: 13px;
    font-weight: 700;
    color: #7dd3fc;
}
.nudge-btn {
    min-width: 44px;
    min-height: 28px;
    padding: 2px 8px;
    font-size: 12px;
    font-weight: 600;
}
.status-ok {
    color: #34d399;
    font-size: 12px;
    font-weight: 600;
}
.status-warn {
    color: #fbbf24;
    font-size: 12px;
    font-weight: 600;
}
.status-err {
    color: #f87171;
    font-size: 12px;
    font-weight: 600;
}
"""

TRANSFORM_OPTIONS = [
    (0, "0° (أفقي عادي)"),
    (1, "90° (طولي - يمين)"),
    (2, "180° (مقلوب)"),
    (3, "270° (طولي - يسار)"),
]


@dataclass
class MonitorState:
    name: str
    model: str
    width: int
    height: int
    hz: str
    scale: float
    transform: int
    x: int
    y: int
    focused: bool = False
    available_hz: List[str] = field(default_factory=list)
    available_modes: Dict[str, List[str]] = field(default_factory=dict)
    offset_y: int = 0

    def logical_size(self) -> Tuple[int, int]:
        scale = self.scale if self.scale > 0 else 1.0
        w = self.width / scale
        h = self.height / scale
        if self.transform in (1, 3):
            w, h = h, w
        return max(1, int(round(w))), max(1, int(round(h)))


def format_hz_label(hz_val: float) -> str:
    if abs(hz_val - round(hz_val)) < 0.08:
        return str(int(round(hz_val)))
    return f"{hz_val:.2f}".rstrip("0").rstrip(".")


def parse_available_modes(modes: List[str]) -> Dict[str, List[str]]:
    grouped: Dict[str, List[str]] = {}
    for entry in modes:
        match = re.match(r"^(\d+x\d+)@([\d.]+)(?:Hz)?$", str(entry).strip())
        if not match:
            continue
        res, hz_raw = match.group(1), match.group(2)
        try:
            hz_str = format_hz_label(float(hz_raw))
        except ValueError:
            hz_str = hz_raw
        grouped.setdefault(res, [])
        if hz_str not in grouped[res]:
            grouped[res].append(hz_str)
    for res, rates in grouped.items():
        grouped[res] = sorted(rates, key=lambda v: float(v), reverse=True)
    return grouped


def load_hyprland_monitors() -> List[MonitorState]:
    raw = subprocess.check_output([HYPRCTL_BIN, "monitors", "-j"], text=True)
    data = json.loads(raw)
    monitors: List[MonitorState] = []
    for item in data:
        if item.get("disabled"):
            continue
        width = int(item.get("width", 1920))
        height = int(item.get("height", 1080))
        hz_str = format_hz_label(float(item.get("refreshRate", 60.0)))
        res_key = f"{width}x{height}"
        modes = parse_available_modes(item.get("availableModes", []))
        avail_hz = modes.get(res_key, [hz_str])
        if hz_str not in avail_hz:
            avail_hz = sorted([hz_str] + avail_hz, key=lambda v: float(v), reverse=True)
        monitors.append(
            MonitorState(
                name=str(item.get("name", "")),
                model=str(item.get("model") or item.get("description") or "Monitor"),
                width=width,
                height=height,
                hz=hz_str,
                scale=float(item.get("scale", 1.0) or 1.0),
                transform=int(item.get("transform", 0) or 0),
                x=int(item.get("x", 0) or 0),
                y=int(item.get("y", 0) or 0),
                focused=bool(item.get("focused", False)),
                available_hz=avail_hz,
                available_modes=modes,
            )
        )
    monitors.sort(key=lambda m: (m.x, m.y, m.name))
    return monitors


def pick_default_anchor_index(monitors: List[MonitorState]) -> int:
    if len(monitors) >= 3:
        return len(monitors) // 2
    for idx, mon in enumerate(monitors):
        if mon.focused:
            return idx
    return 0


def sync_offsets_from_positions(monitors: List[MonitorState], anchor_idx: int) -> None:
    if not monitors:
        return
    anchor_idx = max(0, min(anchor_idx, len(monitors) - 1))
    anchor_y = monitors[anchor_idx].y
    for idx, mon in enumerate(monitors):
        mon.offset_y = 0 if idx == anchor_idx else (mon.y - anchor_y)


def compute_normalized_positions(
    monitors: List[MonitorState], anchor_idx: int
) -> List[Tuple[int, int]]:
    """Compute tight left-to-right X coordinates and Y>=0 coordinates relative to anchor."""
    if not monitors:
        return []
    anchor_idx = max(0, min(anchor_idx, len(monitors) - 1))
    raw_ys = [0 if idx == anchor_idx else int(mon.offset_y) for idx, mon in enumerate(monitors)]
    min_y = min(raw_ys)
    xs: List[int] = []
    cur_x = 0
    for mon in monitors:
        xs.append(cur_x)
        lw, _ = mon.logical_size()
        cur_x += lw
    return [(xs[idx], raw_ys[idx] - min_y) for idx in range(len(monitors))]


def extract_preserved_workspace_lines(conf_path: str) -> List[str]:
    if not os.path.exists(conf_path):
        return []
    preserved: List[str] = []
    try:
        with open(conf_path, "r", encoding="utf-8") as fh:
            for line in fh:
                stripped = line.strip()
                if stripped.startswith("workspace"):
                    preserved.append(line.rstrip("\n"))
    except OSError:
        return []
    return preserved


def default_workspace_lines(monitors: List[MonitorState], anchor_idx: int) -> List[str]:
    if not monitors:
        return []
    anchor = monitors[anchor_idx].name
    lines = [f"workspace = 1, monitor:{anchor}, default:true"]
    for ws in range(2, 9):
        lines.append(f"workspace = {ws}, monitor:{anchor}")
    next_ws = 9
    for idx, mon in enumerate(monitors):
        if idx == anchor_idx:
            continue
        lines.append(f"workspace = {next_ws}, monitor:{mon.name}, default:true")
        next_ws += 1
    return lines


def format_scale(scale: float) -> str:
    if abs(scale - round(scale)) < 0.01:
        return str(int(round(scale)))
    return f"{scale:.2f}".rstrip("0").rstrip(".")


def build_monitors_conf_text(
    monitors: List[MonitorState],
    anchor_idx: int,
    workspace_lines: Optional[List[str]] = None,
) -> str:
    positions = compute_normalized_positions(monitors, anchor_idx)
    roles = []
    for idx, mon in enumerate(monitors):
        if len(monitors) >= 3:
            if idx == 0:
                tag = "Left"
            elif idx == anchor_idx:
                tag = "Center/Main"
            elif idx == len(monitors) - 1:
                tag = "Right"
            else:
                tag = f"Display {idx + 1}"
        else:
            tag = "Main" if idx == anchor_idx else "Side"
        rot = " Portrait" if mon.transform in (1, 3) else ""
        roles.append(f"{tag}={mon.name} ({mon.hz}Hz{rot})")

    lines = [
        "# █▀▄▀█\u2003█▀█\u2003█▄░█\u2003█\u2003▀█▀\u2003█▀█\u2003█▀█\u2003█▀",
        "# █░▀░█\u2003█▄█\u2003█░▀█\u2003█\u2003░█░\u2003█▄█\u2003█▀▄\u2003▄█",
        f"# Configured: {', '.join(roles)}",
        "",
    ]
    for idx, mon in enumerate(monitors):
        px, py = positions[idx]
        lines.append(
            f"monitor = {mon.name},{mon.width}x{mon.height}@{mon.hz},"
            f"{px}x{py},{format_scale(mon.scale)},transform,{mon.transform}"
        )

    ws_out = workspace_lines if workspace_lines else default_workspace_lines(monitors, anchor_idx)
    if ws_out:
        lines.append("")
        lines.append("# Workspace Rules")
        lines.extend(ws_out)

    lines.append("")
    return "\n".join(lines)


class MonitorLayoutCanvas(Gtk.DrawingArea):
    """Interactive visual diagram of monitors allowing click selection and vertical drag."""

    def __init__(self, app_window: "MonitorLayoutWindow"):
        super().__init__()
        self.app_window = app_window
        self.set_hexpand(True)
        self.set_vexpand(False)
        self.set_size_request(-1, 290)
        self.set_draw_func(self._on_draw)

        self._rects: List[Tuple[int, float, float, float, float]] = []
        self._scale_factor: float = 0.1
        self._drag_mon_idx: Optional[int] = None
        self._drag_start_offset: int = 0
        self._did_drag: bool = False

        drag = Gtk.GestureDrag()
        drag.connect("drag-begin", self._on_drag_begin)
        drag.connect("drag-update", self._on_drag_update)
        drag.connect("drag-end", self._on_drag_end)
        self.add_controller(drag)

        click = Gtk.GestureClick()
        click.connect("pressed", self._on_click_pressed)
        self.add_controller(click)

    def _hit_test(self, x: float, y: float) -> Optional[int]:
        for idx, rx, ry, rw, rh in reversed(self._rects):
            if rx <= x <= rx + rw and ry <= y <= ry + rh:
                return idx
        return None

    def _on_click_pressed(self, _gesture, _n_press, x: float, y: float) -> None:
        idx = self._hit_test(x, y)
        if idx is not None:
            self.app_window.select_monitor(idx)

    def _on_drag_begin(self, _gesture, x: float, y: float) -> None:
        idx = self._hit_test(x, y)
        self._did_drag = False
        if idx is None:
            self._drag_mon_idx = None
            return
        self.app_window.select_monitor(idx)
        if idx == self.app_window.anchor_idx:
            self._drag_mon_idx = None
            return
        self._drag_mon_idx = idx
        self._drag_start_offset = self.app_window.monitors[idx].offset_y

    def _on_drag_update(self, _gesture, _dx: float, dy: float) -> None:
        if self._drag_mon_idx is None or self._scale_factor <= 0:
            return
        self._did_drag = True
        delta_px = int(round(dy / self._scale_factor))
        new_offset = self._drag_start_offset + delta_px
        new_offset = max(-1600, min(1600, new_offset))

        # Magnetic snap (within 18 logical px) to Top, Middle, or Bottom of Center monitor
        anchor_mon = self.app_window.monitors[self.app_window.anchor_idx]
        side_mon = self.app_window.monitors[self._drag_mon_idx]
        _, ah = anchor_mon.logical_size()
        _, sh = side_mon.logical_size()
        snap_targets = [0, (ah - sh) // 2, ah - sh]
        for target in snap_targets:
            if abs(new_offset - target) <= 18:
                new_offset = target
                break

        self.app_window.set_monitor_offset(self._drag_mon_idx, new_offset, trigger_auto=False)

    def _on_drag_end(self, _gesture, _dx: float, _dy: float) -> None:
        if self._drag_mon_idx is not None and self._did_drag:
            self.app_window.schedule_auto_apply()
        self._drag_mon_idx = None
        self._did_drag = False

    def _rounded_rect(self, cr, x: float, y: float, w: float, h: float, r: float) -> None:
        r = min(r, w / 2.0, h / 2.0)
        cr.new_sub_path()
        cr.arc(x + w - r, y + r, r, -1.5708, 0.0)
        cr.arc(x + w - r, y + h - r, r, 0.0, 1.5708)
        cr.arc(x + r, y + h - r, r, 1.5708, 3.1416)
        cr.arc(x + r, y + r, r, 3.1416, 4.7124)
        cr.close_path()

    def _on_draw(self, _area, cr, width: int, height: int) -> None:
        cr.set_source_rgba(0.075, 0.094, 0.129, 1.0)
        cr.paint()

        monitors = self.app_window.monitors
        anchor_idx = self.app_window.anchor_idx
        selected_idx = self.app_window.selected_idx
        if not monitors:
            return

        positions = compute_normalized_positions(monitors, anchor_idx)
        logical_sizes = [m.logical_size() for m in monitors]

        total_w = max(pos[0] + sz[0] for pos, sz in zip(positions, logical_sizes))
        total_h = max(pos[1] + sz[1] for pos, sz in zip(positions, logical_sizes))
        total_w = max(total_w, 1)
        total_h = max(total_h, 1)

        pad_x = 36.0
        pad_y = 34.0
        avail_w = max(50.0, width - 2 * pad_x)
        avail_h = max(50.0, height - 2 * pad_y)
        scale = min(avail_w / total_w, avail_h / total_h)
        self._scale_factor = scale

        draw_w = total_w * scale
        draw_h = total_h * scale
        origin_x = (width - draw_w) / 2.0
        origin_y = (height - draw_h) / 2.0

        # Draw reference guide lines across the canvas for the Center/Anchor monitor
        ax, ay = positions[anchor_idx]
        _, ah = logical_sizes[anchor_idx]
        cr.save()
        cr.set_dash([5.0, 5.0])
        cr.set_line_width(1.0)
        for frac, alpha in ((0.0, 0.28), (0.5, 0.18), (1.0, 0.28)):
            gy = origin_y + (ay + ah * frac) * scale
            cr.set_source_rgba(0.20, 0.83, 0.60, alpha)
            cr.move_to(pad_x * 0.5, gy)
            cr.line_to(width - pad_x * 0.5, gy)
            cr.stroke()
        cr.restore()

        self._rects = []
        for idx, mon in enumerate(monitors):
            px, py = positions[idx]
            lw, lh = logical_sizes[idx]
            rx = origin_x + px * scale + 2.0
            ry = origin_y + py * scale + 2.0
            rw = max(24.0, lw * scale - 4.0)
            rh = max(24.0, lh * scale - 4.0)
            self._rects.append((idx, rx, ry, rw, rh))

            is_anchor = idx == anchor_idx
            is_selected = idx == selected_idx

            self._rounded_rect(cr, rx, ry, rw, rh, 10.0)
            if is_anchor:
                cr.set_source_rgba(0.09, 0.20, 0.18, 0.92)
            elif is_selected:
                cr.set_source_rgba(0.11, 0.20, 0.31, 0.95)
            else:
                cr.set_source_rgba(0.13, 0.16, 0.22, 0.90)
            cr.fill_preserve()

            if is_selected:
                cr.set_source_rgba(0.22, 0.74, 0.97, 0.95)
                cr.set_line_width(2.4)
            elif is_anchor:
                cr.set_source_rgba(0.20, 0.83, 0.60, 0.85)
                cr.set_line_width(2.0)
            else:
                cr.set_source_rgba(0.55, 0.60, 0.68, 0.45)
                cr.set_line_width(1.4)
            cr.stroke()

            # Role label + monitor name
            if len(monitors) >= 3:
                role = "الشمال" if idx == 0 else ("الوسط (الأساسية)" if is_anchor else "اليمين" if idx == len(monitors) - 1 else f"شاشة {idx + 1}")
            else:
                role = "الأساسية" if is_anchor else "الجانبية"

            cr.select_font_face("Sans", 0, 1)
            cr.set_font_size(12.5)
            cr.set_source_rgba(0.95, 0.97, 1.0, 0.96)
            label1 = f"{mon.name} • {role}"
            ext1 = cr.text_extents(label1)
            cx = rx + rw / 2.0
            cy = ry + rh / 2.0
            cr.move_to(cx - ext1.width / 2.0, cy - 10.0)
            cr.show_text(label1)

            cr.select_font_face("Sans", 0, 0)
            cr.set_font_size(11.0)
            cr.set_source_rgba(0.72, 0.80, 0.88, 0.90)
            label2 = f"{lw}×{lh} @ {mon.hz}Hz"
            ext2 = cr.text_extents(label2)
            cr.move_to(cx - ext2.width / 2.0, cy + 8.0)
            cr.show_text(label2)

            cr.set_font_size(10.5)
            if is_anchor:
                cr.set_source_rgba(0.20, 0.83, 0.60, 0.95)
                label3 = f"مرجع (Pos {px}x{py})"
            else:
                sign = "+" if mon.offset_y > 0 else ""
                direction = "فوق ↑" if mon.offset_y < 0 else ("تحت ↓" if mon.offset_y > 0 else "محاذاة 0")
                cr.set_source_rgba(0.49, 0.83, 0.99, 0.95)
                label3 = f"Offset: {sign}{mon.offset_y}px ({direction}) | {px}x{py}"
            ext3 = cr.text_extents(label3)
            cr.move_to(cx - ext3.width / 2.0, cy + 25.0)
            cr.show_text(label3)


class MonitorCardWidgets:
    def __init__(self):
        self.container: Optional[Gtk.Box] = None
        self.scale: Optional[Gtk.Scale] = None
        self.spin: Optional[Gtk.SpinButton] = None
        self.readout_label: Optional[Gtk.Label] = None
        self.pos_label: Optional[Gtk.Label] = None
        self.transform_dd: Optional[Gtk.DropDown] = None
        self.hz_dd: Optional[Gtk.DropDown] = None


class MonitorLayoutWindow(Adw.ApplicationWindow):
    def __init__(self, app: Adw.Application):
        super().__init__(application=app, title="تظبيط أماكن الشاشات — Hyprland Monitor Layout")
        self.set_default_size(1140, 790)

        self.monitors: List[MonitorState] = load_hyprland_monitors()
        if not self.monitors:
            raise RuntimeError("No active monitors returned by hyprctl monitors -j")

        self.anchor_idx: int = pick_default_anchor_index(self.monitors)
        sync_offsets_from_positions(self.monitors, self.anchor_idx)
        self.selected_idx: int = 0

        self.initial_monitors: List[MonitorState] = copy.deepcopy(self.monitors)
        self.initial_anchor_idx: int = self.anchor_idx
        self.workspace_lines: List[str] = extract_preserved_workspace_lines(MONITORS_CONF)

        self._updating_ui: bool = False
        self._auto_apply_timer_id: Optional[int] = None
        self.cards: Dict[int, MonitorCardWidgets] = {}

        self._apply_css()
        self._build_ui()
        self._refresh_all_views()

    def _apply_css(self) -> None:
        provider = Gtk.CssProvider()
        provider.load_from_string(CSS_STYLE)
        Gtk.StyleContext.add_provider_for_display(
            Gdk.Display.get_default(), provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION
        )

    def _build_ui(self) -> None:
        root = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=0)

        header = Adw.HeaderBar()
        title_box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=1)
        t_lbl = Gtk.Label(label="ترتيب ومحاذاة الشاشات (يمين / شمال بالنسبة للي في النص)")
        t_lbl.add_css_class("header-title")
        s_lbl = Gtk.Label(
            label="اسحب أي شاشة جانبية في الرسمة لفوق/تحت أو استخدم الأسهم والـ Presets — كل شاشة ليها تحكم منفصل"
        )
        s_lbl.add_css_class("header-sub")
        title_box.append(t_lbl)
        title_box.append(s_lbl)
        header.set_title_widget(title_box)
        root.append(header)

        scroll = Gtk.ScrolledWindow()
        scroll.set_vexpand(True)
        content = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=12)
        content.set_margin_top(12)
        content.set_margin_bottom(14)
        content.set_margin_start(16)
        content.set_margin_end(16)

        # Canvas Card
        canvas_card = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=6)
        canvas_card.add_css_class("canvas-card")
        self.canvas = MonitorLayoutCanvas(self)
        canvas_card.append(self.canvas)

        legend = Gtk.Label(
            label="💡 الخطوط الخضراء المنقطة بتوضح فوق / نص / تحت الشاشة الأساسية عشان تحاذي الشاشات الجانبية بالملي (كمان فيها Snap تلقائي)"
        )
        legend.add_css_class("panel-meta")
        canvas_card.append(legend)
        content.append(canvas_card)

        # Per-monitor cards row
        self.cards_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=12)
        self.cards_row.set_homogeneous(True)
        self._populate_cards_row()
        content.append(self.cards_row)

        # Bottom toolbar
        actions_card = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=10)
        actions_card.add_css_class("panel-card")

        self.auto_apply_switch = Gtk.Switch()
        self.auto_apply_switch.set_active(False)
        self.auto_apply_switch.set_valign(Gtk.Align.CENTER)
        auto_lbl = Gtk.Label(label="تطبيق مباشر تلقائي (Live Preview)")
        auto_lbl.set_valign(Gtk.Align.CENTER)

        actions_card.append(self.auto_apply_switch)
        actions_card.append(auto_lbl)

        self.status_label = Gtk.Label(label="جاهز — عدّل اليمين والشمال واضغط تطبيق وحفظ")
        self.status_label.set_hexpand(True)
        self.status_label.set_xalign(0.5)
        self.status_label.add_css_class("status-ok")
        actions_card.append(self.status_label)

        revert_btn = Gtk.Button(label="↩ تراجع للأصل")
        revert_btn.connect("clicked", self._on_revert_clicked)
        actions_card.append(revert_btn)

        apply_btn = Gtk.Button(label="✅ تطبيق وحفظ (Apply & Save)")
        apply_btn.add_css_class("suggested-action")
        apply_btn.connect("clicked", self._on_apply_clicked)
        actions_card.append(apply_btn)

        content.append(actions_card)
        scroll.set_child(content)
        root.append(scroll)
        self.set_content(root)

    def _role_title(self, idx: int) -> str:
        if len(self.monitors) >= 3:
            if idx == 0:
                return "الشاشة الشمال"
            if idx == self.anchor_idx:
                return "الشاشة اللي في النص (الأساسية)"
            if idx == len(self.monitors) - 1:
                return "الشاشة اليمين"
            return f"شاشة {idx + 1}"
        return "الشاشة الأساسية" if idx == self.anchor_idx else "الشاشة الجانبية"

    def _populate_cards_row(self) -> None:
        while child := self.cards_row.get_first_child():
            self.cards_row.remove(child)
        self.cards.clear()

        for idx, mon in enumerate(self.monitors):
            is_anchor = idx == self.anchor_idx
            widgets = MonitorCardWidgets()

            card = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=8)
            card.add_css_class("panel-card-anchor" if is_anchor else "panel-card")
            widgets.container = card

            # Header Row
            top_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=6)
            title = Gtk.Label(label=f"{self._role_title(idx)}")
            title.add_css_class("panel-title")
            title.set_hexpand(True)
            title.set_xalign(0.0)
            top_row.append(title)

            badge = Gtk.Label(label="مرجع 0px" if is_anchor else mon.name)
            badge.add_css_class("badge-anchor" if is_anchor else "badge-side")
            top_row.append(badge)
            card.append(top_row)

            meta = Gtk.Label(label=f"{mon.name} • {mon.model} ({mon.width}×{mon.height})")
            meta.add_css_class("panel-meta")
            meta.set_xalign(0.0)
            meta.set_ellipsize(3)
            card.append(meta)

            # Move Left / Right order + Make Center Anchor
            order_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=6)
            btn_left = Gtk.Button(label="◀ شمال")
            btn_left.set_sensitive(idx > 0)
            btn_left.connect("clicked", lambda _b, i=idx: self._swap_monitors(i, i - 1))
            btn_right = Gtk.Button(label="يمين ▶")
            btn_right.set_sensitive(idx < len(self.monitors) - 1)
            btn_right.connect("clicked", lambda _b, i=idx: self._swap_monitors(i, i + 1))
            btn_anchor = Gtk.Button(label="تثبيت كمرجع" if not is_anchor else "★ الشاشة المرجع")
            btn_anchor.set_sensitive(not is_anchor)
            btn_anchor.set_hexpand(True)
            btn_anchor.connect("clicked", lambda _b, i=idx: self._set_anchor(i))
            order_row.append(btn_left)
            order_row.append(btn_anchor)
            order_row.append(btn_right)
            card.append(order_row)

            # Vertical Position Controls (only active for Left / Right side monitors)
            if not is_anchor:
                readout_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=6)
                readout_lbl = Gtk.Label()
                readout_lbl.add_css_class("offset-readout")
                readout_lbl.set_hexpand(True)
                readout_lbl.set_xalign(0.0)
                widgets.readout_label = readout_lbl

                adj_spin = Gtk.Adjustment(value=mon.offset_y, lower=-1600, upper=1600, step_increment=10, page_increment=50)
                spin = Gtk.SpinButton(adjustment=adj_spin, climb_rate=1.0, digits=0)
                spin.set_width_chars(6)
                spin.connect("value-changed", self._make_spin_cb(idx))
                widgets.spin = spin

                readout_row.append(readout_lbl)
                readout_row.append(spin)
                card.append(readout_row)

                adj_scale = Gtk.Adjustment(value=mon.offset_y, lower=-1500, upper=1500, step_increment=10, page_increment=50)
                scale = Gtk.Scale(orientation=Gtk.Orientation.HORIZONTAL, adjustment=adj_scale)
                scale.set_draw_value(False)
                scale.set_hexpand(True)
                scale.add_mark(0, Gtk.PositionType.BOTTOM, "0")
                scale.connect("value-changed", self._make_scale_cb(idx))
                widgets.scale = scale
                card.append(scale)

                # Nudge buttons (- فوق / + تحت)
                nudge_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=4)
                nudge_row.set_homogeneous(True)
                for delta, text in ((-50, "↑ -50"), (-10, "↑ -10"), (10, "↓ +10"), (50, "↓ +50")):
                    nb = Gtk.Button(label=text)
                    nb.add_css_class("nudge-btn")
                    nb.connect("clicked", lambda _b, i=idx, d=delta: self._nudge_offset(i, d))
                    nudge_row.append(nb)
                card.append(nudge_row)

                # Preset Alignment Relative to Center
                preset_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=4)
                preset_row.set_homogeneous(True)
                for mode, text in (("top", "محاذاة فوق"), ("middle", "في النص"), ("bottom", "محاذاة تحت")):
                    pb = Gtk.Button(label=text)
                    pb.add_css_class("nudge-btn")
                    pb.connect("clicked", lambda _b, i=idx, m=mode: self._align_preset(i, m))
                    preset_row.append(pb)
                card.append(preset_row)
            else:
                anchor_info = Gtk.Label(
                    label="دي الشاشة المرجع (Center Anchor).\nاليمين والشمال بيتحركوا فوق/تحت بالنسبة لها.",
                    justify=Gtk.Justification.CENTER,
                )
                anchor_info.add_css_class("panel-meta")
                anchor_info.set_vexpand(True)
                anchor_info.set_valign(Gtk.Align.CENTER)
                card.append(anchor_info)

            # Rotation + Refresh Rate dropdowns
            settings_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)

            rot_model = Gtk.StringList.new([label for _, label in TRANSFORM_OPTIONS])
            rot_dd = Gtk.DropDown(model=rot_model)
            rot_dd.set_selected(mon.transform if 0 <= mon.transform <= 3 else 0)
            rot_dd.set_hexpand(True)
            rot_dd.connect("notify::selected", self._make_transform_cb(idx))
            widgets.transform_dd = rot_dd

            hz_items = [f"{hz} Hz" for hz in mon.available_hz]
            hz_model = Gtk.StringList.new(hz_items)
            hz_dd = Gtk.DropDown(model=hz_model)
            try:
                hz_sel = mon.available_hz.index(mon.hz)
            except ValueError:
                hz_sel = 0
            hz_dd.set_selected(hz_sel)
            hz_dd.connect("notify::selected", self._make_hz_cb(idx))
            widgets.hz_dd = hz_dd

            settings_row.append(rot_dd)
            settings_row.append(hz_dd)
            card.append(settings_row)

            pos_lbl = Gtk.Label()
            pos_lbl.add_css_class("panel-meta")
            pos_lbl.set_xalign(0.0)
            widgets.pos_label = pos_lbl
            card.append(pos_lbl)

            self.cards[idx] = widgets
            self.cards_row.append(card)

    def _make_scale_cb(self, idx: int):
        def _cb(scale_widget: Gtk.Scale) -> None:
            if self._updating_ui:
                return
            self.set_monitor_offset(idx, int(round(scale_widget.get_value())), trigger_auto=True)
        return _cb

    def _make_spin_cb(self, idx: int):
        def _cb(spin_widget: Gtk.SpinButton) -> None:
            if self._updating_ui:
                return
            self.set_monitor_offset(idx, int(round(spin_widget.get_value())), trigger_auto=True)
        return _cb

    def _make_transform_cb(self, idx: int):
        def _cb(dd: Gtk.DropDown, _pspec) -> None:
            if self._updating_ui:
                return
            sel = dd.get_selected()
            if 0 <= sel <= 3:
                self.monitors[idx].transform = sel
                self._refresh_all_views()
                self.schedule_auto_apply()
        return _cb

    def _make_hz_cb(self, idx: int):
        def _cb(dd: Gtk.DropDown, _pspec) -> None:
            if self._updating_ui:
                return
            sel = dd.get_selected()
            rates = self.monitors[idx].available_hz
            if 0 <= sel < len(rates):
                self.monitors[idx].hz = rates[sel]
                self._refresh_all_views()
                self.schedule_auto_apply()
        return _cb

    def select_monitor(self, idx: int) -> None:
        if 0 <= idx < len(self.monitors):
            self.selected_idx = idx
            self.canvas.queue_draw()

    def set_monitor_offset(self, idx: int, offset_y: int, trigger_auto: bool = True) -> None:
        if not (0 <= idx < len(self.monitors)) or idx == self.anchor_idx:
            return
        self.monitors[idx].offset_y = max(-1600, min(1600, int(offset_y)))
        self._refresh_all_views()
        if trigger_auto:
            self.schedule_auto_apply()

    def _nudge_offset(self, idx: int, delta: int) -> None:
        self.set_monitor_offset(idx, self.monitors[idx].offset_y + delta, trigger_auto=True)

    def _align_preset(self, idx: int, mode: str) -> None:
        if idx == self.anchor_idx:
            return
        _, ah = self.monitors[self.anchor_idx].logical_size()
        _, sh = self.monitors[idx].logical_size()
        if mode == "top":
            target = 0
        elif mode == "middle":
            target = (ah - sh) // 2
        else:
            target = ah - sh
        self.set_monitor_offset(idx, target, trigger_auto=True)

    def _swap_monitors(self, idx_a: int, idx_b: int) -> None:
        if not (0 <= idx_a < len(self.monitors) and 0 <= idx_b < len(self.monitors)):
            return
        anchor_name = self.monitors[self.anchor_idx].name
        sel_name = self.monitors[self.selected_idx].name
        self.monitors[idx_a], self.monitors[idx_b] = self.monitors[idx_b], self.monitors[idx_a]
        for i, mon in enumerate(self.monitors):
            if mon.name == anchor_name:
                self.anchor_idx = i
            if mon.name == sel_name:
                self.selected_idx = i
        self._populate_cards_row()
        self._refresh_all_views()
        self.schedule_auto_apply()

    def _set_anchor(self, new_anchor_idx: int) -> None:
        if not (0 <= new_anchor_idx < len(self.monitors)):
            return
        positions = compute_normalized_positions(self.monitors, self.anchor_idx)
        for i, (px, py) in enumerate(positions):
            self.monitors[i].x = px
            self.monitors[i].y = py
        self.anchor_idx = new_anchor_idx
        sync_offsets_from_positions(self.monitors, self.anchor_idx)
        self._populate_cards_row()
        self._refresh_all_views()
        self.schedule_auto_apply()

    def _refresh_all_views(self) -> None:
        self._updating_ui = True
        try:
            positions = compute_normalized_positions(self.monitors, self.anchor_idx)
            for idx, mon in enumerate(self.monitors):
                w = self.cards.get(idx)
                if not w:
                    continue
                px, py = positions[idx]
                lw, lh = mon.logical_size()
                if w.pos_label:
                    w.pos_label.set_text(
                        f"Hyprland: pos={px}x{py} | حجم={lw}×{lh} | {mon.hz}Hz | transform={mon.transform}"
                    )
                if idx != self.anchor_idx:
                    if mon.offset_y < 0:
                        rel_txt = f"فوق المركز بـ {abs(mon.offset_y)} px ↑"
                    elif mon.offset_y > 0:
                        rel_txt = f"تحت المركز بـ {mon.offset_y} px ↓"
                    else:
                        rel_txt = "نفس مستوى فوق المركز (0 px)"
                    if w.readout_label:
                        w.readout_label.set_text(rel_txt)
                    if w.scale and int(round(w.scale.get_value())) != mon.offset_y:
                        w.scale.set_value(mon.offset_y)
                    if w.spin and int(round(w.spin.get_value())) != mon.offset_y:
                        w.spin.set_value(mon.offset_y)
            self.canvas.queue_draw()
        finally:
            self._updating_ui = False

    def schedule_auto_apply(self) -> None:
        if not self.auto_apply_switch.get_active():
            self._set_status("في تعديلات متطبقتش — اضغط «تطبيق وحفظ»", "status-warn")
            return
        if self._auto_apply_timer_id is not None:
            GLib.source_remove(self._auto_apply_timer_id)
        self._auto_apply_timer_id = GLib.timeout_add(300, self._run_auto_apply)

    def _run_auto_apply(self) -> bool:
        self._auto_apply_timer_id = None
        self.apply_and_save()
        return False

    def _set_status(self, message: str, css_class: str) -> None:
        for cls in ("status-ok", "status-warn", "status-err"):
            self.status_label.remove_css_class(cls)
        self.status_label.add_css_class(css_class)
        self.status_label.set_text(message)

    def apply_and_save(self) -> None:
        conf_text = build_monitors_conf_text(
            self.monitors, self.anchor_idx, self.workspace_lines
        )
        os.makedirs(os.path.dirname(MONITORS_CONF), exist_ok=True)
        try:
            with open(MONITORS_CONF, "w", encoding="utf-8") as fh:
                fh.write(conf_text)
        except OSError as exc:
            self._set_status(f"فشل حفظ الملف: {exc}", "status-err")
            return

        res = subprocess.run(
            [HYPRCTL_BIN, "reload"], capture_output=True, text=True, check=False
        )
        if res.returncode == 0:
            self._set_status("✓ تم التطبيق والحفظ في monitors.conf بنجاح", "status-ok")
        else:
            err = (res.stderr or res.stdout or "reload error").strip()
            self._set_status(f"اتحفظ بس hyprctl reload رجع خطأ: {err}", "status-err")

    def _on_apply_clicked(self, _btn: Gtk.Button) -> None:
        self.apply_and_save()

    def _on_revert_clicked(self, _btn: Gtk.Button) -> None:
        self.monitors = copy.deepcopy(self.initial_monitors)
        self.anchor_idx = self.initial_anchor_idx
        self._populate_cards_row()
        self._refresh_all_views()
        self.apply_and_save()
        self._set_status("↩ تم الرجوع لآخر إعدادات شغالة", "status-ok")


class MonitorLayoutApp(Adw.Application):
    def __init__(self):
        super().__init__(application_id="org.cachyos.monitorlayout")

    def do_activate(self):
        win = self.props.active_window
        if not win:
            win = MonitorLayoutWindow(self)
        win.present()


def main() -> int:
    parser = argparse.ArgumentParser(description="Interactive Hyprland Monitor Layout GUI")
    parser.add_argument(
        "--dump-plan",
        action="store_true",
        help="Print generated monitors.conf for active monitors without modifying files",
    )
    args = parser.parse_args()

    if args.dump_plan:
        monitors = load_hyprland_monitors()
        anchor_idx = pick_default_anchor_index(monitors)
        sync_offsets_from_positions(monitors, anchor_idx)
        ws_lines = extract_preserved_workspace_lines(MONITORS_CONF)
        print(build_monitors_conf_text(monitors, anchor_idx, ws_lines), end="")
        return 0

    app = MonitorLayoutApp()
    return app.run(None)


if __name__ == "__main__":
    sys.exit(main())
