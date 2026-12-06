#!/usr/bin/env python3
"""Build macOS icon sizes from the original AppIconArtwork render. No network access."""
import json
import pathlib
import shutil
import subprocess
import sys
import struct
root = pathlib.Path(__file__).resolve().parents[1]
source = pathlib.Path(sys.argv[1]).resolve()
assets = root / 'Release/Assets.xcassets/AppIcon.appiconset'
iconset = root / 'Release/Vespera.iconset'
resources = root / 'Sources/PlatenMac/Resources'
assets.mkdir(parents=True, exist_ok=True)
iconset.mkdir(parents=True, exist_ok=True)
items = []
for points in [16, 32, 128, 256, 512]:
    for scale in [1, 2]:
        pixels = points * scale
        filename = f'icon_{points}x{points}' + ('@2x' if scale == 2 else '') + '.png'
        subprocess.run(['/usr/bin/sips', '-z', str(pixels), str(pixels), str(source), '--out', str(iconset / filename)], check=True, stdout=subprocess.DEVNULL)
        shutil.copy2(iconset / filename, assets / filename)
        items.append({'idiom':'mac', 'size':f'{points}x{points}', 'scale':f'{scale}x', 'filename':filename})
(assets/'Contents.json').write_text(json.dumps({'images':items,'info':{'author':'Vespera','version':1}}, indent=2))
(root/'Release/Assets.xcassets/Contents.json').write_text(json.dumps({'info':{'author':'Vespera','version':1}}, indent=2))
shutil.copy2(source, resources/'AppIcon-1024.png')
# Modern ICNS stores PNG representations in tagged chunks. This also works
# when iconutil cannot access the image-conversion service in a sandbox.
types = {'icp4':'icon_16x16.png','ic11':'icon_16x16@2x.png',
         'icp5':'icon_32x32.png','ic12':'icon_32x32@2x.png',
         'ic07':'icon_128x128.png','ic13':'icon_128x128@2x.png',
         'ic08':'icon_256x256.png','ic14':'icon_256x256@2x.png',
         'ic09':'icon_512x512.png','ic10':'icon_512x512@2x.png'}
chunks = b''
for code, filename in types.items():
    png = (iconset/filename).read_bytes()
    chunks += code.encode('ascii') + struct.pack('>I',len(png)+8) + png
(resources/'Vespera.icns').write_bytes(b'icns'+struct.pack('>I',len(chunks)+8)+chunks)
print('Generated ten macOS PNG representations, AppIcon asset catalog, and Vespera.icns')
