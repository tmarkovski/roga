# /// script
# requires-python = ">=3.11"
# dependencies = ["click>=8.1"]
# ///
"""Draws the Dragging changes in jj boards for the design canvas "yaga layout options".

A history list in a jj workspace where you select changes and drag them. A
drop on the edge between two rows slots the selection in there, and a drop
on the middle of a row opens a menu of what fits: move onto, squash into,
merge into, a new merge change, or duplicate onto. Every board runs the same
component, with a small model of jj standing in for jj, and each static board
opens it at one moment of a drag.

    uv run docs/design/jj-drag/boards.py --out /path/to/root --canvas /path/to/root/project/canvas.json

Every part is drawn at its size in points: the title row and the branch row
are 44 points tall and a row of history 28. The window is 1200 wide, with
history 900 and the Operation Log 300.
"""

from __future__ import annotations

import html
import json
import re
from dataclasses import dataclass
from pathlib import Path

import click

PAGE_ID = "jjdrag"
PAGE_NAME = "Dragging changes in jj"


def esc(text: str) -> str:
    return html.escape(text, quote=True)


# ---------------------------------------------------------------- measures

WIN_W, WIN_H = 1200, 628     # the window: history 900, the log 300
PAD_X, PAD_TOP, PAD_BOTTOM = 40, 34, 40
CAP_H, GAP = 36, 12          # the caption over the window, and the gap under it
BAR_H = 34                   # the controls on the Try board
TRIES_W = 400                # the Try board's list of things to try
TRIES_H = 660                # six of them, each three lines at that width
STATIC_W = PAD_X + WIN_W + PAD_X
STATIC_H = PAD_TOP + CAP_H + GAP + WIN_H + PAD_BOTTOM
TRY_W = PAD_X + WIN_W + 28 + TRIES_W + PAD_X
TRY_H = PAD_TOP + CAP_H + GAP + BAR_H + GAP + max(WIN_H, TRIES_H) + PAD_BOTTOM
HIST_Y = 44 + 44 + 6         # history starts under the title row, the branch row and a 6-point margin


# ---------------------------------------------------------------- styles

CSS = r"""
body{margin:0}
*{box-sizing:border-box;min-width:0}
.th{--bg:#fff;--title:#f3f3f2;--line:#e2e2e2;--tx:#1f1f1e;--tx2:#67675f;--tx3:#a3a39e;--sel:#e8e8e8;--hov:rgba(0,0,0,.035);--act:#c94402;--cur:#547a02;--oncur:#fff;--loc:#00566e;--sky:#10819e;--edge:#c9c9c4;--warn:#9a5200;--red:#cd1755;--l0:#db1c61;--l1:#10819e;--l2:#547a02;--l3:#c94402;--l4:#6c4fd1;--acc:#007aff;--menu:rgba(244,244,244,.98);--menuline:rgba(0,0,0,.14);--pill:rgba(0,0,0,.055);--tabon:#fff;--tabedge:#dedede;--tabsh:rgba(0,0,0,.12);--blk:#272822;--blktx:#f8f8f2;--blk2:#a6a69c;--flash:rgba(0,122,255,.16)}
.th.dark{--bg:#222;--title:#1b1b1b;--line:#393939;--tx:#ececea;--tx2:#b3b3ae;--tx3:#6e6e6a;--sel:#3e3e3e;--hov:rgba(255,255,255,.04);--act:#f0813f;--cur:#a6e22e;--oncur:#272822;--loc:#66d9ef;--sky:#66d9ef;--edge:#62625c;--warn:#f0a54a;--red:#fc5884;--l0:#ff3478;--l1:#66d9ef;--l2:#a6e22e;--l3:#fd971f;--l4:#ae81ff;--acc:#0a84ff;--menu:rgba(44,44,43,.98);--menuline:rgba(255,255,255,.16);--pill:rgba(255,255,255,.08);--tabon:#3b3b3b;--tabedge:#4d4d4d;--tabsh:rgba(0,0,0,.4);--blk:#1b1b1a;--blktx:#f8f8f2;--blk2:#8f8f86;--flash:rgba(10,132,255,.24)}
.sheet{position:relative;display:flex;flex-direction:column;gap:12px;padding:34px 40px 40px;border-radius:12px;background:#deded9;color:#1f1f1e;font:13px/1.4 -apple-system,BlinkMacSystemFont,"SF Pro Text",system-ui,sans-serif;overflow:hidden}
.sheet.dark{background:#141413;color:#ececea}
.cap{font-size:13px;font-weight:500;height:36px;line-height:18px;overflow:hidden;flex:none}
.cap i{font-style:normal;font-weight:400;opacity:.72}
.mono{font-family:ui-monospace,"SF Mono",Menlo,monospace}
.bar{height:34px;flex:none;display:flex;align-items:center;gap:24px;white-space:nowrap}
.grp{display:flex;align-items:center;gap:8px;font-size:12.5px;font-weight:600}
.seg{display:inline-flex;background:rgba(0,0,0,.07);border-radius:8px;padding:2px;gap:2px}
.sheet.dark .seg{background:rgba(255,255,255,.09)}
.seg button{font:inherit;font-size:12.5px;font-weight:400;border:0;background:transparent;color:inherit;padding:0 10px;border-radius:6px;cursor:pointer;height:26px}
.seg button.on{background:#fff;box-shadow:0 1px 2px rgba(0,0,0,.14);font-weight:500}
.sheet.dark .seg button.on{background:#4a4a47}
.pbtn{font:inherit;font-size:12.5px;border:1px solid rgba(0,0,0,.16);background:#fff;color:#1f1f1e;border-radius:7px;padding:0 11px;height:28px;cursor:pointer;white-space:nowrap}
.sheet.dark .pbtn{background:#2c2c2b;color:#ececea;border-color:rgba(255,255,255,.16)}
.pbtn.sm{height:24px;font-size:12px;padding:0 9px}
.keys{margin-left:auto;font-size:12px;opacity:.72}
.main{display:flex;gap:28px;align-items:flex-start;flex:none}
.tries{width:400px;flex:none;display:flex;flex-direction:column;gap:8px}
.tries .hd{font-size:14px;font-weight:600;height:22px}
.try{background:rgba(255,255,255,.55);border-radius:10px;padding:8px 12px 9px}
.sheet.dark .try{background:rgba(255,255,255,.06)}
.try .tt{display:flex;align-items:center;gap:10px;height:24px}
.try .tt b{flex:1;font-weight:600}
.try p{margin:3px 0 0;font-size:12.5px;line-height:1.4;opacity:.8}
.win{position:relative;width:1200px;height:628px;flex:none;background:var(--bg);color:var(--tx);border-radius:12px;box-shadow:0 0 0 .5px rgba(0,0,0,.22),0 12px 40px rgba(0,0,0,.14);overflow:hidden;display:grid;grid-template-columns:900px 300px;font:13px/1.3 -apple-system,BlinkMacSystemFont,"SF Pro Text",system-ui,sans-serif;user-select:none;-webkit-user-select:none;outline:none}
.mid{display:flex;flex-direction:column;border-right:1px solid var(--line);min-height:0}
.trow{height:44px;flex:none;display:flex;align-items:center;gap:6px;padding:0 10px;background:var(--title);border-bottom:1px solid var(--line)}
.dots{display:flex;gap:8px;margin-right:10px}
.dots i{width:12px;height:12px;border-radius:50%;display:block}
.dots .d1{background:#ff5f57}.dots .d2{background:#febc2e}.dots .d3{background:#28c840}
.tab{height:32px;display:flex;align-items:center;gap:7px;padding:0 12px 0 10px;border-radius:8px;color:var(--tx2);white-space:nowrap}
.tab.on{background:var(--tabon);color:var(--tx);box-shadow:0 0 0 1px var(--tabedge),0 0 4px var(--tabsh)}
.tab .at{font-weight:600;color:var(--tx3)}
.tab .stale{color:var(--warn);font-size:13px}
.agent{width:8px;height:8px;border-radius:50%;background:var(--act);display:inline-block}
.brow{height:44px;flex:none;display:flex;align-items:center;gap:10px;padding:0 12px;border-bottom:1px solid var(--line);white-space:nowrap}
.brow .at{color:var(--tx3);font-weight:600}
.brow .wcid{font-size:12px}
.brow .wcid span{color:var(--tx3)}
.brow .desc{overflow:hidden;text-overflow:ellipsis}
.brow .desc.none{color:var(--tx3)}
.msg{margin-left:auto;display:flex;align-items:center;gap:8px;color:var(--tx2);overflow:hidden}
.msg .t{overflow:hidden;text-overflow:ellipsis}
.msg .bad{color:var(--red)}
.msg .amb{color:var(--warn)}
.ibtn{border:0;background:transparent;color:var(--tx2);height:28px;padding:0 8px;border-radius:7px;font:inherit;font-size:12.5px;cursor:pointer;display:inline-flex;align-items:center;gap:4px;flex:none}
.ibtn:hover{background:var(--pill);color:var(--tx)}
.hw{flex:1;min-height:0;overflow-y:auto;overflow-x:hidden}
.hist{position:relative;margin:6px 0 10px;touch-action:none}
.row{position:absolute;left:0;right:0;height:28px;display:flex;align-items:center;cursor:default}
.row::before{content:"";position:absolute;top:0;bottom:0;left:8px;right:8px;z-index:0}
.row:hover::before{background:var(--hov)}
.row.sel::before{background:var(--sel)}
.row.sel.st::before{border-top-left-radius:7px;border-top-right-radius:7px}
.row.sel.sb::before{border-bottom-left-radius:7px;border-bottom-right-radius:7px}
.row.flash::before{animation:flash .9s ease-out}
@keyframes flash{0%{background:var(--flash)}100%{}}
.row.dragging{opacity:.38}
.row.target::after{content:"";position:absolute;top:0;bottom:0;left:6px;right:6px;border:2px solid var(--acc);border-radius:8px;z-index:3;pointer-events:none}
.row.nogo::after{content:"";position:absolute;top:0;bottom:0;left:6px;right:6px;border:2px dashed var(--red);border-radius:8px;z-index:3;opacity:.7;pointer-events:none}
.row svg.g{position:absolute;left:0;top:0;overflow:visible;pointer-events:none;z-index:1}
svg.g path{fill:none;stroke-width:2;stroke-linecap:round}
.mrow svg.g path{stroke-width:1.6}
.s0{stroke:var(--l0)}.s1{stroke:var(--l1)}.s2{stroke:var(--l2)}.s3{stroke:var(--l3)}.s4{stroke:var(--l4)}
.f0{fill:var(--l0)}.f1{fill:var(--l1)}.f2{fill:var(--l2)}.f3{fill:var(--l3)}.f4{fill:var(--l4)}
.rg{fill:var(--bg);stroke-width:2}
.r0{stroke:var(--l0)}.r1{stroke:var(--l1)}.r2{stroke:var(--l2)}.r3{stroke:var(--l3)}.r4{stroke:var(--l4)}
.cx{fill:none;stroke:var(--red);stroke-width:2.2;stroke-linecap:round}
.node{position:absolute;top:6px;width:16px;height:16px;z-index:2;pointer-events:none}
.cells{position:relative;z-index:1;display:flex;align-items:center;gap:8px;flex:1;padding-right:18px;overflow:hidden;white-space:nowrap}
.subj{flex:1 1 auto;overflow:hidden;text-overflow:ellipsis}
.subj.none{color:var(--tx3)}
.conf{color:var(--red);font-size:12px;flex:none}
.who{width:118px;flex:none;overflow:hidden;text-overflow:ellipsis}
.when{width:112px;flex:none;color:var(--tx2)}
.cid{width:70px;flex:none;font-size:11.5px;color:var(--tx3);text-align:right}
.cid b{color:var(--tx);font-weight:600}
.bm{flex:none;height:18px;display:inline-flex;align-items:center;padding:0 6px;border-radius:5px;font-size:11px;font-weight:500;border:1px solid var(--sky);color:var(--loc);background:var(--bg);cursor:grab}
.bm.ws{border-color:var(--cur);background:var(--cur);color:var(--oncur);cursor:default}
.bm.ows{border-color:var(--edge);color:var(--tx2);cursor:default}
.bm.tag{border-color:var(--edge);color:var(--tx2);cursor:default}
.ins{position:absolute;height:2px;background:var(--acc);right:12px;z-index:4;pointer-events:none;border-radius:1px}
.ins::before{content:"";position:absolute;left:-6px;top:-4px;width:6px;height:6px;border:2px solid var(--acc);border-radius:50%;background:var(--bg)}
.ins.bad{background:repeating-linear-gradient(90deg,var(--red) 0 5px,transparent 5px 9px)}
.ins.bad::before{border-color:var(--red)}
.side{display:flex;flex-direction:column;background:var(--bg);min-height:0}
.sh{height:44px;flex:none;display:flex;align-items:center;padding:0 14px;font-weight:600;border-bottom:1px solid var(--line);background:var(--title);gap:8px;white-space:nowrap}
.sh span{font-weight:400;color:var(--tx2);font-size:12px;margin-left:auto}
.ops{flex:1;min-height:0;overflow:auto;padding:6px 6px 10px}
.op{position:relative;padding:7px 8px 7px 10px;border-radius:8px;display:grid;grid-template-columns:minmax(0,1fr) 92px;gap:2px 8px}
.op:hover{background:var(--hov)}
.op .ot{font-size:12.5px;line-height:1.35}
.op .oc{grid-column:1/-1;font-size:11px;color:var(--tx3);white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.op .ow{font-size:11.5px;color:var(--tx3);white-space:nowrap;grid-column:2;grid-row:1;text-align:right}
.op .oa{grid-column:2;grid-row:1;justify-self:end;align-self:start;visibility:hidden;margin-top:-2px}
.op:hover .oa,.op:focus-within .oa,.ops.show .oa{visibility:visible}
.op:hover .ow,.op:focus-within .ow,.ops.show .ow{visibility:hidden}
.op.old{opacity:.55}
.op .oa button{font:inherit;font-size:11.5px;border:0;border-radius:6px;padding:3px 8px;cursor:pointer;background:var(--pill);color:var(--tx);white-space:nowrap}
.op .oa button.del{color:var(--red)}
.op .oa button:hover{background:var(--sel)}
.opsep{font-size:11px;color:var(--tx3);padding:10px 10px 4px}
.empty{color:var(--tx3);padding:14px 12px;font-size:12.5px;line-height:1.45}
.pv{flex:1;min-height:0;overflow:hidden;padding:12px 14px;display:flex;flex-direction:column;gap:10px}
.pv .say{font-size:13px;font-weight:500;line-height:1.35}
.pv .say.bad{color:var(--red)}
.pv .cmd{background:var(--blk);color:var(--blktx);border-radius:8px;padding:8px 10px;font-size:11.5px;line-height:1.45;white-space:pre-wrap;word-break:break-word}
.pv .cmd i{color:var(--blk2);font-style:normal}
.pv .note{font-size:12px;color:var(--tx2);line-height:1.45;white-space:pre-line}
.pv .note.amb{color:var(--warn)}
.pv .note.bad{color:var(--red)}
.pv .lab{font-size:11px;color:var(--tx3);margin-bottom:-4px}
.mini{position:relative;flex:none}
.mrow{position:relative;height:15px;white-space:nowrap}
.mrow svg.g{position:absolute;left:0;top:0;overflow:visible}
.mnode{position:absolute;top:2px;width:11px;height:11px}
.mid8{position:absolute;top:0;font-size:9.5px;line-height:15px;color:var(--tx3)}
.ml{position:absolute;top:0;right:0;font-size:10.5px;line-height:15px;color:var(--tx2);overflow:hidden;text-overflow:ellipsis}
.ml.hot{color:var(--acc);font-weight:600}
.ml.badc{color:var(--red)}
.float{position:absolute;z-index:50;pointer-events:none;max-width:300px}
.ghost{position:relative;background:var(--bg);color:var(--tx);border-radius:8px;box-shadow:0 0 0 .5px rgba(0,0,0,.25),0 8px 24px rgba(0,0,0,.22);padding:6px 10px;font:12.5px/1.3 -apple-system,BlinkMacSystemFont,system-ui,sans-serif}
.ghost .gt{display:flex;gap:6px;align-items:center;white-space:nowrap;overflow:hidden}
.ghost .gd{overflow:hidden;text-overflow:ellipsis}
.ghost .n{background:var(--acc);color:#fff;border-radius:9px;padding:0 6px;font-size:11px;font-weight:600;flex:none}
.ghost .ga{margin-top:5px;padding-top:5px;border-top:1px solid var(--line);font-weight:500}
.ghost .ga.bad{color:var(--red);font-weight:400}
.ghost .gk{color:var(--tx3);font-size:11px;margin-top:2px;white-space:pre}
.ghost .copy{position:absolute;left:-8px;top:-8px;width:18px;height:18px;border-radius:50%;background:#34c759;color:#fff;font-weight:700;font-size:14px;line-height:18px;text-align:center;display:none;box-shadow:0 1px 3px rgba(0,0,0,.3)}
.ghost.copying .copy{display:block}
.menu{position:absolute;z-index:60;min-width:230px;background:var(--menu);color:var(--tx);border-radius:8px;box-shadow:0 0 0 .5px var(--menuline),0 10px 30px rgba(0,0,0,.22);padding:5px;font:13px/1 -apple-system,BlinkMacSystemFont,system-ui,sans-serif;display:flex;flex-direction:column}
.menu .mi{font:inherit;color:inherit;background:transparent;border:0;text-align:left;width:100%;height:24px;display:flex;align-items:center;gap:18px;padding:0 10px;border-radius:5px;cursor:default;white-space:nowrap}
.menu .mi span{margin-left:auto;color:var(--tx3);font-size:12px}
.menu .mi.on{background:var(--acc);color:#fff}
.menu .mi.on span{color:rgba(255,255,255,.8)}
.menu .mi.off{color:var(--tx3)}
.menu .mi.danger{color:var(--red)}
.menu .mi.danger.on{color:#fff}
.menu hr{border:0;border-top:1px solid var(--menuline);margin:5px 8px;width:auto}
.menu .mh{font-size:11.5px;color:var(--tx3);padding:4px 10px 5px;white-space:nowrap}
"""


# ---------------------------------------------------------------- the component's logic

JS = r"""
const ROW = 28, LANE = 14, GX = 16;
const W = __W__, H = __H__, HX0 = __HX0__, HY0 = __HY0__;
const SCENE = '__SCENE__', DARK0 = __DARK__;

/* ---------------- a small model of a jj repository ---------------- */
const P = (id, desc, author, date, parents, extra) => Object.assign({ id, desc, author, date, parents, immut: false, needs: [], empty: false }, extra || {});
function base() {
  const list = [
    P('pltuoxsn', 'Release 2.3.0', 'Noor Haddad', 'Nov 21 at 4:10 PM', [], { immut: true }),
    P('qkvsorwl', 'Pause ingest when the write queue backs up', 'Noor Haddad', 'Nov 24 at 11:20 AM', ['pltuoxsn'], { immut: true }),
    P('zxntylmp', 'Report queue depth on the status page', 'Noor Haddad', 'Nov 25 at 3:37 PM', ['qkvsorwl'], { immut: true }),
    P('ruwknsyo', 'Fix high water times for stations across the date line', 'Theo Castellano', 'Nov 26 at 4:55 PM', ['zxntylmp'], { immut: true }),
    P('sukmxwzr', 'Retry failed feeds with exponential backoff', 'Jonah Okafor', 'Nov 29 at 10:16 AM', ['qkvsorwl']),
    P('oswtkqym', 'Log each retry with its delay', 'Jonah Okafor', 'Nov 29 at 2:58 PM', ['sukmxwzr'], { needs: ['sukmxwzr'] }),
    P('lyxzrnvo', "Roll a day's alerts into a morning digest", 'Mara Lindqvist', 'Dec 4 at 2:48 PM', ['zxntylmp']),
    P('psunwqrx', "Pick the digest's send time from the subscriber's time zone", 'Mara Lindqvist', 'Dec 5 at 5:12 PM', ['lyxzrnvo'], { needs: ['lyxzrnvo'] }),
    P('ymqokuvl', 'Cover the digest with a week of storm data', 'Mara Lindqvist', 'Dec 8 at 12:30 PM', ['psunwqrx']),
    P('rlvmtsun', 'Count requests per station rather than per key', 'Priya Raman', 'Dec 5 at 11:05 AM', ['ruwknsyo']),
    P('kxwlpyoq', 'Return how long to wait when a client is over its limit', 'Priya Raman', 'Dec 5 at 4:40 PM', ['rlvmtsun'], { needs: ['rlvmtsun'] }),
    P('yolkvrtm', 'Try a token bucket instead', 'Priya Raman', 'Dec 6 at 9:12 AM', ['rlvmtsun']),
    P('nzsmuvlw', 'Give each plan its own burst size', 'Priya Raman', 'Dec 6 at 1:51 PM', ['kxwlpyoq'], { needs: ['kxwlpyoq'] }),
    P('tqoyxrkp', 'Exempt the status page from rate limits', 'Priya Raman', 'Dec 7 at 2:24 PM', ['nzsmuvlw']),
    P('wvzqnmko', 'Show the limit in the response headers', 'Priya Raman', 'Dec 8 at 3:02 PM', ['tqoyxrkp']),
  ];
  const changes = {};
  list.forEach((c, i) => { c.t = i; changes[c.id] = c; });
  return { changes, bookmarks: { main: 'ruwknsyo', 'rate-limits': 'nzsmuvlw', 'storm-digest': 'psunwqrx', 'feed-retries': 'sukmxwzr' },
    tags: { 'v2.3.0': 'pltuoxsn' }, wc: { default: 'wvzqnmko', 'storm-digest': 'ymqokuvl' }, ver: {}, nextT: list.length };
}
const clone = (st) => ({ changes: Object.fromEntries(Object.entries(st.changes).map(([k, c]) => [k, Object.assign({}, c, { parents: c.parents.slice(), needs: c.needs.slice() })])),
  bookmarks: Object.assign({}, st.bookmarks), tags: Object.assign({}, st.tags), wc: Object.assign({}, st.wc), ver: Object.assign({}, st.ver), nextT: st.nextT });
const uniq = (a) => [...new Set(a)];
const C = (st, id) => st.changes[id];
const kids = (st, id) => Object.values(st.changes).filter((c) => c.parents.includes(id)).map((c) => c.id);
function ancestors(st, id) {
  const seen = new Set(), stack = [...((C(st, id) || {}).parents || [])];
  while (stack.length) { const p = stack.pop(); if (seen.has(p) || !st.changes[p]) continue; seen.add(p); stack.push(...C(st, p).parents); }
  return seen;
}
function descendants(st, id) {
  const seen = new Set(), stack = kids(st, id);
  while (stack.length) { const k = stack.pop(); if (seen.has(k)) continue; seen.add(k); stack.push(...kids(st, k)); }
  return seen;
}
const isAnc = (st, a, b) => ancestors(st, b).has(a);
const bookmarkOf = (st, id) => Object.keys(st.bookmarks).find((k) => st.bookmarks[k] === id);
const wsOf = (st, id) => Object.keys(st.wc).find((w) => st.wc[w] === id);
const nm = (st, id) => bookmarkOf(st, id) || id;
const conflicted = (st, id) => C(st, id).needs.some((n) => !st.changes[n] || !isAnc(st, n, id));
function fail(msg, quiet) { const e = new Error(msg); e.quiet = !!quiet; throw e; }
function mustRewrite(st, ids) { for (const id of ids) if (C(st, id).immut) fail(nm(st, id) + ' is immutable'); }
function inner(st, S) {
  const memo = {};
  const near = (id) => {
    if (memo[id]) return memo[id];
    const r = [];
    for (const p of C(st, id).parents) { if (!st.changes[p]) continue; if (S.has(p)) r.push(p); else r.push(...near(p)); }
    return (memo[id] = uniq(r));
  };
  const res = {}; for (const s of S) res[s] = near(s); return res;
}
function headsOf(st, Sarr) { const S = new Set(Sarr), inn = inner(st, S); return Sarr.filter((s) => !Sarr.some((o) => inn[o].includes(s))); }
function rootsOf(st, Sarr) { const S = new Set(Sarr), inn = inner(st, S); return Sarr.filter((s) => inn[s].length === 0); }
function detach(st, S) {
  const memo = {};
  const outside = (id) => {
    if (memo[id]) return memo[id];
    const r = [];
    for (const p of C(st, id).parents) { if (S.has(p)) r.push(...outside(p)); else r.push(p); }
    return (memo[id] = uniq(r));
  };
  for (const s of S) outside(s);
  for (const c of Object.values(st.changes)) {
    if (!S.has(c.id) && c.parents.some((p) => S.has(p))) c.parents = uniq(c.parents.flatMap((p) => S.has(p) ? outside(p) : [p]));
  }
  return outside;
}
function acyclic(st) {
  const seen = {};
  const visit = (id) => { if (seen[id] === 1) fail('That would put a change on top of itself'); if (seen[id] === 2) return; seen[id] = 1; for (const p of C(st, id).parents) if (st.changes[p]) visit(p); seen[id] = 2; };
  Object.keys(st.changes).forEach(visit);
}

/* ---------------- operations ---------------- */
function rebaseR(st, Sarr, dest) {
  const S = new Set(Sarr);
  const targets = [...(dest.onto || []), ...(dest.after || []), ...(dest.before || [])];
  for (const t of targets) { if (S.has(t)) fail('onto itself', true); if (!st.changes[t]) fail('That change is gone'); }
  mustRewrite(st, Sarr);
  const inn = inner(st, S);
  detach(st, S);
  const roots = Sarr.filter((s) => !inn[s].length);
  Sarr.forEach((s) => { if (inn[s].length) C(st, s).parents = inn[s]; });
  const heads = Sarr.filter((s) => !Sarr.some((o) => inn[o].includes(s)));
  if (dest.onto) roots.forEach((r) => { C(st, r).parents = dest.onto.slice(); });
  else if (dest.after) {
    const A = dest.after[0], B = dest.before && dest.before[0];
    roots.forEach((r) => { C(st, r).parents = [A]; });
    const ks = B ? [B] : kids(st, A).filter((k) => !S.has(k));
    for (const k of ks) { if (C(st, k).immut) fail(nm(st, k) + ' is immutable'); C(st, k).parents = uniq(C(st, k).parents.flatMap((p) => p === A ? heads : [p])); }
  } else if (dest.before) {
    const B = C(st, dest.before[0]);
    if (B.immut) fail(nm(st, B.id) + ' is immutable');
    roots.forEach((r) => { C(st, r).parents = B.parents.slice(); });
    B.parents = heads.slice();
  }
  acyclic(st);
}
function abandon(st, Sarr) {
  const S = new Set(Sarr);
  mustRewrite(st, Sarr);
  for (const s of Sarr) { const w = wsOf(st, s); if (w) fail(w + '@ is a working copy'); }
  detach(st, S);
  Sarr.forEach((s) => { delete st.changes[s]; });
  for (const b of Object.keys(st.bookmarks)) if (S.has(st.bookmarks[b])) delete st.bookmarks[b];
}
function squashMsg(st, Sarr, T) {
  if (C(st, T).desc) return '-u';
  const S = new Set(Sarr), d = rowsOf(st).filter((id) => S.has(id)).reverse().map((id) => C(st, id).desc).find(Boolean);
  return d ? "-m '" + d.replace(/'/g, "'\\''") + "'" : '-u';
}
function squash(st, Sarr, T, newIds) {
  const S = new Set(Sarr);
  if (S.has(T)) fail('into itself', true);
  mustRewrite(st, [...Sarr, T]);
  for (const s of Sarr) { const w = wsOf(st, s); if (w && w !== 'default') fail(w + "@ is another workspace's working copy"); }
  const tc = C(st, T);
  const order = rowsOf(st).filter((id) => S.has(id)).reverse();
  if (!tc.desc) tc.desc = order.map((id) => C(st, id).desc).find(Boolean) || '';
  tc.empty = false;
  const allNeeds = uniq([...tc.needs, ...Sarr.flatMap((s) => C(st, s).needs)]).filter((n) => n !== T && !S.has(n));
  let newWc = null;
  const outside = detach(st, S);
  if (S.has(st.wc.default)) newWc = outside(st.wc.default);
  tc.needs = allNeeds;
  for (const c of Object.values(st.changes)) c.needs = uniq(c.needs.map((n) => S.has(n) ? T : n)).filter((n) => n !== c.id);
  for (const b of Object.keys(st.bookmarks)) if (S.has(st.bookmarks[b])) st.bookmarks[b] = T;
  Sarr.forEach((s) => { delete st.changes[s]; });
  if (newWc) { const id = newIds[0]; st.changes[id] = P(id, '', 'Priya Raman', 'Just now', newWc.slice(), { empty: true, t: st.nextT++ }); st.wc.default = id; }
  acyclic(st);
}
function mergeInto(st, Sarr, T) {
  if (Sarr.includes(T)) fail('into itself', true);
  mustRewrite(st, [T]);
  const heads = headsOf(st, Sarr);
  for (const h of heads) {
    if (isAnc(st, T, h)) fail(nm(st, h) + ' is already on top of ' + nm(st, T));
    if (isAnc(st, h, T) || C(st, T).parents.includes(h)) fail(nm(st, T) + ' already has ' + nm(st, h));
  }
  C(st, T).parents = uniq([...C(st, T).parents, ...heads]);
  acyclic(st);
}
function newChange(st, parents, id) {
  for (const a of parents) for (const b of parents) if (a !== b && isAnc(st, a, b)) fail(nm(st, b) + ' already has ' + nm(st, a));
  const old = C(st, st.wc.default);
  st.changes[id] = P(id, '', 'Priya Raman', 'Just now', parents.slice(), { empty: true, t: st.nextT++ });
  st.wc.default = id;
  if (old && old.empty && !old.desc && !kids(st, old.id).length) delete st.changes[old.id];
}
function duplicate(st, Sarr, T, newIds) {
  const S = new Set(Sarr), inn = inner(st, S);
  if (T && S.has(T)) fail('onto itself', true);
  const order = rowsOf(st).filter((id) => S.has(id)).reverse();
  const map = {}; order.forEach((s, i) => { map[s] = newIds[i]; });
  for (const s of order) {
    const c = C(st, s);
    const parents = inn[s].length ? inn[s].map((p) => map[p]) : (T ? [T] : c.parents.slice());
    st.changes[map[s]] = P(map[s], c.desc, c.author, 'Just now', parents, { needs: c.needs.map((n) => map[n] || n), t: st.nextT++ });
  }
}
function setBookmark(st, name, T) { if (st.bookmarks[name] === T) fail('already there', true); st.bookmarks[name] = T; }

const sig = (c) => c.parents.join(',') + '|' + c.desc + '|' + c.needs.join(',');
function apply(st0, op) {
  const st = clone(st0);
  const extra = [];
  switch (op.kind) {
    case 'move': rebaseR(st, op.S, { onto: [op.T] }); break;
    case 'insert': rebaseR(st, op.S, op.A && op.B ? { after: [op.A], before: [op.B] } : op.A ? { after: [op.A] } : { before: [op.B] }); break;
    case 'squash': squash(st, op.S, op.T, op.newIds); extra.push(op.T); break;
    case 'mergeInto': mergeInto(st, op.S, op.T); break;
    case 'new': newChange(st, op.parents, op.newIds[0]); break;
    case 'dup': duplicate(st, op.S, op.T, op.newIds); break;
    case 'abandon': abandon(st, op.S); break;
    case 'bookmark': setBookmark(st, op.name, op.T); break;
  }
  const changed = new Set(extra.filter((id) => st.changes[id]));
  for (const id in st.changes) if (!st0.changes[id] || sig(st0.changes[id]) !== sig(st.changes[id])) changed.add(id);
  const touched = new Set(changed);
  for (const id of changed) for (const d of descendants(st, id)) touched.add(d);
  for (const id in st0.changes) if (!st.changes[id]) touched.add(id);
  if (op.kind === 'bookmark') touched.add('bookmark:' + op.name);
  for (const b of Object.keys(st0.bookmarks)) if (st0.bookmarks[b] !== st.bookmarks[b]) touched.add('bookmark:' + b);
  for (const id of touched) if (st.changes[id]) st.ver[id] = (st.ver[id] || 0) + 1;
  return { st, touched };
}
const sameShape = (a, b) => Object.keys(a.changes).length === Object.keys(b.changes).length &&
  Object.keys(a.changes).every((id) => b.changes[id] && sig(a.changes[id]) === sig(b.changes[id])) &&
  JSON.stringify(a.bookmarks) === JSON.stringify(b.bookmarks);

/* ---------------- ids, revsets and words ---------------- */
const ALPHA = 'klmnopqrstuvwxyz';
let idSeed = 2463534242 | 0;
function freshId() {
  let s = '';
  for (let i = 0; i < 8; i++) { idSeed ^= idSeed << 13; idSeed ^= idSeed >>> 17; idSeed ^= idSeed << 5; s += ALPHA[(idSeed >>> 8) & 15]; }
  return s;
}
function prefixes(st) {
  const ids = Object.keys(st.changes), out = {};
  for (const id of ids) { let n = 1; while (ids.some((o) => o !== id && o.slice(0, n) === id.slice(0, n))) n++; out[id] = n; }
  return out;
}
const sh = (id) => id.slice(0, 4);
function revset(st, Sarr) {
  if (Sarr.length >= 3) {
    const rows = rowsOf(st).filter((id) => Sarr.includes(id));
    const chain = rows.every((id, i) => i === rows.length - 1 || (C(st, id).parents.length === 1 && C(st, id).parents[0] === rows[i + 1]));
    if (chain) return sh(rows[rows.length - 1]) + '::' + sh(rows[0]);
  }
  const r = Sarr.map(sh).join(' | ');
  return Sarr.length > 1 ? "'" + r + "'" : r;
}
const othersOn = (st, id, S) => kids(st, id).filter((k) => !S.includes(k)).length;
const what = (Sarr) => Sarr.length > 1 ? Sarr.length + ' changes' : Sarr[0];
function describe(st, op) {
  const S = op.S || [];
  switch (op.kind) {
    case 'move': return { title: 'Moved ' + what(S) + ' onto ' + nm(st, op.T), cmd: 'jj rebase -r ' + revset(st, S) + ' -o ' + sh(op.T) };
    case 'insert': return op.A && op.B
      ? { title: 'Moved ' + what(S) + ' between ' + nm(st, op.A) + ' and ' + nm(st, op.B), cmd: 'jj rebase -r ' + revset(st, S) + ' -A ' + sh(op.A) + ' -B ' + sh(op.B) }
      : op.A ? { title: 'Moved ' + what(S) + ' onto ' + nm(st, op.A) + (othersOn(st, op.A, S) ? ', under what was on it' : ''), cmd: 'jj rebase -r ' + revset(st, S) + ' -A ' + sh(op.A) }
      : { title: 'Moved ' + what(S) + ' under ' + nm(st, op.B), cmd: 'jj rebase -r ' + revset(st, S) + ' -B ' + sh(op.B) };
    case 'squash': return { title: 'Squashed ' + what(S) + ' into ' + nm(st, op.T), cmd: 'jj squash --from ' + revset(st, S) + ' --into ' + sh(op.T) + ' ' + squashMsg(st, S, op.T) };
    case 'mergeInto': { const h = headsOf(st, S); return { title: 'Merged ' + what(h) + ' into ' + nm(st, op.T), cmd: "jj rebase -s " + sh(op.T) + " -o '" + sh(op.T) + '- | ' + h.map(sh).join(' | ') + "'" }; }
    case 'new': return op.parents.length > 1
      ? { title: 'Started a merge of ' + op.parents.map((p) => nm(st, p)).join(' and '), cmd: 'jj new ' + op.parents.map(sh).join(' ') }
      : { title: 'Started a new change on ' + nm(st, op.parents[0]), cmd: 'jj new ' + sh(op.parents[0]) };
    case 'dup': return { title: op.T ? 'Duplicated ' + what(S) + ' onto ' + nm(st, op.T) : 'Duplicated ' + what(S), cmd: 'jj duplicate ' + revset(st, S) + (op.T ? ' -o ' + sh(op.T) : '') };
    case 'abandon': return { title: 'Abandoned ' + what(S), cmd: 'jj abandon ' + revset(st, S) };
    case 'bookmark': return { title: 'Moved ' + op.name + ' to ' + op.T, cmd: 'jj bookmark set ' + op.name + ' -r ' + sh(op.T) + ' --allow-backwards' };
  }
  return { title: '', cmd: '' };
}
function plainVerb(st, op) {
  const S = op.S || [], T = op.T || op.A;
  const n = S.length > 1 ? S.length + ' changes' : (S[0] || '');
  switch (op.kind) {
    case 'move': return 'Move ' + n + ' onto ' + nm(st, T);
    case 'insert': return op.A && op.B ? 'Move ' + n + ' between ' + nm(st, op.A) + ' and ' + nm(st, op.B)
      : op.A ? 'Move ' + n + ' onto ' + nm(st, op.A) + (othersOn(st, op.A, S) ? ", under what's on it" : '') : 'Move ' + n + ' under ' + nm(st, op.B);
    case 'squash': return 'Squash ' + n + ' into ' + nm(st, T);
    case 'mergeInto': return 'Merge ' + n + ' into ' + nm(st, T);
    case 'new': return 'New merge change on ' + op.parents.map((p) => nm(st, p)).join(' and ');
    case 'dup': return 'Duplicate ' + n + ' onto ' + nm(st, T);
    case 'bookmark': return 'Move ' + op.name + ' to ' + (nm(st, T) === op.name ? T : nm(st, T));
  }
  return '';
}
function explain(st, op) {
  switch (op.kind) {
    case 'move': return 'The gap it leaves closes, and it starts a line of its own there.';
    case 'insert': return op.A && op.B ? 'It slots into the line, so ' + nm(st, op.B) + " and what's above it end up on top of it."
      : op.A ? (othersOn(st, op.A, op.S) ? 'Everything that was on that change moves on top of the selection.' : 'It goes on top of that change.')
      : nm(st, op.B) + ' moves on top of the selection, which takes its old place.';
    case 'squash': return 'The selection goes away, and its edits and bookmarks go into the target.';
    case 'mergeInto': return 'The target gets another parent. The dragged changes stay where they are.';
    case 'new': return 'The new change becomes the working copy. Nothing that exists is rewritten.';
    case 'dup': return 'The copies get new change IDs. The originals stay where they are.';
    case 'bookmark': return 'Only the bookmark moves. No change is rewritten.';
  }
  return '';
}

/* ---------------- history order and graph ---------------- */
function rowsOf(st) {
  const ids = Object.keys(st.changes), indeg = {};
  ids.forEach((id) => { indeg[id] = 0; });
  ids.forEach((id) => C(st, id).parents.forEach((p) => { if (p in indeg) indeg[p]++; }));
  const stack = ids.filter((id) => !indeg[id]).sort((a, b) => C(st, a).t - C(st, b).t), out = [];
  while (stack.length) {
    const id = stack.pop(); out.push(id);
    const ps = C(st, id).parents;
    for (let i = ps.length - 1; i >= 0; i--) { const p = ps[i]; if (p in indeg && --indeg[p] === 0) stack.push(p); }
  }
  return out;
}
function layout(st) {
  const rows = rowsOf(st), lanes = [], color = [];
  let nc = 0, width = 1;
  const free = () => { let j = lanes.indexOf(null); if (j < 0) { j = lanes.length; lanes.push(null); } return j; };
  const out = rows.map((id) => {
    const before = lanes.slice(), bcol = color.slice();
    let col = lanes.indexOf(id);
    if (col < 0) { col = free(); color[col] = nc++ % 5; }
    lanes.forEach((v, j) => { if (v === id && j !== col) lanes[j] = null; });
    const ps = C(st, id).parents.filter((p) => st.changes[p]), plan = [];
    if (!ps.length) lanes[col] = null;
    else {
      const j0 = lanes.indexOf(ps[0]);
      if (j0 >= 0 && j0 !== col) { lanes[col] = null; plan.push(j0); } else { lanes[col] = ps[0]; plan.push(col); }
      for (const p of ps.slice(1)) { let j = lanes.indexOf(p); if (j < 0) { j = free(); lanes[j] = p; color[j] = nc++ % 5; } plan.push(j); }
    }
    width = Math.max(width, lanes.length, col + 1);
    return { id, col, c: color[col], before, bcol, after: lanes.slice(), acol: color.slice(), plan };
  });
  return { rows, out, width };
}
const curve = (x1, y1, x2, y2) => x1 === x2 ? 'M' + x1 + ' ' + y1 + 'V' + y2 : 'M' + x1 + ' ' + y1 + 'C' + x1 + ' ' + (y1 + y2) / 2 + ' ' + x2 + ' ' + (y1 + y2) / 2 + ' ' + x2 + ' ' + y2;
function rowPaths(r, rowH, lane, gx) {
  // one row's share of the graph, one path per lane colour, in the row's own coordinates
  const g = ['', '', '', '', ''], x = (j) => gx + j * lane, ym = rowH / 2;
  r.before.forEach((v, j) => { if (v == null) return; const k = v === r.id ? r.col : j; g[r.bcol[j]] += curve(x(j), 0, x(k), ym); });
  r.after.forEach((v, j) => {
    if (v == null) return;
    if (r.plan.includes(j)) g[j === r.col || r.plan[0] === j ? r.c : r.acol[j]] += curve(x(r.col), ym, x(j), rowH);
    if (r.before[j] === v && v !== r.id) g[r.acol[j]] += 'M' + x(j) + ' ' + ym + 'V' + rowH;
  });
  return g.map((d) => d || 'M0 0');
}
const nodeKind = (st, id) => conflicted(st, id) ? 'conf' : id === st.wc.default ? 'wc' : C(st, id).immut ? 'imm' : 'dot';

/* ---------------- the window's state ---------------- */
function model() {
  return { ops: [], redo: [], info: [], state: base(), sel: new Set(), anchor: null, msg: null, flash: new Set(),
    preview: 'graph', dark: DARK0, drag: null, press: null, menu: null, L: null, showActs: false, histRight: HX0 + 900 };
}
function replay(m) {
  let st = base(); m.info = [];
  for (const op of m.ops) {
    try { const r = apply(st, op); m.info.push({ op, ok: true, touched: r.touched, d: describe(st, op) }); st = r.st; }
    catch (e) { m.info.push({ op, ok: false, why: e.message, touched: new Set(), d: describe(st, op) }); }
  }
  m.state = st;
  for (const id of [...m.sel]) if (!m.state.changes[id]) m.sel.delete(id);
}
const deletable = (m, i) => m.info[i].ok && !m.info.slice(i + 1).some((j) => [...j.touched].some((t) => m.info[i].touched.has(t)));
const stale = (st) => (st.ver[st.wc['storm-digest']] || 0) > 0;
function commit(m, op, after) {
  op.at = op.at || Date.now();
  const st0 = m.state;
  m.ops.push(op); m.redo = [];
  replay(m);
  const last = m.info[m.info.length - 1];
  if (!last.ok) { m.ops.pop(); replay(m); m.msg = { text: last.why, bad: true }; return; }
  const newConf = Object.keys(m.state.changes).filter((id) => conflicted(m.state, id) && !(st0.changes[id] && conflicted(st0, id)));
  m.msg = { text: last.d.title, undo: true, conf: newConf.length, stale: stale(m.state) && !stale(st0) };
  m.sel = new Set((after || []).filter((id) => m.state.changes[id]));
  m.anchor = [...m.sel][0] || null;
  m.flash = new Set(last.touched);
}
function undo(m) {
  if (!m.ops.length) return;
  const d = m.info[m.ops.length - 1].d;
  m.redo.push(m.ops.pop()); replay(m);
  m.msg = { text: 'Undid: ' + d.title }; m.flash = new Set();
}
function redoOp(m) {
  if (!m.redo.length) return;
  m.ops.push(m.redo.pop()); replay(m);
  m.msg = { text: m.info[m.info.length - 1].d.title, undo: true };
}
function deleteOp(m, i) {
  const d = m.info[i].d;
  m.ops.splice(i, 1); m.redo = []; replay(m);
  m.msg = { text: 'Deleted: ' + d.title }; m.flash = new Set();
}
function undoTo(m, i) {
  const n = m.ops.length - i;
  m.ops.splice(i); m.redo = []; replay(m);
  m.msg = { text: 'Undid ' + n + ' operations' }; m.flash = new Set();
}
function ago(t) { const s = Math.round((Date.now() - t) / 1000); return s < 50 ? 'now' : Math.round(s / 60) + ' min'; }

/* ---------------- what a drop would do ---------------- */
function trial(m, op) {
  try {
    if (op.kind === 'dup' || op.kind === 'squash') op.newIds = op.newIds || op.S.map(() => freshId());
    if (op.kind === 'new') op.newIds = op.newIds || [freshId()];
    const r = apply(m.state, op), st = m.state;
    if (sameShape(r.st, st)) return { ok: false, quiet: true };
    const conf = Object.keys(r.st.changes).filter((id) => conflicted(r.st, id) && !(st.changes[id] && conflicted(st, id)));
    const merges = Object.keys(r.st.changes).filter((id) => st.changes[id] && C(r.st, id).parents.length > 1 && C(r.st, id).parents.length > C(st, id).parents.length);
    return { ok: true, op, next: r.st, touched: r.touched, conf, merges, stale: stale(r.st) && !stale(st) };
  } catch (e) { return { ok: false, quiet: e.quiet, why: e.message }; }
}
function rowActions(m, S, T) {
  return [
    { key: 'move', label: 'Move onto', op: { kind: 'move', S, T } },
    { key: 'squash', label: 'Squash into', op: { kind: 'squash', S, T } },
    { key: 'mergeInto', label: 'Merge into', op: { kind: 'mergeInto', S, T } },
    { key: 'new', label: 'New merge change with', op: { kind: 'new', parents: uniq([T, ...headsOf(m.state, S)]) } },
    { key: 'dup', label: 'Duplicate onto', op: { kind: 'dup', S, T } },
  ].map((a) => Object.assign(a, { res: trial(m, a.op) }));
}
const dropKeys = { squash: '⇧', mergeInto: '⌘', dup: '⌥' };
const keyAction = (k) => k.alt ? 'dup' : k.shift ? 'squash' : k.meta ? 'mergeInto' : 'move';
function hitTest(m, hx, hy, hw) {
  const rows = m.L.rows;
  if (hx < 0 || hx > hw || hy < -10 || hy > rows.length * ROW + 6) return null;
  if (m.drag.kind === 'bookmark') { const i = Math.floor(hy / ROW); return rows[i] ? { zone: 'on', row: rows[i] } : null; }
  if (hy < 0) return { zone: 'edge', side: 'top', row: rows[0], i: 0 };
  const i = Math.min(rows.length - 1, Math.floor(hy / ROW)), off = hy - i * ROW;
  if (off < 8) return { zone: 'edge', side: 'top', row: rows[i], i };
  if (off > 20) return { zone: 'edge', side: 'bottom', row: rows[i], i };
  return { zone: 'on', row: rows[i] };
}
function decide(m, t, k) {
  if (!t) return null;
  const st = m.state, drag = m.drag;
  if (drag.kind === 'bookmark') {
    const res = trial(m, { kind: 'bookmark', name: drag.name, T: t.row, S: [] });
    return { t, res, words: res.ok ? plainVerb(st, res.op) : '' };
  }
  if (t.zone === 'edge') {
    // the bottom edge of a row puts the selection right under it, the top edge right on top of it;
    // when the neighbouring row is on the same line, both mean between the two
    const S = drag.S, rows = m.L.rows;
    let A = null, B = null;
    if (t.side === 'bottom') {
      B = t.row; const below = rows[t.i + 1], ps = C(st, B).parents;
      if (below && ps.length === 1 && ps[0] === below) A = below;
    } else {
      A = t.row; const above = rows[t.i - 1], ks = kids(st, A).filter((x) => !S.includes(x));
      if (above && ks.length === 1 && ks[0] === above) B = above;
    }
    if ((A && S.includes(A)) || (B && S.includes(B))) return null;
    const res = trial(m, { kind: 'insert', S, A, B });
    return { t, res, words: res.ok ? plainVerb(st, res.op) : '' };
  }
  if (drag.S.includes(t.row)) return null;
  const acts = rowActions(m, drag.S, t.row);
  if (!(k.alt || k.shift || k.meta)) {
    const ok = acts.filter((a) => a.res.ok);
    if (!ok.length) return { t, acts, res: acts[0].res, words: '' };
    return { t, acts, res: ok[0].res, words: 'Let go to choose: ' + ok.map((a) => a.label.split(' ')[0].toLowerCase()).join(', '), choose: true };
  }
  const a = acts.find((x) => x.key === keyAction(k));
  return { t, acts, res: a.res, words: a.res.ok ? plainVerb(st, a.res.op) : '', key: a.key };
}
function decideNow(m) {
  const d = m.drag, key = JSON.stringify([d.t, d.mods]);
  if (d.key !== key) { d.key = key; d.d = decide(m, d.t, d.mods); }
  return d.d;
}

/* ---------------- dragging ---------------- */
const orderedSel = (m) => m.L.rows.filter((id) => m.sel.has(id));
function startDrag(m) {
  const p = m.press;
  m.drag = p.badge ? { kind: 'bookmark', name: p.badge, S: [] } : { kind: 'changes', S: orderedSel(m) };
  m.drag.mods = p.mods;
}
function moveDrag(m, g, mods) {
  const d = m.drag;
  if (g) { d.x = g.x; d.y = g.y; d.t = hitTest(m, g.hx, g.hy, g.hw); m.histRight = g.histRight; }
  if (mods) d.mods = mods;
  decideNow(m);
}
function endDrag(m) { m.drag = null; }
function selectionAfter(op) {
  switch (op.kind) {
    case 'move': case 'insert': return op.S;
    case 'squash': case 'mergeInto': return [op.T];
    case 'new': case 'dup': return op.newIds;
    case 'bookmark': return [op.T];
  }
  return [];
}
function drop(m, g) {
  const d = m.drag.d;
  if (!d) { endDrag(m); return; }
  if (d.choose) { m.drag.hide = true; openDropMenu(m, g.x, g.y, d); return; }
  if (!d.res.ok) { endDrag(m); return; }
  const op = d.res.op;
  endDrag(m);
  commit(m, op, selectionAfter(op));
}

/* ---------------- menus ---------------- */
function openMenu(m, x, y, items, onClose) {
  closeMenu(m);
  m.menu = { x, y, items, on: items.findIndex((i) => i.label && !i.off), onClose };
}
function pick(m, i) {
  const ms = m.menu, it = ms && ms.items[i];
  if (!it || it.off || !it.label) return;
  m.menu = null;
  if (ms.onClose) ms.onClose(true);
  it.run();
}
function closeMenu(m) { if (!m.menu) return; const ms = m.menu; m.menu = null; if (ms.onClose) ms.onClose(false); }
function menuKey(m, e) {
  if (!m.menu) return false;
  const live = m.menu.items.map((it, i) => it.label && !it.off ? i : -1).filter((i) => i >= 0);
  if (e.key === 'Escape') { closeMenu(m); return true; }
  if (e.key === 'Enter') { pick(m, m.menu.on); return true; }
  if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
    const k = live.indexOf(m.menu.on), n = e.key === 'ArrowDown' ? k + 1 : k - 1;
    m.menu.on = live[(n + live.length) % live.length];
  }
  return true;
}
function openDropMenu(m, x, y, d) {
  const keep = m.drag, T = d.t.row, st = m.state;
  const items = [{ head: 'Drop ' + (keep.S.length > 1 ? keep.S.length + ' changes' : nm(st, keep.S[0])) + ' on ' + nm(st, T) }];
  for (const a of d.acts) {
    const label = a.key === 'new' ? 'New merge change with ' + nm(st, T) : a.label + ' ' + nm(st, T);
    items.push({ label, key: dropKeys[a.key] || '', off: !a.res.ok, why: a.res.ok ? describe(st, a.res.op).cmd : a.res.why || '', run: () => commit(m, a.res.op, selectionAfter(a.res.op)) });
    if (a.key === 'squash' || a.key === 'new') items.push({ sep: true });
  }
  items.push({ label: 'Cancel', key: 'esc', run: () => {} });
  openMenu(m, x, y, items, () => endDrag(m));
}
function descendantsWithin(m, S, root) {
  let n = 1; const set = new Set(S), seen = new Set(), stack = kids(m.state, root).filter((k) => set.has(k));
  while (stack.length) { const k = stack.pop(); if (seen.has(k)) continue; seen.add(k); n++; stack.push(...kids(m.state, k).filter((x) => set.has(x))); }
  return n;
}
function openRowMenu(m, x, y) {
  const S = orderedSel(m); if (!S.length) return;
  const st = m.state, one = S.length === 1, items = [{ head: one ? nm(st, S[0]) : S.length + ' changes' }];
  const heads = headsOf(st, S), nw = trial(m, { kind: 'new', parents: heads });
  items.push({ label: heads.length > 1 ? 'New merge change' : 'New change here', off: !nw.ok, why: nw.why || '', run: () => commit(m, nw.op, nw.op.newIds) });
  let sq;
  if (one) {
    const p = C(st, S[0]).parents;
    sq = p.length === 1 ? trial(m, { kind: 'squash', S, T: p[0] }) : { ok: false, why: 'It has more than one parent' };
    items.push({ label: 'Squash into parent', off: !sq.ok, why: sq.why || '', run: () => commit(m, sq.op, [sq.op.T]) });
  } else {
    const roots = rootsOf(st, S), chain = roots.length === 1 && headsOf(st, S).length === 1 && S.length === descendantsWithin(m, S, roots[0]);
    sq = chain ? trial(m, { kind: 'squash', S: S.filter((s) => s !== roots[0]), T: roots[0] }) : { ok: false, why: 'Select changes on one line' };
    items.push({ label: 'Squash together', off: !sq.ok, why: sq.why || '', run: () => commit(m, sq.op, [sq.op.T]) });
  }
  const dp = trial(m, { kind: 'dup', S, T: null });
  items.push({ label: 'Duplicate', key: '⌘D', off: !dp.ok, why: '', run: () => commit(m, dp.op, dp.op.newIds) });
  items.push({ label: "Select what's on top", key: '⌥-click', why: '', run: () => { S.forEach((s) => descendants(st, s).forEach((x) => m.sel.add(x))); } });
  items.push({ sep: true });
  const ab = trial(m, { kind: 'abandon', S });
  items.push({ label: one ? 'Abandon this change' : 'Abandon ' + S.length + ' changes', key: '⌫', danger: true, off: !ab.ok, why: ab.why || '', run: () => commit(m, ab.op, []) });
  openMenu(m, x, y, items);
}

/* ---------------- the moment each board opens at ---------------- */
function scene(m, s) {
  m.L = layout(m.state);
  const none = { alt: false, shift: false, meta: false };
  const at = (row, dy) => ({ x: HX0 + 430, y: HY0 + m.L.rows.indexOf(row) * ROW + dy });
  const edge = (row, side) => ({ zone: 'edge', side, row, i: m.L.rows.indexOf(row) });
  const on = (row) => ({ zone: 'on', row });
  const dragTo = (S, t, mods, row, dy) => {
    m.sel = new Set(S); m.anchor = S[0];
    m.drag = { kind: 'changes', S: orderedSel(m), mods, t };
    const p = at(row, dy); m.drag.x = p.x; m.drag.y = p.y;
    decideNow(m);
    return p;
  };
  if (s === 'edge') dragTo(['nzsmuvlw'], edge('kxwlpyoq', 'bottom'), none, 'kxwlpyoq', 25);
  else if (s === 'menu') { const p = dragTo(['oswtkqym'], on('wvzqnmko'), none, 'wvzqnmko', 14); m.drag.hide = true; openDropMenu(m, p.x, p.y, m.drag.d); }
  else if (s === 'key') dragTo(['kxwlpyoq', 'nzsmuvlw', 'tqoyxrkp'], on('rlvmtsun'), { alt: false, shift: true, meta: false }, 'rlvmtsun', 14);
  else if (s === 'two') dragTo(['yolkvrtm', 'oswtkqym'], edge('tqoyxrkp', 'top'), none, 'tqoyxrkp', 3);
  else if (s === 'log') {
    const ago = (min) => Date.now() - min * 60000;
    [{ kind: 'move', S: ['yolkvrtm'], T: 'zxntylmp', at: ago(9) },
     { kind: 'insert', S: ['nzsmuvlw'], A: null, B: 'kxwlpyoq', at: ago(7) },
     { kind: 'mergeInto', S: ['psunwqrx'], T: 'wvzqnmko', at: ago(4) },
     { kind: 'bookmark', name: 'feed-retries', S: [], T: 'oswtkqym', at: ago(1) }].forEach((op) => commit(m, op, []));
    m.flash = new Set(); m.sel = new Set(); m.showActs = true;
  }
}

/* ---------------- what the template draws ---------------- */
function nodeVals(st, r, id, lane, gx, half) {
  const k = nodeKind(st, id);
  return { isDot: k === 'dot', isWc: k === 'wc', isImm: k === 'imm', isConf: k === 'conf', nl: gx + r.col * lane - half, fc: 'f' + r.c, rc: 'rg r' + r.c };
}
function rowVals(m, L, pre) {
  const st = m.state, drag = m.drag, d = drag && drag.d, gw = GX + L.width * LANE + 6;
  const dragging = new Set(drag && drag.kind === 'changes' ? drag.S : []);
  const target = d && d.t.zone === 'on' ? d.t.row : null, targetOk = !!(d && (d.res.ok || d.choose));
  return L.out.map((r, i) => {
    const id = r.id, ch = C(st, id), s = m.sel.has(id);
    const up = i > 0 && m.sel.has(L.rows[i - 1]), dn = i < L.rows.length - 1 && m.sel.has(L.rows[i + 1]);
    let cls = 'row';
    if (s) cls += ' sel' + (up ? '' : ' st') + (dn ? '' : ' sb');
    if (dragging.has(id)) cls += ' dragging';
    if (target === id) cls += targetOk ? ' target' : ' nogo';
    if (m.flash.has(id)) cls += ' flash';
    const g = rowPaths(r, ROW, LANE, GX), badges = [];
    for (const w of Object.keys(st.wc)) if (st.wc[w] === id) badges.push({ name: w + '@', cls: 'bm ' + (w === 'default' ? 'ws' : 'ows'), bm: '', tip: w === 'default' ? 'This workspace' : "The agent's workspace" });
    for (const b of Object.keys(st.bookmarks)) if (st.bookmarks[b] === id) badges.push({ name: b, cls: 'bm', bm: b, tip: 'Drag to move this bookmark' });
    for (const t of Object.keys(st.tags)) if (st.tags[t] === id) badges.push({ name: t, cls: 'bm tag', bm: '', tip: 'Tag' });
    return Object.assign({ id, top: i * ROW, cls, gw, g0: g[0], g1: g[1], g2: g[2], g3: g[3], g4: g[4], badges,
      subj: ch.desc || 'No description', subjCls: ch.desc ? 'subj' : 'subj none', conf: conflicted(st, id),
      author: ch.author, date: ch.date, idp: id.slice(0, pre[id]), idr: id.slice(pre[id], 8) }, nodeVals(st, r, id, LANE, GX, 8));
  });
}
function miniVals(m, res) {
  const st = res.next, Lm = layout(st), rh = 15, lane = 10, gx = 9, left = gx + Lm.width * lane + 4;
  const moved = new Set([...(res.op.S || []), ...(res.op.newIds || []), res.op.kind === 'mergeInto' || res.op.kind === 'squash' ? res.op.T : null]);
  return { h: Lm.rows.length * rh, rows: Lm.out.map((r) => {
    const id = r.id, ch = C(st, id), g = rowPaths(r, rh, lane, gx);
    const bad = conflicted(st, id), hot = moved.has(id) || (res.touched.has(id) && !m.state.changes[id]);
    const bm = bookmarkOf(st, id);
    return Object.assign({ gw: left, g0: g[0], g1: g[1], g2: g[2], g3: g[3], g4: g[4], idt: id.slice(0, 4), idx: left, lx: left + 30,
      label: (bm ? bm + ' · ' : '') + (ch.desc || 'No description'), labCls: 'ml' + (bad ? ' badc' : hot ? ' hot' : '') }, nodeVals(st, r, id, lane, gx, 5.5));
  }) };
}
function previewVals(m) {
  const st = m.state, drag = m.drag, d = drag.d;
  const out = { title: drag.kind === 'bookmark' ? 'Moving a bookmark' : 'Dragging ' + (drag.S.length > 1 ? drag.S.length + ' changes' : 'a change'),
    say: '', sayCls: 'say', cmd: '', notes: [], lab: '', mini: null };
  if (!d) { out.notes.push({ text: 'Drop between two rows to put the selection there, or on a row for more choices.', cls: 'note' }); return out; }
  if (d.choose) {
    const ok = d.acts.filter((a) => a.res.ok), no = d.acts.filter((a) => !a.res.ok && !a.res.quiet);
    out.say = 'Let go to choose what happens with ' + nm(st, d.t.row);
    out.notes.push({ text: ok.map((a) => a.label + (dropKeys[a.key] ? '  ·  hold ' + dropKeys[a.key] : '')).join('\n'), cls: 'note' });
    if (no.length) out.notes.push({ text: 'Not here: ' + no.map((a) => a.label.toLowerCase() + ' (' + a.res.why + ')').join(', '), cls: 'note' });
    if (m.preview === 'graph' && ok.length) { out.lab = 'If you pick ' + ok[0].label.toLowerCase(); out.mini = miniVals(m, ok[0].res); }
    return out;
  }
  if (!d.res.ok) {
    out.say = d.res.quiet ? 'Nothing would change here' : "Can't drop here"; out.sayCls = 'say bad';
    if (d.res.why && !d.res.quiet) out.notes.push({ text: /immutable$/.test(d.res.why) ? d.res.why + ", so jj won't rewrite it." : d.res.why + '.', cls: 'note' });
    return out;
  }
  const res = d.res, op = res.op, next = res.next;
  out.say = d.words;
  out.cmd = describe(st, op).cmd;
  if (res.conf.length) out.notes.push({ cls: 'note bad', text: (res.conf.length > 1 ? res.conf.join(' and ') + ' would have conflicts' : res.conf[0] + ' would have a conflict') + '. jj records it and carries on, and moving it back clears it.' });
  if ((op.kind === 'insert' || op.kind === 'move') && res.merges.length) res.merges.forEach((id) => out.notes.push({ cls: 'note amb', text: nm(next, id) + ' becomes a merge of ' + C(next, id).parents.map((p) => nm(next, p)).join(' and ') + ', because the selection comes from separate lines.' }));
  if (res.stale) out.notes.push({ cls: 'note amb', text: "The agent's working copy in storm-digest@ would be rewritten, so that workspace goes stale until it updates." });
  out.notes.push({ cls: 'note', text: explain(st, op) });
  if (m.preview === 'graph') { out.lab = 'After the drop'; out.mini = miniVals(m, res); }
  return out;
}
function ghostVals(m) {
  const drag = m.drag;
  if (!drag || drag.hide) return { ghost: false, gL: 'auto', gR: 'auto', gT: 0, gCls: 'ghost', gBm: false, gBmName: '', gN: false, gNum: 0,
    gChg: false, gDesc: '', ga: '', gaCls: 'ga', gHasK: false, gk: '' };
  const d = drag.d, flip = drag.x + 14 + 300 > m.histRight;
  let ga = 'Not here', gaCls = 'ga bad';
  if (d && (d.choose || d.res.ok)) { ga = d.words; gaCls = 'ga'; }
  else if (d && !d.res.quiet) ga = "Can't: " + d.res.why;
  const first = drag.kind === 'changes' ? C(m.state, drag.S[0]) : null;
  const gk = drag.kind !== 'changes' || !d || d.t.zone !== 'on' ? '' : d.choose ? '⇧ squash   ⌘ merge into   ⌥ duplicate' : 'Let go of the key for the menu';
  return { ghost: true, gL: flip ? 'auto' : drag.x + 14 + 'px', gR: flip ? W - drag.x + 14 + 'px' : 'auto', gT: drag.y + 12,
    gCls: 'ghost' + (d && d.res && d.res.ok && d.res.op.kind === 'dup' && !d.choose ? ' copying' : ''),
    gBm: drag.kind === 'bookmark', gBmName: drag.name || '', gN: drag.S.length > 1, gNum: drag.S.length, gChg: drag.kind === 'changes',
    gDesc: first ? first.desc || 'No description' : '', ga, gaCls, gHasK: !!gk, gk };
}
function menuVals(m, c) {
  const mu = m.menu;
  if (!mu) return { menuShow: false, menuItems: [], menuX: 0, menuY: 0 };
  let h = 10;
  const items = mu.items.map((it, i) => {
    h += it.head ? 22 : it.sep ? 11 : 24;
    return { isHead: !!it.head, isSep: !!it.sep, isItem: !!it.label, label: it.head || it.label || '', key: it.key || '', why: it.why || '',
      cls: 'mi' + (i === mu.on ? ' on' : '') + (it.off ? ' off' : '') + (it.danger ? ' danger' : ''),
      enter: () => { if (!it.off && it.label && m.menu) { m.menu.on = i; c.forceUpdate(); } },
      pick: () => c.act(() => pick(m, i)) };
  });
  return { menuShow: true, menuItems: items, menuX: Math.max(6, Math.min(mu.x, W - 250)), menuY: Math.max(6, Math.min(mu.y, H - h - 6)) };
}
const TRIES = [
  { t: 'Reorder a stack', s: ['nzsmuvlw'], p: 'Drag “Give each plan its own burst size” onto the bottom edge of “Return how long to wait…”. It now sits under the change it built on, so it shows a conflict.' },
  { t: 'Move a run of changes', s: ['nzsmuvlw', 'tqoyxrkp', 'wvzqnmko'], p: 'Drop these three on “Report queue depth on the status page” and choose Move onto. They start a line of their own there.' },
  { t: 'Bring two lines together', s: ['psunwqrx'], p: 'Drag the digest change onto the working copy at the top and choose Merge into, or hold ⌘. The working copy gets a second parent.' },
  { t: 'Squash a run into one', s: ['kxwlpyoq', 'nzsmuvlw', 'tqoyxrkp'], p: 'Hold ⇧ and drop these three on “Count requests per station…”. Their edits go into it, without the menu.' },
  { t: 'Picks from two lines', s: ['yolkvrtm', 'oswtkqym'], p: 'Drag these two to the edge between the top two rows. They come from separate lines, so the working copy becomes a merge.' },
  { t: 'Take back one drop', s: [], p: 'Make two drops on different lines, then hover the older one in the Operation Log. When no later drop touched the same changes, it can go on its own.' },
];
function view(m, c) {
  const st = m.state, L = layout(st); m.L = L;
  const pre = prefixes(st), drag = m.drag, d = drag && drag.d;
  const wc = st.wc.default, wch = C(st, wc), mg = m.msg;
  const ins = d && d.t.zone === 'edge' && !(d.res.quiet && !d.res.ok) ? { show: true, top: (d.t.side === 'bottom' ? d.t.i + 1 : d.t.i) * ROW - 1, left: GX + L.out[d.t.i].col * LANE + 6, cls: 'ins' + (d.res.ok ? '' : ' bad') } : { show: false, top: 0, left: 0, cls: 'ins' };
  const log = [];
  for (let i = m.info.length - 1; i >= 0; i--) {
    const it = m.info[i], ok = deletable(m, i);
    log.push({ title: it.d.title, when: ago(it.op.at), cmd: it.d.cmd, del: ok, to: !ok, onDel: () => c.act(() => deleteOp(m, i)), onTo: () => c.act(() => undoTo(m, i)) });
  }
  const pv = drag ? previewVals(m) : null;
  return Object.assign({
    sheetCls: 'sheet th' + (m.dark ? ' dark' : ''), winCls: 'win th' + (m.dark ? ' dark' : ''),
    rows: rowVals(m, L, pre), histH: L.rows.length * ROW,
    insShow: ins.show, insTop: ins.top, insLeft: ins.left, insCls: ins.cls,
    wcP: wc.slice(0, pre[wc]), wcR: wc.slice(pre[wc], 8), wcDesc: wch.desc || 'No description', wcDescCls: wch.desc ? 'desc' : 'desc none',
    hasMsg: !!mg, msgText: mg ? mg.text : '', msgCls: 't' + (mg && mg.bad ? ' bad' : ''), msgConf: !!(mg && mg.conf), msgConfText: mg && mg.conf ? mg.conf + ' conflict' + (mg.conf > 1 ? 's' : '') : '',
    msgStale: !!(mg && mg.stale), msgUndo: !!(mg && mg.undo), stale: stale(st),
    showLog: !drag, showPv: !!drag, sideTitle: drag ? pv.title : 'Operation Log', sideSub: !drag && m.ops.length ? m.ops.length + ' this session' : '',
    opsCls: 'ops' + (m.showActs ? ' show' : ''), log, logEmpty: !m.ops.length,
    pvSay: pv ? pv.say : '', pvSayCls: pv ? pv.sayCls : 'say', pvHasSay: !!(pv && pv.say), pvCmd: pv ? pv.cmd : '', pvHasCmd: !!(pv && pv.cmd), pvNotes: pv ? pv.notes : [],
    pvMini: !!(pv && pv.mini), pvLab: pv ? pv.lab : '', mini: pv && pv.mini ? pv.mini.rows : [], miniH: pv && pv.mini ? pv.mini.h : 0,
    pvW: m.preview === 'words' ? 'on' : '', pvG: m.preview === 'graph' ? 'on' : '', pvWp: m.preview === 'words' ? 'true' : 'false', pvGp: m.preview === 'graph' ? 'true' : 'false',
    lkL: m.dark ? '' : 'on', lkD: m.dark ? 'on' : '', lkLp: m.dark ? 'false' : 'true', lkDp: m.dark ? 'true' : 'false',
    tries: TRIES.map((x) => ({ t: x.t, p: x.p, can: x.s.length > 0, pick: () => c.act(() => { m.sel = new Set(x.s.filter((id) => m.state.changes[id])); m.anchor = x.s[0]; }) })),
  }, ghostVals(m), menuVals(m, c), c.h);
}

class Component extends DCLogic {
  constructor(props) {
    super(props);
    this.m = model();
    this.timers = [];
    scene(this.m, SCENE);
    const m = this.m;
    this.act = (fn) => { fn(); this.after(); };
    this.h = {
      onDown: (e) => this.down(e), onMove: (e) => this.move(e), onUp: (e) => this.up(e), onCtx: (e) => this.ctx(e),
      onCancel: () => this.act(() => { if (m.drag && !m.menu) endDrag(m); m.press = null; }),
      onKey: (e) => this.key(e), onKeyUp: (e) => this.keyUp(e),
      onRootDown: (e) => { if (m.menu && !e.target.closest('.menu')) this.act(() => closeMenu(m)); },
      onUndo: () => this.act(() => undo(m)),
      setWords: () => this.act(() => { m.preview = 'words'; }), setGraph: () => this.act(() => { m.preview = 'graph'; }),
      setLight: () => this.act(() => { m.dark = false; }), setDark: () => this.act(() => { m.dark = true; }),
      reset: () => this.act(() => { m.ops = []; m.redo = []; m.sel = new Set(); m.msg = null; m.drag = null; m.menu = null; m.press = null; replay(m); }),
    };
  }
  componentWillUnmount() { this.timers.forEach((t) => clearTimeout(t)); this.timers = []; }
  after() {
    const m = this.m;
    if (m.flash.size) {
      const f = m.flash;
      this.timers.push(setTimeout(() => { if (this.m.flash === f) { this.m.flash = new Set(); this.forceUpdate(); } }, 900));
    }
    this.forceUpdate();
  }
  geo(e) {
    const hist = e.currentTarget, root = hist.closest('.sheet');
    const rr = root.getBoundingClientRect(), sc = rr.width / (root.offsetWidth || rr.width) || 1, hr = hist.getBoundingClientRect();
    return { x: (e.clientX - rr.left) / sc, y: (e.clientY - rr.top) / sc, hx: (e.clientX - hr.left) / sc, hy: (e.clientY - hr.top) / sc,
      hw: hist.offsetWidth, histRight: (hr.right - rr.left) / sc };
  }
  mods(e) { return { alt: e.altKey, shift: e.shiftKey, meta: e.metaKey }; }
  down(e) {
    const m = this.m;
    if (e.button !== 0) return;
    if (m.menu) closeMenu(m);
    const win = e.currentTarget.closest('.win');
    if (win && win.focus) win.focus({ preventScroll: true });
    const rowEl = e.target.closest('[data-id]');
    if (!rowEl) { m.sel = new Set(); this.after(); return; }
    const id = rowEl.getAttribute('data-id'), badgeEl = e.target.closest('[data-bm]'), badge = badgeEl ? badgeEl.getAttribute('data-bm') || '' : '';
    const meta = e.metaKey || e.ctrlKey;
    m.press = { id, x: e.clientX, y: e.clientY, badge, wasSel: m.sel.has(id), plain: !meta && !e.shiftKey && !e.altKey, mods: this.mods(e) };
    if (!badge) {
      if (meta) { if (m.sel.has(id)) { m.sel.delete(id); m.press.cancel = true; } else m.sel.add(id); m.anchor = id; }
      else if (e.shiftKey && m.anchor && m.state.changes[m.anchor]) { const a = m.L.rows.indexOf(m.anchor), b = m.L.rows.indexOf(id); m.sel = new Set(m.L.rows.slice(Math.min(a, b), Math.max(a, b) + 1)); }
      else if (e.altKey) { m.sel = new Set([id, ...descendants(m.state, id)]); m.anchor = id; }
      else if (!m.sel.has(id)) { m.sel = new Set([id]); m.anchor = id; }
    }
    try { e.currentTarget.setPointerCapture(e.pointerId); } catch (x) { /* not every pointer can be captured */ }
    e.preventDefault();
    this.after();
  }
  move(e) {
    const m = this.m;
    if (m.drag && !m.menu) { moveDrag(m, this.geo(e), this.mods(e)); this.forceUpdate(); return; }
    const p = m.press;
    if (!p || p.cancel || m.menu) return;
    if (Math.hypot(e.clientX - p.x, e.clientY - p.y) > 4 && (p.badge || m.sel.size)) { startDrag(m); moveDrag(m, this.geo(e), this.mods(e)); this.forceUpdate(); }
  }
  up(e) {
    const m = this.m;
    if (m.drag && !m.menu) { drop(m, this.geo(e)); m.press = null; this.after(); return; }
    const p = m.press;
    if (p && !m.drag && p.plain && p.wasSel && !p.badge) { m.sel = new Set([p.id]); m.anchor = p.id; }
    m.press = null;
    this.after();
  }
  ctx(e) {
    const m = this.m;
    e.preventDefault();
    const rowEl = e.target.closest('[data-id]');
    if (!rowEl) return;
    const id = rowEl.getAttribute('data-id');
    if (!m.sel.has(id)) { m.sel = new Set([id]); m.anchor = id; }
    const g = this.geo(e);
    openRowMenu(m, g.x, g.y);
    this.after();
  }
  key(e) {
    const m = this.m;
    if (menuKey(m, e)) { e.preventDefault(); this.after(); return; }
    if (m.drag) {
      if (e.key === 'Escape') { endDrag(m); e.preventDefault(); }
      else { m.drag.mods = this.mods(e); decideNow(m); }
      this.after(); return;
    }
    const cmd = e.metaKey || e.ctrlKey, k = (e.key || '').toLowerCase();
    if (cmd && k === 'z') { e.preventDefault(); if (e.shiftKey) redoOp(m); else undo(m); this.after(); return; }
    if (cmd && k === 'd') { e.preventDefault(); const S = orderedSel(m); if (!S.length) return; const r = trial(m, { kind: 'dup', S, T: null }); if (r.ok) commit(m, r.op, r.op.newIds); this.after(); return; }
    if (e.key === 'Backspace' || e.key === 'Delete') {
      e.preventDefault(); const S = orderedSel(m); if (!S.length) return;
      const r = trial(m, { kind: 'abandon', S });
      if (r.ok) commit(m, r.op, []); else m.msg = { text: "Can't abandon: " + r.why, bad: true };
      this.after(); return;
    }
    if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
      e.preventDefault();
      const rows = m.L.rows, S = orderedSel(m), cur = S.length ? rows.indexOf(e.key === 'ArrowDown' ? S[S.length - 1] : S[0]) : -1;
      const n = Math.max(0, Math.min(rows.length - 1, cur + (e.key === 'ArrowDown' ? 1 : -1)));
      if (e.shiftKey) m.sel.add(rows[n]); else { m.sel = new Set([rows[n]]); m.anchor = rows[n]; }
      this.after(); return;
    }
    if (e.key === 'Escape') { m.sel = new Set(); this.after(); }
  }
  keyUp(e) {
    const m = this.m;
    if (m.drag && !m.menu) { m.drag.mods = this.mods(e); decideNow(m); this.forceUpdate(); }
  }
  renderVals() { return view(this.m, this); }
}
"""


# ---------------------------------------------------------------- markup

def sc_if(value: str, body: str, hint: str = "false") -> str:
    return f'<sc-if value="{{{{{value}}}}}" hint-placeholder-val="{{{{ {hint} }}}}">{body}</sc-if>'


def sc_for(lst: str, item: str, body: str, count: int = 3) -> str:
    return f'<sc-for list="{{{{{lst}}}}}" as="{item}" hint-placeholder-count="{count}">{body}</sc-for>'


def node_svgs(p: str, cls: str, size: int, r_dot: float) -> str:
    """The four shapes a change can be drawn as; the row shows the one that fits."""
    box = f'class="{cls}" style="left:{{{{{p}.nl}}}}px" viewBox="0 0 16 16" aria-hidden="true"'
    return (
        sc_if(f"{p}.isDot", f'<svg {box}><circle class="{{{{{p}.fc}}}}" cx="8" cy="8" r="{r_dot}"></circle></svg>', "true")
        + sc_if(f"{p}.isWc", f'<svg {box}><circle class="{{{{{p}.rc}}}}" cx="8" cy="8" r="6.2"></circle>'
                f'<circle class="{{{{{p}.fc}}}}" cx="8" cy="8" r="2.8"></circle></svg>')
        + sc_if(f"{p}.isImm", f'<svg {box}><path class="{{{{{p}.fc}}}}" d="M8 3.3L12.7 8 8 12.7 3.3 8z"></path></svg>')
        + sc_if(f"{p}.isConf", f'<svg {box}><path class="cx" d="M4.5 4.5l7 7M11.5 4.5l-7 7"></path></svg>')
    )


def lane_paths(p: str, height: int) -> str:
    paths = "".join(f'<path class="s{i}" d="{{{{{p}.g{i}}}}}"></path>' for i in range(5))
    return f'<svg class="g" width="{{{{{p}.gw}}}}" height="{height}" aria-hidden="true">{paths}</svg>'


ROW_HTML = (
    '<div class="{{r.cls}}" style="top:{{r.top}}px" data-id="{{r.id}}">'
    + lane_paths("r", 28)
    + node_svgs("r", "node", 16, 4.3)
    + '<div class="cells" style="padding-left:{{r.gw}}px">'
    + sc_for("r.badges", "b", '<span class="{{b.cls}}" data-bm="{{b.bm}}" title="{{b.tip}}">{{b.name}}</span>', 1)
    + '<span class="{{r.subjCls}}">{{r.subj}}</span>'
    + sc_if("r.conf", '<span class="conf">⚠ Conflict</span>')
    + '<span class="who">{{r.author}}</span><span class="when">{{r.date}}</span>'
    + '<span class="cid mono"><b>{{r.idp}}</b>{{r.idr}}</span>'
    + "</div></div>"
)

MINI_ROW_HTML = (
    '<div class="mrow">'
    + lane_paths("q", 15)
    + node_svgs("q", "mnode", 11, 4.3)
    + '<span class="mid8 mono" style="left:{{q.idx}}px">{{q.idt}}</span>'
    + '<span class="{{q.labCls}}" style="left:{{q.lx}}px">{{q.label}}</span>'
    + "</div>"
)

OLD_OPS = (
    '<div class="opsep">Earlier</div>'
    '<div class="op old"><div class="ot">Snapshot of the working copy</div><div class="ow">12 min</div>'
    '<div class="oc mono">jj describe -m &#39;Show the limit…&#39;</div></div>'
    '<div class="op old"><div class="ot">Agent in storm-digest@ recorded files</div><div class="ow">15 min</div>'
    '<div class="oc mono">snapshot working copy</div></div>'
    '<div class="op old"><div class="ot">Fetched from origin</div><div class="ow">1 h</div>'
    '<div class="oc mono">jj git fetch</div></div>'
)

LOG_HTML = (
    '<div class="{{opsCls}}">'
    + sc_if("logEmpty", '<div class="empty">Nothing yet. Drag a change somewhere, and each drop shows up here as the jj operation it ran.</div>', "true")
    + sc_for("log", "o",
             '<div class="op"><div class="ot">{{o.title}}</div><div class="ow">{{o.when}}</div>'
             '<div class="oc mono">{{o.cmd}}</div><div class="oa">'
             + sc_if("o.del", '<button class="del" type="button" title="Revert just this operation" onClick="{{o.onDel}}">Delete</button>', "true")
             + sc_if("o.to", '<button type="button" title="Later operations changed the same changes, so this one can&#39;t go on its own. '
                             'This undoes it and everything after it." onClick="{{o.onTo}}">Undo to Here</button>')
             + "</div></div>", 2)
    + OLD_OPS
    + "</div>"
)

PREVIEW_HTML = (
    '<div class="pv">'
    + sc_if("pvHasSay", '<div class="{{pvSayCls}}">{{pvSay}}</div>', "true")
    + sc_if("pvHasCmd", '<div class="cmd mono"><i>$ </i>{{pvCmd}}</div>', "true")
    + sc_for("pvNotes", "n", '<div class="{{n.cls}}">{{n.text}}</div>', 2)
    + sc_if("pvMini", '<div class="lab">{{pvLab}}</div><div class="mini" style="height:{{miniH}}px">'
                      + sc_for("mini", "q", MINI_ROW_HTML, 15) + "</div>", "true")
    + "</div>"
)

WINDOW_HTML = (
    '<div class="{{winCls}}" tabIndex="0" onKeyDown="{{onKey}}" onKeyUp="{{onKeyUp}}">'
    '<div class="mid">'
    '<div class="trow"><div class="dots"><i class="d1"></i><i class="d2"></i><i class="d3"></i></div>'
    '<div class="tab on"><span class="at">@</span>default</div>'
    '<div class="tab" title="Claude Code is working"><span class="at">@</span>storm-digest <span class="agent"></span>'
    + sc_if("stale", '<span class="stale" title="Working copy stale">↻</span>')
    + "</div></div>"
    '<div class="brow"><span class="at">@</span><span class="wcid mono"><b>{{wcP}}</b><span>{{wcR}}</span></span>'
    '<span class="{{wcDescCls}}">{{wcDesc}}</span><div class="msg">'
    + sc_if("hasMsg",
            '<span class="{{msgCls}}">{{msgText}}'
            + sc_if("msgConf", '<span class="bad"> · {{msgConfText}}</span>')
            + sc_if("msgStale", '<span class="amb"> · storm-digest@ is now stale</span>')
            + "</span>"
            + sc_if("msgUndo", '<button class="ibtn" type="button" title="Undo (⌘Z)" onClick="{{onUndo}}">↶ Undo</button>'))
    + "</div></div>"
    '<div class="hw"><div class="hist" style="height:{{histH}}px" onPointerDown="{{onDown}}" onPointerMove="{{onMove}}" '
    'onPointerUp="{{onUp}}" onPointerCancel="{{onCancel}}" onContextMenu="{{onCtx}}">'
    + sc_for("rows", "r", ROW_HTML, 15)
    + sc_if("insShow", '<div class="{{insCls}}" style="top:{{insTop}}px;left:{{insLeft}}px"></div>')
    + "</div></div></div>"
    '<div class="side"><div class="sh">{{sideTitle}}<span>{{sideSub}}</span></div>'
    + sc_if("showLog", LOG_HTML, "true")
    + sc_if("showPv", PREVIEW_HTML)
    + "</div></div>"
)

OVERLAYS_HTML = (
    sc_if("ghost",
          '<div class="float" style="left:{{gL}};right:{{gR}};top:{{gT}}px"><div class="{{gCls}}"><span class="copy">+</span>'
          '<div class="gt">'
          + sc_if("gBm", '<span class="bm">{{gBmName}}</span>')
          + sc_if("gN", '<span class="n">{{gNum}}</span>')
          + sc_if("gChg", '<span class="gd">{{gDesc}}</span>', "true")
          + '</div><div class="{{gaCls}}">{{ga}}</div>'
          + sc_if("gHasK", '<div class="gk">{{gk}}</div>')
          + "</div></div>")
    + sc_if("menuShow",
            '<div class="menu" role="menu" style="left:{{menuX}}px;top:{{menuY}}px">'
            + sc_for("menuItems", "it",
                     sc_if("it.isHead", '<div class="mh">{{it.label}}</div>')
                     + sc_if("it.isSep", "<hr>")
                     + sc_if("it.isItem", '<button class="{{it.cls}}" type="button" role="menuitem" title="{{it.why}}" '
                                          'onMouseEnter="{{it.enter}}" onClick="{{it.pick}}">{{it.label}}<span>{{it.key}}</span></button>', "true"), 7)
            + "</div>")
)

BAR_HTML = (
    '<div class="bar">'
    '<div class="grp"><span>While dragging</span><div class="seg">'
    '<button type="button" class="{{pvW}}" aria-pressed="{{pvWp}}" onClick="{{setWords}}">Say what it does</button>'
    '<button type="button" class="{{pvG}}" aria-pressed="{{pvGp}}" onClick="{{setGraph}}">Also draw the result</button></div></div>'
    '<div class="grp"><span>Look</span><div class="seg">'
    '<button type="button" class="{{lkL}}" aria-pressed="{{lkLp}}" onClick="{{setLight}}">Light</button>'
    '<button type="button" class="{{lkD}}" aria-pressed="{{lkDp}}" onClick="{{setDark}}">Dark</button></div></div>'
    '<button type="button" class="pbtn" onClick="{{reset}}">Start Over</button>'
    '<span class="keys">⇧-click, ⌘-click and ⌥-click select · Right-click for more · ⌫ abandons · ⌘D duplicates · ⌘Z undoes</span>'
    "</div>"
)

TRIES_HTML = (
    '<div class="tries"><div class="hd">Things to try</div>'
    + sc_for("tries", "x",
             '<div class="try"><div class="tt"><b>{{x.t}}</b>'
             + sc_if("x.can", '<button type="button" class="pbtn sm" onClick="{{x.pick}}">Select It</button>', "true")
             + "</div><p>{{x.p}}</p></div>", 6)
    + "</div>"
)


@dataclass
class Board:
    file: str
    title: str
    w: int
    h: int
    html: str
    interactive: bool = False


def board(file: str, title: str, cap: str, sub: str, scene: str, dark: bool = False, interactive: bool = False) -> Board:
    w, h = (TRY_W, TRY_H) if interactive else (STATIC_W, STATIC_H)
    hy0 = PAD_TOP + CAP_H + GAP + (BAR_H + GAP if interactive else 0) + HIST_Y
    body = (
        f'<div class="{{{{sheetCls}}}}" style="width:{w}px;height:{h}px" onPointerDown="{{{{onRootDown}}}}">'
        f'<div class="cap">{esc(cap)} <i>· {esc(sub)}</i></div>'
        + (BAR_HTML if interactive else "")
        + (f'<div class="main">{WINDOW_HTML}{TRIES_HTML}</div>' if interactive else WINDOW_HTML)
        + OVERLAYS_HTML
        + "</div>"
    )
    script = (JS.replace("__W__", str(w)).replace("__H__", str(h)).replace("__HX0__", str(PAD_X)).replace("__HY0__", str(hy0))
              .replace("__SCENE__", scene).replace("__DARK__", "true" if dark else "false"))
    props = json.dumps({"$preview": {"width": w, "height": h}})
    page = f"""<!doctype html>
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
{script.strip()}
</script>
</body>
</html>
"""
    return Board(file, title, w, h, page, interactive)


def all_boards() -> list[list[Board]]:
    return [
        [
            board("Jd-Edge.dc.html", "Between two rows", "Between two rows",
                  "nzsmuvlw dragged to the bottom edge of kxwlpyoq", "edge"),
            board("Jd-Menu.dc.html", "On a row, the menu", "On a row",
                  "letting go on the middle of wvzqnmko opens the menu", "menu"),
            board("Jd-Key.dc.html", "On a row, with ⇧ held", "On a row, with ⇧ held",
                  "three changes squashed into rlvmtsun without the menu", "key"),
        ],
        [
            board("Jd-Two.dc.html", "Picks from two lines", "Picks from two lines",
                  "yolkvrtm and oswtkqym dropped between two rows", "two"),
            board("Jd-Log.dc.html", "The Operation Log · dark", "The Operation Log",
                  "Delete where it's clean, Undo to Here where it isn't · dark", "log", dark=True),
        ],
        [
            board("Jd-Try.dc.html", "Try it", "Try it",
                  "select changes and drag them. An edge slots them in, and the middle of a row asks", "try", interactive=True),
        ],
    ]


# ---------------------------------------------------------------- the canvas page

TITLES = ["Dragging changes in jj", "What a drop does to the graph", "Try it"]

INTROS = [
    "A history list in a jj workspace where you pick changes up and drop them somewhere else. Select one change or "
    "several, as in any Mac list, then drag. Letting go on the edge between two rows slots the selection in right "
    "there. Letting go on the middle of a row opens a menu of what fits there. Every drop is one jj command and one "
    "operation, so ⌘Z takes it back. The repository, people and agent are made up, and a small model of jj in each "
    "board stands in for jj itself.",
    "The two places a drop most needs explaining: a selection from separate lines, which turns what's on top into a "
    "merge, and taking back one drop out of several.",
    "Every drop here runs against the same small model of jj as the boards above, so conflicts, merges, stale "
    "workspaces and the log behave as they would. The list on the right selects the changes for each thing to try.",
]

EXTRA_NOTES = {
    "nJdFacts": {
        "x": 1080, "row": 0, "w": 900, "fill": "orange",
        "text": "What each drop runs, checked against jj 0.48, the oldest version Roga reads.\n"
                "Between two rows on one line: jj rebase -r S -A lower -B upper\n"
                "A row's bottom edge: jj rebase -r S -B T\n"
                "A row's top edge: jj rebase -r S -A T\n"
                "Move onto: jj rebase -r S -o T\n"
                "Squash into: jj squash --from S --into T -u\n"
                "Merge into: jj rebase -s T -o 'T- | S'\n"
                "New merge change with: jj new T S\n"
                "Duplicate onto: jj duplicate S -o T\n"
                "A bookmark on a row: jj bookmark set B -r T\n"
                "-r lifts out just what's selected and closes the gap behind it. ⌥-click selects a change with "
                "everything on it, for when you want the whole branch.",
    },
    "nJdPick": {
        "x": 2060, "row": 0, "w": 900, "fill": "green",
        "text": "Decided: the middle of a row asks. Moving, squashing and merging do very different things to your "
                "work, and the menu costs one click on a drop you make less often than a reorder. Holding ⇧, ⌘ or ⌥ "
                "as you let go skips it. Two other ways were tried and dropped: moving on a plain drop with keys for "
                "the rest, which hides squash and merge behind keys people won't find, and targets at the row's right "
                "end, which are small to hit while dragging and cover the row you're aiming at.",
    },
    "nJdOpen": {
        "x": TRY_W + 80, "row": 2, "w": 820, "fill": "gray", "below": True,
        "text": "Open questions\n"
                "- Delete or Revert in the Operation Log. Roga says Revert today, which is jj's word.\n"
                "- A drop that rewrites an agent's working copy goes ahead and says so in the panel, as Undo does. "
                "Should it ask first?\n"
                "- History scrolls in the app, so a drag has to scroll it near the top and bottom edges.\n"
                "- There's no way to reorder from the keyboard yet. ⌥⌘↑ and ⌥⌘↓ could move the selection one row.\n"
                "- A Mac menu can't show a bare ⇧, ⌘ or ⌥ as a shortcut, so Roga would draw those itself.\n"
                "- When both changes in a squash have descriptions, this keeps the target's, which is -u.",
    },
}

NOTES = {
    "Jd-Edge.dc.html": "The bottom edge of a row puts the selection right under that change. Here nzsmuvlw goes under "
                       "kxwlpyoq, which it was built on, so the panel warns that it would have a conflict. jj records "
                       "the conflict and carries on, and dragging it back clears it. The line starts at the lane the "
                       "selection joins, so you can tell which line it lands in when two lines sit side by side. A "
                       "drop on an edge never asks.",
    "Jd-Menu.dc.html": "Letting go on the middle of a row opens the menu, with Move onto ready for Return. A choice "
                       "that can't work on that row is dimmed, with the reason in its tooltip. The keys beside Squash "
                       "into, Merge into and Duplicate onto skip the menu next time. While the menu is open, the panel "
                       "draws what the first choice would do.",
    "Jd-Key.dc.html": "Holding ⇧ as you let go squashes without the menu. The label by the pointer says what will "
                      "happen and that letting go of the key brings the menu back. The panel shows the command, which "
                      "keeps rlvmtsun's description with -u, and the graph afterwards, with the working copy sitting "
                      "right on rlvmtsun.",
    "Jd-Two.dc.html": "yolkvrtm and oswtkqym come from separate lines, so jj puts them side by side, and dropping them "
                      "between two rows makes the change on top a merge of both. The panel says so before you let go. "
                      "It's the drop most likely to surprise someone, which is why the result is drawn.",
    "Jd-Log.dc.html": "Each drop is one operation in the log, and hovering one shows what it can do; here they all "
                      "show. Delete takes back just that one, which is jj op revert, and the log offers it only when "
                      "no later operation touched the same changes. The reorder can't go on its own, since the merge "
                      "after it rewrote the same working copy, so it offers Undo to Here, which takes back it and "
                      "everything after it (jj op restore). Roga's log says Revert today.",
    "Jd-Try.dc.html": "Select changes and drag them. Right-click a selection for New merge change, Squash together, "
                      "Duplicate and Abandon. ⌘Z and ⇧⌘Z undo and redo, and Start Over puts the history back. "
                      "Bookmarks can be dragged onto another row too.",
}


def layout(rows: list[list[Board]]) -> tuple[dict, dict]:
    boards: dict[str, dict] = {}
    notes: dict[str, dict] = {}
    row_y: list[int] = []
    y = 0
    for index, row_boards in enumerate(rows):
        row_y.append(y)
        width = sum(b.w for b in row_boards) + 80 * (len(row_boards) - 1)
        notes[f"tJd{index}"] = {"x": 0, "y": y - 620, "text": TITLES[index], "kind": "title1", "maxW": max(width, 2960), "page": PAGE_ID}
        notes[f"nJd{index}"] = {"x": 0, "y": y - 440, "w": 1000, "text": INTROS[index], "page": PAGE_ID}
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
        y += tallest + 40 + 300 + 740
    for key, note in EXTRA_NOTES.items():
        top = row_y[note["row"]] if note.get("below") else row_y[note["row"]] - 440
        notes[key] = {"x": note["x"], "y": top, "w": note["w"], "text": note["text"], "fill": note["fill"], "page": PAGE_ID}
    return boards, notes


@click.command()
@click.option("--out", "out", type=click.Path(file_okay=False, path_type=Path), required=True, help="The folder that holds project/.")
@click.option("--canvas", "canvas", type=click.Path(dir_okay=False, exists=True, path_type=Path), help="A canvas.json to add the page to.")
def main(out: Path, canvas: Path | None) -> None:
    """Write the Dragging changes in jj boards, and optionally merge them into a canvas.json."""
    rows = all_boards()
    project = out / "project"
    project.mkdir(parents=True, exist_ok=True)
    for b in (b for r in rows for b in r):
        (project / b.file).write_text(b.html)
        click.echo(f"{b.file}  {b.w}×{b.h}  {len(b.html) // 1024} KB")
    if canvas:
        data = json.loads(canvas.read_text())
        boards, notes = layout(rows)
        clashes = sorted(k for k in notes if k in data["notes"] and data["notes"][k].get("page") != PAGE_ID)
        if clashes:
            raise click.ClickException(f"Note ids already used on other pages: {', '.join(clashes)}")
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
