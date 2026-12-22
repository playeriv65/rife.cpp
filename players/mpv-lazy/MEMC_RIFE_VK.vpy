### https://github.com/playeriv65/rife.cpp
### RIFE 补帧，N卡 / A卡 / I卡通用（Vulkan），换分辨率不用重新生成引擎

from fractions import Fraction

from vapoursynth import core

############
# 用户选项 #
############

H_Pre = 0
Model = "4.25.lite-exits"
Fps_Num = 2
Fps_Den = 1
Fps_Out = 0
Sc_Mode = 1
Load = 0.7
Gpu = 0
## 整数，网络分析运动时画面的最大高度，越小越快，0为按模型自带的速度档。输出始终是片源的分辨率
## <"4.25.lite-exits"|"nightly"> 使用的模型。前者由官方 4.25.lite 微调而来；nightly 是本项目还在训练的网络，随时会变
## 整数，Fps_Num/Fps_Den 的值即帧率倍数，非整数倍与可变帧率的片源也不会音画偏移
## 整数
## <0|-1|目标帧率> 0为按倍数，-1为补到显示器的刷新率，其它值为补到该帧率（此时忽略倍数）
## <0|1> 场景切换检测，0为禁用
## 浮点，补帧最多占用显卡的时间比例。模型有多个速度档，据此逐帧选档，跟不上时降档而不丢帧
## 使用的显卡序号，0为排序一号，名称列表见 core.rifecpp.Devices()

clip = video_in  # noqa: F821
rate = display_fps if Fps_Out < 0 else Fps_Out  # noqa: F821
if rate:
    rate = Fraction(rate).limit_denominator(1001)
    options = {"fps_num": rate.numerator, "fps_den": rate.denominator}
else:
    options = {"factor_num": Fps_Num, "factor_den": Fps_Den}

if not Sc_Mode:
    options["cut"] = 1

if not rate or rate > container_fps * 1.01:  # noqa: F821
    clip = core.rifecpp.RIFE(
        clip,
        model=Model,
        network_height=H_Pre,
        realtime=Load,
        gpu_id=Gpu,
        **options,
    )

clip.set_output()
