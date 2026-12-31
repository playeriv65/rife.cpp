-- Turns MEMC_RIFE_VK.vpy on and off in mpv, chooses its level, and shows what it does. In input.conf:
--   TAB        script-binding rife/switch
--   Shift+TAB  script-binding rife/status
--   1          script-message-to rife level smooth         (balanced, quality, or one level such as 720-5 or full-5)
--   6          script-binding rife/rate                    (60 or 120 frames per second)
-- Options, in script-opts/rife.conf, which RIFE Kit writes:
--   start=no                          only after the key; else with every video
--   level=balanced                    the first one
--   model=rife-4.25-lite-enhanced     another model beside the plugin
--   balanced=1080:720-4,2160:480-4    what a preset is on this computer, by the lines of the video up to which it counts; also smooth and quality
local utils = require 'mp.utils'

local script = '~~/vs/MEMC_RIFE_VK.vpy'
local status = mp.command_native({'expand-path', '~~/rife-status.json'})
local names = {smooth = '流畅', balanced = '平衡', quality = '画质'}
local options = {start = true, level = 'quality', model = '', smooth = '', balanced = '', quality = ''}
require('mp.options').read_options(options, 'rife')
local on, level, target = options.start, options.level, 60

local function name_of(level)
    local blocks = level:match('^full%-(%d+)$')
    if blocks then
        local w, h = mp.get_property_number('width'), mp.get_property_number('height')
        if w and h then return math.min(w, h) .. '-' .. blocks end
    end
    return names[level] or level
end

-- The level, or what the preset was found to be here: {["1080"] = "max-720-5"}
local function wanted()
    if not names[level] or options[level] == '' then return level end
    local found = {}
    for lines, name in options[level]:gmatch('(%d+):([^,%s]+)') do found[lines] = 'max-' .. name end
    return found
end

-- Other scripts that make new frames: two of them would work on each other's frames
local function makes_frames(filter)
    if filter.label == 'rife' then return true end
    local file = filter.name == 'vapoursynth' and filter.params and (filter.params.file or ''):lower():match('[^/\\]*$') or ''
    return file:find('^memc') or file:find('rife') or file:find('drba') or file:find('svp')
end

-- The filter reads frames from memory, and other kinds of hardware decoding leave them in the GPU
local decoding
local function copy_back(needed)
    local now = mp.get_property('hwdec', 'no')
    if needed and now ~= 'no' and now ~= '' and not now:find('copy') then
        decoding = now
        mp.set_property('hwdec', 'auto-copy')
    elseif not needed and decoding then
        mp.set_property('hwdec', decoding)
        decoding = nil
    end
end

local function apply()
    local filters = {}
    for _, f in ipairs(mp.get_property_native('vf')) do
        if f.label ~= 'rife' and not (on and makes_frames(f)) then filters[#filters + 1] = f end
    end
    copy_back(on)
    if on then
        local given = {Level = wanted(), Status = status, Fps_Out = target == 60 and 'auto' or target}
        if options.model ~= '' then given.Model = options.model end
        -- mpv asks for as many frames ahead as the processor has threads, and those are lost when the filter changes
        local params = {file = script, ['user-data'] = utils.format_json(given), ['concurrent-frames'] = '6'}
        filters[#filters + 1] = {name = 'vapoursynth', label = 'rife', params = params}
    end
    mp.set_property_native('vf', filters)
end

-- Not what was chosen last: another key may have replaced the filter
local function running()
    for _, f in ipairs(mp.get_property_native('vf')) do
        if f.label == 'rife' then return true end
    end
    return false
end

local function rate(name) return ('%.2f'):format(mp.get_property_number(name, 0)):gsub('%.?0+$', '') end

local function describe()
    local screen = '    屏幕 ' .. rate('display-fps') .. ' Hz'
    if not running() then return '补帧：关    原片 ' .. rate('container-fps') .. ' 帧/秒' .. screen end
    local text = '补帧：开    ' .. rate('container-fps') .. ' → ' .. rate('estimated-vf-fps') .. ' 帧/秒' .. screen
    local file = io.open(status)
    local now = file and utils.parse_json(file:read('*a'))
    if file then file:close() end
    if now and not now.new_frames then return text .. '\n片源帧率已足够高，无需补帧' end
    if now then
        text = text .. ('\n级别：%s（所选：%s）    每个新画面 %.1f 毫秒，95%% 不超过 %.1f    迟到 %.0f%%，跳过 %d')
            :format(name_of(now.level), name_of(level), now.mean_ms, now.p95_ms, 100 * now.late, now.left_out)
        if now.processor then text = text .. '\n由处理器计算：' .. now.device end
    end
    return text
end

local overlay = mp.create_osd_overlay('ass-events')
local timer = mp.add_periodic_timer(0.5, function()
    overlay.data = '{\\an7\\fs28}' .. describe():gsub('\n', '\\N')
    overlay:update()
end, true)

mp.add_key_binding(nil, 'switch', function()
    on = not running()
    apply()
    mp.osd_message(on and '补帧：开' or '补帧：关', 2)
end)
mp.add_key_binding(nil, 'status', function()
    if timer:is_enabled() then
        timer:kill()
        overlay:remove()
    else
        timer:resume()
    end
end)
mp.add_key_binding(nil, 'rate', function()
    target, on = target == 60 and 120 or 60, true
    apply()
    mp.osd_message('补帧到 ' .. target .. ' 帧/秒', 2)
end)
mp.register_script_message('level', function(name)
    level, on = name, true
    apply()
    mp.osd_message('补帧级别：' .. name_of(name), 2)
end)
if on then apply() end
