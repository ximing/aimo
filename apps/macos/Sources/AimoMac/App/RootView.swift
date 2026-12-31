import SwiftUI

struct RootView: View {
    @ObservedObject var app: AppCoordinator

    /// On the Home workspace the editor embeds cleanly in the right pane;
    /// on Review / Pending / Trash views it opens as a sheet.
    private var modalEditorBinding: Binding<EditorTarget?> {
        Binding(
            get: { app.activeSection == .home ? nil : app.editorTarget },
            set: { app.editorTarget = $0 }
        )
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            Group {
                if app.isAuthenticated {
                    HomeWorkspaceView(app: app)
                } else {
                    AuthView(app: app)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            ToastOverlayView(toastCenter: app.toastCenter)
        }
        .sheet(item: modalEditorBinding) { target in
            MemoEditorSheet(app: app, target: target, inline: false)
        }
        .sheet(
            isPresented: Binding(
                get: { app.composerSources != nil },
                set: { if !$0 { app.composerSources = nil } }
            )
        ) {
            if let sources = app.composerSources {
                ComposerSheet(app: app, initialSources: sources)
            }
        }
        .sheet(isPresented: $app.isPreviewPresented) {
            AttachmentPreviewSheet(app: app)
        }
    }
}
