import SwiftUI
import UIKit

extension UIColor {
    convenience init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(red: CGFloat((v >> 16) & 0xff) / 255, green: CGFloat((v >> 8) & 0xff) / 255,
                  blue: CGFloat(v & 0xff) / 255, alpha: 1)
    }

    var hexString: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02X%02X%02X", Int(r * 255), Int(g * 255), Int(b * 255))
    }
}

extension Color {
    init(hex: String) {
        self.init(uiColor: UIColor(hex: hex) ?? .systemOrange)
    }
}

enum Units {
    static func cm(_ m: Double) -> String { String(format: "%.1f cm", m * 100) }
    static func distance(_ m: Double) -> String { m >= 1 ? String(format: "%.2f m", m) : String(format: "%.1f cm", m * 100) }
    static func degrees(_ rad: Double) -> String { String(format: "%.1f°", rad * 180 / .pi) }
    static func inches(_ m: Double) -> Double { m / 0.0254 }
    static func meters(inches: Double) -> Double { inches * 0.0254 }
}

/// Presents UIKit view controllers (like the screen recording preview) from SwiftUI.
enum Presenter {
    static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        var vc = scenes.flatMap(\.windows).first(where: \.isKeyWindow)?.rootViewController
        while let next = vc?.presentedViewController { vc = next }
        return vc
    }
}
