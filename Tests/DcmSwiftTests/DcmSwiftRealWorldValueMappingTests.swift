import XCTest
@testable import DcmSwift

/// The Real World Value Mapping Macro and object (PS3.3 C.7.6.16.2.11, A.46), on synthetic Data Sets.
final class DcmSwiftRealWorldValueMappingTests: XCTestCase {
    private func doubles(_ values: [Double]) -> Data {
        var data = Data()
        for value in values { withUnsafeBytes(of: value.bitPattern.littleEndian) { data.append(contentsOf: $0) } }
        return data
    }

    /// A linear mapping to g/ml, over stored values 0 to 4095.
    private func linear(_ builder: DICOMDataSetBuilder, in item: DataItem) {
        builder.set("LUTLabel", "SUVbw", in: item)
        builder.set("LUTExplanation", "Standardized Uptake Value body weight", in: item)
        builder.set("RealWorldValueFirstValueMapped", UInt16(0), vr: .US, in: item)
        builder.set("RealWorldValueLastValueMapped", UInt16(4095), vr: .US, in: item)
        builder.set("RealWorldValueSlope", doubles([0.002]), in: item)
        builder.set("RealWorldValueIntercept", doubles([0.5]), in: item)
        builder.code("MeasurementUnitsCodeSequence", DICOMCode("g/ml{SUVbw}", scheme: "UCUM", meaning: "Standardized Uptake Value body weight"), in: item)
        builder.sequence("QuantityDefinitionSequence", in: item, items: [{ (quantity: DataItem) in
            builder.set("ValueType", "CODE", in: quantity)
            builder.code("ConceptNameCodeSequence", DICOMCode("246205007", scheme: "SCT", meaning: "Quantity"), in: quantity)
            builder.code("ConceptCodeSequence", DICOMCode("126401", scheme: "DCM", meaning: "SUVbw"), in: quantity)
        }])
    }

    func testAStandaloneObjectGivesItsMappingsToTheImagesItNames() throws {
        let builder = DICOMDataSetBuilder()
        builder.set("SOPClassUID", DICOMRealWorldValueMappingObject.sopClassUID)
        builder.set("ContentLabel", "SUV")
        builder.sequence("ReferencedImageRealWorldValueMappingSequence", items: [{ (group: DataItem) in
            builder.sequence("RealWorldValueMappingSequence", in: group, items: [{ (item: DataItem) in self.linear(builder, in: item) }])
            builder.sequence("ReferencedImageSequence", in: group, items: [
                { (image: DataItem) in builder.set("ReferencedSOPInstanceUID", "1.2.1", in: image) },
                { (image: DataItem) in
                    builder.set("ReferencedSOPInstanceUID", "1.2.2", in: image)
                    builder.set("ReferencedFrameNumber", ["2"], in: image)
                },
            ])
        }])
        let object = try XCTUnwrap(DICOMRealWorldValueMappingObject(dataSet: builder.finish()))
        XCTAssertEqual(object.contentLabel, "SUV")
        XCTAssertEqual(object.referencedSOPInstanceUIDs, ["1.2.1", "1.2.2"])
        let mapping = try XCTUnwrap(object.mappings(for: "1.2.1").first)
        XCTAssertEqual(mapping.label, "SUVbw")
        XCTAssertEqual(mapping.unitText, "g/ml{SUVbw}")
        XCTAssertEqual(mapping.quantity?.meaning, "SUVbw")
        XCTAssertFalse(mapping.isTable)
        XCTAssertEqual(try XCTUnwrap(mapping.value(ofStored: 1000)), 2.5, accuracy: 1e-9)
        // Outside the stored values mapped, no value.
        XCTAssertNil(mapping.value(ofStored: 5000))
        XCTAssertNil(mapping.value(ofStored: -1))
        // The second image, for its second frame alone; another image, never.
        XCTAssertEqual(object.mappings(for: "1.2.2", frame: 1).count, 1)
        XCTAssertTrue(object.mappings(for: "1.2.2", frame: 0).isEmpty)
        XCTAssertTrue(object.mappings(for: "1.2.9").isEmpty)
    }

    func testATableMapsEachStoredValueOfItsRange() throws {
        let builder = DICOMDataSetBuilder()
        builder.set("SOPClassUID", "1.2.840.10008.5.1.4.1.1.4")
        builder.sequence("RealWorldValueMappingSequence", items: [{ (item: DataItem) in
            builder.set("LUTLabel", "T1", in: item)
            builder.set("RealWorldValueFirstValueMapped", UInt16(10), vr: .US, in: item)
            builder.set("RealWorldValueLastValueMapped", UInt16(12), vr: .US, in: item)
            builder.set("RealWorldValueLUTData", self.doubles([100, 250.5, 400]), in: item)
            builder.code("MeasurementUnitsCodeSequence", DICOMCode("ms", scheme: "UCUM", meaning: "millisecond"), in: item)
        }, { (item: DataItem) in
            // Neither a slope nor a table: it maps nothing, and is left out.
            builder.set("LUTLabel", "EMPTY", in: item)
        }])
        let dataSet = builder.finish()
        XCTAssertNil(DICOMRealWorldValueMappingObject(dataSet: dataSet))
        let mappings = DICOMRealWorldValueMapping.mappings(of: dataSet)
        XCTAssertEqual(mappings.map(\.label), ["T1"])
        let table = mappings[0]
        XCTAssertTrue(table.isTable)
        XCTAssertEqual(table.value(ofStored: 10), 100)
        XCTAssertEqual(table.value(ofStored: 11), 250.5)
        XCTAssertEqual(table.value(ofStored: 12), 400)
        XCTAssertNil(table.value(ofStored: 13))
        XCTAssertEqual(table.unitText, "ms")
    }

    func testTheMappingOfAFrameComesBeforeTheSharedOneAndTheTopLevel() throws {
        func mapping(_ builder: DICOMDataSetBuilder, _ label: String, slope: Double) -> (DataItem) -> Void {
            { item in
                builder.set("LUTLabel", label, in: item)
                builder.set("RealWorldValueSlope", self.doubles([slope]), in: item)
                builder.set("RealWorldValueIntercept", self.doubles([0]), in: item)
            }
        }
        let builder = DICOMDataSetBuilder()
        builder.set("SOPClassUID", "1.2.840.10008.5.1.4.1.1.4.1")
        builder.sequence("RealWorldValueMappingSequence", items: [mapping(builder, "TOP", slope: 1)])
        builder.sequence("SharedFunctionalGroupsSequence", items: [{ (shared: DataItem) in
            builder.sequence("RealWorldValueMappingSequence", in: shared, items: [mapping(builder, "SHARED", slope: 2)])
        }])
        builder.sequence("PerFrameFunctionalGroupsSequence", items: [
            { (frame: DataItem) in builder.set("StackID", "1", in: frame) },
            { (frame: DataItem) in
                builder.sequence("RealWorldValueMappingSequence", in: frame, items: [mapping(builder, "FRAME", slope: 3)])
            },
        ])
        let dataSet = builder.finish()
        XCTAssertEqual(DICOMRealWorldValueMapping.mappings(of: dataSet, frame: 0).map(\.label), ["SHARED"])
        XCTAssertEqual(DICOMRealWorldValueMapping.mappings(of: dataSet, frame: 1).map(\.label), ["FRAME"])
        XCTAssertEqual(DICOMRealWorldValueMapping.mappings(of: dataSet, frame: 1).first?.value(ofStored: 4), 12)
        // Every stored value is mapped when the Item gives no range.
        XCTAssertEqual(DICOMRealWorldValueMapping.mappings(of: dataSet, frame: 0).first?.value(ofStored: -7), -14)
    }
}
