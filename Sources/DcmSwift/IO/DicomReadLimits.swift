import Foundation

/// Resource limits applied while decoding an untrusted DICOM byte stream.
/// Increase individual limits for exceptionally large, trusted objects.
public struct DicomReadLimits: Equatable {
    public var maximumElementValueLength: Int
    public var maximumElementCount: Int
    public var maximumSequenceDepth: Int
    public var maximumItemCount: Int
    public var maximumPixelFragmentCount: Int
    public var maximumInflatedDataSetLength: Int
    /// How far past an unreadable Data Element the next plausible one is
    /// looked for, in bytes, when ``DicomInputStream/resynchronizes`` is set:
    /// the search is linear in this length, whatever the size of the file.
    public var maximumResynchronizationLength: Int
    /// How many times reading may resume in one data set.
    public var maximumResynchronizationCount: Int

    public init(
        maximumElementValueLength: Int = 1_073_741_824,
        maximumElementCount: Int = 1_000_000,
        maximumSequenceDepth: Int = 64,
        maximumItemCount: Int = 1_000_000,
        maximumPixelFragmentCount: Int = 1_000_000,
        maximumInflatedDataSetLength: Int = 2_147_483_648,
        maximumResynchronizationLength: Int = 1_048_576,
        maximumResynchronizationCount: Int = 64
    ) {
        self.maximumElementValueLength = max(0, maximumElementValueLength)
        self.maximumElementCount = max(0, maximumElementCount)
        self.maximumSequenceDepth = max(0, maximumSequenceDepth)
        self.maximumItemCount = max(0, maximumItemCount)
        self.maximumPixelFragmentCount = max(0, maximumPixelFragmentCount)
        self.maximumInflatedDataSetLength = max(0, maximumInflatedDataSetLength)
        self.maximumResynchronizationLength = max(0, maximumResynchronizationLength)
        self.maximumResynchronizationCount = max(0, maximumResynchronizationCount)
    }
}
