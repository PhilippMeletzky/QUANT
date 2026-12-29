import AppKit
import Carbon.HIToolbox

// Test timestamps and unposted Quartz events in memory. No accessibility access.
@main
@MainActor
enum ClickRateTests {
    static func main() async throws {
        buttons()
        keys()
        let slow = ClickRate(value: 1, unit: .minute)!
        precondition(slow.interval == .seconds(60))
        precondition(ClickRate(value: 1, unit: .second)!.interval == .seconds(1))
        precondition(ClickRate(value: 90, unit: .minute)!.interval == .seconds(2) / 3)
        for unit in ClickRate.Unit.allCases {
            let maximum = unit == .second ? 30 : 1800
            for value in [Int.min, 0, maximum + 1, Int.max] {
                precondition(ClickRate(value: value, unit: unit) == nil)
            }
            precondition(ClickRate(value: maximum, unit: unit)!.interval == .seconds(1) / 30)
        }

        for limit in [-1, 0] {
            try await slow.run(limit: limit) { _ in preconditionFailure("Unexpected click") }
        }
        let start = ContinuousClock.now
        var calls = [Int]()
        try await slow.run(limit: 1) { calls.append($0) }
        precondition(calls == [1] && ContinuousClock.now - start < .seconds(1))

        try await pacing()
        try await cancellation(slow)
        print("Mouse and keyboard events, input guards, rates, pacing, limits, errors and cancellation passed.")
    }

    static func keys() {
        func key(_ code: Int, _ text: String, _ flags: NSEvent.ModifierFlags = [], held: Bool = false) -> ClickKey? {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                        windowNumber: 0, context: nil, characters: text, charactersIgnoringModifiers: text,
                                        isARepeat: held, keyCode: CGKeyCode(code))!
            return ClickKey(event: event)
        }
        let germanZ = key(kVK_ANSI_Y, "z")!
        precondition(germanZ.title == "Z" && germanZ.id == kVK_ANSI_Y)
        precondition(key(kVK_ANSI_Minus, "ß")?.title == "ß")
        precondition(key(kVK_ANSI_Equal, "")?.title.isEmpty == false)
        precondition(key(kVK_ANSI_E, "e", held: true) == nil)
        for flag: NSEvent.ModifierFlags in [.command, .control, .option, .shift] {
            precondition(key(kVK_ANSI_E, "e", flag) == nil)
        }
        for code in [kVK_CapsLock, kVK_Function, kVK_VolumeUp, kVK_VolumeDown, kVK_Mute, 0x7f] {
            precondition(key(code, "") == nil)
        }
        let named = ClickKey.special + ClickKey.functions
        let namedIDs = Set((named + ClickKey.modifiers).map(\.id))
        precondition(namedIDs.count == named.count + ClickKey.modifiers.count)
        precondition(ClickKey.functions.count == 20 && ClickKey.modifiers.count == 8)
        for item in named { precondition(key(Int(item.id), "") == item) }
        let pad = key(kVK_ANSI_Keypad1, "1", .numericPad)!
        precondition(pad.events()!.down.flags.contains(.maskNumericPad))
        for item in named + [germanZ, pad, key(kVK_ANSI_E, "e")!] {
            let events = item.events()!
            precondition(events.down.type == .keyDown && events.up.type == .keyUp)
            for event in [events.down, events.up] {
                precondition(event.getIntegerValueField(.keyboardEventKeycode) == Int64(item.id))
            }
        }
        for modifier in ClickKey.modifiers {
            let events = modifier.events()!
            precondition(events.down.type == .flagsChanged && events.up.type == .flagsChanged)
            precondition(!events.down.flags.isEmpty && events.up.flags.isEmpty)
        }
        precondition(ClickKey.canSend(secure: false, flags: [], active: true, frontmost: true))
        precondition(!ClickKey.canSend(secure: true, flags: [], active: true, frontmost: true))
        precondition(!ClickKey.canSend(secure: false, flags: [], active: false, frontmost: true))
        precondition(!ClickKey.canSend(secure: false, flags: [], active: true, frontmost: false))
        for flag: CGEventFlags in [.maskShift, .maskControl, .maskCommand, .maskAlternate, .maskSecondaryFn] {
            precondition(!ClickKey.canSend(secure: false, flags: flag, active: true, frontmost: true))
        }
    }

    static func buttons() {
        // Create events in memory only. Never post them or request input access.
        let expected: [(ClickButton, CGEventType, CGEventType, Int64)] = [
            (.left, .leftMouseDown, .leftMouseUp, 0),
            (.right, .rightMouseDown, .rightMouseUp, 1),
            (.middle, .otherMouseDown, .otherMouseUp, 2),
            (.button4, .otherMouseDown, .otherMouseUp, 3),
            (.button5, .otherMouseDown, .otherMouseUp, 4),
        ]
        precondition(ClickButton.allCases == expected.map(\.0))
        let point = CGPoint(x: 12, y: 34)
        for (button, down, up, number) in expected {
            guard let events = button.events(at: point) else { preconditionFailure("Could not create test events") }
            precondition(events.down.type == down && events.up.type == up)
            for event in [events.down, events.up] {
                precondition(event.getIntegerValueField(.mouseEventButtonNumber) == number)
                precondition(event.getIntegerValueField(.mouseEventClickState) == 1)
                precondition(event.location == point && event.flags.isEmpty)
            }
        }
    }

    static func pacing() async throws {
        let rate = ClickRate(value: 20, unit: .second)!
        var times = [ContinuousClock.Instant]()
        try await rate.run(limit: 5) { ordinal in
            times.append(.now)
            precondition(ordinal == times.count)
            // Simulate missing several deadlines during a synchronous callback.
            if ordinal == 2 { Thread.sleep(forTimeInterval: 0.16) }
        }
        precondition(times.count == 5)
        for (previous, next) in zip(times, times.dropFirst()) {
            precondition(next - previous >= .milliseconds(38), "Back-to-back callbacks after lag")
        }
        precondition(times[2] - times[1] >= .milliseconds(205))
        precondition(times[4] - times[0] < .seconds(2))

        enum Stop: Error { case requested }
        var calls = [Int]()
        do {
            try await rate.run(limit: nil) { ordinal in
                calls.append(ordinal)
                if ordinal == 2 { throw Stop.requested }
            }
            preconditionFailure("Lost callback error")
        } catch Stop.requested {}
        precondition(calls == [1, 2])
    }

    static func cancellation(_ rate: ClickRate) async throws {
        let (started, signal) = AsyncStream<Void>.makeStream()
        let task = Task {
            try await rate.run(limit: nil) { ordinal in
                precondition(ordinal == 1)
                signal.yield(())
            }
        }
        for await _ in started { break }
        signal.finish()
        let stop = ContinuousClock.now
        task.cancel()
        do {
            try await task.value
            preconditionFailure("Cancellation ignored")
        } catch is CancellationError {}
        precondition(ContinuousClock.now - stop < .seconds(1))

        let cancelled = Task {
            try await rate.run(limit: 1) { _ in preconditionFailure("Clicked after cancellation") }
        }
        cancelled.cancel()
        do {
            try await cancelled.value
            preconditionFailure("Pre-existing cancellation ignored")
        } catch is CancellationError {}
    }
}
