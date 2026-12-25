import Foundation
import SillageCore
import Testing

@testable import SillageRender

@Suite("The dust clouds born on the gas")
struct DustCloudsTests {
    /// A cloud's record as `scripts/dust-clouds.py` writes it: no deformation, alive from two
    /// time units before `time` for eight.
    private static func record(
        centre: SIMD3<Float>, velocity: SIMD3<Float>, time: Float, particle: UInt32,
        gather: UInt16 = 0x3C00, density: UInt16 = 0, birth: Float? = nil, cycle: UInt16 = 0
    ) -> Data {
        var data = Data()
        func put<T>(_ value: T) { withUnsafeBytes(of: value) { data.append(contentsOf: $0) } }
        let one: UInt16 = 0x3C00
        for value in [centre.x, centre.y, centre.z, velocity.x, velocity.y, velocity.z] { put(value) }
        for index in 0..<9 { put(index % 4 == 0 ? one : UInt16(0)) }
        for value in [UInt16(0), 0, one] { put(value) }  // the normal, along z
        put(gather)
        put(density)  // 0, the median
        put(birth ?? time - 2)
        put(Float(8))
        put(particle)
        put(cycle)
        put(UInt16(0))  // lit
        put(UInt16(0))  // rise
        put(UInt8(0))
        put(UInt8(0))
        return data
    }

    /// A folder of two stored frames one time unit apart, each cloud moving at its velocity.
    private static func folder(
        _ clouds: [(centre: SIMD3<Float>, velocity: SIMD3<Float>)]
    ) throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("sillage-clouds-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for frame in 0..<2 {
            let time = Float(10 + frame)
            try write(
                clouds.enumerated().map { index, cloud in
                    record(
                        centre: cloud.centre + Float(frame) * cloud.velocity, velocity: cloud.velocity,
                        time: time, particle: UInt32(3 * index))
                }, frame: frame, time: time, to: folder)
        }
        return folder
    }

    private static func write(_ records: [Data], frame: Int, time: Float, to folder: URL) throws {
        var data = Data("SILLAGEC".utf8)
        func put<T>(_ value: T) { withUnsafeBytes(of: value) { data.append(contentsOf: $0) } }
        put(UInt32(1))
        put(UInt32(records.count))
        put(UInt32(frame))
        put(time)
        put(Float(4.71))
        put(UInt32(3))
        for record in records { data.append(record) }
        try data.write(to: folder.appendingPathComponent(String(format: "frame-%04d.clouds", frame)))
    }

    /// Seven stored frames of two clouds: the first one's gas jumps between 1 and 3 times the
    /// mean, the second's stays at it. At frame 4 the first particle bears its next cloud.
    private static func jumpingFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("sillage-clouds-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for frame in 0..<7 {
            let time = Float(10 + frame)
            let jumping = record(
                centre: .zero, velocity: .zero, time: time, particle: 0,
                gather: frame % 2 == 0 ? 0x3C00 : 0x4200, density: frame % 2 == 0 ? 0 : 0x3C00,
                birth: frame < 4 ? 6 : 13.5, cycle: frame < 4 ? 0 : 1)
            let calm = record(
                centre: SIMD3(5, 0, 0), velocity: .zero, time: time, particle: 3, birth: 9)
            try write(frame == 6 ? [calm] : [jumping, calm], frame: frame, time: time, to: folder)
        }
        return folder
    }

    private static func gas(_ folder: URL, frame: Int, over: Float) throws -> [DustClouds.Gas] {
        let clouds = try DustClouds(folder: folder)
        clouds.laws.steady = over
        return try clouds.gas(frame: frame)
    }

    @Test func aCloudsGasIsAveragedOverTheStoredFramesRoundIt() throws {
        let folder = try Self.jumpingFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let own = try Self.gas(folder, frame: 2, over: 0)
        #expect(own == [.init(gather: 1, density: 0), .init(gather: 1, density: 0)])
        // Frames 0 to 3, 4.71 Myr apart: at frame 4 the particle bears another cloud.
        let averaged = try Self.gas(folder, frame: 2, over: 20)
        #expect(averaged[0] == .init(gather: 2, density: 0.5))
        #expect(averaged[1] == .init(gather: 1, density: 0))
        // The next cloud takes nothing from the one before it, nor from the frame without it.
        let next = try Self.gas(folder, frame: 4, over: 20)
        #expect(next[0] == .init(gather: 2, density: 0.5))
        // A frame at the end of the folder has only those on one side.
        #expect(try Self.gas(folder, frame: 6, over: 20) == [.init(gather: 1, density: 0)])
    }

    @Test func aFilmGivesTheGasOfAStill() throws {
        let folder = try Self.jumpingFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let film = try DustClouds(folder: folder)
        film.laws.steady = 20
        for time in stride(from: Float(10), through: 16, by: 0.25) {
            let still = try DustClouds(folder: folder)
            still.laws.steady = 20
            let points = try still.moment(time: time, amount: 1).points
            #expect(try film.moment(time: time, amount: 1).points == points)
        }
    }

    @Test func aLookAsksForThemAndTheyTakeTheWebsPlace() throws {
        #expect(RenderLook().dustClouds == 0)
        let text = #"{"version": 1, "look": {"dustVolume": 128, "dustClouds": 2.5}}"#
        let settings = try LookFile.decoded(from: Data(text.utf8)).renderSettings(width: 8, height: 8)
        #expect(settings.dustClouds == 2.5)
        let plan = FramePlan(
            settings: settings, camera: Camera(eye: SIMD3(0, -10, 0)), time: 0, drawnCount: 1,
            tracerCount: 0, luminosityNormalisation: 1, mapped: false, laceScale: nil, volume: true,
            clouds: true)
        #expect(plan.passes == [.volume, .starfield, .clouds, .stars])
    }

    @Test func aSceneWithoutItsCloudsSaysWhatToRun() throws {
        let nowhere = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        #expect(throws: DustClouds.Failure.self) { _ = try DustClouds(folder: nowhere) }
        let folder = try Self.folder([(SIMD3(0, 0, 0), SIMD3(1, 0, 0))])
        defer { try? FileManager.default.removeItem(at: folder) }
        let clouds = try DustClouds(folder: folder)
        #expect(throws: DustClouds.Failure.self) { _ = try clouds.moment(time: 20, amount: 1) }
    }

    @Test func aCloudIsTheSameOneLaterMovedWithItsGas() throws {
        let folder = try Self.folder([
            (SIMD3(1, 2, 0), SIMD3(0.5, 0, 0)), (SIMD3(-3, 0, 0), SIMD3(0, -0.25, 0)),
        ])
        defer { try? FileManager.default.removeItem(at: folder) }
        let clouds = try DustClouds(folder: folder)
        let first = try clouds.moment(time: 10, amount: 1).points
        let between = try clouds.moment(time: 10.5, amount: 1).points
        let last = try clouds.moment(time: 11, amount: 1).points
        #expect(first.count == 2 && between.count == 2 && last.count == 2)
        for index in 0..<2 {
            // The same seed, so the same clumps; the centre half way along its velocity.
            #expect(first[index].normal.w == between[index].normal.w)
            #expect(first[index].normal.w == last[index].normal.w)
            let middle = (first[index].centre + last[index].centre) / 2
            let gap = between[index].centre - middle
            #expect((gap.x * gap.x + gap.y * gap.y + gap.z * gap.z).squareRoot() < 1e-3)
        }
        #expect(abs(between[0].centre.x - 1.25) < 1e-3 && abs(between[1].centre.y + 0.125) < 1e-3)
        #expect(first[0].normal.w != first[1].normal.w)
    }

    @Test func aNearCloudIsDrawnDeeperAndAFrameHasAMost() throws {
        let folder = try Self.folder([(SIMD3(0, 0, 0), .zero), (SIMD3(0.2, 0, 0.1), .zero)])
        defer { try? FileManager.default.removeItem(at: folder) }
        let points = try DustClouds(folder: folder).moment(time: 10, amount: 1).points
        let far = DustClouds.view(
            points, camera: Camera(eye: SIMD3(0, -90, 0), target: .zero, fieldOfView: 0.5), height: 1080,
            aspect: 16 / 9)
        let near = DustClouds.view(
            points, camera: Camera(eye: SIMD3(0, -2, 0), target: .zero, fieldOfView: 0.5, near: 0.001),
            height: 1080, aspect: 16 / 9)
        #expect(far.order.count == 2 && near.order.count == 2)
        #expect(near.clumps > far.clumps)
        var laws = DustClouds.Laws()
        laws.most = 40
        let capped = DustClouds.view(
            points, camera: Camera(eye: SIMD3(0, -2, 0), target: .zero, fieldOfView: 0.5, near: 0.001),
            height: 1080, aspect: 16 / 9, laws: laws)
        #expect(capped.clumps <= 40 && capped.order.count == 2)
        // A cloud behind the eye is not drawn.
        let away = DustClouds.view(
            points, camera: Camera(eye: SIMD3(0, -90, 0), target: SIMD3(0, -180, 0), fieldOfView: 0.5),
            height: 1080, aspect: 16 / 9)
        #expect(away.order.isEmpty)
    }

    @Test func theLawsFileIsStrict() throws {
        let laws = try DustClouds.Laws().changed(
            by: Data(#"{"keep": 0.3, "levels": 4, "wideMost": 0.6, "steady": 0}"#.utf8))
        #expect(laws.keep == 0.3 && laws.levels == 4 && laws.wide.most == 0.6 && laws.steady == 0)
        #expect(laws.wide.least == DustClouds.Laws().wide.least)
        #expect(throws: DustClouds.Failure.self) {
            _ = try DustClouds.Laws().changed(by: Data(#"{"kep": 0.3}"#.utf8))
        }
        #expect(throws: DustClouds.Failure.self) {
            _ = try DustClouds.Laws().changed(by: Data(#"{"keep": "much"}"#.utf8))
        }
    }

    @Test func halvesAreReadAsTheScriptWritesThem() {
        #expect(DustClouds.half(0x3C00) == 1 && DustClouds.half(0xC000) == -2 && DustClouds.half(0) == 0)
        #expect(DustClouds.half(0x3555) > 0.333 && DustClouds.half(0x3555) < 0.3334)
    }
}
