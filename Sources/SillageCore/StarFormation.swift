#if canImport(simd)
    import simd
#else
    import Foundation
#endif

/// Turning gas into stars, and what the result looks like while it is young.
///
/// There is no gas here, so this is a stand-in and says so. What it does reproduce is the
/// thing an encounter is watched for: a galaxy's new stars appear where its material has been
/// compressed, which in a merger means the nucleus at coalescence and the knots along a
/// bridge, and they announce themselves for a few million years and then stop.
///
/// What it replaces was decorative. The HII regions were placed by the sampler and then lit by
/// the *painted* spiral pattern, so the pink knots followed a texture rather than the physics,
/// sat wherever the sampler had left them an orbit earlier, and never appeared anywhere new
/// however violently the galaxy was disturbed.
public enum StarFormation {
    /// Megayears a star-forming region keeps a nebula lit inside it.
    ///
    /// Not the life of one HII region, which is the eight megayears its O stars live. What is
    /// drawn red is a place a few hundred parsecs across that is forming stars, and such a
    /// place keeps a nebula somewhere inside it for as long as the gas concentration feeding
    /// it survives — one to a few hundred megayears.
    ///
    /// The number is set against the rate the thing is watched at, which makes it a rendering
    /// decision as much as a physical one. Four steps a frame at sixty frames a second is
    /// thirty-seven megayears of simulation every second of wall clock, so at twenty-five a
    /// knot came and went inside two thirds of a second, and the red a fresh galaxy opens with
    /// drained by a factor of ten over its first sixty megayears — under two seconds. That is
    /// exactly the "tons of pink and then suddenly nothing" a viewer reported. At a hundred
    /// and fifty a region takes four seconds to swell and fade.
    ///
    /// This used to be bounded by `youngestSampledMyr`, because anything young enough counted
    /// as ionised and that included the disk. It is not any more: only gas can glow, and the
    /// shader tests the component for it.
    public static let ionisedMyr: Float = 150

    /// Megayears a region takes to reach full brightness.
    ///
    /// A knot used to arrive at once, at its brightest, in the frame its gas crossed the
    /// threshold. Nothing lights up like that, and at thirty-seven megayears of simulation a
    /// second it reads as a hard pop rather than as something switching on. Rising over this
    /// constant gives it about fifty megayears to swell, which is a second and a half.
    ///
    /// It also takes the peak down: the product of a rise and a decay never reaches one, and
    /// at twenty-five against a hundred and fifty it tops out at 0.62 of what a bare decay
    /// gave. That is part of asking for less red, not an accident to be normalised away.
    public static let ionisingRiseMyr: Float = 25

    /// How much of a knot's colour is Halpha at its brightest.
    ///
    /// Below one the knots read as stars with a nebula around them rather than as pure line
    /// emission. Purely a rendering decision — it moves no rate and no age, so the physics
    /// above is untouched and only the picture is dialled.
    public static let ionisedStrength: Float = 0.8

    /// Youngest age the initial conditions place anything at, in megayears.
    ///
    /// A particle stands for tens of thousands of stars, so it is never truly coeval, and a
    /// power law with no floor is a trap: ages drawn uniformly to zero would put most of a
    /// galaxy's light into a few hundred particles and the disk reads as a field of glints
    /// rather than as a disk. Measured that way once already. Anything younger than this comes
    /// from the star formation rule during the run, where it is meant to stand out.
    public static let youngestSampledMyr: Float = 60

    /// Oldest and youngest a disk gets, in megayears, from its centre to its edge. Disks form
    /// inside out, so the outskirts are the young part.
    public static let diskOldestMyr: Float = 12000
    public static let diskEdgeOldestMyr: Float = 3000
    /// A bulge is old everywhere and was made quickly.
    public static let bulgeAgeMyr: ClosedRange<Float> = 10000...12500

    /// Megayears the sampler spreads its seeded knots over.
    ///
    /// This and `GalaxyConfig.starFormingFraction` are one setting in two halves, and what they
    /// have to satisfy is arithmetic rather than taste: a galaxy has to *open* on the population
    /// its own star formation will go on to sustain, or the first thing anyone sees is that
    /// population collapsing to the real one.
    ///
    /// It was collapsing by a factor of nineteen. The knots were spread over sixty megayears
    /// against a window of twenty-five, so seventeen hundred of them arrived lit, while the
    /// rate the disk sustains keeps about ninety alight. The spread is four ionised lifetimes
    /// now, so the seeded ages look like what a constant rate leaves behind, and their number
    /// is that rate times that window.
    public static let seedSpreadMyr: Float = 600

    /// Star formation efficiency per free-fall time.
    ///
    /// The free-fall time goes as one over the square root of density, so the rate per unit
    /// gas mass follows the square root of it and the rate per unit volume follows the
    /// three-halves power. That is Schmidt's law, and it is the whole of the rule here.
    ///
    /// The observed efficiency is a percent or two, and this is deliberately below it. That
    /// number belongs to the dense molecular phase, on the free-fall time *of a cloud*; what
    /// is available here is the free-fall time of the mean density of a whole leaf, which is
    /// far longer, over gas that is mostly not in the star-forming phase at all. Using the
    /// observed value against a mean-density free-fall time gave a depletion time of 950 Myr
    /// against the two to three gigayears a real disk shows, and an isolated disk that burned
    /// four fifths of its gas in six hundred megayears. Calibrated instead against what a
    /// quiescent disk actually does: 1.2 Gyr, measured on the control run.
    public static let efficiency: Float = 0.002

    /// Density below which nothing forms, in code units of mass per cubic kiloparsec.
    ///
    /// Real star formation has a threshold — below a surface density of about ten solar masses
    /// a square parsec a disk forms almost nothing — and without one every particle in the
    /// outskirts slowly turns into a knot and the whole disk lights up evenly, which is the
    /// opposite of what an encounter should show.
    public static let thresholdDensity: Float = 0.03

    /// How much harder gas forms stars when it is being compressed, per unit of convergence
    /// measured against its own free-fall rate.
    ///
    /// Without this there is no starburst at all, which is the one thing an encounter is
    /// watched for. Density alone consumes the densest gas first, so a merger arrives at its
    /// pericentre with the nucleus already spent and the rate only ever falling. A real merger
    /// bursts because tidal torques drive fresh gas inward and shock it; the inflow is not
    /// modelled here, but the shock is visible in the flow itself.
    public static let compressionBoost: Float = 3

    /// Convergence a leaf has to exceed, in units of its own free-fall rate, before any of it
    /// counts as a shock.
    ///
    /// The estimator is a least-squares velocity gradient over sixteen particles, so it is
    /// noisy, and taking only the converging half of it rectifies that noise into a rate
    /// everywhere. With no floor a quiescent disk burned ninety-six per cent of its gas before
    /// the encounter even arrived. The noise sits at order unity — a disk in equilibrium has
    /// its dispersion over its scale height comparable to its own free-fall rate — so the
    /// floor has to sit above that, and only material converging faster than it falls counts.
    ///
    /// Fifteen let something else through, and it took a control run with the whole term
    /// switched off to see it. A sampled disk is not born in equilibrium: its clumps collapse
    /// and it settles over its first few hundred megayears, and that settling converges hard
    /// enough to clear a floor of fifteen. So the rate opened seven times above what the disk
    /// sustains and fell all the way back — measured over two gigayears, 7108 knots in the
    /// first window against 930 in the last, while the gas fell by only a factor of 1.7. The
    /// decline was never gas running out. With the term off entirely the rate is flat, 1514
    /// through 1624 to 1363, and that is what said the transient was the whole of it.
    ///
    /// Swept against the two things that matter at once — how much of its rate a quiet disk
    /// still has after nine hundred megayears, and how far a merger's rises above where it
    /// started:
    ///
    ///     floor  15   holds 0.48   bursts 2.65
    ///     floor  45   holds 0.80   bursts 2.53
    ///     floor 100   holds 0.96   bursts 1.56
    ///
    /// A hundred buys the last of the constancy by giving up the encounter, which is the one
    /// thing the term exists for.
    public static let compressionFloor: Float = 45

    /// When an old spheroid's stars formed. A bulge is old everywhere and was made quickly,
    /// so there is no gradient to draw from — only the width of the burst.
    public static func oldFormation(roll: Float) -> Float {
        let span = bulgeAgeMyr.upperBound - bulgeAgeMyr.lowerBound
        return -(bulgeAgeMyr.lowerBound + span * min(max(roll, 0), 1))
            / Float(Physics.megayearsPerTimeUnit)
    }

    /// Timescale over which a disk's star formation dies away, at its centre and at its edge,
    /// in megayears.
    ///
    /// A disk builds from the inside out, so the middle ran through its gas early and the
    /// outskirts are still going. Written as a declining exponential, which is the standard
    /// way to say that and the thing the ages are actually drawn from now.
    ///
    /// What was here before drew ages uniformly between a floor and an oldest, which is a
    /// *constant* rate of star formation at every radius. With a light per unit mass that
    /// falls steeply with age the young tail then dominates the light everywhere, and it did:
    /// measured, the disk was light-weighted at 396 Myr in the middle and 297 Myr three scale
    /// lengths out. No gradient, and a blue young disk laid over a red bulge — high red and
    /// high blue with nothing in the green, which is the one colour no star can be, and is
    /// exactly the magenta the picture had.
    public static let decayInnerMyr: Float = 1_800
    public static let decayOuterMyr: Float = 9_000

    /// Share of an arm's stars drawn from the recent past instead, and how far back that
    /// reaches. An arm is where the last few hundred megayears of star formation happened, and
    /// this is the whole of why an arm is bluer than the disk it sits in.
    public static let armYoungShare: Float = 0.40
    public static let armYoungMyr: Float = 900

    /// How far back a disk with none of its recent star formation kept has its youngest stars.
    public static let quietYoungestMyr: Float = 1_000

    /// When a particle sampled at this radius and this close to an arm formed, in code units
    /// before t = 0. `recent` is the share kept of the recent star formation: under 1 the arms
    /// make that much less and the youngest age moves towards `quietYoungestMyr`, the ages
    /// above it closing up under the disk's oldest.
    public static func sampledFormation(
        edge: Float, armProximity: Float, roll: Float, recent: Float = 1
    ) -> Float {
        let reach = min(max(edge, 0), 1)
        let kept = min(max(recent, 0), 1)
        let arm = min(max(armProximity, 0), 1) * kept
        let span = diskOldestMyr - (diskOldestMyr - diskEdgeOldestMyr) * reach
        var age: Float
        if roll < armYoungShare * arm {
            // On an arm, and drawn from what the arm has just made. Rescaled so the draw is
            // still one uniform number: the sampler hands over exactly one per particle and
            // taking a second would shift every later draw in the galaxy.
            let inner = roll / max(armYoungShare * arm, 1e-6)
            age = youngestSampledMyr + (armYoungMyr - youngestSampledMyr) * inner
        } else {
            let inner = (roll - armYoungShare * arm) / max(1 - armYoungShare * arm, 1e-6)
            // Time since this disk started forming stars, drawn from a declining exponential
            // truncated at the disk's own age; the lookback age is what is left of the span.
            let decay = decayInnerMyr + (decayOuterMyr - decayInnerMyr) * reach
            let cut = exp(-span / decay)
            let since = -decay * log(max(1 - min(max(inner, 0), 1) * (1 - cut), 1e-9))
            age = max(span - since, youngestSampledMyr)
        }
        if kept < 1 {
            let floor = youngestSampledMyr + (quietYoungestMyr - youngestSampledMyr) * (1 - kept)
            age =
                floor
                + (age - youngestSampledMyr) * max(span - floor, 0) / max(span - youngestSampledMyr, 1)
        }
        return -age / Float(Physics.megayearsPerTimeUnit)
    }

    /// The share of a knot's light still coming out in Halpha at this age.
    public static func ionised(ageMyr: Float) -> Float {
        ageMyr < 0 ? 0 : exp(-ageMyr / ionisedMyr)
    }
}

/// How a scene shares its star formation between the gas's density and its compression (#542).
/// Absent from a scene, the rule of `StarFormation` as every scene always ran, to the bit.
///
/// The rate per free-fall time is `densityShare + compressionBoost * compression`: Schmidt's law
/// at `densityShare` 1, a rate driven by where the gas converges at 0, as a shock-driven rule
/// (Barnes 2004) has it. In the Antennae the density term puts the knots in the two nuclei, where
/// the sticky gas piles up, and Hubble's picture has them along the arcs and between the nuclei.
public struct StarFormationRule: Codable, Sendable, Equatable {
    /// The weight of the density term: 1 is Schmidt's law, 0 leaves only the compression.
    public var densityShare: Float = 1
    /// How much harder gas forms stars when it converges, as `StarFormation.compressionBoost`.
    public var compressionBoost: Float = StarFormation.compressionBoost
    /// The convergence that counts as a shock, as `StarFormation.compressionFloor`.
    public var compressionFloor: Float = StarFormation.compressionFloor
    /// The density below which nothing forms, as `StarFormation.thresholdDensity` (#561). A wide
    /// disk whose gas is thin outside its centre forms nothing along its outer arms at the
    /// usual threshold, where NGC 2207 has its blue clusters.
    public var thresholdDensity: Float = StarFormation.thresholdDensity
    /// Gas particles a cell must hold for the density to be read on the gas alone (#561): the
    /// unformed gas of the smallest tree cell around a leaf that holds this many, over that
    /// cell's volume, in place of the leaf's stars and gas over the leaf's. 0, the usual, reads
    /// the leaf. A leaf is as small as the stars make it, so its density follows the stellar
    /// disk and peaks at the nucleus; the gas's own density follows the gas, whose ridges are
    /// the arms.
    public var gasCell: Int = 0
    /// The width of a cluster of stars born together, in kpc (#570). 0, the usual, forms each
    /// gas particle on its own draw: an arm's young stars then bead along its lane one by one.
    /// Over 0, space is cut into cubes this wide and a cube forms the gas near its centre in
    /// one step, as often as keeps every particle's chance: the same stars a megayear, in
    /// clumps under this width.
    public var cluster: Float = 0
    /// The most particles a cluster forms, about (#570): where the gas is dense enough for a
    /// cube to form more, the cubes are halved until it does not. 0, any number: a nucleus,
    /// whose cubes hold thousands, then forms in bursts of hundreds.
    public var clusterStars: Int = 0

    public init(
        densityShare: Float = 1, compressionBoost: Float = StarFormation.compressionBoost,
        compressionFloor: Float = StarFormation.compressionFloor,
        thresholdDensity: Float = StarFormation.thresholdDensity, gasCell: Int = 0,
        cluster: Float = 0, clusterStars: Int = 0
    ) {
        self.densityShare = densityShare
        self.compressionBoost = compressionBoost
        self.compressionFloor = compressionFloor
        self.thresholdDensity = thresholdDensity
        self.gasCell = gasCell
        self.cluster = cluster
        self.clusterStars = clusterStars
    }

    private enum CodingKeys: String, CodingKey {
        case densityShare, compressionBoost, compressionFloor, thresholdDensity, gasCell, cluster
        case clusterStars
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        densityShare = try c.decodeIfPresent(Float.self, forKey: .densityShare) ?? 1
        compressionBoost =
            try c.decodeIfPresent(Float.self, forKey: .compressionBoost) ?? StarFormation.compressionBoost
        compressionFloor =
            try c.decodeIfPresent(Float.self, forKey: .compressionFloor) ?? StarFormation.compressionFloor
        thresholdDensity =
            try c.decodeIfPresent(Float.self, forKey: .thresholdDensity) ?? StarFormation.thresholdDensity
        gasCell = try c.decodeIfPresent(Int.self, forKey: .gasCell) ?? 0
        cluster = try c.decodeIfPresent(Float.self, forKey: .cluster) ?? 0
        clusterStars = try c.decodeIfPresent(Int.self, forKey: .clusterStars) ?? 0
    }

    /// The threshold, the gas cell and the cluster are written only when a scene sets them, so
    /// a rule saved before #561 reads and writes as it did.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(densityShare, forKey: .densityShare)
        try c.encode(compressionBoost, forKey: .compressionBoost)
        try c.encode(compressionFloor, forKey: .compressionFloor)
        if thresholdDensity != StarFormation.thresholdDensity {
            try c.encode(thresholdDensity, forKey: .thresholdDensity)
        }
        if gasCell != 0 { try c.encode(gasCell, forKey: .gasCell) }
        if cluster != 0 { try c.encode(cluster, forKey: .cluster) }
        if clusterStars != 0 { try c.encode(clusterStars, forKey: .clusterStars) }
    }
}
