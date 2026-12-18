"""Isolated font preparation. The worker receives font resources and text runs only."""
import base64
import gzip
import io
import json
import logging
import os
import re
import struct
import sys
import unicodedata
from pathlib import Path
from functools import lru_cache
from fontTools.ttLib import TTFont, TTCollection
from fontTools import subset
from fontTools.pens.cu2quPen import Cu2QuPen
from fontTools.pens.ttGlyphPen import TTGlyphPen
from fontTools.fontBuilder import FontBuilder
from fontTools.varLib.instancer import instantiateVariableFont

MAPS = Path(__file__).resolve().parents[1] / "Maps"
decode = base64.b64decode
def encode(data):
    return base64.b64encode(data).decode('ascii')

class FontIssue(Exception):
    pass

@lru_cache(maxsize=4)
def table(name):
    if not re.fullmatch(r'[A-Za-z0-9_-]{1,64}', name):
        return {}
    path = MAPS / (name+'.json.gz')
    if path.is_file():
        with gzip.open(path) as fp:
            return json.load(fp)
    return {}

@lru_cache(maxsize=1)
def names():
    return json.loads((MAPS / 'names.json').read_text(encoding='utf-8'))

def parse_cmap(data):
    # Preserve raw code length: <01> and <0001> may denote different glyphs.
    src = re.sub(rb'%[^\r\n]*',b'',data)
    tokens = iter(re.findall(rb'<[a-fA-F0-9\s]+>|\[|\]|/?[A-Za-z0-9_.-]+',src))
    mode = base = ''
    dest = {}
    total = 0
    previous = b''
    def raw(v):
        if not v.startswith(b'<') or len(v)>258:
            raise FontIssue("不支持的字符映射值")
        return bytes.fromhex(v[1:-1].decode())
    for word in tokens:
        if word in [b'beginbfchar',b'beginbfrange',b'begincidchar',b'begincidrange']:
            mode=word
        elif word.startswith(b'end'):
            mode=b''
        elif word == b'usecmap':
            base=previous.decode('ascii').lstrip('/')
        elif mode and word.startswith(b'<'):
            start=raw(word)
            end=raw(next(tokens)) if mode.endswith(b'range') else start
            a,b=int.from_bytes(start),int.from_bytes(end)
            total += b-a+1
            if not (1<=len(start)==len(end)<=4 and a<=b and total<=300000):
                raise FontIssue("字符映射范围异常")
            first=next(tokens)
            array=first==b'['
            for j in range(b-a+1):
                key=(a+j).to_bytes(len(start))
                part=next(tokens) if array else first
                if mode.startswith(b'begincid'):
                    dest[key]=int(part)+j
                else:
                    val=raw(part)
                    if j and not array:
                        val=(int.from_bytes(val)+j).to_bytes(len(val))
                    dest[key]=val.decode('utf-16-be','replace')
            if array and next(tokens)!=b']':
                raise FontIssue("字符映射数组不完整")
        previous=word
    if mode:
        raise FontIssue("未完整读取字体映射")
    return dest,base

def simple_chars(source):
    enc=source['encoding'].lstrip('/') or 'StandardEncoding'
    base=names()['encodings'].get(enc,{})
    chars={int(i):v for i,v in base.items()}
    for i,name in source.get('diff',{}).items():
        name=name.partition('.')[0]
        text=names()['names'].get(name)
        if not text and re.fullmatch(r'uni(?:[A-Fa-f0-9]{4})+',name):
            text=bytes.fromhex(name[3:]).decode('utf-16-be')
        if not text and re.fullmatch(r'u[A-Fa-f0-9]{4,6}',name):
            text=chr(int(name[1:],16))
        chars[int(i)]=text
    return chars

def used_codes(source):
    unicode_map,unicode_base=parse_cmap(decode(source.get('unicode','')))
    cid_map,parent=parse_cmap(decode(source.get('cmap','')))
    encoding=source['encoding'].lstrip('/') or parent
    identity=encoding in ('Identity-H','Identity-V')
    simple=not source['composite']
    chars=simple_chars(source) if simple else {}
    trie=table(encoding).get('CODE2CID',{}) if not (simple or identity) else {}
    order=source.get('ordering','')
    repo=table('to-unicode-Adobe-'+order) if order in ['CNS1','Japan1','GB1','Korea1'] else {}
    standard=repo.get('CID2UNICHR_V' if encoding.endswith('-V') else 'CID2UNICHR_H',{})
    old={}
    gmap=decode(source.get('originalMap',''))
    if not repo and source.get('original'):
        original=TTFont(io.BytesIO(decode(source['original'])),lazy=True)
        for cp,name in (original.getBestCmap() or {}).items():
            old.setdefault(original.getGlyphID(name),chr(cp))
    result={}
    rewrite=not simple and not identity
    runs={}
    for run in source['runs']:
        data=decode(run)
        normalized=bytearray()
        i=0
        while i<len(data):
            if simple:
                code=data[i:i+1];cid=data[i]
            else:
                code=None
                for n in (4,3,2,1):
                    if i+n<=len(data) and data[i:i+n] in cid_map:
                        code=data[i:i+n];cid=cid_map[code];break
                if code is None and identity:
                    code=data[i:i+2]
                    if len(code)!=2:raise FontIssue("双字节字符被截断")
                    cid=int.from_bytes(code)
                elif code is None and trie:
                    node=trie
                    for j in range(i,min(i+4,len(data))):
                        node=node.get(str(data[j]))
                        if isinstance(node,int):
                            code=data[i:j+1];cid=node;break
                        if not node:break
                if not code:raise FontIssue("无法可靠解读源字体编码 "+encoding+"，已保留原件")
            i+=len(code)
            if not 0<=cid<=65535:raise FontIssue("CID 超出范围")
            if rewrite:normalized.extend(cid.to_bytes(2))
            if code in result:continue
            text=unicode_map.get(code)
            if not text or '\ufffd' in text or '\x00' in text:
                if simple:text=chars.get(cid)
                else:
                    text=standard.get(str(cid)) or repo.get('CID2UNICHR_H',{}).get(str(cid))
                    if not text and unicode_base in ('Identity-H','Identity-V') and len(code)==2:
                        text=code.decode('utf-16-be')
                    if not text and old:
                        glyph=int.from_bytes(gmap[2*cid:2*cid+2]) if gmap else cid
                        text=old.get(glyph)
            if not text:
                raise FontIssue(f"原编码 <{code.hex()}> 缺少可验证的 Unicode 对应关系")
            result[code]=(cid,text)
        if rewrite and data:runs[run]=encode(normalized)
    if not result:raise FontIssue("未找到可用字形")
    if rewrite:
        aligned={}
        for cid,text in result.values():
            if aligned.setdefault(cid.to_bytes(2),(cid,text))!=(cid,text):
                raise FontIssue("同一 CID 存在多个不同文字，无法无歧义转换")
        vertical=encoding.endswith('-V') or re.search(rb'/WMode\s+1\b',decode(source.get('cmap','')))
        source['replacement']=dict(runs=runs,mode='/Identity-V' if vertical else '/Identity-H')
        return aligned
    return result

def cmap(mapping,encoding=False):
    kind='cid' if encoding else 'bf'
    name='StudioByte' if encoding else 'StudioUnicode'
    limits={}
    for key in mapping:
        n=len(key)
        lo,hi=limits.get(n,(key,key))
        limits[n]=(min(lo,key),max(hi,key))
    if len(limits)==1:
        n=next(iter(limits))
        limits[n]=(bytes(n),b'\xff'*n)
    lines=['/CIDInit /ProcSet findresource begin','12 dict begin','begincmap',
           '/CIDSystemInfo << /Registry (Adobe) /Ordering (Identity) /Supplement 0 >> def',
           f'/CMapName /{name} def',f'/CMapType {1 if encoding else 2} def',
           f'{len(limits)} begincodespacerange']
    lines += [f'<{lo.hex()}> <{hi.hex()}>' for lo,hi in limits.values()]
    lines+=['endcodespacerange']
    if encoding:
        lines+=['1 begincidrange','<00> <ff> 0','endcidrange']
    else:
        pairs=sorted(mapping.items())
        for start in range(0,len(pairs),100):
            block=pairs[start:start+100]
            lines.append(f'{len(block)} begin{kind}char')
            for key,(cid,text) in block:
                lines.append('<'+key.hex()+'> <'+text.encode('utf-16-be').hex()+'>')
            lines.append(f'end{kind}char')
    lines+=['endcmap','CMapName currentdict /CMap defineresource pop','end','end','']
    return encode('\n'.join(lines).encode('ascii'))

def to_truetype(font,psname):
    # Convert static CFF outlines only after subsetting. Keep names and advances.
    upem=font['head'].unitsPerEm
    builder=FontBuilder(upem,isTTF=True)
    glyphs=font.getGlyphSet()
    builder.setupGlyphOrder(font.getGlyphOrder())
    builder.setupCharacterMap(font.getBestCmap() or {})
    result={}
    for name in font.getGlyphOrder():
        pen=TTGlyphPen(None)
        glyphs[name].draw(Cu2QuPen(pen,max_err=upem/2000,reverse_direction=True))
        result[name]=pen.glyph()
    builder.setupGlyf(result)
    builder.setupHorizontalMetrics(font['hmtx'].metrics)
    builder.setupHorizontalHeader(ascent=font['hhea'].ascent,descent=font['hhea'].descent)
    builder.setupNameTable(dict(familyName=psname,styleName='Regular',psName=psname,fullName=psname))
    builder.setupOS2(sTypoAscender=font['hhea'].ascent,sTypoDescender=font['hhea'].descent,
                     usWinAscent=max(0,font['hhea'].ascent),usWinDescent=max(0,-font['hhea'].descent))
    builder.setupPost()
    return builder.font

def font_path(path):
    if os.path.getsize(path)>256*1024*1024:raise FontIssue("字体文件超过 256 MB")
    return path

def prepare(request):
    if 'fontFaces' in request:
        path=font_path(request['fontFaces'])
        with open(path,'rb') as fp:
            collection=fp.read(4)==b'ttcf'
        fonts=TTCollection(path,lazy=True).fonts if collection else [TTFont(path,lazy=True)]
        return dict(faces=[f['name'].getDebugName(4) or f['name'].getDebugName(6) or str(i+1) for i,f in enumerate(fonts)])
    spec=request['font']
    font=TTFont(font_path(spec['path']),fontNumber=spec.get('face',0),recalcTimestamp=False)
    rights=font['OS/2'].fsType if 'OS/2' in font else 0
    if rights & 0x202:raise FontIssue("字体禁止嵌入或只允许嵌入位图")
    if 'fvar' in font:
        font=instantiateVariableFont(font,{a.axisTag:a.defaultValue for a in font['fvar'].axes})
    cff='CFF ' in font or 'CFF2' in font
    if not cff and 'glyf' not in font:raise FontIssue("需要具有矢量轮廓的字体")
    if any(k in font for k in ('sbix','CBDT','SVG ','COLR')):raise FontIssue("彩色字体不能直接替换成单色字形")
    psname=re.sub('[^A-Za-z0-9_-]','',font['name'].getDebugName(6) or 'StudioFont')[:64] or 'StudioFont'
    used=[used_codes(s) for s in request['sources']]
    cmap0=font.getBestCmap() or {}
    lookup={}
    ligatures={'ff':'ﬀ','fi':'ﬁ','fl':'ﬂ','ffi':'ﬃ','ffl':'ﬄ','st':'ﬆ'}
    for mapping in used:
        for cid,text in mapping.values():
            ch=unicodedata.normalize('NFC',text)
            ch=ligatures.get(ch,ch)
            if len(ch)!=1 or ord(ch) not in cmap0:
                raise FontIssue("新字体缺少字形或无法单字定位 "+repr(text[:18])+"，请换用其他字库")
            lookup[text]=ord(ch)
    if not rights & 0x100:
        opts=subset.Options()
        opts.layout_features=[]
        opts.notdef_outline=True
        opts.recalc_timestamp=False
        sub=subset.Subsetter(options=opts)
        sub.populate(unicodes=set(lookup.values()))
        sub.subset(font)
    elif cff:
        raise FontIssue("该 CFF 字体限制子集化，已停止转换")
    if cff:font=to_truetype(font,psname)
    buf=io.BytesIO()
    font.save(buf)
    data=buf.getvalue()
    font=TTFont(io.BytesIO(data))
    names0=font.getBestCmap()
    scale=1000/font['head'].unitsPerEm
    plans=[]
    for source,mapping in zip(request['sources'],used):
        ids={}
        widths=[0]*256
        for cid,text in mapping.values():
            glyph=names0[lookup[text]]
            gid=font.getGlyphID(glyph)
            if not gid or ids.setdefault(cid,gid)!=gid:raise FontIssue("多个字符映射到冲突的字形")
            if cid<256:widths[cid]=round(font['hmtx'][glyph][0]*scale,3)
        tabledata=bytearray((max(ids)+1)*2)
        for cid,gid in ids.items():struct.pack_into('>H',tabledata,cid*2,gid)
        plans.append(dict(map=encode(tabledata),widths=widths,unicode=cmap(mapping),encoding=cmap(mapping,True),**source.get('replacement',{})))
    if not rights & 0x100:
        import hashlib
        tag=''.join(chr(65+n%26) for n in hashlib.sha256(data).digest()[:6])
        psname=tag+'+'+psname
    head=font['head']
    return dict(plans=plans,name=psname,data=encode(data),Ascent=round(scale*font['hhea'].ascent),
                Descent=round(scale*font['hhea'].descent),CapHeight=round(scale*getattr(font['OS/2'],'sCapHeight',font['hhea'].ascent)),
                box=[round(x*scale) for x in (head.xMin,head.yMin,head.xMax,head.yMax)])

def main():
    logging.disable(logging.CRITICAL)
    try:
        result=prepare(json.load(sys.stdin.buffer))
    except FontIssue as exc:
        result=dict(error=str(exc))
    except Exception as exc:
        result=dict(error="无法解析字体或字符映射，请核对字体文件和字面选择。"+type(exc).__name__)
    print(json.dumps(result,ensure_ascii=True))
