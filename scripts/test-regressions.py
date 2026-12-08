#!/usr/bin/env python3
"""Run isolated AppKit regressions without reading or writing the user's notes."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parent.parent
source = (root / 'Sources/StickyNotes/main.swift').read_text().split('final class EditorScrollView:')[0]
tests = r'''
let testApp = NSApplication.shared
func checkBullet(_ source: String, expected: String) {
    let view = NoteTextView()
    view.isRichText = true; view.allowsUndo = true
    view.string = source
    view.typingAttributes = [.font: NSFont.systemFont(ofSize: 15)]
    view.setSelectedRange(NSRange(location: (source as NSString).length, length: 0))
    view.insertBullet()
    precondition(view.string == expected, view.string.debugDescription)
    view.insertBullet()
    precondition(view.string == expected)
    view.insertNewline(nil)
    precondition(view.string == expected + "\n• ")
    let data = view.rtfd(from: NSRange(location: 0, length: view.textStorage!.length))!
    view.textStorage!.setAttributedString(NSAttributedString(rtfd: data, documentAttributes: nil)!)
    view.setSelectedRange(NSRange(location: view.textStorage!.length, length: 0))
    view.insertNewline(nil)
    precondition(!view.string.hasSuffix("• ") && !view.string.hasSuffix("· "))
}
checkBullet("方法", expected: "• 方法")
checkBullet("3. FV", expected: "• FV")
checkBullet("· 方法", expected: "• 方法")
let numbers = NoteTextView()
numbers.isRichText = true; numbers.string = "• 方法"
numbers.setSelectedRange(NSRange(location: numbers.string.utf16.count, length: 0))
numbers.insertNumberedItem()
precondition(numbers.string == "1. 方法")
numbers.insertNewline(nil)
precondition(numbers.string == "1. 方法\n2. ")
let view = NoteTextView(frame: NSRect(x: 0, y: 0, width: 640, height: 480))
view.isRichText = true; view.allowsUndo = true
let image = NSImage(size: NSSize(width: 320, height: 160), flipped: false) { rect in
    NSColor.blue.setFill(); rect.fill(); return true
}
precondition(view.insertImage(image))
view.setSelectedRange(NSRange(location: 0, length: 1))
let original = view.selectedImage()!.copy() as! NSImage
let live = original.copy() as! NSImage
live.size = NSSize(width: 180, height: 90)
view.updateLiveImage(live)
precondition(view.selectedImage()!.size == live.size)
view.updateLiveImage(original)
precondition(view.resizeSelectedImage(to: 180))
let saved = view.rtfd(from: NSRange(location: 0, length: view.textStorage!.length))!
let restored = NSAttributedString(rtfd: saved, documentAttributes: nil)!
let attachment = restored.attribute(.attachment, at: 0, effectiveRange: nil) as! NSTextAttachment
let restoredImage = (attachment.attachmentCell as! NSTextAttachmentCell).image!
precondition(abs(restoredImage.size.width - 180) < 1)
precondition(abs(restoredImage.size.height - 90) < 1)
print("PASS: list conversion/continuation/exit, live image resize and RTFD persistence")
'''
cache = root / '.build/module-cache'
cache.mkdir(parents=True, exist_ok=True)
with tempfile.TemporaryDirectory(prefix='notes-regressions-') as folder:
    script = Path(folder) / 'regressions.swift'
    script.write_text(source + tests)
    subprocess.run(['swift', '-module-cache-path', str(cache), str(script)], check=True)
