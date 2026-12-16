import Foundation
import Metal
import SillageCore
import Testing
import simd

@testable import SillageRender

@Suite("The dust web torn across its lanes")
struct TornWebTests {
    /// What the web's dust gives off alone: the glowing disk's light less the same disk's without
    /// the glow, in red.
    static func glow(_ change: @escaping (inout RenderSettings) -> Void = { _ in }) throws -> [Float] {
        func light(_ glow: Float) throws -> [SIMD3<Float>] {
            try PopulationWidthTests.light {
                // Too thin to hide anything, so that the glow is all that changes.
                $0.dustStrength = 0.001
                $0.dustWeb = 1
                $0.dustGlow = glow
                $0.dustGlowColour = SIMD3(1, 0, 0)
                change(&$0)
            }
        }
        return zip(try light(400), try light(0)).map { max($0.x - $1.x, 0) }
    }

    static func mean(_ light: [Float]) -> Float { light.reduce(0, +) / Float(max(light.count, 1)) }

    /// The spread of a light over its mean, where the web without clumps has any.
    static func contrast(_ light: [Float], where lit: [Float]) -> Float {
        let floor = 0.2 * (lit.max() ?? 0)
        let ratios = zip(light, lit).filter { $1 > floor }.map { $0 / $1 }
        let middle = mean(ratios)
        return (mean(ratios.map { ($0 - middle) * ($0 - middle) })).squareRoot() / max(middle, 1e-9)
    }

    @Test func clumpsBreakTheWebAndKeepItsLight() throws {
        let whole = try Self.glow()
        let broken = try Self.glow { $0.dustClumps = 1 }
        #expect(Self.mean(whole) > 0)
        #expect(abs(Self.mean(broken) / Self.mean(whole) - 1) < 0.15)
        #expect(Self.contrast(broken, where: whole) > 0.3)
        let gentle = try Self.glow { $0.dustClumps = 0.4 }
        #expect(Self.contrast(gentle, where: whole) < Self.contrast(broken, where: whole))
    }

    @Test func spursCarryTheDustPastItsEdge() throws {
        let whole = try Self.glow()
        let thrown = try Self.glow { $0.dustSpurs = 3 }
        let faint = 0.02 * (whole.max() ?? 0)
        let gained = zip(whole, thrown).filter { $0 < faint && $1 > 3 * faint }.count
        #expect(gained > 20, "\(gained) pixels lit past the web's own dust")
        #expect(abs(Self.mean(thrown) / Self.mean(whole) - 1) < 0.25)
    }

    @Test func aLookLeavesTheWebWholeUnlessItAsks() throws {
        #expect(RenderLook().dustClumps == 0 && RenderLook().dustSpurs == 0)
        #expect(!DustWeb.tears(LookFile().renderSettings(width: 8, height: 8)))
        let text = #"{"version": 1, "look": {"dustClumps": 0.9, "dustSpurs": 1.3}}"#
        let settings = try LookFile.decoded(from: Data(text.utf8)).renderSettings(width: 8, height: 8)
        #expect(settings.dustClumps == 0.9 && settings.dustSpurs == 1.3 && DustWeb.tears(settings))
    }

    @Test func theTornPassesBuildInBothLibraries() throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        for source in [Shaders.source, InsidePass.source] {
            let torn = try DustWeb.Torn(library: ShaderCache.library(source, on: device), device: device)
            #expect(torn.spread > 0.2 && torn.spread < 3)
        }
        #expect(
            MetalSolverTests.shaderStride(of: "TornUniforms", in: Shaders.source)
                == MemoryLayout<DustWeb.TornUniforms>.stride)
    }
}
