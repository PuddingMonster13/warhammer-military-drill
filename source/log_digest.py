"""Units Pass Through - short digest of a test battle, to read instead of the 2,000+ line logs.

    python log_digest.py <units_lanes_log> [<units_scenario_log>] [--out <file>] [--pass <id>] [--brief]

  a) header (build, settings, units, battle length, PERF BATTLE, SHAPE CHECK, openings, error-like lines)
  b) one row per scenario pass (per OPEN without a scenario log): walker -> stander, what the lanes log shows in the pass window
     [start, done + 3 s]: OPEN count, lane (nLwidth), GUARD / ONE lane / no room, COLUMNS in-lane / between ("BAD" when between >
     in-lane / 2), LATE, NO LANES reason, close type + open time. A '?' means several units shared the keys (not sure which one)
  c) free play after SCENARIO FINISHED
  d) performance: the 5 slowest 5 s windows and the mean ms per look by phase
  --pass <id>   the raw lines of one pass window (scenario lines of that pass + lanes lines naming its walker / stander keys; the
                PERF / CREW / NOT STANDING / jobs noise is left out)
  --brief       rows only for passes with something to look at (no OPEN, BAD, LATE, NO LANES, '?'); the clean ones as one id list
  --out <file>  write the digest to a file as well (stdout then only says where)
Python 3 stdlib only. The log line formats are those of lanes.lua.tpl / scenario.lua.tpl (build 085c).
"""
import re
import sys

PREFIX = re.compile(r'^wh\d?_(?:main|dlc\d+|pro\d+)_[a-z]+_')
LABEL_KEY = re.compile(r'\b(A\d+\.\d+\.\d+) (wh\w+)')
ERR_WORDS = re.compile(r'error|failed|crash|not readable|\bLua\b', re.I)
NOISE = ('PERF ', 'CREW ', '  NOT STANDIN', 'NOT STANDIN', '  jobs for', '  REGROUP?', ' units with open lanes')
AFTER = 3.0


def short(key):
    return PREFIX.sub('', key or '?')[:22]


def read(path):
    """-> [(seconds since the first line, text without the time prefix)]; midnight wraps are carried on."""
    out, day, prev = [], 0, None
    for raw in open(path, encoding='utf8', errors='replace'):
        raw = raw.rstrip('\r\n')
        m = re.match(r'(\d\d):(\d\d):(\d\d) (.*)$', raw)
        if not m:
            continue
        t = int(m.group(1)) * 3600 + int(m.group(2)) * 60 + int(m.group(3))
        if prev is not None and t + day * 86400 < prev - 3600:
            day += 1
        t += day * 86400
        prev = t
        out.append((t, m.group(4)))
    return out


def clock(t):
    t = int(t) % 86400
    return '%02d:%02d:%02d' % (t // 3600, t // 60 % 60, t % 60)


def parse_lanes(lines):
    ev = []  # dicts: t, kind, plus fields
    for t, x in lines:
        s = x.strip()
        m = re.match(r'FIRE OPEN (\S+) (\S+) clears the line of fire of (\S+) (\S+) at', s)
        if m:
            lm = re.search(r'lane ([\d.]+) m', s)
            ev.append(dict(t=t, kind='FOPEN', s=m.group(1), sk=m.group(2), w=m.group(3), wk=m.group(4), text=s, lane='1L' + lm.group(1) if lm else '?', one=True))
            continue
        m = re.match(r'OPEN\s+(\S+) (\S+) makes way for (\S+) (\S+) \(', s)
        if m:
            e = dict(t=t, kind='OPEN', s=m.group(1), sk=m.group(2), w=m.group(3), wk=m.group(4), text=s)
            lm = re.search(r'(\d+) blocks of [\d.]+ m, (\d+) lanes of ([\d.]+) m', s)
            one = re.search(r'ONE lane of ([\d.]+) m', s)
            gm = re.search(r'(\d+) lanes every ([\d.]+) m', s)
            e['lane'] = ('%sL%s' % (lm.group(2), lm.group(3))) if lm else (('1L%s' % one.group(1)) if one else (('%sLgaps%s' % (gm.group(1), gm.group(2))) if gm else '?'))
            e['guard'] = 'GUARD MODE: the lanes open' in s
            e['one'] = bool(one)
            ev.append(e)
            continue
        m = re.match(r'WIDER (\S+) (\S+) for (\S+) (\S+) too', s)
        if m:
            ev.append(dict(t=t, kind='WIDER', s=m.group(1), sk=m.group(2), w=m.group(3), wk=m.group(4), text=s))
            continue
        # 085e D2: a further walker through lanes that are open already ("it goes through the lanes as they are") is a correct pass: OPEN (further)
        m = re.match(r'further walker (\S+) (\S+) through (\S+) (\S+): .*goes through the lanes as they are', s)
        if m:
            ev.append(dict(t=t, kind='FURTHER', w=m.group(1), wk=m.group(2), s=m.group(3), sk=m.group(4), text=s))
            continue
        m = re.match(r'COLUMNS LATE (\S+) (\S+) for (\S+) (\S+),', s)
        if m:
            ev.append(dict(t=t, kind='CLATE', w=m.group(1), wk=m.group(2), s=m.group(3), sk=m.group(4), text=s))
            continue
        m = re.match(r'COLUMNS (\S+) (\S+) in (\S+) (\S+): (\d+) of (\d+) walker models inside the standing unit, (\d+) of them in a lane, (\d+) between', s)
        if m:
            ev.append(dict(t=t, kind='COLS', w=m.group(1), wk=m.group(2), s=m.group(3), sk=m.group(4), inside=int(m.group(5)), total=int(m.group(6)),
                           lane=int(m.group(7)), between=int(m.group(8)), text=s))
            continue
        m = re.match(r'NO LANES (\S+) (\S+) for (\S+) (\S+): (.*)', s)
        if m:
            ev.append(dict(t=t, kind='NOLANES', w=m.group(1), wk=m.group(2), s=m.group(3), sk=m.group(4), why=m.group(5), text=s))
            continue
        m = re.match(r'LATE (\S+) (\S+) already ([\d.]+) m inside (\S+) (\S+)', s)
        if m:
            ev.append(dict(t=t, kind='LATE', w=m.group(1), wk=m.group(2), s=m.group(4), sk=m.group(5), text=s))
            continue
        m = re.match(r'GUARD MODE: no room inside the outline of (\S+) for (\S+)', s)
        if m:
            ev.append(dict(t=t, kind='NOROOM', s=m.group(1), w=m.group(2), text=s))
            continue
        m = re.match(r'(FIRE CLOSE|CLOSE|HALF CLOSE) (\S+) ', s)
        if m:
            e = dict(t=t, kind='CLOSE', ctype=m.group(1), s=m.group(2), text=s)
            om = re.search(r'open for ([\d.]+) s', s)
            e['open'] = om.group(1) if om else None
            e['how'] = 'fire' if m.group(1) == 'FIRE CLOSE' else ('half' if m.group(1) == 'HALF CLOSE' else ('quick' if '(quick' in s else 'normal'))
            ev.append(e)
            continue
        if s.startswith('MISSED?'):
            ev.append(dict(t=t, kind='MISSED', text=s))
    return ev


def parse_scenario(lines):
    passes, order, finished = {}, [], None
    for t, x in lines:
        m = re.match(r'PASS (\w+): (.*)', x)
        if m:
            pid, rest = m.group(1), m.group(2)
            keys = re.findall(r'\(([a-z0-9_]+), \d+ men\)', rest)
            fire = bool(re.match(r'\S+ fires at ', rest))
            if fire and len(keys) >= 3:
                p = dict(id=pid, start=t, walker=keys[0], stander=keys[2], kind='fire')
            elif len(keys) >= 2:
                p = dict(id=pid, start=t, walker=keys[0], stander=keys[1], kind='walk')
            else:
                continue
            if pid not in passes:  # the "fires for 30 s" result lines repeat the id: the first line is the start
                passes[pid] = p
                order.append(pid)
            continue
        m = re.match(r'PASS (\w+) done after', x)
        if m and m.group(1) in passes and 'done' not in passes[m.group(1)]:
            passes[m.group(1)]['done'] = t
            continue
        if x.startswith('SCENARIO FINISHED') and finished is None:
            finished = t
    return [passes[i] for i in order], finished


def pass_window(p, passes):
    start = p['start']
    end = p.get('done')
    if end is None:
        later = [q['start'] for q in passes if q['start'] > start]
        end = min(later) if later else start + 60
    return start, end + AFTER


def analyse(p, ev, passes, lk):
    lo, hi = pass_window(p, passes)
    wk, sk = p['walker'], p['stander']
    pairs = set()
    rows = {'WIDER': [], 'OPEN': [], 'COLS': [], 'CLATE': [], 'NOLANES': [], 'LATE': [], 'NOROOM': [], 'FURTHER': []}
    for e in ev:
        if not (lo <= e['t'] <= hi):
            continue
        k = e['kind']
        if k in ('OPEN', 'FOPEN'):
            if e['sk'] == sk and e['wk'] == wk:
                rows['OPEN'].append(e)
                pairs.add((e['s'], e['w']))
        elif k in ('COLS', 'CLATE', 'LATE', 'WIDER', 'FURTHER'):
            if e['sk'] == sk and e['wk'] == wk:
                rows[k].append(e)
        elif k == 'NOLANES':
            if (e['sk'] == sk and e['wk'] == wk) or (e['sk'] == wk and e['wk'] == sk):
                rows['NOLANES'].append(e)
        elif k == 'NOROOM':
            if lk.get(e['s']) == sk and lk.get(e['w']) == wk:
                rows['NOROOM'].append(e)
    # the close: the first CLOSE of an opened stander label after its opening
    closes = []
    for o in rows['OPEN']:
        for c in ev:
            if c['kind'] == 'CLOSE' and c['s'] == o['s'] and o['t'] <= c['t'] <= hi + 90:
                closes.append(c)
                break
    # a half close belongs to a lane of that stander; the normal close may follow later
    for c in ev:
        if c['kind'] == 'CLOSE' and c['ctype'] == 'HALF CLOSE' and lo <= c['t'] <= hi + 90 and any(c['s'] == o['s'] for o in rows['OPEN']) and c not in closes:
            closes.append(c)
    return rows, closes, len(pairs) > 1


def row_for(p, ev, passes, lk, shared):
    rows, closes, multi = analyse(p, ev, passes, lk)
    amb = '?' if (multi or shared) else ''
    parts = []
    n = len(rows['OPEN'])
    if n:
        first = rows['OPEN'][0]
        tag = first['lane']
        if first.get('guard'):
            tag += ' GUARD'
        elif first.get('one'):
            tag += ' one'
        parts.append('OPEN %d%s %s' % (n, amb, tag))
    elif rows['WIDER']:
        parts.append('WIDER %d (lane of its own)' % len(rows['WIDER']))
    elif rows['FURTHER']:
        parts.append('OPEN (further)')  # 085e D2: it went through the lanes of an earlier walker as they were
    else:
        parts.append('OPEN no')
    if rows['NOROOM']:
        parts.append('GUARD no room')
    if rows['COLS']:
        w = max(rows['COLS'], key=lambda e: (e['between'] - e['lane'] / 2.0, e['between']))
        bad = w['between'] > w['lane'] / 2.0
        parts.append('cols %d in/%d betw%s' % (w['lane'], w['between'], ' BAD' if bad else ''))
    if rows['CLATE']:
        parts.append('colsLATE %d' % len(rows['CLATE']))
    if rows['LATE']:
        parts.append('LATE %d' % len(rows['LATE']))
    for e in rows['NOLANES'][:1]:
        parts.append('NO LANES: ' + e['why'][:44])
    if closes:
        c = closes[0]
        parts.append('%s%s' % (c['how'], (' %ss' % c['open']) if c['open'] else ''))
        if len(closes) > 1:
            parts.append('+%s' % ','.join(x['how'] for x in closes[1:3]))
    return '%-4s %s -> %s%s | %s' % (p['id'], short(p['walker']), short(p['stander']), ' (fire)' if p['kind'] == 'fire' else '', '; '.join(parts))


def perf_windows(lines):
    out, tot = [], {}
    for t, x in lines:
        m = re.match(r'PERF ([\d.?]+) real s for ([\d.?]+) game s \((game speed (\d+) %|speed unknown)[^)]*\) \| mod script [\d.]+ ms in all = \S+ (?:of the real time|%)?.*?'
                     r'([\d.]+) ms per look \(diagnostics [\d.]+ ms in all\), longest ([\d.]+) ms.*?(\d+) with open lanes', x)
        if not m:
            m = re.match(r'PERF ([\d.?]+) real s for ([\d.?]+) game s \((game speed (\d+) %|speed unknown)', x)
            if not m:
                continue
            pm = re.search(r'([\d.]+) ms per look \(diag', x)
            lm = re.search(r'longest ([\d.]+) ms', x)
            om = re.search(r'(\d+) with open lanes', x)
            vals = (pm.group(1) if pm else '0', lm.group(1) if lm else '0', om.group(1) if om else '?')
        else:
            vals = (m.group(5), m.group(6), m.group(7))
        ph = re.search(r'by phase: (.*?);', x)
        phases = {}
        if ph:
            for name, v in re.findall(r'(look|serve|cand|open|plans|sends|columns|near|inside|checks|widen|rest|the line of fire|diagnostics|log|collect / report) ([\d.]+)', ph.group(1)):
                phases[name] = float(v)
                tot.setdefault(name, []).append(float(v))
        top = re.search(r'the longest look was in: (.*?) \|', x)
        out.append(dict(t=t, ms=float(vals[0]), longest=float(vals[1]), open=vals[2], speed=m.group(4), phases=phases, top=top.group(1) if top else None))
    return out, tot


def digest(lanes_path, scen_path, brief=False):
    L = read(lanes_path)
    ev = parse_lanes(L)
    lk = {}
    for t, x in L:
        for lab, key in LABEL_KEY.findall(x):
            lk.setdefault(lab, key)
    S = read(scen_path) if scen_path else []
    passes, finished = parse_scenario(S) if S else ([], None)
    out = []
    # a) header
    first = L[0][1] if L else '?'
    out.append('DIGEST of %s%s' % (lanes_path.replace('\\', '/').split('/')[-1], (' + ' + scen_path.replace('\\', '/').split('/')[-1]) if scen_path else ''))
    out.append(first[:150])
    for key in ('settings (MCT)', 'memreader'):
        for t, x in L:
            if x.startswith(key):
                out.append(x[:230] if key.startswith('settings') else x[:230])
                break
    for t, x in L:
        if x.startswith('listed before'):
            out.append(x[:100])
            break
    for t, x in L:
        if x.startswith('PERF BATTLE'):
            x = re.sub(r' \(single precision[^)]*\)', '', x)
            out.append('PERF BATTLE ' + x[12:230])
            break
    for t, x in L:
        if x.startswith('SHAPE CHECK'):
            out.append(x[:100])
    opens = [e for e in ev if e['kind'] in ('OPEN', 'FOPEN')]
    nl = [e for e in ev if e['kind'] == 'NOLANES']
    out.append('lanes: %d OPEN (%d fire), %d LATE, %d columns-LATE, %d NO LANES, %d GUARD no room, %d MISSED?; length %s .. %s (%d s)%s' % (
        len(opens), sum(1 for e in opens if e['kind'] == 'FOPEN'), sum(1 for e in ev if e['kind'] == 'LATE'), sum(1 for e in ev if e['kind'] == 'CLATE'), len(nl),
        sum(1 for e in ev if e['kind'] == 'NOROOM'), sum(1 for e in ev if e['kind'] == 'MISSED'),
        clock(L[0][0]) if L else '?', clock(L[-1][0]) if L else '?', (L[-1][0] - L[0][0]) if L else 0,
        '; scenario finished %s' % clock(finished) if finished else ''))
    # 085l: the pair ghost must have run: a run with 'GHOST PASS OFF' (an older cave: restart the game) or without any 'GHOST PAIR +' line is flagged
    ghost_off = [x for t, x in L if x.startswith('GHOST PASS OFF')]
    pairs_added = sum(1 for t, x in L if x.startswith('GHOST PAIR +'))
    out.append('PAIR GHOST: %d added, %d ended%s' % (pairs_added, sum(1 for t, x in L if x.startswith('GHOST PAIR -')),
                                                     (' - FLAG: ' + (ghost_off[0][:120] if ghost_off else 'no GHOST PAIR + line')) if ghost_off or not pairs_added else ''))
    # 085m (log only): the outline gaps - plans that a 10 % refusal would stop, units the room check leaves out (excl=)
    # (v: take it from WOULD REFUSE; the ' out s.. v..' of OPEN is preliminary - begin_lanes lays the blocks out once more for the final lanes)
    wr = [x for t, x in L if x.startswith('WOULD REFUSE')]
    excl = [x for t, x in L if x.startswith(('OPEN', 'FIRE OPEN')) and ' excl=' in x]
    vmax = max([float(x.split(' v ')[1].split()[0]) for x in wr if ' v ' in x] or [0.0])
    out.append('OUTLINE: %d WOULD REFUSE (%d flank, v max %.1f m), %d OPEN with excl=%s' % (len(wr), sum(1 for x in wr if ' flank ' in x), vmax, len(excl),
                                                                   ('; first: ' + wr[0][:120]) if wr else ''))
    bad = [(t, x) for t, x in L if ERR_WORDS.search(x) and not x.startswith(('Lua numbers', 'PERF', 'memreader')) and 'units with open lanes' not in x
           and 'not readable' not in x.split('game clock')[-1][:20]]
    out.append('error-like lines (error / failed / crash / not readable / Lua): %d' % len(bad))
    for t, x in bad[:3]:
        out.append('  ' + clock(t) + ' ' + x[:140])
    # b) passes
    out.append('')
    if passes:
        out.append('PASSES (window start .. done + %d s; ? = several units share the keys):' % AFTER)
        clean = []
        for p in passes:
            lo, hi = pass_window(p, passes)
            shared = any(q is not p and q['walker'] == p['walker'] and q['stander'] == p['stander'] and pass_window(q, passes)[0] < hi and lo < pass_window(q, passes)[1] for q in passes)
            row = row_for(p, ev, passes, lk, shared)[:160]
            if brief and 'OPEN no' not in row and 'BAD' not in row and 'NO LANES' not in row and 'LATE' not in row and 'no room' not in row and '?' not in row.split('|')[1]:
                clean.append(p['id'])
            else:
                out.append(row)
        if clean:
            out.append('clean (opened, no BAD / LATE / NO LANES): ' + ' '.join(clean))
    else:
        out.append('OPENINGS (no scenario log):')
        for e in opens:
            out.append(('%s %s %s -> %s %s' % (clock(e['t']), e['kind'][:5], short(e['wk']), short(e['sk']), e.get('lane', '')))[:160])
    # c) free play
    if finished is not None:
        out.append('')
        after = [e for e in ev if e['t'] > finished]
        cols = [e for e in after if e['kind'] == 'COLS']
        badc = [e for e in cols if e['between'] > e['lane'] / 2.0]
        out.append('FREE PLAY after %s: %d OPEN, %d LATE, %d columns lines (%d BAD), %d NO LANES' % (
            clock(finished), sum(1 for e in after if e['kind'] in ('OPEN', 'FOPEN')), sum(1 for e in after if e['kind'] == 'LATE'), len(cols), len(badc),
            sum(1 for e in after if e['kind'] == 'NOLANES')))
        for e in sorted(cols, key=lambda e: e['between'] - e['lane'] / 2.0, reverse=True)[:5]:
            out.append('  %s %s in %s: %d in lane, %d between (of %d)' % (clock(e['t']), short(e['wk']), short(e['sk']), e['lane'], e['between'], e['total']))
    # d) performance
    out.append('')
    pw, tot = perf_windows(L)
    out.append('PERF: %d windows; the 5 slowest (ms per look, longest ms, speed, open lanes, phases ms/look)' % len(pw))
    for w in sorted(pw, key=lambda w: w['ms'], reverse=True)[:5]:
        ph = ' '.join('%s %.2f' % (k.split()[-1] if k != 'the line of fire' else 'fire', v) for k, v in w['phases'].items()) if w['phases'] else 'no phase timers'
        out.append(('  %s %.2f / %.1f ms, speed %s, %s open | %s%s' % (clock(w['t']), w['ms'], w['longest'], (w['speed'] + ' %') if w['speed'] else '?', w['open'], ph,
                                                                         (' | longest in ' + w['top']) if w['top'] else ''))[:240])
    if tot:
        out.append('  mean ms per look by phase: ' + ', '.join('%s %.2f' % ('fire' if k == 'the line of fire' else k.split()[0], sum(v) / len(v)) for k, v in tot.items())
                   + ' (max: ' + ', '.join('%s %.2f' % ('fire' if k == 'the line of fire' else k.split()[0], max(v)) for k, v in tot.items()) + ')')
    return out, L, S, passes, ev


def raw_pass(pid, L, S, passes):
    p = next((q for q in passes if q['id'] == pid), None)
    if not p:
        return ['no pass "%s" (passes: %s)' % (pid, ' '.join(q['id'] for q in passes))]
    lo, hi = pass_window(p, passes)
    keys = (p['walker'], p['stander'])
    out = ['PASS %s window %s .. %s, keys %s' % (pid, clock(lo), clock(hi), ' / '.join(keys))]
    for t, x in S:
        if lo <= t <= hi and ('PASS ' + pid) in x:
            out.append('%s %s' % (clock(t), x))
    for t, x in L:
        if lo <= t <= hi + 30 and any(k in x for k in keys) and not x.startswith(NOISE) and not x.startswith('  ' + NOISE[2].strip()):
            out.append('%s %s' % (clock(t), x))
    return out


def main(argv):
    args, out_path, pid, brief = [], None, None, False
    i = 0
    while i < len(argv):
        if argv[i] == '--out' and i + 1 < len(argv):
            out_path = argv[i + 1]
            i += 2
        elif argv[i] == '--brief':
            brief = True
            i += 1
        elif argv[i] == '--pass' and i + 1 < len(argv):
            pid = argv[i + 1]
            i += 2
        else:
            args.append(argv[i])
            i += 1
    if not args:
        print(__doc__)
        return 2
    lines, L, S, passes, ev = digest(args[0], args[1] if len(args) > 1 else None, brief)
    if pid:
        lines = raw_pass(pid, L, S, passes)
    text = '\n'.join(lines) + '\n'
    if out_path:
        with open(out_path, 'w', encoding='utf8', newline='\n') as f:
            f.write(text)
        print('digest: %d lines written to %s' % (len(lines), out_path))
    else:
        sys.stdout.write(text)
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
