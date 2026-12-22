import SwiftUI

/// Reading and writing of typed numbers, shared by every numeric field.
enum NumberEntry {
    /// Accepts 1778.9, 1778,9, 1e-6, 1.5E3, 1.5×10⁻³ and a typographic minus. A comma is a decimal separator, except
    /// for "1,234,567" (or "1,234" where the locale writes a decimal point), which is read as grouped digits.
    static func parse(_ s: String, locale: Locale = .current) -> Double? {
        let superscripts: [Character: Character] = ["⁰": "0", "¹": "1", "²": "2", "³": "3", "⁴": "4", "⁵": "5",
                                                     "⁶": "6", "⁷": "7", "⁸": "8", "⁹": "9", "⁻": "-"]
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\u{2212}", with: "-")
        if let r = t.range(of: "×10") ?? t.range(of: "x10") ?? t.range(of: "*10^") {
            let exp = String(t[r.upperBound...].map { superscripts[$0] ?? $0 }).replacingOccurrences(of: "^", with: "")
            t = String(t[..<r.lowerBound]) + "e" + exp
        }
        let commas = t.filter { $0 == "," }.count
        let grouped = t.wholeMatch(of: /-?\d{1,3}(,\d{3})+(\.\d*)?/) != nil
        if grouped, commas > 1 || t.contains(".") || locale.decimalSeparator != "," {
            t = t.replacingOccurrences(of: ",", with: "")
        } else {
            t = t.replacingOccurrences(of: ",", with: ".")
        }
        // Only decimal notation: Double() alone would also read "nan", "inf" and hexadecimal.
        guard t.allSatisfy({ $0.isASCII && ($0.isNumber || ".-+eE".contains($0)) }), let v = Double(t), v.isFinite else { return nil }
        return v
    }

    /// Up to `digits` significant digits without grouping; scientific notation outside 10⁻³…10⁶ when asked for.
    static func format(_ x: Double, digits: Int = 7, scientific: Bool = false) -> String {
        guard x.isFinite else { return "" }
        if scientific, x != 0, abs(x) < 1e-3 || abs(x) >= 1e6 {
            return String(format: "%.4g", x).replacingOccurrences(of: "e-0", with: "e-")
                .replacingOccurrences(of: "e+0", with: "e").replacingOccurrences(of: "e+", with: "e")
        }
        return x.formatted(.number.precision(.significantDigits(1...digits)).grouping(.never))
    }

    enum Outcome: Equatable { case value(Double), outOfRange, unreadable }

    static func evaluate(_ text: String, in range: ClosedRange<Double>) -> Outcome {
        guard let v = parse(text) else { return .unreadable }
        return range.contains(v) ? .value(v) : .outOfRange
    }

    /// The allowed values in words, for the message under a field.
    static func describe(_ range: ClosedRange<Double>) -> String {
        let lo = format(range.lowerBound, digits: 4, scientific: true), hi = format(range.upperBound, digits: 4, scientific: true)
        if range.upperBound >= 1e12 { return range.lowerBound == 0 ? "Must not be negative" : "At least \(lo)" }
        if range.lowerBound <= -1e12 { return "At most \(hi)" }
        return "Between \(lo) and \(hi)"
    }
}

extension EnvironmentValues {
    /// Pause after the last keystroke before a numeric field hands its value on. Screens keep the default, so that
    /// typing "400" does not compute at 4 and 40 keV; sheets that edit a draft set `.zero`, so their Done button
    /// always sees what is in the field.
    @Entry var numberCommitDelay: Duration = .milliseconds(350)
}

/// The one numeric text field of the app (`NumberField`, `EnergyField`, `ThicknessField`, `ScientificField` and the
/// setup bar are rows around it). It never rewrites or clamps what is being typed: a readable value inside `range`
/// is handed on after a short pause, on Return and when the field loses focus; anything else is marked, with the
/// allowed range below, and the last good value comes back when the field is left. ↑ and ↓ call `onStep`.
struct NumericTextField: View {
    let title: String
    @Binding var value: Double
    var range: ClosedRange<Double> = 0...Double.greatestFiniteMagnitude
    var digits = 7
    /// Shows and accepts powers of ten (keyboard with minus and e).
    var scientific = false
    var width: CGFloat = 120
    var onStep: ((Double) -> Void)? = nil

    @Environment(\.numberCommitDelay) private var delay
    @State private var text = ""
    /// The text last written by the field itself or handed on; differs from `text` while an edit is pending.
    @State private var settled = ""
    /// The value this field handed on last: its echo through the binding must not reformat the text being typed.
    @State private var handedOn: Double?
    @State private var problem: String?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .trailing, spacing: 2) {
            field
            if let problem {
                Text(problem).font(.caption2).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.trailing)
            }
        }
        .onAppear { if !focused { write() } }
        .onDisappear { if text != settled { commit() } }
        .onChange(of: value) { _, new in
            if focused, let h = handedOn, abs(new - h) <= 1e-9 * abs(h) { return }
            write()
        }
        .onChange(of: text) {
            guard focused, text != settled else { return }
            problem = nil
            if delay == .zero { commit() }
        }
        .task(id: text) {
            guard focused, text != settled, delay != .zero else { return }
            do { try await Task.sleep(for: delay) } catch { return }
            commit()
        }
        .onChange(of: focused) {
            if focused { selectAll() } else { commit(); write() }
        }
    }

    private var field: some View {
        TextField(title, text: $text, prompt: Text(""))
            .multilineTextAlignment(.trailing)
            .monospacedDigit()
            .modifier(NumericKeyboard(scientific: scientific))
            .rowField(width: width)
            .foregroundStyle(problem == nil ? AnyShapeStyle(.primary) : AnyShapeStyle(.red))
            .focused($focused)
            .onSubmit { commit(); if problem == nil { write() } }
            .onKeyPress(keys: onStep == nil ? [] : [.upArrow, .downArrow]) { press in
                commit()
                onStep?(press.key == .upArrow ? 1 : -1)
                return .handled
            }
            // The empty prompt would otherwise leave the field without a name.
            .accessibilityLabel(title)
            .accessibilityHint(problem ?? "")
    }

    /// Shows the bound value.
    private func write() {
        handedOn = nil
        problem = nil
        settled = NumberEntry.format(value, digits: digits, scientific: scientific)
        text = settled
    }

    private func commit() {
        guard text != settled else { return }
        switch NumberEntry.evaluate(text, in: range) {
        case .value(let v):
            settled = text
            problem = nil
            handedOn = v
            if v != value { value = v }
        case .outOfRange: problem = NumberEntry.describe(range)
        case .unreadable: problem = text.isEmpty ? nil : "Not a number"
        }
    }

    /// Tapping a field on iOS selects its content, so a new value replaces the old one without deleting it first.
    private func selectAll() {
        #if os(iOS)
        Task {
            try? await Task.sleep(for: .milliseconds(60))
            guard focused, text == settled else { return }
            UIApplication.shared.sendAction(#selector(UIResponderStandardEditActions.selectAll(_:)), to: nil, from: nil, for: nil)
        }
        #endif
    }
}

private struct NumericKeyboard: ViewModifier {
    let scientific: Bool
    func body(content: Content) -> some View {
        if scientific { content.scientificKeyboard() } else { content.decimalKeyboard() }
    }
}

/// Keeps the last result of a pure calculation, so that a redraw caused by something else (a slider, a hover, a
/// folded section) does not repeat it. Hold it in `@State`; `key` must contain every input.
@MainActor final class Memo<Key: Equatable, Value> {
    private var last: (key: Key, value: Value)?

    func callAsFunction(_ key: Key, _ make: () -> Value) -> Value {
        if let last, last.key == key { return last.value }
        let value = make()
        last = (key, value)
        return value
    }
}
