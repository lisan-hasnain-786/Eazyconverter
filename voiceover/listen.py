import subprocess, time, os, glob
os.makedirs(os.path.expanduser("~/Documents/vo"), exist_ok=True)
D = os.path.expanduser("~/Documents/vo")
open(D+"/garden.html","w").write("""<html><head><title>Garden plan</title></head><body><h1>Garden plan</h1><p>Plant the beans.</p>
<h2>Tools</h2><ul><li>Spade</li><li>Watering can</li></ul><h2>Planting table</h2>
<table><tr><th>Plant</th><th>Month</th></tr><tr><td>Beans</td><td>May</td></tr><tr><td>Peas</td><td>March</td></tr></table>
<h2>Notes</h2><p>Water every morning.</p></body></html>""")

def osa(s, t=40):
    try:
        r = subprocess.run(["osascript","-e",s],capture_output=True,text=True,timeout=t)
        return (r.stdout.strip() or ("ERR "+r.stderr.strip() if r.returncode else ""))
    except subprocess.TimeoutExpired: return "ERR timeout"

import sys
def step(what, action, secs=3):
    """Do something, then collect every different phrase VoiceOver says."""
    out = osa(f'''set heard to {{}}
set was to ""
try
tell application "VoiceOver" to set was to content of last phrase
end try
{action}
repeat {int(secs*8)} times
try
tell application "VoiceOver" to set p to content of last phrase
if p is not was then
set end of heard to p
set was to p
end if
on error e
set end of heard to "ERR " & e
exit repeat
end try
delay 0.1
end repeat
set AppleScript's text item delimiters to " || "
return heard as text''')
    print(f"VO [{what}] {out!r}", flush=True)
    return out

def key(k, mods=""):
    using = " using {"+", ".join(m+" down" for m in mods.split())+"}" if mods else ""
    k = f"key code {k}" if isinstance(k,int) else f'keystroke "{k}"'
    return f'tell application "System Events" to {k}{using}'
DOWN,UP,LEFT,RIGHT,TAB,ESC,RET,SPACE,F3=125,126,123,124,48,53,36,49,99
VO="control option"

def front():
    print("   FOCUS", osa('tell application "System Events"\nset p to first process whose frontmost is true\nset n to name of p\ntry\nset e to value of attribute "AXFocusedUIElement" of p\nreturn n & " / " & (role of e) & " / " & (description of e)\non error m\nreturn n & " / " & m\nend try\nend tell'), flush=True)

app = [p for p in glob.glob(os.getcwd()+"/out/Debug/eazyConverter.app")][0]
print(app)
subprocess.run("swiftc voiceover/press.swift -o press", shell=True)
def shifted(code): return f'do shell script "{os.getcwd()}/press {code}"'
def named(n): return f"""try
tell application "VoiceOver" to tell commander to perform command "{n}"
on error e
return "NAMED ERR " & e
end try"""
V=sys.argv[1]
if V == "text":
    print(subprocess.run("grep -rlai 'previous heading' /System/Library/CoreServices/VoiceOver.app /System/Library/PrivateFrameworks/ScreenReader*.framework 2>/dev/null | head; for f in $(grep -rlai 'previous heading' /System/Library/CoreServices/VoiceOver.app /System/Library/PrivateFrameworks/ScreenReader*.framework 2>/dev/null | grep -iE 'en\\.lproj|loctable' | head -4); do echo $f; plutil -p $f | grep -i 'previous heading' | sort -u | head -5; done", shell=True, capture_output=True, text=True).stdout, flush=True)
    step("open", f'do shell script "open -a " & quoted form of "{app}" & " --args -openSampleDocument"', 9); front()
    step("to the end", key(DOWN,"command"), 3)
    for i in range(4): step(f"previous heading, real Shift {i+1}", shifted(4), 3)
    step("to the end", key(DOWN,"command"), 3)
    for i in range(2): step(f"previous table, real Shift {i+1}", shifted(17), 3)
    step("to the end", key(DOWN,"command"), 3)
    for i in range(4): step(f"find previous heading {i+1}", named("find previous heading"), 3)
    step("down", key(DOWN), 2)
    step("to the end", key(DOWN,"command"), 3)
    for i in range(2): step(f"find previous table {i+1}", named("find previous table"), 3)
    step("find next heading", named("find next heading"), 3)
    print(subprocess.run("sudo find ~/Library/Containers -name rotor.txt -exec cat {} +",shell=True,capture_output=True,text=True).stdout)
    sys.exit()
def opened(*a):
    subprocess.run(["pkill","-x","eazyConverter"]); time.sleep(3)
    step("open "+" ".join(a), f'do shell script "open -a " & quoted form of "{app}" & " --args {" ".join(a)} -openSampleDocument YES"', 8); front()
def timing():
    r=subprocess.run("f=$(sudo find ~/Library/Containers -name switch.txt); cat \"$f\"; sudo rm -f \"$f\"",shell=True,capture_output=True,text=True)
    print("TIME", r.stdout, flush=True)
def ax(n=14):
    r=subprocess.run("f=$(sudo find ~/Library/Containers -name ax.txt | head -1); sudo cat \"$f\" | uniq -c; sudo rm -f \"$f\"",shell=True,capture_output=True,text=True)
    l=r.stdout.splitlines()
    print("AXLOG", len(l), "lines", flush=True)
    for x in l[:n]+(["   ..."]+l[-4:] if len(l)>n+4 else l[n:]): print("   AX", x[:260], flush=True)
def ax(n=30):
    r=subprocess.run("f=$(sudo find ~/Library/Containers -name ax.txt | head -1); sudo cat \"$f\"; sudo rm -f \"$f\"",shell=True,capture_output=True,text=True)
    l=r.stdout.splitlines()
    print("AXLOG", len(l), "lines", flush=True)
    for x in l[:n]+(["   ..."]+l[-6:] if len(l)>n+6 else l[n:]): print("   AX", x[:200], flush=True)
for v,n in [(2,"4000"),(1,"4000"),(2,"700"),(1,"700")]:
    print("=========== VARIANT", v, n, flush=True)
    opened("-variant", str(v), "-bigSample", n)
    step("Command-Shift-T", key("t","command shift"), 7); timing(); ax(20)
    step("next heading", key(4,VO+" command"), 4); ax()
    step("next heading", key(4,VO+" command"), 4); ax(6)
    for i in range(2): step("VO right", key(RIGHT,VO), 3)
    ax()
    step("previous heading", shifted(4), 4); ax(6)
    step("Command-Down, end", key(DOWN,"command"), 4); ax(6)
    step("VO left", key(LEFT,VO), 3)
    step("previous heading", shifted(4), 4)
    step("next table", key(17,VO+" command"), 3)
    step("rotor", key("u",VO), 5); step("rotor down", key(DOWN), 2); step("rotor choose", key(RET), 4); ax(6)
