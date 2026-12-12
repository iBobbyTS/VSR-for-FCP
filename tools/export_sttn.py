"""Export STTN_AUTO. The plugin uses three inputs and a single center output."""
import argparse
import math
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


class BlockDot(torch.nn.Module):
    """Split the feature dimension, preserving one softmax over all keys."""
    def forward(self, q, k, v):
        # Fixed 640x120 strip. The four heads have different patch areas.
        d = int(q.size(-1))
        count = {76800: 64, 12288: 8, 3200: 8, 960: 1}[d]
        if count > 1:
            a = q.reshape(int(q.size(1)), count, d // count).transpose(0, 1)
            b = k.reshape(int(k.size(1)), count, d // count).transpose(0, 1)
            scores = (a @ b.transpose(1, 2)).sum(dim=0, keepdim=True)
        else:
            scores = q @ k.transpose(-2, -1)
        weights = (scores / math.sqrt(d)).softmax(dim=-1)
        return weights @ v, weights


class Attention(torch.nn.Module):
    def __init__(self, original):
        super().__init__()
        self.source = original

    def forward(self, x, b, c, center_only=False):
        a = self.source
        queries = a.query_embedding(x[1:2] if center_only else x).chunk(4, dim=1)
        keys = a.key_embedding(x).chunk(4, dim=1)
        values = a.value_embedding(x).chunk(4, dim=1)
        heads = []
        for (w, h), q, k, v in zip(a.patchsize, queries, keys, values):
            y, _ = a.attention(*(patches(z, w, h) for z in (q, k, v)))
            heads.append(restore(y, q.shape, w, h))
        return a.output_linear(torch.cat(heads, dim=1))


class CenterOutput(torch.nn.Module):
    def __init__(self, net):
        super().__init__()
        self.net = net
        for block in net.transformer:
            block.attention.attention = BlockDot()
            block.attention = Attention(block.attention)

    def forward(self, frames):
        features = self.net.encoder(frames[0])
        for block in self.net.transformer[:-1]:
            features = block(dict(x=features, b=1, c=256))['x']
        # Only the final block can discard the neighbors' queries. Its keys
        # and values still span all three frames.
        last = self.net.transformer[-1]
        center = features[1:2] + last.attention(features, 1, 256, center_only=True)
        center = center + last.feed_forward(center)
        return torch.tanh(self.net.decoder(center))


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
    if args.frames == 3:
        net = CenterOutput(net).eval()
        y = y[1:2]
        # Block reductions change the floating-point summation order.
        torch.testing.assert_close(net(x), y, rtol=0, atol=1e-4)
    else:
        # Keep non-plugin benchmark windows in the upstream all-output format.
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
