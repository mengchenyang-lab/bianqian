import Foundation
let application = URL(fileURLWithPath: "/Applications/便签.app")
let alias = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop/便签")
if FileManager.default.fileExists(atPath: alias.path) {
    let resolved = try URL(resolvingAliasFileAt: alias, options: [])
    guard resolved.path == application.path else { fatalError("桌面存在同名文件，未覆盖") }
} else {
    let data = try application.bookmarkData(options: .suitableForBookmarkFile, includingResourceValuesForKeys: nil, relativeTo: nil)
    try URL.writeBookmarkData(data, to: alias)
}
