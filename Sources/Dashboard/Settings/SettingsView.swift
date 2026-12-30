import SwiftUI

struct SettingsView: View {
    let model: Workspace

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                PageHeader(page: .settings) { _ in EmptyView() }
            }
            .padding(24)
            .frame(maxWidth: Theme.maxPageWidth, alignment: .leading)
        }
        .background(Theme.canvas)
    }
}
