#!/usr/bin/env python3
"""Integration checks for SkyMac, driven through `skyprobe` against a running SkyTestBench.

Started by run.sh. Python standard library only. Every check compares what the actuator/perceiver
did with what the bench recorded in its event log (events.jsonl) and state file (state.json).
"""
import argparse
import json
import os
import statistics
import struct
import subprocess
import sys
import time

BENCH = "SkyTestBench"
ap = argparse.ArgumentParser()
ap.add_argument("--bin", required=True)
ap.add_argument("--out", required=True)
ap.add_argument("filters", nargs="*")
ARGS = ap.parse_args()
PROBE = os.path.join(ARGS.bin, "skyprobe")
EVENTS = os.path.join(ARGS.out, "events.jsonl")
STATE = os.path.join(ARGS.out, "state.json")

click_ms = []      # latency of coordinate clicks (pointer glide + down/up), for the report
press_ms = []      # latency of AXPress
notes = []         # measured numbers printed under the table


class Abort(Exception):
    """Raised when continuing would be unsafe (the bench is not frontmost)."""


# ---------------------------------------------------------------- helpers

def probe(*args, timeout=30):
    p = subprocess.run([PROBE, *args], capture_output=True, text=True, timeout=timeout)
    return p.returncode, p.stdout, p.stderr


def probe_json(*args, timeout=30):
    rc, out, err = probe(*args, timeout=timeout)
    lines = [l for l in out.strip().splitlines() if l.startswith("{") or l.startswith("[")]
    assert lines, f"skyprobe {' '.join(args)} gave no JSON (rc={rc}): {out!r} {err!r}"
    return rc, json.loads(lines[-1])


def q(s):
    return json.dumps(s, ensure_ascii=False)


def act(*lines, speed=None, expect_ok=True, require=BENCH):
    """Runs DSL lines; returns the per-line results. Refuses to send input unless the bench is frontmost."""
    cmd = ["act", "--json"]
    if require:
        cmd += ["--require-app", require]
    if speed is not None:
        cmd += ["--speed", str(speed)]
    rc, res = probe_json(*cmd, *lines)
    if expect_ok:
        bad = [r for r in res if not r["outcome"].startswith("ok")]
        if bad and "not sending input" in bad[0]["outcome"]:
            raise Abort(bad[0]["outcome"])
        assert rc == 0 and not bad, f"act failed: {bad or res}"
    return res


def observe(image=None):
    args = ["observe", "--json"] + (["--image", image] if image else [])
    rc, o = probe_json(*args)
    assert rc == 0, "observe failed"
    return o


def state():
    for _ in range(20):
        try:
            with open(STATE) as f:
                return json.load(f)
        except (OSError, ValueError):
            time.sleep(0.05)
    raise AssertionError("state.json unreadable")


def events():
    out = []
    with open(EVENTS) as f:
        for line in f:
            line = line.strip()
            if line:
                out.append(json.loads(line))
    return out


def mark():
    return len(events())


def wait_events(start, pred, timeout=2.5, what="event"):
    """Events logged since `start`, once one of them satisfies pred."""
    deadline = time.time() + timeout
    while True:
        new = events()[start:]
        if any(pred(e) for e in new):
            return new
        if time.time() > deadline:
            raise AssertionError(f"no {what} within {timeout}s; new events: {new}")
        time.sleep(0.03)


def wait_state(pred, timeout=2.5, what="state"):
    deadline = time.time() + timeout
    while True:
        s = state()
        if pred(s):
            return s
        if time.time() > deadline:
            raise AssertionError(f"{what} not reached within {timeout}s; state: "
                                 f"{ {k: v for k, v in s.items() if k not in ('frames', 'rows')} }")
        time.sleep(0.03)


def centre(frame):
    return int(frame[0] + frame[2] / 2), int(frame[1] + frame[3] / 2)


def pt(p):
    return f"{int(p[0])},{int(p[1])}"


def frame_of(name):
    return state()["frames"][name]


def find(obs, role, title):
    hits = [e for e in obs["elements"] if e["role"] == role and e["title"] == title]
    assert len(hits) == 1, f"expected exactly one {role} \"{title}\" in outline, got {len(hits)}"
    return hits[0]


def ensure_frontmost():
    s = state()
    o = observe()
    if not s.get("active") or o["app"] != BENCH:
        raise Abort(f"bench is not frontmost (active={s.get('active')}, frontmost app={o['app']!r})")
    return o


def close(a, b, tol):
    return abs(a[0] - b[0]) <= tol and abs(a[1] - b[1]) <= tol


# ---------------------------------------------------------------- image helpers (sips + BMP)

def jpeg_size(path):
    with open(path, "rb") as f:
        data = f.read()
    assert data[:3] == b"\xff\xd8\xff", "not a JPEG (bad magic)"
    assert data[-2:] == b"\xff\xd9", "JPEG is truncated"
    i = 2
    while i < len(data):
        assert data[i] == 0xFF, "bad JPEG marker"
        m = data[i + 1]
        if m in (0xC0, 0xC1, 0xC2):
            h, w = struct.unpack(">HH", data[i + 5:i + 9])
            return w, h
        i += 2 + struct.unpack(">H", data[i + 2:i + 4])[0]
    raise AssertionError("no SOF marker in JPEG")


class Bitmap:
    def __init__(self, jpeg):
        bmp = jpeg + ".bmp"
        subprocess.run(["sips", "-s", "format", "bmp", jpeg, "--out", bmp], capture_output=True, check=True)
        with open(bmp, "rb") as f:
            d = f.read()
        assert d[:2] == b"BM"
        self.off = struct.unpack("<I", d[10:14])[0]
        self.w, h = struct.unpack("<ii", d[18:26])
        self.h, self.flip = abs(h), h > 0
        self.bpp = struct.unpack("<H", d[28:30])[0] // 8
        self.row = (self.w * self.bpp + 3) & ~3
        self.d = d

    def px(self, x, y):
        yy = self.h - 1 - y if self.flip else y
        o = self.off + yy * self.row + x * self.bpp
        return self.d[o + 2], self.d[o + 1], self.d[o]      # BGR → RGB

    def mean(self, x, y, w, h, step=3):
        xs = range(int(x), int(x + w), step)
        ys = range(int(y), int(y + h), step)
        n = len(xs) * len(ys)
        s = [0, 0, 0]
        for yy in ys:
            for xx in xs:
                p = self.px(xx, yy)
                s[0] += p[0]; s[1] += p[1]; s[2] += p[2]
        return tuple(v / n for v in s)


def region_diff(a, b, x, y, w, h, step=3):
    total, n = 0, 0
    for yy in range(int(y), int(y + h), step):
        for xx in range(int(x), int(x + w), step):
            pa, pb = a.px(xx, yy), b.px(xx, yy)
            total += abs(pa[0] - pb[0]) + abs(pa[1] - pb[1]) + abs(pa[2] - pb[2])
            n += 3
    return total / n


# ---------------------------------------------------------------- tests

TESTS = []


def test(fn):
    TESTS.append(fn)
    return fn


@test
def outline_lists_bench_controls():
    o = ensure_frontmost()
    assert o["window"] == BENCH, f"window title {o['window']!r}"
    assert o["screen"] == [1470, 956] or o["screen"][0] > 0
    ids = [e["id"] for e in o["elements"]]
    assert ids == list(range(1, len(ids) + 1)), "ids are not 1…n"
    assert len(ids) <= 150
    frames = state()["frames"]
    expected = [("button", "Apple", "Apple"), ("button", "Banana", "Banana"), ("button", "Cherry", "Cherry"),
                ("checkbox", "Subscribe", "Subscribe"), ("popup", "Fruit", "Fruit"), ("textfield", "Name", "Name"),
                ("textfield", "Password", "Password"), ("textarea", "Notes", "Notes")]
    for role, title, key in expected:
        e = find(o, role, title)
        c = (e["frame"]["x"] + e["frame"]["width"] / 2, e["frame"]["y"] + e["frame"]["height"] / 2)
        f = frames[key]
        assert f[0] <= c[0] <= f[0] + f[2] and f[1] <= c[1] <= f[1] + f[3], \
            f"{title}: outline centre {c} is outside the control's real frame {f}"
        assert e["enabled"] is True
    assert find(o, "popup", "Fruit")["value"] == state()["fruit"]
    rows = [e for e in o["elements"] if e["role"] == "row"]
    assert [r["title"] for r in rows[:3]] == ["Row 1", "Row 2", "Row 3"], [r["title"] for r in rows[:3]]
    assert 10 <= len(rows) <= 20, f"only visible rows should be listed, got {len(rows)}"
    # reading order: Apple before Banana before Cherry before Name before Notes
    order = [find(o, r, t)["id"] for r, t in [("button", "Apple"), ("button", "Banana"), ("button", "Cherry"),
                                             ("textfield", "Name"), ("textarea", "Notes")]]
    assert order == sorted(order), f"not in reading order: {order}"
    assert find(o, "button", "close window")["id"] < find(o, "button", "Apple")["id"]


@test
def click_buttons_by_coordinates():
    ensure_frontmost()
    for name in ["Apple", "Banana", "Cherry"]:
        before = state()["counts"][name]
        m = mark()
        c = centre(frame_of(name))
        res = act(f"click {pt(c)}")
        click_ms.append(res[0]["ms"])
        new = wait_events(m, lambda e: e["event"] == "button", what=f"button event for {name}")
        got = [e["name"] for e in new if e["event"] == "button"]
        assert got == [name], f"clicked {name} at {c}, bench logged {got}"
        wait_state(lambda s: s["counts"][name] == before + 1, what=f"count of {name}")
        cur = observe()["cursor"]
        assert close(cur, c, 1), f"pointer is at {cur}, expected {c}"


@test
def click_instant_speed_zero():
    ensure_frontmost()
    m = mark()
    res = act(f"click {pt(centre(frame_of('Cherry')))}", speed=0)
    new = wait_events(m, lambda e: e["event"] == "button")
    assert [e["name"] for e in new if e["event"] == "button"] == ["Cherry"]
    notes.append(f"click latency at speed 0: {res[0]['ms']} ms")


@test
def press_buttons_by_outline_id():
    o = ensure_frontmost()
    act("move 700,640")
    cursor0 = observe()["cursor"]
    for name in ["Apple", "Banana", "Cherry"]:
        m = mark()
        res = act(f"press #{find(o, 'button', name)['id']}")
        press_ms.append(res[0]["ms"])
        new = wait_events(m, lambda e: e["event"] == "button", what=f"button event for press {name}")
        got = [e["name"] for e in new if e["event"] == "button"]
        assert got == [name], f"pressed {name}, bench logged {got}"
    assert close(observe()["cursor"], cursor0, 1), "AXPress must not move the pointer"


@test
def type_unicode_into_name():
    ensure_frontmost()
    text = "Zoë Müller ÄÖÜß € 😀 naïve – 日本"
    act(f"click {pt(centre(frame_of('Name')))}")
    wait_state(lambda s: s["focused"] == "Name", what="focus on Name")
    act("key cmd+a", "key delete", f"type {q(text)}")
    wait_state(lambda s: s["name"] == text, what="typed name")
    last = events()[-1]
    assert (last["event"], last["field"], last["value"]) == ("text", "Name", text), last


@test
def select_all_then_replace():
    ensure_frontmost()
    act(f"click {pt(centre(frame_of('Name')))}", "key cmd+a", f"type {q('Replaced by cmd+a')}")
    wait_state(lambda s: s["name"] == "Replaced by cmd+a", what="replacement text")


@test
def type_multiline_into_notes():
    ensure_frontmost()
    text = "Line 1\nZeile zwei: äöü ÄÖÜ ß\n\tTabbed 🚀 end\nThe quick brown fox jumps over the lazy dog 0123456789 " \
           "and keeps running well past twenty UTF-16 units 👩‍👩‍👧‍👦 ok"
    act(f"click {pt(centre(frame_of('Notes')))}")
    wait_state(lambda s: s["focused"] == "Notes", what="focus on Notes")
    act("key cmd+a", "key delete", f"type {q(text)}")
    s = wait_state(lambda s: s["notes"] == text, what="typed notes")
    assert s["notes"].count("\n") == 3


@test
def key_combos_reach_menu():
    ensure_frontmost()
    for combo in ["cmd+k", "cmd+shift+l", "shift+cmd+l"]:
        m = mark()
        act(f"key {combo}")
        new = wait_events(m, lambda e: e["event"] == "key", what=f"key event for {combo}")
        want = "cmd+shift+l" if "l" in combo else "cmd+k"
        assert [e["keys"] for e in new if e["event"] == "key"] == [want], new


@test
def key_combos_follow_keyboard_layout():
    ensure_frontmost()
    rc, lay = probe_json("layout")
    notes.append(f"keyboard layout: {lay['layout']}  (z→keycode {lay['strokes']['z']['keyCode']}, "
                 f"y→keycode {lay['strokes']['y']['keyCode']}, /→keycode {lay['strokes']['/']['keyCode']}"
                 f"{' +shift' if lay['strokes']['/']['shift'] else ''})")
    # The bench menu items match on the CHARACTER, so the right one fires only if the keycode fits the layout.
    for combo in ["cmd+z", "cmd+y", "cmd+-"]:
        m = mark()
        act(f"key {combo}")
        new = wait_events(m, lambda e: e["event"] == "key", what=f"key event for {combo}")
        assert [e["keys"] for e in new if e["event"] == "key"] == [combo], f"{combo} produced {new}"
    # cmd+a / cmd+c / cmd+v through the Edit menu: copy the name, paste it twice.
    act(f"click {pt(centre(frame_of('Name')))}", "key cmd+a", 'type "abc"', "key cmd+a", "key cmd+c",
        "key right", "key cmd+v", "key cmd+v")
    wait_state(lambda s: s["name"] == "abcabcabc", what="copy/paste result")
    act("key shift+a", "key b", "key shift+ü")
    wait_state(lambda s: s["name"] == "abcabcabcAbÜ", what="shifted keys typing text")
    # A character that needs Shift on this layout gets Shift added (German: / is shift+7).
    act(f"click {pt(centre(frame_of('ClickPad')))}")
    wait_state(lambda s: s["focused"] == "ClickPad")
    m = mark()
    act("key cmd+/")
    new = wait_events(m, lambda e: e["event"] == "key", what="key event for cmd+/")
    want = "cmd+/" if not lay["strokes"]["/"]["shift"] else "shift+cmd+/"
    assert new[-1]["keys"] in (want, "cmd+/"), f"cmd+/ arrived as {new[-1]['keys']}, expected {want}"


@test
def named_keys_and_modifiers():
    ensure_frontmost()
    act(f"click {pt(centre(frame_of('ClickPad')))}")
    wait_state(lambda s: s["focused"] == "ClickPad", what="focus on click pad")
    combos = ["return", "tab", "space", "delete", "forwarddelete", "esc", "up", "down", "left", "right", "home", "end",
              "pageup", "pagedown", "f2", "f5", "f8", "shift+tab", "opt+shift+left", "cmd+right", "shift+f5", "ctrl+j", "x",
              "shift+x", "7"]
    for combo in combos:
        m = mark()
        act(f"key {combo}")
        new = wait_events(m, lambda e: e["event"] == "key", what=f"key event for {combo}")
        got = [e["keys"] for e in new if e["event"] == "key"]
        assert got == [combo], f"{combo} arrived as {got}"
    rc, _, err = probe("act", "--json", "--require-app", BENCH, "key cmd+nosuchkey")     # rejected by the DSL parser
    assert rc == 2 and "invalid key" in err, (rc, err)


@test
def checkbox_by_click_and_press():
    o = ensure_frontmost()
    assert state()["subscribe"] is False
    m = mark()
    f = frame_of("Subscribe")
    act(f"click {int(f[0] + 9)},{int(f[1] + f[3] / 2)}")
    new = wait_events(m, lambda e: e["event"] == "checkbox")
    assert new[-1]["on"] is True
    wait_state(lambda s: s["subscribe"] is True)
    assert find(observe(), "checkbox", "Subscribe")["value"] == "1"
    m = mark()
    act(f"press #{find(o, 'checkbox', 'Subscribe')['id']}")
    new = wait_events(m, lambda e: e["event"] == "checkbox")
    assert new[-1]["on"] is False
    wait_state(lambda s: s["subscribe"] is False)


@test
def popup_selection_and_frame_difference():
    ensure_frontmost()
    a = os.path.join(ARGS.out, "popup-closed.jpg")
    b = os.path.join(ARGS.out, "popup-open.jpg")
    probe("settle", "--quiet", "0.2", "--timeout", "1.5")
    observe(image=a)
    act(f"click {pt(centre(frame_of('Fruit')))}", "wait 0.5")
    o = observe(image=b)
    items = {t: find(o, "menuitem", t) for t in ["Mango", "Kiwi", "Plum"]}
    kiwi = items["Kiwi"]["frame"]
    union = [min(i["frame"]["x"] for i in items.values()), min(i["frame"]["y"] for i in items.values()),
             max(i["frame"]["width"] for i in items.values()), sum(i["frame"]["height"] for i in items.values())]
    m = mark()
    act(f"click {pt(centre([kiwi['x'], kiwi['y'], kiwi['width'], kiwi['height']]))}")
    new = wait_events(m, lambda e: e["event"] == "popup")
    assert new[-1]["value"] == "Kiwi", new
    wait_state(lambda s: s["fruit"] == "Kiwi")
    d = region_diff(Bitmap(a), Bitmap(b), *union)
    assert d > 4, f"frames before/after opening the popup do not differ where the menu is (mean diff {d:.2f})"
    # the same through accessibility: press the popup, then press a menu item
    o = observe()
    act(f"press #{find(o, 'popup', 'Fruit')['id']}", "wait 0.5")
    o = observe()
    m = mark()
    act(f"press #{find(o, 'menuitem', 'Plum')['id']}")
    new = wait_events(m, lambda e: e["event"] == "popup")
    assert new[-1]["value"] == "Plum", new
    wait_state(lambda s: s["fruit"] == "Plum")
    assert find(observe(), "popup", "Fruit")["value"] == "Plum"


@test
def scroll_list_by_lines():
    ensure_frontmost()
    c = pt(centre(frame_of("List")))
    assert state()["firstVisibleRow"] == 1
    m = mark()
    act(f"scroll {c} 0,6")
    wait_events(m, lambda e: e["event"] == "scroll")
    time.sleep(0.4)
    down = state()["firstVisibleRow"]
    assert down > 1, f"scroll 0,6 should move the view down, firstVisibleRow={down}"
    m = mark()
    act(f"scroll {c} 0,12")
    wait_events(m, lambda e: e["event"] == "scroll")
    time.sleep(0.4)
    further = state()["firstVisibleRow"]
    assert further > down, f"second scroll down did not advance ({down} → {further})"
    assert 1.5 <= (further - down) / (down - 1) <= 2.6, \
        f"12 lines should scroll about twice as far as 6 (moved {down - 1} then {further - down} rows)"
    m = mark()
    act(f"scroll {c} 0,-4")
    wait_events(m, lambda e: e["event"] == "scroll")
    time.sleep(0.4)
    up = state()["firstVisibleRow"]
    assert up < further, f"scroll 0,-4 should move the view up ({further} → {up})"
    act(f"scroll {c} 0,-80")
    wait_state(lambda s: s["firstVisibleRow"] == 1, what="scrolled back to top")
    notes.append(f"scroll: 6 lines moved the list by {down - 1} rows (row height 20 pt)")


@test
def select_rows_by_click_and_press():
    ensure_frontmost()
    rows = state()["rows"]
    m = mark()
    act(f"click {pt(centre(rows['7']))}")
    new = wait_events(m, lambda e: e["event"] == "row")
    assert new[-1]["selected"] == 7, new
    o = observe()
    m = mark()
    act(f"press #{find(o, 'row', 'Row 12')['id']}")      # rows have no AXPress: falls back to a click
    new = wait_events(m, lambda e: e["event"] == "row")
    assert new[-1]["selected"] == 12, new
    wait_state(lambda s: s["selectedRow"] == 12)


@test
def screenshot_is_point_sized_and_shows_bench():
    ensure_frontmost()
    img = os.path.join(ARGS.out, "frame.jpg")
    act("move 700,640")
    probe("settle", "--quiet", "0.2", "--timeout", "1.5")
    o = observe(image=img)
    w, h = jpeg_size(img)
    assert [w, h] == [int(o["screen"][0]), int(o["screen"][1])], f"image is {w}x{h}, screen is {o['screen']} points"
    assert [o["image"]["width"], o["image"]["height"]] == [w, h]
    bmp = Bitmap(img)
    assert (bmp.w, bmp.h) == (w, h)
    f = state()["frames"]
    dz = bmp.mean(f["DropZone"][0] + 150, f["DropZone"][1] + 10, 60, 30)
    pad = bmp.mean(f["ClickPad"][0] + 20, f["ClickPad"][1] + 150, 80, 50)
    assert abs(dz[0] - 255) < 45 and abs(dz[1] - 140) < 45 and dz[2] < 70, f"drop zone is not orange in the frame: {dz}"
    assert pad[0] < 70 and abs(pad[1] - 153) < 45 and abs(pad[2] - 153) < 45, f"click pad is not teal in the frame: {pad}"
    notes.append(f"screenshot: {w}x{h}, {o['image']['bytes'] // 1024} KiB JPEG")


@test
def own_windows_are_excluded_from_capture():
    ensure_frontmost()
    rc, r = probe_json("overlaytest")
    assert r["windowOnScreen"] is True, f"overlay test window was not on screen: {r}"
    assert r["excluded"] is True and r["excludingOwnApp"] is True, f"own window leaked into the frame: {r}"


@test
def drag_in_drop_zone():
    ensure_frontmost()
    f = frame_of("DropZone")
    a = (int(f[0] + 30), int(f[1] + 40))
    b = (int(f[0] + 185), int(f[1] + 170))
    m = mark()
    act(f"drag {pt(a)} {pt(b)}")
    new = wait_events(m, lambda e: e["event"] == "drag")
    d = new[-1]
    assert close(d["from"], a, 3), f"drag started at {d['from']}, expected {a}"
    assert close(d["to"], b, 3), f"drag ended at {d['to']}, expected {b}"
    assert d["points"] >= 10, f"only {d['points']} drag events"
    rc, r = probe_json("release")
    assert r["leftWasDown"] is False, "left button still down after drag"


@test
def double_triple_right_click():
    ensure_frontmost()
    f = frame_of("ClickPad")
    p = (int(f[0] + 60), int(f[1] + 110))
    for verb, count, button in [("double_click", 2, "left"), ("triple_click", 3, "left"), ("right_click", 1, "right"),
                                ("click", 1, "left")]:
        time.sleep(0.6)      # keep separate gestures from merging into one multi-click
        m = mark()
        act(f"{verb} {pt(p)}")
        new = wait_events(m, lambda e: e["event"] == "click" and e["count"] == count and e["button"] == button,
                          what=f"{verb} on click pad")
        clicks = [e for e in new if e["event"] == "click"]
        assert [e["count"] for e in clicks] == list(range(1, count + 1)), f"{verb}: counts {[e['count'] for e in clicks]}"
        assert all(e["button"] == button and e["pad"] is True and close(e["at"], p, 1) for e in clicks), clicks


@test
def set_value_by_id():
    ensure_frontmost()
    o = observe()
    value = "Set via AX ✓ äö"
    act(f"set #{find(o, 'textfield', 'Name')['id']} {q(value)}")
    wait_state(lambda s: s["name"] == value, what="name set through accessibility")
    assert find(observe(), "textfield", "Name")["value"] == value
    notes_text = "first\nsecond"
    act(f"set #{find(o, 'textarea', 'Notes')['id']} {q(notes_text)}")
    wait_state(lambda s: s["notes"] == notes_text, what="notes set through accessibility")
    rc, res = probe_json("act", "--json", "--require-app", BENCH, f"set #{find(o, 'button', 'Apple')['id']} \"x\"")
    assert rc != 0 and res[0]["outcome"].startswith("error:"), f"set on a button must fail: {res}"


@test
def focus_by_id():
    ensure_frontmost()
    o = observe()
    act(f"focus #{find(o, 'textarea', 'Notes')['id']}")
    wait_state(lambda s: s["focused"] == "Notes", what="focus on Notes")
    assert find(observe(), "textarea", "Notes")["focused"] is True
    act(f"focus #{find(o, 'textfield', 'Name')['id']}")
    wait_state(lambda s: s["focused"] == "Name", what="focus on Name")
    act('type "!"')
    wait_state(lambda s: s["name"].endswith("!"), what="typing into the focused field")


@test
def secure_field_is_marked_and_never_exposed():
    ensure_frontmost()
    secret = "s3cret-Pässwört"
    act(f"click {pt(centre(frame_of('Password')))}")
    wait_state(lambda s: s["focused"] == "Password", what="focus on Password")
    act(f"type {q(secret)}")
    wait_state(lambda s: s["password"] == secret, what="password typed")
    rc, raw, _ = probe("observe", "--json")
    o = json.loads(raw.strip().splitlines()[-1])
    pw = find(o, "textfield", "Password")
    assert pw["secure"] is True and pw["focused"] is True
    assert pw.get("value") in (None, ""), f"secure field exposes a value: {pw.get('value')!r}"
    assert secret not in raw and "s3cret" not in raw and "•" not in raw, "password (or its mask) leaked into the outline"
    assert o["secureInput"] is True, "secureInput must be true while a password field has focus"
    rc, text, _ = probe("observe")
    assert "[secure]" in text and secret not in text
    act(f"click {pt(centre(frame_of('Name')))}")
    wait_state(lambda s: s["focused"] == "Name")
    assert observe()["secureInput"] is False, "secureInput stayed on after leaving the password field"
    assert find(observe(), "textfield", "Name")["secure"] is False


@test
def invalid_targets_are_rejected():
    ensure_frontmost()
    m = mark()
    rc, _, err = probe("act", "--json", "--require-app", BENCH, "click -5,10", "frobnicate 1,2")   # DSL parser rejects
    assert rc == 2 and "negative" in err, (rc, err)
    for line, needle in [("click 5000,10", "outside the screen"), ("move 1470,956", "outside the screen"),
                         ("drag 100,100 100,2000", "outside the screen"), ("scroll 1470,956 0,1", "outside the screen"),
                         ("press #999", "no element #999"), ("open_app \"NoSuchApp-xyz\"", "not found"),
                         ("open_url \"not a url\"", "invalid URL"),
                         ("open_url \"tel:+4930123456\"", "only opens web links"),
                         ("open_app \"../System/Applications/Calculator\"", "not a path"),
                         ("open_app \"/System/Applications/Calculator.app\"", "not a path"),
                         ("open_app \"~/Applications/X\"", "not a path")]:
        rc, res = probe_json("act", "--json", "--require-app", BENCH, line)
        assert rc != 0 and needle in res[0]["outcome"], f"{line}: {res}"
    time.sleep(0.2)
    assert events()[m:] == [], f"rejected commands still produced events: {events()[m:]}"


@test
def wait_for_change_and_settle():
    ensure_frontmost()
    act("move 700,640")
    # 1) nothing happens → no change (a blinking caret / clock / terminal spinner must not count)
    # Other windows (e.g. a terminal printing output behind the bench) may really change: retry, and say where.
    quiet, seen = None, []
    for _ in range(6):
        rc, r = probe_json("waitchange", "--timeout", "1.0")
        if r["changed"] is False:
            quiet = r
            break
        seen.append((r.get("at"), r.get("magnitude")))
    w = frame_of("window")
    inside = [s for s in seen if s[0] and w[0] <= s[0][0] <= w[0] + w[2] and w[1] <= s[0][1] <= w[1] + w[3]]
    assert not inside, f"waitForChange saw changes inside the idle bench window (at, magnitude): {inside}"
    assert quiet is not None, f"screen outside the bench kept changing, cannot test the quiet case: {seen}"
    if seen:
        notes.append(f"waitForChange: {len(seen)} real change(s) elsewhere on screen before a quiet second: {seen}")
    assert quiet["ms"] >= 950, quiet
    # 2) opening a menu is a change, reported quickly
    p = subprocess.Popen([PROBE, "waitchange", "--timeout", "5"], stdout=subprocess.PIPE, text=True)
    assert p.stdout.readline().strip() == "ready"
    t0 = time.time()
    act(f"click {pt(centre(frame_of('Fruit')))}")
    r = json.loads(p.stdout.readline())
    p.wait(timeout=10)
    assert r["changed"] is True, "opening the popup menu was not detected as a change"
    assert time.time() - t0 < 1.5, f"change detected too late ({time.time() - t0:.2f}s)"
    notes.append(f"waitForChange: popup opening detected {int((time.time() - t0) * 1000)} ms after the click command started")
    act("key esc", "wait 0.4")
    # 3) settle returns once the screen is quiet …
    ok = None
    for _ in range(3):
        rc, r = probe_json("settle", "--quiet", "0.3", "--timeout", "3")
        if not r["timedOut"]:
            ok = r
            break
    assert ok is not None, "screen never settled within 3 s"
    assert 290 <= ok["settledMs"] < 3000, ok
    # 4) … and keeps waiting while it is busy (menu opening/closing every ~0.3 s)
    busy = subprocess.Popen([PROBE, "act", "--require-app", BENCH] +
                            [x for _ in range(5) for x in (f"click {pt(centre(frame_of('Fruit')))}", "wait 0.25", "key esc", "wait 0.25")],
                            stdout=subprocess.PIPE, text=True)
    time.sleep(0.5)
    rc, r = probe_json("settle", "--quiet", "0.9", "--timeout", "1.8")
    busy.wait(timeout=20)
    assert r["timedOut"] is True, f"settle claimed quiet while menus were opening and closing: {r}"
    time.sleep(0.5)
    wait_state(lambda s: s["active"], what="bench active again")


@test
def synthetic_input_is_not_physical():
    ensure_frontmost()
    p = subprocess.Popen([PROBE, "monitor", "--seconds", "4", "--quiet"], stdout=subprocess.PIPE, text=True)
    assert p.stdout.readline().strip() == "ready", "event tap could not be created"
    f = state()["frames"]
    m = mark()
    act(f"move {pt(centre(f['ClickPad']))}", f"click {pt(centre(f['Apple']))}",
        f"drag {int(f['DropZone'][0] + 20)},{int(f['DropZone'][1] + 20)} {int(f['DropZone'][0] + 120)},{int(f['DropZone'][1] + 90)}",
        f"scroll {pt(centre(f['List']))} 0,3", f"scroll {pt(centre(f['List']))} 0,-3",
        f"click {pt(centre(f['ClickPad']))}", "key f5", 'key shift+x')
    wait_events(m, lambda e: e["event"] == "key" and e["keys"] == "shift+x")
    r = json.loads(p.stdout.readlines()[-1])
    p.wait(timeout=10)
    assert r["synthetic"] >= 30, f"monitor saw only {r['synthetic']} synthetic events: {r}"
    for kind in ["mouseMove", "mouseDown", "mouseUp", "mouseDrag", "scroll", "keyDown"]:
        assert r["kinds"].get("synthetic." + kind, 0) > 0, f"no synthetic {kind} seen by the monitor: {r['kinds']}"
    assert r["physical"] == 0, f"synthetic input was classified as physical (or someone touched the Mac): {r['kinds']}"
    assert r["doubleEscape"] == 0
    notes.append(f"input monitor: {r['synthetic']} synthetic events ignored, {r['physical']} physical")


@test
def untagged_input_counts_as_physical_and_double_escape_fires():
    ensure_frontmost()
    act(f"click {pt(centre(frame_of('ClickPad')))}")          # Esc lands on the click pad, which only logs it
    wait_state(lambda s: s["focused"] == "ClickPad")
    rc, r = probe_json("monitor", "--seconds", "0.5", "--quiet", "--inject-esc", "raw", "--require-app", BENCH)
    assert rc == 0, r
    assert r["kinds"].get("physical.keyDown") == 2, f"two untagged key presses should count as physical: {r}"
    assert r["doubleEscape"] == 1, f"Esc Esc within 1 s must fire onDoubleEscape exactly once: {r}"
    assert r["secondsSinceUserInput"] < 2, r
    # the same events announced through noteSyntheticInput() within 50 ms are ours → ignored
    rc, r = probe_json("monitor", "--seconds", "0.5", "--quiet", "--inject-esc", "noted", "--require-app", BENCH)
    assert rc == 0, r
    assert r["physical"] == 0 and r["doubleEscape"] == 0 and r["kinds"].get("synthetic.keyDown") == 2, r
    assert r["secondsSinceUserInput"] > 1000, r


@test
def context_menu_appears_in_outline():
    ensure_frontmost()
    f = frame_of("Status")
    act(f"right_click {int(f[0] + 40)},{int(f[1] + f[3] / 2)}", "wait 0.5")
    o = observe()
    item = find(o, "menuitem", "Stamp status")
    find(o, "menuitem", "Reset status")
    m = mark()
    act(f"press #{item['id']}")
    new = wait_events(m, lambda e: e["event"] == "context")
    assert new[-1]["item"] == "Stamp status", new
    time.sleep(0.3)
    assert not [e for e in observe()["elements"] if e["role"] == "menuitem"], "menu items listed after the menu closed"


@test
def one_shot_screenshot_fallback():
    ensure_frontmost()
    img = os.path.join(ARGS.out, "oneshot.jpg")
    rc, r = probe_json("screenshot", img)
    assert rc == 0
    o = observe()
    assert list(jpeg_size(img)) == [int(o["screen"][0]), int(o["screen"][1])], f"one-shot image is {jpeg_size(img)}"
    pad = Bitmap(img).mean(frame_of("ClickPad")[0] + 20, frame_of("ClickPad")[1] + 150, 80, 50)
    assert pad[0] < 70 and abs(pad[1] - 153) < 45 and abs(pad[2] - 153) < 45, f"click pad is not teal in the one-shot: {pad}"
    notes.append(f"one-shot screenshot (fallback path): {r['ms']} ms")


@test
def global_hotkey_fires():
    ensure_frontmost()
    rc, r = probe_json("hotkey", "ctrl+shift+cmd+f6", "--trigger", "--seconds", "2")
    assert r["registered"] is True, "RegisterEventHotKey failed"
    assert r["fired"] == 1, f"hotkey handler fired {r['fired']} times"


@test
def open_app_and_url():
    ensure_frontmost()
    was_running = subprocess.run(["pgrep", "-x", "Calculator"], capture_output=True).returncode == 0
    try:
        res = act('open_app "Calculator"')
        assert observe()["app"] in ("Calculator", "Rechner"), f"frontmost is {observe()['app']!r}"
        notes.append(f"open_app Calculator: frontmost after {res[0]['ms']:.0f} ms")
        act(f'open_app "{BENCH}"', require=None)
        wait_state(lambda s: s["active"], what="bench frontmost again")
        assert observe()["app"] == BENCH
        # Only web links are opened: a file URL (which would launch the app or run a script) is refused.
        rc, res = probe_json("act", "--json", "--require-app", BENCH, 'open_url "file:///System/Applications/Calculator.app"')
        assert rc != 0 and "only opens web links" in res[0]["outcome"], res
        time.sleep(0.5)
        assert observe()["app"] == BENCH, "a file: URL was opened"
        act('open_app "com.apple.calculator"')
        assert observe()["bundleID"] == "com.apple.calculator"
    finally:
        if not was_running:
            subprocess.run(["pkill", "-x", "Calculator"])
        probe("act", f'open_app "{BENCH}"')
    wait_state(lambda s: s["active"], what="bench frontmost at the end")
    assert observe()["app"] == BENCH


@test
def frame_rate_and_observe_latency():
    ensure_frontmost()
    rc, r = probe_json("fps", "--seconds", "3", "--wiggle")
    assert rc == 0
    o = r["observeMs"]
    notes.append(f"capture: {r['fps']} fps while the screen changes; stream start {r['streamStartMs']} ms")
    notes.append(f"observe latency (avg of 10, {r['elements']} elements): frame {o['frame']} ms + JPEG {o['jpeg']} ms "
                 f"+ AX {o['ax']} ms = {o['total']} ms")
    assert r["fps"] >= 5, f"only {r['fps']} frames/s"
    assert o["total"] < 500, f"observe takes {o['total']} ms"
    assert o["ax"] < 350, f"AX outline exceeded its budget: {o['ax']} ms"


@test
def nothing_left_held():
    rc, r = probe_json("release")
    assert r == {"leftWasDown": False, "rightWasDown": False, "modifiersWereDown": False}, r


# ---------------------------------------------------------------- runner

def main():
    deadline = time.time() + 8
    while not os.path.exists(STATE) or not state().get("active"):
        if time.time() > deadline:
            print("FAIL: SkyTestBench did not become frontmost within 8 s")
            return 1
        time.sleep(0.1)
    selected = [t for t in TESTS if not ARGS.filters or any(f in t.__name__ for f in ARGS.filters)]
    results = []
    aborted = None
    for t in selected:
        if aborted:
            results.append((t.__name__, "SKIP", 0, "aborted: " + aborted))
            continue
        t0 = time.time()
        try:
            t()
            results.append((t.__name__, "PASS", time.time() - t0, ""))
        except Abort as e:
            aborted = str(e)
            results.append((t.__name__, "FAIL", time.time() - t0, "ABORT: " + aborted))
        except AssertionError as e:
            results.append((t.__name__, "FAIL", time.time() - t0, str(e) or "assertion failed"))
        except Exception as e:  # noqa: BLE001 — a crashed check is a failed check
            results.append((t.__name__, "FAIL", time.time() - t0, f"{type(e).__name__}: {e}"))
        if results[-1][1] == "FAIL":
            probe("release")
    width = max(len(r[0]) for r in results)
    print()
    for name, status, secs, msg in results:
        print(f"{status}  {name.ljust(width)}  {secs:5.1f}s  {msg[:400]}")
    print()
    if click_ms:
        notes.insert(0, f"click latency (pointer glide + down/up): median {statistics.median(click_ms):.0f} ms "
                        f"(min {min(click_ms):.0f}, max {max(click_ms):.0f}); AXPress median {statistics.median(press_ms or [0]):.0f} ms")
    for n in notes:
        print("  " + n)
    failed = [r for r in results if r[1] != "PASS"]
    print(f"\n{len(results) - len(failed)}/{len(results)} passed" + ("" if not failed else f" — {len(failed)} FAILED"))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
