import AppKit
import Testing
@testable import Voice2Text

struct ModifierKeyTests {
    @Test func tellsLeftAndRightOptionApart() {
        let right = NSEvent.ModifierFlags(rawValue: NSEvent.ModifierFlags.option.rawValue | UInt(NX_DEVICERALTKEYMASK))
        let left = NSEvent.ModifierFlags(rawValue: NSEvent.ModifierFlags.option.rawValue | UInt(NX_DEVICELALTKEYMASK))
        #expect(ModifierKey.rightOption.isDown(in: right))
        #expect(!ModifierKey.leftOption.isDown(in: right))
        #expect(ModifierKey.leftOption.isDown(in: left))
        #expect(!ModifierKey.rightOption.isDown(in: left))
        #expect(!ModifierKey.rightOption.isDown(in: []))
    }

    @Test func roundTripsKeyCodes() {
        for key in ModifierKey.allCases {
            #expect(ModifierKey(keyCode: key.keyCode) == key)
        }
        #expect(ModifierKey(keyCode: 49) == nil) // Space
    }
}
