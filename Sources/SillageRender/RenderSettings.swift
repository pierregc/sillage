import SillageCore

#if canImport(simd)
    import simd
#endif

public struct RenderSettings: Sendable {
    public var width: Int
    public var height: Int
    /// Renders at this multiple of the output resolution, then box-filters down.
    public var supersample: Int
    /// Emission per particle, expressed per million particles. Normalising by count keeps a
    /// scene looking the same whether it runs at 500 000 particles or at 20 million.
    public var brightness: Float
    /// Optical depth per dust particle, expressed per million particles so a scene keeps the
    /// same column density whichever count it runs at.
    public var dustStrength: Float
    /// Number of foreground field stars.
    public var starCount: Int
    /// Point size of the field stars before their magnitude scaling.
    public var starSize: Float
    /// How many local interparticle spacings a particle's kernel spans. This is the whole of
    /// the softness control: it scales the stored length in the shader, so it costs nothing to
    /// change and never rebuilds the tree.
    public var smoothingScale: Float
    /// Smallest and largest kernel a particle may cover, in output pixels.
    public var minimumKernel: Float
    public var maximumKernel: Float
    public var bloomThreshold: Float
    public var bloomSoftKnee: Float
    public var bloomIntensity: Float
    public var bloomLevels: Int
    /// Strength of the logarithmic stretch applied before tone mapping. 0 disables it.
    public var stretch: Float
    /// 1 leaves colour untouched, above 1 pushes the two disks further apart in hue.
    public var saturation: Float
    /// How far above the disk's own level a core has to be before it reads as white. Raise it
    /// and a bright nucleus keeps falling off instead of flattening into a disc.
    public var whitePoint: Float
    /// Diffraction arms: 6 for a segmented mirror, 4 for a Cassegrain spider, 0 for none.
    public var spikeArms: Int
    public var spikeLength: Float
    public var spikeIntensity: Float
    public var spikePattern: RenderLook.SpikePattern
    public var spikeSharpness: Float
    /// Sky background and detector noise, both in linear signal units before tone mapping.
    public var skyLevel: Float
    /// Colour of the sky background, scaled by `skyLevel`.
    public var skyColour: SIMD3<Float>
    public var noiseLevel: Float
    /// How far the per-galaxy tint pulls the stars away from the colour their population
    /// implies. Zero is the physical answer; a little of it is what keeps stars torn out of
    /// one disk recognisable inside the other.
    public var galaxyTint: Float
    /// Radius in kpc of a black hole's dark dot, zero for none.
    public var holeShadow: Float = 0
    /// Stars a kernel covers in projection, 0 to size kernels from the 3D spacing alone.
    public var columnSmoothing: Float = 0
    /// Light kept by the compact bright minority, 1 as sampled.
    public var glint: Float = 1
    /// Share of the dust drawn as a web of filaments.
    public var dustWeb: Float = 0
    /// How hard the web is broken across its lanes, and how far in kpc it is thrown out of them.
    public var dustClumps: Float = 0
    public var dustSpurs: Float = 0
    /// Background galaxies behind the field stars.
    public var galaxyCount: Int = 0
    /// The deep sky drawn per pixel behind the dust (#512); nil, none.
    public var sky: SkyField?
    /// Triangular noise of this many 8-bit steps before the frame is written (#512); 0 none.
    public var dither: Float = 0
    /// How brightly the dust glows, and in what colour.
    public var dustGlow: Float = 0
    public var dustGlowColour = SIMD3<Float>(1, 0.26, 0.24)
    /// The young knots' HII regions: how bright, how wide in kpc and how long they last.
    public var nebulae: Float = 0
    public var nebulaSize: Float = 0.15
    public var nebulaMyr: Float = 5
    public var nebulaSizes: Float = 0
    public var nebulaStretch: Float = 0
    public var nebulaWeb: Float = 0
    public var nebulaFloor: Float = 0
    public var nebulaCeiling: Float = 0
    public var nebulaColour = SIMD3<Float>(1, 0.34, 0.30)
    /// How much more the dust takes from blue and green than from red.
    public var dustReddening: Float = 1
    /// Each population's kernel against the tree's: the old disk, the bulge, the young stars
    /// and the knots.
    public var oldWidth: Float = 1
    public var bulgeWidth: Float = 1
    public var youngWidth: Float = 1
    public var knotWidth: Float = 1
    /// The dust grains' kernels against the tree's.
    public var dustWidth: Float = 1
    /// The layers of the dust's volume along the view (#582), 0 for the four slabs, and the share
    /// of the dust in front of it that dims the dust's glow there.
    public var dustVolume: Float = 0
    public var dustVolumeGlow: Float = 0.3
    /// How much dust the take's gas bears as clouds drawn into that volume (#583), 0 for none.
    public var dustClouds: Float = 0
    public var dustBubbles: Float = 0
    /// Draws the raw look: plain points and one pass, instead of the splat, dust and post
    /// stages. Fixed for the renderer's life, since it decides which pipelines get built.
    public var plain: Bool

    public init(
        width: Int = 1920,
        height: Int = 1080,
        supersample: Int = 2,
        brightness: Float = 0.15,
        dustStrength: Float = 0.055,
        starCount: Int = 46000,
        starSize: Float = 1.15,
        smoothingScale: Float = 1.9,
        minimumKernel: Float = 1.1,
        maximumKernel: Float = 64,
        bloomThreshold: Float = 0.55,
        bloomSoftKnee: Float = 0.6,
        bloomIntensity: Float = 0.22,
        bloomLevels: Int = 6,
        stretch: Float = 18,
        saturation: Float = 2.8,
        whitePoint: Float = 4.5,
        spikeArms: Int = 6,
        spikeLength: Float = 72,
        spikeIntensity: Float = 0.38,
        spikePattern: RenderLook.SpikePattern = .even,
        spikeSharpness: Float = 0,
        skyLevel: Float = 0.0018,
        skyColour: SIMD3<Float> = RenderLook.blueSky,
        noiseLevel: Float = 0.0016,
        galaxyTint: Float = 0.35,
        plain: Bool = false
    ) {
        self.width = width
        self.height = height
        self.supersample = max(1, min(supersample, 4))
        self.brightness = brightness
        self.dustStrength = dustStrength
        self.starCount = starCount
        self.starSize = starSize
        self.smoothingScale = smoothingScale
        self.minimumKernel = minimumKernel
        self.maximumKernel = maximumKernel
        self.bloomThreshold = bloomThreshold
        self.bloomSoftKnee = bloomSoftKnee
        self.bloomIntensity = bloomIntensity
        self.bloomLevels = bloomLevels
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
        self.plain = plain
    }

    /// Everything a frame may change on its own, in one go. Resolution, supersampling, bloom
    /// levels and the starfield are deliberately absent: those own textures and buffers, and
    /// changing them means a new renderer. The look's arm persistence is the renderer's to
    /// keep: it goes into the disk frames, not into a setting.
    public mutating func apply(_ look: RenderLook) {
        brightness = look.brightness
        dustStrength = look.dustStrength
        smoothingScale = look.smoothingScale
        minimumKernel = look.minimumKernel
        maximumKernel = look.maximumKernel
        bloomThreshold = look.bloomThreshold
        bloomSoftKnee = look.bloomSoftKnee
        bloomIntensity = look.bloomIntensity
        stretch = look.stretch
        saturation = look.saturation
        whitePoint = look.whitePoint
        spikeArms = look.spikeArms
        spikeLength = look.spikeLength
        spikeIntensity = look.spikeIntensity
        spikePattern = look.spikePattern
        spikeSharpness = look.spikeSharpness
        skyLevel = look.skyLevel
        skyColour = look.skyColour
        noiseLevel = look.noiseLevel
        galaxyTint = look.galaxyTint
        holeShadow = look.holeShadow
        columnSmoothing = look.columnSmoothing
        glint = look.glint
        dustWeb = look.dustWeb
        dustClumps = look.dustClumps
        dustSpurs = look.dustSpurs
        dustGlow = look.dustGlow
        dustGlowColour = look.dustGlowColour
        nebulae = look.nebulae
        nebulaSize = look.nebulaSize
        nebulaMyr = look.nebulaMyr
        nebulaSizes = look.nebulaSizes
        nebulaStretch = look.nebulaStretch
        nebulaWeb = look.nebulaWeb
        nebulaFloor = look.nebulaFloor
        nebulaCeiling = look.nebulaCeiling
        nebulaColour = look.nebulaColour
        dustReddening = look.dustReddening
        oldWidth = look.oldWidth
        bulgeWidth = look.bulgeWidth
        youngWidth = look.youngWidth
        knotWidth = look.knotWidth
        dustWidth = look.dustWidth
        dustVolume = look.dustVolume
        dustVolumeGlow = look.dustVolumeGlow
        dustClouds = look.dustClouds
        dustBubbles = look.dustBubbles
        starSize = look.starSize
    }
}

extension RenderSettings {
    /// The dust's extinction per channel against its red (#478), and in `w` whether the shader
    /// takes it: at 1 it keeps its own constant, so a look that leaves it draws to the bit as
    /// before; otherwise the excess over red is scaled.
    public static func reddening(_ scale: Float) -> SIMD4<Float> {
        if scale == 1 { return SIMD4(1, 1.22, 1.52, 0) }
        let s = max(scale, 0)
        return SIMD4(1, 1 + 0.22 * s, 1 + 0.52 * s, 1)
    }
}
