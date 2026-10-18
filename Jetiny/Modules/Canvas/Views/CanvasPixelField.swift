import SwiftUI

/// A pixel count: type it, step it, or arrow-key it.
///
/// The typed text is held as a draft and only clamped when the edit is
/// **committed** — Return, or leaving the field. Clamping on every keystroke is
/// what made this field unusable: in a range starting at 16, typing "1600"
/// rewrote the leading "1" to "16" before the second digit arrived, so most
/// values could not be reached from the keyboard at all.
///
/// The layout maths is total — it cannot produce `NaN` even from nonsense — but
/// that is the last line of defence, not a reason to let nonsense in here.
struct CanvasPixelField: View {
    @Binding var value: Int
    let range: ClosedRange<Int>
    var width: CGFloat = 70

    /// What the stepper moves by. Arrow keys move by one, for fine adjustment.
    private static let coarseStep = 10

    @State private var draft = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 2) {
            TextField("", text: $draft)
                .textFieldStyle(.roundedBorder)
                .frame(width: width)
                .multilineTextAlignment(.trailing)
                .focused($isFocused)
                .onSubmit(commit)
                .onKeyPress(.upArrow) { nudge(1); return .handled }
                .onKeyPress(.downArrow) { nudge(-1); return .handled }

            Stepper("", value: stepped, in: range, step: Self.coarseStep)
                .labelsHidden()
        }
        .onAppear { draft = String(value) }
        .onChange(of: value) { _, new in
            // Something else moved the value — the stepper, or the ratio lock
            // pulling this dimension along. Leave a half-typed draft alone when
            // it already reads as the same number.
            if Int(draft) != new { draft = String(new) }
        }
        .onChange(of: isFocused) { _, focused in
            if !focused { commit() }
        }
    }

    /// The stepper writes through immediately; only typing gets a draft.
    private var stepped: Binding<Int> {
        Binding(get: { value }, set: { value = clamped($0) })
    }

    private func nudge(_ delta: Int) {
        value = clamped((Int(draft) ?? value) + delta)
        draft = String(value)
    }

    private func commit() {
        guard let typed = Int(draft.trimmingCharacters(in: .whitespaces)) else {
            draft = String(value)   // Unparseable: put the last good number back.
            return
        }
        value = clamped(typed)
        draft = String(value)
    }

    private func clamped(_ n: Int) -> Int {
        min(max(n, range.lowerBound), range.upperBound)
    }
}
