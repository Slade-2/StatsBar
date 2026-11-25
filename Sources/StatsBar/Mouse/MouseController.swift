import AppKit
import ApplicationServices
import Combine

@MainActor
final class MouseController: ObservableObject {
    enum Status {
        case unauthorized, authorized, tapFailed
    }

    @Published private(set) var status: Status = ElementCapturePermission.isGranted ? .authorized : .unauthorized

    private let engine = InputEngine()
    private var settings = MouseSettings()
    private var permissionCheck: AnyCancellable?
    private var wakeObserver: AnyCancellable?

    init() {
        wakeObserver = NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh(retryTap: true) }
            }
    }

    func apply(_ new: MouseSettings) {
        guard new != settings else { return }
        let wasEnabled = settings.enabled
        settings = new

        if new.enabled {
            engine.apply(new.engineConfig)
            if !wasEnabled {
                permissionCheck = Timer.publish(every: 2, on: .main, in: .common)
                    .autoconnect()
                    .sink { [weak self] _ in
                        MainActor.assumeIsolated { self?.refresh() }
                    }
            }
        } else {
            permissionCheck = nil
            engine.stop()
        }
        refresh(retryTap: !wasEnabled)
    }

    func refresh(retryTap: Bool = false) {
        let next: Status
        if !ElementCapturePermission.isGranted {
            engine.stop()
            next = .unauthorized
        } else if !settings.enabled || engine.isRunning {
            next = .authorized
        } else if status != .tapFailed || retryTap {
            engine.stop()
            next = engine.start() ? .authorized : .tapFailed
        } else {
            next = .tapFailed
        }
        if next != status { status = next }
    }

    func requestPermission() {
        guard settings.enabled else { return }
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        if !AXIsProcessTrustedWithOptions(options) {
            ElementCapturePermission.openSettings()
        }
        refresh(retryTap: true)
    }

    func stop() {
        permissionCheck = nil
        wakeObserver = nil
        engine.stop()
    }
}
