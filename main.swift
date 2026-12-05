// HanYoung: 오른쪽 커맨드 키로 한/영을 즉시 전환하는 메뉴 막대 앱
//
// 1) 외장 키보드의 오른쪽 ⌘ 를 macOS HID 매핑으로 F18 로 바꾼다 (키보드별 적용, 권한 불필요).
// 2) 이벤트 탭이 F18 을 받으면 입력 소스를 바로 바꾼다 (손쉬운 사용 권한 필요).
// 3) 전환 직후 들어온 키는 settle 시간만큼만 붙잡아 이전 언어로 입력되는 것을 막는다.
// 권한이 없거나 앱이 죽어도 F18 은 macOS 의 "입력 소스 선택" 단축키가 처리한다.
import AppKit
import Carbon
import IOKit.hid
import IOKit.hidsystem
import ServiceManagement

let englishID = "com.apple.keylayout.ABC"
let koreanID = "com.apple.inputmethod.Korean.2SetKorean"
let f18: Int64 = 79, f19: Int64 = 80, space: Int64 = 49, escape: Int64 = 53
let terminals: Set<String> = ["com.googlecode.iterm2", "com.apple.Terminal"]

// MARK: - 설정

enum Pref: String, CaseIterable {
    case enabled, builtIn, ctrlSpace, escEnglish, terminalEnglish
    var title: String {
        switch self {
        case .enabled: return T("오른쪽 ⌘ 로 한/영 전환", "Right ⌘ switches Korean/English")
        case .builtIn: return T("맥북 내장 키보드에도 적용", "Also on the built-in MacBook keyboard")
        case .ctrlSpace: return T("왼쪽 ⌃Space → F19", "Left ⌃Space → F19")
        case .escEnglish: return T("Esc 누르면 영문으로", "Esc switches to English")
        case .terminalEnglish: return T("터미널로 이동하면 영문으로", "English when switching to Terminal")
        }
    }
    var on: Bool {
        get { UserDefaults.standard.bool(forKey: rawValue) }
        nonmutating set { UserDefaults.standard.set(newValue, forKey: rawValue) }
    }
}

/// 전환 방식. 메뉴의 "전환 테스트"가 실제 키 입력으로 비교해 가장 정확한 조합을 저장한다.
struct Method: Equatable {
    var system: Bool // true: macOS 단축키가 전환, false: 앱이 직접 전환
    var settleMs: Int // 전환 직후 키를 붙잡아 둘 최대 시간
    var fromStart = false // true: 붙잡는 시간을 전환을 시작한 때부터 잰다 (전환이 오래 걸리면 그만큼 덜 기다린다)
    static var current = Method(system: UserDefaults.standard.bool(forKey: "system"),
                                settleMs: UserDefaults.standard.object(forKey: "settleMs") as? Int ?? 20,
                                fromStart: UserDefaults.standard.object(forKey: "fromStart") as? Bool ?? true)
    var label: String { system ? "macOS \(settleMs)ms" : T("직접 \(settleMs)ms", "direct \(settleMs)ms") + (fromStart ? T(" (시작부터)", " (from start)") : "") }
    func save() {
        UserDefaults.standard.set(system, forKey: "system")
        UserDefaults.standard.set(settleMs, forKey: "settleMs")
        UserDefaults.standard.set(fromStart, forKey: "fromStart")
    }
}

// MARK: - 입력 소스

enum Input {
    static var lastSwitch: UInt64 = 0
    private static var cache: [String: TISInputSource] = [:]

    static func source(_ id: String) -> TISInputSource? {
        if let s = cache[id] { return s }
        let list = TISCreateInputSourceList([kTISPropertyInputSourceID: id] as CFDictionary, false)?
            .takeRetainedValue() as? [TISInputSource]
        cache[id] = list?.first
        return list?.first
    }

    static var isKorean: Bool {
        guard let s = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let p = TISGetInputSourceProperty(s, kTISPropertyInputSourceID) else { return false }
        return (Unmanaged<CFString>.fromOpaque(p).takeUnretainedValue() as String).hasPrefix("com.apple.inputmethod.Korean")
    }

    @discardableResult
    static func select(korean: Bool) -> Bool {
        // macOS 의 전환 호출은 보통 6ms 쯤이지만 가끔 20~100ms 걸린다
        let began = DispatchTime.now().uptimeNanoseconds
        guard let s = source(korean ? koreanID : englishID), TISSelectInputSource(s) == noErr else { return false }
        lastSwitch = Method.current.fromStart ? began : DispatchTime.now().uptimeNanoseconds
        return true
    }

    /// 방금 전환했다면 남은 시간만큼 기다린다. 탭 안에서 기다리므로 키 순서는 유지된다.
    static func waitUntilSettled() {
        let settle = UInt64(Method.current.settleMs) * 1_000_000
        let elapsed = DispatchTime.now().uptimeNanoseconds - lastSwitch
        if elapsed < settle { usleep(UInt32((settle - elapsed) / 1000)) }
    }
}

// MARK: - 오른쪽 ⌘ → F18 (키보드별 HID 매핑)

enum KeyMap {
    static let client = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault)
    static let src = "HIDKeyboardModifierMappingSrc", dst = "HIDKeyboardModifierMappingDst"
    static let rightCommand = 0x7_0000_00E7, hidF18 = 0x7_0000_006D

    static func apply(active: Bool) {
        guard let services = IOHIDEventSystemClientCopyServices(client) as? [IOHIDServiceClient] else { return }
        for s in services where IOHIDServiceClientConformsTo(s, UInt32(kHIDPage_GenericDesktop), UInt32(kHIDUsage_GD_Keyboard)) != 0 {
            func prop(_ k: String) -> Any? { IOHIDServiceClientCopyProperty(s, k as CFString) }
            let name = prop(kIOHIDProductKey) as? String ?? ""
            if name.contains("Karabiner") { continue }
            let builtIn = (prop("Built-In") as? Bool ?? false) || name.contains("Internal")
            let want = active && (!builtIn || Pref.builtIn.on)

            // 다른 프로그램이 넣은 매핑은 건드리지 않고 우리 항목만 넣고 뺀다.
            let old = prop("UserKeyMapping") as? [[String: Any]] ?? []
            let ours: ([String: Any]) -> Bool = {
                ($0[src] as? NSNumber)?.intValue == rightCommand && ($0[dst] as? NSNumber)?.intValue == hidF18
            }
            if want == old.contains(where: ours) { continue }
            var new = old.filter { !ours($0) }
            if want { new.append([src: rightCommand, dst: hidF18]) }
            IOHIDServiceClientSetProperty(s, "UserKeyMapping" as CFString, new as CFArray)
        }
    }
}

// MARK: - 이벤트 탭

final class Tap {
    private var port: CFMachPort?
    private var spaceIsF19 = false
    var running: Bool { port.map { CGEvent.tapIsEnabled(tap: $0) } ?? false }

    func start() -> Bool {
        if port != nil { return true }
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue | 1 << CGEventType.keyUp.rawValue)
        port = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask,
            callback: { _, type, event, ref in
                Unmanaged<Tap>.fromOpaque(ref!).takeUnretainedValue().handle(type, event)
            }, userInfo: Unmanaged.passUnretained(self).toOpaque())
        guard let port else { return false }
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes)
        return true
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let port { CGEvent.tapEnable(tap: port, enable: true) }
            return pass
        }
        let key = event.getIntegerValueField(.keyboardEventKeycode)

        if key == f18, Pref.enabled.on {
            if Method.current.system {
                if type == .keyDown { Input.lastSwitch = DispatchTime.now().uptimeNanoseconds }
                return pass
            }
            if type == .keyDown, event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
                // 실패하면 그대로 흘려보내 macOS 단축키가 처리하게 한다.
                if !Input.select(korean: !Input.isKorean) { return pass }
            }
            return nil
        }

        if key == space {
            let leftControl = event.flags.rawValue & UInt64(NX_DEVICELCTLKEYMASK) != 0
            if type == .keyDown, !spaceIsF19, leftControl, Pref.ctrlSpace.on,
               NSWorkspace.shared.frontmostApplication?.bundleIdentifier != "com.apple.ScreenContinuity" {
                spaceIsF19 = true
            }
            if spaceIsF19 {
                event.setIntegerValueField(.keyboardEventKeycode, value: f19)
                var flags = event.flags
                flags.remove(.maskControl)
                flags = CGEventFlags(rawValue: flags.rawValue & ~UInt64(NX_DEVICELCTLKEYMASK))
                flags.insert(.maskSecondaryFn)
                event.flags = flags
                if type == .keyUp { spaceIsF19 = false }
                return pass
            }
        }

        if key == escape, type == .keyDown, Pref.escEnglish.on, Input.isKorean { Input.select(korean: false) }
        Input.waitUntilSettled()
        return pass
    }
}

// MARK: - 전환 테스트 (자기 창에 실제 키 입력을 보내 "간ab" 가 나오는지 확인)

final class SelfTest {
    static let log = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/HanYoung-test.txt")
    private let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 160), styleMask: [.titled], backing: .buffered, defer: false)
    private let text = NSTextView(frame: NSRect(x: 0, y: 0, width: 420, height: 160))
    private let previous = NSWorkspace.shared.frontmostApplication
    private let tries = 16
    private var lines: [String] = []

    func run(done: @escaping () -> Void) {
        window.title = T("한/영 전환 테스트 중… 키보드를 만지지 마세요", "Testing Korean/English switching… don't touch the keyboard")
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(text); window.center(); window.level = .floating
        window.makeKeyAndOrderFront(nil); window.makeFirstResponder(text)
        NSApp.activate(ignoringOtherApps: true)
        let korean = Input.isKorean, original = Method.current
        Thread.detachNewThread { [self] in
            usleep(1_000_000)
            var best: (score: Int, method: Method)?
            // 빠른 것부터 시험한다. 점수가 같으면 앞에 있는(더 빠른) 방식을 고른다.
            for m in [Method(system: false, settleMs: 10, fromStart: true), Method(system: false, settleMs: 20, fromStart: true),
                      Method(system: false, settleMs: 5), Method(system: false, settleMs: 10),
                      Method(system: false, settleMs: 20), Method(system: true, settleMs: 40)] {
                DispatchQueue.main.sync { Method.current = m }
                var score = 0, wrong: [String] = []
                for _ in 0..<tries {
                    guard let result = word() else { lines.append(T("창이 포커스를 잃어 중단", "Stopped: the window lost focus")); finish(original, korean, done); return }
                    if result == "간ab" { score += 1 } else { wrong.append(result) }
                }
                lines.append("\(m.label): \(score)/\(tries) \(wrong)")
                if score > (best?.score ?? -1) { best = (score, m) }
            }
            let pick = best!.score > 0 ? best!.method : original
            pick.save()
            lines.append(T("선택: \(pick.label)", "Picked: \(pick.label)"))
            finish(pick, korean, done)
        }
    }

    private func word() -> String? {
        let ready = DispatchQueue.main.sync { () -> Bool in
            text.inputContext?.discardMarkedText(); text.unmarkText(); text.string = ""
            Input.select(korean: false)
            return NSApp.isActive && window.isKeyWindow
        }
        guard ready else { return nil }
        usleep(150_000)
        // 한/영 → ㄱㅏㄴ → 한/영 → ab. 전환 5ms 뒤에 바로 다음 키를 친다.
        for (key, gap) in [(79, 5), (15, 50), (40, 50), (1, 50), (79, 5), (0, 50), (11, 150)] {
            guard DispatchQueue.main.sync(execute: { NSApp.isActive && window.isKeyWindow }) else { return nil }
            for down in [true, false] {
                let e = CGEvent(keyboardEventSource: CGEventSource(stateID: .hidSystemState), virtualKey: CGKeyCode(key), keyDown: down)
                e?.flags = key == 79 ? .maskSecondaryFn : []
                e?.post(tap: .cghidEventTap)
            }
            usleep(UInt32(gap * 1000))
        }
        return DispatchQueue.main.sync { text.string }
    }

    private func finish(_ m: Method, _ korean: Bool, _ done: @escaping () -> Void) {
        DispatchQueue.main.async { [self] in
            Method.current = m
            Input.select(korean: korean)
            try? (lines.joined(separator: "\n") + "\n").write(to: Self.log, atomically: true, encoding: .utf8)
            window.close(); previous?.activate()
            done()
        }
    }
}

// MARK: - 앱

final class App: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let tap = Tap()
    var test: SelfTest?
    let hid = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))

    func applicationDidFinishLaunching(_: Notification) {
        UserDefaults.standard.register(defaults: [Pref.enabled.rawValue: true, Pref.ctrlSpace.rawValue: true])
        let menu = NSMenu(); menu.delegate = self; item.menu = menu
        updateTitle()
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(updateTitle),
            name: NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String), object: nil,
            suspensionBehavior: .deliverImmediately)
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(self, selector: #selector(remap), name: NSWorkspace.didWakeNotification, object: nil)
        ws.addObserver(self, selector: #selector(appActivated), name: NSWorkspace.didActivateApplicationNotification, object: nil)

        // 키보드를 다시 꽂으면 매핑이 사라지므로 연결될 때마다 다시 적용한다.
        IOHIDManagerSetDeviceMatching(hid, [kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop,
                                            kIOHIDDeviceUsageKey: kHIDUsage_GD_Keyboard] as CFDictionary)
        IOHIDManagerRegisterDeviceMatchingCallback(hid, { _, _, _, _ in
            (NSApp.delegate as? App)?.remap()
        }, nil)
        IOHIDManagerScheduleWithRunLoop(hid, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        remap()

        let prompt = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        if !AXIsProcessTrustedWithOptions(prompt) || !tap.start() { waitForPermission() }
        updateTitle()
    }

    func applicationWillTerminate(_: Notification) { KeyMap.apply(active: false) }

    private func waitForPermission() {
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] t in
            guard let self, AXIsProcessTrusted(), self.tap.start() else { return }
            t.invalidate()
            self.updateTitle()
        }
    }

    @objc func remap() {
        for delay in [0.0, 0.5, 2.0] { // 연결 직후에는 서비스가 아직 준비되지 않았을 수 있다
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { KeyMap.apply(active: Pref.enabled.on) }
        }
    }

    @objc func appActivated(_ n: Notification) {
        guard Pref.terminalEnglish.on,
              let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              terminals.contains(app.bundleIdentifier ?? ""), Input.isKorean else { return }
        Input.select(korean: false)
    }

    @objc func updateTitle() { item.button?.title = (Input.isKorean ? "한" : "A") + (tap.running ? "" : "!") }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, _ action: Selector?, on: Bool = false) -> NSMenuItem {
            let i = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            i.target = self; i.state = on ? .on : .off
            return i
        }
        if !tap.running {
            _ = add(T("⚠️ 손쉬운 사용 권한 켜기…", "⚠️ Turn On Accessibility Permission…"), #selector(openAccessibility))
            menu.addItem(.separator())
        }
        for p in Pref.allCases { add(p.title, #selector(toggle), on: p.on).representedObject = p.rawValue }
        menu.addItem(.separator())
        if tap.running { _ = add(T("전환 테스트 및 자동 조정 (약 1분)", "Test and Tune Switching (about 1 min)"), #selector(selfTest)) }
        _ = add(T("로그인할 때 자동 실행", "Open at Login"), #selector(toggleLogin), on: SMAppService.mainApp.status == .enabled)
        let langs = NSMenu()
        for l in Lang.allCases {
            let i = langs.addItem(withTitle: l.name, action: #selector(pickLanguage), keyEquivalent: "")
            i.target = self; i.state = Lang.choice == l ? .on : .off; i.representedObject = l.rawValue
        }
        menu.addItem(withTitle: "Language / 언어", action: nil, keyEquivalent: "").submenu = langs
        _ = add(T("종료", "Quit HanYoung"), #selector(quit))
    }

    @objc func toggle(_ i: NSMenuItem) {
        guard let p = Pref(rawValue: i.representedObject as? String ?? "") else { return }
        p.on.toggle()
        remap()
    }
    @objc func toggleLogin() {
        let s = SMAppService.mainApp
        do { if s.status == .enabled { try s.unregister() } else { try s.register() } } catch { NSAlert(error: error).runModal() }
    }
    @objc func openAccessibility() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
    @objc func selfTest() {
        guard tap.running, test == nil else { return }
        test = SelfTest()
        test?.run { [weak self] in self?.test = nil }
    }
    @objc func quit() { NSApp.terminate(nil) }
    @objc func pickLanguage(_ i: NSMenuItem) { Lang.choice = Lang(rawValue: i.representedObject as? String ?? "") ?? .auto }
}

// 설치 스크립트용: 자동 실행 등록 / 상태 확인
func statusText() -> String {
    switch SMAppService.mainApp.status {
    case .enabled: return "enabled"
    case .requiresApproval: return "requiresApproval"
    case .notRegistered: return "notRegistered"
    default: return "notFound"
    }
}
if CommandLine.arguments.contains("--register-login") {
    do { try SMAppService.mainApp.register() } catch { print(T("등록 실패: \(error)", "Registration failed: \(error)")) }
    print("login item:", statusText()); exit(0)
}

let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
