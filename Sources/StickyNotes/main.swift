import AppKit
import UniformTypeIdentifiers

enum AppAppearanceMode: String, CaseIterable {
    case system, light, dark
    var title: String { rawValue.capitalized }
    var appearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
    static var current: AppAppearanceMode {
        AppAppearanceMode(rawValue: UserDefaults.standard.string(forKey: "appearanceMode") ?? "") ?? .system
    }
}

struct Note: Codable {
    var id = UUID()
    var title = "新便签"
    var richText = Data()
    var isEmpty: Bool {
        if richText.isEmpty { return title == "新便签" || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard let content = NSAttributedString(rtfd: richText, documentAttributes: nil) ?? NSAttributedString(rtf: richText, documentAttributes: nil) else { return false }
        var hasAttachment = false
        content.enumerateAttribute(.attachment, in: NSRange(location: 0, length: content.length)) { value, _, stop in
            if value != nil { hasAttachment = true; stop.pointee = true }
        }
        return !hasAttachment && content.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    var groupID: UUID? = nil
    var color = 0
    var modified = Date()
    var columnCount: Int? = nil
    var keepAbove: Bool? = nil // Optional for compatibility with previously saved notes.
}
let palette: [NSColor] = [NSColor(red: 1, green: 0.93, blue: 0.64, alpha: 1), NSColor(red: 1, green: 0.79, blue: 0.82, alpha: 1), NSColor(red: 0.77, green: 0.91, blue: 0.78, alpha: 1), NSColor(red: 0.75, green: 0.87, blue: 1, alpha: 1), NSColor(red: 0.88, green: 0.80, blue: 1, alpha: 1)]

enum NoteColors {
    static var intensity: Double {
        guard let value = UserDefaults.standard.object(forKey: "colorIntensity") as? NSNumber else { return 0.5 }
        let number = value.doubleValue
        return number.isFinite ? min(1, max(0, number)) : 0.5
    }
    static func color(_ base: NSColor) -> NSColor {
        let amount = intensity
        if amount == 0.5 { return base }
        guard let rgb = base.usingColorSpace(.deviceRGB) else { return base }
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        rgb.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        return NSColor(calibratedHue: hue, saturation: min(0.9, saturation * amount * 2), brightness: brightness, alpha: 1)
    }
    static func paper(_ index: Int, dark: Bool) -> NSColor {
        let tint = color(palette[min(max(index, 0), palette.count - 1)])
        if dark {
            let neutral = NSColor(calibratedWhite: 0.18, alpha: 1)
            return neutral.blended(withFraction: intensity * 0.22, of: tint) ?? neutral
        }
        return tint
    }
    static func card(_ base: NSColor, dark: Bool) -> NSColor {
        let tint = color(base)
        let fade = dark ? 0.77 : min(1, max(0, 1.16 * (1 - intensity)))
        return tint.blended(withFraction: fade, of: dark ? .black : .white) ?? tint
    }
}

func populateColors(_ popup: NSPopUpButton) {
    popup.removeAllItems()
    popup.addItems(withTitles: ["Yellow", "Rose", "Sage", "Sky", "Lavender"])
    for (index, item) in popup.itemArray.enumerated() {
        let color = NoteColors.color(palette[index])
        let image = NSImage(size: NSSize(width: 22, height: 14), flipped: false) { rect in
            color.setFill()
            let swatch = NSBezierPath(roundedRect: rect.insetBy(dx: 1, dy: 1), xRadius: 2, yRadius: 2)
            swatch.fill()
            NSColor.black.withAlphaComponent(0.2).setStroke(); swatch.lineWidth = 0.5; swatch.stroke()
            return true
        }
        image.isTemplate = false
        item.image = image
    }
}
let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Development"

struct NoteGroup: Codable, Equatable {
    var id = UUID()
    var name: String
}

final class Store {
    static let shared = Store()
    let url: URL
    var groupsURL: URL { url.deletingLastPathComponent().appendingPathComponent("groups.json") }
    var notes: [Note] = []
    var groups: [NoteGroup] = []
    init(url: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("DesktopNotes/notes.json")) {
        self.url = url
        do {
            if FileManager.default.fileExists(atPath: url.path) {
                notes = try JSONDecoder().decode([Note].self, from: Data(contentsOf: url))
            }
            if FileManager.default.fileExists(atPath: groupsURL.path) {
                groups = try JSONDecoder().decode([NoteGroup].self, from: Data(contentsOf: groupsURL))
            }
        } catch { fatalError("Cannot read saved notes or groups; original files preserved: \(error)") }
    }
    func resolvedGroupID(for note: Note) -> UUID? {
        guard let id = note.groupID, groups.contains(where: { $0.id == id }) else { return nil }
        return id
    }
    func validName(_ name: String, excluding id: UUID? = nil) -> String? {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.count <= 80,
              !groups.contains(where: { $0.id != id && $0.name.caseInsensitiveCompare(clean) == .orderedSame }) else { return nil }
        return clean
    }
    @discardableResult func createGroup(name: String) -> NoteGroup? {
        guard let name = validName(name) else { return nil }
        let group = NoteGroup(name: name); groups.append(group); return group
    }
    @discardableResult func renameGroup(id: UUID, name: String) -> Bool {
        guard let name = validName(name, excluding: id), let i = groups.firstIndex(where: { $0.id == id }) else { return false }
        groups[i].name = name; return true
    }
    func removeGroup(id: UUID) {
        // Group deletion never deletes note content. Orphaned IDs also display as Ungrouped.
        groups.removeAll { $0.id == id }
        for index in notes.indices where notes[index].groupID == id { notes[index].groupID = nil }
    }
    @discardableResult func moveNote(id: UUID, to groupID: UUID?) -> Bool {
        guard let i = notes.firstIndex(where: { $0.id == id }),
              groupID == nil || groups.contains(where: { $0.id == groupID }) else { return false }
        notes[i].groupID = groupID; return true
    }
    func write() throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Keep the existing note-array format so prior notes need no destructive migration.
        // If the second write fails, removed IDs resolve to Ungrouped on reopening.
        try JSONEncoder().encode(groups).write(to: groupsURL, options: .atomic)
        try JSONEncoder().encode(notes).write(to: url, options: .atomic)
    }
    func save() {
        do { try write() }
        catch { let alert = NSAlert(); alert.messageText = "Could not save notes"; alert.informativeText = error.localizedDescription; alert.runModal() }
    }
}
func writingDirectionIcon(rightToLeft: Bool) -> NSImage {
    let image = NSImage(size: NSSize(width: 22, height: 18), flipped: false) { _ in
        let path = NSBezierPath(); path.lineWidth = 1.5; path.lineCapStyle = .round; path.lineJoinStyle = .round
        // A directional arrow above text lines distinguishes direction from alignment.
        path.move(to: NSPoint(x: 3, y: 14)); path.line(to: NSPoint(x: 19, y: 14))
        let tip: CGFloat = rightToLeft ? 3 : 19
        let tail: CGFloat = rightToLeft ? 6 : 16
        path.move(to: NSPoint(x: tail, y: 17)); path.line(to: NSPoint(x: tip, y: 14)); path.line(to: NSPoint(x: tail, y: 11))
        for (y, length) in [(7.0, 16.0), (3.0, 11.0)] {
            let start = rightToLeft ? 19 - length : 3
            path.move(to: NSPoint(x: start, y: y)); path.line(to: NSPoint(x: start + length, y: y))
        }
        NSColor.black.setStroke(); path.stroke(); return true
    }
    image.isTemplate = true
    image.accessibilityDescription = rightToLeft ? "Write right to left" : "Write left to right"
    return image
}

func button(_ title: String, _ target: AnyObject, _ action: Selector) -> NSButton {
    let b = NSButton(title: title, target: target, action: action); b.bezelStyle = .rounded; return b
}
func row(_ views: [NSView]) -> NSStackView {
    let s = NSStackView(views: views); s.orientation = .horizontal; s.spacing = 8; return s
}
func layout(_ stack: NSStackView, in view: NSView, topInset: CGFloat = 16) {
    stack.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(stack)
    NSLayoutConstraint.activate([stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16), stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16), stack.topAnchor.constraint(equalTo: view.topAnchor, constant: topInset), stack.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -16)])
}
// Text attachments use the same selection and undo-aware deletion as ordinary text.
final class NoteTextView: NSTextView {
    override func paste(_ sender: Any?) {
        let board = NSPasteboard.general
        let images = Self.images(from: board.pasteboardItems ?? [])
        if !images.isEmpty {
            for image in images { _ = insertImage(image) }
            return
        }
        if !pastePlainText(board.string(forType: .string), richData: board.data(forType:)) {
            super.paste(sender)
        }
    }

    @discardableResult
    func pastePlainText(_ plainText: String?, richData: (NSPasteboard.PasteboardType) -> Data?) -> Bool {
        guard isEditable else { return false }
        // Use the plain representation when available. Some sources only
        // advertise rich text, so decode it and discard its attributes.
        let text = plainText ?? richClipboardText(readData: richData)
        guard let text, !text.isEmpty else { return false }
        let plain = text.replacingOccurrences(of: "\u{FFFC}", with: "")
        // Let AppKit handle image-only clipboard contents as attachments.
        if plain != text && plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return false
        }
        var attributes = typingAttributes
        attributes.removeValue(forKey: .attachment)
        breakUndoCoalescing()
        insertText(NSAttributedString(string: plain, attributes: attributes), replacementRange: selectedRange())
        breakUndoCoalescing()
        return true
    }

    private func richClipboardText(readData: (NSPasteboard.PasteboardType) -> Data?) -> String? {
        let richTypes: [(NSPasteboard.PasteboardType, NSAttributedString.DocumentType)] = [
            (.rtfd, .rtfd), (.rtf, .rtf), (.html, .html)
        ]
        for (type, documentType) in richTypes {
            if let data = readData(type),
               let content = try? NSAttributedString(data: data, options: [.documentType: documentType],
                                                      documentAttributes: nil),
               !content.string.isEmpty {
                return content.string
            }
        }
        return nil
    }

    var appearanceDidChange: (() -> Void)?
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        appearanceDidChange?()
    }
    var didBecomeActive: ((NoteTextView) -> Void)?
    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { didBecomeActive?(self) }
        return accepted
    }
    // Foundation paragraph ranges include form-feed column breaks. List commands
    // must treat those breaks as boundaries without replacing the column break.
    func listParagraphRange(at location: Int) -> NSRange {
        let text = string as NSString
        var start = 0, end = 0, contentsEnd = 0
        text.getParagraphStart(&start, end: &end, contentsEnd: &contentsEnd,
                               for: NSRange(location: location, length: 0))
        let previousBreak = text.range(of: "\u{000c}", options: .backwards,
                                      range: NSRange(location: start, length: location - start))
        if previousBreak.location != NSNotFound { start = NSMaxRange(previousBreak) }
        let nextBreak = text.range(of: "\u{000c}", options: [],
                                  range: NSRange(location: location, length: max(0, contentsEnd - location)))
        if nextBreak.location != NSNotFound { contentsEnd = nextBreak.location }
        return NSRange(location: start, length: contentsEnd - start)
    }
    private static let listPrefix = try! NSRegularExpression(pattern: "^([\\t ]*)(?:[•·][\\t ]*|([0-9]+)\\.(?:[\\t ]+|$))")

    func insertBullet() { insertListMarker("• ") }
    func insertNumberedItem() { insertListMarker("1. ", numbered: true) }

    private func listMatch(in line: NSString) -> NSTextCheckingResult? {
        Self.listPrefix.firstMatch(in: line as String, range: NSRange(location: 0, length: line.length))
    }

    private func insertListMarker(_ marker: String, numbered: Bool = false) {
        guard isEditable, !hasMarkedText() else { return }
        let text = string as NSString
        let selection = selectedRange()
        guard selection.location != NSNotFound, NSMaxRange(selection) <= text.length else { return }
        let paragraph = listParagraphRange(at: selection.location)
        var markerRange = NSRange(location: paragraph.location, length: 0)
        var marker = marker
        var number = 1
        var indent = ""
        if numbered {
            let line = text.substring(with: paragraph) as NSString
            let leadingSpace = line.range(of: "^[\\t ]*", options: .regularExpression)
            indent = line.substring(with: leadingSpace)
            markerRange.location += leadingSpace.length
            if let existing = listMatch(in: line) {
                if existing.range(at: 2).location != NSNotFound { return }
                markerRange.length = existing.range.length - leadingSpace.length
            }
            if let previousEnd = previousListLineEnd(before: paragraph.location, in: text) {
                let previousLine = text.substring(with: listParagraphRange(at: previousEnd)) as NSString
                if let previous = listMatch(in: previousLine), previous.range(at: 2).location != NSNotFound,
                   previousLine.substring(with: previous.range(at: 1)) == indent,
                   let previousNumber = Int(previousLine.substring(with: previous.range(at: 2))), previousNumber < Int.max {
                    number = previousNumber + 1
                }
            }
            marker = "\(number). "
        } else {
            let line = text.substring(with: paragraph) as NSString
            let leadingSpace = line.range(of: "^[\\t ]*", options: .regularExpression)
            indent = line.substring(with: leadingSpace)
            markerRange.location += leadingSpace.length
            if let existing = listMatch(in: line) {
                markerRange.length = existing.range.length - leadingSpace.length
            }
        }
        editList(groupUndo: true) {
            var attributes = typingAttributes
            attributes.removeValue(forKey: .attachment)
            attributes.removeValue(forKey: .backgroundColor)
            let font = attributes[.font] as? NSFont ?? .systemFont(ofSize: 15)
            attributes[.font] = NSFont.systemFont(ofSize: font.pointSize)
            attributes[.foregroundColor] = NSColor.black
            insertText(NSAttributedString(string: marker, attributes: attributes), replacementRange: markerRange)
            let newMarkerEnd = markerRange.location + marker.utf16.count
            let offset = newMarkerEnd - NSMaxRange(markerRange)
            let start = max(newMarkerEnd, selection.location + offset)
            let end = max(start, NSMaxRange(selection) + offset)
            setSelectedRange(NSRange(location: start, length: end - start))
            if numbered { renumberFollowingItems(after: newMarkerEnd, number: number, indent: indent) }
        }
    }

    private func editList(groupUndo: Bool, changes: () -> Void) {
        breakUndoCoalescing()
        let undo = groupUndo ? undoManager : nil
        undo?.beginUndoGrouping()
        changes()
        breakUndoCoalescing()
        undo?.endUndoGrouping()
    }

    private func listLineBreakLength(at index: Int, in text: NSString) -> Int {
        guard index < text.length, let scalar = UnicodeScalar(text.character(at: index)),
              scalar.value != 0x0C, CharacterSet.newlines.contains(scalar) else { return 0 }
        return scalar.value == 0x0D && index + 1 < text.length && text.character(at: index + 1) == 0x0A ? 2 : 1
    }

    private func previousListLineEnd(before start: Int, in text: NSString) -> Int? {
        guard start > 0 else { return nil }
        if start > 1 && listLineBreakLength(at: start - 2, in: text) == 2 { return start - 2 }
        return listLineBreakLength(at: start - 1, in: text) == 1 ? start - 1 : nil
    }

    private func renumberFollowingItems(after location: Int, number: Int, indent: String) {
        let text = string as NSString
        let end = NSMaxRange(listParagraphRange(at: location))
        let separatorLength = listLineBreakLength(at: end, in: text)
        guard separatorLength > 0, number < Int.max else { return }
        renumberItems(startingAt: end + separatorLength, number: number + 1, indent: indent)
    }

    private func renumberItems(startingAt location: Int, number: Int, indent: String) {
        guard let storage = textStorage else { return }
        let text = storage.string as NSString
        var lineStart = location
        var nextNumber = number
        var changes: [(range: NSRange, digits: String)] = []
        while lineStart < text.length {
            let lineRange = listParagraphRange(at: lineStart)
            guard lineRange.location == lineStart else { break }
            let line = text.substring(with: lineRange) as NSString
            guard let match = listMatch(in: line), match.range(at: 2).location != NSNotFound,
                  line.substring(with: match.range(at: 1)) == indent else { break }
            let digits = String(nextNumber)
            let numberRange = match.range(at: 2)
            if line.substring(with: numberRange) != digits {
                changes.append((NSRange(location: lineRange.location + numberRange.location, length: numberRange.length), digits))
            }
            let lineEnd = NSMaxRange(lineRange)
            let separatorLength = listLineBreakLength(at: lineEnd, in: text)
            guard separatorLength > 0, nextNumber < Int.max else { break }
            lineStart = lineEnd + separatorLength
            nextNumber += 1
        }
        guard !changes.isEmpty else { return }
        let selection = selectedRange()
        guard shouldChangeText(inRanges: changes.map { NSValue(range: $0.range) },
                               replacementStrings: changes.map(\.digits)) else { return }
        func adjustedPosition(_ position: Int) -> Int {
            var shift = 0
            for change in changes {
                guard position > change.range.location else { break }
                let newLength = change.digits.utf16.count
                if position < NSMaxRange(change.range) {
                    return change.range.location + shift + min(position - change.range.location, newLength)
                }
                shift += newLength - change.range.length
            }
            return position + shift
        }
        storage.beginEditing()
        for change in changes.reversed() {
            storage.replaceCharacters(in: change.range, with: change.digits)
        }
        storage.endEditing()
        let start = adjustedPosition(selection.location)
        setSelectedRange(NSRange(location: start, length: adjustedPosition(NSMaxRange(selection)) - start))
        didChangeText()
    }

    override func deleteBackward(_ sender: Any?) {
        deleteWithListUpdate(adjacentOffset: -1) { super.deleteBackward(sender) }
    }

    override func deleteForward(_ sender: Any?) {
        deleteWithListUpdate(adjacentOffset: 0) { super.deleteForward(sender) }
    }

    override func delete(_ sender: Any?) {
        deleteWithListUpdate { super.delete(sender) }
    }

    override func cut(_ sender: Any?) {
        deleteWithListUpdate { super.cut(sender) }
    }

    private var updatingListDeletion = false

    private func deleteWithListUpdate(adjacentOffset: Int? = nil, action: () -> Void) {
        guard isEditable, !hasMarkedText(), !updatingListDeletion else { action(); return }
        let text = string as NSString
        var range = selectedRange()
        if range.length == 0, let adjacentOffset, range.location != NSNotFound {
            let index = range.location + adjacentOffset
            if (0..<text.length).contains(index) { range = text.rangeOfComposedCharacterSequence(at: index) }
        }
        updateListAfterDeleting(range, action: action)
    }

    private func updateListAfterDeleting(_ range: NSRange, action: () -> Void) {
        let text = string as NSString
        guard range.location != NSNotFound, range.length > 0, NSMaxRange(range) <= text.length else {
            action()
            return
        }

        // Find the last affected marker and the first item that follows it.
        var affected = listParagraphRange(at: NSMaxRange(range) - 1)
        let line = text.substring(with: affected) as NSString
        guard let marker = listMatch(in: line), marker.range(at: 2).location != NSNotFound else { action(); return }
        let digits = marker.range(at: 2)
        let markerRange = NSRange(location: affected.location + digits.location, length: digits.length + 1)
        let end = NSMaxRange(affected)
        let separatorLength = listLineBreakLength(at: end, in: text)
        guard NSIntersectionRange(range, markerRange).length > 0, separatorLength > 0,
              end + separatorLength < text.length,
              let number = Int(line.substring(with: digits)) else { action(); return }
        let following = end + separatorLength
        let indent = line.substring(with: marker.range(at: 1))
        var firstNumber = number
        while range.location < affected.location,
              let previousEnd = previousListLineEnd(before: affected.location, in: text) {
            let previousRange = listParagraphRange(at: previousEnd)
            let previous = text.substring(with: previousRange) as NSString
            guard let match = listMatch(in: previous), match.range(at: 2).location != NSNotFound,
                  previous.substring(with: match.range(at: 1)) == indent else { break }
            let previousDigits = match.range(at: 2)
            let previousMarker = NSRange(location: previousRange.location + previousDigits.location, length: previousDigits.length + 1)
            guard NSIntersectionRange(range, previousMarker).length > 0,
                  let previousNumber = Int(previous.substring(with: previousDigits)) else { break }
            firstNumber = previousNumber
            affected = previousRange
        }

        let expectedLength = text.length - range.length
        updatingListDeletion = true
        defer { updatingListDeletion = false }
        editList(groupUndo: true) {
            action()
            let updated = string as NSString
            guard updated.length == expectedLength else { return }
            let nextStart = following - range.length
            // If part of the first marker still forms a numbered item, count it.
            if affected.location < nextStart {
                let remaining = updated.substring(with: listParagraphRange(at: affected.location)) as NSString
                if let match = listMatch(in: remaining), match.range(at: 2).location != NSNotFound {
                    guard firstNumber < Int.max else { return }
                    firstNumber += 1
                }
            }
            renumberItems(startingAt: nextStart, number: firstNumber, indent: indent)
        }
    }
    override func insertNewline(_ sender: Any?) {
        guard isEditable, !hasMarkedText() else { super.insertNewline(sender); return }
        let text = string as NSString
        let selection = selectedRange()
        guard selection.location != NSNotFound, NSMaxRange(selection) <= text.length else { return }
        let paragraphRange = listParagraphRange(at: selection.location)
        let start = paragraphRange.location, contentsEnd = NSMaxRange(paragraphRange)
        let paragraph = text.substring(with: paragraphRange) as NSString
        guard let match = listMatch(in: paragraph),
              selection.location >= start + match.range.length,
              NSMaxRange(selection) <= contentsEnd else { super.insertNewline(sender); return }
        let content = paragraph.substring(from: match.range.length)
        let isEmptyItem = content.trimmingCharacters(in: .whitespaces).isEmpty
        var nextPrefix = paragraph.substring(with: match.range)
        let numberRange = match.range(at: 2)
        var nextNumber: Int?
        if numberRange.location != NSNotFound && !isEmptyItem {
            guard let number = Int(paragraph.substring(with: numberRange)), number < Int.max else {
                super.insertNewline(sender)
                return
            }
            nextNumber = number + 1
            nextPrefix = (nextPrefix as NSString).replacingCharacters(in: numberRange, with: String(number + 1))
        }
        if isEmptyItem {
            // An empty item ends the list without leaving a marker behind.
            updateListAfterDeleting(paragraphRange) {
                editList(groupUndo: false) { insertText("", replacementRange: paragraphRange) }
            }
            return
        }
        editList(groupUndo: nextNumber != nil) {
            insertText("\n" + nextPrefix, replacementRange: selection)
            if let nextNumber {
                renumberFollowingItems(after: selectedRange().location, number: nextNumber,
                                       indent: paragraph.substring(with: match.range(at: 1)))
            }
        }
    }
    var prepareEmptyColumn: (() -> Bool)?
    var resizeOrigin: NSRect?
    var resizePreview: NSRect?
    var resizeOriginalImage: NSImage?
    func selectedImage() -> NSImage? {
        let range = selectedRange()
        guard range.length == 1, range.location < (textStorage?.length ?? 0),
              let attachment = textStorage?.attribute(.attachment, at: range.location, effectiveRange: nil) as? NSTextAttachment else { return nil }
        if let image = (attachment.attachmentCell as? NSTextAttachmentCell)?.image { return image }
        if let data = attachment.fileWrapper?.regularFileContents { return NSImage(data: data) }
        return nil
    }
    @discardableResult func resizeSelectedImage(to width: CGFloat) -> Bool {
        guard width.isFinite, (20...2000).contains(width), let original = selectedImage(), original.size.width > 0 else { return false }
        let range = selectedRange()
        let image = original.copy() as! NSImage
        image.size = NSSize(width: width, height: original.size.height * width / original.size.width)
        // Persist the logical size in the image representations as well as its cell.
        for rep in image.representations { rep.size = image.size }
        guard let data = image.tiffRepresentation else { return false }
        let wrapper = FileWrapper(regularFileWithContents: data); wrapper.preferredFilename = "image-\(UUID().uuidString).tiff"
        let replacement = NSTextAttachment(fileWrapper: wrapper)
        replacement.attachmentCell = NSTextAttachmentCell(imageCell: image)
        let content = NSMutableAttributedString(attributedString: textStorage!.attributedSubstring(from: range))
        content.addAttribute(.attachment, value: replacement, range: NSRange(location: 0, length: 1))
        insertText(content, replacementRange: range)
        setSelectedRange(range)
        layoutManager?.invalidateLayout(forCharacterRange: range, actualCharacterRange: nil)
        needsDisplay = true
        return true
    }
    func selectedImageRect() -> NSRect? {
        guard let image = selectedImage(), let manager = layoutManager, let container = textContainer else { return nil }
        manager.ensureLayout(for: container)
        let glyphs = manager.glyphRange(forCharacterRange: selectedRange(), actualCharacterRange: nil)
        let glyphRect = manager.boundingRect(forGlyphRange: glyphs, in: container).offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
        return NSRect(origin: glyphRect.origin, size: image.size)
    }
    func resizeHandle(_ rect: NSRect) -> NSRect {
        NSRect(x: rect.maxX - 5, y: rect.maxY - 5, width: 10, height: 10)
    }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let rect = selectedImageRect() else { return }
        NSColor.systemGray.withAlphaComponent(0.55).setStroke()
        let outline = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 3, yRadius: 3)
        outline.lineWidth = 1; outline.stroke()
        let handle = NSBezierPath(ovalIn: resizeHandle(rect))
        NSColor.white.setFill(); handle.fill()
        NSColor.systemGray.setStroke(); handle.lineWidth = 1; handle.stroke()
    }
    func updateLiveImage(_ image: NSImage) {
        let range = selectedRange()
        guard range.length == 1, let storage = textStorage,
              let attachment = storage.attribute(.attachment, at: range.location, effectiveRange: nil) as? NSTextAttachment else { return }
        attachment.attachmentCell = NSTextAttachmentCell(imageCell: image)
        layoutManager?.invalidateLayout(forCharacterRange: range, actualCharacterRange: nil)
        layoutManager?.invalidateDisplay(forCharacterRange: range)
        if let container = textContainer { layoutManager?.ensureLayout(for: container) }
        needsDisplay = true
    }
    override func mouseDragged(with event: NSEvent) {
        guard let originalRect = resizeOrigin, let original = resizeOriginalImage else { super.mouseDragged(with: event); return }
        let point = convert(event.locationInWindow, from: nil)
        let available = max(40, bounds.width - textContainerInset.width * 2 - 10)
        let width = min(available, max(40, point.x - originalRect.minX))
        let image = original.copy() as! NSImage
        image.size = NSSize(width: width, height: original.size.height * width / max(1, original.size.width))
        updateLiveImage(image)
        resizePreview = NSRect(origin: originalRect.origin, size: image.size)
    }
    override func mouseUp(with event: NSEvent) {
        if resizeOrigin != nil {
            if let original = resizeOriginalImage { updateLiveImage(original) }
            if let preview = resizePreview { resizeSelectedImage(to: preview.width) }
            resizeOrigin = nil; resizePreview = nil; resizeOriginalImage = nil; needsDisplay = true
            return
        }
        super.mouseUp(with: event)
    }

    @discardableResult func insertImage(_ image: NSImage) -> Bool {
        guard image.isValid, image.size.width > 0, image.size.height > 0 else { return false }
        let copy = image.copy() as! NSImage
        let width = min(360, max(60, bounds.width - 32))
        if copy.size.width > width { copy.size = NSSize(width: width, height: copy.size.height * width / copy.size.width) }
        guard let data = copy.tiffRepresentation else { return false }
        let wrapper = FileWrapper(regularFileWithContents: data); wrapper.preferredFilename = "image-\(UUID().uuidString).tiff"
        let attachment = NSTextAttachment(fileWrapper: wrapper); attachment.attachmentCell = NSTextAttachmentCell(imageCell: copy)
        var attributes = typingAttributes
        attributes.removeValue(forKey: .attachment)
        attributes[.font] = NSFont.systemFont(ofSize: 15)
        let content = NSMutableAttributedString(string: "", attributes: attributes)
        let insertion = selectedRange().location
        if insertion > 0 && (string as NSString).substring(with: NSRange(location: insertion - 1, length: 1)) != "\n" {
            content.append(NSAttributedString(string: "\n", attributes: attributes))
        }
        content.append(NSAttributedString(attachment: attachment))
        content.append(NSAttributedString(string: "\n", attributes: attributes))
        insertText(content, replacementRange: selectedRange())
        typingAttributes = attributes
        return true
    }
    static let imageDragTypes: [NSPasteboard.PasteboardType] =
        [.fileURL, .png, .tiff] + NSImage.imageTypes.map { NSPasteboard.PasteboardType($0) }
    private var imageDragCache: (name: NSPasteboard.Name, changeCount: Int, images: [NSImage])?

    static func images(from items: [NSPasteboardItem]) -> [NSImage] {
        items.compactMap { item in
            // Prefer the original local file when the drag also includes a preview.
            if let value = item.string(forType: .fileURL), let url = URL(string: value), url.isFileURL,
               let image = NSImage(contentsOf: url), image.isValid { return image }
            for type in imageDragTypes where type != .fileURL {
                if let data = item.data(forType: type), let image = NSImage(data: data), image.isValid { return image }
            }
            return nil
        }
    }
    func droppedImages(_ sender: NSDraggingInfo) -> [NSImage] {
        let board = sender.draggingPasteboard
        if let cache = imageDragCache, cache.name == board.name, cache.changeCount == board.changeCount { return cache.images }
        let images = Self.images(from: board.pasteboardItems ?? [])
        imageDragCache = (board.name, board.changeCount, images)
        return images
    }
    private func acceptsImageDrop(_ sender: NSDraggingInfo) -> Bool {
        isEditable && sender.draggingSourceOperationMask.contains(.copy) && !droppedImages(sender).isEmpty
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        if acceptsImageDrop(sender) { return .copy }
        return super.draggingEntered(sender)
    }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        if acceptsImageDrop(sender) { return .copy }
        return super.draggingUpdated(sender)
    }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if acceptsImageDrop(sender) { return true }
        return super.prepareForDragOperation(sender)
    }
    override func draggingExited(_ sender: NSDraggingInfo?) {
        imageDragCache = nil
        super.draggingExited(sender)
    }
    override func concludeDragOperation(_ sender: NSDraggingInfo?) {
        imageDragCache = nil
        super.concludeDragOperation(sender)
    }
    @discardableResult func insertDroppedImages(_ images: [NSImage], at point: NSPoint) -> Bool {
        guard isEditable, !images.isEmpty else { return false }
        breakUndoCoalescing()
        let undo = undoManager
        undo?.beginUndoGrouping()
        defer { undo?.endUndoGrouping(); breakUndoCoalescing() }
        // An unused second column needs its own insertion position before dropping.
        if prepareEmptyColumn?() != true {
            let index = min(characterIndexForInsertion(at: point), textStorage?.length ?? 0)
            setSelectedRange(NSRange(location: index, length: 0))
        }
        window?.makeFirstResponder(self)
        var inserted = false
        for image in images { if insertImage(image) { inserted = true } }
        return inserted
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard acceptsImageDrop(sender) else { return super.performDragOperation(sender) }
        let images = droppedImages(sender)
        defer { imageDragCache = nil }
        return insertDroppedImages(images, at: convert(sender.draggingLocation, from: nil))
    }

    func attachmentRange(at point: NSPoint) -> NSRange? {
        guard let manager = layoutManager, let container = textContainer,
              let storage = textStorage, storage.length > 0 else { return nil }
        manager.ensureLayout(for: container)
        let local = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        let glyph = manager.glyphIndex(for: local, in: container)
        guard glyph < manager.numberOfGlyphs else { return nil }
        let character = manager.characterIndexForGlyph(at: glyph)
        guard character < storage.length,
              storage.attribute(.attachment, at: character, effectiveRange: nil) != nil,
              manager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container).contains(local) else { return nil }
        return NSRange(location: character, length: 1)
    }
    override func mouseDown(with event: NSEvent) {
        if prepareEmptyColumn?() == true { return }
        let point = convert(event.locationInWindow, from: nil)
        if let rect = selectedImageRect(), resizeHandle(rect).insetBy(dx: -4, dy: -4).contains(point) {
            resizeOrigin = rect; resizePreview = rect; resizeOriginalImage = selectedImage()?.copy() as? NSImage
            return
        }
        needsDisplay = true
        if let range = attachmentRange(at: convert(event.locationInWindow, from: nil)) {
            window?.makeFirstResponder(self)
            setSelectedRange(range)
            return
        }
        super.mouseDown(with: event)
    }
}

func actionButton(_ title: String, _ target: AnyObject, _ action: Selector) -> NSButton {
    let b = NSButton(title: title, target: target, action: action)
    b.bezelStyle = .rounded
    return b
}
func vertical(_ views: [NSView], in parent: NSView) {
    let stack = NSStackView(views: views)
    stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 14
    stack.translatesAutoresizingMaskIntoConstraints = false
    parent.addSubview(stack)
    NSLayoutConstraint.activate([
        stack.leadingAnchor.constraint(equalTo: parent.leadingAnchor, constant: 20),
        stack.trailingAnchor.constraint(equalTo: parent.trailingAnchor, constant: -20),
        stack.topAnchor.constraint(equalTo: parent.topAnchor, constant: 16),
        stack.bottomAnchor.constraint(equalTo: parent.bottomAnchor, constant: -16)
    ])
    for view in views { view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
}
final class EditorScrollView: NSScrollView {
    override func layout() {
        super.layout()
        fitEditor()
    }
    override func tile() {
        super.tile()
        fitEditor()
    }
    func fitEditor() {
        guard let editor = documentView as? NoteTextView else { return }
        let width = contentSize.width
        if width > 0 {
            if abs(editor.frame.width - width) > 0.5 {
                editor.setFrameSize(NSSize(width: width, height: max(contentSize.height, editor.frame.height)))
            }
            editor.textContainer?.containerSize = NSSize(width: max(1, width - editor.textContainerInset.width * 2), height: CGFloat.greatestFiniteMagnitude)
        }
    }
}
final class PinButton: NSButton {
    override func draw(_ dirtyRect: NSRect) {
        let color: NSColor = state == .on ? .systemGreen : .systemGray
        let icon = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            NSImage(systemSymbolName: "pin.fill", accessibilityDescription: nil)?.draw(in: rect)
            color.setFill()
            rect.fill(using: .sourceAtop)
            return true
        }
        icon.draw(in: NSRect(x: (bounds.width - 18) / 2, y: (bounds.height - 18) / 2, width: 18, height: 18))
    }
}
enum NoteListEntry {
    case heading(String)
    case note(Note)
}
final class NoteListRow: NSTableRowView {
    override var isEmphasized: Bool { get { false } set {} }
    override func drawSelection(in dirtyRect: NSRect) {
        NSColor(calibratedWhite: 0.87, alpha: 1).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 10, dy: 4), xRadius: 10, yRadius: 10).fill()
    }
}
final class NoteWindow: NSWindowController, NSWindowDelegate, NSTextViewDelegate, NSTableViewDataSource, NSTableViewDelegate, NSToolbarDelegate {
    var id: UUID
    let table = NSTableView()
    let sidebar = NSView()
    var reloading = false
    var entries: [NoteListEntry] = []
    let countLabel = NSTextField(labelWithString: "")
    let formatControl = NSSegmentedControl()
    var displayedFontSize = 15
    let editor = NoteTextView()
    let pin = PinButton()
    let status = NSTextField(labelWithString: "自动保存")
    init(note: Note) {
        id = note.id
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 600), styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        super.init(window: w)
        w.title = note.title; w.delegate = self; w.isReleasedWhenClosed = false
        w.minSize = NSSize(width: 470, height: 300)
        w.center(); w.setFrameAutosaveName("DesktopNotesUnified")
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.toolbarStyle = .unified
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let paper = NSColor.white
        w.backgroundColor = paper
        editor.isRichText = true; editor.importsGraphics = true; editor.allowsUndo = true
        editor.usesRolloverButtonForSelection = false
        editor.allowsImageEditing = false
        editor.isVerticallyResizable = true; editor.isHorizontallyResizable = false
        editor.autoresizingMask = [.width]; editor.textContainer?.widthTracksTextView = true
        editor.textContainerInset = NSSize(width: 12, height: 16)
        editor.backgroundColor = paper; editor.textColor = .black
        editor.registerForDraggedTypes(NoteTextView.imageDragTypes)
        editor.font = .systemFont(ofSize: 15)
        let style = NSMutableParagraphStyle(); style.paragraphSpacing = 6; style.lineSpacing = 2
        editor.defaultParagraphStyle = style
        editor.typingAttributes = [.font: NSFont.systemFont(ofSize: 15), .foregroundColor: NSColor.black, .paragraphStyle: style]
        if let rich = NSAttributedString(rtfd: note.richText, documentAttributes: nil) { editor.textStorage?.setAttributedString(rich) }
        editor.delegate = self
        let scroll = EditorScrollView(); scroll.hasVerticalScroller = true; scroll.drawsBackground = false
        scroll.documentView = editor
        editor.frame = NSRect(x: 0, y: 0, width: 440, height: 380)
        editor.minSize = NSSize(width: 0, height: 380); editor.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        pin.setButtonType(.toggle); pin.bezelStyle = .inline
        pin.image = NSImage(systemSymbolName: "pin.fill", accessibilityDescription: "置顶")
        pin.imagePosition = .imageOnly
        pin.setAccessibilityLabel("置顶")
        pin.state = UserDefaults.standard.bool(forKey: "windowPinned") ? .on : .off; pin.target = self; pin.action = #selector(togglePin)
        pin.contentTintColor = pin.state == .on ? .systemGreen : .systemGray
        pin.toolTip = pin.state == .on ? "取消置顶" : "置顶"
        let toolbar = NSToolbar(identifier: "NotesToolbar")
        toolbar.delegate = self; toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        w.toolbar = toolbar
        status.font = .systemFont(ofSize: 12); status.textColor = .tertiaryLabelColor
        status.alignment = .center
        status.stringValue = Self.dateText(note.modified)
        let detail = NSView()
        detail.setContentHuggingPriority(.defaultLow, for: .horizontal)
        vertical([status, scroll], in: detail)
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("note")); column.title = "便签"
        table.addTableColumn(column); table.headerView = nil; table.rowHeight = 70
        table.dataSource = self; table.delegate = self; table.allowsEmptySelection = false
        table.style = .plain; table.backgroundColor = .white
        table.intercellSpacing = .zero
        table.focusRingType = .none
        let listScroll = NSScrollView(); listScroll.documentView = table; listScroll.hasVerticalScroller = true
        listScroll.drawsBackground = true; listScroll.backgroundColor = .white
        listScroll.translatesAutoresizingMaskIntoConstraints = false
        sidebar.addSubview(listScroll)
        sidebar.wantsLayer = true; sidebar.layer?.backgroundColor = NSColor.white.cgColor
        let divider = NSBox(); divider.boxType = .separator; divider.translatesAutoresizingMaskIntoConstraints = false
        sidebar.addSubview(divider)
        NSLayoutConstraint.activate([
            listScroll.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor),
            listScroll.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -1),
            listScroll.topAnchor.constraint(equalTo: sidebar.topAnchor),
            listScroll.bottomAnchor.constraint(equalTo: sidebar.bottomAnchor),
            divider.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            divider.topAnchor.constraint(equalTo: sidebar.topAnchor),
            divider.bottomAnchor.constraint(equalTo: sidebar.bottomAnchor),
            divider.widthAnchor.constraint(equalToConstant: 1)
        ])
        sidebar.widthAnchor.constraint(equalToConstant: 250).isActive = true
        let body = NSStackView(views: [sidebar, detail]); body.orientation = .horizontal; body.distribution = .fill; body.alignment = .top; body.spacing = 0
        body.translatesAutoresizingMaskIntoConstraints = false
        w.contentView!.addSubview(body)
        NSLayoutConstraint.activate([
            body.leadingAnchor.constraint(equalTo: w.contentView!.leadingAnchor),
            body.trailingAnchor.constraint(equalTo: w.contentView!.trailingAnchor),
            body.topAnchor.constraint(equalTo: w.contentView!.topAnchor),
            body.bottomAnchor.constraint(equalTo: w.contentView!.bottomAnchor),
            sidebar.heightAnchor.constraint(equalTo: body.heightAnchor),
            detail.heightAnchor.constraint(equalTo: body.heightAnchor)
        ])
        sidebar.isHidden = UserDefaults.standard.bool(forKey: "sidebarCollapsed")
        reloadList()
        DispatchQueue.main.async { [weak scroll] in scroll?.fitEditor() }
        w.level = pin.state == .on ? .floating : .normal
    }
    static func dateText(_ date: Date) -> String {
        let format = DateFormatter(); format.locale = Locale(identifier: "zh_CN"); format.dateFormat = "yyyy年M月d日 HH:mm"
        return format.string(from: date)
    }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { toolbarDefaultItemIdentifiers(toolbar) }
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [NSToolbarItem.Identifier("sidebar"), .space, NSToolbarItem.Identifier("heading"), .flexibleSpace, NSToolbarItem.Identifier("trash"), NSToolbarItem.Identifier("new"), NSToolbarItem.Identifier("format"), .space, NSToolbarItem.Identifier("pin")]
    }
    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: identifier)
        switch identifier.rawValue {
        case "heading":
            let title = NSTextField(labelWithString: "便签"); title.font = .systemFont(ofSize: 15, weight: .semibold)
            countLabel.font = .systemFont(ofSize: 11); countLabel.textColor = .secondaryLabelColor
            let stack = NSStackView(views: [title, countLabel]); stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 1
            item.view = stack; item.label = "便签"; item.isBordered = false
        case "format":
            let control = formatControl
            control.segmentCount = 4; control.trackingMode = .momentary
            control.target = self; control.action = #selector(formatSelected(_:))
            control.segmentStyle = .rounded
            updateFontSizeDisplay(15); control.setWidth(52, forSegment: 0); control.setToolTip("字号", forSegment: 0)
            for (i, symbol) in ["bold", "list.bullet", "list.number"].enumerated() {
                control.setImage(NSImage(systemSymbolName: symbol, accessibilityDescription: ["加粗", "圆点列表", "数字列表"][i]), forSegment: i + 1)
                control.setWidth(38, forSegment: i + 1)
                control.setToolTip(["加粗", "圆点列表", "数字列表"][i], forSegment: i + 1)
            }
            control.setAccessibilityLabel("字号与文字格式")
            item.view = control; item.label = "字号与文字格式"
        case "pin":
            pin.frame = NSRect(x: 0, y: 0, width: 32, height: 32)
            item.view = pin; item.label = "置顶"; item.isBordered = false
            pin.isBordered = false
        default:
            let symbols = ["sidebar": "sidebar.left", "new": "square.and.pencil", "trash": "trash"]
            let names = ["sidebar": "切换侧边栏", "new": "新建便签", "trash": "删除便签"]
            let actions = ["sidebar": #selector(toggleSidebar), "new": #selector(newNote), "trash": #selector(deleteSelected)]
            let button = NSButton(image: NSImage(systemSymbolName: symbols[identifier.rawValue]!, accessibilityDescription: names[identifier.rawValue])!, target: self, action: actions[identifier.rawValue])
            button.bezelStyle = .circular; button.isBordered = true
            button.setAccessibilityLabel(names[identifier.rawValue]!); button.toolTip = names[identifier.rawValue]
            button.frame = NSRect(x: 0, y: 0, width: 34, height: 34)
            item.view = button; item.label = names[identifier.rawValue]!
        }
        return item
    }
    @objc func formatSelected(_ control: NSSegmentedControl) {
        switch control.selectedSegment {
        case 0:
            let menu = NSMenu(title: "字号")
            for size in [12, 13, 14, 15, 16, 17, 18, 20, 24, 28, 32] {
                let item = menu.addItem(withTitle: String(size), action: #selector(changeFontSize(_:)), keyEquivalent: "")
                item.target = self
                item.state = displayedFontSize == size ? .on : .off
            }
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: 0), in: control)
        case 1: boldText()
        case 2: bulletList()
        case 3: numberedList()
        default: break
        }
    }
    func numberOfRows(in tableView: NSTableView) -> Int { entries.count }
    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        if case .note = entries[row] { return true }; return false
    }
    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        if case .heading = entries[row] { return 46 }; return 72
    }
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { NoteListRow() }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = NSView()
        switch entries[row] {
        case .heading(let name):
            let label = NSTextField(labelWithString: name); label.font = .systemFont(ofSize: 15, weight: .bold)
            label.translatesAutoresizingMaskIntoConstraints = false; cell.addSubview(label)
            NSLayoutConstraint.activate([label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 16), label.centerYAnchor.constraint(equalTo: cell.centerYAnchor)])
        case .note(let note):
            let title = NSTextField(labelWithString: note.title); title.font = .systemFont(ofSize: 14, weight: .semibold); title.lineBreakMode = .byTruncatingTail
            let rich = NSAttributedString(rtfd: note.richText, documentAttributes: nil)
            let lines = (rich?.string ?? "").replacingOccurrences(of: "\u{FFFC}", with: "图片").split(separator: "\n")
            let preview = lines.dropFirst().first.map(String.init) ?? "无更多文本"
            let format = DateFormatter(); format.dateFormat = Calendar.current.isDateInToday(note.modified) ? "HH:mm" : "M月d日"
            let subtitle = NSTextField(labelWithString: format.string(from: note.modified) + "  " + preview)
            subtitle.font = .systemFont(ofSize: 12); subtitle.textColor = .secondaryLabelColor; subtitle.lineBreakMode = .byTruncatingTail
            let stack = NSStackView(views: [title, subtitle]); stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 3
            stack.translatesAutoresizingMaskIntoConstraints = false; cell.addSubview(stack)
            NSLayoutConstraint.activate([stack.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 34), stack.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -24), stack.centerYAnchor.constraint(equalTo: cell.centerYAnchor), title.widthAnchor.constraint(equalTo: stack.widthAnchor), subtitle.widthAnchor.constraint(equalTo: stack.widthAnchor)])
        }
        return cell
    }
    func reloadList() {
        reloading = true
        entries = []
        let calendar = Calendar.current
        let today = Store.shared.notes.filter { calendar.isDateInToday($0.modified) }
        let earlier = Store.shared.notes.filter { !calendar.isDateInToday($0.modified) }
        if !today.isEmpty { entries.append(.heading("今天")); entries += today.map { .note($0) } }
        if !earlier.isEmpty { entries.append(.heading("更早")); entries += earlier.map { .note($0) } }
        countLabel.stringValue = "\(Store.shared.notes.count) 个便签"
        table.reloadData()
        if let row = entries.firstIndex(where: { if case .note(let note) = $0 { return note.id == id }; return false }) {
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        reloading = false
    }
    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !reloading, entries.indices.contains(table.selectedRow), case .note(let note) = entries[table.selectedRow] else { return }
        if note.id != id { persist(); load(note) }
    }
    func load(_ note: Note) {
        editor.delegate = nil
        id = note.id
        editor.undoManager?.removeAllActions()
        let rich = NSAttributedString(rtfd: note.richText, documentAttributes: nil) ?? NSAttributedString(string: "")
        editor.textStorage?.setAttributedString(rich)
        editor.typingAttributes = [.font: NSFont.systemFont(ofSize: 15), .foregroundColor: NSColor.black, .paragraphStyle: editor.defaultParagraphStyle ?? NSParagraphStyle.default]
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        editor.scrollRangeToVisible(NSRange(location: 0, length: 0))
        editor.delegate = self
        syncFontSize()
        window?.title = note.title
        status.stringValue = Self.dateText(note.modified)
        refreshPin()
        UserDefaults.standard.set(id.uuidString, forKey: "selectedNote")
        reloadList()
    }
    @objc func toggleSidebar() {
        sidebar.isHidden.toggle()
        UserDefaults.standard.set(sidebar.isHidden, forKey: "sidebarCollapsed")
    }
    @objc func newNote() {
        persist()
        let note = Note()
        Store.shared.notes.insert(note, at: 0); Store.shared.save()
        load(note); window?.makeFirstResponder(editor)
    }
    @objc func deleteSelected() {
        let alert = NSAlert(); alert.messageText = "删除这张便签？"; alert.informativeText = "文字和图片都会被删除。"
        alert.addButton(withTitle: "取消"); alert.addButton(withTitle: "删除")
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        Store.shared.notes.removeAll { $0.id == id }
        if Store.shared.notes.isEmpty { Store.shared.notes.append(Note()) }
        Store.shared.save(); load(Store.shared.notes[0])
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc func changeFontSize(_ sender: NSMenuItem) {
        guard let size = Double(sender.title) else { return }
        window?.makeFirstResponder(editor)
        let range = editor.selectedRange()
        let manager = NSFontManager.shared
        if range.length > 0, let storage = editor.textStorage {
            let before = storage.attributedSubstring(from: range)
            let after = NSMutableAttributedString(attributedString: before)
            before.enumerateAttribute(.font, in: NSRange(location: 0, length: before.length)) { value, span, _ in
                after.addAttribute(.font, value: manager.convert(value as? NSFont ?? .systemFont(ofSize: 15), toSize: size), range: span)
            }
            replaceFormatting(after, range: range)
        }
        let current = editor.typingAttributes[.font] as? NSFont ?? .systemFont(ofSize: 15)
        editor.typingAttributes[.font] = manager.convert(current, toSize: size)
        syncFontSize()
        persist()
    }
    func updateFontSizeDisplay(_ size: Int) {
        displayedFontSize = size
        guard formatControl.segmentCount > 0 else { return }
        let icon = NSImage(size: NSSize(width: 44, height: 20), flipped: false) { _ in
            (String(size) as NSString).draw(at: NSPoint(x: 1, y: 1), withAttributes: [.font: NSFont.systemFont(ofSize: 14, weight: .medium), .foregroundColor: NSColor.black])
            NSImage(systemSymbolName: "chevron.up.chevron.down", accessibilityDescription: nil)?.draw(in: NSRect(x: 30, y: 4, width: 8, height: 12))
            return true
        }
        icon.isTemplate = true; icon.accessibilityDescription = "字号 \(size)"
        formatControl.setLabel("", forSegment: 0); formatControl.setImage(icon, forSegment: 0)
    }
    func syncFontSize() {
        let range = editor.selectedRange()
        let font = (range.location < (editor.textStorage?.length ?? 0)
            ? editor.textStorage?.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont
            : editor.typingAttributes[.font] as? NSFont) ?? .systemFont(ofSize: 15)
        let title = String(Int(font.pointSize.rounded()))
        updateFontSizeDisplay(Int(title) ?? 15)
    }
    @objc func boldText() {
        window?.makeFirstResponder(editor)
        let selection = editor.selectedRange()
        let manager = NSFontManager.shared
        let current = (selection.location < (editor.textStorage?.length ?? 0)
            ? editor.textStorage?.attribute(.font, at: selection.location, effectiveRange: nil) as? NSFont
            : editor.typingAttributes[.font] as? NSFont) ?? .systemFont(ofSize: 15)
        let remove = manager.traits(of: current).contains(.boldFontMask)
        if selection.length > 0, let storage = editor.textStorage {
            let before = storage.attributedSubstring(from: selection)
            let after = NSMutableAttributedString(attributedString: before)
            before.enumerateAttribute(.font, in: NSRange(location: 0, length: before.length)) { value, range, _ in
                let font = value as? NSFont ?? .systemFont(ofSize: 15)
                after.addAttribute(.font, value: remove ? manager.convert(font, toNotHaveTrait: .boldFontMask) : manager.convert(font, toHaveTrait: .boldFontMask), range: range)
            }
            replaceFormatting(after, range: selection)
        } else {
            editor.typingAttributes[.font] = remove ? manager.convert(current, toNotHaveTrait: .boldFontMask) : manager.convert(current, toHaveTrait: .boldFontMask)
        }
        persist()
    }
    func replaceFormatting(_ content: NSAttributedString, range: NSRange) {
        guard let storage = editor.textStorage else { return }
        let before = storage.attributedSubstring(from: range)
        editor.undoManager?.registerUndo(withTarget: self) { target in target.replaceFormatting(before, range: range) }
        storage.replaceCharacters(in: range, with: content)
        editor.setSelectedRange(range); editor.didChangeText()
    }
    @objc func bulletList() { window?.makeFirstResponder(editor); editor.insertBullet(); persist() }
    @objc func numberedList() { window?.makeFirstResponder(editor); editor.insertNumberedItem(); persist() }
    @objc func togglePin() {
        UserDefaults.standard.set(pin.state == .on, forKey: "windowPinned")
        refreshPin()
    }
    func refreshPin() {
        pin.needsDisplay = true
        window?.level = pin.state == .on ? .floating : .normal
        pin.contentTintColor = pin.state == .on ? .systemGreen : .systemGray
        pin.toolTip = pin.state == .on ? "取消置顶" : "置顶"
    }
    func textViewDidChangeSelection(_ notification: Notification) {
        syncFontSize()
        editor.selectedTextAttributes = editor.selectedImage() != nil
            ? [.backgroundColor: NSColor.clear]
            : [.backgroundColor: NSColor.selectedTextBackgroundColor, .foregroundColor: NSColor.selectedTextColor]
        editor.needsDisplay = true
    }
    func textDidChange(_ notification: Notification) { persist() }
    func persist() {
        guard let i = Store.shared.notes.firstIndex(where: { $0.id == id }) else { return }
        Store.shared.notes[i].richText = editor.rtfd(from: NSRange(location: 0, length: editor.textStorage?.length ?? 0)) ?? Data()
        let text = editor.string.replacingOccurrences(of: "\u{FFFC}", with: "").split(separator: "\n").first.map(String.init) ?? ""
        Store.shared.notes[i].title = text.isEmpty ? "新便签" : String(text.prefix(40))
        Store.shared.notes[i].modified = Date()
        window?.title = Store.shared.notes[i].title
        Store.shared.save(); App.shared.reload()
    }
    func windowWillClose(_ notification: Notification) { persist() }
}
final class App: NSObject, NSApplicationDelegate {
    static let shared = App()
    var controller: NoteWindow!
    var statusItem: NSStatusItem!
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.appearance = NSAppearance(named: .aqua)
        let menu = NSMenu(); let appItem = NSMenuItem(); menu.addItem(appItem)
        let appMenu = NSMenu(); appItem.submenu = appMenu
        appMenu.addItem(withTitle: "显示便签", action: #selector(showLibrary), keyEquivalent: "").target = self
        appMenu.addItem(withTitle: "退出便签", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let editItem = NSMenuItem(); menu.addItem(editItem); let edit = NSMenu(title: "编辑"); editItem.submenu = edit
        for (title, action, key) in [("撤销", "undo:", "z"), ("剪切", "cut:", "x"), ("复制", "copy:", "c"), ("粘贴", "paste:", "v"), ("全选", "selectAll:", "a")] {
            edit.addItem(withTitle: title, action: Selector(action), keyEquivalent: key)
        }
        let bold = edit.addItem(withTitle: "加粗", action: #selector(toggleBold), keyEquivalent: "b")
        bold.keyEquivalentModifierMask = [.command]
        bold.target = self
        NSApp.mainMenu = menu
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "square.and.pencil", accessibilityDescription: "便签")
        statusItem.button?.image?.isTemplate = true
        statusItem.button?.toolTip = "便签"
        statusItem.button?.setAccessibilityLabel("便签菜单")
        let statusMenu = NSMenu()
        statusMenu.addItem(withTitle: "显示便签", action: #selector(showLibrary), keyEquivalent: "").target = self
        statusMenu.addItem(withTitle: "隐藏窗口", action: #selector(hideWindow), keyEquivalent: "").target = self
        statusMenu.addItem(.separator())
        statusMenu.addItem(withTitle: "退出便签", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        statusItem.menu = statusMenu
        migrateTypography()
        if Store.shared.notes.isEmpty { Store.shared.notes.append(Note()); Store.shared.save() }
        let selected = UserDefaults.standard.string(forKey: "selectedNote")
        let note = Store.shared.notes.first(where: { $0.id.uuidString == selected }) ?? Store.shared.notes[0]
        controller = NoteWindow(note: note)
        showLibrary(); NSApp.activate(ignoringOtherApps: true)
    }
    func migrateTypography() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: "compactTypographyV1") else { return }
        // One-time migration of the old default, retaining bold, images and custom sizes.
        for index in Store.shared.notes.indices {
            guard let saved = NSAttributedString(rtfd: Store.shared.notes[index].richText, documentAttributes: nil) else { continue }
            let text = NSMutableAttributedString(attributedString: saved)
            saved.enumerateAttributes(in: NSRange(location: 0, length: saved.length)) { attributes, range, _ in
                let style = (attributes[.paragraphStyle] as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle ?? NSMutableParagraphStyle()
                style.lineSpacing = 2; style.paragraphSpacing = 6
                text.addAttribute(.paragraphStyle, value: style, range: range)
                if let font = attributes[.font] as? NSFont, abs(font.pointSize - 17) < 0.1 {
                    text.addAttribute(.font, value: NSFontManager.shared.convert(font, toSize: 15), range: range)
                }
            }
            if let data = text.rtfd(from: NSRange(location: 0, length: text.length), documentAttributes: [:]) {
                Store.shared.notes[index].richText = data
            }
        }
        do { try Store.shared.write(); defaults.set(true, forKey: "compactTypographyV1") }
        catch { let alert = NSAlert(); alert.messageText = "无法保存排版调整"; alert.informativeText = error.localizedDescription; alert.runModal() }
    }
    @objc func toggleBold() { controller?.boldText() }
    func reload() { controller?.reloadList() }
    @objc func showLibrary() {
        controller.showWindow(nil)
        if controller.window?.isMiniaturized == true { controller.window?.deminiaturize(nil) }
        controller.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    @objc func hideWindow() { controller.persist(); controller.window?.orderOut(nil) }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { showLibrary(); return true }
    func applicationWillTerminate(_ notification: Notification) { controller?.persist() }
}
let app = NSApplication.shared
app.delegate = App.shared
app.run()
