import FamilyKit
import SwiftUI

struct GalleryPage: View {
    @State private var keys: ShortcutKeys? = ShortcutKeys(keyCode: 19, carbonModifiers: 0x300)
    @State private var none: ShortcutKeys?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            HStack { BackButton {}; CloseButton {} }
            ButtonRow { NeutralButton("Cancel") {}; MainButton("Save") {} }
            ButtonRow { DeleteButton("Delete Note") {}.disabled(true); DeleteButton("Delete Note") {}; DeleteButton("Delete Note", confirms: true) {} }
            HStack {
                KeyRecorder("Set", keys: $keys) { _ in }
                KeyRecorder("Empty", keys: $none, problem: "Another app is using this shortcut.") { _ in }
            }
            Toggle("Switch", isOn: .constant(true)).toggleStyle(.switch)
            NoticeBar("Screen recording is off", detail: "Grab can’t read text until it’s on.", kind: .warning) {
                Button("Open System Settings") {}
            }
            NoticeBar("Another app is using this shortcut, so Grab is waiting. Choose a different one to carry on.", actions: {
                Button("Change") {}
            }, onClose: {})
            Form { PermissionRow("Accessibility", why: "Lets Oblong move windows.", isAllowed: true) {}
                PermissionRow("Accessibility", why: "Lets Oblong move windows.", isAllowed: false) {} }
                .formStyle(.grouped).fixedSize(horizontal: false, vertical: true)
        }
        .padding(Space.xl).frame(width: Measure.settingsWidth).familyTint()
    }
}
