from pathlib import Path
import struct
import sys
def block(name, data):
    return struct.pack(">4sI", name.encode(), len(data)+8)+data
chunks=[]
for label,n in zip('icp4 ic11 icp5 ic12 ic07 ic13 ic08 ic14 ic09 ic10'.split(),[16,32,32,64,128,256,256,512,512,1024]):
    scale = label in ['ic11','ic12','ic13','ic14','ic10']
    px = n//2 if scale else n
    image=Path(sys.argv[1],f'icon_{px}x{px}{"@2x" if scale else ""}.png').read_bytes()
    chunks.append(block(label,image))
Path(sys.argv[2]).write_bytes(block('icns',b''.join(chunks)))
