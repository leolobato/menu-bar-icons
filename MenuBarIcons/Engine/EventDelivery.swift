import ApplicationServices
import Foundation

/// A short-lived main-run-loop transaction observes delivery to both the
/// session and the receiving process. Synthetic events carry unique markers;
/// unrelated user events pass through untouched.
@MainActor
final class EngineEventDelivery {
    // CF invokes both callbacks synchronously on the main run loop installed
    // below. This wrapper describes that borrowed callback lifetime to Swift;
    // neither the event nor its context is sent to another thread.
    private struct CallbackInput: @unchecked Sendable {
        let event: CGEvent
        let context: UnsafeMutableRawPointer
    }
    private let event: CGEvent
    private let pid: pid_t
    private let forceProcessDelivery: Bool
    private let marker = Int64.random(in: 1...Int64.max)
    private let entry = CGEvent(source: nil)
    private var sessionPort: CFMachPort?
    private var processPort: CFMachPort?
    private var receiptPort: CFMachPort?
    private var sources: [CFRunLoopSource] = []
    private var reachedSession = false
    private var reachedProcess = false
    private let exit = CGEvent(source: nil)
    private let exitMarker = Int64.random(in: 1...Int64.max)

    private init(event: CGEvent, pid: pid_t, forceProcessDelivery: Bool) {
        self.event = event
        self.pid = pid
        self.forceProcessDelivery = forceProcessDelivery
    }

    static func send(_ event: CGEvent, pid: pid_t, forceProcessDelivery: Bool) async throws {
        let delivery = EngineEventDelivery(event: event, pid: pid, forceProcessDelivery: forceProcessDelivery)
        try delivery.start()
        defer { delivery.stop() }
        for _ in 0..<80 {
            try Task.checkCancellation()
            if delivery.reachedSession && delivery.reachedProcess { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        throw MenuBarItemEngine.EngineError.eventDelivery
    }

    /// Visible status items can be hit through WindowServer's normal HID route.
    /// In Tahoe their hosting process forwards the action to its actual creator.
    static func sendVisible(_ event: CGEvent) async throws {
        let delivery = EngineEventDelivery(event: event, pid: 0, forceProcessDelivery: false)
        event.setIntegerValueField(.eventSourceUserData, value: delivery.marker)
        delivery.sessionPort = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap,
                                                options: .listenOnly,
                                                eventsOfInterest: CGEventMask(1) << event.type.rawValue,
                                                callback: visibleCallback,
                                                userInfo: Unmanaged.passUnretained(delivery).toOpaque())
        guard let port = delivery.sessionPort, let source = CFMachPortCreateRunLoopSource(nil, port, 0) else {
            delivery.stop()
            throw MenuBarItemEngine.EngineError.eventDelivery
        }
        delivery.sources.append(source)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        defer { delivery.stop() }
        event.post(tap: .cghidEventTap)
        for _ in 0..<80 {
            try Task.checkCancellation()
            if delivery.reachedSession { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        throw MenuBarItemEngine.EngineError.eventDelivery
    }

    private static let visibleCallback: CGEventTapCallBack = { _, type, event, context in
        guard let context else { return Unmanaged.passUnretained(event) }
        let input = CallbackInput(event: event, context: context)
        MainActor.assumeIsolated {
            let transaction = Unmanaged<EngineEventDelivery>.fromOpaque(input.context).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let port = transaction.sessionPort { CGEvent.tapEnable(tap: port, enable: true) }
            } else if input.event.getIntegerValueField(.eventSourceUserData) == transaction.marker {
                transaction.reachedSession = true
            }
        }
        return Unmanaged.passUnretained(event)
    }

    private func start() throws {
        guard let entry, let exit else { throw MenuBarItemEngine.EngineError.eventDelivery }
        event.setIntegerValueField(.eventSourceUserData, value: marker)
        entry.setIntegerValueField(.eventSourceUserData, value: marker)
        exit.setIntegerValueField(.eventSourceUserData, value: exitMarker)
        let context = Unmanaged.passUnretained(self).toOpaque()
        let mask = CGEventMask(1) << event.type.rawValue
        processPort = CGEvent.tapCreateForPid(pid: pid, place: .headInsertEventTap, options: .defaultTap,
                                             eventsOfInterest: 1, callback: Self.processCallback,
                                             userInfo: context)
        receiptPort = CGEvent.tapCreateForPid(pid: pid, place: .headInsertEventTap, options: .listenOnly,
                                             eventsOfInterest: mask, callback: Self.receiptCallback,
                                             userInfo: context)
        sessionPort = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap,
                                        options: .listenOnly, eventsOfInterest: mask,
                                        callback: Self.sessionCallback, userInfo: context)
        guard let processPort, let sessionPort, let receiptPort else {
            stop()
            throw MenuBarItemEngine.EngineError.eventDelivery
        }
        for port in [processPort, sessionPort, receiptPort] {
            guard let source = CFMachPortCreateRunLoopSource(nil, port, 0) else {
                stop()
                throw MenuBarItemEngine.EngineError.eventDelivery
            }
            sources.append(source)
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            CGEvent.tapEnable(tap: port, enable: true)
        }
        // The process tap is a barrier: begin at the process, route the actual
        // event through the session, then observe the final process delivery.
        entry.postToPid(pid)
    }

    private func stop() {
        for port in [processPort, sessionPort, receiptPort].compactMap({ $0 }) {
            CGEvent.tapEnable(tap: port, enable: false)
            CFMachPortInvalidate(port)
        }
        for source in sources { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        sources.removeAll()
        processPort = nil
        sessionPort = nil
        receiptPort = nil
    }

    private static let processCallback: CGEventTapCallBack = { _, type, event, context in
        guard let context else { return Unmanaged.passUnretained(event) }
        let input = CallbackInput(event: event, context: context)
        let shouldPass = MainActor.assumeIsolated {
            let event = input.event
            let transaction = Unmanaged<EngineEventDelivery>.fromOpaque(input.context).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let port = transaction.processPort { CGEvent.tapEnable(tap: port, enable: true) }
                return true
            }
            if event.getIntegerValueField(.eventSourceUserData) == transaction.exitMarker {
                transaction.reachedProcess = true
                return false
            }
            guard event.getIntegerValueField(.eventSourceUserData) == transaction.marker else {
                return true
            }
            if type == .null {
                transaction.event.post(tap: .cgSessionEventTap)
                return false
            }
            return true
        }
        return shouldPass ? Unmanaged.passUnretained(event) : nil
    }

    private static let receiptCallback: CGEventTapCallBack = { _, type, event, context in
        guard let context else { return Unmanaged.passUnretained(event) }
        let input = CallbackInput(event: event, context: context)
        MainActor.assumeIsolated {
            let transaction = Unmanaged<EngineEventDelivery>.fromOpaque(input.context).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let port = transaction.receiptPort { CGEvent.tapEnable(tap: port, enable: true) }
                return
            }
            if input.event.getIntegerValueField(.eventSourceUserData) == transaction.marker {
                if let port = transaction.receiptPort { CGEvent.tapEnable(tap: port, enable: false) }
                input.event.setIntegerValueField(.eventTargetUnixProcessID, value: Int64(transaction.pid))
                transaction.exit?.postToPid(transaction.pid)
            }
        }
        return Unmanaged.passUnretained(event)
    }

    private static let sessionCallback: CGEventTapCallBack = { _, type, event, context in
        guard let context else { return Unmanaged.passUnretained(event) }
        let input = CallbackInput(event: event, context: context)
        let shouldPass = MainActor.assumeIsolated {
            let event = input.event
            let transaction = Unmanaged<EngineEventDelivery>.fromOpaque(input.context).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let port = transaction.sessionPort { CGEvent.tapEnable(tap: port, enable: true) }
                return true
            }
            guard event.getIntegerValueField(.eventSourceUserData) == transaction.marker else {
                return true
            }
            transaction.reachedSession = true
            if let port = transaction.sessionPort { CGEvent.tapEnable(tap: port, enable: false) }
            event.setIntegerValueField(.eventTargetUnixProcessID, value: Int64(transaction.pid))
            if transaction.forceProcessDelivery { transaction.event.postToPid(transaction.pid) }
            return true
        }
        return shouldPass ? Unmanaged.passUnretained(event) : nil
    }
}
