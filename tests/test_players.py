"""New frames in the players that a person has: `rife player.*` on made-up folders with the layout of mpv-lazy 2026-05 and others."""

import hashlib
import json
import os
import shutil
import stat
import subprocess
import sys
import time
from pathlib import Path

import pytest
from conftest import ROOT, built

LUA, SCRIPT = (ROOT / 'players/mpv-lazy' / name for name in ('rife.lua', 'MEMC_RIFE_VK.vpy'))
KEYS = 'portable_config/input_uosc.conf'
SIZES = [
    {'lines': lines, 'items': [{'level': 'all/0', 'gpu_p99_ms': 1.0}, {'level': 'all/1', 'gpu_p99_ms': slow}]}
    for lines, slow in ((1080, 2.0), (2160, 50.0))
]


def tree(folder):
    """Every file and folder with its content"""
    return {
        p.relative_to(folder).as_posix(): p.read_bytes() if p.is_file() else None for p in sorted(folder.rglob('*'))
    }


class Kit:
    """The program with what it puts into players, and a computer whose only place for players is `computer`"""

    def __init__(self, folder, model, monkeypatch):
        self.parts, self.computer = folder / 'kit/tools/players', folder / 'computer'
        self.models = folder / 'kit/tools/models'
        for made in (self.parts, self.models, self.computer):
            made.mkdir(parents=True)
        self.program = Path(shutil.copy(built('rife_program_stub', program=True), folder / 'kit/tools'))
        shutil.copy(LUA, self.parts)
        shutil.copy(SCRIPT, self.parts)
        (self.parts / 'rifecpp.dll').write_bytes(b'the plugin')
        for name in ('4.25.lite-exits', 'other'):
            shutil.copy(model, self.models / f'rife-{name}.gguf')
        monkeypatch.setenv('RIFE_PLAYER_PLACES', str(self.computer))
        monkeypatch.setenv('LOCALAPPDATA' if sys.platform == 'win32' else 'XDG_DATA_HOME', str(folder / 'data'))

    def __call__(self, action, *options, status=0, **values):
        r = subprocess.run(
            [self.program, action, *(f'{k}={v}' for k, v in values.items()), *options], capture_output=True, check=False
        )
        result = json.loads(r.stdout)
        assert r.returncode == status, result
        return result if status == 0 else result['error']['code']

    def item(self):
        (item,) = self('player.list')['items']
        return item

    def lazy(self, name='播放器 a/mpv-lazy', keys=' SPACE  cycle pause\n', settings=''):
        folder = self.computer / name
        for made in ('vs-plugins/models', 'portable_config/vs', 'portable_config/scripts', 'Lib/site-packages/k7sfunc'):
            (folder / made).mkdir(parents=True)
        for file in ('mpv.exe', 'VSScript.dll', 'portable.vs', 'vs-plugins/mvtools.dll'):
            (folder / file).write_bytes(file.encode())
        (folder / 'portable_config/vs/MEMC_MVT_LQ.vpy').write_text('clip = video_in\n')
        (folder / 'portable_config/mpv.conf').write_text(
            f'### 设置\n input-conf = "~~/input_uosc.conf"\n include = "~~/more.conf"\n{settings}\n[film]\nvf=vapoursynth="~~/vs/MEMC_no.vpy"\n',
            encoding='utf-8',
        )
        (folder / KEYS).write_bytes(keys.encode())
        return folder


@pytest.fixture
def kit(tmp_path, small_model, monkeypatch):
    return Kit(tmp_path, small_model, monkeypatch)


def test_finds_players_and_says_what_can_be_done(kit):
    kit.lazy()
    plain = kit.lazy('no VapourSynth')
    (plain / 'VSScript.dll').unlink()
    system = kit.lazy('settings elsewhere')
    shutil.rmtree(system / 'portable_config')
    shutil.rmtree(system / 'Lib')
    quiet = kit.lazy('no scripts', settings='load-scripts=no')
    for name, program in (('Pot', 'PotPlayerMini64.exe'), ('MPC', 'mpc-hc64.exe'), ('Ours', 'mpv.exe')):
        (kit.computer / name).mkdir()
        (kit.computer / name / program).touch()
    (kit.computer / 'Ours/rife-kit.dll').touch()
    found = {Path(i['id']).name: (i['name'], i['state'], i.get('reason')) for i in kit('player.list')['items']}
    assert found == {
        'mpv-lazy': ('mpv-lazy', 'ready', None),
        plain.name: ('mpv-lazy', 'needs', 'vapoursynth'),
        system.name: ('mpv', 'needs', 'settings'),
        quiet.name: ('mpv-lazy', 'needs', 'scripts_off'),
        'Pot': ('PotPlayer', 'impossible', 'no_safe_way'),
        'MPC': ('MPC-HC', 'impossible', 'no_safe_way'),
    }
    assert kit('player.setup', player=plain, status=2) == 'player_unsuitable'
    assert kit('player.setup', player=kit.computer / 'Pot', status=2) == 'player_unsuitable'
    assert kit('player.setup', player=kit.computer, status=2) == 'player_missing'


def test_looks_into_a_folder_that_was_chosen(kit, tmp_path):
    kit.lazy()
    elsewhere = kit.lazy(tmp_path / 'elsewhere/mpv-lazy')
    assert [i['id'] for i in kit('player.list', folder=elsewhere.parent)['items']] == [str(elsewhere)]


@pytest.mark.parametrize(
    'keys', [' SPACE  cycle pause\n', ' SPACE  cycle pause', '\ufeff# 按键\r\n SPACE  cycle pause\r\n', 'a ignore\r\nb ignore', '', None]
)  # fmt: skip
def test_what_was_there_comes_back_byte_for_byte(kit, keys):
    player = kit.lazy(keys=keys or '')
    if keys is None:
        (player / KEYS).unlink()
    (player / 'portable_config/vs/MEMC_RIFE_VK.vpy').write_text('of another version, with my options')
    before = tree(player)
    plan = kit('player.setup', '--dry-run', player=player)
    assert tree(player) == before
    done = kit('player.setup', player=player)
    assert done == plan
    changes = {Path(c['file']).relative_to(player).as_posix(): c['change'] for c in plan['changes']}
    assert changes == {
        'vs-plugins/rifecpp.dll': 'add',
        'vs-plugins/models/rife-4.25.lite-exits.gguf': 'add',
        'portable_config/vs/MEMC_RIFE_VK.vpy': 'replace',
        'portable_config/scripts/rife.lua': 'add',
        'portable_config/script-opts/rife.conf': 'add',
        KEYS: 'add' if keys is None else 'edit',
    }
    assert (player / 'vs-plugins/rifecpp.dll').read_bytes() == b'the plugin'
    after = (player / KEYS).read_bytes()
    assert after.startswith((keys or '').encode())
    assert b'\r\n' not in after.replace(b'\r\n', b'') and (b'\r\n' in after) == ('\r\n' in (keys or ''))
    assert kit.item()['state'] == 'set_up'

    (player / 'portable_config/rife-status.json').write_text('{}')  # a player that crashed
    back = kit('player.restore', '--dry-run', player=player)
    assert back == kit('player.restore', player=player) and len(back['changes']) == 6
    assert tree(player) == before
    assert kit.item()['state'] == 'ready'
    assert kit('player.restore', player=player, status=1) == 'not_set_up'


def test_twice_is_as_once(kit):
    player = kit.lazy()
    before = tree(player)
    kit('player.setup', player=player)
    once = tree(player)
    assert kit('player.setup', player=player)['changes'] == []
    assert tree(player) == once
    changes = kit('player.setup', player=player, level='smooth', start='key', model='other')['changes']
    assert {(Path(c['file']).name, c['change']) for c in changes} == {
        ('rife.conf', 'replace'),
        ('rife-other.gguf', 'add'),
        ('rife-4.25.lite-exits.gguf', 'remove'),
    }
    assert not any(c.get('changed_since') for c in changes)
    setup = kit.item()['setup']
    assert setup == {'model': 'other', 'level': 'smooth', 'start': 'key', 'key': 'TAB', 'status_key': 'Shift+TAB'}
    kit('player.restore', player=player)
    assert tree(player) == before


def test_what_the_user_wrote_meanwhile_stays(kit):
    player = kit.lazy(keys='a ignore')
    kit('player.setup', player=player)
    keys = player / KEYS
    keys.write_bytes(keys.read_bytes() + b'b ignore\n')
    script = player / 'portable_config/vs/MEMC_RIFE_VK.vpy'
    script.write_text('mine')
    assert {Path(c['file']).name: c.get('changed_since') for c in kit('player.restore', '--dry-run', player=player)['changes']}[script.name]  # fmt: skip
    kit('player.setup', player=player)
    assert script.read_bytes() == SCRIPT.read_bytes() and keys.read_bytes().count(b'>>> RIFE Kit') == 1
    kit('player.restore', player=player)
    assert keys.read_bytes() == b'a ignore\nb ignore\n' and not script.exists()


def test_an_interrupted_setup_can_be_taken_back(kit):
    player = kit.lazy()
    before = tree(player)
    kit('player.setup', player=player)
    record = player / 'portable_config/rife-kit/setup.json'
    text = record.read_text(encoding='utf-8')
    record.write_text(text.replace('"finished": true', '"finished": false'), encoding='utf-8')
    (player / 'vs-plugins/rifecpp.dll').unlink()
    (player / KEYS).write_bytes(before[KEYS])
    assert kit.item()['state'] == 'unfinished'
    kit('player.restore', player=player)
    assert tree(player) == before


@pytest.mark.skipif(sys.platform == 'win32' or os.geteuid() == 0, reason='needs folders that refuse to be written')
@pytest.mark.parametrize('locked', ['vs-plugins', 'portable_config/scripts', 'portable_config'])
def test_a_folder_that_refuses_leaves_nothing_half_done(kit, locked):
    player = kit.lazy()
    before = tree(player)
    (player / locked).chmod(stat.S_IRUSR | stat.S_IXUSR)
    try:
        assert kit('player.setup', player=player, status=1) == 'output_unwritable'
    finally:
        (player / locked).chmod(stat.S_IRWXU)
    assert tree(player) == before


@pytest.mark.parametrize('damage', ['../../x', '/etc/x', 'C:/x'])
def test_a_record_that_names_other_folders_is_refused(kit, damage):
    player = kit.lazy()
    kit('player.setup', player=player)
    record = player / 'portable_config/rife-kit/setup.json'
    record.write_text(record.read_text(encoding='utf-8').replace('vs-plugins/rifecpp.dll', damage), encoding='utf-8')
    if damage.startswith('C:') and sys.platform != 'win32':
        return
    held = tree(player)
    assert kit('player.restore', player=player, status=1) == 'setup_damaged' and tree(player) == held
    assert kit.item()['reason'] == 'setup_damaged'


def test_a_newer_kit_offers_to_renew(kit):
    player = kit.lazy()
    before = tree(player)
    kit('player.setup', player=player)
    (kit.parts / 'rifecpp.dll').write_bytes(b'a later plugin')
    assert kit.item()['state'] == 'update'
    assert [Path(c['file']).name for c in kit('player.setup', player=player)['changes']] == ['rifecpp.dll']
    assert kit.item()['state'] == 'set_up'
    record = player / 'portable_config/rife-kit/setup.json'
    text = json.loads(record.read_text(encoding='utf-8'))
    record.write_text(json.dumps(text | {'version': '99.0.0'}), encoding='utf-8')
    (kit.parts / 'rifecpp.dll').write_bytes(b'the plugin')  # an older Kit
    assert kit.item()['state'] == 'set_up'
    kit('player.restore', player=player)
    assert tree(player) == before


def test_takes_no_key_that_has_a_function(kit):
    player = kit.lazy(keys='Tab  ignore\n#F7 ignore\nShift+TAB x\n')
    plan = kit('player.setup', player=player)
    assert (plan['key'], plan['status_key']) == ('F7', 'Shift+F7')
    assert 'F7          script-binding rife/switch' in (player / KEYS).read_text(encoding='utf-8')


def test_a_key_of_the_user_for_us_is_enough(kit):
    player = kit.lazy(keys='g script-binding rife/switch\n')
    assert KEYS not in {Path(c['file']).relative_to(player).as_posix() for c in kit('player.setup', player=player)['changes']}  # fmt: skip


def test_says_which_script_runs_already(kit):
    other = 'vf = vapoursynth="~~/vs/MEMC_MVT_LQ.vpy"'
    player = kit.lazy(settings='#vf=vapoursynth="~~/vs/MEMC_RIFE_NV.vpy"\nvf-append=vapoursynth="~~/vs/denoise.vpy"')
    (player / 'portable_config/more.conf').write_text(other)
    assert kit.item()['others'] == ['MEMC_MVT_LQ.vpy']
    settings = (player / 'portable_config/mpv.conf').read_bytes()
    assert kit('player.setup', player=player)['others'] == ['MEMC_MVT_LQ.vpy']
    assert (player / 'portable_config/mpv.conf').read_bytes() == settings


def test_the_presets_are_those_that_were_measured(kit):
    player = kit.lazy()
    kit('player.setup', player=player, level='balanced', known=json.dumps(SIZES))
    text = (player / 'portable_config/script-opts/rife.conf').read_text()
    assert 'level=balanced\n' in text and 'smooth=1080:all/0,2160:all/0\n' in text
    assert 'quality=1080:all/1,2160:all/0\n' in text
    assert kit('player.setup', player=player, known='[{}]', status=2) == 'bad_argument'


@pytest.mark.skipif(sys.platform == 'win32', reason='starts a copy of `sleep`')
def test_a_player_that_runs_is_left_alone(kit):
    player = kit.lazy()
    shutil.copy(shutil.which('sleep'), player / 'mpv.exe')
    before = tree(player)
    running = subprocess.Popen([player / 'mpv.exe', '60'])
    try:
        time.sleep(0.2)
        assert kit.item()['running']
        assert kit('player.setup', player=player, status=1) == 'player_running'
        kit('player.setup', '--dry-run', player=player)
        assert running.poll() is None and tree(player) == before
    finally:
        running.kill()
        running.wait()


STAND_IN = """#!{python}
import json, re, sys
arguments = ' '.join(sys.argv)
options = json.loads(re.search(r'user-data=%\\d+%(\\{{.*?\\}})', arguments)[1])
log = re.search(r'--log-file=(\\S+)', arguments)[1]
data = open(sys.argv[-1], 'rb').read()
assert data.startswith(b'YUV4MPEG2 W640 H360 F24:1') and data.count(b'FRAME\\n') == 12
open(log, 'w').write('[   0.1][v][cplayer] fine\\n[   0.2][e][vapoursynth] Script evaluation failed:\\n[   0.2][e][vapoursynth] {error}\\n[   0.2][e][vapoursynth] Traceback\\n')
{does}
"""


LINE = "open(options['Log'], 'w').write('640x360: {} new frames, GPU ms per frame: mean 3.25, P90 4')"


@pytest.mark.skipif(sys.platform == 'win32', reason='the player is a script')
@pytest.mark.parametrize(
    'does, error, code, said',
    [
        (LINE.format(11), '', None, ''),
        (LINE.format(0), '', 'no_new_frames', 'Script evaluation failed:'),
        ('', 'Python exception: no memory', 'no_new_frames', 'no memory'),
        (
            '',
            'Python exception: No attribute with the name rifecpp exists.',
            'plugin_not_loaded',
            'No attribute with the name rifecpp exists.',
        ),
        (
            '',
            'Python exception: there is no Vulkan on this computer',
            'no_device',
            'there is no Vulkan on this computer',
        ),
        ('import time; time.sleep(30)', '', 'no_new_frames', 'mpv-lazy made no new frames within 1 seconds'),
    ],
)
def test_it_works_only_when_new_frames_come(kit, does, error, code, said):
    player = kit.lazy()
    assert kit('player.check', player=player, status=2) == 'not_set_up'
    kit('player.setup', player=player)
    held = tree(player)
    (player / 'mpv.exe').write_text(STAND_IN.format(python=sys.executable, does=does, error=error))
    (player / 'mpv.exe').chmod(0o755)
    r = subprocess.run(
        [kit.program, 'player.check', f'player={player}', 'seconds=' + ('1' if 'sleep' in does else '30')],
        capture_output=True,
        check=False,
    )
    result = json.loads(r.stdout)
    if code:
        assert result['error'] == {'code': code, 'message': said}
    else:
        assert result == {'ok': True, 'new_frames': 11, 'mean_ms': 3.25}
    assert {k: v for k, v in tree(player).items() if k != 'mpv.exe'} == {k: v for k, v in held.items() if k != 'mpv.exe'}  # fmt: skip


def test_the_copies_are_checked_before_anything_goes(kit):
    player = kit.lazy()
    kit('player.setup', player=player)
    (backup,) = (player / 'portable_config/rife-kit/backup').iterdir()
    assert hashlib.sha256(backup.read_bytes()).hexdigest() in (player / 'portable_config/rife-kit/setup.json').read_text()  # fmt: skip
    backup.write_bytes(b'')
    held = tree(player)
    assert kit('player.restore', player=player, status=1) == 'setup_damaged' and tree(player) == held
