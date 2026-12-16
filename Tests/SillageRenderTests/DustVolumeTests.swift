import Foundation
import Metal
import SillageCore
import Testing
import simd

@testable import SillageRender

@Suite("The dust's volume along the view")
struct DustVolumeTests {
    /// A wall of dust across the view with a cluster of stars a little in front of it, on the
    /// left of the frame, and one a little behind it, on the right: all three within one of the
    /// four slabs, 95 pc either side of the wall where a slab is 250 pc deep.
    private struct Wall {
        let renderer: Renderer
        let width = 160
        let height = 90
        let camera = Camera(eye: SIMD3(0, -10, 0), target: .zero, fieldOfView: 0.1, near: 0.001)
        /// The wall's view depth, in the middle of the third slab.
        static let depth: Float = 10.125
        let components: [UInt32]

        init(dust: Float = 0.0003, glow: Float = 0, _ change: (inout RenderSettings) -> Void = { _ in })
            throws
        {
            var system = ParticleSystem()
            for x in -25...25 {
                for z in -15...15 {
                    system.append(
                        position: SIMD3(Float(x) * 0.02, 0.125, Float(z) * 0.02), velocity: .zero, galaxy: 0,
                        radius: 1, population: 0.5, luminosity: 1, component: .dust)
                }
            }
            var generator = SeededGenerator(seed: 11)
            for side in [Float(-1), 1] {
                for _ in 0..<200 {
                    let spread = SIMD3<Float>(generator.uniform() - 0.5, 0, generator.uniform() - 0.5) * 0.2
                    system.append(
                        position: SIMD3(0.25 * side, 0.125 + 0.095 * side, 0) + spread, velocity: .zero,
                        galaxy: 0, radius: 1, population: 0.5, luminosity: 1, component: .star)
                }
            }
            components = system.component
            let scene = SceneConfig.isolatedDisk(particleCount: system.count)
            var settings = RenderSettings(
                width: width, height: height, supersample: 1, brightness: 2e-7 * Float(system.count),
                dustStrength: dust, starCount: 0, smoothingScale: 1, minimumKernel: 1, maximumKernel: 24,
                bloomIntensity: 0, stretch: 0, saturation: 1, spikeArms: 0, skyLevel: 0, noiseLevel: 0)
            settings.dustGlow = glow
            settings.dustGlowColour = SIMD3(1, 0, 0)
            change(&settings)
            renderer = try Renderer(particles: system, settings: settings)
            let field = try SmoothingField(device: renderer.device, particleCount: system.count)
            renderer.setSmoothing(field.buffer)
            renderer.setDiskFrames(DiskFrame.make(scene: scene, centers: [.zero], time: 0, strength: 0))
        }

        /// The light of the left half of the frame and of the right half, after a frame.
        func halves() throws -> (front: Double, behind: Double) {
            _ = renderer.render(camera: camera)
            #expect(renderer.insideFailure == nil && renderer.volumeFailure == nil)
            let file = try #require(renderer.particleTargets()?.target.first { $0.name == "light.f16" })
            let halves = file.bytes.withUnsafeBytes { Array($0.bindMemory(to: Float16.self)) }
            var (left, right) = (0.0, 0.0)
            for y in 0..<height {
                for x in 0..<width {
                    let at = (y * width + x) * 4
                    let sum = Double(Float(halves[at]) + Float(halves[at + 1]) + Float(halves[at + 2]))
                    if x < width / 2 { left += sum } else { right += sum }
                }
            }
            return (left, right)
        }

        /// The depths the volume spans for the wall's grains, as a flight's frame measures them.
        func span() throws -> [Float] {
            try #require(
                DustVolume.span(
                    camera: camera, aspectRatio: Float(width) / Float(height),
                    points: UnsafeRawPointer(renderer.positions.contents()), count: components.count,
                    components: components))
        }
    }

    @Test func aLookAsksForItAndAFlightMaySayOtherwise() throws {
        #expect(RenderLook().dustVolume == 0 && RenderLook().dustVolumeGlow == 0.3)
        let text = #"{"version": 1, "look": {"dustVolume": 96, "dustVolumeGlow": 0.5}}"#
        let settings = try LookFile.decoded(from: Data(text.utf8)).renderSettings(width: 8, height: 8)
        #expect(settings.dustVolume == 96 && settings.dustVolumeGlow == 0.5)
        #expect(DustVolume.layers(look: 96, inside: nil) == 96)
        #expect(DustVolume.layers(look: 0, inside: InsideSettings()) == 0)
        // The flight's own count, when its `inside` block names one.
        var flown = try JSONDecoder().decode(InsideSettings.self, from: Data(#"{"dustVolume": 64}"#.utf8))
        #expect(flown.fault == nil && DustVolume.layers(look: 0, inside: flown) == 64)
        flown.dustVolume = 0
        #expect(DustVolume.layers(look: 96, inside: flown) == 0)
        flown.dustVolume = 7
        #expect(flown.fault != nil)
        #expect(DustVolume.fault(layers: 128) == nil && DustVolume.fault(layers: 12.5) != nil)
        #expect(DustVolume.fault(layers: 4096) != nil)
        // A grid of four output pixels a cell, the last cell whole.
        var frame = RenderSettings(width: 3840, height: 2160)
        #expect(DustVolume.gridSize(frame) == (960, 540))
        frame = RenderSettings(width: 1081, height: 1920)
        #expect(DustVolume.gridSize(frame) == (271, 480))
        // The volume's pass, before the frame's own.
        let plan = FramePlan(
            settings: frame, camera: Camera(eye: SIMD3(0, -10, 0)), time: 0, drawnCount: 1, tracerCount: 0,
            luminosityNormalisation: 1, mapped: false, laceScale: nil, volume: true)
        #expect(plan.passes == [.volume, .starfield, .dust, .stars])
    }

    /// With the four slabs the stars a little in front of a wall of dust and those a little
    /// behind it lose the same light, half of their slab's. In the volume the first lose none
    /// and the second all the wall takes.
    @Test func whatStandsInFrontOfTheDustIsNotDimmedByIt() throws {
        let clear = try Wall(dust: 0).halves()
        let slabs = try Wall().halves()
        #expect(clear.front > 0 && abs(clear.behind / clear.front - 1) < 0.06, "\(clear)")
        #expect(slabs.front < 0.7 * clear.front && abs(slabs.behind / slabs.front - 1) < 0.08, "\(slabs)")

        // Asked for by the look, with no flight: the layers span the depths round the aim point.
        let looked = try Wall { $0.dustVolume = 128 }
        let volume = try looked.halves()
        #expect(looked.renderer.volumeDrawn && looked.renderer.volumeBytes > 0)
        #expect(abs(volume.front / clear.front - 1) < 0.02, "\(volume) against \(clear)")
        #expect(volume.behind < 0.6 * slabs.behind, "\(volume) against \(slabs)")

        // Asked for by a flight, the layers round the grains in the frame.
        let flown = try Wall()
        var settings = InsideFrame.outside.settings
        settings.dustVolume = 64
        let span = try flown.span()
        #expect(span.count == 2 && span[0] < Wall.depth && span[1] > Wall.depth && span[1] < 10.5)
        flown.renderer.inside = InsideFrame(settings: settings, nearness: 10, volume: span)
        let flight = try flown.halves()
        #expect(flown.renderer.volumeDrawn)
        #expect(abs(flight.front / clear.front - 1) < 0.02, "\(flight) against \(clear)")
        #expect(abs(flight.behind / volume.behind - 1) < 0.05, "\(flight) against \(volume)")

        // And a flight may refuse what its look asks.
        settings.dustVolume = 0
        looked.renderer.inside = InsideFrame(settings: settings, nearness: 10)
        let refused = try looked.halves()
        #expect(!looked.renderer.volumeDrawn)
        #expect(abs(refused.behind / refused.front - 1) < 0.08, "\(refused)")
    }

    /// Dust and stars mixed through the same depth, as along a lane seen edge on: each star is
    /// dimmed by the dust in front of it alone, so of the light of them all there is left
    /// (1 - e^-x) / x for a column x, a colour at a time.
    @Test func starsMixedWithTheirDustAreDimmedByWhatStandsInFront() throws {
        var system = ParticleSystem()
        var generator = SeededGenerator(seed: 23)
        func place() -> SIMD3<Float> {
            SIMD3(generator.uniform() - 0.5, 2 * generator.uniform() - 1, 0.6 * (generator.uniform() - 0.5))
        }
        for _ in 0..<60_000 {
            system.append(
                position: place(), velocity: .zero, galaxy: 0, radius: 1, population: 0.5, luminosity: 1,
                component: .dust)
        }
        for _ in 0..<6_000 {
            system.append(
                position: place(), velocity: .zero, galaxy: 0, radius: 1, population: 0.5, luminosity: 1,
                component: .star)
        }
        let camera = Camera(eye: SIMD3(0, -10, 0), target: .zero, fieldOfView: 0.1, near: 0.001)
        let (width, height) = (160, 90)
        /// The light a colour and the dust's mean column over the pixels the box covers.
        func frame(dust: Float, layers: Int) throws -> (light: SIMD3<Double>, column: Double) {
            let settings = RenderSettings(
                width: width, height: height, supersample: 1, brightness: 2e-7 * Float(system.count),
                dustStrength: dust, starCount: 0, smoothingScale: 1, minimumKernel: 1, maximumKernel: 24,
                bloomIntensity: 0, stretch: 0, saturation: 1, spikeArms: 0, skyLevel: 0, noiseLevel: 0)
            let renderer = try Renderer(particles: system, settings: settings)
            let field = try SmoothingField(device: renderer.device, particleCount: system.count)
            renderer.setSmoothing(field.buffer)
            let scene = SceneConfig.isolatedDisk(particleCount: system.count)
            renderer.setDiskFrames(DiskFrame.make(scene: scene, centers: [.zero], time: 0, strength: 0))
            if layers > 0 {
                var inside = InsideFrame.outside.settings
                inside.dustVolume = layers
                let span = try #require(
                    DustVolume.span(
                        camera: camera, aspectRatio: Float(width) / Float(height),
                        points: UnsafeRawPointer(renderer.positions.contents()), count: system.count,
                        components: system.component))
                #expect(span[0] > 8.5 && span[0] < 9.1 && span[1] > 10.9 && span[1] < 11.5, "\(span)")
                renderer.inside = InsideFrame(settings: inside, nearness: 9, volume: span)
            }
            _ = renderer.render(camera: camera)
            #expect(renderer.volumeFailure == nil && renderer.volumeDrawn == (layers > 0))
            let targets = try #require(renderer.particleTargets()?.target)
            func halves(_ name: String) throws -> [Float16] {
                let file = try #require(targets.first { $0.name == name })
                return file.bytes.withUnsafeBytes { Array($0.bindMemory(to: Float16.self)) }
            }
            let (light, laid) = try (halves("light.f16"), halves("dust.f16"))
            var sum = SIMD3<Double>.zero
            var (column, covered) = (0.0, 0)
            // The middle of the box, clear of its edges: 0.4 kpc across and 0.24 up, of 1.78 by 1.
            for y in 34..<56 {
                for x in 62..<98 {
                    let at = (y * width + x) * 4
                    sum += SIMD3(
                        Double(Float(light[at])), Double(Float(light[at + 1])), Double(Float(light[at + 2])))
                    column += Double(
                        Float(laid[at]) + Float(laid[at + 1]) + Float(laid[at + 2]) + Float(laid[at + 3]))
                    covered += 1
                }
            }
            return (sum, column / Double(covered))
        }
        let clear = try frame(dust: 0, layers: 0)
        let volume = try frame(dust: 7e-4, layers: 128)
        let slabs = try frame(dust: 7e-4, layers: 0)
        #expect(volume.column > 2 && volume.column < 8, "a column of \(volume.column)")
        #expect(abs(slabs.column / volume.column - 1) < 0.02)
        let reddening: [Double] = [1, 1.22, 1.52]
        for channel in 0..<3 {
            let x = volume.column * reddening[channel]
            let kept = volume.light[channel] / clear.light[channel]
            #expect(
                abs(kept / ((1 - exp(-x)) / x) - 1) < 0.12, "colour \(channel): \(kept) kept of a column \(x)"
            )
        }
    }

    /// Under the volume the slabs place nothing: a frame between the matter's stack and the eye's,
    /// which the slabs draw twice and dissolve, is the same bytes wherever the knots stand.
    @Test func theSlabsPlaceNothingUnderTheVolume() throws {
        let wall = try Wall()
        var settings = InsideFrame.outside.settings
        settings.dustVolume = 64
        let span = try wall.span()
        wall.renderer.inside = InsideFrame(settings: settings, nearness: 3, volume: span)
        let between = wall.renderer.render(camera: wall.camera)
        settings.slabs = [0.1, 0.6, 2]
        settings.slabsWithin = [5, 20]
        wall.renderer.inside = InsideFrame(settings: settings, nearness: 3, volume: span)
        let moved = wall.renderer.render(camera: wall.camera)
        #expect(between == moved && between.contains { $0 > 20 })
    }

    /// The dust's glow comes from the dust that dims it: under the volume a thick wall's glow
    /// stops growing with its column, and `dustVolumeGlow` at 0 lays it over everything as the
    /// slabs do.
    @Test func theGlowIsDimmedByTheDustItComesFrom() throws {
        func glow(dust: Float, _ change: @escaping (inout RenderSettings) -> Void = { _ in }) throws -> Double
        {
            let lit = try Wall(dust: dust, glow: 40, change).halves()
            let dark = try Wall(dust: dust, glow: 0, change).halves()
            return lit.front + lit.behind - dark.front - dark.behind
        }
        func whole(_ settings: inout RenderSettings) {
            settings.dustVolume = 128
            settings.dustVolumeGlow = 1
        }
        let thin = try (glow(dust: 0.00001), glow(dust: 0.00001, whole))
        #expect(thin.0 > 0 && abs(thin.1 / thin.0 - 1) < 0.1, "\(thin)")
        let thick = try (glow(dust: 0.001), glow(dust: 0.001, whole))
        #expect(thick.0 > 50 * thin.0 && thick.1 < 0.5 * thick.0, "\(thick) against \(thin)")
        let over = try glow(dust: 0.001) {
            $0.dustVolume = 128
            $0.dustVolumeGlow = 0
        }
        #expect(abs(over / thick.0 - 1) < 0.05, "\(over) against \(thick.0)")
    }

    /// A whole disk under the web, as the films draw it: the volume is filled by the web's
    /// carried grains and its painted strands, the frame keeps all its dust, only its order
    /// along the view changes, and the same frame drawn again is the same bytes.
    @Test func aDiskUnderTheWebIsDrawnThroughTheVolume() throws {
        let scene = SceneConfig.isolatedDisk(particleCount: 20_000)
        let particles = RestrictedSolver.sampleParticles(for: scene)
        func frame(_ layers: Float) throws -> (pixels: [UInt8], dust: Double, drawn: Bool) {
            var settings = RenderSettings(
                width: 320, height: 180, supersample: 2, brightness: 0.12, dustStrength: 0.6,
                starCount: 200, noiseLevel: 0)
            settings.dustWeb = 1
            settings.dustGlow = 0.2
            settings.nebulae = 2
            settings.dustVolume = layers
            let renderer = try Renderer(particles: particles, settings: settings)
            let field = try SmoothingField(device: renderer.device, particleCount: particles.visibleCount)
            field.update(from: renderer.positions)
            renderer.setSmoothing(field.buffer)
            renderer.time = 3
            renderer.setDiskFrames(DiskFrame.make(scene: scene, centers: [.zero], time: 3, strength: 1))
            let pixels = renderer.render(camera: Camera.framing(radius: 30, elevation: 0.5))
            #expect(renderer.insideFailure == nil && renderer.volumeFailure == nil)
            let file = try #require(renderer.particleTargets()?.target.first { $0.name == "dust.f16" })
            let halves = file.bytes.withUnsafeBytes { Array($0.bindMemory(to: Float16.self)) }
            return (pixels, halves.reduce(0) { $0 + Double(Float($1)) }, renderer.volumeDrawn)
        }
        let slabs = try frame(0)
        let volume = try frame(128)
        #expect(!slabs.drawn && volume.drawn)
        #expect(slabs.dust > 0 && abs(volume.dust / slabs.dust - 1) < 0.02, "\(volume.dust) \(slabs.dust)")
        #expect(zip(slabs.pixels, volume.pixels).contains { abs(Int($0) - Int($1)) > 2 })
        #expect(try frame(128).pixels == volume.pixels)
    }
}
