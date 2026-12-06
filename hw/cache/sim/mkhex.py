import sys,subprocess,struct
elf,out=sys.argv[1],sys.argv[2]
subprocess.run(['riscv64-unknown-elf-objcopy','-O','binary',elf,'/tmp/p.bin'],check=True)
b=open('/tmp/p.bin','rb').read(); b+=b'\0'*((-len(b))%4)
w=struct.unpack('<%dI'%(len(b)//4),b)
open(out,'w').write('\n'.join('%08x'%x for x in w)+'\n')
print(elf, len(w)*4, 'bytes')
