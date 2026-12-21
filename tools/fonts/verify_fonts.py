"""Check staged CML pages, coverage, license bytes and the optional Slate replacement."""
import argparse
from hashlib import sha256
from pathlib import Path
import re
from PIL import Image, ImageDraw, ImageFont
from build_fonts import FACES, MANIFEST, NEGATIVE, SOURCES, repertoire, raster


def block(text, name):
    return text.split('  -- BEGIN '+name+'\n',1)[1].split('  -- END '+name+'\n',1)[0]


def unpack(text, field):
    section = text.split(field+'=table.concat({',1)[1].split('}),',1)[0]
    assert re.fullmatch(r'(\s*"[A-F0-9]{1,120}",\s*)+', section)
    return ''.join(re.findall(r'"([A-F0-9]+)"', section))


def read_face(media, name, original=False):
    directory = media/'cmlfonts'/name
    key = 'original' if original else name
    assert SOURCES[key][2] in (directory/'SOURCE.txt').read_text('utf8')
    text = block((media/MANIFEST).read_text('ascii'), name)
    ranges = unpack(text,'ranges')
    assert len(ranges)%8 == 0
    ids = [cp for pos in range(0,len(ranges),8)
           for cp in range(int(ranges[pos:pos+4],16),int(ranges[pos+4:pos+8],16)+1)]
    assert ids == sorted(set(ids)) and f'count={len(ids)},' in text
    assert not set(map(ord,NEGATIVE)).intersection(ids)
    if original:
        assert len(ids)==4385 and ord('办') not in ids
    else:
        assert set(repertoire(True))<=set(ids)
        assert len([cp for cp in ids if 0x4e00<=cp<=0x9fff])==6763
    if name in ('reed','rice'):
        assert sha256((directory/'OFL.txt').read_bytes()).hexdigest()==SOURCES[name+'_license'][2]
    if name=='slate':
        assert sha256((directory/'IPA_Font_License_Agreement_v1.0.txt').read_bytes()).hexdigest() == '4c84dd528ec3044638ec346fc1ee27cd1eb95dfc04cbc6a881b3ca7a7f517e54'
        assert (directory/'build_fonts.py.txt').read_bytes().replace(b'\r\n',b'\n') == Path(__file__).with_name('build_fonts.py').read_bytes().replace(b'\r\n',b'\n')
        assert '--restore' in (directory/'RESTORE.txt').read_text('utf8')
    pages = [Image.open(directory/f'face_{n}.png') for n in range(2)]
    for page in pages:
        assert page.mode=='RGBA' and page.size==(2048,2048)
        assert page.getextrema()==((255,255),)*3+((0,255),)
    masks = [page.getchannel('A') for page in pages]
    occupied = [Image.new('1',p.size) for p in pages]
    entries = []
    if name=='ink':
        assert not list(directory.glob('*.fnt'))
        ttf = directory/'HarmonyOS_Sans_SC_Regular.ttf'
        assert sha256(ttf.read_bytes()).hexdigest()=='297b088424be212207df2ce8b98e335468b782aa6b96832af0b8b773d711e2b1'
        assert sha256((directory/'LICENSE.txt').read_bytes()).hexdigest()=='b2ffec0e6269ee41c3b5fc0345ab37600b46d66ebea6c9c58ff37f517bdfa164'
        font = ImageFont.truetype(str(ttf),32,layout_engine=ImageFont.Layout.BASIC)
        metrics = unpack(text,'metrics')
        assert len(metrics)==21*len(ids)
        for start in range(0,len(metrics),21):
            rec = metrics[start:start+21]
            cp,p,x,y,w,h,dx,dy,adv = [int(rec[a:b],16) for a,b in ((0,4),(4,5),(5,8),(8,11),(11,13),(13,15),(15,17),(17,19),(19,21))]
            entries.append((cp,x,y,w,h,dx-128,dy-128,adv,p))
    else:
        lines = (directory/'face.fnt').read_text('ascii').splitlines()
        assert lines[0].startswith(f'info face="CML {name.title()}" size=32 ')
        assert lines[2:4]==[f'page id={i} file="face_{i}.png"' for i in range(2)]
        assert lines[4]=='chars count='+str(len(ids))
        for line in lines[5:]:
            m = re.fullmatch(r'char id=(\d+) x=(\d+) y=(\d+) width=(\d+) height=(\d+) xoffset=(-?\d+) yoffset=(\d+) xadvance=(\d+) page=([01]) chnl=15',line)
            assert m,line
            entries.append(tuple(map(int,m.groups())))
    assert [row[0] for row in entries]==ids
    assert f'lineHeight={max(row[4]+row[6] for row in entries if row[0]!=32)},' in text
    result = {}
    for cp,x,y,w,h,dx,dy,adv,p in entries:
        assert w*h*adv>0 and 2<=x<=2046-w and 2<=y<=2046-h and p in (0,1)
        bounds = (x-1,y-1,x+w+1,y+h+1)
        assert occupied[p].crop(bounds).getbbox() is None
        occupied[p].paste(1,bounds)
        assert masks[p].crop(bounds).getbbox()==(None if chr(cp).isspace() else (1,1,w+1,h+1))
        pixels = masks[p].crop((x,y,x+w,y+h))
        if name=='ink':
            ref,bx,by,a = raster(font,cp)
            assert (bx,by,a)==(dx,dy,adv) and pixels.size==ref.size and pixels.tobytes()==ref.tobytes()
        result[cp] = pixels,dx,dy,adv,p
    if not original:
        assert [result[ord(c)][-1] for c in '房车公园']==[0,1,0,0]
    print('PASS',key,len(ids),flush=True)
    return result


def proof(faces,path):
    img = Image.new('RGB',(920,4*190+16),'#1e2830')
    for index,(name,rows) in enumerate(faces.items()):
        y = 12+index*190
        for i,line in enumerate([name.title()+'   /   32 px', '房车公园    大商场    石材厂    10L 马克杯    ABC 123',
                                 '2F 办公    1F 技工    -1F 仓库    需大锤    罐头厂    书店',
                                 '餐饮    玩具    【仓库】   书店，餐饮。   （1F）    缺字？']):
            x = 28
            for c in line:
                alpha,dx,dy,adv,_ = rows[ord(c)]
                img.paste('#80d8bf' if i==0 else '#f6f8fc',(x+dx,y+dy,x+dx+alpha.width,y+dy+alpha.height),alpha)
                x+=adv
            assert x<img.width
            y+=42
        ImageDraw.Draw(img).line((26,y+5,894,y+5),fill='#425666')
    img.save(path)


if __name__=='__main__':
    if not __debug__:
        raise RuntimeError('Assertions required')
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('mod42',type=Path)
    parser.add_argument('--replacement42',type=Path)
    parser.add_argument('--proof',type=Path)
    args=parser.parse_args()
    media=args.mod42/'media'
    faces={name:read_face(media,name) for name in FACES}
    if args.replacement42:
        replacement=args.replacement42/'media'
        read_face(replacement,'slate',True)
        for name in ('reed','rice','ink'):
            assert block((media/MANIFEST).read_text('ascii'),name)==block((replacement/MANIFEST).read_text('ascii'),name)
    if args.proof:
        proof(faces,args.proof)
