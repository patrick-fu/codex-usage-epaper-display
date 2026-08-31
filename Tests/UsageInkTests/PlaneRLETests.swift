import XCTest
@testable import UsageInk

final class PlaneRLETests: XCTestCase {
    func testRepeatAndLiteralRoundTripAndCodeBoundaries() throws {
        var plane = Data(repeating: 0x00, count: 130)
        plane.append(contentsOf: (0..<128).map { UInt8($0) })
        plane.append(Data(repeating: 0xAA, count: 3))
        plane.append(0x01)
        plane.append(0x02)
        XCTAssertEqual(plane.count, 263)

        let capacity = 8
        let chunks = PlaneRLE.encodeChunkConstrained(plane, chunkCapacity: capacity)
        XCTAssertFalse(chunks.isEmpty)
        var decoded = Data()
        for chunk in chunks {
            XCTAssertLessThanOrEqual(chunk.count, capacity)
            XCTAssertFalse(chunk.isEmpty)
            let part = try XCTUnwrap(PlaneRLE.decode(chunk))
            decoded.append(part)
        }
        XCTAssertEqual(decoded, plane)
        XCTAssertLessThan(chunks.reduce(0) { $0 + $1.count }, plane.count)
    }

    func testOneHundredThirtyByteRepeatStaysInsideOneChunk() throws {
        let plane = Data(repeating: 0x7F, count: 130) + Data(repeating: 0x00, count: 15_000 - 130)
        let chunks = PlaneRLE.encodeChunkConstrained(plane, chunkCapacity: 6)
        XCTAssertTrue(chunks.contains(where: { chunk in
            var index = chunk.startIndex
            while index < chunk.endIndex {
                let header = chunk[index]
                index = chunk.index(after: index)
                guard index < chunk.endIndex else { return false }
                let value = chunk[index]
                index = chunk.index(after: index)
                if header == (0x80 | UInt8(130 - 3)), value == 0x7F {
                    return true
                }
            }
            return false
        }))
        let decoded = try XCTUnwrap(PlaneRLE.decode(chunks.reduce(into: Data()) { $0.append($1) }))
        XCTAssertEqual(decoded, plane)
    }

    func testLiteralOneHundredTwentyEightFitsExactly() throws {
        let unique = Data((0..<128).map { UInt8($0) })
        let chunks = PlaneRLE.encodeChunkConstrained(unique, chunkCapacity: 129)
        XCTAssertEqual(chunks.count, 1)
        XCTAssertEqual(chunks[0].first, 127)
        XCTAssertEqual(chunks[0].count, 129)
        XCTAssertEqual(PlaneRLE.decode(chunks[0]), unique)
    }

    func testRawSelectedWhenRLEIsNotAdvertisedOrNotShorter() throws {
        let noisy = Data((0..<PlaneEncoder.planeByteCount).map { UInt8($0 & 0x7F == 0 ? 0x01 : UInt8($0 & 0x7F)) })
        let black = noisy
        let red = Data(noisy.reversed())
        let advertised = try XCTUnwrap(
            ImageTransferPlanner.plan(black: black, red: red, rleAdvertised: false, chunkCapacity: 20)
        )
        XCTAssertEqual(advertised.encoding, .raw)

        let incompressible = try XCTUnwrap(
            ImageTransferPlanner.plan(black: black, red: red, rleAdvertised: true, chunkCapacity: 20)
        )
        XCTAssertEqual(incompressible.encoding, .raw)
    }

    func testAdvertisedRLEIsUsedOnlyWhenChunkConstrainedStreamIsShorter() throws {
        let black = Data(repeating: 0x00, count: PlaneEncoder.planeByteCount)
        let red = Data(repeating: 0xFF, count: PlaneEncoder.planeByteCount)
        let planned = try XCTUnwrap(
            ImageTransferPlanner.plan(black: black, red: red, rleAdvertised: true, chunkCapacity: 18)
        )
        XCTAssertEqual(planned.encoding, .rle)
        let raw = try XCTUnwrap(
            ImageTransferPlanner.plan(black: black, red: red, rleAdvertised: false, chunkCapacity: 18)
        )
        XCTAssertLessThan(ImageTransferPlanner.wireLength(planned.chunks), ImageTransferPlanner.wireLength(raw.chunks))
    }

    func testRawRequiredIgnoresAdvertisedRLEAndPreservesPlaneOrderFlagsAndFlushes() throws {
        let black = Data(repeating: 0x00, count: PlaneEncoder.planeByteCount)
        let red = Data(repeating: 0xFF, count: PlaneEncoder.planeByteCount)

        let result = ImageTransferPlanner.plan(
            black: black,
            red: red,
            rleAdvertised: true,
            chunkCapacity: 18,
            policy: .rawRequired
        )
        guard case let .success(plan) = result else {
            return XCTFail("expected a raw transfer plan, got \(result)")
        }

        XCTAssertEqual(plan.encoding, .raw)
        let imageChunks = plan.chunks.dropLast()
        let blackChunks = imageChunks.prefix { $0.packet[1] & DisplayLinkUUIDs.writeImageFlagRed == 0 }
        let redChunks = imageChunks.dropFirst(blackChunks.count)
        XCTAssertFalse(blackChunks.isEmpty)
        XCTAssertFalse(redChunks.isEmpty)
        XCTAssertTrue(blackChunks.allSatisfy { $0.packet[1] & DisplayLinkUUIDs.writeImageFlagRLE == 0 })
        XCTAssertTrue(redChunks.allSatisfy { $0.packet[1] & DisplayLinkUUIDs.writeImageFlagRLE == 0 })
        XCTAssertEqual(blackChunks.first?.packet[1], DisplayLinkUUIDs.writeImageFlagFirst)
        XCTAssertEqual(redChunks.first?.packet[1], DisplayLinkUUIDs.writeImageFlagFirst | DisplayLinkUUIDs.writeImageFlagRed)
        XCTAssertTrue(blackChunks.last?.withResponse == true)
        XCTAssertTrue(redChunks.last?.withResponse == true)
        XCTAssertEqual(plan.chunks.last, PlannedImageChunk(
            packet: Data([DisplayLinkUUIDs.refreshOpcode]),
            withResponse: true,
            isRefresh: true
        ))
    }

    func testRLERequiredRejectsMissingAdvertisementOrInsufficientCapacity() {
        let black = Data(repeating: 0x00, count: PlaneEncoder.planeByteCount)
        let red = Data(repeating: 0xFF, count: PlaneEncoder.planeByteCount)

        XCTAssertEqual(
            ImageTransferPlanner.plan(
                black: black,
                red: red,
                rleAdvertised: false,
                chunkCapacity: 18,
                policy: .rleRequired
            ),
            .failure(.requiredRLEUnsupported)
        )
        XCTAssertEqual(
            ImageTransferPlanner.plan(
                black: black,
                red: red,
                rleAdvertised: true,
                chunkCapacity: 1,
                policy: .rleRequired
            ),
            .failure(.requiredRLEUnsupported)
        )
    }

    func testRLERequiredRejectsWireStreamEqualToRaw() throws {
        let equalWire = Data((0..<PlaneEncoder.planeByteCount).map { index in
            UInt8(index % 4 == 3 ? 0x01 : 0x00)
        })
        let raw = try XCTUnwrap(
            ImageTransferPlanner.plan(black: equalWire, red: equalWire, rleAdvertised: false, chunkCapacity: 20)
        )
        XCTAssertEqual(
            rleWireLength(black: equalWire, red: equalWire, chunkCapacity: 20),
            ImageTransferPlanner.wireLength(raw.chunks)
        )

        XCTAssertEqual(
            ImageTransferPlanner.plan(
                black: equalWire,
                red: equalWire,
                rleAdvertised: true,
                chunkCapacity: 20,
                policy: .rleRequired
            ),
            .failure(.requiredRLENotBeneficial)
        )
    }

    func testRLERequiredRejectsWireStreamLongerThanRaw() throws {
        let noisy = Data((0..<PlaneEncoder.planeByteCount).map { UInt8($0 & 0x7F == 0 ? 0x01 : UInt8($0 & 0x7F)) })
        let raw = try XCTUnwrap(
            ImageTransferPlanner.plan(black: noisy, red: Data(noisy.reversed()), rleAdvertised: false, chunkCapacity: 20)
        )
        XCTAssertGreaterThan(
            rleWireLength(black: noisy, red: Data(noisy.reversed()), chunkCapacity: 20),
            ImageTransferPlanner.wireLength(raw.chunks)
        )

        XCTAssertEqual(
            ImageTransferPlanner.plan(
                black: noisy,
                red: Data(noisy.reversed()),
                rleAdvertised: true,
                chunkCapacity: 20,
                policy: .rleRequired
            ),
            .failure(.requiredRLENotBeneficial)
        )
    }

    func testDiagnosticChartRLEIsBeneficialAtCommonChunkCapacities() throws {
        let planes = DisplayDiagnosticsChart.generate()

        for chunkCapacity in [18, 183] {
            let raw = try XCTUnwrap(ImageTransferPlanner.plan(
                black: planes.blackPlane,
                red: planes.redPlane,
                rleAdvertised: false,
                chunkCapacity: chunkCapacity
            ))
            let result = ImageTransferPlanner.plan(
                black: planes.blackPlane,
                red: planes.redPlane,
                rleAdvertised: true,
                chunkCapacity: chunkCapacity,
                policy: .rleRequired
            )
            guard case let .success(plan) = result else {
                return XCTFail("expected diagnostic chart RLE at capacity \(chunkCapacity), got \(result)")
            }
            XCTAssertEqual(plan.encoding, .rle)
            XCTAssertLessThan(
                ImageTransferPlanner.wireLength(plan.chunks),
                ImageTransferPlanner.wireLength(raw.chunks)
            )
        }
    }

    func testTypedPlanningFailuresDistinguishInvalidPlanesAndCapacity() {
        let valid = Data(repeating: 0xFF, count: PlaneEncoder.planeByteCount)

        XCTAssertEqual(
            ImageTransferPlanner.plan(
                black: Data(),
                red: valid,
                rleAdvertised: false,
                chunkCapacity: 18,
                policy: .adaptive
            ),
            .failure(.invalidPlaneSize)
        )
        XCTAssertEqual(
            ImageTransferPlanner.plan(
                black: valid,
                red: valid,
                rleAdvertised: false,
                chunkCapacity: 0,
                policy: .adaptive
            ),
            .failure(.invalidChunkCapacity)
        )
    }
}

private func rleWireLength(black: Data, red: Data, chunkCapacity: Int) -> Int {
    let chunks = PlaneRLE.encodeChunkConstrained(black, chunkCapacity: chunkCapacity)
        + PlaneRLE.encodeChunkConstrained(red, chunkCapacity: chunkCapacity)
    return chunks.reduce(1) { length, chunk in
        length + 2 + chunk.count
    }
}
