"""Real macOS keyboard backend (PyObjC Quartz). Only module that touches macOS.

Importing this module is safe on any OS; Quartz is loaded when a backend is created.
"""
from __future__ import annotations

import subprocess
import sys

from engine.keyboard_model import KC_ESCAPE, KC_SHIFT

SETTINGS_URL = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
INPUT_MONITORING_URL = "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"
CORNER_PX = 3  # failsafe: cursor inside the top-left 3x3 px of the main display


def is_macos() -> bool:
    return sys.platform == "darwin"


def accessibility_trusted(prompt: bool = False) -> bool:
    """True if this process may post events. prompt=True shows the system dialog."""
    if not is_macos():
        return False
    try:
        from ApplicationServices import AXIsProcessTrustedWithOptions, kAXTrustedCheckOptionPrompt
        return bool(AXIsProcessTrustedWithOptions({kAXTrustedCheckOptionPrompt: bool(prompt)}))
    except Exception:
        return False


def open_accessibility_settings() -> None:
    subprocess.Popen(["open", SETTINGS_URL])


class QuartzBackend:
    def __init__(self) -> None:
        import Quartz as Q  # noqa: N817
        self.Q = Q
        self.src = Q.CGEventSourceCreate(Q.kCGEventSourceStateHIDSystemState)
        self._shift_flag = Q.kCGEventFlagMaskShift
        self._nc = Q.kCGEventFlagMaskNonCoalesced
        self.esc_seen_ever = False

    # ---- posting ----
    def _post(self, code: int, down: bool, shift: bool, uni: str | None = None) -> None:
        Q = self.Q
        ev = Q.CGEventCreateKeyboardEvent(self.src, code, down)
        if uni:
            Q.CGEventKeyboardSetUnicodeString(ev, len(uni.encode("utf-16-le")) // 2, uni)
        Q.CGEventSetFlags(ev, (self._shift_flag if shift else 0) | self._nc)
        Q.CGEventPost(Q.kCGHIDEventTap, ev)

    def key_down(self, ev, shift: bool) -> None:
        self._post(ev.code, True, shift, ev.uni)

    def key_up(self, ev, shift: bool) -> None:
        self._post(ev.code, False, shift, ev.uni)

    def shift_down(self) -> None:
        self._post(KC_SHIFT, True, True)

    def shift_up(self) -> None:
        self._post(KC_SHIFT, False, False)

    # ---- abort checks (polled by the player every slice) ----
    def abort_reason(self) -> str | None:
        Q = self.Q
        if Q.CGEventSourceKeyState(Q.kCGEventSourceStateHIDSystemState, KC_ESCAPE):
            self.esc_seen_ever = True
            return "Esc pressed"
        loc = Q.CGEventGetLocation(Q.CGEventCreate(None))
        if loc.x < CORNER_PX and loc.y < CORNER_PX:
            return "mouse in top-left corner"
        return None
