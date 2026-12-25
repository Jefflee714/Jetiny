import SwiftUI

/// The one place that knows which modules exist.
///
/// To add a feature: implement `AppModule` and add it to `modules` below.
/// Nothing else in the app needs to change — no `switch`, no enum case.
@MainActor
final class ModuleRegistry {
    static let shared = ModuleRegistry()

    let modules: [any AppModule]

    private init() {
        modules = [
            CompressionModule(),
            RenameModule(),
            CanvasModule(),
            TypefaceModule()
        ]
        precondition(!modules.isEmpty, "ModuleRegistry must contain at least one module")
    }

    /// The module shown on first launch.
    var defaultModuleID: String { modules[0].id }

    /// Look up a module, falling back to the default if the id is unknown.
    ///
    /// The selection is not persisted, so an unknown id means a caller is still
    /// holding the id of a module that has since been removed.
    func module(id: String) -> any AppModule {
        modules.first { $0.id == id } ?? modules[0]
    }
}
