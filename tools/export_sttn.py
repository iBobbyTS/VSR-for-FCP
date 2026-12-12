"""Export the upstream STTN_AUTO generator for a fixed temporal window."""
import argparse
from pathlib import Path
import sys
import hashlib
import cv2
import torch

ROOT = Path(__file__).resolve().parents[1]
VSR = ROOT / 'reference/video-subtitle-remover'
sys.path.insert(0, str(VSR))
from backend.inpaint.sttn.auto_sttn import InpaintGenerator

WEIGHTS = VSR / 'backend/models/sttn-auto/infer_model.pth'


def patches(x, width, height):
    # Move patch rows, then columns ahead of channels without a rank-7 tensor.
    t, c, h, w = x.shape
    rows, cols = h // height, w // width
    x = x.reshape(t, c, rows, height*w).transpose(1, 2)
    x = x.reshape(t*rows, c*height, cols, width).transpose(1, 2)
    return x.reshape(1, t*rows*cols, c*height*width)


def restore(x, shape, width, height):
    t, c, h, w = shape
    rows, cols = h // height, w // width
    x = x.reshape(t*rows, cols, c*height, width).transpose(1, 2)
    x = x.reshape(t, rows, c, height*w).transpose(1, 2)
    return x.reshape(t, c, h, w)


class Attention(torch.nn.Module):
    def __init__(self, original):
        super().__init__()
        self.source = original

    def forward(self, x, b, c):
        a = self.source
        groups = [layer(x).chunk(4, dim=1) for layer in
                  (a.query_embedding, a.key_embedding, a.value_embedding)]
        heads = []
        for (w, h), q, k, v in zip(a.patchsize, *groups):
            y, _ = a.attention(*(patches(z, w, h) for z in (q, k, v)))
            heads.append(restore(y, q.shape, w, h))
        return a.output_linear(torch.cat(heads, dim=1))


def load_generator():
    net = InpaintGenerator(init_weights=False)
    net.load_state_dict(torch.load(WEIGHTS, map_location='cpu', weights_only=True)['netG'])
    return net.eval()


def sample(video, count, start=0):
    cap = cv2.VideoCapture(str(video))
    cap.set(cv2.CAP_PROP_POS_FRAMES, start)
    frames = []
    try:
        for _ in range(count):
            ok, frame = cap.read()
            if not ok:
                raise ValueError(f'Cannot read {count} frames from {video}')
            strip = frame[-(frame.shape[1]*3//16):]
            frames.append(cv2.resize(strip, (640, 120))[:, :, ::-1].copy())
    finally:
        cap.release()
    return torch.stack([torch.from_numpy(f) for f in frames]).permute(
        0, 3, 1, 2).contiguous().float().div(255).mul(2).sub(1).unsqueeze(0)


@torch.no_grad()
def main():
    p = argparse.ArgumentParser()
    p.add_argument('out', type=Path)
    p.add_argument('--frames', type=int, default=3, choices=range(1, 17))
    p.add_argument('--video', type=Path, default=VSR/'test/test3.mp4')
    p.add_argument("--start", type=int, default=60)
    args = p.parse_args()
    args.out.mkdir(exist_ok=True, parents=True)
    x = sample(args.video, args.frames, args.start)
    net = load_generator()
    y = net(x)
    print('weights', hashlib.sha256(WEIGHTS.read_bytes()).hexdigest(), 'input', x.shape)
    for block in net.transformer:
        block.attention = Attention(block.attention)
    torch.testing.assert_close(net(x), y, rtol=0, atol=0)
    x.numpy().tofile(args.out/'input.f32')
    y.numpy().tofile(args.out/'reference.f32')
    import coremltools as ct
    traced = torch.jit.trace(net, x, check_trace=False)
    model = ct.convert(traced, inputs=[ct.TensorType(name='frames', shape=x.shape)],
                       outputs=[ct.TensorType(name='restored')],
                       minimum_deployment_target=ct.target.macOS14,
                       compute_precision=ct.precision.FLOAT16, skip_model_load=True)
    model.save(str(args.out/'STTNAuto.mlpackage'))


if __name__ == '__main__':
    main()
