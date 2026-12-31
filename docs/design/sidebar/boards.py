# /// script
# requires-python = ">=3.11"
# dependencies = ["click>=8.1"]
# ///
"""Draws a second pass at the sidebar for Roga's design canvas, under the
boards its "Sidebar at scale" page already has.

Today's sidebar, three ways to arrange it, the recommended one in the whole
window, every row it can show, how it holds up with more and with less, and
one to click through.

    uv run docs/design/sidebar/boards.py --out /path/to/root --canvas /path/to/root/project/canvas.json

Every sidebar is 312 points wide and every row has its real height, so the
heights in the notes can be checked against the drawings. The window around
the sidebar comes from the Message box boards.
"""

from __future__ import annotations

import importlib.util
import json
import re
import sys
from dataclasses import dataclass, field, replace
from pathlib import Path

import click

HERE = Path(__file__).resolve().parent
sys.dont_write_bytecode = True


def _load(name: str, path: Path):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    sys.modules[name] = module
    spec.loader.exec_module(module)
    return module


mb = _load("message_box_boards", HERE.parent / "message-box" / "boards.py")
ch, wk = mb.ch, mb.wk
esc, icon, Board = wk.esc, wk.icon, wk.Board

PAGE_ID = "sidebar"
OWN = re.compile(r"^(Sb-|tSb|nSb)")
W, H = wk.W, wk.H
SIDE = 312           # the sidebar's width when nobody has dragged it
NARROW = 256         # the narrowest it goes
STRIP = 44           # the traffic lights' row
FOOT = 41            # Settings at the foot, with its line

# ---------------------------------------------------------------- styles

CSS = r"""
.zcol{position:relative;flex:none}
.zcrop{display:flex;padding:1px;border-radius:13px;background:var(--line)}
.zs{width:312px;flex:none;display:flex;flex-direction:column;min-height:0;position:relative;overflow:hidden;background:var(--side);border-right:1px solid var(--line);white-space:nowrap}
.zcrop>.zs{border-right:0;border-radius:12px}
.ztop{height:44px;flex:none;display:flex;align-items:center;gap:2px;padding:0 8px 0 17px}
.ztop .lights{margin-right:9px}
.w .zib{width:28px;height:28px;border-radius:8px}
.w .zib.hv{background:var(--hov);color:var(--tx)}
.zstop{flex:none;display:flex;flex-direction:column;gap:2px;padding:2px 8px 8px;border-bottom:1px solid var(--line)}
.w .zrow{display:flex;align-items:center;gap:8px;height:28px;width:100%;padding:0 10px;border-radius:8px;flex:none}
.zrow>svg.i{color:var(--tx2)}
.zH{height:30px;flex:none;display:flex;align-items:center;padding:0 0 0 10px;font-weight:600}
.zlist{flex:1;min-height:0;overflow:hidden;position:relative;display:flex;flex-direction:column;gap:2px;padding:0 8px 8px}
.zin{flex:none;display:flex;flex-direction:column;gap:2px}
.zag{flex:none;position:relative;display:flex;flex-direction:column;gap:2px;padding:0 8px 12px;overflow:hidden}
.zmore{position:absolute;left:0;right:0;bottom:0;height:34px;background:linear-gradient(to bottom,transparent,var(--side));pointer-events:none}
.zstick{position:absolute;left:8px;right:8px;top:0;z-index:3;background:var(--side)}

.w .zh{display:flex;align-items:center;gap:3px;height:26px;width:100%;flex:none;padding:0 4px 0 10px;border-radius:8px;font-size:11px;font-weight:600;letter-spacing:.01em;color:var(--tx2)}
.w .zh.zgap{margin-top:8px}
.w .zh.hv{background:var(--hov)}
.zh svg.i{color:var(--tx2)}
.zh .zt{height:26px}
.zsum{display:flex;align-items:center;gap:5px;padding-right:9px;font-size:12px;font-weight:400;font-variant-numeric:tabular-nums;color:var(--tx2)}
.zsum>span{margin-right:5px}.zsum>span:last-child{margin-right:0}
.w .zg{height:28px;width:100%;flex:none;display:flex;align-items:center;gap:12px;padding:0 10px;font-size:12px;font-weight:500;color:var(--tx2)}
.zg::before,.zg::after{content:"";flex:1;height:1px;background:var(--line)}

.w .zr{position:relative;display:flex;flex-direction:column;align-items:stretch;height:28px;width:100%;flex:none;padding:0 4px 0 10px;border-radius:8px}
.w .zr.two{height:46px}
.w .zr.sel{background:var(--rsel)}
.w .zr.hv{background:var(--hov)}
.w .zr.wt{padding-left:30px}
.z1{display:flex;align-items:center;height:28px;flex:none;min-width:0}
.zn{flex:0 1 auto;min-width:0;overflow:hidden;padding-right:12px;margin-right:-6px;-webkit-mask-image:linear-gradient(90deg,#000 calc(100% - 12px),transparent);mask-image:linear-gradient(90deg,#000 calc(100% - 12px),transparent)}
.zr.repo .zn{font-weight:500}
.zx{color:var(--tx3)}
.zn.zq{font-size:12px;color:var(--tx2)}
.zd{flex:0 1000 auto;min-width:0;overflow:hidden;margin-left:6px;padding-right:12px;margin-right:-6px;font-size:12px;color:var(--tx2);-webkit-mask-image:linear-gradient(90deg,#000 calc(100% - 12px),transparent);mask-image:linear-gradient(90deg,#000 calc(100% - 12px),transparent)}
.zcb{width:16px;height:16px;flex:none;display:grid;place-items:center;border-radius:5px}
svg.i.zcv{color:var(--tx3)}
.z2{display:flex;align-items:center;gap:5px;height:16px;flex:none;min-width:0;margin-top:-3px;padding-right:6px;font-size:12px;line-height:16px;color:var(--tx2)}
.w .z2.warn{color:var(--warn)}.w .z2.red{color:var(--del)}
.z2 .fade{flex:1 1 0}
.ztm{flex:none;margin-left:auto;padding-left:8px;font-size:12px;font-variant-numeric:tabular-nums;color:var(--tx2)}
.zt{flex:none;display:flex;align-items:center;gap:6px;height:28px;padding-left:6px}
.zt>svg.i.s{color:var(--tx3)}
.zc{display:flex;align-items:center;gap:3px;font-size:12px;font-variant-numeric:tabular-nums;color:var(--cnt)}
.zc.red{color:var(--del)}
.zm{width:24px;height:24px;flex:none;display:grid;place-items:center}
.zdots{width:24px;height:24px;border-radius:7px;display:grid;place-items:center;color:var(--tx2);background:var(--hov)}
.zcn{position:absolute;left:14px;top:-2px;bottom:0;width:9px;border-left:1px solid var(--wl);pointer-events:none}
.zcn.last{bottom:auto;height:16.5px;border-bottom:1px solid var(--wl);border-bottom-left-radius:6px}

.w .zr.za{padding-right:10px}
.zlead{width:14px;height:14px;flex:none;display:grid;place-items:center;margin-right:6px}
svg.i.zseen{color:var(--tx3)}
.zr.za .zd{flex:none;padding-right:0;margin-right:0;-webkit-mask-image:none;mask-image:none}
.zr.za .z2{padding-left:20px;padding-right:0}

.zchips{flex:none;display:flex;align-items:center;gap:2px;height:30px;padding:0 8px 6px}
.w .zchip{display:flex;align-items:center;gap:6px;height:24px;padding:0 8px;border-radius:7px;font-size:12px;flex:none}
.w .zchip.on{background:var(--rsel)}
.zfil{flex:none;display:flex;align-items:center;gap:7px;height:28px;margin:0 8px 6px;padding:0 9px;border-radius:8px;background:var(--bg);box-shadow:inset 0 0 0 1px var(--dedge);color:var(--tx2)}
.zfil.on{box-shadow:inset 0 0 0 1.5px var(--act)}
.zfil>span{color:var(--tx)}
.zfil>.zcar{width:1.5px;height:15px;margin-left:-6px;border-radius:1px;background:var(--tx)}
.zfil input{flex:1;min-width:0;height:24px;border:0;outline:0;padding:0;background:none;font:inherit;color:var(--tx)}
.zquiet{padding:6px 10px;font-size:12px;color:var(--tx2)}
.zf{flex:none;display:flex;align-items:center;gap:8px;padding:6px 8px;border-top:1px solid var(--line)}
.w .zfb{display:flex;align-items:center;gap:8px;height:28px;padding:0 10px;border-radius:8px}
.zfb>svg.i{color:var(--tx2)}
.w .zup{height:28px;margin-left:auto;padding:0 10px;border-radius:8px;font-weight:500;color:var(--act)}
.ztip{position:absolute;z-index:6;padding:3px 8px;border-radius:6px;background:var(--tx);color:var(--bg);font-size:11.5px;line-height:15px}

.zs.old .zrow{height:32px}
.zs.old .zH{height:34px;font-size:14px}
.zs.old .zlist{padding-top:6px}
.zs.new .zlist{padding-top:4px}
.w .zs.old .zr{height:32px}.w .zs.old .zr.two{height:52px}
.zs.old .z1,.zs.old .zt{height:32px}
.zs.old .zr.two .z1,.zs.old .zr.two .zt{height:30px}
.zs.old .zr.repo .zn{font-weight:400}
.zs.old .zd,.zs.old .zc,.zs.old .ztm,.zs.old .zn.zq{font-size:13px}
.zs.old .z2{height:18px;margin-top:-2px;font-size:13px;line-height:18px}
.zs.old svg.i.zcv{color:var(--tx2)}
.zs.old .zcn.last{height:18.5px}

.zno{position:absolute;z-index:5;width:20px;height:20px;border-radius:10px;background:#1f1f1e;color:#fff;font:600 11px/20px -apple-system,BlinkMacSystemFont,system-ui,sans-serif;text-align:center;box-shadow:0 0 0 2px #deded9}
.zfind{flex:none;display:flex;flex-direction:column;gap:16px;padding-top:28px}
.zfind div{display:flex;gap:11px;line-height:1.45}
.zfind .zno{position:static;flex:none;box-shadow:none}
.zst{display:grid;grid-template-columns:270px 312px 312px;column-gap:24px;row-gap:10px;align-items:center}
.zst .zhd{font-weight:500;opacity:.78}
.zlab{font-weight:500}.zlab i{display:block;font-style:normal;font-weight:400;opacity:.78}
.zstrip{position:relative;width:312px;display:flex;flex-direction:column;gap:2px;padding:6px 8px;border-radius:10px;background:var(--side);box-shadow:0 0 0 1px var(--line);white-space:nowrap}
.zstrip.bare{padding:0}

.zlive .zr,.zlive .zh,.zlive .zg,.zlive .zchip,.zlive .zib,.zlive .zfb,.zlive .zrow,.zlive .zcb{cursor:pointer}
.w .zlive .zr:hover,.w .zlive .zh:hover,.w .zlive .zrow:hover,.w .zlive .zfb:hover,.w .zlive .zchip:hover,.w .zlive .zib:hover{background:var(--hov)}
.w .zlive .zr.sel:hover,.w .zlive .zchip.on:hover,.w .zlive .zib.on:hover{background:var(--rsel)}
.zlive .zcb:hover{background:var(--hov)}
.zlive .zdots{display:none}
.zlive .zr.menu:hover .zm>*{display:none}
.zlive .zr.menu:hover .zm>.zdots{display:grid}
.zlive .zhc.dn{visibility:hidden}.zlive .zh:hover .zhc.dn{visibility:visible}
.zlive .zlist{overflow-y:auto;scrollbar-width:none}
.zlive .zlist .zh{position:sticky;top:0;z-index:2;background:var(--side)}
.w .zlive .zlist .zh:hover{background:var(--side)}
.zlive .zag{max-height:50%;overflow-y:auto;scrollbar-width:none}
.zlive .mk rect{animation:zwin 1.8s ease-in-out infinite}
.zlive .mk .p2{animation-delay:.45s}.zlive .mk .p4{animation-delay:.9s}.zlive .mk .p3{animation-delay:1.35s}
@keyframes zwin{0%,100%{opacity:.3}40%{opacity:1}}
@media (prefers-reduced-motion:reduce){.zlive .mk rect{animation:none}}
.zpane{flex:1;min-height:0;display:flex;flex-direction:column;gap:18px;padding:16px 18px;background:var(--bg)}
.zsay{display:flex;align-items:center;gap:8px;min-height:20px;color:var(--tx2)}
.zpane .bars i{height:9px}
.zctl{flex:none;width:340px;display:flex;flex-direction:column;gap:16px;font-size:12.5px;color:#5c5c58}
.zgrp{display:flex;align-items:center;gap:10px}
.zgrp>span{width:50px;flex:none}
.zseg{display:flex;gap:2px;padding:2px;border-radius:8px;background:#cfcfca}
.zsg{height:26px;padding:0 11px;border:0;border-radius:6px;background:none;font:inherit;color:#4a4a46;cursor:pointer}
.zsg.on{background:#fff;color:#1f1f1e;font-weight:500;box-shadow:0 0 0 1px rgba(0,0,0,.08)}
.zctl p{margin:0;line-height:1.45}
.zlog{display:flex;flex-direction:column;gap:6px;margin:0;padding:0;list-style:none}
.zlog li{line-height:1.35;color:#3c3c3a}
.zlog li i{font-style:normal;color:#8a8a85;margin-right:6px;font-variant-numeric:tabular-nums}
.zlog li.new{color:#1f1f1e;font-weight:500}
"""

# ---------------------------------------------------------------- what's in the list


@dataclass
class Agent:
    kind: str                # work, wait, done, or seen once you're looking at what it finished
    who: str                 # claude or codex
    words: str
    ago: str = ""


@dataclass
class Tree:
    """A worktree: a repository's own, with the ones linked to it, or one of those."""
    name: str
    detail: str = ""         # the branch, beside a repository's name
    count: int = 0           # uncommitted files, or files in conflict
    conflicts: bool = False
    lock: bool = False
    other: bool = False      # commits go out as someone else
    agent: Agent | None = None
    says: tuple[str, str] | None = None     # Roga's own second line, and its tone
    linked: list["Tree"] = field(default_factory=list)
    open: bool = True


Groups = list[tuple[str, list[Tree]]]


@dataclass(frozen=True)
class Look:
    """One way to draw the sidebar."""
    old: bool = False        # today's sizes, labels and type
    top: bool = False        # Add Repositories and Settings in rows at the top
    agents: bool = False     # the Agents section
    chips: bool = False      # chips that count agents
    lines: bool = True       # the tree says what agents are doing

    @property
    def row(self) -> int:
        return 32 if self.old else 28

    @property
    def two(self) -> int:
        return 52 if self.old else 46

    @property
    def label(self) -> int:
        return 28 if self.old else 26


TODAY = Look(old=True, top=True)
A = Look(top=True)
B = Look(agents=True, lines=False)
C = Look(chips=True)


def tideline() -> list[Tree]:
    return [
        Tree("feed-retries", count=mb.N, agent=Agent("work", "claude", "Run the feed tests", "3 min")),
        Tree("offline-maps", count=1, agent=Agent("wait", "claude", "Approval required: Download the home region's tiles", "2 min")),
        Tree("rate-limits", count=2, agent=Agent("work", "codex", "Run the rate limit tests", "6 min")),
        Tree("storm-digest", agent=Agent("done", "claude", "The morning digest is done and its tests pass")),
    ]


def chartkit() -> list[Tree]:
    return [
        Tree("agent/axis-labels-3f9a2c", agent=Agent("done", "codex", "Axis labels no longer overlap at narrow widths")),
        Tree("agent/legend-wrap-b81e07", count=2),
    ]


def ios() -> Tree:
    return Tree("tideline-ios", open=False, linked=[Tree("noor/widget-refresh-7c2e41", count=3), Tree("noor/watch-face", lock=True)])


HOMELAB = dict(count=2, conflicts=True, says=("Rebasing main · 2 conflicts", "red"))


def data() -> Groups:
    """The list every board draws: the canvas's tideline, with what's around it."""
    return [
        ("ferncrest", [Tree("chartkit", linked=chartkit()), Tree("tideline", linked=tideline()), ios(), Tree("tideline-web", detail="release/2.3", count=1)]),
        ("oakhollow", [Tree("dotfiles"), Tree("field-notes", count=1), Tree("homelab", **HOMELAB)]),
    ]


def more_data(agents: bool) -> Groups:
    """Twenty-five repositories, and with `agents` four more of them at work."""
    a = (lambda *bits: Agent(*bits)) if agents else (lambda *bits: None)
    quiet = lambda *names: [Tree(n) for n in names]
    fern = quiet("chart-tiles", "depth-sounder", "harbor-api", "mooring", "pilot-book", "tide-tables-importer", "wavewatch") + [
        Tree("anchorage", count=2, agent=a("work", "claude", "Editing HarborMap.swift", "9 min")),
        Tree("buoy-feed", agent=a("wait", "codex", "Approval required: npm publish", "1 min")),
        Tree("lighthouse", agent=a("done", "claude", "The beam's sweep matches the chart, and the tests pass")),
        Tree("chartkit", linked=chartkit()), Tree("tideline", linked=tideline()), ios(), Tree("tideline-web", detail="release/2.3", count=1),
    ]
    oak = quiet("bookshelf", "dotfiles", "recipes", "trail-maps", "woodshop") + [
        Tree("field-notes", count=1), Tree("homelab", **HOMELAB),
        Tree("garden-log", agent=a("work", "codex", "Reading beds.yaml", "1 min")),
    ]
    by_name = lambda trees: sorted(trees, key=lambda t: t.name)
    return [("ferncrest", by_name(fern)), ("oakhollow", by_name(oak)), ("Other", quiet("brightwater/tide-tables", "kelpforest/charts", "scratch"))]


def every(groups: Groups):
    """Each worktree with the name of the repository it's linked to, or "" for a repository's own."""
    for _, repos in groups:
        for r in repos:
            yield r, ""
            for k in r.linked:
                yield k, r.name


URGENT = {"wait": 0, "done": 1, "seen": 1, "work": 2}


def with_agents(groups: Groups) -> list[tuple[Tree, str]]:
    """What Agents lists: waiting, then finished, then working, and in each the one that's been at it longest first."""
    minutes = lambda a: int(a.ago.split()[0]) if a.ago else 0
    return sorted(((t, repo) for t, repo in every(groups) if t.agent), key=lambda p: (URGENT[p[0].agent.kind], -minutes(p[0].agent)))


def most_urgent(trees: list[Tree]) -> str:
    kinds = [t.agent.kind for t in trees if t.agent and t.agent.kind != "seen"]
    return min(kinds, key=URGENT.get) if kinds else ""


def narrowed(groups: Groups, keep) -> Groups:
    """The list with only what `keep` lets through, and the repositories those are in."""
    out: Groups = []
    for label, repos in groups:
        kept = []
        for r in repos:
            kids = [k for k in r.linked if keep(k, r)]
            if keep(r, r) or kids:
                kept.append(replace(r, linked=kids, open=True))
        if kept:
            out.append((label, kept))
    return out


def without_agents(groups: Groups) -> Groups:
    return [(label, [replace(r, agent=None, linked=[replace(k, agent=None) for k in r.linked]) for r in repos]) for label, repos in groups]


# ---------------------------------------------------------------- rows

HASH = re.compile(r"^(.*?)(-(?=[0-9a-f]*\d)(?=[0-9a-f]*[a-f])[0-9a-f]{6,8})$")
MARK = {k: wk.mark(k) for k in ("work", "wait", "done")}
DOTS = f'<span class="zdots">{icon("ellipsis")}</span>'
LIGHTS = '<span class="lights"><i style="background:#ff5f57"></i><i style="background:#febc2e"></i><i style="background:#28c840"></i></span>'


def split(name: str) -> tuple[str, str, str]:
    """A name as its prefix, the part you read, and the hash an agent's tool put on its end.

    The prefix is everything up to the last slash. The hash is a last part of
    six to eight hex characters with both a digit and a letter in it, so a
    word like decade and a number like 123456 are left alone."""
    pre, core, suf = "", name, ""
    if "/" in core:
        cut = core.rindex("/") + 1
        pre, core = core[:cut], core[cut:]
    if m := HASH.match(core):
        core, suf = m.group(1), m.group(2)
    return pre, core, suf


def named(name: str, dim: bool = True) -> str:
    if not dim:
        return esc(name)
    quiet = lambda s: f'<span class="zx">{esc(s)}</span>' if s else ""
    pre, core, suf = split(name)
    return quiet(pre) + esc(core) + quiet(suf)


def zib(name: str, label: str, cls: str = "") -> str:
    return f'<button class="ib zib {cls}" type="button" aria-label="{esc(label)}">{icon(name)}</button>'


def agent_line(a: Agent, time: bool = True) -> str:
    ago = f'<span class="ztm">{a.ago}</span>' if time and a.ago else ""
    return f'<span class="z2{" warn" if a.kind == "wait" else ""}">{icon(a.who, "s")}<span class="fade">{esc(a.words)}</span>{ago}</span>'


def second(look: Look, t: Tree) -> str:
    """A row's second line, most urgent first: an agent that waits, a worktree
    stopped partway, then an agent at work or finished."""
    a = t.agent if look.lines and t.agent and t.agent.kind != "seen" else None
    if a and a.kind == "wait":
        return agent_line(a)
    if t.says:
        return f'<span class="z2 {t.says[1]}"><span class="fade">{esc(t.says[0])}</span></span>'
    return agent_line(a) if a else ""


def tail(t: Tree, mark: str) -> str:
    bits = (icon("user", "s") if t.other else "") + (icon("lock", "s") if t.lock else "")
    if t.count:
        bits += f'<span class="zc{" red" if t.conflicts else ""}">{icon("triangle-alert", "s") if t.conflicts else ""}{t.count}</span>'
    return f'<span class="zt">{bits}<span class="zm">{mark}</span></span>'


def tree_row(look: Look, t: Tree, kind: str, sel: str = "", hover: str = "", last: bool = False) -> tuple[str, int]:
    l2 = second(look, t)
    cls = f"zr {kind}" + (" two" if l2 else "") + (" sel" if t.name == sel else "") + (" hv" if t.name == hover else "")
    chev = f'<span class="zcb">{icon("chevron-down" if t.open else "chevron-right", "xs zcv")}</span>' if t.linked else ""
    detail = f'<span class="zd">{esc(t.detail)}</span>' if t.detail else ""
    line = f'<span class="zcn{" last" if last else ""}"></span>' if kind == "wt" else ""
    mark = DOTS if t.name == hover else MARK.get(t.agent.kind, "") if t.agent else ""
    row = (f'<button class="{cls}" type="button">{line}<span class="z1"><span class="zn">{named(t.name, not look.old)}</span>{chev}{detail}'
           f'<span class="sp"></span>{tail(t, mark)}</span>{l2}</button>')
    return row, look.two if l2 else look.row


def hidden_row(look: Look, r: Tree) -> tuple[str, int]:
    n = len(r.linked)
    words = f"{n} worktree{'' if n == 1 else 's'}"
    row = (f'<button class="zr wt" type="button"><span class="zcn last"></span><span class="z1"><span class="zn zq">{words}</span>'
           f'<span class="sp"></span><span class="zt"><span class="zm">{MARK.get(most_urgent(r.linked), "")}</span></span></span></button>')
    return row, look.row


def label_row(look: Look, text: str, gap: bool = False, shut: bool = False, hover: bool = False, mark: str = "", tail_: str = "") -> str:
    if look.old:
        return f'<div class="zg">{esc(text)}</div>'
    chev = icon("chevron-right", "xs zhc") if shut else icon("chevron-down", "xs zhc") if hover else ""
    end = tail_ or (f'<span class="zt"><span class="zm">{mark}</span></span>' if mark else "")
    return (f'<button class="zh{" zgap" if gap else ""}{" hv" if hover else ""}" type="button"><span>{esc(text)}</span>{chev}'
            f'<span class="sp"></span>{end}</button>')


def agent_row(t: Tree, repo: str, sel: str = "", hover: str = "") -> str:
    a = t.agent
    lead = icon("check", "s zseen") if a.kind == "seen" else MARK[a.kind]
    detail = repo or t.detail
    cls = "zr za two" + (" sel" if t.name == sel else "") + (" hv" if t.name == hover else "")
    return (f'<button class="{cls}" type="button"><span class="z1"><span class="zlead">{lead}</span><span class="zn">{named(t.name)}</span>'
            + (f'<span class="zd">{esc(detail)}</span>' if detail else "")
            + '<span class="sp"></span>' + (f'<span class="ztm">{a.ago}</span>' if a.ago else "") + f"</span>{agent_line(a, time=False)}</button>")


@dataclass
class Rows:
    """Rows one under another, two points apart, and where each starts."""
    html: list[str] = field(default_factory=list)
    y: int = 0
    at: dict[str, int] = field(default_factory=dict)

    def add(self, key: str, markup: str, height: int, above: int = 0) -> None:
        self.y += (2 if self.html else 0) + above
        self.at[key] = self.y
        self.html.append(markup)
        self.y += height


def tree(look: Look, groups: Groups, sel: str = "", hover: str = "", shut: tuple = (), grouped: bool = True) -> Rows:
    rows = Rows()
    if not grouped:
        if not look.old:
            rows.add("Repositories", label_row(look, "Repositories"), look.label)
        groups = [("", sorted((r for _, repos in groups for r in repos), key=lambda r: r.name))]
    for label, repos in groups:
        if label:
            closed = label in shut
            mark = MARK.get(most_urgent([t for t, _ in every([(label, repos)])]), "") if closed else ""
            rows.add(label, label_row(look, label, gap=bool(rows.html), shut=closed, hover=label == hover, mark=mark), look.label,
                     above=8 if rows.html and not look.old else 0)
            if closed:
                continue
        for r in repos:
            rows.add(r.name, *tree_row(look, r, "repo", sel, hover))
            if r.open:
                for k in r.linked:
                    rows.add(k.name, *tree_row(look, k, "wt", sel, hover, last=k is r.linked[-1]))
            elif r.linked:
                rows.add(r.name + "/hidden", *hidden_row(look, r))
    return rows


def counted(groups: Groups) -> dict[str, int]:
    n = {"wait": 0, "done": 0, "work": 0}
    for t, _ in with_agents(groups):
        if t.agent.kind in n:
            n[t.agent.kind] += 1
    return n


def agents_section(groups: Groups, sel: str = "", hover: str = "", shut: bool = False, cap: int = 0) -> Rows:
    rows = Rows()
    found = with_agents(groups)
    if not found:
        return rows
    n = counted(groups)
    summary = ""
    if shut:
        bits = (MARK["wait"] + f'<span class="warn">{n["wait"]}</span>' if n["wait"] else "") + (MARK["done"] + f'<span>{n["done"]}</span>' if n["done"] else "")
        summary = f'<span class="zsum">{bits or MARK["work"]}</span>'
    rows.add("Agents", label_row(B, "Agents", shut=shut, hover=hover == "Agents", tail_=summary), 26)
    if not shut:
        for t, repo in found:
            rows.add("agent:" + t.name, agent_row(t, repo, sel, hover), 46)
    rows.y += 12
    if cap and rows.y > cap:
        rows.html.append('<span class="zmore"></span>')
        rows.y = cap
    return rows


def chips(groups: Groups, on: str = "") -> str:
    word = {"wait": "waiting", "done": "finished", "work": "working"}
    n = counted(groups)
    return '<div class="zchips">' + "".join(
        f'<button class="zchip{" on" if k == on else ""}" type="button">{MARK[k]}<span class="{"warn" if k == "wait" else ""}">{n[k]} {word[k]}</span></button>'
        for k in n if n[k]) + "</div>"


def top_rows() -> str:
    return (f'<div class="zstop"><button class="zrow" type="button">{icon("plus")}Add Repositories</button>'
            f'<button class="zrow" type="button">{icon("settings")}Settings</button></div>')


def top_height(look: Look) -> int:
    """Add Repositories and Settings, their padding and the line under them."""
    return 2 * look.row + 13


def head_row() -> str:
    return '<div class="zH">Repositories<span class="sp"></span>' + zib("sliders-horizontal", "Group and Sort") + "</div>"


def strip(tools: bool, filtering: bool = False, hover: str = "") -> str:
    buttons = ""
    if tools:
        buttons = (zib("search", "Filter", ("on" if filtering else "") + (" hv" if hover == "Filter" else "")) + zib("sliders-horizontal", "Group and Sort")
                   + zib("plus", "Add Repositories"))
    return f'<div class="ztop">{LIGHTS}{zib("panel-left", "Hide the Sidebar")}<span class="sp"></span>{buttons}</div>'


def filter_field(text: str) -> str:
    return f'<div class="zfil on">{icon("search", "s")}<span>{esc(text)}</span><span class="zcar"></span></div>'


def foot(update: str = "") -> str:
    new = f'<button class="zup" type="button">{esc(update)}</button>' if update else ""
    return f'<div class="zf"><button class="zfb" type="button">{icon("settings")}Settings</button>{new}</div>'


def sidebar(look: Look, groups: Groups, sel: str = "", *, hover: str = "", shut: tuple = (), agents_shut: bool = False,
            filtering: str | None = None, chip: str = "", grouped: bool = True, scroll: int = 0, stick: str = "",
            cap: int = 0, width: int = SIDE, solo: bool = True) -> tuple[str, dict[str, int]]:
    """A sidebar, and how far down it each row starts."""
    at: dict[str, int] = {}
    out = [strip(not look.top, filtering is not None)]
    y = STRIP
    if look.top:
        out.append(top_rows())
        at["top"] = y + 2
        y += top_height(look)
    if filtering is not None:
        out.append(filter_field(filtering))
        y += 34
    if look.chips:
        out.append(chips(groups, chip))
        y += 30
    if look.agents:
        sec = agents_section(groups, sel, hover, agents_shut, cap)
        if sec.html:
            style = f' style="max-height:{cap}px"' if cap else ""
            out.append(f'<div class="zag"{style}>{"".join(sec.html)}</div>')
            at |= {k: y + v for k, v in sec.at.items()}
            y += sec.y
    rows = tree(look, groups, sel, hover, shut, grouped)
    head = ""
    if look.top:
        head = head_row()
        y += (6 if look.old else 4) + (34 if look.old else 30) + 2
    at |= {k: y + v - scroll for k, v in rows.at.items()}
    at["end"] = y + rows.y + (0 if look.top else 8 + FOOT)
    pinned = f'<div class="zstick">{label_row(look, stick)}</div>' if stick else ""
    margin = f' style="margin-top:-{scroll}px"' if scroll else ""
    out.append(f'<div class="zlist">{head}<div class="zin"{margin}>{"".join(rows.html)}</div>{pinned}</div>')
    if not look.top:
        out.append(foot())
    cls = "zs" + (" old" if look.old else " new" if look.top else "")
    style = f' style="width:{width}px"' if width != SIDE else ""
    side = f'<div class="{cls}"{style}>{"".join(out)}</div>'
    if solo:
        side = f'<div class="zcrop" style="height:{H + 2}px">{side}</div>'
    return side, at


# ---------------------------------------------------------------- boards


def plain(file: str, title: str, body: str, w: int, h: int, note: str, dark: bool | None = None, script: str | None = None, window: bool = False) -> Board:
    """A board. `dark` is None when it sets its own themes, as a sheet with a light and a dark column does."""
    if script is None:
        script = wk.PLAIN_SCRIPT if not dark else wk.PLAIN_SCRIPT.replace("this.props.dark ?", "(this.props.dark ?? true) ?")
    css = (ch.CSS + mb.CSS if window else "") + CSS
    return Board(file, title, w, h, wk.page(title, body, w, h, script, css, dark=dark), interactive="setState" in script, note=note)


def caption(text: str, sub: str = "") -> str:
    return f'<div class="cap" style="height:18px;line-height:18px">{esc(text)}' + (f"<i> · {esc(sub)}</i>" if sub else "") + "</div>"


def column(title: str, sub: str, side: str, dark: bool = False, extra: str = "", width: int = SIDE) -> str:
    return f'<div class="zcol" style="width:{width + 2}px">{caption(title, sub)}<div class="w{" dk" if dark else ""}">{side}</div>{extra}</div>'


SHEET_H = 34 + 28 + H + 2 + 40


def sheet(columns: list[str], width: int, more: str = "") -> tuple[str, int, int]:
    w = 80 + width + 40 * (len(columns) - 1 + (1 if more else 0))
    return f'<div class="sheet" style="width:{w}px;height:{SHEET_H}px;display:flex;gap:40px;align-items:flex-start">{"".join(columns)}{more}</div>', w, SHEET_H


def heights() -> dict[str, int]:
    """How much of the window each arrangement needs for the list every board draws."""
    return {name: sidebar(look, data(), "feed-retries")[1]["end"] for name, look in (("today", TODAY), ("a", A), ("b", B), ("c", C))}


FINDINGS = [
    ("top", -10, f"Add Repositories and Settings hold the first {top_height(TODAY)} points under the title strip, the best spot in the sidebar, for two things used rarely."),
    ("ferncrest", -10, "An organization's name is centered between two lines, away from the left edge every other name starts on, and it scrolls off with its first rows."),
    ("tideline", -10, "A repository and its worktrees have the same size and weight. A 20-point indent is all that tells them apart."),
    ("agent/axis-labels-3f9a2c", -10, "In a name an agent's tool made, the prefix and the hash get the same ink as the part you read."),
    ("feed-retries", 304, "What an agent is doing is set as large as the name over it, so a row with an agent weighs twice what a quiet one does. When one starts, its row grows by 20 points and pushes the rest down."),
    ("offline-maps", 304, "What needs you is wherever its repository falls. Here the approval that's waiting is six rows down, between two agents that are only working. In a longer list it's off screen."),
]


def board_today() -> Board:
    side, at = sidebar(TODAY, data(), "feed-retries")
    marks = "".join(f'<span class="zno" style="left:{x}px;top:{28 + 1 + at[key] + (TODAY.row if key != "top" else 32) // 2 - 10}px">{i}</span>'
                    for i, (key, x, _) in enumerate(FINDINGS, 1))
    found = '<div class="zfind" style="width:400px">' + "".join(f'<div><span class="zno">{i}</span><span>{esc(text)}</span></div>' for i, (_, _, text) in enumerate(FINDINGS, 1)) + "</div>"
    body, w, h = sheet([column("Today", "light", side, extra=marks), column("Today", "dark", side, dark=True)], 2 * (SIDE + 2) + 400, found)
    return plain("Sb-Today.dc.html", "Today", body, w, h,
                 f"Today's sidebar with this list. It takes {heights()['today']} of the window's 900 points. The numbers mark what this pass goes after.")


def two_up(file: str, title: str, look: Look, note: str, pick: bool = False, **kw) -> Board:
    side, _ = sidebar(look, data(), "feed-retries", **kw)
    body, w, h = sheet([column(title, "light", side), column(title, "dark", side, dark=True)], 2 * (SIDE + 2))
    return plain(file, title + (" (the one I'd pick)" if pick else ""), body, w, h, note)


def row_directions() -> list[Board]:
    n = heights()
    return [
        two_up("Sb-A.dc.html", "A · The same list, redrawn", A,
               "Everything stays where decision 53 put it. Rows are 28 points, macOS's medium sidebar size, down from 32. Repositories are medium weight and worktrees regular. "
               "An organization's label sits on the left edge. The second line drops to 12 points, and a name's prefix and hash are dimmed. "
               f"The list takes {n['a']} points where today's takes {n['today']}, and this much could ship on its own."),
        two_up("Sb-B.dc.html", "B · Agents first", B,
               "Every worktree with an agent is listed at the top, whichever repository it's in: waiting, then finished, then working. Each says what it's doing on its second line, "
               "so the tree goes back to one line a row and stops changing height when an agent starts. Filter, Group and Sort and Add Repositories become buttons in the title strip, "
               f"organizations become the sidebar's sections, and Settings moves to the foot. It takes {n['b']} points. An agent's row in Agents is {B.two + 2} points, "
               f"where its second line is {TODAY.two - TODAY.row} today.", pick=True),
        two_up("Sb-C.dc.html", "C · Chips that filter", C,
               "B's strip and foot, with the tree keeping its second lines. A row of chips counts what's waiting, finished and working in every repository, and clicking one narrows the list to those rows. "
               f"It takes {n['c']} points and repeats nothing, but what a waiting agent wants is still a click or a scroll away."),
    ]


def window_board(file: str, title: str, note: str, dark: bool = False) -> Board:
    side, _ = sidebar(B, data(), "feed-retries", solo=False)
    inner = (side + f'<div class="main">{mb.title_row()}<div style="flex:1;min-height:0;display:flex">{mb.graph(agent="work")}'
             f'<div class="pane bl">{mb.pane("a", "rest")}</div></div></div>')
    body = f'<div class="w {{{{theme}}}}"><div class="win" style="width:{W}px;height:{H}px">{inner}</div></div>'
    return plain(file, title, body, W, H, note, dark=dark, window=True)


def row_window() -> list[Board]:
    return [
        window_board("Sb-B-Window.dc.html", "B in the whole window",
                     "B at 1440 by 900, with feed-retries selected. The title row and history already say what agents are doing in tideline. "
                     "The sidebar is the one place the window shows the other repositories, so its first rows are about all of them."),
        window_board("Sb-B-Window-Dark.dc.html", "B in the whole window, dark", "The same in dark.", dark=True),
    ]


def states() -> list[tuple[str, str, list[tuple[str, int]], bool]]:
    """What a row says in each state: a label, a line under it, the rows, and whether they have the list's padding."""
    t = {x.name: x for x, _ in every(data())}
    ag = lambda tree_, repo, **kw: (agent_row(tree_, repo, **kw), 46)
    row = lambda tree_, kind="wt", **kw: tree_row(B, tree_, kind, **kw)
    seen = replace(t["storm-digest"], agent=replace(t["storm-digest"].agent, kind="seen"))
    own = Tree("tideline-web", detail="release/2.3", agent=Agent("work", "codex", "Run the end-to-end tests", "4 min"))
    long = Tree("noor/harbor-entrance-soundings-4be81c", agent=Agent("work", "claude", "Draw the soundings under the channel markers", "14 min"))
    first = replace(t["feed-retries"], agent=Agent("work", "claude", "Reading ingest.ts"))
    fold = ios()
    fold.linked[0].agent = Agent("work", "claude", "Run the widget tests", "5 min")
    tip = '<span class="ztip" style="left:218px;top:40px">Filter</span>'
    return [
        ("Working", "The agent's latest step and, from a minute on, how long it's been at it", [ag(t["feed-retries"], "tideline")], True),
        ("In its first minute", "No time yet", [ag(first, "tideline")], True),
        ("Approval required", "Amber, and first in the section", [ag(t["offline-maps"], "tideline")], True),
        ("Finished, not seen yet", "The first line of its reply, under a blue dot", [ag(t["storm-digest"], "tideline")], True),
        ("Finished, and you're looking at it", "The row stays, with a check, until you select another", [ag(seen, "tideline", sel="storm-digest")], True),
        ("In a repository's own worktree", "The repository's name, then its branch", [ag(own, "")], True),
        ("A name an agent's tool made", "The prefix and the hash are gray, and nothing is cut", [ag(t["agent/axis-labels-3f9a2c"], "chartkit")], True),
        ("Too long for the row", "The name fades, and the repository and the time keep their room", [ag(long, "tideline-ios")], True),
        ("Agents, folded", "What's waiting and what's finished, counted", [(agents_section(data(), shut=True).html[0], 26)], True),
        ("A repository", "Medium weight, with its branch in gray when that isn't the default", [row(t["tideline-web"], "repo")], True),
        ("Its worktrees", "Regular weight, on a line from the repository",
         [row(replace(t["tideline"], linked=t["tideline"].linked[:2]), "repo"), row(t["feed-retries"]), row(t["offline-maps"], last=True)], True),
        ("Folded", "One row for what's hidden, with the most urgent of its marks", [row(fold, "repo"), hidden_row(B, fold)], True),
        ("Selected, and under the pointer", "Soft gray. The menu's button covers the mark, and the count stays where it is",
         [row(t["feed-retries"], sel="feed-retries"), row(t["rate-limits"], hover="rate-limits", last=True)], True),
        ("Stopped on conflicts", "Roga's own line stays in the tree, in red", [row(t["homelab"], "repo")], True),
        ("Locked, and committing as someone else", "Gray marks before the count",
         [row(Tree("noor/watch-face", lock=True)), row(Tree("agent/legend-wrap-b81e07", count=2, other=True), last=True)], True),
        ("An organization's label", "Open, under the pointer, and folded with the mark of what it hides",
         [(label_row(B, "ferncrest"), 26), (label_row(B, "ferncrest", hover=True), 26), (label_row(B, "oakhollow", shut=True, mark=MARK["wait"]), 26)], True),
        ("The strip's buttons", "Filter, Group and Sort, and Add Repositories, each with a tooltip", [(strip(True, hover="Filter") + tip, 68)], False),
        ("Filtering", "The field opens under the strip, and Escape closes it", [(strip(True, filtering=True) + filter_field("tide"), 78)], False),
        ("Settings, and a new version", "At the foot. The version is orange because a click installs it", [(foot("Update to 26.12.4"), 41)], False),
    ]


def board_states() -> Board:
    cells = ['<span class="zhd">State</span><span class="zhd">Light</span><span class="zhd">Dark</span>']
    total = 18
    for label, sub, rows, padded in states():
        inner = "".join(r for r, _ in rows)
        tall = sum(h for _, h in rows) + 2 * (len(rows) - 1) + (12 if padded else 0)
        box = f'<div class="zstrip{"" if padded else " bare"}" style="height:{tall}px">{inner}</div>'
        cells.append(f'<div class="zlab" style="min-height:56px">{esc(label)}<i>{esc(sub)}</i></div><div class="w">{box}</div><div class="w dk">{box}</div>')
        total += 10 + max(tall, 56)
    w, h = 80 + 270 + 24 + 312 + 24 + 312, 34 + total + 40
    body = f'<div class="sheet" style="width:{w}px;height:{h}px"><div class="zst">{"".join(cells)}</div></div>'
    return plain("Sb-States.dc.html", "Every row in B", body, w, h,
                 "The Agents section's rows first, then the tree's, then the strip and the foot. A finished agent keeps its row while you're looking at its worktree. "
                 "While the pointer is over the sidebar, Agents keeps its rows and their order, so nothing moves out from under a click. A folded organization shows its chevron all the time. "
                 "Today it looks like an open one until the pointer is over it, which decision 53 listed as a cost.")


def row_edges() -> list[Board]:
    big = more_data(agents=True)
    calm = more_data(agents=False)
    half = (H - STRIP - FOOT) // 2
    many, _ = sidebar(B, big, "feed-retries", cap=half)
    offset = tree(B, calm, "feed-retries").at["tide-tables-importer"] - B.label      # the label's foot on a row's top
    scrolled, _ = sidebar(B, calm, "feed-retries", scroll=offset, stick="ferncrest")
    narrow, _ = sidebar(B, data(), "feed-retries", width=NARROW)
    scale, w, h = sheet([column("Nine agents", "the section scrolls", many), column("25 repositories", "scrolled", scrolled),
                         column("256 points", "the narrowest", narrow, width=NARROW)], 2 * (SIDE + 2) + NARROW + 2)
    folded, _ = sidebar(B, data(), "feed-retries", agents_shut=True)
    none, _ = sidebar(B, without_agents(data()), "feed-retries")
    tide = lambda t, r: "tide" in t.name or "tide" in r.name
    found, _ = sidebar(B, narrowed(more_data(agents=False), tide), "feed-retries", filtering="tide")
    flat, _ = sidebar(B, data(), "feed-retries", grouped=False)
    quiet, w2, h2 = sheet([column("Agents, folded", "", folded), column("No agents", "", none), column("Filtering", "", found), column("Not grouped", "", flat)], 4 * (SIDE + 2))
    return [
        plain("Sb-Scale.dc.html", "With more", scale, w, h,
              "Agents takes up to half the sidebar and then scrolls on its own, so nine agents can't push the repositories out. An organization's label stays at the top of the list while its rows pass under it. "
              "At 256 points, names fade, and the repository, the time and the count keep their room."),
        plain("Sb-Quiet.dc.html", "With less", quiet, w2, h2,
              "Folded, Agents is one row that counts what's waiting and what's finished. With no agent anywhere the section isn't there and the list starts at the first organization. "
              "The filter narrows both lists by repository and worktree name. With grouping off, the list's label is Repositories."),
    ]


# ---------------------------------------------------------------- try it


def IF(name: str, inner: str, shown: bool = False) -> str:
    return f'<sc-if value="{{{{{name}}}}}" hint-placeholder-val="{{{{{"true" if shown else "false"}}}}}">{inner}</sc-if>'


def FOR(name: str, var: str, inner: str, n: int = 3) -> str:
    return f'<sc-for list="{{{{{name}}}}}" as="{var}" hint-placeholder-count="{n}">{inner}</sc-for>'


def marks(v: str) -> str:
    return IF(f"{v}.mw", MARK["work"]) + IF(f"{v}.mt", MARK["wait"]) + IF(f"{v}.md", MARK["done"])


def slug(name: str) -> str:
    return re.sub(r"[^a-z0-9]+", "-", name.lower()).strip("-")


EVENTS = [
    ["feed-retries", "work", "claude", "Editing ingest.ts"],
    ["offline-maps", "work", "claude", "Download the home region's tiles"],
    ["noor-widget-refresh-7c2e41", "work", "claude", "Run the widget tests"],
    ["rate-limits", "wait", "codex", "Approval required: git push"],
    ["agent-legend-wrap-b81e07", "work", "codex", "Reading Legend.tsx"],
    ["feed-retries", "done", "claude", "A feed gives up after five tries, and the tests pass"],
    ["agent-axis-labels-3f9a2c", "quit", "codex", ""],
    ["offline-maps", "done", "claude", "The home region's tiles are bundled for offline use"],
    ["rate-limits", "work", "codex", "git push"],
    ["agent-legend-wrap-b81e07", "work", "codex", "Editing Legend.tsx"],
    ["noor-widget-refresh-7c2e41", "wait", "claude", "Approval required: xcodebuild test"],
    ["rate-limits", "done", "codex", "Each plan has its own burst size, pushed to origin"],
    ["storm-digest", "quit", "claude", ""],
    ["agent-legend-wrap-b81e07", "done", "codex", "The legend wraps onto two lines under 320 points"],
    ["noor-widget-refresh-7c2e41", "work", "claude", "xcodebuild test"],
    ["feed-retries", "quit", "claude", ""],
    ["field-notes", "work", "claude", "Reading 2026-12.md"],
    ["noor-widget-refresh-7c2e41", "done", "claude", "The widget refreshes on the hour, and its tests pass"],
    ["offline-maps", "quit", "claude", ""],
    ["field-notes", "done", "claude", "Sorted December's notes by project"],
    ["rate-limits", "quit", "codex", ""],
    ["agent-legend-wrap-b81e07", "quit", "codex", ""],
    ["noor-widget-refresh-7c2e41", "quit", "claude", ""],
    ["field-notes", "quit", "claude", ""],
    ["feed-retries", "work", "claude", "Run the feed tests"],
    ["offline-maps", "wait", "claude", "Approval required: Download the home region's tiles"],
    ["rate-limits", "work", "codex", "Run the rate limit tests"],
    ["storm-digest", "done", "claude", "The morning digest is done and its tests pass"],
    ["agent-axis-labels-3f9a2c", "done", "codex", "Axis labels no longer overlap at narrow widths"],
]

TRY_JS = r"""
const GROUPS = __GROUPS__;
const INITIAL = __INITIAL__;
const EVENTS = __EVENTS__;
const TICK_MS = 2600;
const HASH = /^(.*?)(-(?=[0-9a-f]*\d)(?=[0-9a-f]*[a-f])[0-9a-f]{6,8})$/;
const RANK = { wait: 0, done: 1, work: 2 };
const WORD = { wait: 'waiting', done: 'finished', work: 'working' };
const NAME = { claude: 'Claude Code', codex: 'Codex' };

// A name as its prefix, the part you read, and the hash an agent's tool added.
function parts(name, dim) {
  let pre = '', core = name, suf = '';
  if (dim) {
    const i = core.lastIndexOf('/');
    if (i >= 0) { pre = core.slice(0, i + 1); core = core.slice(i + 1); }
    const m = HASH.exec(core);
    if (m) { core = m[1]; suf = m[2]; }
  }
  return { pre, core, suf };
}

// Every worktree by id, with the repository it belongs to.
const TREES = {};
for (const g of GROUPS) for (const r of g.repos) {
  TREES[r.id] = { t: r, repo: r, main: true };
  for (const k of r.wts) TREES[k.id] = { t: k, repo: r, main: false };
}

const startAgents = () => {
  const out = {};
  for (const id in INITIAL) {
    const [phase, who, line, since] = INITIAL[id];
    out[id] = { phase, who, line, since, seen: false };
  }
  return out;
};

const START = { now: 0, step: 0, sel: 'feed-retries', held: null, shut: {}, open: {}, agentsShut: false, filtering: false, filter: '', chip: '', log: [] };

class Component extends DCLogic {
  constructor(props) {
    super(props);
    this.state = Object.assign({ layout: 'b', dark: false, running: true, agents: startAgents() }, START);
    this.timer = null;
  }
  componentDidMount() { this.timer = setInterval(() => { if (this.state.running) this.advance(); }, TICK_MS); }
  componentWillUnmount() { clearInterval(this.timer); }

  advance() {
    const s = this.state;
    const [id, phase, who, line] = EVENTS[s.step % EVENTS.length];
    const now = s.now + 1;
    const agents = Object.assign({}, s.agents);
    const before = agents[id];
    if (phase === 'quit') { if (s.held && before) agents[id] = Object.assign({}, before, { gone: true }); else delete agents[id]; }
    else agents[id] = { phase, who, line, since: before && before.phase === phase ? before.since : now, seen: phase === 'done' && id === s.sel };
    const said = phase === 'work' ? NAME[who] + ': ' + line : phase === 'wait' ? NAME[who] + ' asks. ' + line : phase === 'done' ? NAME[who] + ' finished: ' + line : NAME[who] + ' quit';
    this.setState({ now, step: s.step + 1, agents, log: [{ t: now, text: TREES[id].t.n + ' · ' + said }].concat(s.log).slice(0, 6) });
  }

  // Selecting a worktree is what marks its finished agent as seen. Its row in
  // Agents stays until something else is selected.
  select(id) {
    const s = this.state;
    const agents = Object.assign({}, s.agents);
    const old = agents[s.sel];
    if (s.sel !== id && old && old.phase === 'done' && old.seen) { if (s.held) agents[s.sel] = Object.assign({}, old, { gone: true }); else delete agents[s.sel]; }
    if (agents[id] && agents[id].phase === 'done') agents[id] = Object.assign({}, agents[id], { seen: true });
    this.setState({ sel: id, agents });
  }

  mark(id) {
    const a = this.state.agents[id];
    return a && !a.gone && !(a.phase === 'done' && a.seen) ? a.phase : '';
  }

  // While the pointer is over the sidebar, Agents keeps its rows and their
  // order, so nothing moves out from under a click. It catches up on leaving.
  agentIds() {
    const s = this.state;
    if (s.held) return s.held.filter((id) => s.agents[id]);
    const ids = Object.keys(s.agents).filter((id) => !s.agents[id].gone);
    ids.sort((a, b) => RANK[s.agents[a].phase] - RANK[s.agents[b].phase] || s.agents[a].since - s.agents[b].since || (a < b ? -1 : 1));
    return ids;
  }
  enter() { if (!this.state.held) this.setState({ held: this.agentIds() }); }
  leave() {
    const agents = {};
    for (const id in this.state.agents) if (!this.state.agents[id].gone) agents[id] = this.state.agents[id];
    this.setState({ held: null, agents });
  }

  urgent(ids) {
    let best = '';
    for (const id of ids) { const m = this.mark(id); if (m && (best === '' || RANK[m] < RANK[best])) best = m; }
    return best;
  }

  isOpen(t) { const o = this.state.open[t.id]; return o === undefined ? t.open : o; }

  since(a) {
    const mins = this.state.now - a.since;
    return a.phase === 'done' || mins < 1 ? '' : mins + ' min';
  }

  row(t, kind, last) {
    const s = this.state;
    const a = s.agents[t.id];
    const m = this.mark(t.id);
    const p = parts(t.n, s.layout !== 't');
    const lines = s.layout !== 'b';
    let l2 = '', words = '', who = '', time = '';
    if (lines && m === 'wait') l2 = 'z2 warn';
    else if (t.says) { l2 = 'z2 ' + t.says[1]; words = t.says[0]; }
    else if (lines && m) l2 = 'z2';
    if (l2 && !words) { words = a.line; who = a.who; time = this.since(a); }
    const open = this.isOpen(t);
    return {
      head: false, row: true,
      cls: 'zr menu ' + kind + (l2 ? ' two' : '') + (t.id === s.sel ? ' sel' : ''),
      nameCls: 'zn', pre: p.pre, core: p.core, suf: p.suf,
      chevDown: t.wts.length > 0 && open, chevRight: t.wts.length > 0 && !open,
      toggle: (e) => { e.stopPropagation(); this.setState({ open: Object.assign({}, s.open, { [t.id]: !open }) }); },
      hasDetail: !!t.detail, detail: t.detail,
      tree: kind === 'wt', treeCls: 'zcn' + (last ? ' last' : ''),
      lock: !!t.lock, hasCount: t.count > 0, count: String(t.count), cntCls: 'zc' + (t.conf ? ' red' : ''), conf: !!t.conf,
      mw: m === 'work', mt: m === 'wait', md: m === 'done',
      two: !!l2, l2, claude: who === 'claude', codex: who === 'codex', words, hasTime: !!time, time,
      pick: () => this.select(t.id),
    };
  }

  hidden(r, kids, more) {
    const s = this.state;
    const m = this.urgent(kids.map((k) => k.id));
    const n = kids.length;
    return {
      head: false, row: true, cls: 'zr wt', nameCls: 'zn zq', pre: '', suf: '',
      core: n + (more ? ' more' : '') + (n === 1 ? ' worktree' : ' worktrees'),
      chevDown: false, chevRight: false, hasDetail: false, detail: '', tree: true, treeCls: 'zcn last',
      lock: false, hasCount: false, count: '', cntCls: 'zc', conf: false,
      mw: m === 'work', mt: m === 'wait', md: m === 'done', two: false, l2: '', claude: false, codex: false, words: '', hasTime: false, time: '',
      toggle: () => {}, pick: () => this.setState({ open: Object.assign({}, s.open, { [r.id]: true }) }),
    };
  }

  treeRows() {
    const s = this.state, out = [];
    const q = s.filter.trim().toLowerCase();
    const chip = s.layout === 'c' ? s.chip : '';
    const narrowing = !!q || !!chip;
    const keep = (t, r) => (!q || t.n.toLowerCase().includes(q) || r.n.toLowerCase().includes(q)) && (!chip || this.mark(t.id) === chip);
    for (const g of GROUPS) {
      const shut = !!s.shut[g.id] && !narrowing;
      const body = [];
      let any = false;
      for (const r of g.repos) {
        const kids = r.wts.filter((k) => keep(k, r));
        if (!keep(r, r) && !kids.length) continue;
        any = true;
        const here = r.id === s.sel || kids.some((k) => k.id === s.sel);
        if (shut && !here) continue;
        body.push(this.row(r, 'repo', false));
        const open = (this.isOpen(r) || narrowing) && !shut;
        const shown = open ? kids : kids.filter((k) => k.id === s.sel);
        const rest = kids.filter((k) => shown.indexOf(k) < 0);
        shown.forEach((k, i) => body.push(this.row(k, 'wt', i === shown.length - 1 && (rest.length === 0 || shut))));
        if (rest.length && !shut) body.push(this.hidden(r, rest, shown.length > 0));
      }
      if (!any) continue;
      const ids = [];
      for (const r of g.repos) { ids.push(r.id); for (const k of r.wts) ids.push(k.id); }
      const m = shut ? this.urgent(ids) : '';
      const old = s.layout === 't';
      out.push({
        head: true, row: false, n: g.n, cls: old ? 'zg' : 'zh' + (out.length ? ' zgap' : ''),
        hOpen: !old && !shut, hShut: !old && shut, mw: m === 'work', mt: m === 'wait', md: m === 'done',
        pick: () => this.setState({ shut: Object.assign({}, s.shut, { [g.id]: !s.shut[g.id] }) }),
      });
      for (const b of body) out.push(b);
    }
    return out;
  }

  agentRows() {
    const s = this.state;
    const q = s.filter.trim().toLowerCase();
    const ids = this.agentIds().filter((id) => !q || TREES[id].t.n.toLowerCase().includes(q) || TREES[id].repo.n.toLowerCase().includes(q));
    return ids.map((id) => {
      const a = s.agents[id], x = TREES[id], p = parts(x.t.n, true);
      const seen = !!a.gone || (a.phase === 'done' && a.seen);
      const time = a.gone ? '' : this.since(a);
      const detail = x.main ? x.t.detail : x.repo.n;
      return {
        cls: 'zr za two' + (id === s.sel ? ' sel' : ''), mw: !seen && a.phase === 'work', mt: !seen && a.phase === 'wait', md: !seen && a.phase === 'done', seen,
        pre: p.pre, core: p.core, suf: p.suf, hasDetail: !!detail, detail, hasTime: !!time, time,
        l2: 'z2' + (a.phase === 'wait' && !seen ? ' warn' : ''), claude: a.who === 'claude', codex: a.who === 'codex', words: a.line,
        pick: () => this.select(id),
      };
    });
  }

  renderVals() {
    const s = this.state, lay = s.layout;
    const seg = (key, options) => options.map(([v, t]) => ({
      t, cls: 'zsg' + (s[key] === v ? ' on' : ''),
      pick: () => this.setState(key === 'layout' ? { layout: v, chip: '', filter: '', filtering: false } : { [key]: v }),
    }));
    const agents = this.agentRows();
    const n = { wait: 0, done: 0, work: 0 };
    for (const id in s.agents) { const m = this.mark(id); if (m) n[m]++; }
    const rows = this.treeRows();
    const x = TREES[s.sel], a = s.agents[s.sel] && !s.agents[s.sel].gone ? s.agents[s.sel] : null, m = this.mark(s.sel);
    const tools = lay === 'b' || lay === 'c';
    return {
      theme: s.dark ? 'dk' : '',
      sideCls: 'zs zlive' + (lay === 't' ? ' old' : lay === 'a' ? ' new' : ''),
      top: !tools, tools, isC: lay === 'c',
      showAgents: lay === 'b' && agents.length > 0,
      agentsOpen: !s.agentsShut, agentsShut: s.agentsShut,
      toggleAgents: () => this.setState({ agentsShut: !s.agentsShut }),
      enter: () => this.enter(), leave: () => this.leave(),
      agents,
      sumWait: s.agentsShut && n.wait > 0, nWait: String(n.wait),
      sumDone: s.agentsShut && n.done > 0, nDone: String(n.done),
      sumWork: s.agentsShut && n.wait + n.done === 0 && n.work > 0,
      chips: ['wait', 'done', 'work'].filter((k) => n[k] > 0 || s.chip === k).map((k) => ({
        cls: 'zchip' + (s.chip === k ? ' on' : ''), tcls: k === 'wait' ? 'warn' : '', t: n[k] + ' ' + WORD[k],
        mw: k === 'work', mt: k === 'wait', md: k === 'done',
        pick: () => this.setState({ chip: s.chip === k ? '' : k }),
      })),
      filtering: tools && s.filtering, filter: s.filter, filBtn: 'ib zib' + (s.filtering ? ' on' : ''),
      // Opening the field puts the insertion point in it, as the app would.
      toggleFilter: (e) => {
        const root = e && e.currentTarget && e.currentTarget.getRootNode ? e.currentTarget.getRootNode() : document;
        this.setState({ filtering: !s.filtering, filter: '' });
        setTimeout(() => { const field = root.querySelector('.zfil input'); if (field) field.focus(); }, 0);
      },
      onFilter: (e) => this.setState({ filter: e.target.value }),
      onFilterKey: (e) => { if (e.key === 'Escape') this.setState({ filtering: false, filter: '' }); },
      rows, noRows: rows.length === 0,
      selRepo: x.repo.n, selBranch: x.main ? (x.t.detail || 'main') : x.t.n,
      selW: m === 'work', selT: m === 'wait', selD: false,
      selCls: 'zsay' + (m === 'wait' ? ' warn' : ''),
      selWords: !a ? 'No agent in this worktree' : m === 'work' ? NAME[a.who] + ': ' + a.line : m === 'wait' ? a.line : NAME[a.who] + ' finished: ' + a.line,
      layouts: seg('layout', [['t', 'Today'], ['a', 'A'], ['b', 'B'], ['c', 'C']]),
      looks: seg('dark', [[false, 'Light'], [true, 'Dark']]),
      runLabel: s.running ? 'Pause' : 'Play',
      toggleRun: () => this.setState({ running: !s.running }),
      stepOnce: () => this.advance(),
      reset: () => this.setState(Object.assign({ agents: startAgents() }, START)),
      log: s.log.map((l, i) => ({ t: 'min ' + l.t, text: l.text, cls: i === 0 ? 'new' : '' })),
      noLog: s.log.length === 0,
    };
  }
}
"""


def try_data() -> tuple[list, dict]:
    groups, initial = [], {}
    for label, repos in data():
        out = []
        for r in repos:
            def one(t: Tree) -> dict:
                if t.agent:
                    initial[slug(t.name)] = [t.agent.kind, t.agent.who, t.agent.words, -int(t.agent.ago.split()[0]) if t.agent.ago else 0]
                return {"id": slug(t.name), "n": t.name, "detail": t.detail, "count": t.count, "conf": t.conflicts, "lock": t.lock,
                        "says": list(t.says) if t.says else None, "open": t.open, "wts": [one(k) for k in t.linked]}
            out.append(one(r))
        groups.append({"id": slug(label), "n": label, "repos": out})
    return groups, initial


def board_try() -> Board:
    name = '<span class="@C"><span class="zx">{{@.pre}}</span>{{@.core}}<span class="zx">{{@.suf}}</span></span>'
    said = IF("@.claude", icon("claude", "s")) + IF("@.codex", icon("codex", "s")) + '<span class="fade">{{@.words}}</span>'
    head = ('<button class="{{r.cls}}" type="button" onClick="{{r.pick}}"><span>{{r.n}}</span>' + IF("r.hOpen", icon("chevron-down", "xs zhc dn"))
            + IF("r.hShut", icon("chevron-right", "xs zhc")) + '<span class="sp"></span><span class="zt"><span class="zm">' + marks("r") + "</span></span></button>")
    chev = lambda way: f'<span class="zcb" onClick="{{{{r.toggle}}}}">{icon("chevron-" + way, "xs zcv")}</span>'
    row = ('<button class="{{r.cls}}" type="button" onClick="{{r.pick}}">' + IF("r.tree", '<span class="{{r.treeCls}}"></span>')
           + '<span class="z1">' + name.replace("@C", "{{r.nameCls}}").replace("@", "r") + IF("r.chevDown", chev("down")) + IF("r.chevRight", chev("right"))
           + IF("r.hasDetail", '<span class="zd">{{r.detail}}</span>') + '<span class="sp"></span><span class="zt">' + IF("r.lock", icon("lock", "s"))
           + IF("r.hasCount", '<span class="{{r.cntCls}}">' + IF("r.conf", icon("triangle-alert", "s")) + "{{r.count}}</span>")
           + '<span class="zm">' + marks("r") + DOTS + "</span></span></span>"
           + IF("r.two", '<span class="{{r.l2}}">' + said.replace("@", "r") + IF("r.hasTime", '<span class="ztm">{{r.time}}</span>') + "</span>") + "</button>")
    agent = ('<button class="{{a.cls}}" type="button" onClick="{{a.pick}}"><span class="z1"><span class="zlead">' + marks("a") + IF("a.seen", icon("check", "s zseen"))
             + "</span>" + name.replace("@C", "zn").replace("@", "a") + IF("a.hasDetail", '<span class="zd">{{a.detail}}</span>') + '<span class="sp"></span>'
             + IF("a.hasTime", '<span class="ztm">{{a.time}}</span>') + '</span><span class="{{a.l2}}">' + said.replace("@", "a") + "</span></button>")
    section = ('<div class="zag"><button class="zh" type="button" onClick="{{toggleAgents}}"><span>Agents</span>' + IF("agentsOpen", icon("chevron-down", "xs zhc dn"), True)
               + IF("agentsShut", icon("chevron-right", "xs zhc")) + '<span class="sp"></span><span class="zsum">'
               + IF("sumWait", MARK["wait"] + '<span class="warn">{{nWait}}</span>') + IF("sumDone", MARK["done"] + "<span>{{nDone}}</span>") + IF("sumWork", MARK["work"])
               + "</span></button>" + IF("agentsOpen", FOR("agents", "a", agent, 5), True) + "</div>")
    chip = '<button class="{{c.cls}}" type="button" onClick="{{c.pick}}">' + marks("c") + '<span class="{{c.tcls}}">{{c.t}}</span></button>'
    side = ('<div class="{{sideCls}}" onMouseEnter="{{enter}}" onMouseLeave="{{leave}}"><div class="ztop">' + LIGHTS + zib("panel-left", "Hide the Sidebar") + '<span class="sp"></span>'
            + IF("tools", '<button class="{{filBtn}}" type="button" aria-label="Filter" onClick="{{toggleFilter}}">' + icon("search") + "</button>"
                 + zib("sliders-horizontal", "Group and Sort") + zib("plus", "Add Repositories"), True) + "</div>"
            + IF("top", top_rows())
            + IF("filtering", '<div class="zfil on">' + icon("search", "s") + '<input aria-label="Filter" placeholder="Filter" value="{{filter}}" onChange="{{onFilter}}" onKeyDown="{{onFilterKey}}"></div>')
            + IF("isC", '<div class="zchips">' + FOR("chips", "c", chip) + "</div>")
            + IF("showAgents", section, True)
            + '<div class="zlist">' + IF("top", head_row()) + FOR("rows", "r", IF("r.head", head) + IF("r.row", row, True), 16)
            + IF("noRows", '<div class="zquiet">No matches</div>') + "</div>"
            + IF("tools", foot(), True) + "</div>")
    tab = lambda mk, hole: f'<button class="tab" type="button" style="gap:6px">{mk}<span>{{{{{hole}}}}}</span>{icon("chevron-down", "xs")}</button>'
    window = ('<div class="main"><div class="trow">' + tab(icon("folder-git-2"), "selRepo").replace('style="gap:6px"', 'style="font-weight:600"') + '<span class="vs"></span>'
              + tab(icon("git-branch", "xs"), "selBranch") + '<span class="sp"></span></div><div class="zpane"><div class="{{selCls}}">'
              + IF("selW", MARK["work"]) + IF("selT", MARK["wait"]) + '<span class="fade" style="flex:1 1 0">{{selWords}}</span></div>'
              + '<div class="bars">' + "".join(f'<i style="width:{n}%"></i>' for n in (72, 88, 54, 80, 63, 91, 47, 76, 58, 84)) + "</div></div></div>")
    seg = lambda label, hole: (f'<div class="zgrp"><span>{label}</span><div class="zseg">'
                               + FOR(hole, "b", '<button class="{{b.cls}}" type="button" onClick="{{b.pick}}">{{b.t}}</button>', 3) + "</div></div>")
    controls = ('<div class="zctl">' + seg("Layout", "layouts") + seg("Look", "looks")
                + '<div class="zgrp"><span>Agents</span><div class="zseg"><button class="zsg on" type="button" onClick="{{toggleRun}}">{{runLabel}}</button>'
                '<button class="zsg" type="button" onClick="{{stepOnce}}">Next Event</button><button class="zsg" type="button" onClick="{{reset}}">Start Over</button></div></div>'
                "<p>Click a row in either list to select its worktree. Click a label to fold its section, and the chevron after a repository to fold its worktrees. "
                "In B and C the magnifying glass opens the filter, and in C the chips narrow the list.</p>"
                "<p>Selecting a worktree whose agent has finished clears its blue dot. In B its row stays in Agents, with a check, until you select another.</p>"
                "<p>While the pointer is over the sidebar, Agents keeps its rows and their order. A row that would leave stays, a new one waits, and the section catches up when the pointer leaves.</p>"
                '<p style="color:#1f1f1e;font-weight:500">Events</p><ul class="zlog">' + IF("noLog", "<li>Nothing yet. Something happens every few seconds.</li>", True)
                + FOR("log", "l", '<li class="{{l.cls}}"><i>{{l.t}}</i>{{l.text}}</li>', 4) + "</ul></div>")
    wide = SIDE + 420
    w, h = 80 + wide + 40 + 340, 34 + H + 40
    body = (f'<div class="sheet" style="width:{w}px;height:{h}px;display:flex;gap:40px;align-items:flex-start"><div class="w {{{{theme}}}}">'
            f'<div class="win" style="width:{wide}px;height:{H}px">{side}{window}</div></div>{controls}</div>')
    groups, initial = try_data()
    script = TRY_JS.replace("__GROUPS__", json.dumps(groups)).replace("__INITIAL__", json.dumps(initial)).replace("__EVENTS__", json.dumps(EVENTS))
    return plain("Sb-Try.dc.html", "Try the sidebar", body, w, h,
                 "Layout switches between today's sidebar and A, B and C, on the same list and the same agents. The pane beside the sidebar only names what's selected.",
                 script=script, window=True)


# ---------------------------------------------------------------- the page


def all_boards() -> list[list[Board]]:
    return [[board_today()], row_directions(), row_window(), [board_states()], row_edges(), [board_try()]]


TITLES = [
    "A UI pass for the sidebar",
    "Three ways to arrange it",
    "B in the whole window",
    "Every row in B",
    "With more, and with less",
    "Try it",
]


def intros() -> list[str]:
    trees = list(every(data()))
    repos = sum(1 for _, repo in trees if not repo)
    return [
        f"The sidebar grew one decision at a time and has never been looked at whole. These boards redraw the list in your screenshot's shape, in the canvas's made-up data: "
        f"{repos} repositories in two organizations, {len(trees) - repos} linked worktrees and {len(with_agents(data()))} agents, at 312 points by a 900-point window. "
        "Every board from here down draws that list, so only the layout changes.",
        "A keeps everything where it is and only redraws it. B and C also move Add Repositories and Settings out of the top rows, and they differ in how they answer one question: "
        "where do you look to see what every agent is doing? Each board is light and dark.",
        "The one I'd build, beside the title row and history.",
        "What each row says in each state, light and dark.",
        "The same sidebar with 25 repositories and nine agents, scrolled, and at its narrowest. Then with less going on.",
        "Press Play. Agents start, ask and finish every few seconds, in today's sidebar and in A, B and C.",
    ]


EXTRA_NOTES = {
    "nSbPick": {
        "x": 1080, "row": 1, "w": 900,
        "text": "I'd build B. The title row and history's rows already say what agents are doing in the repository you're in. Only the sidebar can say it for the others, and today that's wherever each one falls in the list. "
                "B puts it in the first rows with no click, the way Claude's sidebar lists sessions, and folding a repository or an organization no longer hides an agent. "
                "Its cost is that a worktree with an agent has two rows. If that bothers you in Try it, C is the cheaper answer, and A's drawing ships either way.",
    },
    "nSbOpen": {
        "x": 2060, "row": 1, "w": 900,
        "text": "What B reopens. Decision 53 put Add Repositories and Settings in rows at the top, your choice on November 7. B moves them because they hold the best " + str(top_height(TODAY)) + " points for two things used rarely. "
                "Decisions 48 and 51 put an agent's line under its worktree. B moves that line to Agents and leaves Roga's own lines, such as a rebase stopped on conflicts, in the tree. "
                "And the Work view has been on hold since November 2, waiting for hooks. They exist now, so this is that view as a section of the one list, with no switch.",
    },
    "nSbDim": {
        "x": 1080, "row": 3, "w": 900,
        "text": "Dimming changes no text. Everything up to a name's last slash is gray. So is a last part of six to eight hex characters that has both a digit and a letter, "
                "like the 20b090 in your screenshot. A word like decade and a number like 123456 are left as they are.",
    },
}


def page_bottom(data_: dict) -> int:
    """Where what's already on the page ends, so the new rows go under it."""
    low = 0
    for k, v in data_["boards"].items():
        if v.get("page") == PAGE_ID and not OWN.match(k):
            low = max(low, v["y"] + v["h"])
    for k, v in data_["notes"].items():
        if v.get("page") == PAGE_ID and not OWN.match(k):
            low = max(low, v["y"] + 400)
    return low


@click.command()
@click.option("--out", "out", type=click.Path(file_okay=False, path_type=Path), required=True, help="The folder that holds project/.")
@click.option("--canvas", "canvas", type=click.Path(dir_okay=False, exists=True, path_type=Path), help="A canvas.json to add the boards to.")
def main(out: Path, canvas: Path | None) -> None:
    """Write the sidebar's boards, and optionally merge them into a canvas.json."""
    rows = all_boards()
    project = out / "project"
    project.mkdir(parents=True, exist_ok=True)
    for b in (b for r in rows for b in r):
        (project / b.file).write_text(b.html)
        click.echo(f"{b.file}  {b.w}×{b.h}  {len(b.html) // 1024} KB")
    click.echo("The list needs, of 900 points: " + ", ".join(f"{k} {v}" for k, v in heights().items()))
    if not canvas:
        return
    data_ = json.loads(canvas.read_text())
    boards: dict[str, dict] = {}
    notes: dict[str, dict] = {}
    tops: list[int] = []
    y = (page_bottom(data_) + 900 + 99) // 100 * 100
    for index, (row, intro) in enumerate(zip(rows, intros())):
        tops.append(y)
        width = sum(b.w for b in row) + 80 * (len(row) - 1)
        notes[f"tSb{index}"] = {"x": 0, "y": y - 520, "text": TITLES[index], "kind": "title1", "maxW": max(width, 2000), "page": PAGE_ID}
        notes[f"nSb{index}"] = {"x": 0, "y": y - 340, "w": 1000, "text": intro, "page": PAGE_ID}
        x = 0
        for b in row:
            boards[b.file] = {"x": x, "y": y, "w": b.w, "h": b.h, "page": PAGE_ID, "title": b.title, **({"is_interactive": True} if b.interactive else {})}
            notes["nSb" + re.sub(r"[^A-Za-z0-9]", "", b.file.removesuffix(".dc.html").removeprefix("Sb-"))] = {
                "x": x, "y": y + b.h + 40, "w": min(b.w, 720), "text": b.note, "page": PAGE_ID}
            x += b.w + 80
        y += max(b.h for b in row) + 40 + 300 + 640
    for key, note in EXTRA_NOTES.items():
        notes[key] = {"x": note["x"], "y": tops[note["row"]] - 340, "w": note["w"], "text": note["text"], "page": PAGE_ID}

    clashes = sorted(k for k in list(notes) + list(boards) if (k in data_["notes"] or k in data_["boards"]) and not OWN.match(k))
    if clashes:
        raise click.ClickException(f"Already used: {', '.join(clashes)}")
    stale = sorted(k for k in data_["boards"] if OWN.match(k) and k not in boards)
    data_["boards"] = {k: v for k, v in data_["boards"].items() if not OWN.match(k)} | boards
    data_["notes"] = {k: v for k, v in data_["notes"].items() if not OWN.match(k)} | notes
    data_["order"] = [f for f in data_["order"] if f in data_["boards"]] + [f for f in boards if f not in data_["order"]]
    canvas.write_text(json.dumps(data_, ensure_ascii=False, indent=2))
    click.echo(f"Merged {len(boards)} boards and {len(notes)} notes into {canvas}, from y {tops[0]}")
    for name in stale:
        click.echo(f"No longer drawn, remove from the canvas: project/{name}")


if __name__ == "__main__":
    main()
