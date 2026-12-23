-- Turns MEMC_RIFE_VK.vpy on and off in mpv, limits its quality, and shows what it does. In input.conf:
--   TAB        script-binding rife/switch
--   Shift+TAB  script-binding rife/status
--   1          script-message-to rife quality fastest      (fast, balanced, high, best)
--   6          script-binding rife/rate                    (60 or 120 frames per second)
local utils = require 'mp.utils'

local script = '~~/vs/MEMC_RIFE_VK.vpy'
local status = mp.command_native({'expand-path', '~~/rife-status.json'})
local names = {fastest = '最快', fast = '较快', balanced = '均衡', high = '高画质', best = '最高画质'}
local on, quality, target = true, 'best', 60

local function apply()
    local filters = {}
    for _, f in ipairs(mp.get_property_native('vf')) do
        if f.label ~= 'rife' then filters[#filters + 1] = f end
    end
    if on then
        local options = utils.format_json({Quality = quality, Status = status, Fps_Out = target == 60 and 'auto' or target})
        -- mpv asks for as many frames ahead as the processor has threads, and those are lost when the filter changes
        local params = {file = script, ['user-data'] = options, ['concurrent-frames'] = '6'}
        filters[#filters + 1] = {name = 'vapoursynth', label = 'rife', params = params}
    end
    mp.set_property_native('vf', filters)
end

local function rate(name) return ('%.2f'):format(mp.get_property_number(name, 0)):gsub('%.?0+$', '') end

local function describe()
    local screen = '    屏幕 ' .. rate('display-fps') .. ' Hz'
    if not on then return '补帧：关    原片 ' .. rate('container-fps') .. ' 帧/秒' .. screen end
    local text = '补帧：开    ' .. rate('container-fps') .. ' → ' .. rate('estimated-vf-fps') .. ' 帧/秒' .. screen
    local file = io.open(status)
    local now = file and utils.parse_json(file:read('*a'))
    if file then file:close() end
    if now and not now.new_frames then return text .. '\n片源帧率已经够高，不需要补帧' end
    if now then
        text = text .. ('\n档位：%s（上限 %s）    每个新画面 %.1f 毫秒，95%% 不超过 %.1f    迟到 %.0f%%，略过 %d')
            :format(names[now.quality], names[quality], now.mean_ms, now.p95_ms, 100 * now.late, now.left_out)
    end
    return text
end

local overlay = mp.create_osd_overlay('ass-events')
local timer = mp.add_periodic_timer(0.5, function()
    overlay.data = '{\\an7\\fs28}' .. describe():gsub('\n', '\\N')
    overlay:update()
end, true)

mp.add_key_binding(nil, 'switch', function()
    on = not on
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
mp.register_script_message('quality', function(name)
    quality, on = name, true
    apply()
    mp.osd_message('补帧档位上限：' .. names[name], 2)
end)
apply()
