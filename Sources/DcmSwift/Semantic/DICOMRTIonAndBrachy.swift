import Foundation

/// The axis of a beam in the patient: IEC 61217 gantry and patient support
/// angles carried into the patient coordinate system (PS3.3 C.7.6.2.1.1,
/// C.8.8.14.8, C.8.8.25.6).
public enum DICOMRTBeamGeometry {
    /// The unit direction from the source toward the isocenter, in the
    /// patient coordinate system.
    ///
    /// The source lies on +Z of the IEC Fixed system at gantry 0, and turns
    /// clockwise seen from the foot of the couch facing the gantry; the
    /// patient support turns about the vertical axis, counterclockwise seen
    /// from above. Table top pitch and roll, Gantry Pitch Angle and eccentric
    /// rotation are not applied.
    ///
    /// - Parameters:
    ///   - gantryAngle: Gantry Angle (300A,011E), in degrees.
    ///   - patientSupportAngle: Patient Support Angle (300A,0122), in degrees.
    ///   - patientPosition: Patient Position (0018,5100): HFS, HFP, FFS or FFP.
    /// - Returns: nil for another Patient Position (decubitus, sitting).
    public static func direction(gantryAngle: Double, patientSupportAngle: Double = 0, patientPosition: String) -> [Double]? {
        let g = gantryAngle * .pi / 180, c = patientSupportAngle * .pi / 180
        // From the source to the isocenter, in IEC Fixed.
        let fixed = (x: -sin(g), y: 0.0, z: -cos(g))
        // In the patient support system, turned by the support angle about Z.
        let s = (x: cos(c) * fixed.x + sin(c) * fixed.y, y: -sin(c) * fixed.x + cos(c) * fixed.y, z: fixed.z)
        let d: [Double]
        switch patientPosition.trimmingCharacters(in: .whitespaces).uppercased() {
        case "HFS": d = [s.x, -s.z, s.y]
        case "HFP": d = [-s.x, s.z, s.y]
        case "FFS": d = [-s.x, -s.z, -s.y]
        case "FFP": d = [s.x, s.z, -s.y]
        default: return nil
        }
        // Exact zeros rather than rounding errors.
        return d.map { abs($0) < 1e-12 ? 0 : $0 }
    }

    /// The point a distance before the isocenter along a direction: the source
    /// at the Source-Axis Distance.
    ///
    /// - Parameters:
    ///   - isocenter: Isocenter Position, in millimeters.
    ///   - direction: From ``direction(gantryAngle:patientSupportAngle:patientPosition:)``.
    ///   - distance: In millimeters.
    public static func point(before isocenter: [Double], along direction: [Double], distance: Double) -> [Double] {
        zip(isocenter, direction).map { $0 - $1 * distance }
    }
}


/// An RT Ion Plan (PS3.3 A.49, C.8.8.25 to C.8.8.27): ion beams with their
/// devices, control points and scan spots, and fraction groups.
public struct DICOMRTIonPlan: Sendable {
    /// The RT Ion Plan Storage SOP Class.
    public static let sopClassUID = "1.2.840.10008.5.1.4.1.1.481.8"

    /// A scan spot: its position at the isocenter plane in the IEC Gantry
    /// system, in millimeters, and its meterset weight.
    public struct Spot: Sendable, Equatable {
        public let x: Double
        public let y: Double
        public let weight: Double
    }

    public struct ControlPoint: Sendable {
        public let index: Int
        /// Cumulative Meterset Weight (300A,0134).
        public let cumulativeMetersetWeight: Double?
        /// Nominal Beam Energy (300A,0114), in MeV per nucleon.
        public let nominalEnergy: Double?
        public let gantryAngle: Double?
        /// Patient Support Angle (300A,0122).
        public let couchAngle: Double?
        /// Isocenter Position (300A,012C), in millimeters.
        public let isocenter: [Double]
        /// Scan Spot Tune ID (300A,0390).
        public let scanSpotTuneID: String?
        /// Scan Spot Position Map (300A,0394) with Scan Spot Meterset Weights (300A,0396).
        public let spots: [Spot]
        /// Scanning Spot Size (300A,0398): the full widths at half maximum, in millimeters.
        public let spotSize: [Double]
        /// Number of Paintings (300A,039A).
        public let numberOfPaintings: Int?
    }

    /// A device in the beam line: its ID and type.
    public struct Device: Sendable, Equatable {
        public let id: String
        public let type: String?
    }

    /// The control points of a beam at one energy, in order.
    public struct EnergyLayer: Sendable {
        public let energy: Double?
        /// Indexes in ``Beam/controlPoints``.
        public let controlPoints: [Int]
        /// The spots of a meterset weight above zero.
        public let spots: [Spot]
        /// The cumulative meterset weight the layer adds.
        public let metersetWeight: Double
    }

    public struct Beam: Sendable {
        public let number: Int
        public let name: String?
        public let description: String?
        /// Beam Type (300A,00C4): STATIC or DYNAMIC.
        public let type: String?
        /// Radiation Type (300A,00C6): PROTON, NEUTRON or ION.
        public let radiationType: String?
        /// Radiation Mass Number, Atomic Number, Charge State (300A,0302, 0304, 0306) of an ION beam.
        public let massNumber: Int?
        public let atomicNumber: Int?
        public let chargeState: Int?
        /// Scan Mode (300A,0308): NONE, UNIFORM, MODULATED, MODULATED_SPEC.
        public let scanMode: String?
        public let treatmentMachine: String?
        /// Primary Dosimeter Unit (300A,00B3): MU or NP.
        public let primaryDosimeterUnit: String?
        /// Virtual Source-Axis Distances (300A,030A), in millimeters.
        public let virtualSourceAxisDistances: [Double]
        /// Snout ID of the Snout Sequence (300A,030C).
        public let snouts: [String]
        public let rangeShifters: [Device]
        public let lateralSpreadingDevices: [Device]
        public let rangeModulators: [Device]
        /// Number of Blocks (300A,00F0), else the Items of the Ion Block Sequence.
        public let blocks: Int
        /// Number of Compensators (300A,00E0), else the Items of the Ion Range Compensator Sequence.
        public let compensators: Int
        public let finalCumulativeMetersetWeight: Double?
        public let controlPoints: [ControlPoint]
        /// Beam Meterset (300A,0086) of the first Fraction Group referencing it.
        public let meterset: Double?
        /// Patient Position of the Patient Setup the beam references.
        public let patientPosition: String?

        /// The control points grouped by energy, in order.
        public var energyLayers: [EnergyLayer] {
            var layers: [EnergyLayer] = []
            var start = 0
            while start < controlPoints.count {
                var end = start
                while end + 1 < controlPoints.count, controlPoints[end + 1].nominalEnergy == controlPoints[start].nominalEnergy { end += 1 }
                let points = Array(controlPoints[start...end])
                let spots = points.flatMap(\.spots).filter { $0.weight > 0 }
                let weight: Double
                if let first = points.first?.cumulativeMetersetWeight, let last = points.last?.cumulativeMetersetWeight, end > start {
                    weight = last - first
                } else {
                    weight = spots.reduce(0) { $0 + $1.weight }
                }
                layers.append(EnergyLayer(energy: controlPoints[start].nominalEnergy, controlPoints: Array(start...end),
                                          spots: spots, metersetWeight: weight))
                start = end + 1
            }
            return layers
        }

        /// The lowest and highest Nominal Beam Energy.
        public var energyRange: ClosedRange<Double>? {
            let energies = controlPoints.compactMap(\.nominalEnergy)
            guard let low = energies.min(), let high = energies.max() else { return nil }
            return low...high
        }

        /// The spots of a meterset weight above zero, over every control point.
        public var spotCount: Int { controlPoints.reduce(0) { $0 + $1.spots.filter { $0.weight > 0 }.count } }
    }

    public let label: String
    public let name: String?
    public let date: String?
    /// RT Plan Geometry (300A,000C).
    public let geometry: String?
    public let frameOfReferenceUID: String?
    public let referencedStructureSetUID: String?
    /// The highest Target Prescription Dose (300A,0026), in Gy.
    public let prescriptionDose: Double?
    public let fractionGroups: [DICOMRTPlan.FractionGroup]
    public let beams: [Beam]
    /// What deviates from the IOD, read as far as it goes.
    public let issues: [String]

    /// Reads an RT Ion Plan; nil for another SOP Class.
    ///
    /// - Parameter dataSet: The data set of the instance.
    public init?(dataSet: DataSet) {
        let root = RTAttributes(dataSet.datasetElements)
        guard root.text("SOPClassUID") == Self.sopClassUID else { return nil }
        var issues: [String] = []
        label = root.text("RTPlanLabel") ?? ""
        name = root.text("RTPlanName")
        date = root.text("RTPlanDate")
        geometry = root.text("RTPlanGeometry")
        frameOfReferenceUID = root.text("FrameOfReferenceUID")
        referencedStructureSetUID = root.items("ReferencedStructureSetSequence").first?.text("ReferencedSOPInstanceUID")
        prescriptionDose = DICOMRTPlan.prescription(root)
        let read = DICOMRTPlan.fractionGroups(root)
        fractionGroups = read.groups
        let positions = DICOMRTPlan.patientPositions(root)
        if root.element("IonBeamSequence") == nil { issues.append("No Ion Beam Sequence (300A,03A2)") }
        var beams: [Beam] = []
        for (offset, beam) in root.items("IonBeamSequence").enumerated() {
            guard let number = beam.integer("BeamNumber") else {
                issues.append("Ion Beam \(offset + 1): no Beam Number, left out")
                continue
            }
            beams.append(Self.beam(beam, number: number, meterset: read.metersets[number],
                                   position: beam.integer("ReferencedPatientSetupNumber").flatMap { positions[$0] }, issues: &issues))
        }
        self.beams = beams
        let numbers = Set(beams.map(\.number))
        for group in fractionGroups {
            for number in group.beamNumbers where !numbers.contains(number) {
                issues.append("Fraction Group \(group.number) references beam \(number), not in the Ion Beam Sequence")
            }
        }
        self.issues = issues
    }

    public func beam(_ number: Int) -> Beam? { beams.first { $0.number == number } }

    private static func devices(_ beam: RTAttributes, _ sequence: String, id: String, type: String) -> [Device] {
        beam.items(sequence).map { Device(id: $0.text(id) ?? "", type: $0.text(type)) }
    }

    private static func beam(_ beam: RTAttributes, number: Int, meterset: Double?, position: String?, issues: inout [String]) -> Beam {
        let label = "Ion Beam \(number)"
        let shifters = devices(beam, "RangeShifterSequence", id: "RangeShifterID", type: "RangeShifterType")
        let spreading = devices(beam, "LateralSpreadingDeviceSequence", id: "LateralSpreadingDeviceID", type: "LateralSpreadingDeviceType")
        let modulators = devices(beam, "RangeModulatorSequence", id: "RangeModulatorID", type: "RangeModulatorType")
        for (count, devices, name) in [("NumberOfRangeShifters", shifters, "Range Shifter"),
                                       ("NumberOfLateralSpreadingDevices", spreading, "Lateral Spreading Device"),
                                       ("NumberOfRangeModulators", modulators, "Range Modulator")] {
            if let declared = beam.integer(count), declared != devices.count {
                issues.append("\(label): \(declared) \(name)s declared, \(devices.count) Items")
            }
        }
        let radiation = beam.text("RadiationType")
        if radiation == "ION", beam.integer("RadiationAtomicNumber") == nil {
            issues.append("\(label): ION radiation without Radiation Atomic Number (300A,0304)")
        }
        // Control points inherit unchanged values from the previous one (C.8.8.25.7).
        var gantry: Double?, couch: Double?, energy: Double?, isocenter: [Double] = [], tune: String?, size: [Double] = []
        var paintings: Int?
        let sequence = beam.items("IonControlPointSequence")
        if sequence.isEmpty { issues.append("\(label): no Ion Control Point Sequence (300A,03A8)") }
        if let declared = beam.integer("NumberOfControlPoints"), declared != sequence.count {
            issues.append("\(label): \(declared) control points declared, \(sequence.count) Items")
        }
        let points = sequence.enumerated().map { offset, point -> ControlPoint in
            gantry = point.number("GantryAngle") ?? gantry
            couch = point.number("PatientSupportAngle") ?? couch
            energy = point.number("NominalBeamEnergy") ?? energy
            tune = point.text("ScanSpotTuneID") ?? tune
            let sizes = point.numbers("ScanningSpotSize")
            if !sizes.isEmpty { size = sizes }
            paintings = point.integer("NumberOfPaintings") ?? paintings
            let position = point.numbers("IsocenterPosition")
            if !position.isEmpty { isocenter = position }
            let index = point.integer("ControlPointIndex") ?? offset
            let map = point.numbers("ScanSpotPositionMap"), weights = point.numbers("ScanSpotMetersetWeights")
            var spots: [Spot] = []
            if !map.isEmpty || !weights.isEmpty {
                if map.count % 2 != 0 {
                    issues.append("\(label), control point \(index): Scan Spot Position Map of \(map.count) values, not pairs")
                }
                if map.count / 2 != weights.count {
                    issues.append("\(label), control point \(index): \(map.count / 2) spot positions, \(weights.count) meterset weights")
                }
                if let declared = point.integer("NumberOfScanSpotPositions"), declared != map.count / 2 {
                    issues.append("\(label), control point \(index): \(declared) scan spot positions declared, \(map.count / 2) in the map")
                }
                spots = (0..<min(map.count / 2, weights.count)).map { Spot(x: map[$0 * 2], y: map[$0 * 2 + 1], weight: weights[$0]) }
            }
            return ControlPoint(index: index, cumulativeMetersetWeight: point.number("CumulativeMetersetWeight"),
                                nominalEnergy: energy, gantryAngle: gantry, couchAngle: couch, isocenter: isocenter,
                                scanSpotTuneID: tune, spots: spots, spotSize: size, numberOfPaintings: paintings)
        }
        let final = beam.number("FinalCumulativeMetersetWeight")
        if let final, let last = points.last?.cumulativeMetersetWeight, abs(final - last) > 1e-6 * max(1, abs(final)) {
            issues.append("\(label): Final Cumulative Meterset Weight \(final), last control point \(last)")
        }
        let scan = beam.text("ScanMode")
        if scan?.hasPrefix("MODULATED") == true, !points.contains(where: { !$0.spots.isEmpty }) {
            issues.append("\(label): Scan Mode \(scan ?? "") without a Scan Spot Position Map")
        }
        return Beam(number: number, name: beam.text("BeamName"), description: beam.text("BeamDescription"), type: beam.text("BeamType"),
                    radiationType: radiation, massNumber: beam.integer("RadiationMassNumber"),
                    atomicNumber: beam.integer("RadiationAtomicNumber"), chargeState: beam.integer("RadiationChargeState"),
                    scanMode: scan, treatmentMachine: beam.text("TreatmentMachineName"),
                    primaryDosimeterUnit: beam.text("PrimaryDosimeterUnit"),
                    virtualSourceAxisDistances: beam.numbers("VirtualSourceAxisDistances"),
                    snouts: beam.items("SnoutSequence").compactMap { $0.text("SnoutID") },
                    rangeShifters: shifters, lateralSpreadingDevices: spreading, rangeModulators: modulators,
                    blocks: beam.integer("NumberOfBlocks") ?? beam.items("IonBlockSequence").count,
                    compensators: beam.integer("NumberOfCompensators") ?? beam.items("IonRangeCompensatorSequence").count,
                    finalCumulativeMetersetWeight: final, controlPoints: points, meterset: meterset, patientPosition: position)
    }
}


/// A brachytherapy RT Plan (PS3.3 A.20, C.8.8.15): its sources, its
/// application setups with their channels, and their dwell positions.
public struct DICOMRTBrachyPlan: Sendable {
    public struct Source: Sendable {
        public let number: Int
        /// Source Type (300A,0214): POINT, LINE, CYLINDER, SPHERE.
        public let type: String?
        public let isotope: String?
        /// Source Isotope Half Life (300A,0228), in days.
        public let halfLife: Double?
        /// Reference Air Kerma Rate (300A,022A), in µGy·h⁻¹ at 1 m, else Source Strength (300A,022B).
        public let airKermaRate: Double?
        /// Source Strength Units (300A,0229) when Source Strength is read.
        public let strengthUnits: String?
        /// Source Strength Reference Date and Time (300A,022C, 300A,022E), read in UTC.
        public let referenceDate: Date?
        public let manufacturer: String?
        public let modelID: String?

        /// The strength decayed from its reference date to a date; nil without
        /// a strength, a half life or a reference date.
        ///
        /// - Parameter date: The date to decay to, such as the plan's.
        public func airKermaRate(at date: Date) -> Double? {
            guard let airKermaRate, let halfLife, halfLife > 0, let referenceDate else { return nil }
            let days = date.timeIntervalSince(referenceDate) / 86_400
            return airKermaRate * pow(2, -days / halfLife)
        }
    }

    public struct ControlPoint: Sendable {
        public let index: Int
        /// Control Point Relative Position (300A,02D2), in millimeters along the channel.
        public let relativePosition: Double?
        /// Control Point 3D Position (300A,02D4), in the patient.
        public let position: [Double]?
        /// Cumulative Time Weight (300A,02D6).
        public let cumulativeTimeWeight: Double?
    }

    /// A place the source stays, and for how long.
    public struct DwellPosition: Sendable {
        public let relativePosition: Double?
        public let position: [Double]?
        /// In seconds; nil when the channel has no total time.
        public let time: Double?
        /// The time weight it takes.
        public let weight: Double
    }

    public struct Channel: Sendable {
        public let number: Int
        public let sourceApplicatorID: String?
        /// Source Movement Type (300A,0288): STEPWISE, FIXED, OSCILLATING, UNIDIRECTIONAL.
        public let sourceMovementType: String?
        public let referencedSourceNumber: Int?
        /// Channel Total Time (300A,0286), in seconds.
        public let totalTime: Double?
        public let length: Double?
        public let finalCumulativeTimeWeight: Double?
        public let controlPoints: [ControlPoint]
        public let dwellPositions: [DwellPosition]

        /// The 3D positions of the control points in order: the path of the source.
        public var path: [[Double]] { controlPoints.compactMap(\.position) }
        public var dwellTime: Double? {
            let times = dwellPositions.compactMap(\.time)
            return times.isEmpty ? nil : times.reduce(0, +)
        }
    }

    public struct ApplicationSetup: Sendable {
        public let number: Int
        public let name: String?
        /// Application Setup Type (300A,0232): FLETCHER_SUIT, HENSCHKE, …
        public let type: String?
        /// Total Reference Air Kerma (300A,0250), in µGy at 1 m.
        public let totalReferenceAirKerma: Double?
        public let channels: [Channel]
    }

    public let label: String
    public let name: String?
    public let date: String?
    /// RT Plan Date and Time, read in UTC.
    public let planDate: Date?
    /// Brachy Treatment Technique (300A,0200): INTRALUMENARY, INTRACAVITARY, INTERSTITIAL, …
    public let technique: String?
    /// Brachy Treatment Type (300A,0202): MANUAL, HDR, MDR, LDR, PDR.
    public let treatmentType: String
    public let frameOfReferenceUID: String?
    public let referencedStructureSetUID: String?
    public let prescriptionDose: Double?
    /// The Number of Fractions Planned of each Fraction Group.
    public let fractionsPlanned: [Int]
    public let sources: [Source]
    public let setups: [ApplicationSetup]
    /// What deviates from the IOD, read as far as it goes.
    public let issues: [String]

    public var channels: [Channel] { setups.flatMap(\.channels) }

    /// Reads a brachytherapy RT Plan: an RT Plan with Brachy Treatment Type
    /// or an Application Setup Sequence; nil for any other.
    ///
    /// - Parameter dataSet: The data set of the instance.
    public init?(dataSet: DataSet) {
        let root = RTAttributes(dataSet.datasetElements)
        guard root.text("SOPClassUID") == DICOMRTPlan.sopClassUID,
              root.element("BrachyTreatmentType") != nil || root.element("ApplicationSetupSequence") != nil else { return nil }
        var issues: [String] = []
        label = root.text("RTPlanLabel") ?? ""
        name = root.text("RTPlanName")
        date = root.text("RTPlanDate")
        planDate = Self.date(root.text("RTPlanDate"), root.text("RTPlanTime"))
        technique = root.text("BrachyTreatmentTechnique")
        let type = root.text("BrachyTreatmentType")
        if type == nil { issues.append("No Brachy Treatment Type (300A,0202)") }
        treatmentType = type ?? ""
        frameOfReferenceUID = root.text("FrameOfReferenceUID")
        referencedStructureSetUID = root.items("ReferencedStructureSetSequence").first?.text("ReferencedSOPInstanceUID")
        prescriptionDose = DICOMRTPlan.prescription(root)
        fractionsPlanned = root.items("FractionGroupSequence").compactMap { $0.integer("NumberOfFractionsPlanned") }
        sources = root.items("SourceSequence").enumerated().map { offset, source in
            let kerma = source.number("ReferenceAirKermaRate")
            return Source(number: source.integer("SourceNumber") ?? offset + 1, type: source.text("SourceType"),
                          isotope: source.text("SourceIsotopeName"), halfLife: source.number("SourceIsotopeHalfLife"),
                          airKermaRate: kerma ?? source.number("SourceStrength"),
                          strengthUnits: kerma == nil ? source.text("SourceStrengthUnits") : nil,
                          referenceDate: Self.date(source.text("SourceStrengthReferenceDate"), source.text("SourceStrengthReferenceTime")),
                          manufacturer: source.text("SourceManufacturer"), modelID: source.text("SourceModelID"))
        }
        if sources.isEmpty { issues.append("No Source Sequence (300A,0210)") }
        let numbers = Set(sources.map(\.number))
        setups = root.items("ApplicationSetupSequence").enumerated().map { offset, setup in
            let number = setup.integer("ApplicationSetupNumber") ?? offset + 1
            let channels = setup.items("ChannelSequence").enumerated().map { index, channel in
                Self.channel(channel, number: channel.integer("ChannelNumber") ?? index + 1, setup: number, issues: &issues)
            }
            for channel in channels {
                if let source = channel.referencedSourceNumber, !numbers.contains(source) {
                    issues.append("Application Setup \(number), channel \(channel.number): source \(source) not in the Source Sequence")
                }
            }
            return ApplicationSetup(number: number, name: setup.text("ApplicationSetupName"), type: setup.text("ApplicationSetupType"),
                                    totalReferenceAirKerma: setup.number("TotalReferenceAirKerma"), channels: channels)
        }
        if setups.isEmpty { issues.append("No Application Setup Sequence (300A,0230)") }
        self.issues = issues
    }

    private static func channel(_ channel: RTAttributes, number: Int, setup: Int, issues: inout [String]) -> Channel {
        let label = "Application Setup \(setup), channel \(number)"
        let points = channel.items("BrachyControlPointSequence").enumerated().map { offset, point in
            let position = point.numbers("ControlPoint3DPosition")
            return ControlPoint(index: point.integer("ControlPointIndex") ?? offset,
                                relativePosition: point.number("ControlPointRelativePosition"),
                                position: position.count == 3 ? position : nil,
                                cumulativeTimeWeight: point.number("CumulativeTimeWeight"))
        }
        if let declared = channel.integer("NumberOfControlPoints"), declared != points.count {
            issues.append("\(label): \(declared) control points declared, \(points.count) Items")
        }
        let total = channel.number("ChannelTotalTime")
        var final = channel.number("FinalCumulativeTimeWeight")
        if final == nil, !points.isEmpty {
            issues.append("\(label): no Final Cumulative Time Weight (300A,02C8), the last control point's taken")
            final = points.last?.cumulativeTimeWeight
        }
        let weights = points.map { $0.cumulativeTimeWeight ?? 0 }
        if zip(weights, weights.dropFirst()).contains(where: { $1 < $0 }) {
            issues.append("\(label): Cumulative Time Weight decreases")
        }
        // The source dwells where consecutive control points share a position
        // (C.8.8.15.7): the time weight between them, times the channel time over the final weight.
        var dwells: [DwellPosition] = []
        var start = 0
        while start < points.count {
            var end = start
            while end + 1 < points.count, Self.samePlace(points[end + 1], points[start]) { end += 1 }
            let weight = weights[end] - weights[start]
            if weight > 0 {
                let time = total.flatMap { total in final.flatMap { $0 > 0 ? total * weight / $0 : nil } }
                dwells.append(DwellPosition(relativePosition: points[start].relativePosition, position: points[start].position,
                                            time: time, weight: weight))
            }
            start = end + 1
        }
        if total == nil, !dwells.isEmpty { issues.append("\(label): no Channel Total Time (300A,0286), dwell times unknown") }
        return Channel(number: number, sourceApplicatorID: channel.text("SourceApplicatorID"),
                       sourceMovementType: channel.text("SourceMovementType"),
                       referencedSourceNumber: channel.integer("ReferencedSourceNumber"), totalTime: total,
                       length: channel.number("ChannelLength"), finalCumulativeTimeWeight: final, controlPoints: points,
                       dwellPositions: dwells)
    }

    /// Two control points at the same place: the same relative position, else the same 3D position within 0.01 mm.
    private static func samePlace(_ a: ControlPoint, _ b: ControlPoint) -> Bool {
        if let p = a.relativePosition, let q = b.relativePosition { return abs(p - q) < 1e-6 }
        if let p = a.position, let q = b.position { return zip(p, q).allSatisfy { abs($0 - $1) < 0.01 } }
        return false
    }

    /// A DA and a TM value as a date in UTC: offsets are not applied.
    static func date(_ day: String?, _ time: String?) -> Date? {
        guard let day = day?.trimmingCharacters(in: .whitespaces), day.count == 8,
              let year = Int(day.prefix(4)), let month = Int(day.dropFirst(4).prefix(2)), let date = Int(day.suffix(2)) else { return nil }
        var components = DateComponents(timeZone: TimeZone(identifier: "UTC"), year: year, month: month, day: date)
        let digits = (time ?? "").trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ":", with: "")
        let whole = digits.split(separator: ".").first.map(String.init) ?? ""
        if whole.count >= 2 { components.hour = Int(whole.prefix(2)) }
        if whole.count >= 4 { components.minute = Int(whole.dropFirst(2).prefix(2)) }
        if whole.count >= 6 { components.second = Int(whole.dropFirst(4).prefix(2)) }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar.date(from: components)
    }
}


/// An RT Beams or RT Ion Beams Treatment Record (PS3.3 A.29, A.50, C.8.8.21,
/// C.8.8.26): the meterset delivered for each beam of a session against the one specified.
public struct DICOMRTBeamsTreatmentRecord: Sendable {
    /// The RT Beams Treatment Record Storage SOP Class.
    public static let sopClassUID = "1.2.840.10008.5.1.4.1.1.481.4"
    /// The RT Ion Beams Treatment Record Storage SOP Class.
    public static let ionSOPClassUID = "1.2.840.10008.5.1.4.1.1.481.9"

    public struct Beam: Sendable {
        /// Referenced Beam Number (300C,0006) of the plan.
        public let number: Int?
        public let name: String?
        public let radiationType: String?
        /// Specified Primary Meterset (3008,0032).
        public let specifiedMeterset: Double?
        /// Delivered Primary Meterset (3008,0036).
        public let deliveredMeterset: Double?
        /// Treatment Termination Status (3008,002A): NORMAL, OPERATOR, MACHINE, UNKNOWN.
        public let terminationStatus: String?
        /// Current Fraction Number (3008,0022).
        public let fraction: Int?
        /// Treatment Delivery Type (300A,00CE): TREATMENT, CONTINUATION, …
        public let deliveryType: String?
        /// The Items of the (Ion) Control Point Delivery Sequence.
        public let controlPointsDelivered: Int
        /// Treatment Control Point Date (3008,0024) of the first control point
        /// delivered, else the Treatment Date (3008,0250) of the record.
        public let treatmentDate: String?

        /// The meterset delivered over the one specified.
        public var deliveredFraction: Double? {
            guard let specifiedMeterset, specifiedMeterset > 0, let deliveredMeterset else { return nil }
            return deliveredMeterset / specifiedMeterset
        }
    }

    public let isIon: Bool
    /// The plan the record references (Referenced RT Plan Sequence, 300C,0002).
    public let referencedPlanUID: String?
    public let beams: [Beam]
    /// What deviates from the IOD, read as far as it goes.
    public let issues: [String]

    /// Reads a treatment record of beams; nil for another SOP Class.
    ///
    /// - Parameter dataSet: The data set of the instance.
    public init?(dataSet: DataSet) {
        let root = RTAttributes(dataSet.datasetElements)
        let sopClass = root.text("SOPClassUID")
        guard sopClass == Self.sopClassUID || sopClass == Self.ionSOPClassUID else { return nil }
        isIon = sopClass == Self.ionSOPClassUID
        var issues: [String] = []
        referencedPlanUID = root.items("ReferencedRTPlanSequence").first?.text("ReferencedSOPInstanceUID")
        let sequence = isIon ? "TreatmentSessionIonBeamSequence" : "TreatmentSessionBeamSequence"
        if root.element(sequence) == nil { issues.append("No \(isIon ? "Treatment Session Ion Beam Sequence (3008,0021)" : "Treatment Session Beam Sequence (3008,0020)")") }
        let deliveries = isIon ? "IonControlPointDeliverySequence" : "ControlPointDeliverySequence"
        let treatmentDate = root.text("TreatmentDate")
        beams = root.items(sequence).enumerated().map { offset, beam in
            let number = beam.integer("ReferencedBeamNumber")
            if number == nil { issues.append("Session beam \(offset + 1): no Referenced Beam Number (300C,0006)") }
            let delivered = beam.number("DeliveredPrimaryMeterset"), specified = beam.number("SpecifiedPrimaryMeterset")
            if delivered == nil { issues.append("Session beam \(offset + 1): no Delivered Primary Meterset (3008,0036)") }
            let points = beam.items(deliveries)
            return Beam(number: number, name: beam.text("BeamName"), radiationType: beam.text("RadiationType"),
                        specifiedMeterset: specified, deliveredMeterset: delivered,
                        terminationStatus: beam.text("TreatmentTerminationStatus"), fraction: beam.integer("CurrentFractionNumber"),
                        deliveryType: beam.text("TreatmentDeliveryType"), controlPointsDelivered: points.count,
                        treatmentDate: points.lazy.compactMap { $0.text("TreatmentControlPointDate") }.first ?? treatmentDate)
        }
        self.issues = issues
    }

    /// Each beam of the record with the Beam Meterset of the plan's beam it references.
    ///
    /// - Parameter metersets: The Beam Meterset of each beam of the plan, by beam number.
    public func planned(_ metersets: [Int: Double]) -> [(beam: Beam, planned: Double?)] {
        beams.map { ($0, $0.number.flatMap { metersets[$0] }) }
    }
}
