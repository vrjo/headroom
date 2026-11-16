import Foundation

public enum QueryText {
    /// Ersetzt Zeilenumbrüche und Tabs durch Leerzeichen, entfernt Steuer-, Format- und Trennzeichen;
    /// begrenzt erst Graphem-Cluster und dann Scalars, damit kombinierende Zeichen nicht unbegrenzt wachsen.
    public static func clean(_ raw: String, maxLength: Int) -> String {
        guard maxLength > 0 else { return "" }
        var scalars = String.UnicodeScalarView()
        for scalar in raw.unicodeScalars {
            if scalar == "\n" || scalar == "\r" || scalar == "\t" {
                scalars.append(" ")
            } else {
                switch scalar.properties.generalCategory {
                case .control, .format, .lineSeparator, .paragraphSeparator: continue
                default: scalars.append(scalar)
                }
            }
        }
        let trimmed = String(scalars).trimmingCharacters(in: .whitespacesAndNewlines)
        let shortened = trimmed.prefix(maxLength)
        let scalarLimit = maxLength > Int.max / 4 ? Int.max : 4 * maxLength
        return String(String.UnicodeScalarView(shortened.unicodeScalars.prefix(scalarLimit)))
    }
}
