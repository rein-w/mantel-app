"""python3 make_icon.py DEST: writes DEST/AppIcon.icon for Mantel, in the family's shape and shadow."""
import json, shutil, sys
from pathlib import Path
here, dest = Path(__file__).resolve().parent, Path(sys.argv[1])
srgb = lambda h: 'srgb:'+','.join(f'{int(h[i:i+2], 16)/255:.5f}' for i in (0, 2, 4))+',1.00000'
icon = dest/'AppIcon.icon'; (icon/'Assets').mkdir(parents=True)
shutil.copy(here/'mantel.png', icon/'Assets/object.png')
json.dump({'fill': {'linear-gradient': [srgb('FFF6EC'), srgb('FFD9B8')]},
 'groups': [{'layers': [{'glass': False, 'image-name': 'object.png', 'name': 'object', 'position': {'scale': .74, 'translation-in-points': [0, 0]}}],
 'shadow': {'kind': 'neutral', 'opacity': .5}, 'translucency': {'enabled': False, 'value': .5}}],
 'supported-platforms': {'squares': ['macOS']}}, open(icon/'icon.json', 'w'), indent=1)
c = lambda h: {'color-space': 'srgb', 'components': dict(red=f'0x{h[:2]}', green=f'0x{h[2:4]}', blue=f'0x{h[4:]}', alpha='1.000')}
col = dest/'Assets.xcassets/AccentColor.colorset'; col.mkdir(parents=True); info = {'author': 'xcode', 'version': 1}
json.dump({'info': info}, open(dest/'Assets.xcassets/Contents.json', 'w'))
json.dump({'info': info, 'colors': [{'idiom': 'universal', 'color': c('E8552B')},
 {'idiom': 'universal', 'appearances': [{'appearance': 'luminosity', 'value': 'dark'}], 'color': c('F26A3F')}]}, open(col/'Contents.json', 'w'), indent=1)
