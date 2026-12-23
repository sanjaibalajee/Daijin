import SwiftUI

struct GetStartedView: View {
    @Environment(AppModel.self) private var model
    @State private var isWorking = false

    var body: some View {
        ScrollView {
            VStack(spacing: Space.large) {
                CatView().frame(maxWidth: 200)
                Text("See where the week went")
                    .font(.title.weight(.semibold))
                    .multilineTextAlignment(.center)
            }
            .padding(Space.large)
            .frame(maxWidth: .infinity)
            .containerRelativeFrame(.vertical, alignment: .center) { height, _ in height * 0.9 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(Color.ground)
        .bottomAction {
            VStack(spacing: Space.small) {
                Button { begin { await model.startPersonal() } } label: {
                    Text("Start").fontWeight(.semibold).frame(maxWidth: .infinity, minHeight: 36)
                }
                .prominentAction()
                .buttonBorderShape(.capsule)
                .accessibilityIdentifier("start-personal")

                Button { begin { await model.startWithDemo() } } label: {
                    Text("Try with sample data").frame(maxWidth: .infinity, minHeight: 44)
                }
                .accessibilityIdentifier("start-demo")
            }
            .disabled(isWorking)
        }
    }

    private func begin(_ start: @escaping () async -> Void) {
        isWorking = true
        Task {
            await start()
            isWorking = false
        }
    }
}
