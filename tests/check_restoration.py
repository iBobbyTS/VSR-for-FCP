"""Exercise the packaged model with the same Swift pipeline used by the effect."""
from pathlib import Path
import sys
import subprocess
import cv2
import numpy as np
import torch

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT/'tools'))
from export_sttn import CenterOutput, VSR, load_generator, patches, restore

folder = Path(sys.argv[1]).resolve()
folder.mkdir(exist_ok=True, parents=True)
runner = folder/'restore'
model = ROOT/'outputs/VSR (Debug).app/Contents/PlugIns/VSR.pluginkit/Contents/Resources/STTNAuto.mlmodelc'
subprocess.run(['swiftc','-O','Plugin/Restorer.swift','Plugin/FramePlan.swift','tests/Restoration.swift','-o',runner], cwd=ROOT, check=True)
net = load_generator()
center = CenterOutput(load_generator()).eval()
grid = torch.arange(3*64*30*160).reshape(3,64,30,160)
for w,h in net.transformer[0].attention.patchsize:
    ref = grid.view(1,3,64,30//h,h,160//w,w).permute(0,1,3,5,2,4,6).reshape(1,-1,64*h*w)
    assert torch.equal(patches(grid,w,h), ref)
    assert torch.equal(restore(ref,grid.shape,w,h), grid)

for path in sorted((VSR/'test').glob('test*.mp4')):
    video = cv2.VideoCapture(str(path))
    video.set(cv2.CAP_PROP_POS_FRAMES, 60)
    frames = []
    for _ in range(3):
        ok, image = video.read()
        assert ok
        frames.append(cv2.cvtColor(cv2.resize(image,(640,360)),cv2.COLOR_BGR2RGBA))
    video.release()
    data = np.stack(frames)
    data.tofile(folder/'frames.rgba')
    subprocess.run([runner, folder, model],check=True)
    actual = np.fromfile(folder/'repaired.rgba','uint8').reshape(360,640,4)[240:,40:600,:3]
    x = torch.from_numpy(data[:,240:,:,:3]).permute(0,3,1,2).contiguous().float()/255*2-1
    with torch.no_grad():
        reference = net(x[None])[1:2]
        # Check the full strip before any crop, scaling or integer conversion.
        torch.testing.assert_close(center(x[None]), reference, rtol=0, atol=1e-4)
        target = (reference[0].permute(1,2,0).numpy()[:,40:600]+1)*127.5
    err = np.abs(target-actual).mean()
    print(path.name, 'ROI MAE / 255:',err, flush=True)
    assert err < 1.0
