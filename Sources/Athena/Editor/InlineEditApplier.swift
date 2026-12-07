// InlineEditApplier.swift
// Athena — puts an accepted ⌘K edit into the text view as one undoable
// change, only where the original text still is.
// Swift 6, strict concurrency.

@preconcurrency import AppKit

@MainActor
enum InlineEditApplier {

    /// Replaces the edited text and selects the result. The original must
    /// still be at its place, or occur exactly once elsewhere (the document
    /// moved on above it); an insertion needs the text before the caret to
    /// be unchanged. Returns false, changing nothing, otherwise.
    static func apply(_ edit: InlineEditApplication, in textView: NSTextView) -> Bool {
        guard let range = locate(edit, in: textView.string as NSString),
              textView.shouldChangeText(in: range, replacementString: edit.replacement) else { return false }
        textView.replaceCharacters(in: range, with: edit.replacement)
        textView.didChangeText()
        textView.undoManager?.setActionName("Edit with Claude")
        let result = NSRange(location: range.location, length: (edit.replacement as NSString).length)
        textView.setSelectedRange(result)
        textView.scrollRangeToVisible(result)
        return true
    }

    static func locate(_ edit: InlineEditApplication, in text: NSString) -> NSRange? {
        let expectedLength = (edit.expected as NSString).length
        if edit.expected.isEmpty {
            // An insertion: the caret is found by the text before it.
            let preceding = edit.preceding as NSString
            let start = edit.location - preceding.length
            if start >= 0, edit.location <= text.length,
               text.substring(with: NSRange(location: start, length: preceding.length)) == edit.preceding {
                return NSRange(location: edit.location, length: 0)
            }
            guard preceding.length > 0 else { return nil }
            let found = text.range(of: edit.preceding)
            guard found.location != NSNotFound, isUnique(edit.preceding, in: text, after: found) else { return nil }
            return NSRange(location: NSMaxRange(found), length: 0)
        }
        let atPlace = NSRange(location: edit.location, length: expectedLength)
        if edit.location >= 0, NSMaxRange(atPlace) <= text.length, text.substring(with: atPlace) == edit.expected {
            return atPlace
        }
        let found = text.range(of: edit.expected)
        guard found.location != NSNotFound, isUnique(edit.expected, in: text, after: found) else { return nil }
        return found
    }

    private static func isUnique(_ needle: String, in text: NSString, after first: NSRange) -> Bool {
        let rest = NSRange(location: first.location + 1, length: text.length - first.location - 1)
        return rest.length <= 0 || text.range(of: needle, range: rest).location == NSNotFound
    }
}
