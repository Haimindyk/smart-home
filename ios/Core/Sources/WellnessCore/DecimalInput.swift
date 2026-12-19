import Foundation

/// Keeps a typed number valid while typing: digits and one decimal point ("," becomes "."), at most `integer` digits
/// before it and `fraction` after it. Extra characters are dropped instead of being appended.
public enum DecimalInput {
    public static func clean(_ text: String, integer: Int, fraction: Int) -> String {
        var whole = "", decimals = "", seenPoint = false
        for ch in text {
            if ch == "." || ch == "," || ch == "٫" {
                if !seenPoint && fraction > 0 { seenPoint = true }
            } else if let d = ch.wholeNumberValue {
                if seenPoint { if decimals.count < fraction { decimals.append(String(d)) } }
                else if whole.count < integer { whole.append(String(d)) }
            }
        }
        return seenPoint ? (whole.isEmpty ? "0" : whole) + "." + decimals : whole
    }
}
