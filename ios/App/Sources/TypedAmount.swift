import SwiftUI

/// A big amount the person can also type. Tapping the number opens the number pad, so going from 100 to 330 is one
/// edit, not twenty taps on plus. The plus and minus buttons around it keep working, and the binding follows each
/// keystroke that forms a number in range.
struct TypedAmount: View {
    @Binding var value: Double
    var fractionDigits = 0
    var size: CGFloat = 44
    var range: ClosedRange<Double> = 1...10_000
    @State private var text = ""
    @FocusState private var focused: Bool
    private func formatted(_ v: Double) -> String {
        v.formatted(.number.precision(.fractionLength(0...fractionDigits)).grouping(.never).locale(Locale(identifier: "en_US_POSIX")))
    }
    var body: some View {
        TextField("", text: $text)
            .keyboardType(fractionDigits > 0 ? .decimalPad : .numberPad)
            .multilineTextAlignment(.center)
            .font(.hbFixed(size, .heavy)).monospacedDigit()
            .foregroundStyle(Color.wellnessInk)
            .focused($focused)
            .frame(minWidth: 96, maxWidth: 190)
            .padding(.horizontal, 6)
            .background(focused ? Color.wellnessChip : Color.clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(alignment: .bottom) { if !focused { Capsule().fill(Color.wellnessHairline).frame(width: 44, height: 2).offset(y: 2) } }
            .onAppear { text = formatted(value) }
            .onChange(of: value) { _, new in if !focused { text = formatted(new) } }
            .onChange(of: text) { _, new in
                guard focused, let typed = Double(new.replacingOccurrences(of: ",", with: ".")), range.contains(typed) else { return }
                value = typed
            }
            .onChange(of: focused) { _, isFocused in
                if isFocused { text = "" } else { text = formatted(value) }
            }
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    if focused { Spacer(); Button("סיום") { focused = false }.font(.hb(.headline, .semibold)) }
                }
            }
            .accessibilityLabel("כמות")
            .accessibilityValue(formatted(value))
            .accessibilityHint("הקש כדי להקליד כמות")
            .accessibilityIdentifier("amount-field")
    }
}
