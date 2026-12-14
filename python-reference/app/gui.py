"""tkinter/ttk GUI for Human Typer."""
from __future__ import annotations

import queue
import random
import threading
import time
import tkinter as tk
from dataclasses import asdict, replace
from tkinter import ttk

from backends import mac_quartz
from engine.planner import Plan, plan as make_plan
from engine.player import Player
from engine.profile import PRESETS, Profile, apply_preset, load_profile, save_profile
from engine.stats import estimate_line, fmt_duration
from engine.timeline import build_timeline

DEBOUNCE_MS = 400        # PRD: estimate updates within 400 ms of a change
FOCUS_SETTLE_S = 0.6     # PRD F6/F8: typing (re)starts 0.6 s after Typer loses focus
POLL_MS = 100
PLACEHOLDER = "Paste the text to type here…"
BANNER_TEXT = ("Allow Accessibility for Terminal (or the app that launched Python) in "
               "System Settings → Privacy & Security → Accessibility, then restart Human Typer.")
FOOTER = "Esc or mouse in the top-left corner = emergency stop"

# (key, label, lo, hi, step, format)
SLIDERS = [
    ("wpm", "Speed (WPM)", 15, 160, 1, "{:.0f}"),
    ("variation", "Rhythm variation", 0, 100, 1, "{:.0f}"),
    ("typos", "Typos (per 100 words)", 0, 20, 0.5, "{:.1f}"),
    ("noticing", "Typo noticing (late → instant)", 0, 100, 1, "{:.0f}"),
    ("thinking", "Thinking pauses", 0, 100, 1, "{:.0f}"),
]


class App:
    def __init__(self, root: tk.Tk):
        self.root = root
        self.profile = load_profile()
        self.seed = random.randrange(1 << 31)
        self.q: queue.Queue = queue.Queue()
        self.state = "idle"  # idle | planning | countdown | waiting | running
        self.player: Player | None = None
        self.thread: threading.Thread | None = None
        self.cache: tuple | None = None   # (key, Plan)
        self.est_version = 0
        self.est_after = None
        self.run_plan: Plan | None = None
        self.run_start = 0.0
        self.focus_free_since: float | None = None
        self._applying = False
        self.vars: dict[str, tk.Variable] = {}
        self.value_labels: dict[str, ttk.Label] = {}

        root.title("Human Typer")
        root.geometry("560x720")
        root.minsize(480, 600)
        root.protocol("WM_DELETE_WINDOW", self.quit)
        self._build()
        self._load_into_widgets()
        self.refresh_banner(prompt=True)
        self.update_counter()
        self.schedule_estimate()
        root.after(POLL_MS, self.tick)

    # ------------------------------------------------------------------ UI
    def _build(self) -> None:
        r = self.root
        outer = ttk.Frame(r, padding=10)
        outer.pack(fill="both", expand=True)
        outer.columnconfigure(0, weight=1)
        outer.rowconfigure(1, weight=1)

        self.banner = tk.Frame(outer, bg="#fff3cd", padx=8, pady=6)
        ttk.Label(self.banner, text=BANNER_TEXT, wraplength=420, background="#fff3cd").pack(side="left", fill="x", expand=True)
        ttk.Button(self.banner, text="Open Settings", command=mac_quartz.open_accessibility_settings).pack(side="right", padx=(8, 0))

        # text area
        tf = ttk.Frame(outer)
        tf.grid(row=1, column=0, sticky="nsew", pady=(6, 4))
        tf.columnconfigure(0, weight=1)
        tf.rowconfigure(0, weight=1)
        self.text = tk.Text(tf, wrap="word", undo=True, height=10, font=("Menlo", 12), padx=6, pady=4)
        sb = ttk.Scrollbar(tf, command=self.text.yview)
        self.text.configure(yscrollcommand=sb.set)
        self.text.grid(row=0, column=0, sticky="nsew")
        sb.grid(row=0, column=1, sticky="ns")
        self.placeholder = tk.Label(self.text, text=PLACEHOLDER, fg="#888", bg=self.text.cget("bg"), anchor="w")
        self.placeholder.place(x=8, y=5)
        self.placeholder.bind("<Button-1>", lambda e: self.text.focus_set())
        self.text.bind("<<Modified>>", self._on_text_modified)
        self.text.bind("<Tab>", lambda e: (self.text.insert("insert", "\t"), "break")[1])

        bar = ttk.Frame(outer)
        bar.grid(row=2, column=0, sticky="ew")
        ttk.Button(bar, text="Paste from clipboard", command=self.paste).pack(side="left")
        ttk.Button(bar, text="Clear", command=self.clear).pack(side="left", padx=6)
        self.counter = ttk.Label(bar, text="0 characters · 0 words")
        self.counter.pack(side="right")

        # settings
        sf = ttk.LabelFrame(outer, text="Typing style", padding=8)
        sf.grid(row=3, column=0, sticky="ew", pady=8)
        sf.columnconfigure(1, weight=1)
        row = 0
        ttk.Label(sf, text="Preset").grid(row=row, column=0, sticky="w")
        self.vars["preset"] = tk.StringVar()
        cb = ttk.Combobox(sf, textvariable=self.vars["preset"], values=list(PRESETS) + ["Custom"], state="readonly")
        cb.grid(row=row, column=1, columnspan=2, sticky="ew", pady=2)
        cb.bind("<<ComboboxSelected>>", self._on_preset)
        for key, label, lo, hi, step, fmt in SLIDERS:
            row += 1
            ttk.Label(sf, text=label).grid(row=row, column=0, sticky="w")
            v = tk.DoubleVar()
            self.vars[key] = v
            ttk.Scale(sf, from_=lo, to=hi, variable=v, command=lambda _x, k=key, s=step: self._on_slider(k, s)
                      ).grid(row=row, column=1, sticky="ew", padx=6)
            if key == "wpm":  # exact entry: type any value 15-160
                sp = ttk.Spinbox(sf, from_=lo, to=hi, increment=1, width=5, textvariable=v,
                                 command=lambda: self._on_wpm_entry())
                sp.grid(row=row, column=2)
                sp.bind("<Return>", lambda e: self._on_wpm_entry())
                sp.bind("<FocusOut>", lambda e: self._on_wpm_entry())
                sp.bind("<KeyRelease>", lambda e: self.schedule_estimate())
                continue
            lab = ttk.Label(sf, width=5, anchor="e")
            lab.grid(row=row, column=2)
            self.value_labels[key] = lab
        for key, text in (("punct_pauses", "Punctuation and paragraph pauses"), ("drift", "Speed drift"),
                          ("rollover", "Key rollover"), ("strip_indent", "Strip leading indentation")):
            row += 1
            self.vars[key] = tk.BooleanVar()
            ttk.Checkbutton(sf, text=text, variable=self.vars[key], command=self._on_option).grid(
                row=row, column=0, columnspan=3, sticky="w")
        row += 1
        ttk.Label(sf, text="New line key").grid(row=row, column=0, sticky="w")
        self.vars["newline_key"] = tk.StringVar()
        nl = ttk.Combobox(sf, textvariable=self.vars["newline_key"], values=["Enter", "Shift+Enter"], state="readonly")
        nl.grid(row=row, column=1, columnspan=2, sticky="ew", pady=2)
        nl.bind("<<ComboboxSelected>>", lambda e: self._on_option())
        row += 1
        ttk.Label(sf, text="Start delay (s)").grid(row=row, column=0, sticky="w")
        self.vars["start_delay"] = tk.IntVar()
        ttk.Spinbox(sf, from_=1, to=30, width=5, textvariable=self.vars["start_delay"],
                    command=self._on_option).grid(row=row, column=1, sticky="w", padx=6)

        # run controls
        rf = ttk.Frame(outer)
        rf.grid(row=4, column=0, sticky="ew")
        rf.columnconfigure(0, weight=1)
        self.estimate = ttk.Label(rf, text="", wraplength=520)
        self.estimate.grid(row=0, column=0, columnspan=3, sticky="w")
        self.btn_type = ttk.Button(rf, text="Type", command=self.start)
        self.btn_type.grid(row=1, column=0, sticky="ew", pady=6)
        self.btn_pause = ttk.Button(rf, text="Pause", command=self.toggle_pause, state="disabled")
        self.btn_pause.grid(row=1, column=1, padx=6)
        self.btn_stop = ttk.Button(rf, text="Stop", command=self.stop, state="disabled")
        self.btn_stop.grid(row=1, column=2)
        self.progress = ttk.Progressbar(rf, maximum=1.0)
        self.progress.grid(row=2, column=0, columnspan=3, sticky="ew")
        self.prog_label = ttk.Label(rf, text="")
        self.prog_label.grid(row=3, column=0, columnspan=3, sticky="w")
        self.status = ttk.Label(rf, text="Ready.", wraplength=520)
        self.status.grid(row=4, column=0, columnspan=3, sticky="w")
        ttk.Label(outer, text=FOOTER, foreground="#666").grid(row=5, column=0, pady=(6, 0))

    def _load_into_widgets(self) -> None:
        self._applying = True
        p = self.profile
        for k, v in self.vars.items():
            v.set(getattr(p, k))
        self._applying = False
        self._refresh_value_labels()

    def _refresh_value_labels(self) -> None:
        for key, _l, _lo, _hi, _st, fmt in SLIDERS:
            if key not in self.value_labels:
                continue
            self.value_labels[key].configure(text=fmt.format(self.vars[key].get()))

    # --------------------------------------------------------- settings events
    def _read_profile(self) -> Profile:
        p = self.profile
        for k, v in self.vars.items():
            try:
                setattr(p, k, v.get())
            except tk.TclError:
                pass
        return p.clamped()

    def _on_preset(self, _e=None) -> None:
        name = self.vars["preset"].get()
        if name in PRESETS:
            apply_preset(self.profile, name)
            self._load_into_widgets()
            self.schedule_estimate()

    def _on_slider(self, key: str, step: float) -> None:
        if self._applying:
            return
        v = self.vars[key]
        q = round(v.get() / step) * step
        if abs(q - v.get()) > 1e-9:
            v.set(q)
        self.vars["preset"].set("Custom")
        self._refresh_value_labels()
        self.schedule_estimate()

    def _on_wpm_entry(self) -> None:
        if self._applying:
            return
        try:
            val = float(self.vars["wpm"].get())
        except (tk.TclError, ValueError):
            val = self.profile.wpm
        self.vars["wpm"].set(min(160, max(15, val)))
        self.vars["preset"].set("Custom")
        self.schedule_estimate()

    def _on_option(self) -> None:
        if not self._applying:
            self.schedule_estimate()

    # --------------------------------------------------------------- text area
    def _on_text_modified(self, _e=None) -> None:
        if self.text.edit_modified():
            self.text.edit_modified(False)
            self.update_counter()
            self.schedule_estimate()

    def get_text(self) -> str:
        return self.text.get("1.0", "end-1c")

    def update_counter(self) -> None:
        t = self.get_text()
        self.counter.configure(text=f"{len(t):,} characters · {len(t.split()):,} words")
        if t:
            self.placeholder.place_forget()
        else:
            self.placeholder.place(x=8, y=5)
        if self.state == "idle":
            self.btn_type.configure(state="normal" if t.strip() else "disabled")

    def paste(self) -> None:
        try:
            clip = self.root.clipboard_get()
        except tk.TclError:
            return
        self.text.insert("insert", clip)

    def clear(self) -> None:
        self.text.delete("1.0", "end")

    # ---------------------------------------------------------------- estimate
    def schedule_estimate(self) -> None:
        if self.est_after:
            self.root.after_cancel(self.est_after)
        self.est_after = self.root.after(DEBOUNCE_MS, self._compute_estimate)

    def _compute_estimate(self) -> None:
        self.est_after = None
        text, prof, seed = self.get_text(), self._read_profile(), self.seed
        if not text.strip():
            self.estimate.configure(text="Paste some text to see an estimate.")
            return
        self.est_version += 1
        ver = self.est_version
        self.estimate.configure(text="Estimating…")

        def work() -> None:
            try:
                p = make_plan(text, prof, seed)
                self.q.put(("plan", ver, (text, asdict(prof), seed), p))
            except Exception as e:  # pragma: no cover
                self.q.put(("plan_error", ver, str(e), None))
        threading.Thread(target=work, daemon=True).start()

    # --------------------------------------------------------------------- run
    def start(self) -> None:
        if self.state != "idle" or not self.get_text().strip():
            return
        prof = self._read_profile()
        save_profile(prof)
        self.frozen = (self.get_text(), prof, self.seed)
        if not mac_quartz.accessibility_trusted(prompt=False) and mac_quartz.is_macos():
            self.refresh_banner(prompt=False, force=True)
        self._set_state("planning")
        self.status.configure(text="Planning…")
        text, p, seed = self.frozen
        key = (text, asdict(p), seed)
        if self.cache and self.cache[0] == key:
            self._begin_countdown(self.cache[1])
            return

        def work() -> None:
            try:
                self.q.put(("frozen", 0, key, make_plan(text, p, seed)))
            except Exception as e:
                self.q.put(("plan_error", 0, str(e), None))
        threading.Thread(target=work, daemon=True).start()

    def _begin_countdown(self, plan: Plan) -> None:
        self.run_plan = plan
        self._set_state("countdown")
        self._countdown(int(self.frozen[1].start_delay))

    def _countdown(self, n: int) -> None:
        if self.state != "countdown":
            return
        if n <= 0:
            self._set_state("waiting")
            self.focus_free_since = None
            return
        self.status.configure(text=f"Click into the target window… {n}")
        self.root.after(1000, self._countdown, n - 1)

    def _typer_focused(self) -> bool:
        try:
            return self.root.focus_displayof() is not None
        except (tk.TclError, KeyError):
            return True

    def _launch(self) -> None:
        plan, prof = self.run_plan, self.frozen[1]
        events = build_timeline(plan, prof)
        if mac_quartz.is_macos():
            backend = mac_quartz.QuartzBackend()
        else:
            from backends.terminal_preview import TerminalBackend
            backend = TerminalBackend()  # dev fallback: prints to stdout
        self.player = Player(events, backend)
        self.run_start = time.perf_counter()
        self.focus_free_since = None
        self._set_state("running")
        self.status.configure(text="Typing…")

        def work() -> None:
            status = self.player.run()
            self.q.put(("done", 0, status, None))
        self.thread = threading.Thread(target=work, daemon=True)
        self.thread.start()

    def toggle_pause(self) -> None:
        pl = self.player
        if not pl or self.state != "running":
            return
        if pl.paused:
            pl.resume()
            self.status.configure(text="Typing… (click into the target window)")
        else:
            pl.pause(auto=False)
            self.status.configure(text="Paused.")
        self._sync_pause_button()

    def stop(self) -> None:
        if self.player and self.state == "running":
            self.player.stop()
        elif self.state in ("countdown", "waiting", "planning"):
            self._finish("stopped")

    def _sync_pause_button(self) -> None:
        pl = self.player
        self.btn_pause.configure(text="Resume" if pl and pl.paused else "Pause")

    def _set_state(self, state: str) -> None:
        self.state = state
        idle = state == "idle"
        has_text = bool(self.get_text().strip())
        self.btn_type.configure(state="normal" if idle and has_text else "disabled")
        self.btn_stop.configure(state="disabled" if idle else "normal")
        self.btn_pause.configure(state="normal" if state == "running" else "disabled", text="Pause")
        self.text.configure(state="normal" if idle else "disabled")

    def _finish(self, status: str) -> None:
        msg = {"done": "Finished.", "stopped": "Stopped."}.get(status, status.capitalize())
        self.status.configure(text=msg)
        self.player = None
        self.seed = random.randrange(1 << 31)  # F10: next run plays differently
        self._set_state("idle")
        self.progress.configure(value=0)
        self.schedule_estimate()

    # ------------------------------------------------------------ periodic tick
    def tick(self) -> None:
        try:
            while True:
                kind, ver, info, plan = self.q.get_nowait()
                if kind == "plan" and ver == self.est_version:
                    self.cache = ((info[0], info[1], info[2]), plan)
                    self.estimate.configure(text=f"At {info[1]['wpm']:g} WPM: " + estimate_line(plan))
                elif kind == "plan_error":
                    self.status.configure(text=f"Planning failed: {info}")
                    if self.state == "planning":
                        self._finish("planning failed")
                elif kind == "frozen" and self.state == "planning":
                    self._begin_countdown(plan)
                elif kind == "done":
                    self._finish(info)
        except queue.Empty:
            pass
        now = time.perf_counter()
        focused = self._typer_focused()
        if self.state == "waiting":
            if focused:
                self.focus_free_since = None
                self.status.configure(text="Click into the window you want to type in")
            else:
                self.focus_free_since = self.focus_free_since or now
                if now - self.focus_free_since >= FOCUS_SETTLE_S:
                    self._launch()
        elif self.state == "running" and self.player:
            pl = self.player
            if focused and not pl.paused:
                pl.pause(auto=True)  # F8: never type into our own window
                self.status.configure(text="Paused: Typer window is focused")
            elif not focused and pl.paused and pl.auto_paused:
                self.focus_free_since = self.focus_free_since or now
                if now - self.focus_free_since >= FOCUS_SETTLE_S:
                    pl.resume()
                    self.focus_free_since = None
                    self.status.configure(text="Typing…")
            else:
                self.focus_free_since = None
            self._sync_pause_button()
            self._update_progress()
        self.root.after(POLL_MS, self.tick)

    def _update_progress(self) -> None:
        pl, plan = self.player, self.run_plan
        if not pl or not plan or not pl.total:
            return
        frac = pl.done / pl.total
        self.progress.configure(value=frac)
        elapsed = max(time.perf_counter() - self.run_start, 1e-6)
        remaining = max(plan.total_time - pl.t_now, 0.0)
        wpm = (len(plan.text) * frac / 5) / (elapsed / 60)
        self.prog_label.configure(
            text=f"{pl.done}/{pl.total} strokes · {fmt_duration(remaining)} left · {wpm:.0f} WPM effective")

    # ------------------------------------------------------------------ banner
    def refresh_banner(self, prompt: bool = False, force: bool = False) -> None:
        ok = (not mac_quartz.is_macos()) or mac_quartz.accessibility_trusted(prompt=prompt)
        if ok and not force:
            self.banner.grid_forget()
        else:
            self.banner.grid(row=0, column=0, sticky="ew")

    # -------------------------------------------------------------------- quit
    def quit(self) -> None:
        if self.player:
            self.player.stop()
        if self.thread:
            self.thread.join(timeout=1.0)
        save_profile(self._read_profile())
        self.root.destroy()


def run_gui() -> int:
    try:
        root = tk.Tk()
    except Exception as e:  # tkinter missing a display / Tk
        print(f"Cannot start the GUI: {e}")
        return 1
    App(root)
    root.mainloop()
    return 0
