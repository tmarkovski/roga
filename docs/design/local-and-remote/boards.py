# /// script
# requires-python = ">=3.11"
# dependencies = ["click>=8.1"]
# ///
"""Draws the "Local, remote or both" boards for the Roga design canvas.

One row for each branch in the refs panel, with marks that say whether it's
here, on a remote, or both, which remote its upstream is on, and which
worktree has it. Remotes get colors once there are two of them, and history's
badges use the same marks. The same rows are drawn as jj bookmarks.

    uv run docs/design/local-and-remote/boards.py --out /path/to/root --canvas /path/to/root/project/canvas.json

It borrows the Branches page's styles, icons and panel from
../branch-list/boards.py, so the two pages draw rows the same way. The panel
is 288 points wide in a window 860 tall, as there.
"""

from __future__ import annotations

import importlib.util
import json
import re
import sys
from dataclasses import dataclass
from pathlib import Path

import click

HERE = Path(__file__).resolve().parent
_spec = importlib.util.spec_from_file_location("branch_list_boards", HERE.parent / "branch-list" / "boards.py")
bl = importlib.util.module_from_spec(_spec)
sys.modules[_spec.name] = bl
_spec.loader.exec_module(bl)

esc = bl.esc
Board = bl.Board
PANEL_W, WIN_H, HEAD_H, LIST_H = bl.PANEL_W, bl.WIN_H, bl.HEAD_H, bl.LIST_H
SECTION_H, ROW1, STEP = bl.SECTION_H, bl.ROW1, bl.NEW_STEP

PAGE_ID = "localremote"
PAGE_NAME = "Local, remote or both"
PREFIX = "Rb"

P = dict(bl.P)
P["bookmark"] = bl.lucide("bookmark")
I = {k: bl.svg(v) for k, v in P.items()}
CLOUD = bl.lucide("cloud")


# ---------------------------------------------------------------- styles

CSS = bl.CSS + r"""
.th-l{--r0:#76766f;--r1:#7240c0;--r2:#968505;--r3:#2552aa;--r4:#0d906d;--r0t:#5c5c58;--r1t:#6234ab;--r2t:#6b5f00;--r3t:#2552aa;--r4t:#0a6e53;--bfill:#fff;--bedge:#bdbdb8;--obr:#00566e;--oth:#55554f;--oncur:#fff;--term:#272822}
.th-d{--r0:#a9a9a3;--r1:#ae81ff;--r2:#e6db74;--r3:#6796e6;--r4:#a1efe4;--r0t:#c4c4be;--r1t:#c4a2ff;--r2t:#eee59a;--r3t:#8fb0ee;--r4t:#b9f3eb;--bfill:#2a2a29;--bedge:#62625c;--obr:#66d9ef;--oth:#c4c4be;--oncur:#272822;--term:#1a1b17}
.k-r0{--rc:var(--r0);--rt:var(--r0t)}
.k-r1{--rc:var(--r1);--rt:var(--r1t)}
.k-r2{--rc:var(--r2);--rt:var(--r2t)}
.k-r3{--rc:var(--r3);--rt:var(--r3t)}
.k-r4{--rc:var(--r4);--rt:var(--r4t)}

.th-d>.cell>.cap{color:#1f1f1e}
.th-d>.cell>.cap i{color:#5c5c58}
.ri.gh{color:var(--tx3)}
.ri.gh svg{stroke-dasharray:3.2 3.4;stroke-width:2.1}
.nm.cf{color:var(--red)}
.nm.del{color:var(--tx3);text-decoration:line-through}
.mg.cfw{color:var(--red)}
.upn{font-size:11.5px;color:var(--tx2);flex:0 1 auto;min-width:0;overflow:hidden;text-overflow:ellipsis}

.cls{display:flex;align-items:center;gap:1px}
.cl{width:15px;height:14px;display:grid;place-items:center;color:var(--rc);flex:none}
.cl svg{width:14px;height:14px;stroke-width:2.1}
.cl.f svg path{fill:currentColor}
.cl.g svg{stroke-dasharray:3 2.6}

.bi{position:relative;width:14px;height:14px;display:block;flex:none}
.bi>svg{position:absolute;left:1px;top:1px;width:12px;height:12px;stroke-width:2.4}
.bi .cc{position:absolute;right:-4px;bottom:-3px;width:10px;height:10px}
.bi .cc svg{position:absolute;left:0;top:0;width:10px;height:10px}
.bi .cc svg.kn path{fill:var(--surface);stroke:var(--surface);stroke-width:9}
.bi .cc svg.cn path{fill:var(--rc);stroke:var(--rc);stroke-width:2}
.bi .cc.g svg.cn path{fill:var(--surface);stroke-dasharray:3 2.6}
.ri.rc{color:var(--rc)}
.ri.rf svg path{fill:currentColor}
.n .ri.wide{width:19px;margin-right:6px;justify-items:start}

.cols{display:flex;margin-left:2px;flex:none}
.cc2{width:18px;height:18px;display:grid;place-items:center;flex:none}
.d8{width:8px;height:8px;border-radius:50%;display:block}
.d8.f{background:var(--rc)}
.d8.o{box-shadow:inset 0 0 0 1.5px var(--rc)}
.d8.g{border:1.5px dashed var(--rc)}
.sh .cols{margin-right:4px}
.sh .cc2 .cl{width:14px}
.sh .cc2 .cl svg{width:13px;height:13px}

.tgs{display:flex;gap:3px;flex:none}
.tg{height:16px;display:flex;align-items:center;padding:0 5px;border-radius:4px;font-size:10.5px;line-height:1;white-space:nowrap;flex:none}
.tg.f{background:color-mix(in srgb,var(--rc) 17%,transparent);color:var(--rt);font-weight:600}
.tg.o{box-shadow:inset 0 0 0 1px color-mix(in srgb,var(--rc) 70%,transparent);color:var(--tx2)}
.tg.g{border:1px dashed var(--rc);color:var(--tx3);text-decoration:line-through;padding:0 4px}

.fop{color:var(--tx2)}
.stc2{display:flex;flex-direction:column;justify-content:center;background:var(--surface);color:var(--tx);border-radius:8px;font:13px/1.3 -apple-system,BlinkMacSystemFont,"SF Pro Text",system-ui,sans-serif;box-shadow:0 0 0 .5px rgba(0,0,0,.12);padding:6px 0}
.stc2 .r{flex:none}
.stg2{display:grid;grid-template-columns:250px repeat(5,288px);column-gap:24px;row-gap:8px;align-items:stretch}
.stg2 .stl{align-self:center}

.mini{width:288px;flex:none;background:var(--surface);color:var(--tx);border-radius:10px;overflow:hidden;box-shadow:0 0 0 .5px rgba(0,0,0,.14),0 2px 8px rgba(0,0,0,.06);font:13px/1.3 -apple-system,BlinkMacSystemFont,"SF Pro Text",system-ui,sans-serif;padding:2px 0 8px}
.sw{display:flex;gap:14px;align-items:flex-start}
.swc{display:flex;flex-direction:column;gap:6px;width:132px;flex:none}
.swn{font-size:12.5px;font-weight:500}
.swn i{font-style:normal;font-weight:400;color:var(--wtx2)}
.swp{display:flex;gap:6px}
.swb{flex:1;height:44px;border-radius:8px;display:flex;align-items:center;justify-content:center;gap:5px;font-size:11.5px;box-shadow:0 0 0 .5px rgba(0,0,0,.14)}
.swb .cl{width:16px}
.swb .cl svg{width:15px;height:15px}
.swb.l{background:#fff;color:#6b6b66}
.swb.d{background:#222;color:#a9a9a3}

.menu{width:224px;flex:none;background:var(--sheet);color:var(--tx);border-radius:9px;box-shadow:var(--msh);padding:5px;font:13px/1.3 -apple-system,BlinkMacSystemFont,"SF Pro Text",system-ui,sans-serif}
.mi{height:24px;display:flex;align-items:center;gap:8px;padding:0 8px;border-radius:5px;white-space:nowrap}
.mi.on{background:var(--bhov)}
.mi .ks{margin-left:auto;color:var(--tx2);font-size:12px}
.mi .cl{width:14px}
.mi .ck{width:12px}
.msep{height:1px;background:var(--line);margin:5px 8px}
.mhd{font-size:11.5px;color:var(--tx2);padding:4px 8px 2px}

.hwin{width:680px;flex:none;background:var(--surface);color:var(--tx);border-radius:10px;overflow:hidden;box-shadow:0 0 0 .5px rgba(0,0,0,.14),0 2px 8px rgba(0,0,0,.06);font:13px/1.3 -apple-system,BlinkMacSystemFont,"SF Pro Text",system-ui,sans-serif;display:flex;flex-direction:column}
.brow2{height:44px;flex:none;display:flex;align-items:center;gap:4px;padding:0 6px;border-bottom:1px solid var(--line);white-space:nowrap}
.chip2{height:44px;display:flex;align-items:center;gap:7px;padding:0 10px 0 8px;color:var(--tx);flex:none;border-right:1px solid var(--line)}
.chip2 .ci{color:var(--cur)}
.chip2 .ci svg{width:15px;height:15px}
.c2t{display:flex;flex-direction:column;gap:1px}
.c2n{font-size:13px;font-weight:600;line-height:16px}
.c2l{display:flex;align-items:center;gap:3px;font-size:11.5px;line-height:14px;color:var(--tx2)}
.c2l .cl{width:13px;height:12px}
.c2l .cl svg{width:12px;height:12px}
.hl{position:relative;padding:4px 0 8px}
.hl svg.g{position:absolute;left:0;top:4px;overflow:visible}
.hr2{position:relative;height:28px;display:flex;align-items:center;gap:6px;padding-right:12px;white-space:nowrap;min-width:0;color:var(--tx)}
.hr2.fd>*{opacity:.38}
.hr2 .msg{flex:1 1 auto;min-width:0;overflow:hidden;text-overflow:ellipsis}
.hr2 .hs{color:var(--tx3);font:11.5px ui-monospace,"SF Mono",Menlo,monospace;flex:none}
.bd{display:inline-flex;align-items:center;gap:3px;height:18px;padding:0 6px;border-radius:5px;background:var(--bfill);box-shadow:inset 0 0 0 1px var(--bedge);font-size:11px;font-weight:500;color:var(--obr);flex:none;white-space:nowrap;line-height:1}
.bd.rm{color:var(--oth)}
.bd.tg2{color:var(--oth)}
.bd .rn{font-weight:400}
.bd .bs{width:1px;height:12px;background:var(--bedge);margin:0 2px}
.bd svg{width:11px;height:11px;stroke-width:2.3}
.bd .cl{width:13px;height:12px}
.bd .cl svg{width:12px;height:12px;stroke-width:2.2}
.bd.cur{background:var(--cur);box-shadow:none;color:var(--oncur);font-weight:700}
.bd.cur .cl{color:var(--oncur)}
.bdp{display:inline-flex;flex:none}
.bdp .bd.cur{border-radius:5px 0 0 5px}
.bdp .bd.tail{border-radius:0 5px 5px 0;padding:0 4px 0 3px;box-shadow:inset 0 0 0 1px var(--cur)}
.bd.ws{color:var(--tx2);box-shadow:none;border:1px dashed var(--bedge);font-weight:400}
.lgd{display:grid;grid-template-columns:270px repeat(3,300px);column-gap:24px;row-gap:8px;align-items:center}
.lgc{height:36px;display:flex;align-items:center;padding:0 12px;background:var(--surface);border-radius:8px;box-shadow:0 0 0 .5px rgba(0,0,0,.12);font:13px/1.3 -apple-system,BlinkMacSystemFont,"SF Pro Text",system-ui,sans-serif}
.jjs{display:flex;flex-direction:column;gap:10px;width:420px;flex:none}
.jjs .stl{margin-top:4px}
.jjs .stc{width:288px}
"""


# ---------------------------------------------------------------- icons

def cloud(state: str, k: str) -> str:
    """A remote's cloud: f when a branch here tracks it, o when the remote has
    it and nothing here does, g when the upstream it was is gone."""
    return f'<span class="cl {state} k-{k}">{bl.svg(CLOUD)}</span>'


def dot(state: str, k: str) -> str:
    return f'<span class="cc2 k-{k}"><i class="d8 {state}"></i></span>'


def tag(state: str, k: str, remote: str) -> str:
    return f'<span class="tg {state} k-{k}">{esc(remote)}</span>'


def corner_icon(base: str, state: str, k: str) -> str:
    """Option B: the row's icon with its upstream's cloud in its corner."""
    cc = (f'<span class="cc {state} k-{k}"><svg class="kn" viewBox="0 0 24 24" aria-hidden="true">{CLOUD}</svg>'
          f'<svg class="cn" viewBox="0 0 24 24" aria-hidden="true">{CLOUD}</svg></span>')
    return f'<span class="bi">{I[base]}{cc}</span>'


# ---------------------------------------------------------------- the story

@dataclass
class B:
    name: str
    local: bool = True
    here: bool = False             # checked out in the window's worktree
    wt: str | None = None          # another worktree that has it
    locked: bool = False
    up: str | None = None          # the remote its upstream is on
    up_name: str | None = None     # the upstream's name, when it isn't the branch's
    gone: bool = False             # its upstream was deleted from the remote
    also: tuple[str, ...] = ()     # other remotes with a branch of this name, which nothing here tracks
    on: tuple[str, ...] = ()       # for a branch only on remotes: which have it
    ahead: int = 0                 # ahead of its upstream
    behind: int = 0                # behind its upstream
    unpushed: int = 0              # commits no remote has, without an upstream
    merged: bool = False
    date: str = ""
    conflict: bool = False         # jj: a bookmark that points two ways
    deleted: bool = False          # jj: deleted here, and the next push deletes it from its remote


REMOTES = [("origin", "github.com/priya-raman/tideline"), ("upstream", "github.com/ferncrest/tideline")]
TWO = {"origin": "r1", "upstream": "r2"}

# Every branch Priya has, folders first and then from A to Z, as the panel sorts.
YOURS = [
    B("release/2.3", up="upstream", date="Nov 20"),
    B("docs-typos", up="origin", merged=True, date="Nov 24"),
    B("feed-retries", wt="feed-retries", up="origin", date="Nov 29"),
    B("main", up="upstream", behind=2, also=("origin",), date="Nov 27"),
    B("offline-maps", wt="offline-maps", up="origin", ahead=2, date="Nov 29"),
    B("rate-limits", here=True, up="origin", ahead=1, date="Nov 29"),
    B("station-labels", up="origin", gone=True, merged=True, date="Nov 21"),
    B("storm-digest", wt="storm-digest", locked=True, unpushed=3, date="Nov 29"),
    B("tide-chart-colors", unpushed=2, date="Nov 26"),
]
# Branches on a remote that no branch here has.
ONLY = [
    B("noor/ingest-backpressure", local=False, on=("upstream",), date="Nov 28"),
    B("noor/queue-depth", local=False, on=("upstream",), merged=True, date="Nov 27"),
    B("release/2.2", local=False, on=("origin", "upstream"), date="Oct 30"),
    B("theo/dateline-fix", local=False, on=("upstream",), merged=True, date="Nov 26"),
    B("old-tide-api", local=False, on=("origin",), date="Oct 12"),
    B("rate-limits-spike", local=False, on=("origin",), date="Nov 22"),
]

# The same repository with jj: bookmarks rather than branches.
JJ_YOURS = [
    B("release/2.3", up="upstream", date="Nov 20"),
    B("docs-typos", up="origin", merged=True, date="Nov 24"),
    B("feed-retries", wt="feed-retries", up="origin", date="Nov 29"),
    B("main", up="upstream", behind=2, also=("origin",), date="Nov 27"),
    B("offline-maps", wt="offline-maps", up="origin", conflict=True, date="Nov 29"),
    B("old-tide-api", up="origin", deleted=True, date="Oct 12"),
    B("rate-limits", here=True, up="origin", ahead=1, date="Nov 29"),
    B("storm-digest", wt="storm-digest", unpushed=3, date="Nov 29"),
    B("tide-chart-colors", unpushed=2, date="Nov 26"),
]
JJ_ONLY = [b for b in ONLY if b.name != "old-tide-api"]


def leaf(name: str) -> str:
    return name.rsplit("/", 1)[-1]


def full_up(b: B) -> str:
    return f"{b.up}/{b.up_name or b.name}"


def marks(b: B) -> list[tuple[str, str]]:
    """The remotes a row's marks stand for, the upstream first."""
    if not b.local:
        return [(r, "o") for r in b.on]
    out = []
    if b.up:
        out.append((b.up, "g" if b.gone else "f"))
    out += [(r, "o") for r in b.also]
    return out


def tip(b: B, jj: bool = False) -> str:
    word = "bookmark" if jj else "branch"
    lines = [b.name]
    if not b.local:
        names = " and ".join(b.on)
        lines.append(f"Only on {names}" + (", untracked" if jj else ", and no branch here tracks it"))
    else:
        if b.deleted:
            lines.append(f"Deleted here. The next push deletes it from {b.up}")
        elif b.here:
            lines.append("This workspace is built on it" if jj else "Checked out here")
        elif b.wt:
            lines.append((f"The workspace {b.wt} is built on it" if jj else f"In the worktree {b.wt}")
                         + (", which is locked" if b.locked else ""))
        if b.conflict:
            lines.append(f"Moved here and on {b.up} since the last fetch, so it points at two changes")
        if b.up and not b.deleted:
            if b.gone:
                lines.append(f"Tracked {full_up(b)}, which is gone")
            elif b.behind and b.ahead:
                lines.append(f"Tracks {full_up(b)}: {b.ahead} ahead, {b.behind} behind")
            elif b.behind:
                lines.append(f"Tracks {full_up(b)}: {b.behind} behind")
            elif b.ahead:
                lines.append(f"Tracks {full_up(b)}: {b.ahead} ahead")
            else:
                lines.append(f"Tracks {full_up(b)}: up to date")
        elif not b.up:
            lines.append("Not pushed yet" + (f": {b.unpushed} {'commit' if b.unpushed == 1 else 'commits'} no remote has" if b.unpushed else ""))
        for r in b.also:
            lines.append(f"{r} has a {word} of this name too, which it doesn't track")
    if b.merged:
        lines.append("Merged into main")
    lines.append(f"Last commit {b.date}")
    return "\n".join(lines)


# ---------------------------------------------------------------- rows

OPTIONS = ("A", "B", "C", "D")


@dataclass
class Row:
    id: str
    h: int
    html: str
    tip: str = ""
    y: int = 0


def trail_core(b: B, jj: bool, check: bool = True) -> str:
    out = ""
    if b.here and not jj and check:
        out += f'<span class="ck">{I["check"]}</span>'
    counts = ""
    if not (b.here and not jj):
        if b.behind or b.ahead:
            counts = (f'<span>↓{b.behind}</span>' if b.behind else "") + (f'<span>↑{b.ahead}</span>' if b.ahead else "")
        elif b.local and not b.up and b.unpushed:
            counts = f'<span>↑{b.unpushed}</span>'
    if counts:
        out += f'<span class="ab">{counts}</span>'
    if b.conflict:
        out += '<span class="mg cfw">conflict</span>'
    elif b.deleted:
        out += '<span class="mg">deleted</span>'
    elif b.merged and not counts:
        out += '<span class="mg">merged</span>'
    return out


def remote_marks(b: B, opt: str, colors: dict[str, str], order: list[str], hover: str | None = None) -> str:
    ms = marks(b)
    if opt in ("A", "M"):
        out = "".join(cloud(s + (" hv" if r == hover else ""), colors[r]) for r, s in ms)
        if b.up_name:
            out += f'<span class="upn">{esc(b.up_name)}</span>'
        return f'<span class="cls">{out}</span>' if out else ""
    if opt == "C":
        have = dict(ms)
        cells = "".join(dot(have[r], colors[r]) if r in have else '<span class="cc2"></span>' for r in order)
        return f'<span class="cols">{cells}</span>'
    if opt == "D":
        out = "".join(tag(s, colors[r], r + (f"/{b.up_name}" if b.up_name and s != "o" and r == b.up else "")) for r, s in ms)
        return f'<span class="tgs">{out}</span>' if out else ""
    return ""


def icon_html(b: B, opt: str, colors: dict[str, str], jj: bool, filled: bool = False) -> str:
    base = "bookmark" if jj else "branch"
    if not b.local or b.deleted:
        if opt == "B" and not b.deleted:
            k = colors[b.on[0]]
            return f'<span class="ri wide rc k-{k}">{bl.svg(CLOUD)}</span>'
        return f'<span class="ri gh">{I[base]}</span>'
    kind = base if (b.here or not b.wt) else ("lock" if b.locked else "work")
    cls = "cur" if b.here else "sky"
    if opt == "M":
        if filled:
            return f'<span class="ri hicon k-{up_k(b, colors)}">{I[kind]}</span>'
        if b.up and not b.gone:
            return f'<span class="ri rc k-{colors[b.up]}">{I[kind]}</span>'
        return f'<span class="ri">{I[kind]}</span>'
    if opt == "B" and b.up:
        return f'<span class="ri wide {cls}">{corner_icon(kind, "g" if b.gone else "f", colors[b.up])}</span>'
    return f'<span class="ri {cls}{" wide" if opt == "B" else ""}">{I[kind]}</span>'


def name_cls(b: B) -> str:
    if b.deleted:
        return "nm del"
    if b.conflict:
        return "nm cf"
    if not b.local or (b.merged and not b.wt and not b.here):
        return "nm dim"
    return "nm"


def up_k(b: B, colors: dict[str, str]) -> str:
    """The color of the remote a branch's upstream is on, or no for none."""
    return colors[b.up] if b.up and not b.gone else "no"


# Ways to mark the branch checked out here once its color is its remote's, not green.
HERE_STYLES = ("check", "ink", "pill", "icon", "row")


def branch_row(b: B, opt: str, colors: dict[str, str], order: list[str], depth: int, *, jj: bool = False,
               shown: str | None = None, extra: str = "", cloud_hover: str | None = None,
               here_style: str = "check") -> Row:
    nm = esc(shown if shown is not None else leaf(b.name))
    mark = here_style if opt == "M" and b.here and not jj else ""
    trail = trail_core(b, jj, check=mark in ("", "check")) + remote_marks(b, opt, colors, order, cloud_hover)
    t = tip(b, jj)
    k = up_k(b, colors)
    ncls = name_cls(b) + {"": "", "check": " b6", "ink": f" b6 hink k-{k}", "pill": f" hpill k-{k}",
                          "icon": " b6", "row": " b6"}[mark]
    rcls = f" hrow k-{k}" if mark == "row" else ""
    html = (f'<div class="r n h28{rcls}{extra}" style="padding-left:{8 + depth * STEP}px" title="{esc(t)}">'
            f'{icon_html(b, opt, colors, jj, filled=mark == "icon")}<span class="tx"><span class="l1"><span class="{ncls}">{nm}</span>'
            f'<span class="tr">{trail}</span></span></span></div>')
    return Row("b:" + b.name, ROW1, html, t)


def folder_row(name: str, depth: int, count: int, path: str) -> Row:
    html = (f'<div class="r n h28" style="padding-left:{8 + depth * STEP}px" title="{esc(path)} · {count} branches">'
            f'<span class="ri">{I["folder"]}</span><span class="tx"><span class="l1"><span class="nm fo">{esc(name)}</span>'
            f'<span class="cv">{I["chev"]}</span></span></span></div>')
    return Row("f:" + path, ROW1, html)


def head_row(title: str, *, minus: bool = False, plus: bool = False, cols: str = "") -> Row:
    cmd = ""
    if minus:
        cmd += f'<span class="ib sm" title="Delete merged branches…">{I["minus"]}</span>'
    if plus:
        cmd += f'<span class="ib sm">{I["plus"]}</span>'
    html = (f'<div class="sh"><span>{esc(title)}</span><span class="cv">{I["chev"]}</span><span class="sp"></span>'
            f'{cmd}{cols}</div>')
    return Row("h:" + title, SECTION_H, html)


def remote_row(name: str, addr: str, k: str, *, colored: bool = True) -> Row:
    icon = f'<span class="ri rc rf k-{k}">{bl.svg(CLOUD)}</span>' if colored else f'<span class="ri">{I["cloud"]}</span>'
    html = (f'<div class="r n h28" style="padding-left:8px" title="https://{esc(addr)}">{icon}<span class="tx"><span class="l1">'
            f'<span class="nm rn">{esc(name)}</span><span class="addr">{esc(addr)}</span></span></span></div>')
    return Row("remote:" + name, ROW1, html)


def foldered(bs: list[B]) -> list[tuple[str | None, list[B]]]:
    """Branches grouped by their first folder, folders first, as the panel lists them."""
    groups: dict[str, list[B]] = {}
    loose: list[B] = []
    for b in bs:
        if "/" in b.name:
            groups.setdefault(b.name.split("/", 1)[0], []).append(b)
        else:
            loose.append(b)
    return [(f, groups[f]) for f in sorted(groups)] + [(None, loose)]


def col_heads(colors: dict[str, str], order: list[str]) -> str:
    cells = "".join(f'<span class="cc2" title="{esc(r)}">{cloud("f", colors[r])}</span>' for r in order)
    return f'<span class="cols">{cells}</span>'


def new_rows(opt: str, *, colors: dict[str, str] = TWO, remotes=REMOTES, yours: list[B] = YOURS,
             only: list[B] = ONLY, jj: bool = False, extra: dict[str, str] | None = None,
             cloud_hover: tuple[str, str] | None = None, here_style: str = "check") -> list[Row]:
    extra = extra or {}
    order = [r for r, _ in remotes]
    rows: list[Row] = []
    heads = col_heads(colors, order) if opt == "C" else ""
    rows.append(head_row("Bookmarks" if jj else "Branches", minus=not jj, cols=heads))

    def add_group(bs: list[B]) -> None:
        for folder, members in foldered(bs):
            depth = 0
            if folder:
                rows.append(folder_row(folder, 0, len(members), folder + "/"))
                depth = 1
            for b in members:
                hover = cloud_hover[1] if cloud_hover and cloud_hover[0] == b.name else None
                rows.append(branch_row(b, opt, colors, order, depth, jj=jj, extra=extra.get("b:" + b.name, ""),
                                       cloud_hover=hover, here_style=here_style))

    add_group(yours)
    rows.append(head_row("Only on remotes", cols=heads))
    add_group(only)
    rows.append(head_row("Remotes", plus=True))
    for name, addr in remotes:
        rows.append(remote_row(name, addr, colors[name]))
    y = 0
    for r in rows:
        r.y = y
        y += r.h
    return rows


# Today's panel, as decision 119 draws it: local branches, then each remote's.
def today_local(b: B, depth: int, shown: str | None = None) -> Row:
    kind = "branch" if (b.here or not b.wt) else ("lock" if b.locked else "work")
    cls = "cur" if b.here else "sky"
    trail = ""
    if b.here:
        trail = f'<span class="ck">{I["check"]}</span>'
    elif b.behind or b.ahead:
        trail = f'<span class="ab">' + (f'<span>↓{b.behind}</span>' if b.behind else "") + (f'<span>↑{b.ahead}</span>' if b.ahead else "") + "</span>"
    elif not b.up and b.unpushed:
        trail = f'<span class="ab"><span>↑{b.unpushed}</span></span>'
    elif b.merged:
        trail = '<span class="mg">merged</span>'
    nm = "nm dim" if (b.merged and not b.wt and not b.here) else "nm"
    html = (f'<div class="r n h28" style="padding-left:{8 + depth * STEP}px"><span class="ri {cls}">{I[kind]}</span>'
            f'<span class="tx"><span class="l1"><span class="{nm}">{esc(shown if shown is not None else leaf(b.name))}</span>'
            f'<span class="tr">{trail}</span></span></span></div>')
    return Row("l:" + b.name, ROW1, html)


def today_remote(name: str, remote: str, depth: int, *, tracker: B | None, merged: bool, full: bool = False) -> Row:
    cls = "cur" if tracker and tracker.here else "sky" if tracker else ""
    shown = f'<span class="fop">{esc(remote)}/</span>{esc(name)}' if full else esc(leaf(name))
    mg = '<span class="mg">merged</span>' if merged else ""
    html = (f'<div class="r n h28" style="padding-left:{8 + depth * STEP}px"><span class="ri {cls}">{I["branch"]}</span>'
            f'<span class="tx"><span class="l1"><span class="nm{" dim" if merged else ""}">{shown}</span>'
            f'<span class="tr">{mg}</span></span></span></div>')
    return Row(f"r:{remote}/{name}", ROW1, html)


def remote_branches(remote: str) -> list[tuple[str, B | None, bool]]:
    """What a remote has: each branch's name, the branch here that tracks it, and whether it's merged."""
    out = []
    for b in YOURS:
        if b.up == remote and not b.gone:
            out.append((b.up_name or b.name, b, b.merged))
        if remote in b.also:
            out.append((b.name, None, False))
    for b in ONLY:
        if remote in b.on:
            out.append((b.name, None, b.merged))
    return sorted(out, key=lambda t: ("/" not in t[0], t[0]))


def today_rows() -> list[Row]:
    rows = [head_row("Branches", minus=True)]
    for folder, members in foldered(YOURS):
        depth = 0
        if folder:
            rows.append(folder_row(folder, 0, len(members), folder + "/"))
            depth = 1
        rows += [today_local(b, depth) for b in members]
    rows.append(head_row("Remotes", plus=True))
    for remote, addr in REMOTES:
        rows.append(remote_row(remote, addr, "r0", colored=False))
        have = remote_branches(remote)
        folders: dict[str, list] = {}
        loose = []
        for item in have:
            (folders.setdefault(item[0].split("/", 1)[0], []) if "/" in item[0] else loose).append(item)
        for f in sorted(folders):
            rows.append(folder_row(f, 0, len(folders[f]), f"{remote}/{f}/"))
            rows += [today_remote(n, remote, 1, tracker=t, merged=m) for n, t, m in folders[f]]
        rows += [today_remote(n, remote, 0, tracker=t, merged=m) for n, t, m in loose]
    y = 0
    for r in rows:
        r.y = y
        y += r.h
    return rows


def in_view(rows: list[Row]) -> tuple[int, int]:
    """How many branch rows are in view, and how many there are."""
    branch = [r for r in rows if r.id[:2] in ("b:", "l:", "r:")]
    return sum(1 for r in branch if r.y + r.h <= LIST_H), len(branch)


# ---------------------------------------------------------------- panels and boards

def panel(rows: list[Row], overlay: str = "", height: int = WIN_H) -> str:
    body = "".join(r.html for r in rows)
    return (f'<div class="panel" style="height:{height}px"><div class="ph">{bl.panel_header()}</div>'
            f'<div class="lw"><div class="list">{body}</div></div>{overlay}</div>')


def tip_over(rows: list[Row], row_id: str, x: int = 150, left: int = 18) -> str:
    r = next(r for r in rows if r.id == row_id)
    top = HEAD_H + r.y
    return (f'<div class="tip" style="left:{left}px;top:{top + 30}px">{esc(r.tip)}</div>'
            + bl.POINTER.format(x=x, y=top + 10))


def page(title: str, body: str, w: int, h: int) -> str:
    props = json.dumps({"$preview": {"width": w, "height": h}})
    return f"""<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>{esc(title)}</title>
<script src="./support.js"></script>
</head>
<body>
<x-dc>
<helmet>
<style>
{CSS.strip()}
</style>
</helmet>
{body}
</x-dc>
<script type="text/x-dc" data-dc-script data-props='{props}'>
class Component extends DCLogic {{
  renderVals() {{ return {{}}; }}
}}
</script>
</body>
</html>
"""


def two_panels(file: str, title: str, caption: str, light: str, dark: str) -> Board:
    cells = [
        f'<div class="th-l">{bl.cell(caption, "light", light)}</div>',
        f'<div class="th-d">{bl.cell(caption, "dark", dark)}</div>',
    ]
    w = 80 + 2 * PANEL_W + 48
    h = 34 + 36 + 12 + WIN_H + 40
    body = f'<div class="board th-l" style="width:{w}px;height:{h}px"><div class="cells">{"".join(cells)}</div></div>'
    return Board(file, title, w, h, page(title, body, w, h))


TODAY = today_rows()
NEW = {o: new_rows(o) for o in OPTIONS}
JJ = new_rows("A", yours=JJ_YOURS, only=JJ_ONLY, jj=True)

CAPTIONS = {
    "A": "A · clouds after the name",
    "B": "B · a cloud on the icon",
    "C": "C · a column for each remote",
    "D": "D · remote names as tags",
}
TITLES_B = {
    "A": "A · A cloud for each remote, in its color (the one I'd pick)",
    "B": "B · The upstream's cloud on the branch's icon",
    "C": "C · A column for each remote",
    "D": "D · The remotes' names as tags",
}


def board_today() -> Board:
    return two_panels("Rb-Today.dc.html", "Today", "Today", panel(TODAY), panel(TODAY))


def board_option(opt: str) -> Board:
    rows = NEW[opt]
    overlay = ""
    if opt == "A":
        overlay = tip_over(rows, "b:main", x=120)
    elif opt == "B":
        overlay = tip_over(rows, "b:rate-limits", x=130)
    elif opt == "C":
        overlay = tip_over(rows, "b:release/2.2", x=200)
    return two_panels(f"Rb-{opt}.dc.html", TITLES_B[opt], CAPTIONS[opt], panel(rows, overlay), panel(rows))


# Each state, as today draws it and as each option does.
STATES: list[tuple[str, str, B, list[Row]] | None] = []


def _states() -> list:
    def t_local(b: B) -> Row:
        return today_local(b, 0)

    def t_remote(b: B, remote: str, name: str | None = None) -> Row:
        tracked = b.local and b.up == remote
        return today_remote(name or b.name, remote, 0, tracker=b if tracked else None, merged=b.merged, full=True)

    rl = B("rate-limits", here=True, up="origin", ahead=1)
    fr = B("feed-retries", wt="feed-retries", up="origin")
    sd = B("storm-digest", wt="storm-digest", locked=True, unpushed=3)
    tc = B("tide-chart-colors", unpushed=2)
    mn = B("main", up="upstream", behind=2, also=("origin",))
    fx = B("fix-login", up="origin", up_name="agent/fix-login", ahead=1)
    sl = B("station-labels", up="origin", gone=True, merged=True)
    dt = B("docs-typos", up="origin", merged=True)
    ib = B("noor/ingest-backpressure", local=False, on=("upstream",))
    r2 = B("release/2.2", local=False, on=("origin", "upstream"))
    qd = B("noor/queue-depth", local=False, on=("upstream",), merged=True)
    return [
        ("Checked out here, one commit not pushed", "Today the green twin under origin is the only sign it's pushed",
         rl, [t_local(rl), t_remote(rl, "origin")]),
        ("In another worktree, up to date with origin", "", fr, [t_local(fr), t_remote(fr, "origin")]),
        ("In a locked worktree, never pushed", "No cloud: no remote has it", sd, [t_local(sd)]),
        ("Never pushed", "", tc, [t_local(tc)]),
        ("Tracks upstream, 2 behind, and origin has one too", "A fork's main: three rows today",
         mn, [t_local(mn), t_remote(mn, "upstream"), today_remote("main", "origin", 0, tracker=None, merged=False, full=True)]),
        ("Tracks a branch of another name", "Its upstream's name follows the cloud, as the branch row says it",
         fx, [t_local(fx), t_remote(fx, "origin", "agent/fix-login")]),
        ("Merged, and its upstream was deleted", "A dashed cloud: it tracked one, and it's gone", sl, [t_local(sl)]),
        ("Merged, still on origin", "", dt, [t_local(dt), t_remote(dt, "origin")]),
        None,
        ("Only on upstream", "No branch here: a dashed icon, and an outlined cloud", ib, [t_remote(ib, "upstream")]),
        ("On both remotes, nothing here", "", r2, [t_remote(r2, "origin"), t_remote(r2, "upstream")]),
        ("Merged, only on upstream", "", qd, [t_remote(qd, "upstream")]),
    ]


def board_states() -> Board:
    states = _states()
    order = [r for r, _ in REMOTES]
    heads = ('<span></span><span class="sth">Today</span>'
             + "".join(f'<span class="sth">{esc(CAPTIONS[o])}</span>' for o in OPTIONS))
    cells = []
    h = 34 + 24 + 8
    for s in states:
        if s is None:
            cells.append('<i class="stsep"></i>')
            h += 1 + 12 + 8
            continue
        label, sub, b, today = s
        ch = max(1, len(today)) * ROW1 + 12
        h += ch + 8
        sub_html = f"<i>{esc(sub)}</i>" if sub else ""
        cells.append(f'<div class="stl">{esc(label)}{sub_html}</div>')
        cells.append(f'<div class="stc2" style="height:{ch}px">{"".join(r.html for r in today)}</div>')
        for o in OPTIONS:
            shown = b.name if "/" in b.name else None
            cells.append(f'<div class="stc2" style="height:{ch}px">{branch_row(b, o, TWO, order, 0, shown=shown).html}</div>')
    w = 80 + 250 + 5 * PANEL_W + 5 * 24
    h += 40
    body = f'<div class="board th-l" style="width:{w}px;height:{h}px"><div class="stg2">{heads}{"".join(cells)}</div></div>'
    return Board("Rb-States.dc.html", "State by state", w, h, page("State by state", body, w, h))


# ---------------------------------------------------------------- remote colors

PALETTE = [
    ("r0", "Gray", "one remote", "#76766f", "#a9a9a3"),
    ("r1", "Violet", "", "#7240c0", "#ae81ff"),
    ("r2", "Gold", "", "#968505", "#e6db74"),
    ("r3", "Blue", "", "#2552aa", "#6796e6"),
    ("r4", "Seafoam", "", "#0d906d", "#a1efe4"),
]


def _lum(hex_: str) -> float:
    def ch(c: int) -> float:
        c = c / 255
        return c / 12.92 if c <= 0.03928 else ((c + 0.055) / 1.055) ** 2.4
    v = int(hex_.lstrip("#"), 16)
    return 0.2126 * ch(v >> 16 & 255) + 0.7152 * ch(v >> 8 & 255) + 0.0722 * ch(v & 255)


def contrast(a: str, b: str) -> float:
    la, lb = sorted((_lum(a), _lum(b)), reverse=True)
    return (la + 0.05) / (lb + 0.05)


def mini(rows: list[Row], height: int) -> str:
    return f'<div class="mini" style="min-height:{height}px">{"".join(r.html for r in rows)}</div>'


def color_minis() -> list[tuple[str, str, str]]:
    one_r = [("origin", "github.com/ferncrest/tideline")]
    one_c = {"origin": "r0"}
    one_y = [B("feed-retries", wt="feed-retries", up="origin"), B("main", up="origin", behind=2),
             B("rate-limits", here=True, up="origin", ahead=1), B("tide-chart-colors", unpushed=2)]
    one_o = [B("noor/ingest-backpressure", local=False, on=("origin",))]
    three_r = REMOTES + [("noor", "github.com/noor-haddad/tideline")]
    three_c = dict(TWO, noor="r3")
    three_y = [B("ingest-backpressure", up="noor", up_name=None, behind=1), B("main", up="upstream", behind=2, also=("origin",)),
               B("rate-limits", here=True, up="origin", ahead=1), B("tide-chart-colors", unpushed=2)]
    three_o = [B("release/2.2", local=False, on=("origin", "upstream"))]
    two_y = [B("feed-retries", wt="feed-retries", up="origin"), B("main", up="upstream", behind=2, also=("origin",)),
             B("rate-limits", here=True, up="origin", ahead=1), B("tide-chart-colors", unpushed=2)]
    two_o = [B("release/2.2", local=False, on=("origin", "upstream"))]

    def build(remotes, colors, yours, only) -> list[Row]:
        order = [r for r, _ in remotes]
        rows = [head_row("Branches", minus=True)]
        rows += [branch_row(b, "A", colors, order, 0) for b in yours]
        rows.append(head_row("Only on remotes"))
        rows += [branch_row(b, "A", colors, order, 0, shown=b.name) for b in only]
        rows.append(head_row("Remotes", plus=True))
        rows += [remote_row(n, a, colors[n]) for n, a in remotes]
        return rows

    return [
        ("One remote", "gray, since there's nothing to tell apart", mini(build(one_r, one_c, one_y, one_o), 344)),
        ("Two remotes", "a fork's origin and upstream", mini(build(REMOTES, TWO, two_y, two_o), 344)),
        ("Three remotes", "and a colleague's fork", mini(build(three_r, three_c, three_y, three_o), 344)),
    ]


def remote_menu() -> str:
    swatches = "".join(
        f'<div class="mi"><span class="ck"></span>'
        f'{cloud("f", k)}<span>{name}</span></div>'
        for k, name, *_ in PALETTE[1:]
    )
    return (f'<div class="menu"><div class="mhd">origin</div>'
            f'<div class="mi"><span>Fetch</span></div><div class="mi"><span>Copy URL</span></div>'
            f'<div class="msep"></div><div class="mhd">Color</div>'
            f'<div class="mi"><span class="ck">{I["check"]}</span>{cloud("f", "r1")}<span>Automatic</span><span class="ks">Violet</span></div>'
            f'{swatches}<div class="msep"></div><div class="mi"><span>Add Remote…</span></div>'
            f'<div class="mi"><span>Remove…</span></div></div>')


def board_colors() -> Board:
    sw = []
    for k, name, sub, light, dark in PALETTE:
        cl, cd = contrast(light, "#ffffff"), contrast(dark, "#222222")
        sub_html = f" <i>· {esc(sub)}</i>" if sub else ""
        sw.append(f'<div class="swc"><div class="swn">{esc(name)}{sub_html}</div><div class="swp">'
                  f'<div class="swb l"><span class="cl f" style="color:{light}">{bl.svg(CLOUD)}</span>{cl:.1f}</div>'
                  f'<div class="swb d"><span class="cl f" style="color:{dark}">{bl.svg(CLOUD)}</span>{cd:.1f}</div></div></div>')
    palette = f'<div class="cell"><div class="cap">The colors <i>· against the panel, light and dark, as contrast ratios</i></div><div class="sw">{"".join(sw)}</div></div>'
    minis = "".join(f'<div class="th-l">{bl.cell(c, s, m)}</div>' for c, s, m in color_minis())
    menu = f'<div class="th-l">{bl.cell("A remote’s menu", "Color, with Automatic first", remote_menu())}</div>'
    w = 80 + 3 * PANEL_W + 224 + 3 * 48
    h = 34 + (36 + 12 + 64) + 36 + (36 + 12 + 344) + 40
    body = (f'<div class="board th-l" style="width:{w}px;height:{h}px">{palette}'
            f'<div class="cells">{minis}{menu}</div></div>')
    return Board("Rb-Colors.dc.html", "Colors for remotes", w, h, page("Colors for remotes", body, w, h))


# ---------------------------------------------------------------- history

LANE_X0, LANE_DX = 16, 12
LANES = ["#db1c61", "#10819e", "#608a00", "#7240c0"]
LANES_D = ["#ff3478", "#66d9ef", "#a6e22e", "#ae81ff"]

# Newest first: (lane, parent row, hash, subject, badges, faded). A badge is
# (kind, name, remote, tracked): kind is here, mine (with its upstream on this
# commit), remotes (a branch here with these remotes on the commit), remote
# (a remote's branch with no branch here beside it), local (a branch alone) or tag.
HIST = [
    (1, 1, "tqoyxrk", "Give each plan its own burst size", [("here", "rate-limits", None, None)], False),
    (1, 7, "nzsmuvl", "Return how long to wait when a client is over its limit", [("remote", "rate-limits", "origin", True)], False),
    (2, 6, "lyxzrnv", "Log each retry with its delay", [("remotes", "feed-retries", ("origin",), None)], False),
    (3, 5, "pltuoxs", "Pause ingest when the write queue backs up", [("remote", "noor/ingest-backpressure", "upstream", False)], False),
    (0, 5, "zrovylt", "Report queue depth on the status page", [("remote", "main", "upstream", True)], True),
    (0, 7, "xntylmp", "Exempt the status page from rate limits", [], True),
    (2, 7, "swtkqym", "Retry failed feeds with exponential backoff", [], False),
    (0, 8, "kvsorwl", "Fix high water times for stations across the date line", [("local", "main", None, None)], False),
    (0, 9, "mqokuvl", "Round tide heights to the nearest centimetre", [("remote", "main", "origin", False)], False),
    (0, 10, "wknsyoq", "Fix typos in the station guide", [("remotes", "docs-typos", ("origin",), None)], False),
    (0, 11, "sunwqrx", "Cut 2.3", [("remotes", "release/2.3", ("upstream", "origin"), None), ("tag", "v2.3.0", None, None)], False),
    (0, None, "yxzrnvo", "Show tide tables for the next seven days", [], False),
]


def badge_key(kind: str, name: str, remote) -> str:
    if kind == "remote":
        return f"{name}@{remote}"
    if kind == "tag":
        return "tag:" + name
    return name


def badge(kind: str, name: str, remote, tracked, proposed: bool, colors: dict[str, str], lit: str = "") -> str:
    html = _badge(kind, name, remote, tracked, proposed, colors)
    if lit:
        html = html.replace('class="bd', f'class="{lit} bd', 1)
    return html


def _badge(kind: str, name: str, remote, tracked, proposed: bool, colors: dict[str, str]) -> str:
    c = bl.svg(CLOUD)
    if kind == "here":
        return f'<span class="bd cur">{I["check"]}<span>{esc(name)}</span></span>'
    if kind == "local":
        return f'<span class="bd">{esc(name)}</span>'
    if kind == "tag":
        return f'<span class="bd tg2">{esc(name)}</span>'
    if kind == "remotes":
        if proposed:
            clouds = "".join(cloud("f" if i == 0 else "o", colors[r]) for i, r in enumerate(remote))
        else:
            clouds = "".join(f'<span class="cl" style="color:var(--obr)">{c}</span>' for _ in remote)
        return f'<span class="bd"><span>{esc(name)}</span>{clouds}</span>'
    if kind == "remote":
        if proposed:
            mark = cloud("f" if tracked else "o", colors[remote])
            return f'<span class="bd rm"><span>{esc(name)}</span><i class="bs"></i>{mark}<span class="rn">{esc(remote)}</span></span>'
        return f'<span class="bd rm"><span>{esc(name)}</span><i class="bs"></i><span class="rn">{esc(remote)}</span></span>'
    raise ValueError(kind)


def graph_svg(dark: bool, ring: str | None = None, hist: list | None = None) -> str:
    HIST = hist or globals()["HIST"]
    lanes = LANES_D if dark else LANES
    ring = ring or ("#a6e22e" if dark else "#547a02")
    h = len(HIST) * ROW1
    w = LANE_X0 + 4 * LANE_DX
    parts = []
    for i, (lane, parent, *_rest) in enumerate(HIST):
        if parent is None:
            continue
        x1, y1 = LANE_X0 + lane * LANE_DX, i * ROW1 + 14
        plane = HIST[parent][0]
        x2, y2 = LANE_X0 + plane * LANE_DX, parent * ROW1 + 14
        color = lanes[lane]
        if lane == plane:
            parts.append(f'<path d="M{x1} {y1}L{x2} {y2}" stroke="{color}" stroke-width="1.5" fill="none"></path>')
        else:
            bend = y2 - 18
            parts.append(f'<path d="M{x1} {y1}L{x1} {bend}C{x1} {y2 - 6} {x2} {y2 - 10} {x2} {y2}" stroke="{color}" '
                         f'stroke-width="1.5" fill="none"></path>')
    for i, (lane, _p, _h, _s, _b, faded) in enumerate(HIST):
        x, y = LANE_X0 + lane * LANE_DX, i * ROW1 + 14
        op = ' opacity="0.38"' if faded else ""
        if i == 0:
            parts.append(f'<circle cx="{x}" cy="{y}" r="6.5" fill="none" stroke="{ring}" stroke-width="2"></circle>'
                         f'<circle cx="{x}" cy="{y}" r="3.5" fill="{lanes[lane]}"></circle>')
        else:
            bg = "#222" if dark else "#fff"
            parts.append(f'<circle cx="{x}" cy="{y}" r="4" fill="{lanes[lane]}" stroke="{bg}" stroke-width="1.5"{op}></circle>')
    return (f'<svg class="g" width="{w}" height="{h}" viewBox="0 0 {w} {h}" style="stroke-width:1.5" aria-hidden="true">'
            f'{"".join(parts)}</svg>')


def history_rows(proposed: bool, dark: bool, colors: dict[str, str] = TWO, lit: dict[str, str] | None = None) -> str:
    lit = lit or {}
    pad = LANE_X0 + 4 * LANE_DX + 2
    rows = []
    for lane, _p, h, subject, badges, faded in HIST:
        bds = "".join(badge(*b, proposed, colors, lit.get(badge_key(b[0], b[1], b[2]), "")) for b in badges)
        rows.append(f'<div class="hr2{" fd" if faded else ""}" style="padding-left:{pad}px">{bds}'
                    f'<span class="msg">{esc(subject)}</span><span class="hs">{h}</span></div>')
    return f'<div class="hl">{graph_svg(dark)}{"".join(rows)}</div>'


def history_window(proposed: bool, dark: bool, colors: dict[str, str] = TWO) -> str:
    pad = LANE_X0 + 4 * LANE_DX + 2
    rows = []
    for lane, _p, h, subject, badges, faded in HIST:
        bds = "".join(badge(*b, proposed, colors) for b in badges)
        rows.append(f'<div class="hr2{" fd" if faded else ""}" style="padding-left:{pad}px">{bds}'
                    f'<span class="msg">{esc(subject)}</span><span class="hs">{h}</span></div>')
    line = (f'1 ahead of {cloud("f", colors["origin"])}origin' if proposed else "1 ahead of origin")
    top = (f'<div class="brow2"><span class="chip2"><span class="ci">{I["branch"]}</span><span class="c2t">'
           f'<span class="c2n">rate-limits</span><span class="c2l">{line}</span></span><span class="cv">{I["chev"]}</span></span>'
           f'<span class="sp"></span><span class="cnt">{I["pull"]}0</span><span class="cnt act">{I["push"]}1</span>'
           f'<i class="vs"></i><span class="ib">{I["fetch"]}</span><span class="ib">{I["newbranch"]}</span></div>')
    return f'<div class="hwin">{top}<div class="hl">{graph_svg(dark)}{"".join(rows)}</div></div>'


LEGEND = [
    ("Checked out here, with its upstream", [("here2", "rate-limits", ("origin",), None)]),
    ("A branch and its upstream on one commit", [("remotes", "feed-retries", ("origin",), None)]),
    ("… and another remote's branch of that name", [("remotes", "release/2.3", ("upstream", "origin"), None)]),
    ("A remote's branch that a branch here tracks", [("remote", "rate-limits", "origin", True)]),
    ("A remote's branch that nothing here tracks", [("remote", "noor/ingest-backpressure", "upstream", False)]),
]


def legend_badge(kind, name, remote, tracked, proposed: bool) -> str:
    if kind != "here2":
        return badge(kind, name, remote, tracked, proposed, TWO)
    if not proposed:
        return f'<span class="bd cur">{I["check"]}<span>{esc(name)}</span><span class="cl">{bl.svg(CLOUD)}</span></span>'
    return (f'<span class="bdp"><span class="bd cur">{I["check"]}<span>{esc(name)}</span></span>'
            f'<span class="bd tail">{cloud("f", TWO[remote[0]])}</span></span>')


def board_history() -> Board:
    cells = [
        f'<div class="th-l">{bl.cell("Today", "light", history_window(False, False))}</div>',
        f'<div class="th-l">{bl.cell("Clouds in their remote’s color", "light", history_window(True, False))}</div>',
        f'<div class="th-d">{bl.cell("Clouds in their remote’s color", "dark", history_window(True, True))}</div>',
    ]
    win_h = 44 + 4 + len(HIST) * ROW1 + 8
    heads = ('<span></span><span class="sth">Today</span><span class="sth">Proposed</span><span class="sth">Proposed, dark</span>')
    lg = []
    for label, badges in LEGEND:
        lg.append(f'<div class="stl">{esc(label)}</div>')
        for proposed, theme in ((False, "th-l"), (True, "th-l"), (True, "th-d")):
            lg.append(f'<div class="{theme}"><div class="lgc">{"".join(legend_badge(*b, proposed) for b in badges)}</div></div>')
    w = 80 + 3 * 680 + 2 * 48
    h = 34 + 36 + 12 + win_h + 36 + (24 + 8) + len(LEGEND) * (36 + 8) + 40
    body = (f'<div class="board th-l" style="width:{w}px;height:{h}px"><div class="cells">{"".join(cells)}</div>'
            f'<div class="lgd">{heads}{"".join(lg)}</div></div>')
    return Board("Rb-History.dc.html", "History's badges", w, h, page("History's badges", body, w, h))


# ---------------------------------------------------------------- jj

def board_jj() -> Board:
    order = [r for r, _ in REMOTES]
    examples = [
        ("A tracked remote bookmark", "jj bookmark track: the cloud fills",
         B("rate-limits", here=True, up="origin", ahead=1)),
        ("An untracked one beside it", "main@origin, which jj fetched but doesn't follow",
         B("main", up="upstream", behind=2, also=("origin",))),
        ("Conflicted", "It moved here and on origin, so it points at two changes; jj writes offline-maps??",
         B("offline-maps", wt="offline-maps", up="origin", conflict=True)),
        ("Deleted here, still on origin", "The next jj git push deletes it there",
         B("old-tide-api", up="origin", deleted=True)),
        ("Only on a remote, untracked", "Tracking it makes a bookmark here, as checking out a remote branch does",
         B("noor/ingest-backpressure", local=False, on=("upstream",))),
    ]
    ex = []
    for label, sub, b in examples:
        row = branch_row(b, "A", TWO, order, 0, jj=True, shown=b.name)
        ex.append(f'<div class="stl">{esc(label)}<i>{esc(sub)}</i></div><div class="stc">{row.html}</div>')
    cells = [
        f'<div class="th-l">{bl.cell("A · as bookmarks", "light", panel(JJ))}</div>',
        f'<div class="th-d">{bl.cell("A · as bookmarks", "dark", panel(JJ))}</div>',
        f'<div class="th-l"><div class="cell"><div class="cap">What changes in jj <i>· the same marks, two new states</i></div>'
        f'<div class="jjs">{"".join(ex)}</div></div></div>',
    ]
    w = 80 + 2 * PANEL_W + 420 + 2 * 48
    h = 34 + 36 + 12 + WIN_H + 40
    body = f'<div class="board th-l" style="width:{w}px;height:{h}px"><div class="cells">{"".join(cells)}</div></div>'
    return Board("Rb-Jj.dc.html", "Bookmarks in jj", w, h, page("Bookmarks in jj", body, w, h))


# ---------------------------------------------------------------- A, taken further

WIN_W, MID_W = 968, 680
TABS = [
    {"id": "tideline", "icon": "repo", "nm": "tideline", "on": True},
    {"id": "feed-retries", "icon": "work", "nm": "feed-retries", "on": False},
    {"id": "offline-maps", "icon": "work", "nm": "offline-maps", "on": False},
    {"id": "storm-digest", "icon": "lock", "nm": "storm-digest", "on": False},
]

CSS += r"""
.cl.hv{background:var(--bhov);border-radius:4px;box-shadow:0 0 0 2px var(--bhov)}
.bd.lit{background:color-mix(in srgb,var(--sky) 12%,var(--bfill));box-shadow:inset 0 0 0 1.5px var(--sky),0 0 0 3px var(--lk)}
.bd.litr{background:color-mix(in srgb,var(--rc) 12%,var(--bfill));box-shadow:inset 0 0 0 1.5px var(--rc),0 0 0 3px color-mix(in srgb,var(--rc) 22%,transparent)}
.bd.hvb{box-shadow:inset 0 0 0 1px var(--bedge),0 0 0 3px var(--bhov)}
.tab2{position:relative;height:32px;width:140px;display:flex;align-items:center;gap:6px;padding:0 6px 0 9px;border-radius:8px;flex:none;min-width:0;color:var(--tx)}
.tab2.on{background:var(--tabon);box-shadow:0 0 0 1px var(--tabedge),0 0 4px var(--tabsh)}
.tab2.gl{box-shadow:0 0 0 1.5px var(--sky),0 0 12px 2px var(--glow);background:var(--lk)}
.tab2 .nm{-webkit-mask-image:none;mask-image:none;overflow:hidden;text-overflow:ellipsis}
.rp2{flex:1;min-width:0;display:flex;flex-direction:column}
.rp2 .list{padding-top:0}
.mwrap{position:relative;flex:none}
.menu2{position:absolute;z-index:8;width:262px;background:var(--sheet);color:var(--tx);border-radius:9px;box-shadow:var(--msh);padding:5px;font:13px/1.3 -apple-system,BlinkMacSystemFont,"SF Pro Text",system-ui,sans-serif}
.menu2 .mi{gap:6px}
.menu2 .mi b{font-weight:600}
.menu2 .mi.dng{color:var(--red)}
.menu2 .mi.dis{color:var(--tx3)}
.menu2 .mi .sub{margin-left:auto;display:flex;align-items:center;gap:4px;color:var(--tx2);font-size:12px}
.menu2 .mi .sub svg{width:10px;height:10px;transform:rotate(-90deg);stroke-width:2.4}
.menu2 .mi.on{background:var(--bhov)}
.menu2 .mi.on .sub{color:var(--tx)}
.menu2 .mh{padding:5px 8px 4px;font-size:13px;font-weight:600;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.menu2 .mi .cl{width:14px;margin-right:-1px}
.menu2 .mi .ck{width:12px;flex:none}
.mvg{display:grid;grid-template-columns:250px 288px 230px 288px;column-gap:24px;row-gap:12px;align-items:center}
.mvc{display:flex;flex-direction:column;background:var(--surface);color:var(--tx);border-radius:8px;font:13px/1.3 -apple-system,BlinkMacSystemFont,"SF Pro Text",system-ui,sans-serif;box-shadow:0 0 0 .5px rgba(0,0,0,.12);padding:4px 0}
.mvc .r{flex:none}
.mva{display:flex;flex-direction:column;align-items:center;gap:6px;color:var(--wtx2);font-size:12px;text-align:center}
.mva code{font:11.5px/1.45 ui-monospace,"SF Mono",Menlo,monospace;color:var(--wtx);background:rgba(0,0,0,.05);border-radius:6px;padding:4px 8px;white-space:pre-wrap;word-break:break-word}
.mva svg{width:16px;height:16px;color:var(--wtx2)}
"""

ARROW = '<path d="M5 12h14"></path><path d="m12 5 7 7-7 7"></path>'


def tabs2(glow: str = "") -> str:
    out = []
    for i, t in enumerate(TABS):
        cls = " on" if t["on"] else ""
        cls += " gl" if t["id"] == glow else ""
        out.append(f'<span class="tab2{cls}"><span class="ti">{I[t["icon"]]}</span><span class="nm">{esc(t["nm"])}</span></span>')
        if i == 0:
            out.append('<i class="tsep"></i>')
    out.append(f'<span class="tplus">{I["plus"]}</span>')
    return "".join(out)


def brow_a(colors: dict[str, str] = TWO) -> str:
    line = f'1 ahead of {cloud("f", colors["origin"])}origin'
    return (f'<div class="brow2"><span class="chip2"><span class="ci">{I["branch"]}</span><span class="c2t">'
            f'<span class="c2n">rate-limits</span><span class="c2l">{line}</span></span><span class="cv">{I["chev"]}</span></span>'
            f'<span class="sp"></span><span class="cnt">{I["pull"]}0</span><span class="cnt act">{I["push"]}1</span>'
            f'<i class="vs"></i><span class="ib">{I["fetch"]}</span><span class="ib">{I["newbranch"]}</span></div>')


def hist_top(i: int) -> int:
    """Where history's row i starts in the window."""
    return HEAD_H + 44 + 4 + i * ROW1


def window_a(*, dark: bool, rows: list[Row], lit: dict[str, str], glow: str = "", overlay: str = "") -> str:
    return (f'<div class="win"><div class="wtop"><div class="tabs">{tabs2(glow)}</div>'
            f'<div class="ptop">{bl.panel_header()}</div></div>'
            f'<div class="wbody"><div class="mid">{brow_a()}{history_rows(True, dark, TWO, lit)}</div>'
            f'<div class="rp2"><div class="lw"><div class="list">{"".join(r.html for r in rows)}</div></div></div></div>'
            f'{overlay}</div>')


def tip_at(text: str, left: int, top: int, px: int, py: int) -> str:
    return f'<div class="tip" style="left:{left}px;top:{top}px">{esc(text)}</div>' + bl.POINTER.format(x=px, y=py)


def row_top(rows: list[Row], row_id: str) -> int:
    return HEAD_H + next(r for r in rows if r.id == row_id).y


def board_window() -> Board:
    # 1. Pointing at a row lights every copy it stands for.
    r1 = new_rows("A", extra={"b:main": " hv"})
    y1 = row_top(r1, "b:main")
    main = next(b for b in YOURS if b.name == "main")
    m1 = window_a(dark=False, rows=r1, lit={"main": "lit", "main@upstream": "lit", "main@origin": "lit"},
                  overlay=tip_at(tip(main), MID_W + 18, y1 + 30, MID_W + 110, y1 + 10))
    # 2. Pointing at a cloud lights only that remote's copy, in its color.
    r2 = new_rows("A", cloud_hover=("main", "upstream"))
    y2 = row_top(r2, "b:main")
    m2 = window_a(dark=False, rows=r2, lit={"main@upstream": "litr k-r2"},
                  overlay=tip_at("upstream/main\nmain tracks it, and is 2 behind it\nLast commit Nov 29",
                                 MID_W + 40, y2 + 30, WIN_W - 46, y2 + 9))
    # 3. Pointing at a badge in history tints its row and lights its worktree's tab.
    r3 = new_rows("A", extra={"b:feed-retries": " lk"})
    m3 = window_a(dark=True, rows=r3, lit={"feed-retries": "hvb"}, glow="feed-retries",
                  overlay=tip_at("feed-retries, in step with origin/feed-retries\nIn the worktree feed-retries",
                                 70, hist_top(2) + 30, 120, hist_top(2) + 9))
    # 4. A remote's branch in history tints its row under Only on remotes.
    r4 = new_rows("A", extra={"b:noor/ingest-backpressure": " lk"})
    m4 = window_a(dark=True, rows=r4, lit={"noor/ingest-backpressure@upstream": "hvb"},
                  overlay=tip_at("upstream/noor/ingest-backpressure\nNo branch here tracks it\nLast commit Nov 28",
                                 70, hist_top(3) + 30, 150, hist_top(3) + 9))
    cells = [
        f'<div class="th-l">{bl.cell("Pointing at a row", "every copy it stands for lights up in history", m1)}</div>',
        f'<div class="th-l">{bl.cell("Pointing at one of its clouds", "only that remote’s copy, in its color", m2)}</div>',
        f'<div class="th-d">{bl.cell("Pointing at a badge", "its row tints and its worktree’s tab lights, as in decision 119", m3)}</div>',
        f'<div class="th-d">{bl.cell("Pointing at a remote’s branch", "its row under Only on remotes tints", m4)}</div>',
    ]
    w = 80 + 2 * WIN_W + 48
    h = 34 + 2 * (36 + 12 + WIN_H) + 36 + 40
    body = (f'<div class="board th-l" style="width:{w}px;height:{h}px">'
            f'<div class="cells">{cells[0]}{cells[1]}</div><div class="cells">{cells[2]}{cells[3]}</div></div>')
    return Board("Rb-A-Window.dc.html", "A in the window: what pointing lights up", w, h, page("A in the window", body, w, h))


def mi(label: str, *, cls: str = "", sub: str = "", check: bool | None = None, lead: str = "") -> str:
    ck = "" if check is None else f'<span class="ck">{I["check"] if check else ""}</span>'
    sub_html = f'<span class="sub">{sub}{I["chev"]}</span>' if sub else ""
    return f'<div class="mi {cls}">{ck}{lead}<span>{label}</span>{sub_html}</div>'


SEP = '<div class="msep"></div>'


def menu_cell(rows: list[Row], row_id: str, menu: str, submenu: str, sub_top: int, height: int) -> str:
    y = row_top(rows, row_id)
    ext = 0
    rows_html = "".join(r.html + "" for r in rows)
    panel_html = (f'<div class="panel" style="height:{height}px"><div class="ph">{bl.panel_header()}</div>'
                  f'<div class="lw"><div class="list">{rows_html}</div></div></div>')
    return (f'<div class="mwrap" style="width:{PANEL_W + 540}px;height:{height}px">{panel_html}'
            f'<div class="menu2" style="left:150px;top:{y + 16 + ext}px">{menu}</div>'
            f'<div class="menu2" style="left:{150 + 262 + 2}px;top:{y + 16 + sub_top}px;width:200px">{submenu}</div>'
            + bl.POINTER.format(x=150, y=y + 12) + '</div>')


def board_menus() -> Board:
    b = lambda n: f"<b>{esc(n)}</b>"
    # main: its upstream's remote, with each remote's cloud.
    r1 = new_rows("A", extra={"b:main": " hv"})
    m1 = (f'<div class="mh">main</div>'
          + mi("Check out")
          + mi(f"Merge {b('main')} into {b('rate-limits')}…")
          + mi(f"Rebase {b('rate-limits')} onto {b('main')}…")
          + SEP + mi(f"Reset {b('rate-limits')} to here…") + mi("Revert…")
          + SEP + mi("Create", sub=" ") + mi("Remote", sub=" ")
          + mi("Set upstream", cls="on", sub=f'{cloud("f", "r2")}upstream')
          + mi("Copy", sub=" ")
          + SEP + mi("Rename…") + mi("Delete…", cls="dng"))
    s1 = (mi("origin", check=False, lead=cloud("f", "r1"))
          + mi("upstream", check=True, lead=cloud("f", "r2")))
    # release/2.2: only on remotes, and on two of them, so checking it out asks which.
    r2 = new_rows("A", extra={"b:release/2.2": " hv"})
    m2 = (f'<div class="mh">release/2.2</div>'
          + mi("Check out from", cls="on", sub=" ")
          + mi(f"Merge {b('release/2.2')} into {b('rate-limits')}…")
          + mi(f"Rebase {b('rate-limits')} onto {b('release/2.2')}…")
          + SEP + mi("Create", sub=" ") + mi("Copy", sub=" ")
          + SEP + mi("Delete from origin…", cls="dng", lead=cloud("o", "r1"))
          + mi("Delete from upstream…", cls="dng", lead=cloud("o", "r2")))
    s2 = (mi("origin/release/2.2", lead=cloud("o", "r1"))
          + mi("upstream/release/2.2", lead=cloud("o", "r2")))
    height = 780
    cells = [
        f'<div class="th-l">{bl.cell("A branch’s menu", "Set upstream shows each remote’s cloud", menu_cell(r1, "b:main", m1, s1, 216, height))}</div>',
        f'<div class="th-l">{bl.cell("A branch only on remotes, on two of them", "Check out asks which copy to track", menu_cell(r2, "b:release/2.2", m2, s2, 26, height))}</div>',
    ]
    w = 80 + 2 * (PANEL_W + 540) + 48
    h = 34 + 36 + 12 + height + 40
    body = f'<div class="board th-l" style="width:{w}px;height:{h}px"><div class="cells">{"".join(cells)}</div></div>'
    return Board("Rb-A-Menus.dc.html", "A's menus", w, h, page("A's menus", body, w, h))


def board_moves() -> Board:
    order = [r for r, _ in REMOTES]

    def card(*parts: tuple[str, B | None]) -> str:
        out = []
        for kind, br in parts:
            if kind == "head":
                out.append(head_row(br, minus=br == "Branches").html)  # type: ignore[arg-type]
            else:
                out.append(branch_row(br, "A", colors_for(kind), order, 0, shown=br.name).html)
        return f'<div class="mvc">{"".join(out)}</div>'

    def colors_for(kind: str) -> dict[str, str]:
        return {"origin": "r0", "upstream": "r0"} if kind == "one" else TWO

    def row(kind: str, b: B) -> tuple[str, B]:
        return (kind, b)

    def head(title: str) -> tuple[str, str]:
        return ("head", title)  # type: ignore[return-value]

    arrow = bl.svg(ARROW)
    moves = [
        ("Push a branch for the first time", "The cloud appears, filled, and ↑ goes",
         card(row("b", B("tide-chart-colors", unpushed=2))),
         "git push -u origin tide-chart-colors",
         card(row("b", B("tide-chart-colors", up="origin")))),
        ("Check out a branch only one remote has", "It moves up to Branches and its cloud fills",
         card(head("Only on remotes"), row("b", B("noor/ingest-backpressure", local=False, on=("upstream",))))),
        ("Check out a branch on two remotes", "git can't guess which to track, so the menu asks",
         card(head("Only on remotes"), row("b", B("release/2.2", local=False, on=("origin", "upstream"))))),
        ("Its pull request merges, and the remote deletes it", "The cloud turns dashed, and the branch says merged",
         card(row("b", B("offline-maps", wt="offline-maps", up="origin"))),
         "git fetch --prune",
         card(row("b", B("offline-maps", wt="offline-maps", up="origin", gone=True, merged=True)))),
        ("Delete a merged branch that's still on origin", "It moves down to Only on remotes, and its cloud empties",
         card(head("Branches"), row("b", B("docs-typos", up="origin", merged=True)))),
        ("Point main at the other remote", "The filled cloud is the one it tracks",
         card(row("b", B("main", up="upstream", behind=2, also=("origin",)))),
         "git branch -u origin/main main",
         card(row("b", B("main", up="origin", behind=14, also=("upstream",))))),
        ("Add a second remote", "Gray clouds take colors",
         card(row("one", B("rate-limits", here=True, up="origin", ahead=1)), row("one", B("main", up="origin", behind=2))),
         "git remote add upstream https://github.com/ferncrest/tideline\ngit fetch upstream",
         card(row("b", B("rate-limits", here=True, up="origin", ahead=1)), row("b", B("main", up="origin", behind=2, also=("upstream",))))),
    ]
    # The rows that move between sections show where they land.
    moves[1] = moves[1] + ("git switch noor/ingest-backpressure",
                           card(head("Branches"), row("b", B("noor/ingest-backpressure", up="upstream"))))
    moves[2] = moves[2] + ("Check out from › upstream\ngit switch --track upstream/release/2.2",
                           card(head("Branches"), row("b", B("release/2.2", up="upstream", also=("origin",)))))
    moves[4] = moves[4] + ("git branch -d docs-typos",
                           card(head("Only on remotes"), row("b", B("docs-typos", local=False, on=("origin",), merged=True))))
    heads = ('<span></span><span class="sth">Before</span><span class="sth"></span><span class="sth">After</span>')
    cells = []
    h = 34 + 24 + 12
    for label, sub, before, cmd, after in moves:
        cells.append(f'<div class="stl">{esc(label)}<i>{esc(sub)}</i></div>{before}'
                     f'<div class="mva">{arrow}<code>{esc(cmd)}</code></div>{after}')
        n = max(before.count('class="r ') + before.count('class="sh"'), after.count('class="r ') + after.count('class="sh"'))
        h += max(54, 10 + n * 30) + 12
    w = 80 + 250 + 288 + 230 + 288 + 3 * 24
    h += 40
    body = f'<div class="board th-l" style="width:{w}px;height:{h}px"><div class="mvg">{heads}{"".join(cells)}</div></div>'
    return Board("Rb-A-Moves.dc.html", "What changes a row", w, h, page("What changes a row", body, w, h))


# ---------------------------------------------------------------- a branch in its remote's color

CSS += r"""
.th-l{--sk:#10819e;--skt:#00566e}
.th-d{--sk:#66d9ef;--skt:#66d9ef}
.k-sk{--rc:var(--sk);--rt:var(--skt)}
.nm.b6{font-weight:600}
.bd.mo{box-shadow:inset 0 0 0 1px var(--rc);color:var(--rt)}
.k-sk{--rf:var(--sk)}
.k-r1{--rf:var(--r1t)}
.k-r2{--rf:var(--r2t)}
.k-r3{--rf:var(--r3t)}
.k-r4{--rf:var(--r4t)}
.th-l .bd.mf{background:var(--rf);box-shadow:none;color:#fff;font-weight:700}
.th-d .bd.mf{background:var(--rc);box-shadow:none;color:#272822;font-weight:700}
.bd.mf .cl{color:inherit}
.bd.mn{color:var(--tx)}
.chip2 .ci.rc{color:var(--rc)}

/* The branch here with no upstream, and a detached HEAD: filled, but in no remote's color. */
.k-no{--rc:var(--r0);--rt:var(--tx);--rf:var(--r0t)}

/* Ways to mark the branch here without the check. */
.th-l .nm.hink{color:var(--rf)}
.th-d .nm.hink{color:var(--rc)}
.nm.hink.k-no{color:var(--tx)}
.nm.hpill{flex:0 1 auto;height:20px;line-height:20px;padding:0 7px;margin-left:-3px;border-radius:5px;font-weight:600;text-overflow:ellipsis;-webkit-mask-image:none;mask-image:none}
.th-l .nm.hpill{background:var(--rf);color:#fff}
.th-d .nm.hpill{background:var(--rc);color:#272822}
.n .ri.hicon{width:16px;height:16px;margin-left:-1px;margin-right:5px;border-radius:4px}
.n .ri.hicon svg{width:10px;height:10px;stroke-width:2.7}
.th-l .ri.hicon{background:var(--rf);color:#fff}
.th-d .ri.hicon{background:var(--rc);color:#272822}
.th-l .r.hrow{background:var(--rf);color:#fff}
.th-d .r.hrow{background:var(--rc);color:#272822}
.r.hrow .ri,.r.hrow .ri.rc,.r.hrow .cl,.r.hrow .ab,.r.hrow .mg,.r.hrow .upn{color:inherit}
.hgd{display:grid;grid-template-columns:250px repeat(5,288px);column-gap:24px;row-gap:12px;align-items:start}
.hgd .stl{padding-top:8px}
.hgd .stl i{display:block;font-style:normal;font-weight:400;color:var(--wtx2);margin-top:2px}
.hgd .mini{padding:4px 0}
.hgh{margin:0 0 14px;font-size:15px;font-weight:600;color:var(--wtx)}
.lgd.hlg{grid-template-columns:250px repeat(3,288px)}
"""

# The first remote takes sky, today's color for your branches, so a repository
# with one remote looks as it does now; the second takes gold.
MATCH2 = {"origin": "sk", "upstream": "r2"}
MATCH1 = {"origin": "sk"}
RING = {("sk", False): "#10819e", ("sk", True): "#66d9ef"}
# How the panel marks the branch here, from the ways Rb-Here compares.
HERE_STYLE = "pill"


def one_remote(b: B) -> B:
    """The same branch in a clone with only origin."""
    return B(**{**b.__dict__, "up": "origin" if b.up else None, "also": (),
                "on": ("origin",) if not b.local else ()})


YOURS1 = [one_remote(b) for b in YOURS]
ONLY1 = [one_remote(b) for b in ONLY]


def hist_one() -> list:
    out = []
    for i, (lane, parent, h, subject, badges, faded) in enumerate(HIST):
        new = []
        for kind, name, remote, tracked in badges:
            if kind == "remote" and remote == "origin" and name == "main":
                continue  # with one remote, origin's main is the one upstream's was
            if kind == "remote":
                remote = "origin"
            if kind == "remotes":
                remote = ("origin",)
            new.append((kind, name, remote, tracked))
        out.append((lane, parent, h, subject, new, faded))
    return out


def badge_match(kind: str, name: str, remote, tracked, colors: dict[str, str], yours: list[B], lit: str = "",
                check: bool = False) -> str:
    c = bl.svg(CLOUD)
    by = {b.name: b for b in yours}
    pre = f"{lit} " if lit else ""
    ck = I["check"] if check else ""
    if kind == "here":
        return f'<span class="{pre}bd mf k-{up_k(by[name], colors)}">{ck}<span>{esc(name)}</span></span>'
    if kind == "here2":
        return (f'<span class="{pre}bd mf k-{colors[remote[0]]}">{ck}<span>{esc(name)}</span>'
                f'<span class="cl f">{c}</span></span>')
    if kind == "head":
        return f'<span class="{pre}bd mf k-no">{ck}<span>HEAD</span></span>'
    if kind == "local":
        b = by.get(name)
        if b and b.up:
            return f'<span class="{pre}bd mo k-{colors[b.up]}">{esc(name)}</span>'
        return f'<span class="{pre}bd mn">{esc(name)}</span>'
    if kind == "tag":
        return f'<span class="{pre}bd tg2">{esc(name)}</span>'
    if kind == "remotes":
        clouds = "".join(cloud("f" if i == 0 else "o", colors[r]) for i, r in enumerate(remote))
        return f'<span class="{pre}bd mo k-{colors[remote[0]]}"><span>{esc(name)}</span>{clouds}</span>'
    if kind == "remote":
        return f'<span class="{pre}bd rm"><span>{esc(name)}</span>{cloud("f" if tracked else "o", colors[remote])}</span>'
    raise ValueError(kind)


def window_match(*, dark: bool, colors: dict[str, str], remotes, yours: list[B], only: list[B], hist: list,
                 overlay: str = "") -> str:
    pad = LANE_X0 + 4 * LANE_DX + 2
    hrows = []
    for _lane, _p, h, subject, badges, faded in hist:
        bds = "".join(badge_match(*b, colors, yours) for b in badges)
        hrows.append(f'<div class="hr2{" fd" if faded else ""}" style="padding-left:{pad}px">{bds}'
                     f'<span class="msg">{esc(subject)}</span><span class="hs">{h}</span></div>')
    k = colors["origin"]
    ring = RING.get((k, dark))
    brow = (f'<div class="brow2"><span class="chip2"><span class="ci rc k-{k}">{I["branch"]}</span><span class="c2t">'
            f'<span class="c2n">rate-limits</span><span class="c2l">1 ahead of {cloud("f", k)}origin</span></span>'
            f'<span class="cv">{I["chev"]}</span></span><span class="sp"></span><span class="cnt">{I["pull"]}0</span>'
            f'<span class="cnt act">{I["push"]}1</span><i class="vs"></i><span class="ib">{I["fetch"]}</span>'
            f'<span class="ib">{I["newbranch"]}</span></div>')
    rows = new_rows("M", colors=colors, remotes=remotes, yours=yours, only=only, here_style=HERE_STYLE)
    return (f'<div class="win"><div class="wtop"><div class="tabs">{tabs2()}</div>'
            f'<div class="ptop">{bl.panel_header()}</div></div>'
            f'<div class="wbody"><div class="mid">{brow}<div class="hl">{graph_svg(dark, ring, hist)}{"".join(hrows)}</div></div>'
            f'<div class="rp2"><div class="lw"><div class="list">{"".join(r.html for r in rows)}</div></div></div></div>'
            f'{overlay}</div>')


MATCH_LEGEND = [
    ("Checked out here", ("here", "rate-limits", None, None), ("here", "rate-limits", None, None)),
    ("… with its upstream on the same commit", ("here2", "rate-limits", ("origin",), None), ("here2", "rate-limits", ("origin",), None)),
    ("Another branch, with its upstream on the commit", ("remotes", "feed-retries", ("origin",), None),
     ("remotes", "feed-retries", ("origin",), None)),
    ("… and another remote's branch of that name", ("remotes", "release/2.3", ("upstream", "origin"), None),
     ("remotes", "release/2.3", ("origin",), None)),
    ("A branch apart from its upstream", ("local", "main", None, None), ("local", "main", None, None)),
    ("A branch with no upstream", ("local", "tide-chart-colors", None, None), ("local", "tide-chart-colors", None, None)),
    ("A remote's branch that a branch here tracks", ("remote", "rate-limits", "origin", True), ("remote", "rate-limits", "origin", True)),
    ("A remote's branch that nothing here tracks", ("remote", "noor/ingest-backpressure", "upstream", False),
     ("remote", "noor/ingest-backpressure", "origin", False)),
]


def board_match() -> Board:
    hist1 = hist_one()
    # Where the word origin went: the badge's tooltip.
    t_over = tip_at("origin/rate-limits\nrate-limits tracks it, and is 1 ahead of it\nLast commit Nov 29",
                    70, hist_top(1) + 30, 112, hist_top(1) + 9)
    w2l = window_match(dark=False, colors=MATCH2, remotes=REMOTES, yours=YOURS, only=ONLY, hist=HIST, overlay=t_over)
    w1l = window_match(dark=False, colors=MATCH1, remotes=[("origin", "github.com/ferncrest/tideline")],
                       yours=YOURS1, only=ONLY1, hist=hist1)
    w2d = window_match(dark=True, colors=MATCH2, remotes=REMOTES, yours=YOURS, only=ONLY, hist=HIST)
    w1d = window_match(dark=True, colors=MATCH1, remotes=[("origin", "github.com/ferncrest/tideline")],
                       yours=YOURS1, only=ONLY1, hist=hist1)
    cells = [
        f'<div class="th-l">{bl.cell("Two remotes", "origin sky, upstream gold", w2l)}</div>',
        f'<div class="th-l">{bl.cell("One remote", "everything sky, as today, but the branch here is filled sky", w1l)}</div>',
        f'<div class="th-d">{bl.cell("Two remotes", "dark", w2d)}</div>',
        f'<div class="th-d">{bl.cell("One remote", "dark", w1d)}</div>',
    ]
    heads = ('<span></span><span class="sth">Two remotes</span><span class="sth">One remote</span>'
             '<span class="sth">Two remotes, dark</span>')
    lg = []
    for label, two, one in MATCH_LEGEND:
        lg.append(f'<div class="stl">{esc(label)}</div>')
        for theme, badge_args, colors, yours in (("th-l", two, MATCH2, YOURS), ("th-l", one, MATCH1, YOURS1),
                                                  ("th-d", two, MATCH2, YOURS)):
            lg.append(f'<div class="{theme}"><div class="lgc">{badge_match(*badge_args, colors, yours)}</div></div>')
    w = 80 + 2 * WIN_W + 48
    h = 34 + 2 * (36 + 12 + WIN_H) + 36 + 36 + (24 + 8) + len(MATCH_LEGEND) * (36 + 8) + 40
    body = (f'<div class="board th-l" style="width:{w}px;height:{h}px">'
            f'<div class="cells">{cells[0]}{cells[1]}</div><div class="cells">{cells[2]}{cells[3]}</div>'
            f'<div class="lgd">{heads}{"".join(lg)}</div></div>')
    return Board("Rb-Match.dc.html", "A branch in its remote's color", w, h, page("A branch in its remote's color", body, w, h))


def with_here(yours: list[B], name: str) -> list[B]:
    """The same branches with another one checked out here."""
    return [B(**{**b.__dict__, "here": b.name == name}) for b in yours]


HERE_HEADS = {
    "check": "The check, as now",
    "ink": "The name in its color",
    "pill": "Picked: the name filled, like its badge",
    "icon": "The icon filled",
    "row": "The whole row filled",
}


def board_here() -> Board:
    def branches(yours: list[B], style: str) -> list[Row]:
        rows = new_rows("M", colors=MATCH2, yours=yours, here_style=style)
        return rows[:next(i for i, r in enumerate(rows) if r.id == "h:Only on remotes")]

    main_here = with_here(YOURS, "main")
    none_here = with_here(YOURS, "tide-chart-colors")
    cases = [
        ("rate-limits is here, and tracks origin", "", "th-l", YOURS, None),
        ("The same, dark", "", "th-d", YOURS, None),
        ("main is here, and tracks upstream", "Gold, and origin's main is the outlined cloud after it", "th-l",
         main_here, ("feed-retries", "main", "offline-maps")),
        ("The same, dark", "", "th-d", main_here, ("feed-retries", "main", "offline-maps")),
        ("tide-chart-colors is here, and has no upstream", "No remote, so no color: gray", "th-l",
         none_here, ("station-labels", "storm-digest", "tide-chart-colors")),
    ]
    heads = '<span></span>' + "".join(f'<span class="sth">{esc(HERE_HEADS[st])}</span>' for st in HERE_STYLES)
    cells = []
    grid_h = 24
    for label, sub, theme, yours, names in cases:
        sub_html = f"<i>{esc(sub)}</i>" if sub else ""
        cells.append(f'<div class="stl">{esc(label)}{sub_html}</div>')
        ch = 0
        for st in HERE_STYLES:
            rows = branches(yours, st)
            if names:
                rows = [r for r in rows if r.id in {"b:" + n for n in names}]
            ch = sum(r.h for r in rows) + 8
            cells.append(f'<div class="{theme}"><div class="mini" style="height:{ch}px">{"".join(r.html for r in rows)}</div></div>')
        grid_h += 12 + ch

    hist = [
        ("Checked out here, tracking origin", ("here", "rate-limits", None, None), YOURS),
        ("… with its upstream on the same commit", ("here2", "rate-limits", ("origin",), None), YOURS),
        ("Checked out here, tracking upstream", ("here", "main", None, None), main_here),
        ("Checked out here, with no upstream", ("here", "tide-chart-colors", None, None), none_here),
        ("A detached HEAD", ("head", "HEAD", None, None), YOURS),
    ]
    hheads = ('<span></span><span class="sth">With the check</span><span class="sth">Without</span>'
              '<span class="sth">Without, dark</span>')
    lg = []
    for label, args, yours in hist:
        lg.append(f'<div class="stl">{esc(label)}</div>')
        for theme, check in (("th-l", True), ("th-l", False), ("th-d", False)):
            lg.append(f'<div class="{theme}"><div class="lgc">{badge_match(*args, MATCH2, yours, check=check)}</div></div>')
    lg_h = 21 + 14 + 24 + len(hist) * (36 + 8)
    w = 80 + 250 + 5 * PANEL_W + 5 * 24
    h = 34 + 21 + 14 + grid_h + 36 + lg_h + 40
    body = (f'<div class="board th-l" style="width:{w}px;height:{h}px">'
            f'<div><div class="hgh">The panel</div><div class="hgd">{heads}{"".join(cells)}</div></div>'
            f'<div><div class="hgh">History</div><div class="lgd hlg">{hheads}{"".join(lg)}</div></div></div>')
    return Board("Rb-Here.dc.html", "The branch here, without a check", w, h,
                 page("The branch here, without a check", body, w, h))


# ---------------------------------------------------------------- notes

TODAY_IN, TODAY_ALL = in_view(TODAY)
A_IN, A_ALL = in_view(NEW["A"])


def all_boards() -> list[list[Board]]:
    return [
        [board_today()] + [board_option(o) for o in OPTIONS],
        [board_states(), board_colors()],
        [board_history(), board_jj()],
        [board_window(), board_menus()],
        [board_moves()],
        [board_match(), board_here()],
    ]


TITLES = [
    "One row for each branch",
    "State by state, and colors for remotes",
    "History, and jj's bookmarks",
    "A in the window",
    "What changes a row",
    "A branch in its remote's color",
]

INTROS = [
    "Today the refs panel lists a branch once under Branches and again under each remote that has it, and decision 119's tint is "
    "what ties the copies together. These boards give each branch one row, whether it's here, on a remote or both. The left icon "
    "says the local side, as decision 119 already does: green for the branch checked out here, a worktree's icon or lock, sky for "
    "the rest of yours, and a dashed icon where there's no branch here at all. The marks at the right say the remote side, and "
    "the four options differ only in how. The story is Priya's fork of tideline, with origin as her fork and upstream as "
    "ferncrest's, which is where a remote's color starts to matter. Every row has a tooltip.",
    "Each state a row can be in, as today draws it and as each option does. Then how a remote gets its color.",
    "The same marks in history's badges, and the panel again in a jj repository, where branches are bookmarks.",
    "A, picked on 5 December to take further. With one row standing for a branch and its remote copies, pointing at things is "
    "how you see which copy is which: a row lights every copy it stands for in history, a cloud lights only its remote's copy, "
    "and a badge in history tints its row, as decision 119 already has a row light its worktree's tab. Then the menus, where "
    "one row standing for several copies has to say which one a command acts on.",
    "Each thing you might do to a branch, with the row before and after. Whether these read right without being explained is "
    "the test of the marks: a cloud appears when you push, fills when you start tracking, turns dashed when the remote deletes "
    "it, and empties when only the remote is left.",
    "Your idea from 5 December: a branch takes the color of the remote its upstream is on, filled when it's checked out here "
    "and outlined when it isn't, so the icon, the badge and the cloud all match, and a remote's branch drops its | origin. "
    "The first remote takes sky, today's color for your branches, so a repository with one remote looks as it does now except "
    "that the branch here is filled sky where it was green. The second takes gold, since blue and yellow stay apart for the "
    "common red-green color blindness and blue and violet don't. Green no longer means here. The second board drops the "
    "check: in history the fill already says here, and in the panel the branch here has its name filled like its badge.",
]

PICK = (
    "What I'd do: A, with the list in two sections. "
    "1. Branches lists every branch you have, pushed or not, and Only on remotes lists the ones you don't, which collapses like "
    "any section. In a repository whose upstream has thousands of branches, yours stay at the top. "
    "2. After a branch's counts, a cloud for each remote that has it, in that remote's color, the upstream's first. The cloud is "
    "filled when your branch tracks it, outlined when the remote has a branch of that name that nothing here tracks, and "
    "dashed when the upstream it tracked is gone. No cloud means no remote has it. "
    "3. Colors only from the second remote on. With one remote every cloud is gray, as history's is today. "
    "4. History's clouds take the same colors, and nothing else there changes. "
    "Why A: it's the cloud history already puts on a badge (decisions 23 and 35), so one rule covers both places, and filled "
    "and outlined map one to one onto jj's tracked and untracked remote bookmarks. "
    "Picked on 5 December to take further: its window, menus and what changes a row are in the last two rows."
)

NOTES = {
    "Rb-Here.dc.html":
        "Five ways to say which branch is checked out, now that its icon takes its remote's color like every other "
        "branch's. The name filled like its badge was picked on 5 December, and the board before this one uses it. It's the mark history already "
        "uses, so the panel and history say here the same way; the clouds after it keep their colors; and it stays clear "
        "of a row's hover and selection. Filling the whole row is the loudest, but it turns the clouds white, so main loses "
        "both its gold and its sky, and it reads as a selected row. The filled icon is too small to find at a glance, and "
        "the name in its color drops to plain bold when the branch has no upstream. In history the check goes too: only "
        "the branch here is filled, and the ring marks its commit. A detached HEAD is filled gray, as a branch here with "
        "no upstream is, and its label says HEAD.",
    "Rb-Match.dc.html":
        "Color means one thing everywhere: the remote. main is gold in the panel and in history because it tracks upstream, and "
        "rate-limits is filled sky because it's here and tracks origin. What this costs: green stops meaning here, so the "
        "branch here, the ring around its commit, the branch row's icon and decision 119's green tint all take its remote's "
        "color, and here is said by the fill and the ring alone: the branch here is the one filled badge in history and the one "
        "filled name in the panel, with no check in either (the next board compares the ways). A branch with no upstream has "
        "no color, so it's ink on gray, and filled gray when it's here. And a remote's branch keeps only its cloud: the word "
        "origin goes, and the tooltip, the panel and pointing at it name the remote. It comes back only when two remotes share "
        "a color, once there are more remotes than colors or someone picks the same one twice. Sky for the first remote was "
        "settled on 5 December.",
    "Rb-A-Window.dc.html":
        "Four moments in the default window. Pointing at main lights all three of its copies in history: the branch here, "
        "upstream's, which it tracks, and origin's, which nothing tracks. Pointing at one of its clouds lights only that remote's "
        "copy, ringed in the remote's color, which is the one place the color carries over from the panel to history. Going the "
        "other way, pointing at a badge tints its row and lights its worktree's tab, as decision 119 does from the panel, and a "
        "remote's branch tints its row under Only on remotes. Each waits about 150 milliseconds, as decision 119's link does, so "
        "running the pointer down a list doesn't flash the other.",
    "Rb-A-Menus.dc.html":
        "Set upstream already lists the remotes once a repository has two (decision 66); here each has its cloud, and the value "
        "beside it shows the one chosen. A row for a branch only on remotes can stand for two copies, so a command that needs one "
        "asks: Check out from › names each remote, and delete has a row for each. git does the same thing: git switch release/2.2 "
        "refuses when two remotes have it, unless checkout.defaultRemote says which. Merge and Rebase act on the commit, so when "
        "both copies are on one commit they need no choice; when they've parted, they'd ask too.",
    "Rb-A-Moves.dc.html":
        "Every change keeps the row in place unless the branch stops being yours or starts being yours, which moves it between "
        "Branches and Only on remotes. Deleting docs-typos here leaves origin's copy, which is easy to forget today, since the "
        "remote row was always there under origin anyway. Adding a second remote is the one change that recolors every row, "
        "which is why the clouds wait for it.",
    "Rb-Today.dc.html":
        f"Decision 119's panel with this fork's branches. A branch that's pushed is two rows: main is three, since origin has a main "
        f"as well. {TODAY_IN} of the {TODAY_ALL} branch rows are in view, and which remote main tracks only shows when you point "
        "at it and the tint lights its row under upstream.",
    "Rb-A.dc.html":
        f"One cloud for each remote that has the branch, in that remote's color: violet for origin, gold for upstream. Filled "
        f"means your branch tracks it, outlined means the remote has a branch of that name that nothing here tracks, and a dashed "
        f"cloud is an upstream that's gone. The tooltip names them. {A_IN} of the {A_ALL} rows are in view, so everything is. "
        "It's history's cloud, so it costs nothing new to learn, and the counts sit right before the cloud they count against.",
    "Rb-B.dc.html":
        "The three icons: a branch, a branch with its upstream's cloud in its corner, and a cloud alone for a branch that's only "
        "on a remote. It leaves the most room for names, but it can only say one remote, so main's copy on origin is only in the "
        "tooltip, and a 10-point cloud's color is hard to read next to a worktree's icon or the lock.",
    "Rb-C.dc.html":
        "A column for each remote, headed by its cloud. A filled dot is the upstream, a ring is a branch of that name that nothing "
        "here tracks, and a dashed ring an upstream that's gone. It's the easiest to scan down: the empty spaces under origin are "
        "what isn't pushed. But it's a table in a list, the columns cost every row 18 points, and with one remote it's one column "
        "of dots that says less than a cloud.",
    "Rb-D.dc.html":
        "The remote's name as a tag: filled for the upstream, outlined for one that nothing here tracks, struck through when it's "
        "gone. It's the plainest for someone new, since it says origin in words. But with one remote, every pushed branch "
        "says origin, and two tags take 90 points from the name.",
    "Rb-States.dc.html":
        "Today draws a branch that's on two remotes as three rows in three places, and nothing in the local row says which remote "
        "it tracks. Each option gets it into one row. B is the only one that can't show main's copy on origin, and C the only "
        "one that shows where something is missing.",
    "Rb-Colors.dc.html":
        "One remote stays gray, because there's nothing to tell apart and a hue would only be one more color. From two, each "
        "remote takes a color in the order the panel lists them, and its menu can change it. The palette leaves out the green of "
        "the branch here, the sky of your branches, pink for conflicts and deleting, and the agents' orange. Every color clears 3 "
        "to 1 against the panel, which an icon needs, and violet and gold differ in lightness as well as hue, so they're told "
        "apart without color vision. The graph's lanes use these hues too, which is why only the small cloud takes the color.",
    "Rb-History.dc.html":
        "The same clouds in history, filled when a branch here tracks that remote's branch and outlined when nothing does. A "
        "remote's branch keeps its remote's name in words after the cloud, so color is never the only way to tell origin from "
        "upstream. The branch checked out here gets its cloud on a tail of its own, since a colored cloud on the green fill "
        "reads badly. The line under the branch's name in the title row (decision 133) takes the cloud too. A local branch whose "
        "upstream is elsewhere still has no cloud: in history a cloud means that copy is on this commit. Notice the fourth lane: "
        "it's violet, like origin's cloud. Coloring only the cloud keeps that from reading as a link, which is what decision 23 "
        "found when whole badges were colored.",
    "Rb-Jj.dc.html":
        "In jj, a bookmark's remote copies are tracked or untracked, which is exactly filled and outlined. Two states git doesn't "
        "have: a conflicted bookmark, in red with the word conflict, and one deleted here that the next push deletes from its "
        "remote, struck through with its cloud still filled. A bookmark is never checked out, so the green icon goes to the one "
        "this workspace is built on, and a worktree's icon to one another workspace is built on. jj's docs say a fetch deletes a "
        "tracked bookmark whose remote copy was deleted, unless it moved here, so the dashed cloud should rarely show. jj isn't "
        "installed on this Mac, so none of that was tried.",
}


# ---------------------------------------------------------------- the canvas

def layout(rows: list[list[Board]]) -> tuple[dict, dict]:
    boards: dict[str, dict] = {}
    notes: dict[str, dict] = {}
    y = 0
    for index, row_boards in enumerate(rows):
        width = sum(b.w for b in row_boards) + 80 * (len(row_boards) - 1)
        notes[f"t{PREFIX}{index}"] = {"x": 0, "y": y - 520, "text": TITLES[index], "kind": "title1", "maxW": max(width, 2000), "page": PAGE_ID}
        notes[f"n{PREFIX}{index}"] = {"x": 0, "y": y - 340, "w": 1000, "text": INTROS[index], "page": PAGE_ID}
        if index == 0:
            notes[f"n{PREFIX}Pick"] = {"x": width + 80, "y": y, "w": 640, "text": PICK, "page": PAGE_ID, "fill": "green"}
        x = 0
        tallest = 0
        for b in row_boards:
            entry = {"x": x, "y": y, "w": b.w, "h": b.h, "page": PAGE_ID, "title": b.title}
            if b.interactive:
                entry["is_interactive"] = True
            boards[b.file] = entry
            notes["n" + re.sub(r"[^A-Za-z0-9]", "", b.file.removesuffix(".dc.html"))] = {
                "x": x, "y": y + b.h + 40, "w": min(b.w, 720), "text": NOTES[b.file], "page": PAGE_ID,
            }
            x += b.w + 80
            tallest = max(tallest, b.h)
        y += tallest + 40 + 300 + 640
    return boards, notes


@click.command()
@click.option("--out", "out", type=click.Path(file_okay=False, path_type=Path), required=True, help="The folder that holds project/.")
@click.option("--canvas", "canvas", type=click.Path(dir_okay=False, exists=True, path_type=Path), help="A canvas.json to add the page to.")
def main(out: Path, canvas: Path | None) -> None:
    """Write the boards, and optionally merge them into a canvas.json."""
    rows = all_boards()
    project = out / "project"
    project.mkdir(parents=True, exist_ok=True)
    for b in (b for r in rows for b in r):
        (project / b.file).write_text(b.html)
        click.echo(f"{b.file}  {b.w}×{b.h}  {len(b.html) // 1024} KB")
    click.echo(f"Branch rows in view: today {TODAY_IN} of {TODAY_ALL}, A {A_IN} of {A_ALL}")
    for k, name, _sub, light, dark in PALETTE:
        click.echo(f"{name}: {contrast(light, '#ffffff'):.2f} on white, {contrast(dark, '#222222'):.2f} on #222")
    if canvas:
        data = json.loads(canvas.read_text())
        boards, notes = layout(rows)
        clashes = sorted(k for k in notes if k in data["notes"] and data["notes"][k].get("page") != PAGE_ID)
        clashes += sorted(k for k in boards if k in data["boards"] and data["boards"][k].get("page") != PAGE_ID)
        if clashes:
            raise click.ClickException(f"Ids already used on other pages: {', '.join(clashes)}")
        stale = sorted(k for k, v in data["boards"].items() if v.get("page") == PAGE_ID and k not in boards)
        data["boards"] = {k: v for k, v in data["boards"].items() if v.get("page") != PAGE_ID}
        data["notes"] = {k: v for k, v in data["notes"].items() if v.get("page") != PAGE_ID}
        data["boards"].update(boards)
        data["notes"].update(notes)
        data["order"] = [f for f in data["order"] if f in data["boards"]] + [f for f in boards if f not in data["order"]]
        if not any(p["id"] == PAGE_ID for p in data["pages"]):
            data["pages"].append({"id": PAGE_ID, "name": PAGE_NAME})
        canvas.write_text(json.dumps(data, ensure_ascii=False, indent=2))
        click.echo(f"Merged {len(boards)} boards and {len(notes)} notes into {canvas}")
        for name in stale:
            click.echo(f"No longer drawn, remove from the canvas: project/{name}")


if __name__ == "__main__":
    main()
