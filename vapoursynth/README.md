# VapourSynth plugin

`core.rifecpp.RIFE(clip, model="4.25.lite-exits", factor_num=2, factor_den=1, fps_num=0, fps_den=1, network_height=0, cut=0.5, same=0.5, realtime=0, gpu_id=0)`

| | |
|---|---|
| `clip` | YUV 4:2:0, 4:2:2, 4:4:4 or RGB, 8 to 16 bit integers. The output has the same format. Colours follow the frame properties |
| `model` | name of a file `models/rife-<name>.gguf` beside the plugin, or the path of a file |
| `factor_num`, `factor_den` | output frames per source frame; 5 and 2 make 60 fps of 24. Source frames of different duration are divided each by itself |
| `fps_num`, `fps_den` | output frame rate instead of a factor |
| `network_height` | most lines of the picture that the network sees; 0: as the levels of the model say (1080). Less is faster; the output is always sampled from the full frames |
| `cut` | above this difference (0 to 1) two frames are different scenes and the first one is shown until the second; 1 turns it off |
| `same` | below this change (in 8-bit steps, of a small area) two frames are the same picture, and nothing is computed; 0 turns it off |
| `realtime` | share of the playing time that the GPU may use, for example 0.7: the best level of the model that keeps to it, chosen for every frame. 0: always the best level |
| `gpu_id` | index into `core.rifecpp.Devices()["name"]` |

The minimum is VapourSynth R55. Its header `VapourSynth4.h` is LGPL-2.1 and not part of this repository; a program that uses only declarations and short inline functions of a header is free of that license
(section 5).
