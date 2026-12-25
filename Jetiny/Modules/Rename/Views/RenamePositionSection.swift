import SwiftUI

/// Settings for renaming by position: which character to count to, which side of
/// it to work on, and what to do there.
struct RenamePositionSection: View {
    @Environment(RenameViewModel.self) private var renameVM

    var body: some View {
        @Bindable var vm = renameVM
        let settings = renameVM.settings.positionSettings

        HStack {
            Text("從")
                .frame(width: 80, alignment: .leading)
            Picker("", selection: $vm.settings.positionSettings.origin) {
                Text("開頭數").tag(PositionSettings.Origin.start)
                Text("結尾數").tag(PositionSettings.Origin.end)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
        }

        HStack {
            Text("第幾位")
                .frame(width: 80, alignment: .leading)
            RenameCountField(value: $vm.settings.positionSettings.position)
        }

        HStack {
            Text("哪一邊")
                .frame(width: 80, alignment: .leading)
            Picker("", selection: $vm.settings.positionSettings.side) {
                Text("它的前面").tag(PositionSettings.Side.before)
                Text("它的後面").tag(PositionSettings.Side.after)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
        }

        HStack {
            Text("動作")
                .frame(width: 80, alignment: .leading)
            Picker("", selection: $vm.settings.positionSettings.action) {
                Text("插入文字").tag(PositionSettings.Action.insert)
                Text("移除幾個字").tag(PositionSettings.Action.remove)
                Text("全部移除").tag(PositionSettings.Action.removeAll)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
        }

        switch settings.action {
        case .insert:
            HStack {
                Text("文字")
                    .frame(width: 80, alignment: .leading)
                TextField("要插入的文字", text: $vm.settings.positionSettings.insertText)
                    .textFieldStyle(.roundedBorder)
            }
        case .remove:
            HStack {
                Text("移除字數")
                    .frame(width: 80, alignment: .leading)
                RenameCountField(value: $vm.settings.positionSettings.removeCount)
            }
        case .removeAll:
            EmptyView()
        }

        HStack {
            Text("")
                .frame(width: 80, alignment: .leading)
            Toggle("在最後加上流水號", isOn: $vm.settings.positionSettings.addsNumber)
                .toggleStyle(.checkbox)
        }

        if settings.addsNumber {
            SequenceNumberFields(
                separator: $vm.settings.positionSettings.separator,
                startNumber: $vm.settings.positionSettings.startNumber,
                digitCount: $vm.settings.positionSettings.digitCount
            )
        }

        HStack(spacing: 4) {
            Image(systemName: "info.circle")
            if settings.action == .insert && settings.insertText.isEmpty && !settings.addsNumber {
                Text("請輸入要插入的文字")
            } else {
                Text("第 \(settings.position) 位本身和副檔名都會保留")
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}

/// A small count that can be typed or stepped.
///
/// It takes effect while typing, because the preview below is how one finds the
/// right number. What cannot be used yet (an empty field, a zero) stays in the
/// field without taking effect, and goes back to the last good number on leaving.
private struct RenameCountField: View {
    @Binding var value: Int

    @State private var draft = ""
    @FocusState private var isFocused: Bool

    private let range = PositionSettings.countRange

    var body: some View {
        HStack(spacing: 2) {
            TextField("", text: $draft)
                .textFieldStyle(.roundedBorder)
                .labelsHidden()
                .multilineTextAlignment(.trailing)
                .frame(width: 60)
                .focused($isFocused)
                .onSubmit { draft = String(value) }

            Stepper("", value: $value, in: range)
                .labelsHidden()
        }
        .onAppear { draft = String(value) }
        .onChange(of: draft) { _, typed in
            if let number = Int(typed.trimmingCharacters(in: .whitespaces)), range.contains(number) {
                value = number
            }
        }
        .onChange(of: value) { _, new in
            if Int(draft.trimmingCharacters(in: .whitespaces)) != new { draft = String(new) }
        }
        .onChange(of: isFocused) { _, focused in
            if !focused { draft = String(value) }
        }
    }
}
