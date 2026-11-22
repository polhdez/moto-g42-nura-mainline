import socket,sys
cmd=sys.argv[1]; wait=float(sys.argv[2]) if len(sys.argv)>2 else 3
s=socket.create_connection(("172.16.42.1",23),timeout=5)
def rd(t):
    s.settimeout(t); b=b''
    try:
        while True:
            d=s.recv(65536)
            if not d: break
            b+=d
    except Exception: pass
    return b
rd(1)
s.sendall(b"stty -echo 2>/dev/null; echo __S__; "+cmd.encode()+b"; echo __E__\n")
out=rd(wait).decode(errors='replace')
if '__S__' in out: out=out.split('__S__',2)[-1]
print(out.split('__E__')[0] if '__E__' in out else out)
