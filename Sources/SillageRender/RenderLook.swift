import SillageCore

#if canImport(simd)
    import simd
#else
    import Foundation
#endif

/// The part of the render settings a frame can change on its own, without rebuilding
/// anything. Every field here is already read per frame by `present`; the ones left out —
/// resolution, supersampling, the number of bloom levels, the size of the starfield — own
/// textures and buffers, and changing those means building a new renderer.
///
/// Gathered into one value so a look can be crossfaded rather than nudged one setter at a
/// time.
public struct RenderLook: Sendable, Equatable {
    /// How the diffraction arms are laid out.
    public enum SpikePattern: String, Codable, Sendable, CaseIterable {
        /// `spikeArms` equal arms: four for Hubble's spider, six for a hexagonal mirror.
        case even
        /// Webb's: `spikeArms` long arms with one pair upright, plus two short horizontal
        /// ones from the vertical strut.
        case webb
    }

    public var brightness: Float
    public var dustStrength: Float
    public var smoothingScale: Float
    public var minimumKernel: Float
    public var maximumKernel: Float
    public var bloomThreshold: Float
    public var bloomSoftKnee: Float
    public var bloomIntensity: Float
    public var stretch: Float
    public var saturation: Float
    /// How far above the disk a core has to be before it reads as white. The tone curve maps
    /// this value to one and everything under it keeps a hue, so raising it is what stops a
    /// bulge flattening into a featureless white disc.
    public var whitePoint: Float
    public var spikeArms: Int
    public var spikeLength: Float
    public var spikeIntensity: Float
    public var spikePattern: SpikePattern
    /// How much of the light around a source is taken off before it throws spikes: 0 lets a
    /// whole bright core throw wide cones, 1 leaves only stars and point-like cores, which is
    /// what a telescope does.
    public var spikeSharpness: Float
    public var skyLevel: Float
    /// The sky's colour in linear sRGB, scaled by `skyLevel`: blue-black by default, cyan
    /// black on Hubble, warm black on Webb.
    public var skyColour: SIMD3<Float>
    public var noiseLevel: Float
    public var galaxyTint: Float
    public var starSize: Float
    /// Strength of the painted density wave. Above one the arms are frank invention, which is
    /// the whole point of the dreamier looks.
    public var armPersistence: Float
    public var fieldOfView: Float
    /// Radius in kpc of the dark dot a black hole is drawn as. Zero, the default, draws
    /// nothing there: the hole shows only by the stars it drags.
    public var holeShadow: Float
    /// How many stars a kernel covers in projection. Zero, the default, sizes every kernel
    /// from the three-dimensional spacing alone, which is what resolves the particles of a
    /// thin disk seen face-on. Spike on the grain of a render, docs/notes/gigantism.md.
    public var columnSmoothing: Float
    /// Light kept by the compact bright minority the sampler draws: 1 as sampled, 0 gives
    /// them back the light and the width of an ordinary star.
    public var glint: Float
    /// How much of the dust is drawn as a web of filaments in each disk's plane, carried round
    /// by its rotation and renewed before the shear winds it up (#173, docs/notes/dust-web.md).
    /// Zero, the default, draws the dust as its grains and the painted strands give it.
    public var dustWeb: Float
    /// How hard the web is broken into shells and clumps across its lanes (#571): the spread of the
    /// dust's natural logarithm, its mean kept, so at 1 a quarter of a lane is left under a third of
    /// its dust and the rest gathers in knots. Zero, the default, leaves the web's filaments whole.
    /// Metal only.
    public var dustClumps: Float
    /// How far the web's dust is thrown out of its lanes into the gaps between two arms, in kpc, in
    /// ragged edges and spurs across the rotation (#571). Zero, the default, leaves each lane its
    /// own width. Metal only.
    public var dustSpurs: Float
    /// How brightly the dust glows, as the PAH and warm grains do in a mid-infrared picture,
    /// in `dustGlowColour`, on top of what it absorbs. Zero, the default, draws no glow.
    public var dustGlow: Float
    public var dustGlowColour: SIMD3<Float>
    /// How brightly each young knot's HII region glows as a cloud of red gas around it, against
    /// the knot's own light (#529, docs/notes/star-forming-nebulae.md). Zero, the default, draws
    /// none.
    public var nebulae: Float
    /// The region's radius once grown, in kpc.
    public var nebulaSize: Float
    /// The megayears over which its light fades as its stars blow the gas away.
    public var nebulaMyr: Float
    /// The fewest seconds of video a region's light lasts while time runs (#543): over a fast time
    /// track `nebulaMyr` widens to as many megayears as the video runs through in that time, and
    /// the light drops by the same factor, so the pink keeps its amount and stops blinking. Zero,
    /// the default, keeps `nebulaMyr` whatever the pace. A flight's export only.
    public var nebulaSeconds: Float
    /// How far an export lowers the HII regions' light while more knots are young than the take
    /// usually has (#543): by (usual / young) to this power, the web's glow and its ceiling with
    /// them, so a burst stays as sparing as a quiet moment. Zero, the default, leaves it.
    public var nebulaCrowd: Float
    /// Kiloparsecs from the nearest matter within which a flight's export fades the HII regions,
    /// puffs and web alike, gone at a quarter of it (#543): a dive leaves them behind. Zero, the
    /// default, fades only the web's glow, from 3 kpc to 0.5.
    public var nebulaNear: Float
    /// How far the regions' sizes spread, in octaves either way (#543): a knot's region drawn
    /// between half and twice `nebulaSize` at 1, its light rising with its area so a big complex
    /// glows like one and joins its neighbours. Zero, the default, draws every region the same.
    public var nebulaSizes: Float
    /// How far a region's puffs are strung along its disk's rotation, in its radii (#543): star
    /// forming complexes sheared into arcs and filaments, as the dust web's are, rather than round
    /// spots. Zero, the default, scatters them round the knot as before.
    public var nebulaStretch: Float
    /// How brightly the young knots light the gas round them in the dust web's filaments (#543):
    /// the regions drawn as the web's lanes are, thin and torn, where it is drawn. Zero, the
    /// default, draws none. Metal only.
    public var nebulaWeb: Float
    /// The glow a pixel of the web needs before it shows (#543), taken off what it has: a burst's
    /// thin haze of young knots lights nothing, their crowded complexes still do. Zero, the default.
    public var nebulaFloor: Float
    /// The most light that glow gives a pixel (#543), approached softly, `c (1 - e^(-x/c))`: where
    /// a burst crowds the web with young knots it stays a glow and does not flood the bodies.
    /// Zero, the default, sets none.
    public var nebulaCeiling: Float
    /// Its colour, linear sRGB; Halpha's with Hbeta and [OIII] by default, as `hiiColour` has it.
    public var nebulaColour: SIMD3<Float>
    /// How much more the dust takes from blue and green than from red, against the reddening
    /// every look draws with (#478): 1, the default, is that, 0 grey dust, above 1 browner lanes.
    public var dustReddening: Float
    /// How much wider than the tree gives them each population's kernels are drawn: the old
    /// disk, the bulge, the stars under 300 Myr and the knots gas formed under 50 Myr (#339).
    /// One, the default, draws them as every look did before.
    public var oldWidth: Float
    public var bulgeWidth: Float
    public var youngWidth: Float
    public var knotWidth: Float
    /// How much wider the dust grains' kernels are drawn than the tree gives them (#478): the
    /// grains of a thin sheet merge into a veil. One, the default, draws as before.
    public var dustWidth: Float
    /// The layers of view depth the dust is ordered in, a volume along the view in place of the
    /// four slabs (#582, docs/notes/dust-volume.md): 128 is a fair count. Zero, the default,
    /// keeps the slabs. Metal only.
    public var dustVolume: Float
    /// Under a `dustVolume`, the share of the dust standing in front of it that dims the dust's
    /// glow: 1 as it dims a star, 0 lays the glow over everything as the slabs do. At 0.3, the
    /// default, a disk seen from above keeps the contrast of its glow and one seen edge on no
    /// longer sums to a white rod.
    public var dustVolumeGlow: Float
    /// How much dust the take's gas bears as clouds (#583, docs/notes/dust-clouds.md): clouds born
    /// on the gas and carried by its mean flow, drawn into the `dustVolume` in place of the
    /// grains' own dust and of the web. 1 is the amount the clouds were set at; 0, the default,
    /// draws none. It needs a `dustVolume` and the clouds `scripts/dust-clouds.py` writes beside
    /// the take. Metal only.
    public var dustClouds: Float
    /// Share of the clouds swept into lit rims by young clusters (#585). Metal only.
    public var dustBubbles: Float

    /// The glint every shipped and generated style draws with: the sparkle gone, the knots
    /// kept (#184, docs/notes/gigantism.md).
    public static let styleGlint: Float = 0.3

    /// The share of its dust a shipped or generated style draws as the web, wherever it carries
    /// dust: all of it (#197, docs/notes/dust-web.md).
    public static let styleDustWeb: Float = 1

    public init(
        brightness: Float = 0.15,
        dustStrength: Float = 0.12,
        smoothingScale: Float = 1.5,
        minimumKernel: Float = 1.1,
        maximumKernel: Float = 64,
        bloomThreshold: Float = 0.55,
        bloomSoftKnee: Float = 0.6,
        bloomIntensity: Float = 0.22,
        stretch: Float = 14,
        saturation: Float = 2.2,
        whitePoint: Float = 4.5,
        spikeArms: Int = 6,
        spikeLength: Float = 72,
        spikeIntensity: Float = 0.38,
        spikePattern: SpikePattern = .even,
        spikeSharpness: Float = 0,
        skyLevel: Float = 0.0032,
        skyColour: SIMD3<Float> = RenderLook.blueSky,
        noiseLevel: Float = 0.0016,
        galaxyTint: Float = 0.5,
        starSize: Float = 1.15,
        armPersistence: Float = 1,
        fieldOfView: Float = 0.6,
        holeShadow: Float = 0,
        columnSmoothing: Float = 0,
        glint: Float = 1,
        dustWeb: Float = 0,
        dustClumps: Float = 0,
        dustSpurs: Float = 0,
        dustGlow: Float = 0,
        dustGlowColour: SIMD3<Float> = SIMD3(1, 0.26, 0.24),
        nebulae: Float = 0,
        nebulaSize: Float = 0.15,
        nebulaMyr: Float = 5,
        nebulaSeconds: Float = 0,
        nebulaCrowd: Float = 0,
        nebulaNear: Float = 0,
        nebulaSizes: Float = 0,
        nebulaStretch: Float = 0,
        nebulaWeb: Float = 0,
        nebulaFloor: Float = 0,
        nebulaCeiling: Float = 0,
        nebulaColour: SIMD3<Float> = SIMD3(1, 0.34, 0.30),
        dustReddening: Float = 1,
        oldWidth: Float = 1,
        bulgeWidth: Float = 1,
        youngWidth: Float = 1,
        knotWidth: Float = 1,
        dustWidth: Float = 1,
        dustVolume: Float = 0,
        dustVolumeGlow: Float = 0.3,
        dustClouds: Float = 0,
        dustBubbles: Float = 0
    ) {
        self.brightness = brightness
        self.dustStrength = dustStrength
        self.smoothingScale = smoothingScale
        self.minimumKernel = minimumKernel
        self.maximumKernel = maximumKernel
        self.bloomThreshold = bloomThreshold
        self.bloomSoftKnee = bloomSoftKnee
        self.bloomIntensity = bloomIntensity
        self.stretch = stretch
        self.saturation = saturation
        self.whitePoint = whitePoint
        self.spikeArms = spikeArms
        self.spikeLength = spikeLength
        self.spikeIntensity = spikeIntensity
        self.spikePattern = spikePattern
        self.spikeSharpness = spikeSharpness
        self.skyLevel = skyLevel
        self.skyColour = skyColour
        self.noiseLevel = noiseLevel
        self.galaxyTint = galaxyTint
        self.starSize = starSize
        self.armPersistence = armPersistence
        self.fieldOfView = fieldOfView
        self.holeShadow = holeShadow
        self.columnSmoothing = columnSmoothing
        self.glint = glint
        self.dustWeb = dustWeb
        self.dustClumps = dustClumps
        self.dustSpurs = dustSpurs
        self.dustGlow = dustGlow
        self.dustGlowColour = dustGlowColour
        self.nebulae = nebulae
        self.nebulaSize = nebulaSize
        self.nebulaMyr = nebulaMyr
        self.nebulaSeconds = nebulaSeconds
        self.nebulaCrowd = nebulaCrowd
        self.nebulaNear = nebulaNear
        self.nebulaSizes = nebulaSizes
        self.nebulaStretch = nebulaStretch
        self.nebulaWeb = nebulaWeb
        self.nebulaFloor = nebulaFloor
        self.nebulaCeiling = nebulaCeiling
        self.nebulaColour = nebulaColour
        self.dustReddening = dustReddening
        self.oldWidth = oldWidth
        self.bulgeWidth = bulgeWidth
        self.youngWidth = youngWidth
        self.knotWidth = knotWidth
        self.dustWidth = dustWidth
        self.dustVolume = dustVolume
        self.dustVolumeGlow = dustVolumeGlow
        self.dustClouds = dustClouds
        self.dustBubbles = dustBubbles
    }

    public static func mix(_ a: RenderLook, _ b: RenderLook, _ t: Float) -> RenderLook {
        let u = min(max(t, 0), 1)
        func f(_ x: Float, _ y: Float) -> Float { x + (y - x) * u }
        var out = RenderLook()
        out.brightness = f(a.brightness, b.brightness)
        out.dustStrength = f(a.dustStrength, b.dustStrength)
        out.smoothingScale = f(a.smoothingScale, b.smoothingScale)
        out.minimumKernel = f(a.minimumKernel, b.minimumKernel)
        out.maximumKernel = f(a.maximumKernel, b.maximumKernel)
        out.bloomThreshold = f(a.bloomThreshold, b.bloomThreshold)
        out.bloomSoftKnee = f(a.bloomSoftKnee, b.bloomSoftKnee)
        out.bloomIntensity = f(a.bloomIntensity, b.bloomIntensity)
        out.stretch = f(a.stretch, b.stretch)
        out.saturation = f(a.saturation, b.saturation)
        out.whitePoint = f(a.whitePoint, b.whitePoint)
        // Arms are a count, and crossfading their intensity through zero is what keeps the
        // change of one from showing as a flicker.
        out.spikeArms = u < 0.5 ? a.spikeArms : b.spikeArms
        out.spikePattern = u < 0.5 ? a.spikePattern : b.spikePattern
        out.spikeLength = f(a.spikeLength, b.spikeLength)
        out.spikeSharpness = f(a.spikeSharpness, b.spikeSharpness)
        out.spikeIntensity =
            a.spikeArms == b.spikeArms && a.spikePattern == b.spikePattern
            ? f(a.spikeIntensity, b.spikeIntensity)
            : (u < 0.5 ? f(a.spikeIntensity, 0) * (1 - 2 * u) : f(0, b.spikeIntensity))
        out.skyLevel = f(a.skyLevel, b.skyLevel)
        out.skyColour = a.skyColour + (b.skyColour - a.skyColour) * u
        out.noiseLevel = f(a.noiseLevel, b.noiseLevel)
        out.galaxyTint = f(a.galaxyTint, b.galaxyTint)
        out.starSize = f(a.starSize, b.starSize)
        out.armPersistence = f(a.armPersistence, b.armPersistence)
        out.fieldOfView = f(a.fieldOfView, b.fieldOfView)
        out.holeShadow = f(a.holeShadow, b.holeShadow)
        out.columnSmoothing = f(a.columnSmoothing, b.columnSmoothing)
        out.glint = f(a.glint, b.glint)
        out.dustWeb = f(a.dustWeb, b.dustWeb)
        out.dustClumps = f(a.dustClumps, b.dustClumps)
        out.dustSpurs = f(a.dustSpurs, b.dustSpurs)
        out.dustGlow = f(a.dustGlow, b.dustGlow)
        out.dustGlowColour = SIMD3(
            f(a.dustGlowColour.x, b.dustGlowColour.x), f(a.dustGlowColour.y, b.dustGlowColour.y),
            f(a.dustGlowColour.z, b.dustGlowColour.z))
        out.nebulae = f(a.nebulae, b.nebulae)
        out.nebulaSize = f(a.nebulaSize, b.nebulaSize)
        out.nebulaMyr = f(a.nebulaMyr, b.nebulaMyr)
        out.nebulaSeconds = f(a.nebulaSeconds, b.nebulaSeconds)
        out.nebulaCrowd = f(a.nebulaCrowd, b.nebulaCrowd)
        out.nebulaNear = f(a.nebulaNear, b.nebulaNear)
        out.nebulaSizes = f(a.nebulaSizes, b.nebulaSizes)
        out.nebulaStretch = f(a.nebulaStretch, b.nebulaStretch)
        out.nebulaWeb = f(a.nebulaWeb, b.nebulaWeb)
        out.nebulaFloor = f(a.nebulaFloor, b.nebulaFloor)
        out.nebulaCeiling = f(a.nebulaCeiling, b.nebulaCeiling)
        out.nebulaColour = a.nebulaColour + (b.nebulaColour - a.nebulaColour) * u
        out.dustReddening = f(a.dustReddening, b.dustReddening)
        out.oldWidth = f(a.oldWidth, b.oldWidth)
        out.bulgeWidth = f(a.bulgeWidth, b.bulgeWidth)
        out.youngWidth = f(a.youngWidth, b.youngWidth)
        out.knotWidth = f(a.knotWidth, b.knotWidth)
        out.dustWidth = f(a.dustWidth, b.dustWidth)
        // A count of layers: one look's or the other's, as the spikes' arms.
        out.dustVolume = u < 0.5 ? a.dustVolume : b.dustVolume
        out.dustVolumeGlow = f(a.dustVolumeGlow, b.dustVolumeGlow)
        out.dustClouds = f(a.dustClouds, b.dustClouds)
        out.dustBubbles = f(a.dustBubbles, b.dustBubbles)
        return out
    }

    public static let blueSky = SIMD3<Float>(0.36, 0.42, 0.60)

    /// What the telescope would actually record: modest bloom, honest colour, the diffraction
    /// pattern of a segmented mirror.
    public static let observatory = RenderLook(glint: styleGlint, dustWeb: styleDustWeb)

    /// Everything soft and enormous. Kernels wide enough that the particles stop being
    /// particles and the disk reads as luminous cloud.
    public static let dream = RenderLook(
        brightness: 0.22, dustStrength: 0.06, smoothingScale: 3.0, minimumKernel: 1.9,
        maximumKernel: 96, bloomThreshold: 0.28, bloomSoftKnee: 0.9, bloomIntensity: 0.62,
        stretch: 26, saturation: 3.0, spikeArms: 0, spikeLength: 40, spikeIntensity: 0,
        skyLevel: 0.004, noiseLevel: 0.0008, galaxyTint: 0.85, starSize: 1.5,
        armPersistence: 1.6, fieldOfView: 0.75, glint: styleGlint, dustWeb: styleDustWeb)

    /// Hard and bright: small kernels, a long stretch and a wide diffraction pattern, so the
    /// disk reads as a field of individual glints.
    public static let gloss = RenderLook(
        brightness: 0.13, dustStrength: 0.16, smoothingScale: 0.85, minimumKernel: 0.8,
        maximumKernel: 24, bloomThreshold: 0.72, bloomSoftKnee: 0.25, bloomIntensity: 0.5,
        stretch: 8, saturation: 2.0, spikeArms: 4, spikeLength: 130, spikeIntensity: 0.72,
        skyLevel: 0.0016, noiseLevel: 0.0022, galaxyTint: 0.42, starSize: 1.5,
        armPersistence: 0.7, fieldOfView: 0.5, glint: styleGlint, dustWeb: styleDustWeb)

    /// Deep and nearly monochrome, the sky pulled almost to black. For the wide shots, where
    /// what is being looked at is mostly the emptiness around the thing.
    public static let ink = RenderLook(
        brightness: 0.17, dustStrength: 0.24, smoothingScale: 1.9, minimumKernel: 0.95,
        maximumKernel: 58, bloomThreshold: 0.6, bloomSoftKnee: 0.4, bloomIntensity: 0.3,
        stretch: 20, saturation: 1.15, spikeArms: 6, spikeLength: 90, spikeIntensity: 0.3,
        skyLevel: 0.0009, noiseLevel: 0.0011, galaxyTint: 0.3, starSize: 1.0,
        armPersistence: 1.0, fieldOfView: 0.62, glint: styleGlint, dustWeb: styleDustWeb)

    /// Warm and heavy, dust doing most of the drawing.
    public static let ember = RenderLook(
        brightness: 0.2, dustStrength: 0.35, smoothingScale: 2.3, minimumKernel: 1.3,
        maximumKernel: 80, bloomThreshold: 0.4, bloomSoftKnee: 0.75, bloomIntensity: 0.46,
        stretch: 23, saturation: 2.6, spikeArms: 0, spikeLength: 60, spikeIntensity: 0,
        skyLevel: 0.0026, noiseLevel: 0.0014, galaxyTint: 0.7, starSize: 1.25,
        armPersistence: 1.3, fieldOfView: 0.68, glint: styleGlint, dustWeb: styleDustWeb)

    /// Toned down for an unattended full screen. Long spikes are gathered from the already
    /// blurred bloom source, so at a hundred and thirty pixels they stop being spikes and
    /// become soft cones fixed to the screen while the stars slide underneath them — which is
    /// what they look like: a defect, not an instrument. Field stars come down with them.
    public func calm() -> RenderLook {
        var out = self
        out.spikeLength = min(spikeLength, 34)
        out.spikeIntensity = min(spikeIntensity, 0.2)
        out.starSize = min(starSize, 1.0)
        return out
    }

    public static let all: [RenderLook] = [observatory, dream, gloss, ink, ember]

    /// The same five with names, for anything that has to offer them.
    public struct Named: Sendable, Identifiable {
        public let id: String
        public let name: String
        public let look: RenderLook
    }

    public static let catalogue: [Named] = [
        Named(id: "observatory", name: "Observatory", look: .observatory),
        Named(id: "dream", name: "Dream", look: .dream),
        Named(id: "gloss", name: "Gloss", look: .gloss),
        Named(id: "ink", name: "Ink", look: .ink),
        Named(id: "ember", name: "Ember", look: .ember),
    ]
}

extension RenderLook: Codable {
    /// Missing fields take `LookFile.omittedLook`'s values, so that a look file can name only
    /// what it changes.
    public init(from decoder: any Decoder) throws {
        try rejectUnknownFields(decoder, CodingKeys.self)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = LookFile.omittedLook
        self.init(
            brightness: try c.value(.brightness, or: d.brightness),
            dustStrength: try c.value(.dustStrength, or: d.dustStrength),
            smoothingScale: try c.value(.smoothingScale, or: d.smoothingScale),
            minimumKernel: try c.value(.minimumKernel, or: d.minimumKernel),
            maximumKernel: try c.value(.maximumKernel, or: d.maximumKernel),
            bloomThreshold: try c.value(.bloomThreshold, or: d.bloomThreshold),
            bloomSoftKnee: try c.value(.bloomSoftKnee, or: d.bloomSoftKnee),
            bloomIntensity: try c.value(.bloomIntensity, or: d.bloomIntensity),
            stretch: try c.value(.stretch, or: d.stretch),
            saturation: try c.value(.saturation, or: d.saturation),
            whitePoint: try c.value(.whitePoint, or: d.whitePoint),
            spikeArms: try c.value(.spikeArms, or: d.spikeArms),
            spikeLength: try c.value(.spikeLength, or: d.spikeLength),
            spikeIntensity: try c.value(.spikeIntensity, or: d.spikeIntensity),
            spikePattern: try c.value(.spikePattern, or: d.spikePattern),
            spikeSharpness: try c.value(.spikeSharpness, or: d.spikeSharpness),
            skyLevel: try c.value(.skyLevel, or: d.skyLevel),
            skyColour: try c.value(.skyColour, or: d.skyColour),
            noiseLevel: try c.value(.noiseLevel, or: d.noiseLevel),
            galaxyTint: try c.value(.galaxyTint, or: d.galaxyTint),
            starSize: try c.value(.starSize, or: d.starSize),
            armPersistence: try c.value(.armPersistence, or: d.armPersistence),
            fieldOfView: try c.value(.fieldOfView, or: d.fieldOfView),
            holeShadow: try c.value(.holeShadow, or: d.holeShadow),
            columnSmoothing: try c.value(.columnSmoothing, or: d.columnSmoothing),
            glint: try c.value(.glint, or: d.glint),
            dustWeb: try c.value(.dustWeb, or: d.dustWeb),
            dustClumps: try c.value(.dustClumps, or: d.dustClumps),
            dustSpurs: try c.value(.dustSpurs, or: d.dustSpurs),
            dustGlow: try c.value(.dustGlow, or: d.dustGlow),
            dustGlowColour: try c.value(.dustGlowColour, or: d.dustGlowColour),
            nebulae: try c.value(.nebulae, or: d.nebulae),
            nebulaSize: try c.value(.nebulaSize, or: d.nebulaSize),
            nebulaMyr: try c.value(.nebulaMyr, or: d.nebulaMyr),
            nebulaSeconds: try c.value(.nebulaSeconds, or: d.nebulaSeconds),
            nebulaCrowd: try c.value(.nebulaCrowd, or: d.nebulaCrowd),
            nebulaNear: try c.value(.nebulaNear, or: d.nebulaNear),
            nebulaSizes: try c.value(.nebulaSizes, or: d.nebulaSizes),
            nebulaStretch: try c.value(.nebulaStretch, or: d.nebulaStretch),
            nebulaWeb: try c.value(.nebulaWeb, or: d.nebulaWeb),
            nebulaFloor: try c.value(.nebulaFloor, or: d.nebulaFloor),
            nebulaCeiling: try c.value(.nebulaCeiling, or: d.nebulaCeiling),
            nebulaColour: try c.value(.nebulaColour, or: d.nebulaColour),
            dustReddening: try c.value(.dustReddening, or: d.dustReddening),
            oldWidth: try c.value(.oldWidth, or: d.oldWidth),
            bulgeWidth: try c.value(.bulgeWidth, or: d.bulgeWidth),
            youngWidth: try c.value(.youngWidth, or: d.youngWidth),
            knotWidth: try c.value(.knotWidth, or: d.knotWidth),
            dustWidth: try c.value(.dustWidth, or: d.dustWidth),
            dustVolume: try c.value(.dustVolume, or: d.dustVolume),
            dustVolumeGlow: try c.value(.dustVolumeGlow, or: d.dustVolumeGlow),
            dustClouds: try c.value(.dustClouds, or: d.dustClouds),
            dustBubbles: try c.value(.dustBubbles, or: d.dustBubbles))
    }
}
