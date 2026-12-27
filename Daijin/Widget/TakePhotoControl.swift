import SwiftUI
import WidgetKit

/// "Take a photo" for Control Center, the Lock Screen and the Action button.
struct TakePhotoControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.sanjaibalajee.daijin.camera") {
            ControlWidgetButton(action: TakePhotoIntent()) {
                Label("Take a photo", systemImage: "camera")
            }
        }
        .displayName("Take a photo")
        .description("Opens Daijin’s camera.")
    }
}
