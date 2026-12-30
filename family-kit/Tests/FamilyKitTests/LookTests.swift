import AppKit
import SwiftUI
import Testing
@testable import FamilyKit
@testable import Gallery

@Suite(.serialized) struct LookTests {
    private func contrast(_ a: UInt32, _ b: UInt32) -> Double {
        func light(_ c: UInt32) -> Double {
            let parts = [16, 8, 0].map { shift -> Double in
                let v = Double((c >> UInt32(shift)) & 0xFF) / 255
                return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * parts[0] + 0.7152 * parts[1] + 0.0722 * parts[2]
        }
        let (x, y) = (light(a), light(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    @Test func textIsReadable() {
        let window = Tint(0xFFFFFF, 0x1E1E1E)
        for (text, back) in [(Palette.onMainAction, Palette.mainAction), (Palette.onDanger, Palette.danger), (Palette.danger, Palette.neutral),
                             (Palette.orangeText, window), (Palette.success, window), (Palette.warning, window), (Palette.quietText, window)] {
            #expect(contrast(text.light, back.light) >= 4.5 && contrast(text.dark, back.dark) >= 4.5)
        }
    }

    @Test func tintFollowsAppearance() throws {
        for (name, value) in [(NSAppearance.Name.aqua, 0xB83D1C), (.darkAqua, 0xF26A3F)] {
            var seen = 0
            try #require(NSAppearance(named: name)).performAsCurrentDrawingAppearance {
                let c = Palette.mainAction.ns.usingColorSpace(.sRGB)!
                seen = Int((c.redComponent * 255).rounded()) << 16 | Int((c.greenComponent * 255).rounded()) << 8 | Int((c.blueComponent * 255).rounded())
            }
            #expect(seen == value)
        }
    }

    @Test(arguments: [false, true]) func rowsHaveOneHeight(dark: Bool) {
        let host = NSHostingView(rootView: HStack(spacing: Space.s) { NeutralButton("OK") {}; MainButton("Go") {} }.fixedSize())
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        #expect(host.fittingSize.height == 28)
        #expect(host.fittingSize.width >= 72 * 2 + 8)
    }

    @Test func returnAndEscapePressTheRightButtons() throws {
        var pressed: [String] = []
        let window = inWindow(ButtonRow {
            NeutralButton("Cancel", cancels: true) { pressed.append("cancel") }
            MainButton("Save") { pressed.append("save") }
        }.frame(width: 300))
        func press(_ key: String, _ code: UInt16) throws {
            let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                                                      context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code))
            _ = window.performKeyEquivalent(with: event)
            RunLoop.main.run(until: .now + 0.1)
        }
        try press("\r", 36); try press("\u{1B}", 53)
        #expect(pressed == ["save", "cancel"])
    }

    @Test(arguments: [false, true]) func gallery(dark: Bool) throws {
        let window = inWindow(GalleryPage(), dark: dark)
        #expect(window.frame.width > 400)
        try savePicture(of: window, as: "gallery\(dark ? "-dark" : "")")
    }
}
