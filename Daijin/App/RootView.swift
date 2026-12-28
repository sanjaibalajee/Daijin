import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    @Namespace private var origins

    var body: some View {
        ZStack {
            switch model.phase {
            case .opening:
                Color.ground.ignoresSafeArea().fades()
            case .getStarted:
                GetStartedView().fades()
            case .ready:
                MainTabs()
                    // A different ledger is a different place: start fresh.
                    .id(model.ledger)
                    .fades()
            case .failed:
                failure.fades()
            }
        }
        // One screen gives way to the next softly. Nothing inside counts up.
        .animation(Motion.fade, value: model.phase)
        // The camera comes up over whatever is there, also while the app opens.
        .fullScreenCover(item: Bindable(model.capture).session) { session in
            CaptureView(session: session)
                .grows(from: .capture)
                // Closing goes through the session, never a stray drag: a photo not yet kept would be gone.
                .interactiveDismissDisabled()
                .environment(model)
                .environment(\.origins, origins)
        }
        .environment(\.origins, origins)
        // Here and not in Settings: a backup is also opened from Files and on the first launch.
        .sheet(item: Bindable(model).backupToOpen) { RestoreView(file: $0) }
        .onAppear { model.preferences.applyLook() }
        #if DEBUG
        .onChange(of: model.phase, initial: true) {
            model.capture.applyDebug()
            model.rehearseRestore()
        }
        #endif
        .task { await model.open() }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                model.preferences.applyLook()
                Task { await model.refresh() }
            case .background: model.leave()
            default: break
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification)) { _ in
            Task { await model.unlocked() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in
            Task { await model.refresh() }
        }
        .sensoryFeedback(Haptic.saved, trigger: model.successes)
        .sensoryFeedback(Haptic.failed, trigger: model.failures)
        .presentsProblems()
        .task(id: model.toast?.id) { await announceToast() }
    }

    /// Announced once here, because several screens may be showing the toast.
    private func announceToast() async {
        guard let toast = model.toast else { return }
        AccessibilityNotification.Announcement(toast.message).post()
        // VoiceOver users need time to reach Undo, so it stays.
        guard !voiceOverEnabled || toast.undo == nil else { return }
        try? await Task.sleep(for: .seconds(toast.undo == nil ? 3 : 7))
        if !Task.isCancelled { model.dismissToast(toast.id) }
    }

    private var failure: some View {
        ContentUnavailableView {
            CatView(pose: .key).frame(width: 156)
            Text("Your ledger didn’t open")
        } description: {
            Text("Daijin’s data is protected while your iPhone is locked. Unlock it and try again. Nothing has been deleted.")
        } actions: {
            Button { Task { await model.open() } } label: {
                Text("Try again").fontWeight(.semibold).frame(minHeight: Row.target).padding(.horizontal, Space.medium)
            }
            .prominentAction()
            .buttonBorderShape(.capsule)
        }
        .background(Color.ground)
    }
}
