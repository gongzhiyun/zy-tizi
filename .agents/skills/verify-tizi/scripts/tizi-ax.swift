import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

// MARK: - Accessibility Helpers

func axAttr(_ element: AXUIElement, _ attr: String) -> AnyObject? {
    var value: CFTypeRef?
    let err = AXUIElementCopyAttributeValue(element, attr as CFString, &value)
    return err == .success ? value : nil
}

func axString(_ element: AXUIElement, _ attr: String) -> String? {
    if let s = axAttr(element, attr) as? String, !s.isEmpty { return s }
    return nil
}

func axChildren(_ element: AXUIElement) -> [AXUIElement] {
    var result: [AXUIElement] = []
    if let kids = axAttr(element, kAXChildrenAttribute as String) as? [AXUIElement] {
        result.append(contentsOf: kids)
    }
    return result
}

func axElementSummary(_ el: AXUIElement) -> (role: String, subrole: String, title: String, desc: String, help: String, value: String, id: String, enabled: Bool) {
    let role = axString(el, kAXRoleAttribute as String) ?? ""
    let subrole = axString(el, kAXSubroleAttribute as String) ?? ""
    let title = axString(el, kAXTitleAttribute as String) ?? ""
    let desc = axString(el, kAXDescriptionAttribute as String) ?? ""
    let help = axString(el, kAXHelpAttribute as String) ?? ""
    let id = axString(el, "AXIdentifier") ?? ""
    let rawVal = axAttr(el, kAXValueAttribute as String)
    let value: String
    if let s = rawVal as? String {
        value = s
    } else if let n = rawVal as? NSNumber {
        value = n.stringValue
    } else {
        value = ""
    }
    let enabled = (axAttr(el, kAXEnabledAttribute as String) as? NSNumber)?.boolValue ?? true
    return (role, subrole, title, desc, help, value, id, enabled)
}

private let maxAXDepth = 64

func dumpTree(_ el: AXUIElement, depth: Int = 0, visited: inout Set<AXUIElement>, lines: inout [String]) {
    guard depth < maxAXDepth, visited.insert(el).inserted else { return }
    let info = axElementSummary(el)
    let indent = String(repeating: "  ", count: depth)
    var parts: [String] = [info.subrole.isEmpty ? "[\(info.role)]" : "[\(info.role)/\(info.subrole)]"]
    if !info.title.isEmpty { parts.append("title=\(jsonQuote(info.title))") }
    if !info.desc.isEmpty { parts.append("desc=\(jsonQuote(info.desc))") }
    if !info.value.isEmpty { parts.append("value=\(jsonQuote(info.value))") }
    if !info.help.isEmpty { parts.append("help=\(jsonQuote(info.help))") }
    if !info.id.isEmpty { parts.append("id=\(jsonQuote(info.id))") }
    if !info.enabled { parts.append("enabled=false") }
    lines.append(indent + parts.joined(separator: " "))
    for child in axChildren(el) {
        dumpTree(child, depth: depth + 1, visited: &visited, lines: &lines)
    }
}

func jsonQuote(_ s: String) -> String {
    let escaped = s
        .replacingOccurrences(of: "\\", with: "\\\\")
        .replacingOccurrences(of: "\"", with: "\\\"")
        .replacingOccurrences(of: "\n", with: "\\n")
    return "\"\(escaped)\""
}

func descendantTexts(_ el: AXUIElement) -> [String] {
    var out: [String] = []
    var visited = Set<AXUIElement>()
    func collect(_ node: AXUIElement, depth: Int) {
        guard depth < maxAXDepth, visited.insert(node).inserted else { return }
        let info = axElementSummary(node)
        for t in [info.title, info.desc, info.value, info.help] where !t.isEmpty {
            out.append(t)
        }
        for child in axChildren(node) {
            collect(child, depth: depth + 1)
        }
    }
    collect(el, depth: 0)
    return out
}

func matchesText(_ el: AXUIElement, query: String, contains: Bool, includeChildren: Bool = false) -> Bool {
    let info = axElementSummary(el)
    var candidates = [info.title, info.desc, info.help, info.id, info.value].filter { !$0.isEmpty }
    if includeChildren {
        candidates.append(contentsOf: descendantTexts(el))
    }
    for c in candidates {
        if contains {
            if c.localizedCaseInsensitiveContains(query) { return true }
        } else {
            if c == query { return true }
        }
    }
    return false
}

func findElements(
    in root: AXUIElement,
    role: String?,
    query: String,
    contains: Bool,
    includeChildren: Bool = false
) -> [AXUIElement] {
    var found: [AXUIElement] = []
    var visited = Set<AXUIElement>()
    func visit(_ el: AXUIElement, depth: Int) {
        guard depth < maxAXDepth, visited.insert(el).inserted else { return }
        let info = axElementSummary(el)
        let roleOK = (role == nil || role!.isEmpty || info.role == role! || info.subrole == role!)
        if roleOK && matchesText(el, query: query, contains: contains, includeChildren: includeChildren) {
            found.append(el)
        }
        for child in axChildren(el) {
            visit(child, depth: depth + 1)
        }
    }
    visit(root, depth: 0)
    return found
}

func appWindows(pid: pid_t) -> [AXUIElement] {
    let app = AXUIElementCreateApplication(pid)
    return (axAttr(app, kAXWindowsAttribute as String) as? [AXUIElement]) ?? []
}

func mainCGWindowID(pid: pid_t) -> CGWindowID? {
    let opts: CGWindowListOption = [.optionAll, .excludeDesktopElements]
    guard let list = CGWindowListCopyWindowInfo(opts, kCGNullWindowID) as? [[String: Any]] else {
        return nil
    }
    var best: (id: CGWindowID, area: Double)?
    for info in list {
        guard let ownerPID = info[kCGWindowOwnerPID as String] as? pid_t, ownerPID == pid,
              let layer = info[kCGWindowLayer as String] as? Int, layer == 0,
              let wid = info[kCGWindowNumber as String] as? CGWindowID,
              let bounds = info[kCGWindowBounds as String] as? [String: Any],
              let w = bounds["Width"] as? Double, let h = bounds["Height"] as? Double,
              w >= 400, h >= 300 else { continue }
        let area = w * h
        if best == nil || area > best!.area {
            best = (wid, area)
        }
    }
    return best?.id
}

func activateApp(pid: pid_t) {
    if let running = NSRunningApplication(processIdentifier: pid) {
        running.activate(options: [.activateAllWindows])
        usleep(200_000)
    }
}

func flagValue(_ args: [String], _ flag: String) -> String? {
    guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
    return args[i + 1]
}

func hasFlag(_ args: [String], _ flag: String) -> Bool {
    args.contains(flag)
}

func fail(_ msg: String) -> Never {
    FileHandle.standardError.write(Data((msg + "\n").utf8))
    exit(1)
}

// MARK: - CLI Entry

let args = Array(CommandLine.arguments.dropFirst())
guard let cmd = args.first else {
    fail("Usage: tizi-ax <check-trust|wait-window|window-id|activate|tree|press|toggle|fill|menu|select-row> ...")
}

if cmd == "check-trust" {
    let trusted = AXIsProcessTrusted()
    print(trusted ? "trusted" : "untrusted")
    exit(trusted ? 0 : 1)
}

guard args.count >= 2, let pid = pid_t(args[1]) else {
    fail("Missing or invalid PID")
}

let rest = Array(args.dropFirst(2))

switch cmd {
case "wait-window":
    let timeout = Double(rest.first ?? "15") ?? 15.0
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        let wins = appWindows(pid: pid)
        if let first = wins.first, !axChildren(first).isEmpty, mainCGWindowID(pid: pid) != nil {
            print("ready")
            exit(0)
        }
        usleep(150_000)
    }
    fail("Timed out waiting for window of PID \(pid)")

case "window-id":
    guard let wid = mainCGWindowID(pid: pid) else {
        fail("No visible main window found for PID \(pid)")
    }
    print(wid)

case "activate":
    activateApp(pid: pid)
    print("activated")

case "tree":
    let wins = appWindows(pid: pid)
    guard !wins.isEmpty else { fail("No windows for PID \(pid)") }
    var lines: [String] = []
    var visited = Set<AXUIElement>()
    for (i, w) in wins.enumerated() {
        lines.append("=== Window \(i) ===")
        dumpTree(w, depth: 0, visited: &visited, lines: &lines)
    }
    print(lines.joined(separator: "\n"))

case "press":
    guard let query = flagValue(rest, "--match") else { fail("press requires --match <text>") }
    let role = flagValue(rest, "--role")
    let contains = hasFlag(rest, "--contains")
    let includeChildren = hasFlag(rest, "--deep")
    let index = Int(flagValue(rest, "--index") ?? "0") ?? 0

    let wins = appWindows(pid: pid)
    var matches: [AXUIElement] = []
    for w in wins {
        matches.append(contentsOf: findElements(in: w, role: role, query: query, contains: contains, includeChildren: includeChildren))
    }
    if matches.isEmpty && !includeChildren {
        for w in wins {
            matches.append(contentsOf: findElements(in: w, role: role, query: query, contains: contains, includeChildren: true))
        }
    }
    guard index < matches.count else {
        fail("No matching element for role=\(role ?? "*") match=\(query) (found \(matches.count))")
    }
    let target = matches[index]
    let err = AXUIElementPerformAction(target, kAXPressAction as CFString)
    guard err == .success else {
        fail("AXPress failed with code \(err.rawValue) on \(axElementSummary(target))")
    }
    let s = axElementSummary(target)
    print("pressed role=\(s.role) title=\(s.title) desc=\(s.desc)")

case "toggle":
    guard let query = flagValue(rest, "--match") else { fail("toggle requires --match <text>") }
    let contains = hasFlag(rest, "--contains")
    let index = Int(flagValue(rest, "--index") ?? "0") ?? 0
    let wins = appWindows(pid: pid)
    var matches: [AXUIElement] = []
    for w in wins {
        matches.append(contentsOf: findElements(in: w, role: "AXCheckBox", query: query, contains: contains, includeChildren: false))
    }
    guard index < matches.count else {
        fail("No matching AXCheckBox/switch for match=\(query) (found \(matches.count))")
    }
    let target = matches[index]
    let before = axElementSummary(target).value
    let err = AXUIElementPerformAction(target, kAXPressAction as CFString)
    guard err == .success else {
        fail("AXPress failed on switch with code \(err.rawValue)")
    }
    usleep(150_000)
    let after = axElementSummary(target).value
    print("toggled before=\(before) after=\(after)")

case "select-row":
    guard let query = flagValue(rest, "--match") else { fail("select-row requires --match <text>") }
    let contains = hasFlag(rest, "--contains")
    let wins = appWindows(pid: pid)
    var rows: [AXUIElement] = []
    for w in wins {
        rows.append(contentsOf: findElements(in: w, role: "AXRow", query: query, contains: contains, includeChildren: true))
    }
    guard let row = rows.first else {
        fail("No AXRow matching \(query)")
    }
    let err = AXUIElementSetAttributeValue(row, kAXSelectedAttribute as CFString, kCFBooleanTrue)
    if err != .success {
        // Fallback: press the first button/cell/static text inside the row
        let buttons = findElements(in: row, role: "AXButton", query: query, contains: true, includeChildren: true)
        if let btn = buttons.first, AXUIElementPerformAction(btn, kAXPressAction as CFString) == .success {
            print("selected-row-via-button \(query)")
            exit(0)
        }
        fail("Failed to select AXRow \(query): code \(err.rawValue)")
    }
    print("selected-row \(query)")

case "fill":
    guard let query = flagValue(rest, "--match"),
          let value = flagValue(rest, "--value") else {
        fail("fill requires --match <text> --value <text>")
    }
    let role = flagValue(rest, "--role")
    let contains = hasFlag(rest, "--contains")
    let index = Int(flagValue(rest, "--index") ?? "0") ?? 0
    let wins = appWindows(pid: pid)
    var matches: [AXUIElement] = []
    let candidateRoles = role.map { [$0] } ?? ["AXTextField", "AXTextArea", "AXSearchField", "AXComboBox"]
    for r in candidateRoles {
        for w in wins {
            matches.append(contentsOf: findElements(in: w, role: r, query: query, contains: contains, includeChildren: false))
        }
    }
    guard index < matches.count else {
        fail("No matching input field for match=\(query) role=\(role ?? "text")")
    }
    let target = matches[index]
    _ = AXUIElementSetAttributeValue(target, kAXFocusedAttribute as CFString, kCFBooleanTrue)
    usleep(80_000)
    let setErr = AXUIElementSetAttributeValue(target, kAXValueAttribute as CFString, value as CFTypeRef)
    guard setErr == .success else {
        fail("AXValue set failed with code \(setErr.rawValue)")
    }
    _ = AXUIElementPerformAction(target, kAXConfirmAction as CFString)
    print("filled \(query)")

case "menu":
    guard let menuName = flagValue(rest, "--menu"),
          let itemName = flagValue(rest, "--item") else {
        fail("menu requires --menu <menu> --item <item>")
    }
    let contains = hasFlag(rest, "--contains")
    activateApp(pid: pid)
    let app = AXUIElementCreateApplication(pid)
    guard let menuBar = axAttr(app, kAXMenuBarAttribute as String) else {
        fail("No AXMenuBar for PID \(pid)")
    }
    let menuBarEl = menuBar as! AXUIElement
    let barItems = findElements(in: menuBarEl, role: "AXMenuBarItem", query: menuName, contains: false, includeChildren: false)
    guard let barItem = barItems.first else {
        fail("Menu bar item '\(menuName)' not found")
    }
    _ = AXUIElementPerformAction(barItem, kAXPressAction as CFString)
    usleep(120_000)
    let items = findElements(in: barItem, role: "AXMenuItem", query: itemName, contains: contains, includeChildren: false)
    guard let item = items.first else {
        _ = AXUIElementPerformAction(barItem, kAXCancelAction as CFString)
        fail("Menu item '\(itemName)' not found under '\(menuName)'")
    }
    let err = AXUIElementPerformAction(item, kAXPressAction as CFString)
    guard err == .success else {
        fail("Menu item press failed with code \(err.rawValue)")
    }
    print("menu-pressed \(menuName) > \(itemName)")

default:
    fail("Unknown command: \(cmd)")
}
