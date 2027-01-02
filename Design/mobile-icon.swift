// Keep mobile and Mac artwork in a single source. Run from repository root.
import Foundation
let generator = Process()
generator.executableURL = URL(fileURLWithPath:"/usr/bin/xcrun")
generator.arguments = ["swift", "Design/art.swift", "--mobile"]
try generator.run()
generator.waitUntilExit()
exit(generator.terminationStatus)
