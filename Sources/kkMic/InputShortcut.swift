import Foundation
import CoreGraphics
import VoiceSessions

struct InputShortcut {
    private let zhName: String
    private let enName: String
    var name: String { L10n.t(zhName, enName) }
    let helperKey: String
    let shortcut: SystemShortcut
    static let choices: [InputShortcut] = [
        .init(zhName: "Fn", enName: "Fn", helperKey: "Fn", shortcut: .init(modifiers: [.fn], key: nil)!),
        .init(zhName: "左 Control", enName: "Left Control", helperKey: "LeftControl", shortcut: .init(modifiers: [.leftControl], key: nil)!),
        .init(zhName: "右 Control", enName: "Right Control", helperKey: "RightControl", shortcut: .init(modifiers: [.rightControl], key: nil)!),
        .init(zhName: "左 Option", enName: "Left Option", helperKey: "LeftOption", shortcut: .init(modifiers: [.leftOption], key: nil)!),
        .init(zhName: "右 Option", enName: "Right Option", helperKey: "RightOption", shortcut: .init(modifiers: [.rightOption], key: nil)!),
        .init(zhName: "左 Command", enName: "Left Command", helperKey: "LeftCommand", shortcut: .init(modifiers: [.leftCommand], key: nil)!),
        .init(zhName: "右 Command", enName: "Right Command", helperKey: "RightCommand", shortcut: .init(modifiers: [.rightCommand], key: nil)!),
        .init(zhName: "F8", enName: "F8", helperKey: "F8", shortcut: .init(modifiers: [], key: 0x64)!),
        .init(zhName: "F9", enName: "F9", helperKey: "F9", shortcut: .init(modifiers: [], key: 0x65)!),
        .init(zhName: "F10", enName: "F10", helperKey: "F10", shortcut: .init(modifiers: [], key: 0x6D)!)
    ]
}
