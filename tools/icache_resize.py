import sys,re
n=int(sys.argv[2]); p=sys.argv[1]; s=open(p).read()
# n index bits (8 = 16 KB, 9 = 32 KB, 10 = 64 KB): tag = [31:4+n]
N=1<<n; hi=3+n; tb=28-n; lw=128+tb
s=s.replace("reg [7:0]  clr;","reg [%d:0]  clr;"%(n-1)).replace("wire [7:0] idx = addr[11:4];","wire [%d:0] idx = addr[%d:4];"%(n-1,hi))
s=s.replace("wire [7:0]  ram_raddr = ~dcachetoicache_accept_empty ? dcachetoicache_accept_address[11:4] : icacheread_address[11:4];","wire [%d:0]  ram_raddr = ~dcachetoicache_accept_empty ? dcachetoicache_accept_address[%d:4] : icacheread_address[%d:4];"%(n-1,hi,hi))
for i in range(4):
    s=s.replace("reg  [147:0] ram%d [0:255];"%i,"reg  [%d:0] ram%d [0:%d];"%(lw-1,i,N-1))
    s=s.replace("q%d[147:128] == addr[31:12]"%i,"q%d[%d:128] == addr[31:%d]"%(i,lw-1,hi+1))
    s=s.replace("ram%d[idx] <= { addr[31:12], readcode_line };"%i,"ram%d[idx] <= { addr[31:%d], readcode_line };"%(i,hi+1))
s=s.replace("reg  [147:0] q0, q1, q2, q3;","reg  [%d:0] q0, q1, q2, q3;"%(lw-1))
s=s.replace("reg  [6:0] ctl [0:255];","reg  [6:0] ctl [0:%d];"%(N-1)).replace("wire [7:0] ctl_widx","wire [%d:0] ctl_widx"%(n-1))
s=s.replace("clr <= 8'd0","clr <= %d'd0"%n).replace("clr == 8'd255","clr == %d'd%d"%(n,N-1)).replace("clr + 8'd1","clr + %d'd1"%n)
left=re.findall(r"255\b|147|addr\[31:12\]|\[11:4\]",s)
print(p[-40:],'leftover:',left); open(p,'w').write(s)
