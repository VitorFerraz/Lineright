import Foundation

/// When the floating widget is worth showing. Underlines do not depend on it.
public enum WidgetPolicy {
    /// Single-line fields also hold names, tags and file names, which are rarely this long.
    public static let minimumWordsInSingleLine = 3

    /// Words inside paths, URLs, addresses and numbers do not count.
    public static func showsWidget(text: String, role: String?) -> Bool {
        let needed = role == "AXTextField" ? minimumWordsInSingleLine : 1
        let prose = ProtectedText(text).prose
        var words = 0
        prose.enumerateSubstrings(in: prose.startIndex..., options: .byWords) { word, _, _, stop in
            if word?.contains(where: \.isLetter) == true { words += 1 }
            stop = words >= needed
        }
        return words >= needed
    }
}
