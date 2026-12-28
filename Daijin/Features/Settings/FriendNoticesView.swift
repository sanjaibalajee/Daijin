import DaijinCore
import SwiftUI

/// What friends do that Daijin may say on the lock screen, each kind by itself.
struct FriendNoticesView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let notices = model.social.notices, isOn = notices.isOn && !model.permission.isDenied
        Page(rowsSetHeight: true) {
            Group {
                NoticeToggle(.friendNotices, isOn: notices.isOn) {
                    await notices.set($0)
                    await model.social.pushes.follow()
                }
                    .accessibilityIdentifier("friend-notices-toggle")
                if model.permission.isDenied { NotificationsOff() }
            }
            .frame(minHeight: Row.height)
            Gap()
            ForEach(NoticeChoices.Kind.allCases, id: \.self) { kind in
                Toggle(kind.name, isOn: Binding { isOn && model.preferences.notices[kind] } set: { isOn in
                    var choices = model.preferences.notices
                    choices[kind] = isOn
                    Task { await model.setNotices(choices) }
                })
                .tint(Tint.leaf.color)
                .disabled(!isOn)
                .frame(minHeight: Row.height)
                .accessibilityIdentifier("notice-\(kind.rawValue)")
            }
        }
        .navigationTitle(Setting.friendNotices.name)
        .navigationBarTitleDisplayMode(.inline)
        .followsNoticePermission()
    }
}
