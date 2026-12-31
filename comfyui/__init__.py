"""ComfyUI node: more frames for a video, with rife.cpp."""

import comfy.model_management as management
import comfy.utils
import rife
import torch


def device(backend):
    """The NVIDIA GPU that ComfyUI uses, among those of Vulkan or CUDA. None where it uses something else, which has no name that both know: any, or the processor"""
    used = management.get_torch_device()
    if used.type != 'cuda' or not torch.version.cuda:  # ROCm says cuda too
        return None
    its, found = torch.cuda.get_device_properties(used), rife.devices(backend)
    for i, one in enumerate(found):
        if one.uuid == str(its.uuid):
            return i
    names = ', '.join(one.name for one in found) or 'none'
    raise RuntimeError(
        f'rife.cpp does not find the GPU of ComfyUI, {its.name} ({used}), with the backend {backend}. It finds: {names}'
    )


# The presets and every level of docs/levels.md
LEVELS = ['smooth', 'balanced', 'quality', '360-4', '480-4', '720-4', '720-5', '1080-4', '1080-5', 'full-5']


class RifeCpp:
    DESCRIPTION = 'More frames for a video, computed by the network RIFE.'
    CATEGORY = 'video'
    RETURN_TYPES = ('IMAGE',)
    FUNCTION = 'run'

    @classmethod
    def INPUT_TYPES(cls):
        return {
            'required': {
                'images': ('IMAGE',),
                'factor': (
                    'FLOAT',
                    {
                        'default': 2,
                        'min': 1,
                        'max': 60,
                        'step': 0.001,
                        'tooltip': 'Times as many frames: 3.75 makes 60 frames per second of 16. Multiply the frame rate of the video by it.',
                    },
                ),
                'level': (
                    LEVELS,
                    {
                        'default': 'quality',
                        'tooltip': 'smooth and balanced are faster. 720-5: the network sees at most 720 lines and stops after 5 blocks.',
                    },
                ),
                'keep_cuts': (
                    'BOOLEAN',
                    {'default': True, 'tooltip': 'No frames that mix two scenes: the one before a cut is repeated.'},
                ),
                'backend': (
                    ['vulkan', 'cuda'],
                    {'default': 'vulkan', 'tooltip': 'cuda: for NVIDIA GPUs, the same pictures.'},
                ),
            }
        }

    def run(self, images, factor, level, keep_cuts, backend='vulkan'):
        images = images[..., :3]
        count = rife.count(len(images), factor)
        management.free_memory(2 * 1024**3, management.get_torch_device())
        management.soft_empty_cache()  # nobody else can use what PyTorch keeps for later
        out = torch.empty((count, *images.shape[1:]), device=images.device)
        bar = comfy.utils.ProgressBar(count)
        between = rife.Interpolator(level=level, device=device(backend), backend=backend)
        for n, picture in enumerate(between.frames(images, factor, keep_cuts)):
            out[n] = picture
            bar.update(1)
            management.throw_exception_if_processing_interrupted()
        return (out,)


NODE_CLASS_MAPPINGS = {'RifeCpp': RifeCpp}
NODE_DISPLAY_NAME_MAPPINGS = {'RifeCpp': 'RIFE frame interpolation (rife.cpp)'}
