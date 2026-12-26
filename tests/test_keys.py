"""rife.lua, the keys for mpv-lazy, with a stand-in for mpv: which filters it sets, and with which options."""

import json

import lupa
import pytest
from conftest import ROOT

LUA = (ROOT / 'players/mpv-lazy/rife.lua').read_text(encoding='utf-8')


class Mpv:
    """As much of mpv as the script asks for. `options`: those of script-opts/rife.conf"""

    def __init__(self, vf=(), hwdec='no', **options):
        self.lua = lupa.LuaRuntime()
        self.vf, self.hwdec, self.bindings, self.messages, self.shown = list(vf), hwdec, {}, {}, []
        self.lua.globals().stand_in = self
        self.lua.globals().given = self.lua.table_from(options)
        self.lua.execute("""
            package.preload['mp.utils'] = function() return {format_json = stand_in.json, parse_json = function() end} end
            package.preload['mp.options'] = function()
                return {read_options = function(options, name)
                    assert(name == 'rife')
                    for k, v in pairs(given) do
                        assert(type(options[k]) == type(v), k)
                        options[k] = v
                    end
                end}
            end
            local nothing = function() end
            mp = {
                command_native = function() return '/no/file' end,
                get_property_native = function() return stand_in.filters() end,
                set_property_native = function(_, filters) stand_in.set_filters(filters) end,
                get_property = function() return stand_in.hwdec end,
                set_property = function(_, value) stand_in.hwdec = value end,
                get_property_number = function() return 24 end,
                create_osd_overlay = function() return {update = nothing, remove = nothing} end,
                add_periodic_timer = function() return {is_enabled = nothing, kill = nothing, resume = nothing} end,
                add_key_binding = function(_, name, f) stand_in.bindings[name] = f end,
                register_script_message = function(name, f) stand_in.messages[name] = f end,
                osd_message = nothing,
            }
        """)
        self.lua.execute(LUA)

    def json(self, table):
        return json.dumps({k: dict(v) if lupa.lua_type(v) == 'table' else v for k, v in table.items()})

    def filters(self):
        return self.lua.table_from([
            self.lua.table_from({'name': f['name'], 'label': f.get('label'), 'params': self.lua.table_from(f['params'])})
            for f in self.vf
        ])  # fmt: skip

    def set_filters(self, filters):
        self.vf = [{**dict(f), 'params': dict(f['params'])} for f in filters.values()]

    @property
    def scripts(self):
        return [f['params'].get('file', f['name']).rpartition('/')[2] for f in self.vf]

    @property
    def given(self):
        (ours,) = (f for f in self.vf if f.get('label') == 'rife')
        return json.loads(ours['params']['user-data'])


def script(name):
    return {'name': 'vapoursynth', 'params': {'file': f'~~/vs/{name}.vpy'}}


OURS = 'MEMC_RIFE_VK.vpy'


def test_new_frames_come_with_every_video_or_after_the_key():
    assert Mpv().scripts == [OURS]
    mpv = Mpv(start=False)
    assert mpv.scripts == []
    for shown in ([OURS], [], [OURS]):
        mpv.bindings['switch']()
        assert mpv.scripts == shown


@pytest.mark.parametrize('other', ['MEMC_RIFE_NV', 'memc_mvt_lq', 'MEMC_DRBA_DML', 'svp'])
def test_one_script_for_new_frames_at_a_time(other):
    crop = {'name': 'crop', 'params': {'w': '10'}}
    mpv = Mpv([crop, script('sharper'), script(other)], start=False)
    assert mpv.scripts == ['crop', 'sharper.vpy', f'{other}.vpy']
    mpv.bindings['switch']()
    assert mpv.scripts == ['crop', 'sharper.vpy', OURS]
    mpv.vf = [script(other)]  # a key of the player replaces all filters
    mpv.bindings['switch']()
    assert mpv.scripts == [OURS]


def test_a_preset_is_what_was_measured_here():
    assert Mpv().given['Level'] == 'quality' and 'Model' not in Mpv().given
    mpv = Mpv(level='balanced', model='nightly', balanced='1080:720/3,2160:480/3')
    assert mpv.given['Level'] == {'1080': 'max-720/3', '2160': 'max-480/3'} and mpv.given['Model'] == 'nightly'
    for level in ('smooth', '720/4'):
        mpv.messages['level'](level)
        assert mpv.given['Level'] == level


@pytest.mark.parametrize('hwdec, used', [('no', 'no'), ('auto', 'auto-copy'), ('d3d11va', 'auto-copy'), ('nvdec-copy', 'nvdec-copy')])  # fmt: skip
def test_decoded_frames_come_to_memory_while_it_runs(hwdec, used):
    mpv = Mpv(hwdec=hwdec)
    assert mpv.hwdec == used
    mpv.bindings['switch']()
    assert mpv.hwdec == hwdec
