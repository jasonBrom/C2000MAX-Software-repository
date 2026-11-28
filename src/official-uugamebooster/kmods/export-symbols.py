from pathlib import Path
from struct import unpack_from
from elftools.elf.elffile import ELFFile
import argparse

parser = argparse.ArgumentParser(description="Read symbol exports from the stock kernel and its shipped modules")
for field in ("image", "btf", "offsets", "stock_modules", "output"):
    parser.add_argument(field, type=Path)
args = parser.parse_args()
img=args.image.read_bytes()
anchor=img.find(args.btf.read_bytes()); assert anchor>0
bounds={r.split()[0]:anchor+int(r.split()[1]) for r in args.offsets.read_text().splitlines()}
rows=[]
def record(name,owner,kind,ns=''):
    assert name and name.replace('_','').isalnum(), name
    rows.append('\t'.join(('0x00000000',name,owner,kind,ns)))
for suffix,kind in [('', 'EXPORT_SYMBOL'),('_gpl','EXPORT_SYMBOL_GPL')]:
    start,end=(bounds[k+'___ksymtab'+suffix] for k in ['__start','__stop'])
    assert 0<start<end<len(img) and (end-start)%12==0
    for i in range(start,end,12):
        def entry(pos):
            off=unpack_from('<i',img,pos)[0]; rel=pos+off
            return img[rel:img.index(0,rel)].decode() if off else ''
        record(entry(i+4),'vmlinux',kind,entry(i+8))
for ko in sorted(args.stock_modules.glob('*.ko')):
    with ko.open('rb') as f:
        elf=ELFFile(f)
        for suffix,kind in [('', 'EXPORT_SYMBOL'),('_gpl','EXPORT_SYMBOL_GPL')]:
            rel=elf.get_section_by_name('.rela__ksymtab'+suffix)
            if not rel:continue
            sym=elf.get_section(rel['sh_link'])
            st=elf.get_section_by_name('__ksymtab_strings').data()
            by={r['r_offset']:r for r in rel.iter_relocations()}
            for off in sorted(k for k in by if k%12==0):
                def string_slot(pos):
                    r=by.get(pos)
                    if not r:return ''
                    i=sym.get_symbol(r['r_info_sym'])['st_value']+r['r_addend']
                    return st[i:st.index(0,i)].decode()
                record(string_slot(off+4),'stock/'+ko.stem,kind,string_slot(off+8))
args.output.write_text('\n'.join(rows)+'\n')
print('stock export table',len(rows))
