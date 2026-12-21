"""Build the four CML application resources, or prepare a local Slate replacement."""
import argparse
from hashlib import sha256
from pathlib import Path
from statistics import median_low
from urllib.request import urlopen
from zipfile import ZipFile
import json
from PIL import Image, ImageFont
from fontTools.ttLib import TTFont

EXAMPLE = '房车公园 大商场 石材厂 10L 马克杯 2F 办公 1F 技工 -1F 仓库 需大锤 罐头厂 书店 餐饮 玩具 ABC 123'
PUNCT = '、。，“”‘’！？；：（）【】《》…—·　'
NEGATIVE = '龘𠮷🙂'
SIZE, BASE = 32, 32


def repertoire(sample):
    chars = set(map(chr, range(32, 127))) | set(EXAMPLE + PUNCT)
    if not sample:
        for lead in range(0xb0, 0xf8):
            for trail in range(0xa1, 0xff):
                chars.update(bytes([lead, trail]).decode('gb2312', errors='ignore'))
        chars.update(map(chr, range(0xff01, 0xff5f)))
        chars.update('￥～「」『』〈〉〔〕→←↑↓±×÷℃°㎡²³•★☆○●△▲▽▼※—–‑−№')
    return sorted(map(ord, chars))


def raster(font, cp):
    ch = chr(cp)
    source_mask, (left, top) = font.getmask2(ch, mode='L', anchor='ls')
    advance = round(font.getlength(ch))
    if ch.isspace():
        return Image.new('L', (advance, 1)), 0, BASE, advance
    alpha = Image.frombytes('L', source_mask.size, bytes(source_mask))
    box = alpha.getbbox()
    assert box and advance > 0, hex(cp)
    return alpha.crop(box), left + box[0], BASE + top + box[1], advance


def write(path, text):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(text.encode('utf-8'))


RAW = 'https://raw.githubusercontent.com/'
REED = RAW+'lxgw/LxgwWenKai/v1.530/'
RICE = RAW+'Euphrosina/nuokai/v0.4/'
SLATE = 'https://github.com/lxgw/LxgwNeoXiHei/releases/download/v1.309/'
ORIGINAL = 'https://moji.or.jp/wp-content/ipafont/IPAexfont/ipaexg00401.zip'
INK = 'https://developer.huawei.com/images/download/general/HarmonyOS-Sans.zip'
SC = 'HarmonyOS Sans/HarmonyOS_Sans_SC/'
MANIFEST = 'lua/client/generated/CML_CanvasFontsData.lua'
SOURCES = {
    'reed': ('LxgwWenKai-LXGWWenKai-Regular.ttf',REED+'fonts/TTF/LXGWWenKai-Regular.ttf',
             '2d73eea94ad808999d90c0000c239a84a33b09d4bc6ab6c5b8bbf1eda8a7fc8b'),
    'reed_license': ('LxgwWenKai-OFL.txt',REED+'OFL.txt',
                     '1a25e35da1031c6c3436fde545bb9cb5aca954e9873afe510c834b8b79bd21a0'),
    'rice': ('nuokai-Nuokai-Regular.ttf',RICE+'fonts/Nuokai-Regular.ttf',
             '845aa262b03d95cdab5a6093128d45a2299faecb84b2d3ccbf3c9479f74560a7'),
    'rice_license': ('nuokai-OFL.txt',RICE+'OFL.txt',
                     '60a474c0652d9a01c62ce09177344fa7c5a54c90ae17d878cd1dd19c660b1534'),
    'slate': ('LXGWNeoXiHei.ttf',SLATE+'LXGWNeoXiHei.ttf',
              '2e938517d1bb2d23c452829bac6c2830a4577d9eebbad22445c5c4191eb4308f'),
    'original': ('Slate-ipaexg00401.zip',ORIGINAL,
                 '4ab6fee94bf6f94b3eeb31be2b73c559f738dc6b336d722d5301b1f3f592f850'),
    'ink': ('HarmonyOS-Sans.zip',INK,
            'fb02c86e358cd9aad8d4dfa957ee502381e7ee2e94499a9133add4324b6ce69a')}
FACES = ('reed','rice','slate','ink')
LABELS = {'reed':'LXGW WenKai Regular v1.530','rice':'Nuokai Regular v0.4',
          'slate':'LXGW Neo XiHei v1.309','ink':'HarmonyOS Sans SC Regular',
          'original':'IPAex Gothic 004.01'}


def get_source(key, args):
    filename, url, digest = SOURCES[key]
    path = args.sources/filename
    if not path.exists() and args.fetch:
        with urlopen(url, timeout=240) as response:
            data = response.read()
        if sha256(data).hexdigest() != digest:
            raise ValueError('Unexpected download '+url)
        path.parent.mkdir(parents=True,exist_ok=True)
        path.write_bytes(data)
    if sha256(path.read_bytes()).hexdigest() != digest:
        raise ValueError('Wrong input '+str(path))
    return path


def save(path, data):
    path.parent.mkdir(parents=True,exist_ok=True)
    path.write_bytes(data)


def prepare(key, folder, args):
    from io import BytesIO
    path = get_source(key,args)
    _, url, digest = SOURCES[key]
    details = f'{LABELS[key]}\n{url}\nSource SHA-256 {digest}\n'
    if key in ('reed','rice'):
        lic = get_source(key+'_license',args)
        save(folder/'OFL.txt',lic.read_bytes())
        details += 'SIL Open Font License 1.1. See OFL.txt.\n'+SOURCES[key+'_license'][1]+'\n'
        face = path.read_bytes()
    elif key == 'ink':
        with ZipFile(path) as z:
            face = z.read(SC+'HarmonyOS_Sans_SC_Regular.ttf')
            save(folder/'LICENSE.txt',z.read(SC+'LICENSE.txt'))
        save(folder/'HarmonyOS_Sans_SC_Regular.ttf',face)
        details += ('This software uses HarmonyOS Sans Fonts. Copyright 2021 Huawei Device Co., Ltd.\n'
                    'See LICENSE.txt for the HarmonyOS Sans Fonts License Agreement.\n'
                    'Original SC Regular TTF included unchanged with Custom Map Labels.\n'
                    'The application draws text from cached 32px renderings. Do not distribute separately.\n')
    else:
        with ZipFile(get_source('original',args)) as z:
            lic = 'IPA_Font_License_Agreement_v1.0.txt'
            save(folder/lic,z.read('ipaexg00401/'+lic))
            face = z.read('ipaexg00401/ipaexg.ttf') if key=='original' else path.read_bytes()
        details += ('IPA Font License 1.0. See IPA_Font_License_Agreement_v1.0.txt.\n'
                    'Original IPAex Gothic by Information-technology Promotion Agency, Japan.\n'
                    'https://moji.or.jp/ipafont/ipaex00401/\n'
                    'See RESTORE.txt and build_fonts.py.txt to use the original source.\n')
        save(folder/'build_fonts.py.txt',Path(__file__).read_bytes().replace(b'\r\n',b'\n'))
        write(folder/'RESTORE.txt',RESTORE)
    if key!='ink':
        details += ('Modified version: selected characters, renamed and rasterized to white RGBA\n'
                    'bitmap pages with coverage in alpha and BMFont text metrics. The same\n'
                    'upstream font license applies to these derived font files. No endorsement.\n')
    with TTFont(BytesIO(face)) as t:
        cmap = t.getBestCmap()
        details += f"TTF SHA-256 {sha256(face).hexdigest()}\n{t['name'].getDebugName(0)}\n{t['name'].getDebugName(5)}\n"
    write(folder/'SOURCE.txt', ('Custom Map Labels / '+('HarmonyOS Sans SC Regular' if key=='ink' else 'CML '+('Slate' if key=='original' else key.title())))+'\n'+details)
    return ImageFont.truetype(BytesIO(face), SIZE, layout_engine=ImageFont.Layout.BASIC),cmap


def compact(field, value):
    pieces = [f'      "{value[i:i+120]}",' for i in range(0,len(value),120)]
    return '    '+field+'=table.concat({\n'+'\n'.join(pieces)+'\n    }),\n'


def build(name, media, args):
    folder = media/'cmlfonts'/name
    key = 'original' if args.restore else name
    font,cmap = prepare(key,folder,args)
    family = 'HarmonyOS Sans SC Regular' if name=='ink' else 'CML '+name.title()
    requested = repertoire(False)
    ids = [cp for cp in requested if cmap.get(cp) and cmap[cp]!='.notdef']
    if key!='original':
        assert set(repertoire(True))<=set(ids)
    assert not set(map(ord,NEGATIVE)).intersection(ids)
    glyphs = {cp:raster(font,cp) for cp in ids}
    side = 2048
    rows = {}
    for p, group in enumerate((ids[:len(ids)//2],ids[len(ids)//2:])):
        page = Image.new('RGBA',(side,side),(255,255,255,0))
        x = y = 2
        row_height = 0
        for cp in sorted(group,key=lambda k:-glyphs[k][0].height):
            alpha,dx,dy,adv = glyphs[cp]
            w,h = alpha.size
            assert dy>=0 and dy+h<=44, (cp,dy,h)
            if x+w+2>side:
                x = 2
                y += row_height+3
                row_height = 0
            assert y+h+2<=side, 'Page overflow'
            page.paste((255,255,255,255),(x,y,x+w,y+h),alpha)
            rows[cp] = (x,y,w,h,dx,dy,adv,p)
            x += w+3
            row_height = max(row_height,h)
        page.save(folder/f'face_{p}.png',compress_level=6)
    height = max(v[5]+v[3] for k,v in rows.items() if k!=32)
    ref = [rows[ord(c)] for c in EXAMPLE if '\u4e00'<=c<='\u9fff' and ord(c) in rows]
    top, ink = median_low(r[5] for r in ref), median_low(r[3] for r in ref)
    ranges = []
    for cp in ids:
        if ranges and ranges[-1]==cp-1:
            ranges[-1] = cp
        else:
            ranges.extend((cp,cp))
    intervals = ''.join(f'{cp:04X}' for cp in ranges)
    metrics = ''
    if name!='ink':
        path = 'face.fnt'
        lines = [f'info face="{family}" size={SIZE} bold=0 italic=0 charset="" unicode=1 stretchH=100 smooth=1 aa=1 padding=0,0,0,0 spacing=3,3',
                 f'common lineHeight={height} base={BASE} scaleW={side} scaleH={side} pages=2 packed=0 alphaChnl=0 redChnl=4 greenChnl=4 blueChnl=4',
                 'page id=0 file="face_0.png"', 'page id=1 file="face_1.png"', f'chars count={len(ids)}']
        for cp in ids:
            lines.append(('char id=%d x=%d y=%d width=%d height=%d xoffset=%d yoffset=%d xadvance=%d page=%d chnl=15')%(cp,*rows[cp]))
        write(folder/path,'\n'.join(lines)+'\n')
    else:
        path = 'face_0.png'
        for cp in ids:
            x,y,w,h,dx,dy,adv,p = rows[cp]
            metrics += f'{cp:04X}{p:X}{x:03X}{y:03X}{w:02X}{h:02X}{dx+128:02X}{dy+128:02X}{adv:02X}'
        assert len(metrics)==21*len(ids)
    entry = f'''  -- BEGIN {name}
  {name}={{
    version=1, id="{name}", family="{family}", path="media/cmlfonts/{name}/{path}",
    size={SIZE}, lineHeight={height}, inkTop={top}, inkHeight={ink}, pages=2, count={len(ids)},
'''+compact('ranges',intervals)+(compact('metrics',metrics) if metrics else '')+f'  }},\n  -- END {name}\n'
    summary = dict(source=LABELS[key],count=len(ids),rangesBytes=len(intervals),metricsBytes=len(metrics),
                   inkTop=top,inkHeight=ink,lineHeight=height,pageSize=side,pages=2,rgbaBytes=2*side*side*4,
                   fntBytes=(folder/path).stat().st_size if name!='ink' else 0,
                   pngBytes=sum((folder/f'face_{n}.png').stat().st_size for n in (0,1)),
                   embeddedTtfBytes=sum(f.stat().st_size for f in folder.glob('*.ttf')),
                   skipped=[hex(c) for c in requested if c not in rows])
    print(name, {k:v for k,v in summary.items() if k!='skipped'},flush=True)
    return entry,summary


RESTORE = '''CML Slate | Restore the original source / 恢复原版字体
IPA Font License 1.0 https://moji.or.jp/ipafont/license/
https://github.com/lxgw/lxgw/blob/main/documents/xizhi_embedding_instructions.md

退出游戏，备份整个模组并在一个可写副本中操作。将本目录的 build_fonts.py.txt 复制为
工作目录下的 build_fonts.py。在该工作目录用 Python 3.13 执行下方命令，将 MOD42 替换为
该副本 42 目录的绝对路径。脚本读取现有 CML 清单，只在新建的 replacement 目录输出。
从 https://moji.or.jp/ipafont/ipaex00401/ 获取 IPAex Gothic Ver.004.01，
将原始 ipaexg00401.zip 保存为 sources/Slate-ipaexg00401.zip。可改用 --fetch 自动下载。

Quit the game and back up the mod. Work in a writable local copy. Copy build_fonts.py.txt
as build_fonts.py in a working directory. Download the official IPAex Gothic 004.01 archive
from the URL above as sources/Slate-ipaexg00401.zip, or append --fetch to the second command.
Replace MOD42 with the absolute path to the local copy's 42 directory. Use Python 3.13.

python -m pip install Pillow==11.3.0 fonttools==4.60.1
python build_fonts.py --restore "MOD42" --sources sources --out replacement

将 replacement/42/media 下的 cmlfonts/slate 目录和 lua/client/generated/CML_CanvasFontsData.lua
同时复制覆盖到 MOD42/media 下的相同位置。启动游戏并选择原先对应 Slate 的选项。原版缺少
若干简体字，覆盖表会同步收窄。B42 无法直接读取 TTF，工具使用未修改的官方 ipaexg.ttf 进行
等效的离线渲染。若需恢复新晰黑，退出游戏后同时还原上述两项备份。模组更新可能重置本地替换。

Copy BOTH replacement/42/media/cmlfonts/slate and the generated file
replacement/42/media/lua/client/generated/CML_CanvasFontsData.lua into the matching paths
under MOD42/media. Restart and select the Slate option. B42 cannot load a TTF directly.
This rebuilds the display resources from the unmodified original ipaexg.ttf. Some simplified
characters are unavailable. Restore both backed-up paths to undo. Updates may reset the change.
'''


def main():
    if not __debug__:
        raise RuntimeError('Assertions required')
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--sources',type=Path,required=True)
    parser.add_argument('--out',type=Path,required=True,help='fresh staging directory')
    parser.add_argument('--fetch',action='store_true',help='download missing pinned upstream files')
    parser.add_argument('--restore',type=Path,metavar='MOD42',help='rebuild only Slate from original IPAex Gothic')
    args = parser.parse_args()
    if args.out.exists():
        parser.error('Select a fresh output directory')
    media = args.out/'42/media'
    stats = {}
    if args.restore:
        existing = (args.restore/'media'/MANIFEST).read_text('ascii')
        start = existing.index('  -- BEGIN slate\n')
        end = existing.index('  -- END slate\n',start)+len('  -- END slate\n')
        entry,stats['slate'] = build('slate',media,args)
        result = existing[:start]+entry+existing[end:]
    else:
        result = '-- Generated by build_fonts.py. Each resource retains its own license in media/cmlfonts.\nlocal data = {\n'
        for name in FACES:
            entry,stats[name] = build(name,media,args)
            result += entry
        result += '}\nreturn data\n'
    write(media/MANIFEST,result)
    write(args.out/'font-costs.json',json.dumps(stats,indent=2)+'\n')


if __name__=='__main__':
    main()
