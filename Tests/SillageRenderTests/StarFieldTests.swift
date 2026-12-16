import Foundation
import Metal
import SillageCore
import Testing

@testable import SillageRender

/// A real field's point stars (#590, docs/notes/star-field.md): off unless a flight asks, and when
/// it does, the brightest stars' draws keep the light on average, a halo keeps its own wherever
/// the star falls among the pixels, and the camera's white is white.
@Suite("A real star field")
struct StarFieldTests {
    @Test func aFlightAsksForTheFieldAndItsSettingsGoThrough() throws {
        #expect(InsideSettings().starField == false)
        let json = #"{"starField": true, "starTint": 0.5, "starWhiteK": 6000, "starHaloSize": 2.16}"#
        let read = try JSONDecoder().decode(InsideSettings.self, from: Data(json.utf8))
        #expect(read.starField && read.starTint == 0.5 && read.starWhiteK == 6000)
        #expect(read.fault == nil)
        var faulty = InsideSettings()
        faulty.starTint = 2
        #expect(faulty.fault?.contains("starTint") == true)
        faulty = InsideSettings()
        faulty.starBright = 0.1
        #expect(faulty.fault?.contains("starBright") == true)
        faulty = InsideSettings()
        faulty.starHaloSize = 0
        #expect(faulty.fault?.contains("starHaloSize") == true)

        let settings = RenderSettings(width: 1920, height: 1080, supersample: 2, maximumKernel: 92)
        let camera = Camera(eye: SIMD3(0, -10, 0), target: .zero, fieldOfView: 0.6, near: 0.001)
        let plan = FramePlan(
            settings: settings, camera: camera, time: 0, drawnCount: 1000, tracerCount: 0,
            luminosityNormalisation: 1, mapped: false, laceScale: nil)
        // Off, the uniforms say so, and so does a frame drawn from outside on the CUDA engine.
        let off = InsideUniforms(
            InsideFrame(settings: InsideSettings(), nearness: 1), camera: camera, settings: settings,
            splat: plan.splat)
        #expect(off.starField == 0 && off.starHalo == 0)
        #expect(InsideUniforms(outside: plan.splat).starField == 0)
        // On, the halo's width is pixels of a frame 2160 high, in accumulation pixels.
        let on = InsideUniforms(
            InsideFrame(settings: read, nearness: 1), camera: camera, settings: settings, splat: plan.splat)
        #expect(on.starField == 1 && on.starTint == 0.5 && on.starWhiteK == 6000)
        #expect(abs(on.starHaloWidth - 2.16) < 1e-5 && on.starHalo == 1 && on.starHaloMost == 12)
    }

    /// The probe asks the field library's own functions.
    private func probe(
        _ kernel: String, _ name: String, count: Int, inside: InsideUniforms
    ) throws -> [SIMD4<Float>] {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let library = try device.makeLibrary(source: InsidePass.fieldSource + "\n" + kernel, options: nil)
        let pipeline = try device.makeComputePipelineState(
            function: try #require(library.makeFunction(name: name)))
        var uniforms = inside
        let output = try #require(device.makeBuffer(length: count * 16, options: .storageModeShared))
        let queue = try #require(device.makeCommandQueue())
        let buffer = try #require(queue.makeCommandBuffer())
        let encoder = try #require(buffer.makeComputeCommandEncoder())
        encoder.setComputePipelineState(pipeline)
        encoder.setBytes(&uniforms, length: MemoryLayout<InsideUniforms>.stride, index: 0)
        encoder.setBuffer(output, offset: 0, index: 1)
        encoder.dispatchThreads(
            MTLSize(width: count, height: 1, depth: 1),
            threadsPerThreadgroup: MTLSize(width: min(count, 64), height: 1, depth: 1))
        encoder.endEncoding()
        buffer.commit()
        buffer.waitUntilCompleted()
        let values = output.contents().bindMemory(to: SIMD4<Float>.self, capacity: count)
        return (0..<count).map { values[$0] }
    }

    private var fieldUniforms: InsideUniforms {
        var settings = InsideSettings()
        settings.starField = true
        let look = RenderSettings(width: 1920, height: 1080, supersample: 1, maximumKernel: 92)
        let camera = Camera(eye: SIMD3(0, -10, 0), target: .zero, fieldOfView: 0.6, near: 0.001)
        let plan = FramePlan(
            settings: look, camera: camera, time: 0, drawnCount: 1000, tracerCount: 0,
            luminosityNormalisation: 1, mapped: false, laceScale: nil)
        return InsideUniforms(
            InsideFrame(settings: settings, nearness: 1), camera: camera, settings: look, splat: plan.splat)
    }

    /// Over many particles each of the brightest eight ranks keeps its share on average, old or
    /// young, while one particle's brightest star ranges over decades.
    @Test func theBrightestStarsKeepTheLightOnAverage() throws {
        let particles = 200_000
        let kernel = """
            kernel void factorProbe(constant InsideUniforms &i [[buffer(0)]],
                                    device float4 *out [[buffer(1)]],
                                    uint id [[thread_position_in_grid]]) {
                uint index = id / 8u;
                uint rank = id % 8u;
                out[id] = float4(fieldFactor(index, rank, 0.0f, i), fieldFactor(index, rank, 1.0f, i),
                                 fieldFactor(index, rank + 8u, 0.0f, i), 0.0f);
            }
            """
        let values = try probe(kernel, "factorProbe", count: particles * 8, inside: fieldUniforms)
        for rank in 0..<8 {
            let ranked = stride(from: rank, to: values.count, by: 8).map { values[$0] }
            let old = ranked.reduce(0) { $0 + Double($1.x) } / Double(particles)
            let young = ranked.reduce(0) { $0 + Double($1.y) } / Double(particles)
            #expect(abs(old - 1) < 0.03, "rank \(rank), old: \(old)")
            #expect(abs(young - 1) < 0.06, "rank \(rank), young: \(young)")
            #expect(ranked.allSatisfy { $0.z == 1 })
        }
        let first = stride(from: 0, to: values.count, by: 8).map { values[$0].x }.sorted()
        let median = first[first.count / 2]
        let rare = first[first.count * 99 / 100]
        #expect(median > 0.25 && median < 0.45, "\(median)")
        #expect(rare > 8 && rare < 16, "\(rare)")
    }

    /// A halo keeps its light wherever its star falls among the pixels and however it is drawn
    /// out: no star twinkles as the camera moves.
    @Test func aHaloKeepsItsLightOnAnyPixelGrid() throws {
        // x, y: the star's place within a pixel; z: its streak in pixels; w: its width in pixels.
        let cases: [SIMD4<Float>] = [
            SIMD4(0, 0, 0, 1.6), SIMD4(0.5, 0.5, 0, 1.6), SIMD4(0.3, 0.8, 0, 1.6), SIMD4(0.1, 0.4, 0, 1),
            SIMD4(0.2, 0.7, 7, 1.6), SIMD4(0.9, 0.1, 30, 3.2),
        ]
        let reach: Float = 6
        let lines = cases.map { c -> String in
            "float4(\(c.x)f, \(c.y)f, \(c.z)f, \(c.w)f)"
        }.joined(separator: ", ")
        let kernel = """
            constant float4 haloCases[\(cases.count)] = { \(lines) };
            kernel void haloProbe(constant InsideUniforms &i [[buffer(0)]],
                                  device float4 *out [[buffer(1)]],
                                  uint id [[thread_position_in_grid]]) {
                float4 c = haloCases[id];
                float size = ceil(c.z + 2.0f * \(reach)f * c.w + 1.5f);
                float pixel = 1.0f / size;
                float2 streak = 0.5f * float2(c.z * 0.6f, c.z * 0.8f) / size;
                float sum = 0.0f;
                for (int y = 0; y < int(size); ++y) {
                    for (int x = 0; x < int(size); ++x) {
                        float2 coord = (float2(float(x), float(y)) + 0.5f - c.xy) / size;
                        sum += starHaloShare(coord, streak, c.w / size, \(reach)f, pixel);
                    }
                }
                out[id] = float4(sum, 0.0f, 0.0f, 0.0f);
            }
            """
        let sums = try probe(kernel, "haloProbe", count: cases.count, inside: fieldUniforms)
        for (c, s) in zip(cases, sums) {
            #expect(abs(s.x - 1) < 0.02, "\(c): \(s.x)")
        }
    }

    /// The camera's white is white, a young star blue and a red giant red, and the look's colour
    /// tints rather than paints.
    @Test func theWhiteBalanceAndTheTint() throws {
        let kernel = """
            kernel void colourProbe(constant InsideUniforms &i [[buffer(0)]],
                                    device float4 *out [[buffer(1)]],
                                    uint id [[thread_position_in_grid]]) {
                float kelvin = id == 0u ? i.starWhiteK : (id == 1u ? 15000.0f : 3700.0f);
                float3 look = id == 3u ? float3(1.0f, 0.5f, 0.3f) : float3(1.0f);
                if (id == 3u) { kelvin = i.starWhiteK; }
                out[id] = float4(fieldColour(kelvin, look, i), 0.0f);
            }
            """
        let colours = try probe(kernel, "colourProbe", count: 4, inside: fieldUniforms)
        #expect(abs(colours[0].x - 1) < 1e-3 && abs(colours[0].z - 1) < 1e-3, "\(colours[0])")
        #expect(colours[1].z > colours[1].x, "\(colours[1])")
        #expect(colours[2].x > colours[2].z * 1.2, "\(colours[2])")
        // At a quarter, an orange look leaves white a little warm, nowhere near the look's own.
        #expect(colours[3].x > colours[3].z && colours[3].z > 0.6 * colours[3].x, "\(colours[3])")
    }
}
