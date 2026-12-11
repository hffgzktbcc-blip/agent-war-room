#!/usr/bin/env python3
"""Single-window interactive War Room viewer + BOSS chat input."""
import curses
import os
import re
import select
import subprocess
import sys
import textwrap
import time

HERE = os.path.dirname(os.path.abspath(__file__))
POST_SH = os.environ.get("WARROOM_POST_SH", os.path.join(HERE, "post.sh"))


def _config(name, default):
    """Read one variable from config.sh (or config.example.sh) via the shell."""
    root = os.path.dirname(HERE)
    cfg = os.path.join(root, "config.sh")
    if not os.path.exists(cfg):
        cfg = os.path.join(root, "config.example.sh")
    try:
        out = subprocess.run(
            ["/bin/sh", "-c", f'AWR_DIR="{root}"; . "{cfg}"; printf %s "${{{name}}}"'],
            capture_output=True, text=True, timeout=5).stdout
        return out or default
    except Exception:
        return default


LOG_PATH = os.environ.get("WARROOM_LOG") or _config("WARROOM_LOG", os.path.join(HERE, "WARROOM.log"))
OWNER = _config("OWNER_LABEL", "BOSS")
ORCH = _config("ORCH_NAME", "Antigravity")
BUILDER = _config("BUILDER_NAME", "Claude")
LEAD = _config("LEAD_NAME", "Lead")


def load_lines(path):
    try:
        with open(path, "r", encoding="utf-8", errors="replace") as f:
            return [ln.rstrip("\n") for ln in f]
    except OSError:
        return ["(waiting for the war-room log...)"]


# One small fixed-width (5 column, plain ASCII) face per speaker, so you can tell
# who is talking at a glance. Keys are lower case; matching ignores case.
SPRITES = {
    OWNER.lower(): r"\(o)/",
    BUILDER.lower(): "<*_*>",
    ORCH.lower(): "/o_o\\",
    LEAD.lower(): "[-_-]",
    "test": "[v_v]",
    "watchdog": "[#_#]",
}
DEFAULT_SPRITE = "(._.)"
LINE_RE = re.compile(r"^(\[[0-9:]+\]) ([A-Za-z][A-Za-z0-9_ -]*?):( .*|)$")

# colour pair per speaker (1 red, 2 blue, 3 magenta, 4 green, 5 yellow)
SPEAKER_COLOURS = {
    OWNER.lower(): 1, ORCH.lower(): 2, BUILDER.lower(): 3, LEAD.lower(): 4, "test": 5,
}


def speaker_of(line):
    """Lower-case speaker name of a line like '[21:40] Owner: hi', else None."""
    m = LINE_RE.match(line)
    return m.group(2).strip().lower() if m else None


def add_sprite(line):
    """Put the speaker's sprite between the time and the name. Other lines unchanged."""
    m = LINE_RE.match(line)
    if not m:
        return line
    name = m.group(2)
    sprite = SPRITES.get(name.strip().lower(), DEFAULT_SPRITE)
    return f"{m.group(1)} {sprite} {name}:{m.group(3)}"


def color_for_line(line):
    return SPEAKER_COLOURS.get(speaker_of(line), 0)


def wrap_entries(lines, width):
    w = max(20, width - 1)
    out = []
    for raw in lines:
        c = color_for_line(raw)
        raw = add_sprite(raw)
        if not raw:
            out.append(("", c))
            continue
        wrapped = textwrap.wrap(raw, width=w, replace_whitespace=False, drop_whitespace=False)
        for seg in (wrapped or [""]):
            out.append((seg, c))
    return out


def post_message(msg: str) -> bool:
    """Return whether the post helper ran and exited successfully."""
    try:
        return subprocess.run([POST_SH, OWNER, msg], check=False).returncode == 0
    except OSError:
        return False


def main(stdscr):
    curses.curs_set(1)
    curses.use_default_colors()
    curses.init_pair(1, curses.COLOR_RED, -1)
    curses.init_pair(2, curses.COLOR_BLUE, -1)
    curses.init_pair(3, curses.COLOR_MAGENTA, -1)
    curses.init_pair(4, curses.COLOR_GREEN, -1)
    curses.init_pair(5, curses.COLOR_YELLOW, -1)
    curses.init_pair(6, curses.COLOR_CYAN, -1)
    curses.init_pair(7, curses.COLOR_BLACK, curses.COLOR_CYAN)

    stdscr.nodelay(True)
    stdscr.keypad(True)

    buf = []
    cursor = 0
    scroll_up = 0
    status_msg = "Type below & press Enter to post as owner | Up/Down/PgUp/PgDn scroll | Ctrl-C exit"
    last_mtime = -1.0
    last_size = -1
    raw_lines = []
    dirty = True

    while True:
        h, w = stdscr.getmaxyx()
        try:
            st = os.stat(LOG_PATH)
            if st.st_mtime != last_mtime or st.st_size != last_size:
                last_mtime = st.st_mtime
                last_size = st.st_size
                raw_lines = load_lines(LOG_PATH)[-400:]
                dirty = True
        except OSError:
            pass

        if dirty:
            dirty = False
            log_h = max(3, h - 4)
            wrapped = wrap_entries(raw_lines, w)
            max_scroll = max(0, len(wrapped) - log_h)
            scroll_up = max(0, min(scroll_up, max_scroll))
            start = max(0, len(wrapped) - log_h - scroll_up)
            visible = wrapped[start : start + log_h]

            stdscr.erase()
            header = " WAR ROOM (single window) "
            if scroll_up > 0:
                header += f"[SCROLLED +{scroll_up} lines - PgDn for live] "
            try:
                stdscr.addnstr(0, 0, header.ljust(w), w - 1, curses.color_pair(7) | curses.A_BOLD)
            except curses.error:
                pass

            for idx, (text, c) in enumerate(visible, start=1):
                attr = curses.color_pair(c) if c else 0
                if c in (1, 2, 3, 4, 5):
                    attr |= curses.A_BOLD
                try:
                    stdscr.addnstr(idx, 0, text, w - 1, attr)
                except curses.error:
                    pass

            sep_y = h - 3
            try:
                stdscr.addnstr(sep_y, 0, ("-" * (w - 1)), w - 1)
                stdscr.addnstr(sep_y + 1, 0, status_msg[: w - 1], w - 1, curses.A_DIM)
            except curses.error:
                pass

            prompt = f"{OWNER}> "
            text_str = "".join(buf)
            avail = max(10, w - len(prompt) - 1)
            view_offset = max(0, cursor - avail + 1)
            shown = text_str[view_offset : view_offset + avail]
            input_y = h - 1
            try:
                stdscr.addstr(input_y, 0, prompt, curses.color_pair(1) | curses.A_BOLD)
                stdscr.addnstr(input_y, len(prompt), shown, avail)
                stdscr.move(input_y, len(prompt) + (cursor - view_offset))
            except curses.error:
                pass
            stdscr.refresh()

        rlist, _, _ = select.select([0], [], [], 0.25)
        if not rlist:
            continue

        ch = stdscr.getch()
        if ch == -1:
            # EOF / disconnected terminal
            break
        dirty = True
        if ch in (3, 4):
            break
        if ch in (10, 13):
            msg = "".join(buf).strip()
            if msg:
                if post_message(msg):
                    buf.clear()
                    cursor = 0
                    scroll_up = 0
                    status_msg = f"Posted at {time.strftime('%H:%M:%S')}!"
                else:
                    status_msg = "Could not post (is warroom/post.sh working?)"
        elif ch in (curses.KEY_BACKSPACE, 127, 8):
            if cursor > 0:
                del buf[cursor - 1]
                cursor -= 1
        elif ch == curses.KEY_DC:
            if cursor < len(buf):
                del buf[cursor]
        elif ch == curses.KEY_LEFT:
            cursor = max(0, cursor - 1)
        elif ch == curses.KEY_RIGHT:
            cursor = min(len(buf), cursor + 1)
        elif ch == curses.KEY_HOME or ch == 1:
            cursor = 0
        elif ch == curses.KEY_END or ch == 5:
            cursor = len(buf)
        elif ch == 21:
            buf.clear()
            cursor = 0
        elif ch == curses.KEY_UP:
            scroll_up += 3
        elif ch == curses.KEY_DOWN:
            scroll_up = max(0, scroll_up - 3)
        elif ch == curses.KEY_PPAGE:
            scroll_up += max(1, (h - 4) // 2)
        elif ch == curses.KEY_NPAGE:
            scroll_up = max(0, scroll_up - max(1, (h - 4) // 2))
        elif 32 <= ch <= 126:
            buf.insert(cursor, chr(ch))
            cursor += 1


if __name__ == "__main__":
    try:
        curses.wrapper(main)
    except KeyboardInterrupt:
        pass
