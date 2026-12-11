// HanYoung: 오른쪽 커맨드 키로 한/영을 즉시 전환하는 메뉴 막대 앱
//
// 1) 외장 키보드의 오른쪽 ⌘ (와 한국어 키보드의 한/영 키)를 macOS HID 매핑으로 F18 로 바꾼다 (키보드별 적용, 권한 불필요).
// 2) 이벤트 탭이 F18 을 받으면 기억해 둔 한국어·영어 입력 소스로 바로 바꾼다 (손쉬운 사용 권한 필요).
// 3) 전환 직후 들어온 키는 settle 시간만큼만 붙잡아 이전 언어로 입력되는 것을 막는다.
// 4) 전환한 뒤 잠깐 동안 다시 확인해서, 막 앞으로 온 앱이 입력 소스를 되돌렸으면 다시 바꾼다.
// 권한이 없거나 앱이 죽어도 F18 은 macOS 의 "입력 소스 선택" 단축키가 처리한다.
import AppKit
import Carbon
import IOKit.hid
import IOKit.hidsystem
import ServiceManagement

// 처음 쓸 입력 소스. 사용자가 다른 한국어·영어 입력 소스(세벌식, U.S. 등)를 쓰면 그쪽을 기억해 바꾼다.
let defaultEnglishID = "com.apple.keylayout.ABC"
let defaultKoreanID = "com.apple.inputmethod.Korean.2SetKorean"
let f18: Int64 = 79, f19: Int64 = 80, space: Int64 = 49, escape: Int64 = 53
let terminals: Set<String> = ["com.googlecode.iterm2", "com.apple.Terminal"]

// MARK: - 설정

enum Pref: String, CaseIterable {
    case enabled, builtIn, hangulKey, ctrlSpace, escEnglish, terminalEnglish
    var title: String {
        switch self {
        case .enabled: return T("오른쪽 ⌘ 로 한/영 전환", "Right ⌘ switches Korean/English")
        case .builtIn: return T("맥북 내장 키보드에도 적용", "Also on the built-in MacBook keyboard")
        case .hangulKey: return T("한국어 키보드의 한/영 키로 전환", "Korean keyboard's 한/영 key switches")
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

    // MARK: 쓰는 입력 소스 기억 (세벌식, U.S. 등)
    static var koreanID: String {
        get { UserDefaults.standard.string(forKey: "koreanSource") ?? defaultKoreanID }
        set { if newValue != koreanID { UserDefaults.standard.set(newValue, forKey: "koreanSource") } }
    }
    static var englishID: String {
        get { UserDefaults.standard.string(forKey: "englishSource") ?? defaultEnglishID }
        set { if newValue != englishID { UserDefaults.standard.set(newValue, forKey: "englishSource") } }
    }

    static func isKorean(_ id: String) -> Bool { id.hasPrefix("com.apple.inputmethod.Korean") }

    private static func string(_ s: TISInputSource, _ key: CFString) -> String? {
        guard let p = TISGetInputSourceProperty(s, key) else { return nil }
        return Unmanaged<CFString>.fromOpaque(p).takeUnretainedValue() as String
    }

    static var currentID: String {
        guard let s = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else { return "" }
        return string(s, kTISPropertyInputSourceID) ?? ""
    }

    static var isKorean: Bool { isKorean(currentID) }

    /// 지금 고른 입력 소스를 한국어 쪽 또는 영어 쪽으로 기억한다. 입력 소스가 바뀔 때마다 부른다.
    static func remember() {
        guard let s = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let id = string(s, kTISPropertyInputSourceID) else { return }
        if isKorean(id) { koreanID = id; return }
        guard let p = TISGetInputSourceProperty(s, kTISPropertyInputSourceLanguages),
              let languages = Unmanaged<CFArray>.fromOpaque(p).takeUnretainedValue() as? [String],
              languages.first == "en" else { return }
        englishID = id
    }

    private static func source(_ id: String, fresh: Bool) -> TISInputSource? {
        if !fresh, let s = cache[id] { return s }
        let list = TISCreateInputSourceList([kTISPropertyInputSourceID: id] as CFDictionary, false)?
            .takeRetainedValue() as? [TISInputSource]
        cache[id] = list?.first
        return list?.first
    }

    /// 마지막으로 앱이 고른 입력 소스
    private(set) static var lastApplied = ""

    /// 기억한 입력 소스로 바꾼다. 지워졌거나 꺼져 있으면 기본(두벌식, ABC)으로 바꾼다.
    static func apply(korean: Bool) -> Bool {
        let wanted = korean ? koreanID : englishID
        let fallback = korean ? defaultKoreanID : defaultEnglishID
        for id in wanted == fallback ? [wanted] : [wanted, fallback] {
            // 캐시한 것이 오래됐을 수 있으니 실패하면 새로 찾아 한 번 더 해 본다
            for fresh in [false, true] {
                if let s = source(id, fresh: fresh), TISSelectInputSource(s) == noErr { lastApplied = id; return true }
            }
        }
        return false
    }

    @discardableResult
    static func select(korean: Bool) -> Bool {
        // macOS 의 전환 호출은 보통 6ms 쯤이지만 가끔 20~100ms 걸린다
        let began = DispatchTime.now().uptimeNanoseconds
        // 되돌아갔는지 알아볼 '바꾸기 전' 입력 소스. 바로 전 전환을 확인하는 중이면 macOS 가 아직 옛 값을
        // 알려 줄 수 있으니 그때 앱이 고른 것도 함께 본다 (빠르게 두 번 누를 때).
        let from = Verify.pendingKorean == nil ? [currentID] : [currentID, lastApplied]
        guard apply(korean: korean) else { Verify.cancel(); return false }
        lastSwitch = Method.current.fromStart ? began : DispatchTime.now().uptimeNanoseconds
        Verify.start(korean: korean, from: from)
        return true
    }

    /// 한/영 키를 눌렀을 때 바꿀 쪽. 바로 전에 바꾼 것이 아직 확인 중이면 그 목표를 기준으로 뒤집는다
    /// (빠르게 두 번 누를 때 macOS 가 아직 옛 값을 알려 줘도 방향이 꼬이지 않게).
    static var toggleTarget: Bool { !(Verify.pendingKorean ?? isKorean) }

    /// 방금 전환했다면 남은 시간만큼 기다린다. 탭 안에서 기다리므로 키 순서는 유지된다.
    static func waitUntilSettled() {
        let settle = UInt64(Method.current.settleMs) * 1_000_000
        let elapsed = DispatchTime.now().uptimeNanoseconds - lastSwitch
        if elapsed < settle { usleep(UInt32((settle - elapsed) / 1000)) }
    }
}

// MARK: - 전환 확인
// 앱을 막 바꾼 직후에는 새 앱이 입력기를 늦게 붙이면서 방금 바꾼 입력 소스를 되돌리는 일이 있다.
// 전환한 뒤 잠깐 동안 몇 번 확인해서, 바꾸기 전 입력 소스로 되돌아갔으면 같은 쪽으로 다시 바꾼다.
// 다시 뒤집지는 않고, 사용자가 그 사이 다른 입력 소스(세벌식 등)를 골랐으면 그대로 둔다.

enum Verify {
    /// 확인할 때(전환 뒤 ms). 앱을 바꾼 지 얼마 안 됐으면 조금 더 길게 본다.
    static let normal = [25, 60, 120]
    static let afterAppChange = [20, 50, 100, 170, 260]
    static let appChangeWindow = 0.8
    static var lastAppChange = Date.distantPast
    private static var serial = 0
    /// 확인 중인 목표(true: 한국어). 입력 소스는 앱마다가 아니라 맥 전체에 하나라서 앱을 옮겨도 그대로 둔다.
    private(set) static var pendingKorean: Bool?

    static func start(korean: Bool, from: [String]) {
        serial += 1
        let id = serial
        pendingKorean = korean
        // 앱을 바꾼 알림이 키보다 늦게 올 수도 있으니 키를 누른 뒤에도 잠깐 다시 본다
        let delays = Date().timeIntervalSince(lastAppChange) < appChangeWindow ? afterAppChange : normal
        for ms in delays {
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(ms)) {
                guard serial == id, let korean = pendingKorean else { return }
                let now = Input.currentID
                if Input.isKorean(now) != korean, from.contains(now) {
                    _ = Input.apply(korean: korean)
                    Input.lastSwitch = DispatchTime.now().uptimeNanoseconds
                    fixes += 1
                }
                if ms == delays.last { pendingKorean = nil }
            }
        }
    }

    /// 되돌아간 것을 다시 바꾼 횟수 (테스트와 문제 확인용)
    static var fixes = 0

    /// 사용자가 다른 방법(⌃Space 등)으로 바꾸면 확인을 멈춘다.
    static func cancel() { serial += 1; pendingKorean = nil }
}

// MARK: - 한/영 키 → F18 (키보드별 HID 매핑)
// 외장 키보드의 오른쪽 ⌘, 그리고 한국어 키보드의 한/영 키(HID LANG1)를 F18 로 바꾼다.

enum KeyMap {
    static let client = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault)
    static let src = "HIDKeyboardModifierMappingSrc", dst = "HIDKeyboardModifierMappingDst"
    static let rightCommand = 0x7_0000_00E7, hangulKey = 0x7_0000_0090, hidF18 = 0x7_0000_006D

    static func apply(active: Bool) {
        guard let services = IOHIDEventSystemClientCopyServices(client) as? [IOHIDServiceClient] else { return }
        for s in services where IOHIDServiceClientConformsTo(s, UInt32(kHIDPage_GenericDesktop), UInt32(kHIDUsage_GD_Keyboard)) != 0 {
            func prop(_ k: String) -> Any? { IOHIDServiceClientCopyProperty(s, k as CFString) }
            let name = prop(kIOHIDProductKey) as? String ?? ""
            if name.contains("Karabiner") { continue }
            let builtIn = (prop("Built-In") as? Bool ?? false) || name.contains("Internal")
            var want: [Int] = []
            if active && Pref.enabled.on && (!builtIn || Pref.builtIn.on) { want.append(rightCommand) }
            // 일본어 애플 키보드의 かな 키도 같은 신호를 보내므로 애플 키보드는 빼고 적용한다.
            let apple = [0x05AC, 0x004C].contains((prop(kIOHIDVendorIDKey) as? NSNumber)?.intValue ?? 0)
            if active && Pref.hangulKey.on && !builtIn && !apple { want.append(hangulKey) }

            // 다른 프로그램이 넣은 매핑은 건드리지 않고 우리 항목만 넣고 뺀다.
            let old = prop("UserKeyMapping") as? [[String: Any]] ?? []
            func ours(_ m: [String: Any]) -> Int? {
                guard (m[dst] as? NSNumber)?.intValue == hidF18, let from = (m[src] as? NSNumber)?.intValue,
                      [rightCommand, hangulKey].contains(from) else { return nil }
                return from
            }
            if Set(old.compactMap(ours)) == Set(want) { continue }
            var new = old.filter { ours($0) == nil }
            for from in want { new.append([src: from, dst: hidF18]) }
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

        if key == f18, Pref.enabled.on || Pref.hangulKey.on {
            if Method.current.system {
                if type == .keyDown { Input.lastSwitch = DispatchTime.now().uptimeNanoseconds }
                return pass
            }
            if type == .keyDown, event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
                // 실패하면 그대로 흘려보내 macOS 단축키가 처리하게 한다.
                if !Input.select(korean: Input.toggleTarget) { return pass }
            }
            return nil
        }

        if key == space {
            let leftControl = event.flags.rawValue & UInt64(NX_DEVICELCTLKEYMASK) != 0
            if type == .keyDown, !spaceIsF19, leftControl, Pref.ctrlSpace.on,
               NSWorkspace.shared.frontmostApplication?.bundleIdentifier != "com.apple.ScreenContinuity" {
                spaceIsF19 = true
            }
            if type == .keyDown, leftControl || spaceIsF19 { Verify.cancel() } // macOS 단축키로 직접 바꾸는 중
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
                    if Self.correct(result) { score += 1 } else { wrong.append(result) }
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

    /// 앞은 모두 한글, 끝 두 글자는 영문이면 맞다. 세벌식·U.S. 같은 다른 입력 소스에서도 쓸 수 있게 글자 자체는 따지지 않는다.
    static func correct(_ s: String) -> Bool {
        let c = Array(s.unicodeScalars)
        guard c.count >= 3 else { return false }
        let hangul = c.dropLast(2).allSatisfy { (0xAC00...0xD7A3).contains(Int($0.value)) || (0x3131...0x318E).contains(Int($0.value)) }
        return hangul && c.suffix(2).allSatisfy { $0.isASCII && $0.properties.isAlphabetic }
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
        Updates.start()
        UserDefaults.standard.register(defaults: [Pref.enabled.rawValue: true, Pref.hangulKey.rawValue: true, Pref.ctrlSpace.rawValue: true])
        let menu = NSMenu(); menu.delegate = self; item.menu = menu
        updateTitle()
        Input.remember()
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(sourceChanged),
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
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { KeyMap.apply(active: true) }
        }
    }

    @objc func appActivated(_ n: Notification) {
        Verify.lastAppChange = Date()
        guard Pref.terminalEnglish.on,
              let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              terminals.contains(app.bundleIdentifier ?? ""), Input.isKorean else { return }
        Input.select(korean: false)
    }

    @objc func sourceChanged() { Input.remember(); updateTitle() }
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
        menu.addItem(Updates.menuItem())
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
