import Foundation

/// Kopie des Formatierers aus `MemorySampler.swift` (Headroom bleibt in M1 unberührt).
public enum ByteFormat {
    // Die Aktivitätsanzeige rechnet in 1024er-Schritten und schreibt trotzdem „GB“:
    // 17.179.869.184 Byte zeigt sie als „16,00 GB“. Wer hier in 1000er-Schritten
    // rechnet, weicht bei jedem einzelnen Wert um 7 % ab.
    private static let kib = 1024.0
    private static let mib = 1024.0 * 1024
    private static let gib = 1024.0 * 1024 * 1024

    public static func string(_ bytes: UInt64) -> String {
        let value = Double(bytes)
        if value >= gib { return String(format: "%.2f GB", locale: Locale(identifier: "en_US_POSIX"), value / gib) }
        if value >= mib { return String(format: "%.0f MB", locale: Locale(identifier: "en_US_POSIX"), value / mib) }
        return String(format: "%.0f KB", locale: Locale(identifier: "en_US_POSIX"), value / kib)
    }
}
