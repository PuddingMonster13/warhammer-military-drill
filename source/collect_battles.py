"""Military Drill - collects the battle keeper's ring files (085n) from the game folder into logs\\battles.

    python collect_battles.py [--game <dir>] [--archive <dir>]   -> one line per newly archived battle
    python collect_battles.py --selftest                         -> a check on a temp folder; ends with ALL PASS

The mod keeps each battle's log in one of 20 ring files in the game folder (overwritten in turn; their names hold no
"log", so the shared collector wh3tools.logs leaves them alone):
    units_lanes_battle_01 .. 20.txt     test build: the whole units_lanes_log.txt of the battle
    units_scenario_battle_01 .. 20.txt  scenario script: the whole units_scenario_log.txt of the battle
    military_drill_battle_01 .. 20.txt  release build (MCT Logging not Off): the lines it sent to lua_mod_log.txt
Each starts with 'BATTLE <YYYY-MM-DD HH:MM:SS> slot NN' (085p: + ' (index unreadable)' when the index file did not parse). A slot file whose stamp is not archived yet is copied to
logs\\battles\\<stem>_<YYYY-MM-DD_HHMMSS>.txt (an archived copy that is shorter than the slot file - the battle went on after
the last collect - is copied again). A lanes and a scenario file whose stamps are within 120 s are one battle (paired).
Game folder: wh3tools.paths.GAME if importable, else none (use --game); a missing folder or one without data\\ (not the
game's) is printed and the run stops with exit code 2 (085p; before: '0 battle file(s) archived'). Python 3 stdlib only.
"""
import datetime
import os
import re
import shutil
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
PROJECT = os.path.dirname(HERE)
SHARED = PROJECT
ARCHIVE = os.path.join(PROJECT, 'logs', 'battles')
STEMS = ('units_lanes', 'units_scenario', 'military_drill')  # ring file = <stem>_battle_NN.txt
SLOTS = 20
PAIR_SECONDS = 120
STAMP = re.compile(r'^BATTLE (\d{4})-(\d\d)-(\d\d) (\d\d):(\d\d):(\d\d) slot (\d\d)( \(index unreadable\))?\s*$')
ERR = re.compile(r'error|failed|crash|not readable|\bLua\b|MOD OFF|keeper OFF', re.I)


def game_folder():
    try:
        sys.path.insert(0, SHARED)
        from wh3tools import paths
        return paths.GAME
    except Exception:
        return ''
    finally:
        if sys.path and sys.path[0] == SHARED:
            sys.path.pop(0)


class GameFolderError(Exception):
    """(085p) the game folder is missing or is not the game's (no data\\ in it)."""


def check_game(game):
    """(085p) raises GameFolderError naming the folder when it is missing or holds no data\\ folder."""
    if not os.path.isdir(game):
        raise GameFolderError('game folder not found: %s' % game)
    if not os.path.isdir(os.path.join(game, 'data')):
        raise GameFolderError('not the game folder (no data\\ in it): %s' % game)


def stamp_of(path):
    """The BATTLE stamp of a ring / archived file as a datetime, or None."""
    try:
        with open(path, encoding='utf8', errors='replace') as f:
            first = f.readline()
    except OSError:
        return None
    m = STAMP.match(first.rstrip('\r\n'))
    if not m:
        return None
    try:
        return datetime.datetime(*[int(x) for x in m.groups()[:6]])
    except ValueError:
        return None


def facts(path):
    text = open(path, encoding='utf8', errors='replace').read().splitlines()
    return os.path.getsize(path), len(text), sum(1 for l in text[1:] if ERR.search(l))


def archived(archive):
    """-> {stem: [(stamp, path)]} of the archive folder."""
    out = {stem: [] for stem in STEMS}
    if not os.path.isdir(archive):
        return out
    for name in os.listdir(archive):
        for stem in STEMS:
            if name.startswith(stem + '_') and name.endswith('.txt'):
                stamp = stamp_of(os.path.join(archive, name))
                if stamp:
                    out[stem].append((stamp, os.path.join(archive, name)))
    return out


def pair_of(stem, stamp, kept):
    """A lanes battle's scenario file (or the other way round) within PAIR_SECONDS, the nearest; None for the release."""
    other = {'units_lanes': 'units_scenario', 'units_scenario': 'units_lanes'}.get(stem)
    if not other:
        return None
    near = [(abs((s - stamp).total_seconds()), p) for s, p in kept[other] if abs((s - stamp).total_seconds()) <= PAIR_SECONDS]
    return min(near)[1] if near else None


def collect(game=None, archive=ARCHIVE, quiet=False):
    """Copies every ring file not archived yet -> [dict(stem, stamp, path, size, lines, errors, pair, updated)], oldest first."""
    game = game or game_folder()
    check_game(game)  # (085p: a wrong / missing folder stops here, before anything is created)
    os.makedirs(archive, exist_ok=True)
    new = []
    for stem in STEMS:
        for slot in range(1, SLOTS + 1):
            src = os.path.join(game, '%s_battle_%02d.txt' % (stem, slot))
            if not os.path.isfile(src):
                continue
            stamp = stamp_of(src)
            if not stamp:
                continue
            dst = os.path.join(archive, '%s_%s.txt' % (stem, stamp.strftime('%Y-%m-%d_%H%M%S')))
            updated = os.path.exists(dst)
            if updated and os.path.getsize(dst) >= os.path.getsize(src):
                continue
            shutil.copyfile(src, dst)
            new.append(dict(stem=stem, stamp=stamp, path=dst, updated=updated))
    kept = archived(archive)
    for b in new:
        b['size'], b['lines'], b['errors'] = facts(b['path'])
        b['pair'] = pair_of(b['stem'], b['stamp'], kept)
    new.sort(key=lambda b: (b['stamp'], b['stem']))
    if not quiet:
        for b in new:
            print('%s %-14s %8d bytes %6d lines %4d error-like%s%s' % (b['stamp'].strftime('%Y-%m-%d %H:%M:%S'), b['stem'], b['size'], b['lines'], b['errors'],
                                                                     ' (updated)' if b['updated'] else '', ' + ' + os.path.basename(b['pair']) if b['pair'] else ''))
        print('%d battle file(s) archived to %s' % (len(new), archive))
    return new


def selftest():
    checks = [0]

    def expect(cond, what):
        checks[0] += 1
        assert cond, what
    root = tempfile.mkdtemp()
    game, archive = os.path.join(root, 'game'), os.path.join(root, 'battles')
    os.makedirs(os.path.join(game, 'data'))  # (085p: a game folder holds data\)
    os.makedirs(archive)

    def ring(name, stamp, slot, body):
        with open(os.path.join(game, name), 'w', encoding='utf8') as f:
            f.write('BATTLE %s slot %02d\n%s' % (stamp, slot, body))
    ring('units_lanes_battle_01.txt', '2026-11-13 10:00:00', 1, '10:00:00 Military Drill 0.85 TEST BUILD, battle script loaded\n10:00:05 ERROR in tick: boom\n')
    ring('units_lanes_battle_02.txt', '2026-11-13 11:00:00', 2, '11:00:00 Military Drill 0.85 TEST BUILD, battle script loaded\n')
    ring('units_scenario_battle_01.txt', '2026-11-13 11:01:30', 1, '11:01:30 scenario loaded\n')
    shutil.copyfile(os.path.join(game, 'units_lanes_battle_01.txt'), os.path.join(archive, 'units_lanes_2026-11-13_100000.txt'))  # (already archived)
    os.makedirs(os.path.join(game, 'military_drill_battle_01.txt'))  # (not a file: skipped)
    with open(os.path.join(game, 'units_lanes_battle_03.txt'), 'w') as f:  # (no BATTLE line: skipped)
        f.write('rubbish\n')
    new = collect(game, archive, quiet=True)
    expect([(b['stem'], b['stamp'].strftime('%H%M%S')) for b in new] == [('units_lanes', '110000'), ('units_scenario', '110130')], 'two battles copied: %r' % new)
    expect(sorted(os.listdir(archive)) == ['units_lanes_2026-11-13_100000.txt', 'units_lanes_2026-11-13_110000.txt', 'units_scenario_2026-11-13_110130.txt'], sorted(os.listdir(archive)))
    expect(os.path.basename(new[0]['pair'] or '') == 'units_scenario_2026-11-13_110130.txt' and os.path.basename(new[1]['pair'] or '') == 'units_lanes_2026-11-13_110000.txt',
           'paired within 120 s: %r' % [b['pair'] for b in new])
    expect(new[0]['lines'] == 2 and new[0]['errors'] == 0, 'lines / error-like: %r' % new[0])
    expect(collect(game, archive, quiet=True) == [], 'nothing new the second time')
    # the battle went on after the last collect: the longer slot file is copied again; a new battle in slot 1 (stamp 10:30, 30 min from the scenario: no pair)
    with open(os.path.join(game, 'units_lanes_battle_02.txt'), 'a', encoding='utf8') as f:
        f.write('11:05:00 ERROR something failed\n')
    ring('units_lanes_battle_01.txt', '2026-11-13 10:30:00', 1, '10:30:00 loaded\n')
    new = collect(game, archive, quiet=True)
    expect([(b['stamp'].strftime('%H%M%S'), b['updated'], b['errors'], b['pair'] is None) for b in new] == [('103000', False, 0, True), ('110000', True, 1, False)], 'updated / unpaired: %r' % new)
    # (085p) a BATTLE line with ' (index unreadable)' is a stamp too
    with open(os.path.join(game, 'units_lanes_battle_03.txt'), 'w', encoding='utf8') as f:
        f.write('BATTLE 2026-11-13 12:00:00 slot 03 (index unreadable)\n12:00:00 loaded\n')
    new = collect(game, archive, quiet=True)
    expect([(b['stem'], b['stamp'].strftime('%H%M%S')) for b in new] == [('units_lanes', '120000')], '085p: index unreadable stamp: %r' % new)
    # (085p) a missing folder / one without data\: the folder is named, main() stops with exit code 2, nothing is archived
    import contextlib
    import io
    for wrong in (os.path.join(root, 'nowhere'), archive):
        before = sorted(os.listdir(archive))
        said = io.StringIO()
        with contextlib.redirect_stdout(said):
            code = main(['--game', wrong, '--archive', archive])
        expect(code == 2 and wrong in said.getvalue() and 'archived' not in said.getvalue() and sorted(os.listdir(archive)) == before,
               '085p: wrong game folder %s -> %r %r' % (wrong, code, said.getvalue()))
    print('collect_battles self-test: %d checks, ALL PASS' % checks[0])
    return 0


def main(argv):
    if '--selftest' in argv:
        return selftest()
    game = argv[argv.index('--game') + 1] if '--game' in argv else None
    archive = argv[argv.index('--archive') + 1] if '--archive' in argv else ARCHIVE
    try:
        collect(game, archive)
    except GameFolderError as e:  # (085p: the folder is printed and the run stops)
        print('STOPPED: %s' % e)
        return 2
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
