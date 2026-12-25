import SwiftUI

extension View {
    /// The leading label column in a settings row.
    ///
    /// One place for the width, so that it can be changed for every row at once.
    /// Longer languages need more room than Chinese: a label that does not fit in
    /// 80pt wraps. A `Grid` column or a measured width would adapt by itself.
    func settingsLabel() -> some View {
        frame(width: 80, alignment: .leading)
    }
}
