import SwiftUI
import UIKit

/// Renders one node input as the most appropriate native control.
///
/// The shape comes from `/object_info` when the server is reachable — ranges,
/// steps, dropdown choices — and falls back to the value's own type otherwise,
/// so editing still works offline.
struct InputControlView: View {
    let spec: InputSpec
    let value: JSONValue
    /// Node name, shown when the control appears outside its own node screen.
    var caption: String?
    var isPinned = false
    var onChange: (JSONValue) -> Void
    var onTogglePin: (() -> Void)?

    var body: some View {
        control
            .contextMenu {
                if let onTogglePin {
                    Button(
                        isPinned ? "Unpin from quick controls" : "Pin to quick controls",
                        systemImage: isPinned ? "pin.slash" : "pin",
                        action: onTogglePin
                    )
                }
                if let defaultValue = spec.defaultValue, defaultValue != value {
                    Button("Reset to default (\(defaultValue.displayText))", systemImage: "arrow.uturn.backward") {
                        onChange(defaultValue)
                    }
                }
            }
    }

    @ViewBuilder
    private var control: some View {
        switch spec.kind {
        case .boolean:
            Toggle(isOn: Binding(
                get: { value.boolValue ?? false },
                set: { onChange(.bool($0)) }
            )) {
                labelStack
            }

        case .combo(let choices):
            ComboControl(
                spec: spec,
                choices: choices,
                selection: value.displayText,
                caption: caption,
                isPinned: isPinned,
                onChange: { onChange(.string($0)) }
            )

        case .string(let multiline):
            if multiline {
                MultilineTextControl(
                    spec: spec,
                    text: value.stringValue ?? "",
                    caption: caption,
                    isPinned: isPinned,
                    onChange: { onChange(.string($0)) }
                )
            } else {
                HStack {
                    labelStack
                    Spacer(minLength: 12)
                    DebouncedTextField(
                        text: value.stringValue ?? value.displayText,
                        placeholder: spec.name,
                        onChange: { onChange(.string($0)) }
                    )
                    .multilineTextAlignment(.trailing)
                }
            }

        case .int(let min, let max, let step):
            if StoredWorkflow.isSeedName(spec.name) {
                SeedControl(
                    spec: spec,
                    value: value.intValue ?? 0,
                    caption: caption,
                    isPinned: isPinned,
                    onChange: { onChange(.int($0)) }
                )
            } else {
                NumberControl(
                    spec: spec,
                    caption: caption,
                    isPinned: isPinned,
                    value: value.doubleValue ?? 0,
                    range: Self.sliderRange(min: min, max: max),
                    step: step ?? 1,
                    decimals: 0,
                    onChange: { onChange(.int(Int($0.rounded()))) }
                )
            }

        case .float(let min, let max, let step):
            NumberControl(
                spec: spec,
                caption: caption,
                isPinned: isPinned,
                value: value.doubleValue ?? 0,
                range: Self.sliderRange(min: min, max: max),
                step: step ?? 0.01,
                decimals: Self.decimals(forStep: step),
                onChange: { onChange(.double($0)) }
            )

        case .connection(let type):
            HStack {
                labelStack
                Spacer()
                Text(type)
                    .font(.caption.monospaced())
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private var labelStack: some View {
        InputLabel(spec: spec, caption: caption, isPinned: isPinned)
    }

    /// Only offer a slider when the range is small enough to be steerable with
    /// a thumb. Seeds and 64-bit ranges get a keyboard instead.
    static func sliderRange(min: Double?, max: Double?) -> ClosedRange<Double>? {
        guard let min, let max, max > min else { return nil }
        let span = max - min
        guard span.isFinite, span <= 10_000, abs(max) < 1_000_000_000 else { return nil }
        return min...max
    }

    static func decimals(forStep step: Double?) -> Int {
        guard let step, step > 0 else { return 2 }
        if step >= 1 { return 0 }
        if step >= 0.1 { return 1 }
        if step >= 0.01 { return 2 }
        return 3
    }
}

// MARK: - Label

private struct InputLabel: View {
    let spec: InputSpec
    var caption: String?
    var isPinned = false

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                if isPinned {
                    Image(systemName: "pin.fill")
                        .font(.caption2)
                        .foregroundStyle(.tint)
                }
                Text(spec.name.replacingOccurrences(of: "_", with: " ").capitalizedFirst)
                    .font(.body)
            }
            if let caption {
                Text(caption)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }
}

extension String {
    var capitalizedFirst: String {
        guard let first else { return self }
        return first.uppercased() + dropFirst()
    }
}

// MARK: - Numbers

/// A number row: value on the right, slider underneath when the range allows.
private struct NumberControl: View {
    let spec: InputSpec
    var caption: String?
    var isPinned: Bool
    let value: Double
    let range: ClosedRange<Double>?
    let step: Double
    let decimals: Int
    let onChange: (Double) -> Void

    @State private var draft: Double = 0
    @State private var isEditing = false

    private var formatted: String {
        String(format: "%.\(decimals)f", isEditing ? draft : value)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                InputLabel(spec: spec, caption: caption, isPinned: isPinned)
                Spacer(minLength: 12)
                if range == nil {
                    DebouncedTextField(
                        text: formattedPlain,
                        placeholder: spec.name,
                        keyboard: decimals == 0 ? .numbersAndPunctuation : .decimalPad,
                        onChange: { text in
                            if let parsed = Double(text.replacingOccurrences(of: ",", with: ".")) {
                                onChange(parsed)
                            }
                        }
                    )
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 140)
                } else {
                    Text(formatted)
                        .font(.body.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            if let range {
                // Track the drag locally and publish as it moves — the store
                // coalesces writes, so the value stays live without thrashing
                // the workflow file.
                Slider(
                    value: Binding(
                        get: { isEditing ? draft : value.clamped(to: range) },
                        set: { newValue in
                            draft = newValue
                            onChange(newValue)
                        }
                    ),
                    in: range,
                    step: Swift.max(step, 0.0001),
                    onEditingChanged: { editing in
                        if editing { draft = value.clamped(to: range) }
                        isEditing = editing
                        if !editing { onChange(draft) }
                    }
                ) {
                    Text(spec.name)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private var formattedPlain: String {
        decimals == 0 ? String(Int(value.rounded())) : String(format: "%.\(decimals)f", value)
    }
}

extension Double {
    func clamped(to range: ClosedRange<Double>) -> Double {
        Swift.min(Swift.max(self, range.lowerBound), range.upperBound)
    }
}

/// Seeds want a keyboard and a dice button, not a slider across 2^64.
private struct SeedControl: View {
    let spec: InputSpec
    let value: Int
    var caption: String?
    var isPinned: Bool
    let onChange: (Int) -> Void

    var body: some View {
        HStack {
            InputLabel(spec: spec, caption: caption, isPinned: isPinned)
            Spacer(minLength: 8)
            DebouncedTextField(
                text: String(value),
                placeholder: "seed",
                keyboard: .numberPad,
                onChange: { text in
                    if let parsed = Int(text.filter(\.isNumber)) { onChange(parsed) }
                }
            )
            .multilineTextAlignment(.trailing)
            .frame(maxWidth: 170)
            Button {
                onChange(Int.random(in: 0...0xFFFF_FFFF_FFFF))
            } label: {
                Image(systemName: "die.face.5")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Randomise seed")
        }
    }
}

// MARK: - Text

/// A text field that only reports upward when editing ends, so every keystroke
/// doesn't rewrite the workflow file.
private struct DebouncedTextField: View {
    let text: String
    var placeholder: String = ""
    var keyboard: UIKeyboardType = .default
    let onChange: (String) -> Void

    @State private var draft = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField(placeholder, text: $draft)
            .keyboardType(keyboard)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .focused($isFocused)
            .onAppear { draft = text }
            .onChange(of: text) { _, newValue in
                if !isFocused { draft = newValue }
            }
            .onChange(of: isFocused) { _, focused in
                if !focused, draft != text { onChange(draft) }
            }
            .onSubmit { if draft != text { onChange(draft) } }
    }
}

/// Prompts get a real editing surface: an inline box that grows, plus a
/// full-screen sheet for long text.
private struct MultilineTextControl: View {
    let spec: InputSpec
    let text: String
    var caption: String?
    var isPinned: Bool
    let onChange: (String) -> Void

    @State private var draft = ""
    @State private var isExpanded = false
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                InputLabel(spec: spec, caption: caption, isPinned: isPinned)
                Spacer()
                Button {
                    isExpanded = true
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Edit full screen")
            }

            TextEditor(text: $draft)
                .font(.callout)
                .frame(minHeight: 90)
                .focused($isFocused)
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
        }
        .padding(.vertical, 4)
        .onAppear { draft = text }
        .onChange(of: text) { _, newValue in
            if !isFocused { draft = newValue }
        }
        .onChange(of: isFocused) { _, focused in
            if !focused, draft != text { onChange(draft) }
        }
        .sheet(isPresented: $isExpanded) {
            FullScreenTextEditor(title: spec.name, text: draft) { edited in
                draft = edited
                onChange(edited)
            }
        }
    }
}

private struct FullScreenTextEditor: View {
    let title: String
    @State var text: String
    let onSave: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            TextEditor(text: $text)
                .font(.body)
                .padding(8)
                .navigationTitle(title.capitalizedFirst)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { onSave(text); dismiss() }
                    }
                }
        }
    }
}

// MARK: - Combo

/// Dropdowns come from the server, so the model list is whatever's actually
/// installed. Long lists get a searchable picker instead of a menu.
private struct ComboControl: View {
    let spec: InputSpec
    let choices: [String]
    let selection: String
    var caption: String?
    var isPinned: Bool
    let onChange: (String) -> Void

    @State private var isPicking = false

    var body: some View {
        if choices.isEmpty {
            HStack {
                InputLabel(spec: spec, caption: caption, isPinned: isPinned)
                Spacer()
                Text(selection)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        } else if choices.count <= 12 {
            Picker(selection: Binding(get: { selection }, set: onChange)) {
                if !choices.contains(selection) {
                    Text(selection).tag(selection)
                }
                ForEach(choices, id: \.self) { choice in
                    Text(choice).tag(choice)
                }
            } label: {
                InputLabel(spec: spec, caption: caption, isPinned: isPinned)
            }
            .pickerStyle(.menu)
        } else {
            Button {
                isPicking = true
            } label: {
                HStack {
                    InputLabel(spec: spec, caption: caption, isPinned: isPinned)
                    Spacer(minLength: 12)
                    Text(selection)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            .buttonStyle(.plain)
            .sheet(isPresented: $isPicking) {
                ChoicePicker(
                    title: spec.name.capitalizedFirst,
                    choices: choices,
                    selection: selection,
                    onSelect: onChange
                )
            }
        }
    }
}

private struct ChoicePicker: View {
    let title: String
    let choices: [String]
    let selection: String
    let onSelect: (String) -> Void

    @State private var query = ""
    @Environment(\.dismiss) private var dismiss

    private var filtered: [String] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return choices }
        return choices.filter { $0.localizedCaseInsensitiveContains(trimmed) }
    }

    var body: some View {
        NavigationStack {
            List(filtered, id: \.self) { choice in
                Button {
                    onSelect(choice)
                    dismiss()
                } label: {
                    HStack {
                        Text(choice)
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                        Spacer()
                        if choice == selection {
                            Image(systemName: "checkmark")
                                .foregroundStyle(.tint)
                        }
                    }
                }
            }
            .searchable(text: $query)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}
