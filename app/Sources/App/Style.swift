import SwiftUI

extension Color {
    static let paper = Color(red: 0.953, green: 0.965, blue: 0.984)
    static let ink = Color(red: 0.106, green: 0.137, blue: 0.2)
    static let quiet = Color(red: 0.298, green: 0.353, blue: 0.447)
    static let blue1 = Color(red: 0.114, green: 0.306, blue: 0.62)
    static let blue2 = Color(red: 0.078, green: 0.227, blue: 0.478)
    static let pale = Color(red: 0.89, green: 0.922, blue: 0.973)
    static let mark = Color(red: 1, green: 0.831, blue: 0.369)
    static let warn = Color(red: 0.878, green: 0.541, blue: 0)
    static let glass = Color(red: 0.08, green: 0.095, blue: 0.133).opacity(0.86)
    static let sky = Color(red: 0.561, green: 0.753, blue: 1)
}

struct BigButton: ButtonStyle {
    enum Kind { case main, quiet, yellow, white }
    var kind: Kind = .main
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let colors: (Color, Color) = switch kind {
        case .main: (.blue1, .white)
        case .quiet: (.pale, .blue2)
        case .yellow: (.mark, .ink)
        case .white: (.white, .blue2)
        }
        return configuration.label
            .font(.body.weight(.semibold))
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: 52)
            .padding(.horizontal, 12)
            .foregroundStyle(colors.1)
            .background(colors.0, in: RoundedRectangle(cornerRadius: 14))
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.45)
    }
}

func percent(_ v: Float) -> String { "\(Int((v * 100).rounded()))%" }
func metres(_ v: Float, digits: Int = 2) -> String {
    v.formatted(.number.precision(.fractionLength(digits)).locale(Locale(identifier: "uk")))
}

/// Розмір, який людина написала: «3,98», «3.98» або «398» сантиметрів.
func readMetres(_ s: String) -> Float? {
    let clean = s.replacingOccurrences(of: ",", with: ".").filter { $0.isNumber || $0 == "." }
    guard var v = Float(clean), v > 0 else { return nil }
    if v > 20 { v /= 100 }
    return v >= 0.2 && v <= 20 ? v : nil
}

extension Room {
    /// Для звичайної кімнати ширина й глибина, для кімнати з виступами площа.
    var sizeText: String? {
        let p = taped
        guard p.count > 2 else { return nil }
        if p.count == 4 { return "\(metres(FlatPlan.long(p[1] - p[0]))) × \(metres(FlatPlan.long(p[2] - p[1]))) м" }
        return metres(abs(FlatPlan.signedArea(p)), digits: 1) + " м²"
    }
}
