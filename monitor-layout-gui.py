#!/usr/bin/env python3
"""Windows-style GTK4 + Libadwaita Display Settings & Monitor Layout GUI for Hyprland."""

import argparse
import copy
import json
import math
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
window.main-display-win {
    background-color: #16181d;
    color: #f0f4f8;
}
window.identify-overlay {
    background-color: rgba(18, 22, 29, 0.94);
    border: 2px solid #0078d4;
    border-radius: 14px;
}
.identify-num {
    font-size: 64px;
    font-weight: 800;
    color: #ffffff;
}
.identify-sub {
    font-size: 14px;
    font-weight: 600;
    color: #7dd3fc;
}
.win-title {
    font-size: 17px;
    font-weight: 800;
    color: #f8fafc;
}
.win-subtitle {
    font-size: 12px;
    color: #94a3b8;
}
.canvas-shell {
    background-color: #1c1f26;
    border: 1px solid rgba(148, 163, 184, 0.18);
    border-radius: 12px;
    padding: 10px 12px;
}
.settings-card {
    background-color: #1e222b;
    border: 1px solid rgba(148, 163, 184, 0.16);
    border-radius: 12px;
    padding: 14px 16px;
}
.section-heading {
    font-size: 14px;
    font-weight: 700;
    color: #f8fafc;
}
.field-label {
    font-size: 12px;
    font-weight: 600;
    color: #cbd5e1;
}
.muted-meta {
    font-size: 11px;
    color: #94a3b8;
}
.badge-main {
    background-color: rgba(0, 120, 212, 0.22);
    color: #60cdff;
    border-radius: 999px;
    padding: 2px 10px;
    font-size: 11px;
    font-weight: 700;
}
.badge-port {
    background-color: rgba(148, 163, 184, 0.16);
    color: #e2e8f0;
    border-radius: 999px;
    padding: 2px 10px;
    font-size: 11px;
    font-weight: 600;
}
.nudge-btn {
    min-height: 30px;
    padding: 2px 10px;
    font-size: 12px;
    font-weight: 600;
}
.apply-btn {
    background-color: #0078d4;
    color: #ffffff;
    font-weight: 700;
    border-radius: 8px;
    padding: 6px 18px;
}
.apply-btn:hover {
    background-color: #198ae6;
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
    (0, "Landscape (0°)"),
    (1, "Portrait (90°)"),
    (2, "Landscape flipped (180°)"),
    (3, "Portrait flipped (270°)"),
]

PRESET_SCALES = [1.0, 1.25, 1.5, 1.75, 2.0]


@dataclass
class MonitorState:
    display_num: int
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
    available_modes: Dict[str, List[str]] = field(default_factory=dict)

    def logical_size(self) -> Tuple[int, int]:
        scale = self.scale if self.scale > 0 else 1.0
        w = self.width / scale
        h = self.height / scale
        if self.transform in (1, 3):
            w, h = h, w
        return max(1, int(round(w))), max(1, int(round(h)))

    def res_key(self) -> str:
        return f"{self.width}x{self.height}"

    def available_resolutions(self) -> List[str]:
        keys = list(self.available_modes.keys())
        cur = self.res_key()
        if cur not in keys:
            keys.insert(0, cur)
        return sorted(
            keys,
            key=lambda r: tuple(int(v) for v in r.split("x")),
            reverse=True,
        )

    def available_hz_for_current_res(self) -> List[str]:
        rates = list(self.available_modes.get(self.res_key(), []))
        if self.hz not in rates:
            rates.append(self.hz)
        return sorted(rates, key=lambda v: float(v), reverse=True)


def format_hz_label(hz_val: float) -> str:
    if abs(hz_val - round(hz_val)) < 0.08:
        return str(int(round(hz_val)))
    return f"{hz_val:.2f}".rstrip("0").rstrip(".")


def format_scale(scale: float) -> str:
    if abs(scale - round(scale)) < 0.01:
        return str(int(round(scale)))
    return f"{scale:.2f}".rstrip("0").rstrip(".")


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
        modes = parse_available_modes(item.get("availableModes", []))
        res_key = f"{width}x{height}"
        if res_key not in modes:
            modes[res_key] = [hz_str]
        elif hz_str not in modes[res_key]:
            modes[res_key] = sorted([hz_str] + modes[res_key], key=float, reverse=True)
        monitors.append(
            MonitorState(
                display_num=0,
                name=str(item.get("name", "")),
                model=str(item.get("model") or item.get("description") or "Display"),
                width=width,
                height=height,
                hz=hz_str,
                scale=float(item.get("scale", 1.0) or 1.0),
                transform=int(item.get("transform", 0) or 0),
                x=int(item.get("x", 0) or 0),
                y=int(item.get("y", 0) or 0),
                focused=bool(item.get("focused", False)),
                available_modes=modes,
            )
        )
    monitors.sort(key=lambda m: (m.x, m.y, m.name))
    for i, mon in enumerate(monitors):
        mon.display_num = i + 1
    normalize_coordinates(monitors)
    return monitors


def pick_default_main_index(monitors: List[MonitorState]) -> int:
    """Prefer existing workspace 1 monitor from monitors.conf, else highest Hz, else center."""
    if os.path.exists(MONITORS_CONF):
        try:
            with open(MONITORS_CONF, "r", encoding="utf-8") as fh:
                for line in fh:
                    m = re.match(r"^\s*workspace\s*=\s*1\s*,\s*monitor:([^,\s]+)", line)
                    if m:
                        target = m.group(1).strip()
                        for idx, mon in enumerate(monitors):
                            if mon.name == target:
                                return idx
        except OSError:
            pass
    best_idx = 0
    best_hz = -1.0
    for idx, mon in enumerate(monitors):
        try:
            val = float(mon.hz)
        except ValueError:
            val = 60.0
        if val > best_hz:
            best_hz = val
            best_idx = idx
    return best_idx


def normalize_coordinates(monitors: List[MonitorState]) -> None:
    if not monitors:
        return
    min_x = min(m.x for m in monitors)
    min_y = min(m.y for m in monitors)
    for m in monitors:
        m.x -= min_x
        m.y -= min_y


def rects_overlap(ax: int, ay: int, aw: int, ah: int, bx: int, by: int, bw: int, bh: int) -> bool:
    return ax < bx + bw and ax + aw > bx and ay < by + bh and ay + ah > by


def snap_dragged_monitor(
    monitors: List[MonitorState],
    drag_idx: int,
    cand_x: int,
    cand_y: int,
    force_attach: bool = False,
) -> Tuple[int, int]:
    """Windows-style 2D edge snapping + non-overlapping edge attachment."""
    if len(monitors) <= 1:
        return cand_x, cand_y

    dw, dh = monitors[drag_idx].logical_size()
    others = [i for i in range(len(monitors)) if i != drag_idx]

    best_x, best_y = cand_x, cand_y
    snap_thresh = 45

    # Magnetic edge snapping while dragging
    for oi in others:
        om = monitors[oi]
        ow, oh = om.logical_size()
        # Horizontal edge snaps (flush left/right or aligned left/right/center)
        for tx in (om.x - dw, om.x + ow, om.x, om.x + ow - dw, om.x + (ow - dw) // 2):
            if abs(best_x - tx) <= snap_thresh:
                best_x = tx
                break
        # Vertical edge snaps (flush top/bottom or aligned top/bottom/middle)
        for ty in (om.y - dh, om.y + oh, om.y, om.y + oh - dh, om.y + (oh - dh) // 2):
            if abs(best_y - ty) <= snap_thresh:
                best_y = ty
                break

    if not force_attach:
        return best_x, best_y

    # On mouse release: attach flush to closest neighbor edge without overlapping ANY monitor
    candidates: List[Tuple[float, int, int]] = []
    dcx = best_x + dw / 2.0
    dcy = best_y + dh / 2.0

    for oi in others:
        om = monitors[oi]
        ow, oh = om.logical_size()
        # Clamp Y when attaching left/right so edge shares contact
        clamped_y = max(om.y - dh + 60, min(om.y + oh - 60, best_y))
        for sy in (om.y, om.y + (oh - dh) // 2, om.y + oh - dh):
            if abs(clamped_y - sy) <= 32:
                clamped_y = sy
                break
        # Clamp X when attaching top/bottom so edge shares contact
        clamped_x = max(om.x - dw + 60, min(om.x + ow - 60, best_x))
        for sx in (om.x, om.x + (ow - dw) // 2, om.x + ow - dw):
            if abs(clamped_x - sx) <= 32:
                clamped_x = sx
                break

        edge_positions = [
            (om.x - dw, clamped_y),  # Flush Left
            (om.x + ow, clamped_y),  # Flush Right
            (clamped_x, om.y - dh),  # Flush Above
            (clamped_x, om.y + oh),  # Flush Below
        ]
        for px, py in edge_positions:
            conflict = False
            for check_i in others:
                cm = monitors[check_i]
                cw, ch = cm.logical_size()
                if rects_overlap(px, py, dw, dh, cm.x, cm.y, cw, ch):
                    conflict = True
                    break
            if not conflict:
                dist = math.hypot((px + dw / 2.0) - dcx, (py + dh / 2.0) - dcy)
                candidates.append((dist, px, py))

    if candidates:
        candidates.sort(key=lambda t: t[0])
        return candidates[0][1], candidates[0][2]

    # Fallback: place flush to rightmost monitor
    max_right = max(monitors[oi].x + monitors[oi].logical_size()[0] for oi in others)
    return max_right, best_y


def build_workspace_lines(monitors: List[MonitorState], main_idx: int) -> List[str]:
    if not monitors:
        return []
    main_idx = max(0, min(main_idx, len(monitors) - 1))
    main_name = monitors[main_idx].name
    lines = [f"workspace = 1, monitor:{main_name}, default:true"]
    for ws in range(2, 9):
        lines.append(f"workspace = {ws}, monitor:{main_name}")
    others = [m for i, m in enumerate(monitors) if i != main_idx]
    others.sort(key=lambda m: (m.x, m.y))
    next_ws = 9
    for mon in others:
        lines.append(f"workspace = {next_ws}, monitor:{mon.name}, default:true")
        next_ws += 1
    return lines


def build_monitors_conf_text(monitors: List[MonitorState], main_idx: int) -> str:
    work = copy.deepcopy(monitors)
    normalize_coordinates(work)
    ordered = sorted(work, key=lambda m: (m.x, m.y, m.name))
    main_name = work[main_idx].name if 0 <= main_idx < len(work) else ordered[0].name

    desc_parts = []
    for m in ordered:
        role = "Main" if m.name == main_name else f"Display {m.display_num}"
        rot = " Portrait" if m.transform in (1, 3) else ""
        desc_parts.append(f"{role}={m.name} ({m.width}x{m.height}@{m.hz}Hz{rot})")

    lines = [
        "# █▀▄▀█\u2003█▀█\u2003█▄░█\u2003█\u2003▀█▀\u2003█▀█\u2003█▀█\u2003█▀",
        "# █░▀░█\u2003█▄█\u2003█░▀█\u2003█\u2003░█░\u2003█▄█\u2003█▀▄\u2003▄█",
        "# Dynamic fallback for any additional hotplugged monitor",
        "monitor = ,preferred,auto,1",
        f"# Configured: {', '.join(desc_parts)}",
        "",
    ]
    for m in ordered:
        lines.append(
            f"monitor = {m.name},{m.width}x{m.height}@{m.hz},"
            f"{m.x}x{m.y},{format_scale(m.scale)},transform,{m.transform}"
        )

    ws_lines = build_workspace_lines(work, main_idx)
    if ws_lines:
        lines.append("")
        lines.append("# Workspace Rules")
        lines.extend(ws_lines)

    lines.append("")
    return "\n".join(lines)


class WindowsArrangementCanvas(Gtk.DrawingArea):
    """Windows 11 Display Settings-style interactive 2D drag-and-arrange monitor canvas."""

    def __init__(self, win: "MonitorLayoutWindow"):
        super().__init__()
        self.win = win
        self.set_hexpand(True)
        self.set_vexpand(False)
        self.set_size_request(-1, 285)
        self.set_draw_func(self._on_draw)

        self._rects: List[Tuple[int, float, float, float, float]] = []
        self._scale_factor: float = 0.08
        self._drag_idx: Optional[int] = None
        self._drag_orig_x: int = 0
        self._drag_orig_y: int = 0
        self._did_drag: bool = False

        drag = Gtk.GestureDrag()
        drag.connect("drag-begin", self._on_drag_begin)
        drag.connect("drag-update", self._on_drag_update)
        drag.connect("drag-end", self._on_drag_end)
        self.add_controller(drag)

        click = Gtk.GestureClick()
        click.connect("pressed", self._on_click)
        self.add_controller(click)

    def _hit_test(self, x: float, y: float) -> Optional[int]:
        for idx, rx, ry, rw, rh in reversed(self._rects):
            if rx <= x <= rx + rw and ry <= y <= ry + rh:
                return idx
        return None

    def _on_click(self, _gesture, _n_press, x: float, y: float) -> None:
        idx = self._hit_test(x, y)
        if idx is not None:
            self.win.select_monitor(idx)

    def _on_drag_begin(self, _gesture, x: float, y: float) -> None:
        idx = self._hit_test(x, y)
        self._did_drag = False
        if idx is None:
            self._drag_idx = None
            return
        self.win.select_monitor(idx)
        self._drag_idx = idx
        self._drag_orig_x = self.win.monitors[idx].x
        self._drag_orig_y = self.win.monitors[idx].y

    def _on_drag_update(self, _gesture, dx: float, dy: float) -> None:
        if self._drag_idx is None or self._scale_factor <= 0:
            return
        self._did_drag = True
        raw_x = self._drag_orig_x + int(round(dx / self._scale_factor))
        raw_y = self._drag_orig_y + int(round(dy / self._scale_factor))
        sx, sy = snap_dragged_monitor(
            self.win.monitors, self._drag_idx, raw_x, raw_y, force_attach=False
        )
        self.win.monitors[self._drag_idx].x = sx
        self.win.monitors[self._drag_idx].y = sy
        self.win.refresh_views()

    def _on_drag_end(self, _gesture, _dx: float, _dy: float) -> None:
        if self._drag_idx is not None and self._did_drag:
            m = self.win.monitors[self._drag_idx]
            sx, sy = snap_dragged_monitor(
                self.win.monitors, self._drag_idx, m.x, m.y, force_attach=True
            )
            m.x, m.y = sx, sy
            normalize_coordinates(self.win.monitors)
            self.win.refresh_views()
            self.win.mark_dirty()
        self._drag_idx = None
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
        # Windows 11 dark arrangement well background
        cr.set_source_rgba(0.105, 0.118, 0.145, 1.0)
        cr.paint()

        monitors = self.win.monitors
        if not monitors:
            return

        logical_sizes = [m.logical_size() for m in monitors]
        min_x = min(m.x for m in monitors)
        min_y = min(m.y for m in monitors)
        max_x = max(m.x + sz[0] for m, sz in zip(monitors, logical_sizes))
        max_y = max(m.y + sz[1] for m, sz in zip(monitors, logical_sizes))

        span_w = max(1, max_x - min_x)
        span_h = max(1, max_y - min_y)

        # Leave breathing room around monitors so user can drag freely in all directions
        pad_x = 70.0
        pad_y = 48.0
        avail_w = max(80.0, width - 2 * pad_x)
        avail_h = max(80.0, height - 2 * pad_y)
        scale = min(avail_w / (span_w * 1.15), avail_h / (span_h * 1.25))
        scale = max(0.03, min(0.14, scale))
        self._scale_factor = scale

        draw_w = span_w * scale
        draw_h = span_h * scale
        origin_x = (width - draw_w) / 2.0 - min_x * scale
        origin_y = (height - draw_h) / 2.0 - min_y * scale

        # Subtle alignment guide lines from Main Display
        main_mon = monitors[self.win.main_idx]
        _, main_h = main_mon.logical_size()
        cr.save()
        cr.set_dash([4.0, 5.0])
        cr.set_line_width(1.0)
        for frac, alpha in ((0.0, 0.22), (0.5, 0.16), (1.0, 0.22)):
            gy = origin_y + (main_mon.y + main_h * frac) * scale
            cr.set_source_rgba(0.38, 0.80, 1.0, alpha)
            cr.move_to(20.0, gy)
            cr.line_to(width - 20.0, gy)
            cr.stroke()
        cr.restore()

        self._rects = []
        # Draw unselected first, selected/dragged on top
        draw_order = [i for i in range(len(monitors)) if i != self.win.selected_idx]
        draw_order.append(self.win.selected_idx)

        for idx in draw_order:
            mon = monitors[idx]
            lw, lh = logical_sizes[idx]
            rx = origin_x + mon.x * scale + 2.0
            ry = origin_y + mon.y * scale + 2.0
            rw = max(44.0, lw * scale - 4.0)
            rh = max(44.0, lh * scale - 4.0)
            self._rects.append((idx, rx, ry, rw, rh))

            is_selected = idx == self.win.selected_idx
            is_main = idx == self.win.main_idx

            self._rounded_rect(cr, rx, ry, rw, rh, 8.0)
            if is_selected:
                # Classic Windows Display Settings blue highlight
                cr.set_source_rgba(0.0, 0.47, 0.83, 0.96)
            else:
                cr.set_source_rgba(0.18, 0.20, 0.24, 0.96)
            cr.fill_preserve()

            if is_selected:
                cr.set_source_rgba(0.49, 0.84, 1.0, 0.95)
                cr.set_line_width(2.2)
            elif is_main:
                cr.set_source_rgba(0.38, 0.80, 1.0, 0.65)
                cr.set_line_width(1.6)
            else:
                cr.set_source_rgba(0.45, 0.49, 0.56, 0.55)
                cr.set_line_width(1.3)
            cr.stroke()

            cx = rx + rw / 2.0
            cy = ry + rh / 2.0

            # Big Windows-style display number ("1", "2", "3")
            cr.select_font_face("Sans", 0, 1)
            cr.set_font_size(28.0)
            cr.set_source_rgba(1.0, 1.0, 1.0, 0.98)
            num_txt = str(mon.display_num)
            ext = cr.text_extents(num_txt)
            cr.move_to(cx - ext.width / 2.0, cy + 4.0)
            cr.show_text(num_txt)

            # Port & refresh rate sub-label
            cr.select_font_face("Sans", 0, 0)
            cr.set_font_size(10.5)
            cr.set_source_rgba(0.92, 0.96, 1.0, 0.85 if is_selected else 0.72)
            sub_txt = f"{mon.name} • {mon.hz}Hz"
            ext2 = cr.text_extents(sub_txt)
            cr.move_to(cx - ext2.width / 2.0, cy + 23.0)
            cr.show_text(sub_txt)

            if is_main:
                cr.select_font_face("Sans", 0, 1)
                cr.set_font_size(9.5)
                cr.set_source_rgba(1.0, 0.93, 0.55, 0.95)
                main_lbl = "★ Main"
                ext3 = cr.text_extents(main_lbl)
                cr.move_to(cx - ext3.width / 2.0, ry + 15.0)
                cr.show_text(main_lbl)


class MonitorLayoutWindow(Adw.ApplicationWindow):
    def __init__(self, app: Adw.Application, installer_mode: bool = False):
        super().__init__(
            application=app,
            title="Display Settings — Arrange & Align Monitors",
        )
        self.installer_mode = installer_mode
        self.set_default_size(960, 740)
        self.add_css_class("main-display-win")

        self.monitors: List[MonitorState] = load_hyprland_monitors()
        if not self.monitors:
            raise RuntimeError("No active monitors returned by hyprctl monitors -j")

        self.main_idx: int = pick_default_main_index(self.monitors)
        self.selected_idx: int = self.main_idx
        self.initial_monitors: List[MonitorState] = copy.deepcopy(self.monitors)
        self.initial_main_idx: int = self.main_idx

        self._updating_ui: bool = False
        self._auto_timer_id: Optional[int] = None
        self._identify_windows: List[Gtk.Window] = []
        self._scale_options: List[float] = list(PRESET_SCALES)

        self._apply_css()
        self._build_ui()
        self.refresh_views()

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
        t_lbl = Gtk.Label(label="Display Settings — Rearrange Your Displays")
        t_lbl.add_css_class("win-title")
        s_lbl = Gtk.Label(
            label="Select a display to change its settings. Drag displays freely (left/right/up/down) to rearrange & align them."
        )
        s_lbl.add_css_class("win-subtitle")
        title_box.append(t_lbl)
        title_box.append(s_lbl)
        header.set_title_widget(title_box)
        root.append(header)

        scroll = Gtk.ScrolledWindow()
        scroll.set_vexpand(True)
        body = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=12)
        body.set_margin_top(12)
        body.set_margin_bottom(14)
        body.set_margin_start(18)
        body.set_margin_end(18)

        # 1. Windows-style Arrangement Canvas + Identify bar
        canvas_shell = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=8)
        canvas_shell.add_css_class("canvas-shell")
        self.canvas = WindowsArrangementCanvas(self)
        canvas_shell.append(self.canvas)

        canvas_footer = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
        hint_lbl = Gtk.Label(
            label="💡 اسحب الشاشات بحرية يمين/شمال وفوق/تحت زي ويندوز بالظبط — واضغط Identify عشان تشوف رقم كل شاشة"
        )
        hint_lbl.add_css_class("muted-meta")
        hint_lbl.set_hexpand(True)
        hint_lbl.set_xalign(0.0)
        canvas_footer.append(hint_lbl)

        identify_btn = Gtk.Button(label="Identify")
        identify_btn.add_css_class("nudge-btn")
        identify_btn.connect("clicked", self._on_identify_clicked)
        canvas_footer.append(identify_btn)

        canvas_shell.append(canvas_footer)
        body.append(canvas_shell)

        # 2. Selected Display Settings Card (Windows-style)
        settings_card = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=12)
        settings_card.add_css_class("settings-card")

        top_bar = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
        self.sel_heading = Gtk.Label()
        self.sel_heading.add_css_class("section-heading")
        self.sel_heading.set_hexpand(True)
        self.sel_heading.set_xalign(0.0)
        top_bar.append(self.sel_heading)

        self.sel_port_badge = Gtk.Label()
        self.sel_port_badge.add_css_class("badge-port")
        top_bar.append(self.sel_port_badge)

        self.sel_main_badge = Gtk.Label(label="★ Main Display")
        self.sel_main_badge.add_css_class("badge-main")
        top_bar.append(self.sel_main_badge)
        settings_card.append(top_bar)

        # Main Display + SDDM/Cursor Sync Checkboxes
        checks_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=18)
        self.main_check = Gtk.CheckButton(label="Make this my main display (Workspaces 1–8)")
        self.main_check.connect("toggled", self._on_main_toggled)
        checks_row.append(self.main_check)

        self.sync_boot_check = Gtk.CheckButton(
            label="Use main display for SDDM login screen & boot cursor"
        )
        self.sync_boot_check.set_active(self.installer_mode)
        checks_row.append(self.sync_boot_check)
        settings_card.append(checks_row)

        # 2x2 Grid: Resolution, Refresh Rate, Scale, Orientation
        grid = Gtk.Grid()
        grid.set_column_spacing(16)
        grid.set_row_spacing(10)
        grid.set_column_homogeneous(True)

        # Resolution
        res_box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=4)
        res_lbl = Gtk.Label(label="Display resolution")
        res_lbl.add_css_class("field-label")
        res_lbl.set_xalign(0.0)
        self.res_dd = Gtk.DropDown()
        self.res_dd.connect("notify::selected", self._on_res_changed)
        res_box.append(res_lbl)
        res_box.append(self.res_dd)
        grid.attach(res_box, 0, 0, 1, 1)

        # Refresh Rate
        hz_box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=4)
        hz_lbl = Gtk.Label(label="Refresh rate (Hz)")
        hz_lbl.add_css_class("field-label")
        hz_lbl.set_xalign(0.0)
        self.hz_dd = Gtk.DropDown()
        self.hz_dd.connect("notify::selected", self._on_hz_changed)
        hz_box.append(hz_lbl)
        hz_box.append(self.hz_dd)
        grid.attach(hz_box, 1, 0, 1, 1)

        # Display Orientation
        orient_box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=4)
        orient_lbl = Gtk.Label(label="Display orientation")
        orient_lbl.add_css_class("field-label")
        orient_lbl.set_xalign(0.0)
        self.orient_dd = Gtk.DropDown(
            model=Gtk.StringList.new([lbl for _, lbl in TRANSFORM_OPTIONS])
        )
        self.orient_dd.connect("notify::selected", self._on_orient_changed)
        orient_box.append(orient_lbl)
        orient_box.append(self.orient_dd)
        grid.attach(orient_box, 0, 1, 1, 1)

        # Scale
        scale_box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=4)
        scale_lbl = Gtk.Label(label="Scale")
        scale_lbl.add_css_class("field-label")
        scale_lbl.set_xalign(0.0)
        self.scale_dd = Gtk.DropDown()
        self.scale_dd.connect("notify::selected", self._on_scale_changed)
        scale_box.append(scale_lbl)
        scale_box.append(self.scale_dd)
        grid.attach(scale_box, 1, 1, 1, 1)

        settings_card.append(grid)

        # Fine-tune vertical & horizontal alignment controls for the selected screen
        sep = Gtk.Separator(orientation=Gtk.Orientation.HORIZONTAL)
        settings_card.append(sep)

        fine_header = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=10)
        fine_lbl = Gtk.Label(label="Fine-tune Position & Vertical Alignment (px)")
        fine_lbl.add_css_class("field-label")
        fine_lbl.set_hexpand(True)
        fine_lbl.set_xalign(0.0)
        fine_header.append(fine_lbl)

        self.coords_meta = Gtk.Label()
        self.coords_meta.add_css_class("muted-meta")
        fine_header.append(self.coords_meta)
        settings_card.append(fine_header)

        fine_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)

        for delta, txt in ((-50, "↑ -50px"), (-10, "↑ -10px"), (10, "↓ +10px"), (50, "↓ +50px")):
            btn = Gtk.Button(label=txt)
            btn.add_css_class("nudge-btn")
            btn.connect("clicked", lambda _b, d=delta: self._nudge_selected_y(d))
            fine_row.append(btn)

        for mode, txt in (("top", "Align Top"), ("middle", "Align Center"), ("bottom", "Align Bottom")):
            btn = Gtk.Button(label=txt)
            btn.add_css_class("nudge-btn")
            btn.connect("clicked", lambda _b, m=mode: self._align_selected_to_main(m))
            fine_row.append(btn)

        y_lbl = Gtk.Label(label="Y:")
        y_lbl.add_css_class("field-label")
        fine_row.append(y_lbl)

        self.y_spin = Gtk.SpinButton(
            adjustment=Gtk.Adjustment(value=0, lower=-3000, upper=6000, step_increment=10, page_increment=50),
            climb_rate=1.0,
            digits=0,
        )
        self.y_spin.set_width_chars(6)
        self.y_spin.connect("value-changed", self._on_y_spin_changed)
        fine_row.append(self.y_spin)

        settings_card.append(fine_row)
        body.append(settings_card)

        # 3. Bottom Action Toolbar
        bar = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=10)
        bar.add_css_class("settings-card")

        self.live_switch = Gtk.Switch()
        self.live_switch.set_active(False)
        self.live_switch.set_valign(Gtk.Align.CENTER)
        live_lbl = Gtk.Label(label="Live Preview")
        live_lbl.set_valign(Gtk.Align.CENTER)
        bar.append(self.live_switch)
        bar.append(live_lbl)

        self.status_lbl = Gtk.Label(
            label="Ready — drag displays or change settings, then click Apply & Save"
        )
        self.status_lbl.set_hexpand(True)
        self.status_lbl.set_xalign(0.5)
        self.status_lbl.add_css_class("status-ok")
        bar.append(self.status_lbl)

        revert_btn = Gtk.Button(label="Revert")
        revert_btn.connect("clicked", self._on_revert)
        bar.append(revert_btn)

        apply_txt = "Apply & Continue" if self.installer_mode else "Apply & Save"
        apply_btn = Gtk.Button(label=apply_txt)
        apply_btn.add_css_class("apply-btn")
        apply_btn.connect("clicked", self._on_apply)
        bar.append(apply_btn)

        body.append(bar)
        scroll.set_child(body)
        root.append(scroll)
        self.set_content(root)

    def select_monitor(self, idx: int) -> None:
        if 0 <= idx < len(self.monitors):
            self.selected_idx = idx
            self.refresh_views()

    def _set_status(self, text: str, cls: str) -> None:
        for c in ("status-ok", "status-warn", "status-err"):
            self.status_lbl.remove_css_class(c)
        self.status_lbl.add_css_class(cls)
        self.status_lbl.set_text(text)

    def mark_dirty(self) -> None:
        if not self.live_switch.get_active():
            self._set_status("Unsaved changes — click Apply & Save", "status-warn")
            return
        if self._auto_timer_id is not None:
            GLib.source_remove(self._auto_timer_id)
        self._auto_timer_id = GLib.timeout_add(300, self._run_auto_apply)

    def _run_auto_apply(self) -> bool:
        self._auto_timer_id = None
        self.apply_and_save(close_if_installer=False)
        return False

    def refresh_views(self) -> None:
        self._updating_ui = True
        try:
            mon = self.monitors[self.selected_idx]
            is_main = self.selected_idx == self.main_idx
            lw, lh = mon.logical_size()

            self.sel_heading.set_text(f"Display {mon.display_num} — {mon.model}")
            self.sel_port_badge.set_text(mon.name)
            self.sel_main_badge.set_visible(is_main)

            self.main_check.set_active(is_main)
            self.main_check.set_sensitive(not is_main)

            # Resolution dropdown
            res_list = mon.available_resolutions()
            self.res_dd.set_model(Gtk.StringList.new(res_list))
            try:
                self.res_dd.set_selected(res_list.index(mon.res_key()))
            except ValueError:
                self.res_dd.set_selected(0)

            # Refresh rate dropdown
            hz_list = mon.available_hz_for_current_res()
            self.hz_dd.set_model(Gtk.StringList.new([f"{r} Hz" for r in hz_list]))
            try:
                self.hz_dd.set_selected(hz_list.index(mon.hz))
            except ValueError:
                self.hz_dd.set_selected(0)

            # Orientation dropdown
            self.orient_dd.set_selected(mon.transform if 0 <= mon.transform <= 3 else 0)

            # Scale dropdown
            scales = list(PRESET_SCALES)
            cur_s = round(mon.scale, 2)
            if all(abs(cur_s - s) > 0.02 for s in scales):
                scales.append(cur_s)
                scales.sort()
            self._scale_options = scales
            scale_labels = [f"{int(round(s * 100))}% ({format_scale(s)})" for s in scales]
            self.scale_dd.set_model(Gtk.StringList.new(scale_labels))
            best_si = min(range(len(scales)), key=lambda i: abs(scales[i] - cur_s))
            self.scale_dd.set_selected(best_si)

            # Coordinates readout
            main_mon = self.monitors[self.main_idx]
            rel_y = mon.y - main_mon.y
            rel_txt = "Main Anchor" if is_main else (f"ΔY vs Main: {rel_y:+d}px")
            self.coords_meta.set_text(
                f"Pos: {mon.x}×{mon.y} | Logical: {lw}×{lh} | {rel_txt}"
            )
            if int(round(self.y_spin.get_value())) != mon.y:
                self.y_spin.set_value(mon.y)

            self.canvas.queue_draw()
        finally:
            self._updating_ui = False

    def _on_main_toggled(self, btn: Gtk.CheckButton) -> None:
        if self._updating_ui:
            return
        if btn.get_active():
            self.main_idx = self.selected_idx
            self.refresh_views()
            self.mark_dirty()

    def _on_res_changed(self, dd: Gtk.DropDown, _pspec) -> None:
        if self._updating_ui:
            return
        mon = self.monitors[self.selected_idx]
        res_list = mon.available_resolutions()
        sel = dd.get_selected()
        if 0 <= sel < len(res_list):
            w_s, h_s = res_list[sel].split("x")
            mon.width, mon.height = int(w_s), int(h_s)
            avail_hz = mon.available_hz_for_current_res()
            if avail_hz:
                mon.hz = avail_hz[0]
            if len(self.monitors) > 1:
                sx, sy = snap_dragged_monitor(
                    self.monitors, self.selected_idx, mon.x, mon.y, force_attach=True
                )
                mon.x, mon.y = sx, sy
                normalize_coordinates(self.monitors)
            self.refresh_views()
            self.mark_dirty()

    def _on_hz_changed(self, dd: Gtk.DropDown, _pspec) -> None:
        if self._updating_ui:
            return
        mon = self.monitors[self.selected_idx]
        rates = mon.available_hz_for_current_res()
        sel = dd.get_selected()
        if 0 <= sel < len(rates):
            mon.hz = rates[sel]
            self.refresh_views()
            self.mark_dirty()

    def _on_orient_changed(self, dd: Gtk.DropDown, _pspec) -> None:
        if self._updating_ui:
            return
        sel = dd.get_selected()
        if 0 <= sel <= 3:
            mon = self.monitors[self.selected_idx]
            mon.transform = sel
            if len(self.monitors) > 1:
                sx, sy = snap_dragged_monitor(
                    self.monitors, self.selected_idx, mon.x, mon.y, force_attach=True
                )
                mon.x, mon.y = sx, sy
                normalize_coordinates(self.monitors)
            self.refresh_views()
            self.mark_dirty()

    def _on_scale_changed(self, dd: Gtk.DropDown, _pspec) -> None:
        if self._updating_ui:
            return
        sel = dd.get_selected()
        if 0 <= sel < len(self._scale_options):
            mon = self.monitors[self.selected_idx]
            mon.scale = self._scale_options[sel]
            if len(self.monitors) > 1:
                sx, sy = snap_dragged_monitor(
                    self.monitors, self.selected_idx, mon.x, mon.y, force_attach=True
                )
                mon.x, mon.y = sx, sy
                normalize_coordinates(self.monitors)
            self.refresh_views()
            self.mark_dirty()

    def _nudge_selected_y(self, delta: int) -> None:
        mon = self.monitors[self.selected_idx]
        mon.y += delta
        normalize_coordinates(self.monitors)
        self.refresh_views()
        self.mark_dirty()

    def _align_selected_to_main(self, mode: str) -> None:
        if self.selected_idx == self.main_idx:
            return
        main_mon = self.monitors[self.main_idx]
        mon = self.monitors[self.selected_idx]
        _, mh = main_mon.logical_size()
        _, sh = mon.logical_size()
        if mode == "top":
            mon.y = main_mon.y
        elif mode == "middle":
            mon.y = main_mon.y + (mh - sh) // 2
        else:
            mon.y = main_mon.y + (mh - sh)
        normalize_coordinates(self.monitors)
        self.refresh_views()
        self.mark_dirty()

    def _on_y_spin_changed(self, spin: Gtk.SpinButton) -> None:
        if self._updating_ui:
            return
        mon = self.monitors[self.selected_idx]
        mon.y = int(round(spin.get_value()))
        normalize_coordinates(self.monitors)
        self.refresh_views()
        self.mark_dirty()

    def _clear_identify_windows(self) -> bool:
        for w in self._identify_windows:
            try:
                w.close()
            except Exception:
                pass
        self._identify_windows.clear()
        return False

    def _on_identify_clicked(self, _btn: Gtk.Button) -> None:
        """Flash large display number overlays on every physical screen (just like Windows)."""
        self._clear_identify_windows()
        display = Gdk.Display.get_default()
        gdk_mons = display.get_monitors() if display else None
        gdk_by_conn: Dict[str, Gdk.Monitor] = {}
        if gdk_mons:
            for i in range(gdk_mons.get_n_items()):
                gm = gdk_mons.get_item(i)
                conn = gm.get_connector() if gm else None
                if conn:
                    gdk_by_conn[conn] = gm

        for mon in self.monitors:
            title = f"DisplayIdentify-{mon.name}"
            # Register temporary Hyprland window rule to place badge cleanly on that monitor without stealing focus
            lua = (
                f'hl.window_rule({{ match = {{ title = "^{title}$" }}, '
                f'float = true, pin = true, center = true, monitor = "{mon.name}", '
                f'no_initial_focus = true, size = {{ 210, 150 }} }})'
            )
            subprocess.run([HYPRCTL_BIN, "eval", lua], capture_output=True, check=False)

            ow = Gtk.Window(application=self.get_application(), title=title)
            ow.set_decorated(False)
            ow.set_resizable(False)
            ow.set_default_size(210, 150)
            ow.add_css_class("identify-overlay")

            box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=2)
            box.set_valign(Gtk.Align.CENTER)
            box.set_halign(Gtk.Align.CENTER)
            box.set_margin_top(16)
            box.set_margin_bottom(16)
            box.set_margin_start(22)
            box.set_margin_end(22)

            num = Gtk.Label(label=str(mon.display_num))
            num.add_css_class("identify-num")
            sub = Gtk.Label(label=f"{mon.name} • {mon.hz}Hz")
            sub.add_css_class("identify-sub")
            box.append(num)
            box.append(sub)
            ow.set_child(box)
            ow.present()
            self._identify_windows.append(ow)

        GLib.timeout_add(2400, self._clear_identify_windows)

    def _sync_sddm_and_boot_cursor(self, main_name: str) -> None:
        if not self.sync_boot_check.get_active():
            return
        candidates = [
            os.path.dirname(os.path.abspath(__file__)),
            os.path.expanduser("~/.local/share/bin"),
            os.path.expanduser("~/cachy-os-config-related"),
        ]
        for base in candidates:
            cursor_py = os.path.join(base, "setup-initial-cursor-screen.py")
            if os.path.isfile(cursor_py):
                subprocess.run(
                    ["python3", cursor_py, "--set", main_name],
                    capture_output=True,
                    check=False,
                )
                break
        for base in candidates:
            sddm_py = os.path.join(base, "sddm-screen-config.py")
            if os.path.isfile(sddm_py):
                subprocess.run(
                    ["python3", sddm_py, "--set", main_name],
                    capture_output=True,
                    check=False,
                )
                break

    def apply_and_save(self, close_if_installer: bool = True) -> None:
        normalize_coordinates(self.monitors)
        conf_text = build_monitors_conf_text(self.monitors, self.main_idx)
        os.makedirs(os.path.dirname(MONITORS_CONF), exist_ok=True)
        try:
            with open(MONITORS_CONF, "w", encoding="utf-8") as fh:
                fh.write(conf_text)
        except OSError as exc:
            self._set_status(f"Failed to write monitors.conf: {exc}", "status-err")
            return

        main_name = self.monitors[self.main_idx].name
        self._sync_sddm_and_boot_cursor(main_name)

        res = subprocess.run(
            [HYPRCTL_BIN, "reload"], capture_output=True, text=True, check=False
        )
        if res.returncode == 0:
            self._set_status("✓ Saved to monitors.conf and applied live!", "status-ok")
            if self.installer_mode and close_if_installer:
                GLib.timeout_add(450, self._finish_installer)
        else:
            err = (res.stderr or res.stdout or "reload error").strip()
            self._set_status(f"Saved, but hyprctl reload returned: {err}", "status-err")

    def _finish_installer(self) -> bool:
        self.close()
        return False

    def _on_apply(self, _btn: Gtk.Button) -> None:
        self.apply_and_save(close_if_installer=True)

    def _on_revert(self, _btn: Gtk.Button) -> None:
        self.monitors = copy.deepcopy(self.initial_monitors)
        self.main_idx = self.initial_main_idx
        self.refresh_views()
        self.apply_and_save(close_if_installer=False)
        self._set_status("↩ Reverted to previous display configuration", "status-ok")


class MonitorLayoutApp(Adw.Application):
    def __init__(self, installer_mode: bool = False):
        super().__init__(application_id="org.cachyos.monitorlayout")
        self.installer_mode = installer_mode

    def do_activate(self):
        win = self.props.active_window
        if not win:
            win = MonitorLayoutWindow(self, installer_mode=self.installer_mode)
        win.present()


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Windows-style Interactive Hyprland Display Settings & Monitor Layout GUI"
    )
    parser.add_argument(
        "--installer",
        action="store_true",
        help="Run in installer mode (syncs SDDM & boot cursor and closes after Apply & Continue)",
    )
    parser.add_argument(
        "--dump-plan",
        action="store_true",
        help="Print generated monitors.conf for active monitors without modifying files",
    )
    args = parser.parse_args()

    if args.dump_plan:
        monitors = load_hyprland_monitors()
        main_idx = pick_default_main_index(monitors)
        print(build_monitors_conf_text(monitors, main_idx), end="")
        return 0

    app = MonitorLayoutApp(installer_mode=args.installer)
    return app.run(None)


if __name__ == "__main__":
    sys.exit(main())
