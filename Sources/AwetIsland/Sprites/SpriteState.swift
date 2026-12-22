import Foundation

/// Rows of a mascot sheet.
enum SpriteState: String, CaseIterable, Sendable {
    case santai, kedip, lirik, jalan, duduk, tidur, ngomong, kerja, selesai, butuh, tipis, habis, ngecas, bersih, lompat, seret

    /// Rows a sheet may leave out, and what is drawn then.
    var fallback: SpriteState? {
        switch self {
        case .santai: nil
        case .habis: .tidur
        case .lompat, .seret: .butuh
        default: .santai
        }
    }
}
