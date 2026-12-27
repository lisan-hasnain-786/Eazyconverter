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
step("open the app", f'do shell script "open -a " & quoted form of "{app}"', 8); front()
for i in range(4): step(f"start screen, VO right {i+1}", key(RIGHT,VO), 2.5)
step("Command-O", key("o","command"), 5); front()
step("Go to folder", key("g","command shift"), 3)
step("type path", key(D+"/garden.html"), 3)
step("return", key(RET), 3)
step("open the file", key(RET), 9); front()
for i in range(12): step(f"down arrow {i+1}", key(DOWN), 3)
step("Command-Up, top", key(UP,"command"), 3)
for i in range(3): step(f"right arrow {i+1}", key(RIGHT), 1.5)
step("Option-Right, word", key(RIGHT,"option"), 2)
step("typing x", key("x"), 3)
step("top again", key(UP,"command"), 2)
for i in range(4): step(f"next heading, VO-Command-H {i+1}", key("h",VO+" command"), 3)
step("previous heading", key("h",VO+" command shift"), 3)
step("next table, VO-Command-T", key("t",VO+" command"), 3)
step("down arrow after the table jump", key(DOWN), 3)
step("open rotor, VO-U", key("u",VO), 3)
for i in range(4): step(f"rotor right {i+1}", key(RIGHT), 1.5)
step("rotor down", key(DOWN), 1.5)
step("rotor escape", key(ESC), 2); front()
step("Tab leaves the text", key(TAB), 3); front()
step("Tab again", key(TAB), 3); front()
step("Command-Shift-S", key("s","command shift"), 4); front()
for i in range(6): step(f"formats, VO right {i+1}", key(RIGHT,VO), 2)
step("formats, Tab", key(TAB), 2); front()
step("escape", key(ESC), 3); front()
step("Command-Shift-H", key("h","command shift"), 4); front()
step("down in list", key(DOWN), 2)
step("escape", key(ESC), 3); front()
step("stop interacting", key(UP,VO+" shift"), 2)
for i in range(6):
    if "toolbar" in step(f"window, VO left {i+1}", key(LEFT,VO), 1.5): break
step("into the toolbar", key(DOWN,VO+" shift"), 2)
for i in range(10): step(f"toolbar, VO right {i+1}", key(RIGHT,VO), 1.5)
