import Foundation

@main struct EngineCheck {
    static func main() throws {
        let args = CommandLine.arguments
        guard args.count == 3 else { throw SlideError("Usage: check SOURCE DESTINATION") }
        let slide = try Slide(URL(fileURLWithPath: args[1]))
        try exportTIFF(slide, z: 0, to: URL(fileURLWithPath: args[2]))
    }
}
