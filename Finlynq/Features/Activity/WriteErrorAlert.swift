import SwiftUI

extension View {
    /// Shows a failed bulk change or delete (`ActivityStore.writeError`) as an alert, then clears it. The list stays as
    /// the reload left it, so the alert says why a row didn't change.
    func writeErrorAlert(_ store: ActivityStore) -> some View {
        alert("Couldn't save the change", isPresented: Binding { store.writeError != nil } set: { if !$0 { store.writeError = nil } }) {
            Button("OK") {}
        } message: {
            Text(store.writeError ?? "")
        }
    }
}
