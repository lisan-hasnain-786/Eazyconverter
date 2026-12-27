import CoreGraphics
import Foundation
// press <key code>, with Control, Option, Command and Shift really held down
let code = CGKeyCode(UInt16(CommandLine.arguments[1])!)
let src = CGEventSource(stateID: .hidSystemState)
var flags: CGEventFlags = []
let mods: [(CGKeyCode, CGEventFlags)] = [(59, .maskControl), (58, .maskAlternate), (55, .maskCommand), (56, .maskShift)]
func post(_ k: CGKeyCode, _ down: Bool) {
    let e = CGEvent(keyboardEventSource: src, virtualKey: k, keyDown: down)!
    e.flags = flags; e.post(tap: .cghidEventTap); usleep(40000)
}
for (k, f) in mods { flags.insert(f); post(k, true) }
post(code, true); post(code, false)
for (k, f) in mods.reversed() { flags.remove(f); post(k, false) }
