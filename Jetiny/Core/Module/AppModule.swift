import SwiftUI

/// A self-contained feature of the app.
///
/// The assembly layer composes modules without knowing what any of them do: it
/// asks for a sidebar, a detail view, an optional overlay, and forwards file
/// operations. Adding a feature means adding a conformance and one line in the
/// registry — no existing file needs to change.
///
/// The types up there are deliberately not named here, in either code or prose:
/// `Core/` must not depend on the assembly layer, and the guard script enforces
/// that by grep.
///
/// A module owns its own view model and injects it into the views it returns, so
/// the shell never sees module-specific types.
@MainActor
protocol AppModule: AnyObject, Identifiable {
    /// Stable identifier, also used as the tab selection value.
    ///
    /// Nothing writes it to disk today — the selection lives in `@State` and
    /// resets on relaunch — so changing it is currently harmless. It stops being
    /// harmless the moment anything persists it.
    var id: String { get }

    var title: LocalizedStringKey { get }
    var systemImage: String { get }

    /// Whether the module currently holds no work. Drives the "clear" command.
    var isEmpty: Bool { get }

    // MARK: File input

    func openFilePicker()
    func openFolderPicker()
    func handleDrop(providers: [NSItemProvider]) -> Bool

    /// Discard all held work. Must cancel anything in flight first.
    func reset()

    // MARK: Lifecycle

    /// Called once when the window first appears, for housekeeping the module
    /// owns — clearing whatever it left on disk at the last launch, for instance.
    ///
    /// The default does nothing. Before this existed the shell called one
    /// specific module's service directly, which was the only place it knew a
    /// module type by name; a module that kept state on disk had no way to be
    /// cleaned up except by editing the shell.
    func prepareForLaunch()

    // MARK: View composition

    func makeSidebar() -> AnyView
    func makeDetail() -> AnyView

    /// A full-bleed overlay, e.g. a progress sheet. Return `nil` when the module
    /// has nothing to show — this is the normal case and the default.
    ///
    /// The default implementation is what removes the class of bug this protocol
    /// replaced: the shell used to compare the selected tab against one specific
    /// case before showing an overlay, so a newly added tab would silently get no
    /// overlay and the compiler could not complain. Now "no overlay" is an
    /// explicit, correct answer rather than an omission.
    func makeOverlay() -> AnyView?
}

extension AppModule {
    func makeOverlay() -> AnyView? { nil }
    func prepareForLaunch() {}
}
