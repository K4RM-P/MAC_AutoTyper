// Prints the CGWindowID of the largest on-screen window of the app whose name contains the argument
// (optionally with an exact window title), for `screencapture -l`.
import CoreGraphics
import Foundation

let owner = CommandLine.arguments.dropFirst().first ?? "Typer"
let title = CommandLine.arguments.dropFirst(2).first
let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
var best: (id: Int, area: Double)?
for w in list where (w[kCGWindowOwnerName as String] as? String)?.contains(owner) == true && (w[kCGWindowLayer as String] as? Int) == 0 {
    if let title, (w[kCGWindowName as String] as? String) != title { continue }
    let b = w[kCGWindowBounds as String] as? [String: Double] ?? [:]
    let area = (b["Width"] ?? 0) * (b["Height"] ?? 0)
    if let id = w[kCGWindowNumber as String] as? Int, area > (best?.area ?? 0) { best = (id, area) }
}
if let best { print(best.id) }
