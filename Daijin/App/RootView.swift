import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    @Namespace private var origins
    @State private var showsReport = false

    var body: some View {
        ZStack {
            switch model.phase {
            case .opening:
                opening.fades()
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
        .alert("Daijin closed by itself", isPresented: Bindable(model).offersReport) {
            Button("See the report") { showsReport = true }
            Button("Not now", role: .cancel) {}
        } message: {
            Text("Send us a report? You can read every word of it first.")
        }
        .sheet(isPresented: $showsReport) {
            NavigationStack {
                ReportProblemView(afterCrash: true)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showsReport = false } } }
            }
        }
        .onAppear { model.preferences.applyLook() }
        .onChange(of: model.preferences.money) { Task { await model.followMoneyPart() } }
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
        .task(id: model.toastInFront) { await announceToast() }
    }

    /// As the cover in the app switcher looks, so that one goes over into the other.
    private var opening: some View {
        CatArt.sit.image().resizable().scaledToFit()
            .frame(width: 156)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .ignoresSafeArea()
            .background { Color.ground.ignoresSafeArea() }
            .accessibilityElement()
            .accessibilityLabel("Daijin is opening")
            .accessibilityIdentifier("opening")
    }

    /// Announced once here, because several screens may be showing the toast.
    private func announceToast() async {
        // One nobody asked for has its time once Money is in front.
        guard let toast = model.toast, model.toastInFront == toast.id else { return }
        model.toastWasSeen(toast.id)
        AccessibilityNotification.Announcement(toast.message).post()
        // VoiceOver users need time to reach Undo, so it stays.
        guard !voiceOverEnabled || toast.undo == nil else { return }
        try? await Task.sleep(for: .seconds(toast.undo == nil ? 3 : 7))
        if !Task.isCancelled { model.dismissToast(toast.id) }
    }

    private var failure: some View {
        ContentUnavailableView {
            CatView(pose: .key).frame(width: 156)
            Text("Your payments didn’t open")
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
