### https://github.com/playeriv65/rife.cpp
### RIFE 补帧，N卡 / A卡通用（Vulkan，I卡没测过），换分辨率不用重新生成引擎

import json
from fractions import Fraction
from pathlib import Path

from vapoursynth import core

############
# 用户选项 #
############

Fps_Out = "auto"
Display = 0
Keep_Source = 0
H_Pre = 0
Screen_W = 0
Screen_H = 0
Model = "rife-4.25-lite-enhanced"
Level = "quality"
Sc_Mode = 1
Load = 0.7
Gpu = "auto"
Log = ""
Status = ""
Limit = ""
## <"auto"|"2x"|"display"|帧率> 输出帧率。"auto" 为显示器刷新率除以整数，取最接近 60 且不低于 48 的，每帧显示的时间一样长：60、120、240 Hz 为 60，144 Hz 为 72，100 Hz 为 50，165 Hz 为 55
##   显示器开着可变刷新率（G-Sync / FreeSync / VRR）时脚本看不出来，24、25 帧的片源建议手动选 "2x"。"display" 为补到显示器的刷新率
## 数字，显示器的刷新率，0 为用 mpv 报告的
## <0|1> 只对 60 这样的固定帧率有效。0 为每一步间隔相等，24 帧补到 60 帧时每两帧原始画面只显示一帧；1 为每帧原始画面都显示一次，新画面更少，间隔略有不均，适合介意补帧瑕疵的人
## 整数，网络分析运动时画面的最大高度，越小越快，0 为按模型自带的速度档。不影响输出的分辨率
## 整数，屏幕的宽和高（像素）。片源更大时输出直接缩到放得进屏幕的大小，4K 片源省很多；0 为不限
## <"rife-4.25-lite-enhanced"|"rife-4.25-lite"> 使用的模型。前者由官方 4.25 lite 微调而来，插件自带；后者是官方原版，需要另外下载，放进插件旁的 models 文件夹
## <"smooth"|"balanced"|"quality"|"720/4" 这样的一档> 流畅、平衡、画质三个预设，跟不上时会自动降档。也可以自己指定：网络看到的画面最多几行，算到第几级为止，如 "720/4"、"1080/3"、"all/4"（全部行），指定后不会自动换档，跟不上就少补几帧
## <0|1> 场景切换检测，0 为禁用
## 浮点，补帧最多占用显卡的时间比例。模型有多个速度档，据此逐帧选档
## <"auto"|序号> 计算设备。"auto" 为自动选择显卡，没有可用的显卡时由处理器计算；也可以填显卡序号，名称列表见 core.rifecpp.Devices()，-1 为处理器
## 文件路径，每段播放结束时写一行：每个新画面耗时的平均值、P90、P95、P99、最大值和超时比例。"" 为不写
## 文件路径，播放时每秒重写一次最近两秒的状态（JSON），结束时删除；不需要补帧时内容是 {"new_frames": false}。"" 为不写
## 文件路径，给播放器等程序随时调整用，每 0.1 秒看一次。里面写当时要用的档位，写法同 Level；"max-720/4" 为从这一档往下自动选；"none" 为暂停做新画面；后面可以再写一个数，如 "balanced 0.4"，让显卡在每段计算之后空出 0.4 倍的时间给别的程序画图。没有文件则按 Level。"" 为不看

# A program that starts mpv may give options as JSON, and mpv hands them on: vf=vapoursynth=file=...:user-data={"Level": "smooth"}
for name, value in json.loads(globals().get("user_data") or "{}").items():
    if name not in globals():
        raise ValueError(f"MEMC_RIFE_VK.vpy has no option {name}")
    globals()[name] = value


def output_rate(display):
    """For "auto": the refresh rate of the display divided by a whole number, so that every frame is shown equally long. The one nearest to 60, not under 48"""
    if not display:
        return 60
    rates = [display / n for n in range(1, int(display / 47.5) + 1)] or [display]
    return min(rates, key=lambda rate: (round(abs(rate - 60), 1), -rate))


clip = video_in  # noqa: F821
if isinstance(Level, dict):  # what a preset was found to be on this computer, by the lines of the video up to which it counts
    sizes = sorted(Level, key=int)
    Level = Level[next((size for size in sizes if int(size) >= min(clip.width, clip.height)), sizes[-1])]
source, display = container_fps, Display or display_fps or 0  # noqa: F821
display = display if display > 0 else 0  # mpv says NaN where a screen has no refresh rate
rate = output_rate(display) if Fps_Out == "auto" else display if Fps_Out == "display" else Fps_Out
if rate == "2x":
    options = {"factor_num": 2}
else:
    # Film counts 24000/1001 frames per second: with 60000/1001 the five steps of 24 to 60 stay the same through the whole film, and 120000/1001 shows every frame
    # of it. A display says 119.98 or so
    ntsc = abs(source * 1.001 - round(source * 1.001)) < 1e-3
    even = abs(rate * 2 / source - round(rate * 2 / source)) < 0.01
    rate = Fraction(round(rate) * 1000, 1001) if ntsc and even else Fraction(rate).limit_denominator(1001)
    options = {"fps_num": rate.numerator, "fps_den": rate.denominator, "keep_source": Keep_Source}

if not Sc_Mode:
    options["cut"] = 1
if Log:
    options["log"] = Log
if Status:
    options["status"] = Status
if Limit:
    options["limit"] = Limit

if Gpu != "auto":
    options["gpu_id"] = Gpu

makes_frames = rate == "2x" or rate > source * 1.01
if Status:  # else nobody could tell a video that needs no new frames from one that is not ready yet
    Path(Status).unlink(missing_ok=True)
    if not makes_frames:  # whole or not there, as the plugin writes it
        Path(Status + ".part").write_text('{"new_frames": false}\n')
        Path(Status + ".part").replace(Status)
if makes_frames:
    clip = core.rifecpp.RIFE(
        clip,
        model=Model,
        network_height=H_Pre,
        max_width=Screen_W,
        max_height=Screen_H,
        realtime=Load,
        level=Level,
        **options,
    )

clip.set_output()
