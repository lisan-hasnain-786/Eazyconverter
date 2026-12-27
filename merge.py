import re,datetime
ev=[]
for l in open("test.txt",errors="ignore"):
    m=re.match(r"VOMARK ([\d.]+) (.*)",l)
    if m: ev.append((float(m[1]),0,"## "+m[2]))
t=open("votlog.txt",errors="ignore").read()
for m in re.finditer(r"^(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d\.\d+)\+0000[^\n]*Post-processed string: '(.*?)'(?=\n\d{4}-|\n\s*$|$)",t,re.S|re.M):
    s=datetime.datetime.strptime(m[1],"%Y-%m-%d %H:%M:%S.%f").replace(tzinfo=datetime.timezone.utc).timestamp()
    ev.append((s,1,"   VO: "+re.sub(r"<[^>]+>|\s+"," ",m[2])[:260]))
for e in sorted(ev): print("SAID",e[2])
