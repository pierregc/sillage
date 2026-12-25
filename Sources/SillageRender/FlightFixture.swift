import Foundation

/// A fixture of a flight's frames over the engines' small take: a few frames Metal draws on the
/// Mac as references and the CUDA engine draws on Linux against them. `Tests/Fixtures/<name>`
/// holds each, its `recipe.json` listing the frames: `sombrero` the Sombrero film's look and
/// inside options (#513), `galaxy-inside` the inside of a galaxy of #578, its young stars'
/// groups, a real field's bright stars and a globular cluster up close (#592), `dust-volume` the
/// dust ordered along the view, its clouds and its bubbles (#586).
public struct FlightFixture: Decodable, Sendable {
    public struct Frame: Decodable, Sendable {
        public var flight: String
        public var seconds: Double
        /// Metal's frame, 8-bit RGBA rows from the top, beside the recipe.
        public var file: String
        public var what: String
        /// Another look than the recipe's, nil for the recipe's.
        public var look: String?
    }

    public var take: String
    public var look: String
    public var width: Int
    public var height: Int
    public var framesPerSecond: Int
    public var frames: [Frame]
    /// The young stars' groups its flights draw (#589), a folder beside the recipe, as
    /// `scripts/star-groups.sh` writes one beside a take; nil for none.
    public var groups: String?
    /// The dust clouds its look draws (#583), a folder beside the recipe, as
    /// `scripts/dust-clouds.sh` writes one beside a take; nil for none.
    public var clouds: String?
    /// The folder the recipe's paths are relative to.
    public var folder = URL(fileURLWithPath: "/")

    private enum CodingKeys: String, CodingKey {
        case take, look, width, height, framesPerSecond, frames, groups, clouds
    }

    /// The fixtures, by their folders' names under `Tests/Fixtures`.
    public static let names = ["sombrero", "galaxy-inside", "dust-volume"]

    /// The command that writes Metal's frames of the fixture `name`, run on the Mac from the
    /// repository.
    public static func command(_ name: String) -> String {
        "SILLAGE_WRITE_FIXTURE=\(name) ./scripts/dev.sh test --filter FlightFixtureTests"
    }

    /// The folder's name, which names the fixture.
    public var name: String { folder.lastPathComponent }
    public var command: String { Self.command(name) }

    public static func load(from folder: URL) throws -> FlightFixture {
        let data = try Data(contentsOf: folder.appendingPathComponent("recipe.json"))
        var fixture = try JSONDecoder().decode(FlightFixture.self, from: data)
        fixture.folder = folder
        return fixture
    }

    public func url(_ path: String) -> URL {
        URL(fileURLWithPath: path, relativeTo: folder).standardizedFileURL
    }

    public func look(_ frame: Frame) -> URL { url(frame.look ?? look) }

    /// The video frame whose grain a frame is drawn with.
    public func index(_ frame: Frame) -> Int { Int((frame.seconds * Double(framesPerSecond)).rounded()) }

    /// Whether Metal's frames are all there.
    public var written: Bool {
        frames.allSatisfy { FileManager.default.fileExists(atPath: url($0.file).path) }
    }

    /// The young stars' groups the recipe names, read afresh; nil when it names none.
    public func starGroups() throws -> StarGroups? { try groups.map { try StarGroups(folder: url($0)) } }

    /// The dust clouds the recipe names, read afresh; nil when it names none.
    public func dustClouds() throws -> DustClouds? { try clouds.map { try DustClouds(folder: url($0)) } }

    /// The flight `name` in a file of its own under `directory`, its dust screen's tile named by
    /// its whole path, as a flight read from anywhere needs it.
    public func flight(_ name: String, into directory: URL) throws -> URL {
        let data = try Data(contentsOf: url(name))
        guard var flight = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        if var inside = flight["inside"] as? [String: Any],
            var screen = inside["dustScreen"] as? [String: Any],
            let tile = screen["tile"] as? String
        {
            screen["tile"] = url(tile).path
            inside["dustScreen"] = screen
            flight["inside"] = inside
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let out = directory.appendingPathComponent(name)
        try JSONSerialization.data(withJSONObject: flight, options: [.sortedKeys]).write(to: out)
        return out
    }
}
