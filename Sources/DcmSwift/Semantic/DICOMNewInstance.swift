import Foundation

/// What every instance made from outside DICOM shares: its patient and study,
/// taken from a context instance or new, its series, its dates, and the
/// character set its texts need.
enum DICOMNewInstance {
    /// Date and time in the DA and TM forms, in the current time zone.
    static func dateAndTime(_ date: Date) -> (day: String, time: String) {
        let parts = Calendar(identifier: .gregorian).dateComponents(in: TimeZone.current, from: date)
        return (String(format: "%04d%02d%02d", parts.year ?? 1970, parts.month ?? 1, parts.day ?? 1),
                String(format: "%02d%02d%02d", parts.hour ?? 0, parts.minute ?? 0, parts.second ?? 0))
    }

    /// Specific Character Set (0008,0005) ISO_IR 192 when a text, or a text of
    /// the context, holds characters outside ASCII.
    static func setCharacterSet(of dataSet: DataSet, texts: [String], context: DataSet?) {
        let copied = ["PatientName", "StudyDescription"].map { text($0, of: context) }
        if (texts + copied).contains(where: { $0.unicodeScalars.contains { $0.value > 0x7F } }) {
            _ = dataSet.set(value: "ISO_IR 192", forTagName: "SpecificCharacterSet")
        }
    }

    /// The Patient and General Study Modules: copied from `context`, an
    /// instance of the same patient and study, when given; otherwise a new
    /// study dated `day` and `time`, its patient attributes empty (Type 2).
    static func setPatientAndStudy(of dataSet: DataSet, context: DataSet?, day: String, time: String) {
        for name in ["PatientName", "PatientID", "PatientBirthDate", "PatientSex", "StudyDate", "StudyTime",
                     "ReferringPhysicianName", "StudyID", "AccessionNumber"] {
            _ = dataSet.set(value: text(name, of: context), forTagName: name)
        }
        if !text("StudyDescription", of: context).isEmpty {
            _ = dataSet.set(value: text("StudyDescription", of: context), forTagName: "StudyDescription")
        }
        _ = dataSet.set(value: context?.string(forTag: "StudyInstanceUID") ?? newUID(), forTagName: "StudyInstanceUID")
        if context == nil {
            _ = dataSet.set(value: day, forTagName: "StudyDate")
            _ = dataSet.set(value: time, forTagName: "StudyTime")
        }
    }

    static func text(_ name: String, of dataSet: DataSet?) -> String {
        dataSet?.element(forTagName: name)?.textValues?.first ?? ""
    }

    /// A UID derived from a UUID (PS3.5 B.2).
    static func newUID() -> String {
        "2.25." + DICOMDeidentifier.decimal(withUnsafeBytes(of: UUID().uuid) { Array($0) })
    }
}
