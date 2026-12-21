import Foundation
import Metal
import SillageCore
import Testing

@testable import SillageRender

/// The young stars' groups drawn (#589): a frame whose moment holds no young particle is the
/// frame without them, to the bit, and a young particle is drawn at its groups' place and as
/// tight, its light and its stars together.
@Suite("The young stars' groups, drawn")
struct StarGroupsDrawnTests {
    /// Old stars of one galaxy round the origin, drawn from 1 kpc as point stars only.
    struct Stage {
        let renderer: Renderer
        let positions: [SIMD3<Float>]
        let lengths: MTLBuffer
        let width = 160
        let height = 90

        /// `light` gives some particles a light of their own, against 1 for the others.
        init(light: [Int: Float] = [:], newborn: Bool = false) throws {
            var generator = SeededGenerator(seed: 5)
            positions = (0..<400).map { _ in
                SIMD3<Float>(generator.uniform() - 0.5, generator.uniform() - 0.5, generator.uniform() - 0.5)
                    * 0.4
            }
            var system = ParticleSystem()
            for (index, position) in positions.enumerated() {
                system.append(
                    position: position, velocity: .zero, galaxy: 0, radius: 1, population: 0.5,
                    luminosity: light[index] ?? 1, formation: newborn ? 0 : ParticleSystem.ancient,
                    component: newborn ? .dust : .star)
            }
            let scene = SceneConfig.isolatedDisk(particleCount: positions.count)
            let settings = RenderSettings(
                width: width, height: height, supersample: 2, brightness: 2e-7 * Float(positions.count),
                dustStrength: 0, starCount: 0, smoothingScale: 1, minimumKernel: 1, maximumKernel: 64,
                bloomIntensity: 0, stretch: 0, saturation: 1, spikeArms: 0, skyLevel: 0, noiseLevel: 0)
            renderer = try Renderer(particles: system, settings: settings)
            // Kernels 30 pc long: 16 columns or so at 1 kpc.
            lengths = try #require(
                renderer.device.makeBuffer(
                    bytes: [Float](repeating: 0.03, count: positions.count), length: positions.count * 4,
                    options: .storageModeShared))
            renderer.setSmoothing(lengths)
            renderer.setDiskFrames(DiskFrame.make(scene: scene, centers: [.zero], time: 0, strength: 0))
        }

        static let camera = Camera(eye: SIMD3(0, -1, 0), target: SIMD3(0, 100, 0), near: 0.001)

        /// Every particle's light in its stars.
        static func inside(
            groups: Bool, stars: Int = 128, _ change: (inout InsideSettings) -> Void = { _ in }
        ) -> InsideFrame {
            var settings = InsideSettings()
            settings.stars = stars
            settings.starFrom = 0.001
            settings.starFull = 0.002
            settings.starSize = 96
            settings.starColours = 0
            settings.starPeak = 1000
            settings.starTail = 0
            settings.starGroups = groups
            change(&settings)
            return InsideFrame(settings: settings, nearness: 0.8)
        }

        /// The light as RGB, pixel by pixel.
        func light(
            groups: Bool, stars: Int = 128, _ change: (inout InsideSettings) -> Void = { _ in }
        ) throws -> [SIMD3<Float>] {
            renderer.inside = Self.inside(groups: groups, stars: stars, change)
            _ = renderer.render(camera: Self.camera)
            #expect(renderer.insideFailure == nil)
            let file = try #require(renderer.particleTargets()?.target.first { $0.name == "light.f16" })
            let halves = file.bytes.withUnsafeBytes { Array($0.bindMemory(to: Float16.self)) }
            return stride(from: 0, to: halves.count, by: 4).map {
                SIMD3(Float(halves[$0]), Float(halves[$0 + 1]), Float(halves[$0 + 2]))
            }
        }

        /// The light's mean column, in pixels of the accumulation.
        func centre(_ light: [SIMD3<Float>]) -> Double {
            let columns = width * 2
            var (sum, weight) = (0.0, 0.0)
            for (index, pixel) in light.enumerated() {
                let w = Double(pixel.x + pixel.y + pixel.z)
                sum += w * Double(index % columns)
                weight += w
            }
            return sum / max(weight, 1e-30)
        }

        /// How far apart two frames are, against the first one's brightest pixel.
        static func apart(_ a: [SIMD3<Float>], _ b: [SIMD3<Float>]) -> Float {
            let top = a.map { $0.x + $0.y + $0.z }.max() ?? 1
            return zip(a, b).map { abs(($0 - $1).sum()) }.max().map { $0 / max(top, 1e-30) } ?? 0
        }
    }

    @Test func aBirthLightsThePointsAndTheirUnresolvedGlowGradually() throws {
        let stage = try Stage(newborn: true)
        func light(_ age: Float, _ rise: Float, _ stars: Int) throws -> Float {
            stage.renderer.time = age / Float(Physics.megayearsPerTimeUnit)
            let pixels = try stage.light(groups: false, stars: stars) {
                $0.birthMyr = rise
                $0.starField = true
            }
            return pixels.reduce(Float.zero) { $0 + $1.sum() }
        }
        for stars in [0, 64] {
            let full = try light(5, 0, stars)
            #expect(full > 0)
            #expect(try light(0, 10, stars) == 0)
            let half = try light(5, 10, stars)
            #expect(abs(half / full - 0.5) < 0.08)
            #expect(try light(10, 10, stars) == light(10, 0, stars))
            #expect(try light(5, 10, stars) == half)
        }
    }

    @Test func aMomentWithNoYoungParticleIsTheFrameWithoutGroups() throws {
        let stage = try Stage()
        let folder = StarGroupsTests.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try StarGroupsTests.write([], frame: 0, time: 0, into: folder)
        stage.renderer.groups = try StarGroups(folder: folder)
        let without = try stage.light(groups: false)
        let with = try stage.light(groups: true)
        #expect(stage.renderer.groupsFailure == nil && stage.renderer.groupsDrawn == 0)
        #expect(with == without)
        #expect(stage.renderer.starsDrawn == 400 * 128)
    }

    @Test func aYoungParticleIsDrawnAtItsGroupsPlaceItsLightAndItsStarsTogether() throws {
        let stage = try Stage()
        let folder = StarGroupsTests.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        // Every particle born now, its place 0.2 kpc to the right of it: its stars move there.
        let records = stage.positions.enumerated().map { index, position in
            StarGroupsTests.Written(anchor: position + SIMD3(0.2, 0, 0), formed: 0, particle: UInt32(index))
        }
        try StarGroupsTests.write(records, frame: 0, time: 0, into: folder)
        stage.renderer.groups = try StarGroups(folder: folder)
        let without = try stage.light(groups: false)
        let with = try stage.light(groups: true)
        #expect(stage.renderer.groupsFailure == nil && stage.renderer.groupsDrawn == 400)
        #expect(stage.renderer.starsDrawn == 400 * 128)
        // 0.2 kpc at about 1 kpc, the frame 0.55 kpc wide a kiloparsec away on each side of its
        // 160 columns: about 58.
        let moved = stage.centre(with) - stage.centre(without)
        #expect(moved > 45 && moved < 75, "moved \(moved) columns")
        // The particles' own light goes with them: drawn without stars, it moves as far, so that
        // nothing slides as a particle's light goes over to its stars.
        let glow =
            try stage.centre(stage.light(groups: true, stars: 0))
            - stage.centre(stage.light(groups: false, stars: 0))
        #expect(abs(glow - moved) < 3, "the glow moved \(glow) columns, the stars \(moved)")
        // Without the groups given, the frame says why and draws them round their particles.
        let bare = try Stage()
        _ = try bare.light(groups: true)
        #expect(bare.renderer.groupsFailure != nil)
        #expect(try bare.light(groups: false) == without)
    }

    /// Born now, a young particle's kernel is drawn `groupTight` as long, its light and the stars
    /// scattered over it as tight; as it ages it loosens back to its own.
    @Test func aYoungParticleIsDrawnTightAndLoosensAsItAges() throws {
        let stage = try Stage()
        let folder = StarGroupsTests.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let myr: Float = 4.71
        func records(age: Float) -> [StarGroupsTests.Written] {
            stage.positions.enumerated().map { index, position in
                StarGroupsTests.Written(anchor: position, formed: -age / myr, particle: UInt32(index))
            }
        }
        let apart = Stage.apart
        let held = stage.lengths.contents().bindMemory(to: Float.self, capacity: stage.positions.count)
        for stars in [0, 128] {
            for index in 0..<stage.positions.count { held[index] = 0.03 * InsideSettings().groupTight }
            let tight = try stage.light(groups: false, stars: stars)
            for index in 0..<stage.positions.count { held[index] = 0.03 }
            let own = try stage.light(groups: false, stars: stars)
            #expect(apart(tight, own) > 0.1)

            try StarGroupsTests.write(records(age: 0), frame: 0, time: 0, into: folder)
            stage.renderer.groups = try StarGroups(folder: folder)
            let born = try stage.light(groups: true, stars: stars)
            #expect(stage.renderer.groupsDrawn == 400)
            #expect(apart(born, tight) < 1e-3, "born against tight: \(apart(born, tight)), \(stars) stars")
            // The kernels the frame read were the copies': the particles' own are untouched.
            #expect(held[0] == 0.03 && held[399] == 0.03)

            try StarGroupsTests.write(records(age: 145), frame: 0, time: 0, into: folder)
            stage.renderer.groups = try StarGroups(folder: folder)
            let old = try stage.light(groups: true, stars: stars)
            #expect(apart(old, own) < 0.01, "old against own: \(apart(old, own)), \(stars) stars")
        }
    }
}
