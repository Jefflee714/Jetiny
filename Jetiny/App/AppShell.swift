import SwiftUI
import UniformTypeIdentifiers

/// The window's chrome. Composes whichever module is selected without knowing
/// what any module does.
///
/// Replaces the previous `ContentView`, which had seven `switch` statements over
/// a tab enum plus one equality check against a single case that the compiler
/// could not verify for completeness.
struct AppShell: View {
    @Binding var activeModuleID: String

    private let registry = ModuleRegistry.shared

    private var activeModule: any AppModule {
        registry.module(id: activeModuleID)
    }

    var body: some View {
        // Read once per body so every use below refers to the same instance.
        let module = activeModule

        NavigationSplitView {
            module.makeSidebar()
                .frame(minWidth: 250)
        } detail: {
            module.makeDetail()
        }
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("", selection: $activeModuleID) {
                    ForEach(registry.modules, id: \.id) { candidate in
                        Text(candidate.title).tag(candidate.id)
                    }
                }
                .pickerStyle(.segmented)
                .fixedSize()
            }
        }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            module.handleDrop(providers: providers)
        }
        .overlay {
            module.makeOverlay()
        }
    }
}
