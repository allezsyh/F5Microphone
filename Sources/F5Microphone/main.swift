import AppKit
import Carbon
import CoreAudio
import IOKit
import os

private let log = Logger(subsystem: "local.f5-microphone", category: "hotkey")

private enum ControlError: Error {
    case system(OSStatus)
    case noInput
    case muteUnsupported
    case stateUnconfirmed
    case keyboardUnavailable
    case mappingConflict
    case mappingFailed
}

private func check(_ status: OSStatus) throws {
    if status != noErr { throw ControlError.system(status) }
}

private struct Microphone {
    private let device: AudioDeviceID

    init() throws {
        var property = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var input: AudioDeviceID = 0
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        try check(AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &property, 0, nil, &size, &input
        ))
        guard input != 0 else { throw ControlError.noInput }
        device = input
    }

    private var muteProperty: AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
    }

    func isMuted() throws -> Bool {
        var property = muteProperty
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        try check(AudioObjectGetPropertyData(device, &property, 0, nil, &size, &value))
        return value != 0
    }

    func checkCompatibility() throws {
        var property = muteProperty
        var writable = DarwinBoolean(false)
        try check(AudioObjectIsPropertySettable(device, &property, &writable))
        guard writable.boolValue else { throw ControlError.muteUnsupported }
        _ = try isMuted()
    }

    func toggle() throws -> Bool {
        let desired = try !isMuted()
        var value: UInt32 = desired ? 1 : 0
        var property = muteProperty
        try check(AudioObjectSetPropertyData(
            device, &property, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value
        ))
        for _ in 0..<10 {
            if try isMuted() == desired { return desired }
            Thread.sleep(forTimeInterval: 0.02)
        }
        throw ControlError.stateUnconfirmed
    }
}

private enum Keyboard {
    private static let product = "Apple Internal Keyboard / Trackpad"
    private static let source = "HIDKeyboardModifierMappingSrc"
    private static let destination = "HIDKeyboardModifierMappingDst"
    private static let dictation: UInt64 = 0xC000000CF
    private static let f13: UInt64 = 0x700000068

    private static func mappings() throws -> [[String: NSNumber]] {
        let match = IOServiceMatching("AppleHIDKeyboardEventDriverV2") as NSMutableDictionary
        match["IOPropertyMatch"] = ["Product": product]
        let service = IOServiceGetMatchingService(kIOMainPortDefault, match as CFDictionary)
        guard service != 0 else { throw ControlError.keyboardUnavailable }
        defer { IOObjectRelease(service) }
        guard let properties = IORegistryEntryCreateCFProperty(
            service, "HIDEventServiceProperties" as CFString, kCFAllocatorDefault, 0
        )?.takeRetainedValue() as? [String: Any] else {
            throw ControlError.keyboardUnavailable
        }
        guard let value = properties["UserKeyMapping"] else { return [] }
        guard let pairs = value as? [[String: NSNumber]] else { throw ControlError.mappingConflict }
        return pairs
    }

    private static func isF5Mapping(_ pair: [String: NSNumber]) -> Bool {
        pair[source]?.uint64Value == dictation && pair[destination]?.uint64Value == f13
    }

    private static func compatibleMappings() throws -> [[String: NSNumber]] {
        let pairs = try mappings()
        for pair in pairs where !isF5Mapping(pair) {
            if pair[source]?.uint64Value == dictation || pair[destination]?.uint64Value == f13 {
                throw ControlError.mappingConflict
            }
        }
        return pairs
    }

    static func checkCompatibility() throws {
        _ = try compatibleMappings()
    }

    static func mapDictationKey() throws {
        var pairs = try compatibleMappings()
        guard !pairs.contains(where: isF5Mapping) else { return }

        // The physical F5 sends Dictation. F13 lets the hotkey work without changing the whole top row.
        pairs.append([source: NSNumber(value: dictation), destination: NSNumber(value: f13)])
        try apply(pairs)
    }

    static func restoreDictationKey() throws {
        let pairs = try mappings()
        let remaining = pairs.filter { !isF5Mapping($0) }
        guard remaining.count != pairs.count else { return }
        try apply(remaining)
    }

    private static func apply(_ pairs: [[String: NSNumber]]) throws {
        let data = try JSONSerialization.data(withJSONObject: ["UserKeyMapping": pairs])
        let tool = Process()
        tool.executableURL = URL(fileURLWithPath: "/usr/bin/hidutil")
        tool.arguments = [
            "property", "--matching", #"{"Product":"Apple Internal Keyboard / Trackpad","PrimaryUsagePage":1,"PrimaryUsage":6}"#,
            "--set", String(decoding: data, as: UTF8.self)
        ]
        tool.standardOutput = FileHandle.nullDevice
        try tool.run()
        tool.waitUntilExit()
        guard tool.terminationStatus == 0, try mappings() == pairs else {
            throw ControlError.mappingFailed
        }
    }
}

@MainActor
private final class Feedback {
    private let panel = NSPanel(
        contentRect: NSRect(x: 0, y: 0, width: 232, height: 68),
        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true
    )
    private let icon = NSImageView()
    private let symbolStyle = NSImage.SymbolConfiguration(pointSize: 24, weight: .semibold)
    private let label = NSTextField(labelWithString: "")
    private var timer: Timer?

    init() {
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        let background = NSView(frame: panel.contentView!.bounds)
        background.wantsLayer = true
        background.layer?.backgroundColor = NSColor(srgbRed: 0.09, green: 0.10, blue: 0.13, alpha: 1).cgColor
        background.layer?.cornerRadius = 16
        background.layer?.borderWidth = 1
        background.layer?.borderColor = NSColor.white.withAlphaComponent(0.24).cgColor
        panel.contentView = background

        icon.imageScaling = .scaleProportionallyDown
        label.font = .systemFont(ofSize: 19, weight: .semibold)
        label.textColor = .white
        let row = NSStackView(views: [icon, label])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 12
        row.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(row)
        NSLayoutConstraint.activate([
            row.centerXAnchor.constraint(equalTo: background.centerXAnchor),
            row.centerYAnchor.constraint(equalTo: background.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 28),
            icon.heightAnchor.constraint(equalToConstant: 28)
        ])
    }

    func show(muted: Bool?) {
        guard let screen = NSScreen.main else { return }
        let symbol: String
        switch muted {
        case .some(true):
            symbol = "mic.slash.fill"
            icon.contentTintColor = NSColor(srgbRed: 1, green: 0.39, blue: 0.42, alpha: 1)
            label.stringValue = "麦克风已静音"
        case .some(false):
            symbol = "mic.fill"
            icon.contentTintColor = NSColor(srgbRed: 0.30, green: 0.90, blue: 0.61, alpha: 1)
            label.stringValue = "麦克风已恢复"
        case nil:
            symbol = "exclamationmark.triangle.fill"
            icon.contentTintColor = NSColor(srgbRed: 1, green: 0.76, blue: 0.32, alpha: 1)
            label.stringValue = "麦克风切换失败"
        }
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(symbolStyle)
        let frame = screen.visibleFrame
        panel.setFrameOrigin(NSPoint(x: frame.midX - panel.frame.width / 2, y: frame.minY + 92))
        panel.orderFrontRegardless()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1.3, repeats: false) { [weak panel] _ in
            DispatchQueue.main.async { panel?.orderOut(nil) }
        }
    }
}

@MainActor
private final class HotKey {
    private let feedback = Feedback()
    private var key: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var pressed = false

    func start() throws {
        let target = GetApplicationEventTarget()
        var events = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        try check(InstallEventHandler(target, { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            let listener = Unmanaged<HotKey>.fromOpaque(context).takeUnretainedValue()
            let down = GetEventKind(event) == UInt32(kEventHotKeyPressed)
            DispatchQueue.main.async { listener.handle(down: down) }
            return noErr
        }, events.count, &events, Unmanaged.passUnretained(self).toOpaque(), &handler))
        let id = EventHotKeyID(signature: 0x46354D49, id: 1)
        try check(RegisterEventHotKey(UInt32(kVK_F13), 0, id, target, UInt32(kEventHotKeyExclusive), &key))
        try Keyboard.mapDictationKey()
        log.notice("F5 microphone hotkey ready")
    }

    private func handle(down: Bool) {
        if !down {
            pressed = false
            return
        }
        guard !pressed else { return }
        pressed = true
        do {
            feedback.show(muted: try Microphone().toggle())
        } catch {
            log.error("Microphone toggle failed: \(String(describing: error), privacy: .public)")
            feedback.show(muted: nil)
        }
    }
}

private let usage = "用法: F5Microphone [--check | --status | --toggle | --restore-key | --help]"

do {
    let arguments = CommandLine.arguments.dropFirst()
    guard arguments.count <= 1 else {
        print(usage)
        exit(64)
    }
    switch arguments.first {
    case "--check":
        try Microphone().checkCompatibility()
        try Keyboard.checkCompatibility()
        print("默认麦克风支持静音，内建键盘映射可用。")
    case "--status":
        print(try Microphone().isMuted() ? "muted" : "unmuted")
    case "--toggle":
        print(try Microphone().toggle() ? "muted" : "unmuted")
    case "--restore-key":
        try Keyboard.restoreDictationKey()
    case "--help", "-h":
        print(usage)
    case nil:
        try MainActor.assumeIsolated {
            let app = NSApplication.shared
            app.setActivationPolicy(.accessory)
            let hotKey = HotKey()
            try hotKey.start()
            withExtendedLifetime(hotKey) { app.run() }
        }
    default:
        print(usage)
        exit(64)
    }
} catch {
    log.error("F5 microphone error: \(String(describing: error), privacy: .public)")
    FileHandle.standardError.write(Data("\(error)\n".utf8))
    exit(1)
}
