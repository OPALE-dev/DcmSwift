//
//  DICOMPETSUV.swift
//  DcmSwift
//
//  The Standardized Uptake Value of a PET image by body weight (SUVbw):
//  the activity concentration of a pixel, in Bq/ml, divided by the
//  activity injected for each gram of the patient, decayed to the time
//  the pixels are corrected to (PS3.3 C.8.9.1 PET Series, C.8.9.2 PET
//  Isotope, C.8.9.4 PET Image). An entry missing or inconsistent refuses
//  the calculation and is named: nothing is guessed. A value of analysis,
//  whose entries stay readable; not for diagnostic use.
//

import Foundation

/// What turns the Bq/ml of a PET series into SUVbw, and the entries it was made of.
public struct DICOMPETSUV: Sendable, Equatable {
    /// Why no SUV is calculated.
    public enum Refusal: Error, Equatable, Sendable, CustomStringConvertible {
        /// Units (0054,1001) is not BQML: its value, nil when absent.
        case units(String?)
        /// Corrected Image (0028,0051) lacks ATTN or DECY: those missing.
        case notCorrected(missing: [String])
        /// Decay Correction (0054,1102) is neither START nor ADMIN: its value, nil when absent.
        case decayCorrection(String?)
        /// An attribute is absent or empty: its keyword.
        case missing(String)
        /// An attribute cannot be used: its keyword and its value.
        case invalid(String, String)
        /// The radiopharmaceutical starts after the series does.
        case startsAfterSeries

        public var description: String {
            switch self {
            case .units(let units): "Units (0054,1001) is \(units ?? "absent"), not BQML"
            case .notCorrected(let missing): "Corrected Image (0028,0051) lacks \(missing.joined(separator: " and "))"
            case .decayCorrection(let value): "Decay Correction (0054,1102) is \(value ?? "absent"), neither START nor ADMIN"
            case .missing(let keyword): "\(keyword) is absent"
            case .invalid(let keyword, let value): "\(keyword) is \(value)"
            case .startsAfterSeries: "the radiopharmaceutical starts after the series"
            }
        }
    }

    /// Patient's Weight (0010,1030), in kilograms.
    public let weight: Double
    /// Radionuclide Total Dose (0018,1074), in becquerels, at the start of the radiopharmaceutical.
    public let totalDose: Double
    /// Radionuclide Half Life (0018,1075), in seconds.
    public let halfLife: Double
    /// Decay Correction (0054,1102): START, the pixels corrected to the
    /// start of the series, or ADMIN, to the administration.
    public let decayCorrection: String
    /// The seconds from the start of the radiopharmaceutical to the Series
    /// Date and Time (0008,0021), (0008,0031); nil when the pixels are
    /// corrected to the administration, where it does not count.
    public let elapsed: Double?

    /// The dose at the time the pixels are corrected to, in becquerels.
    public var decayedDose: Double {
        elapsed.map { totalDose * pow(2, -$0 / halfLife) } ?? totalDose
    }

    /// SUVbw of 1 Bq/ml, in g/ml: the weight in grams over the decayed dose.
    public var factor: Double { weight * 1000 / decayedDose }

    /// SUVbw of an activity concentration.
    ///
    /// - Parameter concentration: in Bq/ml.
    public func suv(_ concentration: Double) -> Double { concentration * factor }

    public init(weight: Double, totalDose: Double, halfLife: Double, decayCorrection: String = "START", elapsed: Double?) {
        self.weight = weight
        self.totalDose = totalDose
        self.halfLife = halfLife
        self.decayCorrection = decayCorrection
        self.elapsed = elapsed
    }

    /// Reads the entries of a PET image.
    ///
    /// - Parameter dataSet: an image of the series.
    /// - Throws: the first entry that refuses the calculation.
    public init(dataSet: DataSet) throws(Refusal) {
        func text(_ keyword: String) -> String? {
            // As written in the file: a date or a time is not read as a moment of this Mac.
            let value = (dataSet.element(forTagName: keyword)?.decodedTexts?.joined(separator: "\\") ?? dataSet.string(forTag: keyword))?
                .trimmingCharacters(in: CharacterSet(charactersIn: " \0"))
            return value.flatMap { $0.isEmpty ? nil : $0 }
        }
        func positive(_ keyword: String, _ value: String?) throws(Refusal) -> Double {
            guard let value else { throw .missing(keyword) }
            guard let number = Double(value), number > 0, number.isFinite else { throw .invalid(keyword, value) }
            return number
        }
        let units = text("Units")
        guard units == "BQML" else { throw .units(units) }
        let corrections = Set((text("CorrectedImage") ?? "").split(separator: "\\").map { $0.trimmingCharacters(in: .whitespaces) })
        let missing = ["ATTN", "DECY"].filter { !corrections.contains($0) }
        guard missing.isEmpty else { throw .notCorrected(missing: missing) }
        let correction = text("DecayCorrection")
        guard let correction, ["START", "ADMIN"].contains(correction) else { throw .decayCorrection(correction) }
        weight = try positive("PatientWeight", text("PatientWeight"))
        guard let item = (dataSet.element(forTagName: "RadiopharmaceuticalInformationSequence") as? DataSequence)?.items.first else {
            throw .missing("RadiopharmaceuticalInformationSequence")
        }
        func inItem(_ keyword: String) -> String? {
            let value = item.element(withName: keyword)?.decodedTexts?.first?.trimmingCharacters(in: CharacterSet(charactersIn: " \0"))
            return value.flatMap { $0.isEmpty ? nil : $0 }
        }
        totalDose = try positive("RadionuclideTotalDose", inItem("RadionuclideTotalDose"))
        halfLife = try positive("RadionuclideHalfLife", inItem("RadionuclideHalfLife"))
        decayCorrection = correction
        guard correction == "START" else {
            elapsed = nil
            return
        }
        guard let seriesDate = text("SeriesDate") else { throw .missing("SeriesDate") }
        guard let seriesTime = text("SeriesTime") else { throw .missing("SeriesTime") }
        guard let series = Self.seconds(date: seriesDate, time: seriesTime) else { throw .invalid("SeriesTime", seriesDate + seriesTime) }
        let start: Double
        if let dateTime = inItem("RadiopharmaceuticalStartDateTime") {
            guard dateTime.count >= 10, let seconds = Self.seconds(date: String(dateTime.prefix(8)), time: String(dateTime.dropFirst(8))) else {
                throw .invalid("RadiopharmaceuticalStartDateTime", dateTime)
            }
            start = seconds
        } else if let time = inItem("RadiopharmaceuticalStartTime") {
            // A time alone is of the day of the series: one later than the series is refused, not moved to the day before.
            guard let seconds = Self.seconds(date: seriesDate, time: time) else { throw .invalid("RadiopharmaceuticalStartTime", time) }
            start = seconds
        } else {
            throw .missing("RadiopharmaceuticalStartDateTime")
        }
        guard start <= series else { throw .startsAfterSeries }
        elapsed = series - start
    }

    /// The seconds of a DA and a TM (or the time of a DT, its offset from
    /// UTC left out: both times of one calculation are read the same way).
    static func seconds(date: String, time: String) -> Double? {
        let time = time.split(whereSeparator: { $0 == "+" || $0 == "-" }).first.map(String.init) ?? ""
        guard date.count == 8, let year = Int(date.prefix(4)), let month = Int(date.dropFirst(4).prefix(2)), let day = Int(date.suffix(2)),
              time.count >= 2, let hour = Int(time.prefix(2)), hour < 24 else { return nil }
        let rest = time.dropFirst(2)
        var minute = 0, second = 0.0
        if rest.count >= 2 {
            guard let value = Int(rest.prefix(2)), value < 60 else { return nil }
            minute = value
            let tail = rest.dropFirst(2)
            if !tail.isEmpty {
                guard let value = Double(tail), value < 61 else { return nil }
                second = value
            }
        } else if !rest.isEmpty {
            return nil
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        guard let midnight = calendar.date(from: DateComponents(year: year, month: month, day: day)) else { return nil }
        return midnight.timeIntervalSinceReferenceDate + Double(hour * 3600 + minute * 60) + second
    }
}
