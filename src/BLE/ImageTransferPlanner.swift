import Foundation

enum ImageEncoding: Sendable, Equatable {
    case raw
    case rle
}

enum ImageEncodingPolicy: Sendable, Equatable {
    case adaptive
    case rawRequired
    case rleRequired
}

struct PlannedImageChunk: Sendable, Equatable {
    var packet: Data
    var withResponse: Bool
    var isRefresh: Bool
}

struct ImageTransferPlan: Sendable, Equatable {
    var encoding: ImageEncoding
    var chunks: [PlannedImageChunk]
}

enum ImageTransferPlanningFailure: Error, Sendable, Equatable {
    case invalidPlaneSize
    case invalidChunkCapacity
    case requiredRLEUnsupported
    case requiredRLENotBeneficial
}

enum ImageTransferPlanningResult: Sendable, Equatable {
    case success(ImageTransferPlan)
    case failure(ImageTransferPlanningFailure)
}

enum ImageTransferPlanner {
    static func negotiatedCapacity(
        firmwareMTU: Int,
        withoutResponseLimit: Int,
        withResponseLimit: Int
    ) -> Int {
        min(firmwareMTU - 2, withoutResponseLimit - 2, withResponseLimit - 2)
    }

    static func plan(
        black: Data,
        red: Data,
        rleAdvertised: Bool,
        chunkCapacity: Int
    ) -> (encoding: ImageEncoding, chunks: [PlannedImageChunk])? {
        guard case let .success(plan) = plan(
            black: black,
            red: red,
            rleAdvertised: rleAdvertised,
            chunkCapacity: chunkCapacity,
            policy: .adaptive
        ) else {
            return nil
        }
        return (plan.encoding, plan.chunks)
    }

    static func plan(
        black: Data,
        red: Data,
        rleAdvertised: Bool,
        chunkCapacity: Int,
        policy: ImageEncodingPolicy
    ) -> ImageTransferPlanningResult {
        guard black.count == PlaneEncoder.planeByteCount,
              red.count == PlaneEncoder.planeByteCount else {
            return .failure(.invalidPlaneSize)
        }
        guard chunkCapacity >= 1 else {
            return .failure(.invalidChunkCapacity)
        }

        let raw = packets(
            blackChunks: splitRaw(black, chunkCapacity: chunkCapacity),
            redChunks: splitRaw(red, chunkCapacity: chunkCapacity),
            rle: false
        )

        if policy == .rawRequired {
            return .success(ImageTransferPlan(encoding: .raw, chunks: raw))
        }

        guard rleAdvertised, chunkCapacity >= 2 else {
            if policy == .rleRequired {
                return .failure(.requiredRLEUnsupported)
            }
            return .success(ImageTransferPlan(encoding: .raw, chunks: raw))
        }

        let rleBlack = PlaneRLE.encodeChunkConstrained(black, chunkCapacity: chunkCapacity)
        let rleRed = PlaneRLE.encodeChunkConstrained(red, chunkCapacity: chunkCapacity)
        guard !rleBlack.isEmpty, !rleRed.isEmpty else {
            if policy == .rleRequired {
                return .failure(.requiredRLEUnsupported)
            }
            return .success(ImageTransferPlan(encoding: .raw, chunks: raw))
        }

        let rle = packets(blackChunks: rleBlack, redChunks: rleRed, rle: true)
        if wireLength(rle) < wireLength(raw) {
            return .success(ImageTransferPlan(encoding: .rle, chunks: rle))
        }
        if policy == .rleRequired {
            return .failure(.requiredRLENotBeneficial)
        }
        return .success(ImageTransferPlan(encoding: .raw, chunks: raw))
    }

    static func wireLength(_ chunks: [PlannedImageChunk]) -> Int {
        chunks.reduce(0) { $0 + $1.packet.count }
    }

    private static func splitRaw(_ plane: Data, chunkCapacity: Int) -> [Data] {
        var chunks: [Data] = []
        var start = 0
        while start < plane.count {
            let end = min(start + chunkCapacity, plane.count)
            chunks.append(plane.subdata(in: start..<end))
            start = end
        }
        return chunks
    }

    private static func packets(
        blackChunks: [Data],
        redChunks: [Data],
        rle: Bool
    ) -> [PlannedImageChunk] {
        var result: [PlannedImageChunk] = []
        result.append(contentsOf: planePackets(blackChunks, red: false, rle: rle))
        result.append(contentsOf: planePackets(redChunks, red: true, rle: rle))
        result.append(
            PlannedImageChunk(
                packet: Data([DisplayLinkUUIDs.refreshOpcode]),
                withResponse: true,
                isRefresh: true
            )
        )
        return result
    }

    private static func planePackets(
        _ chunks: [Data],
        red: Bool,
        rle: Bool
    ) -> [PlannedImageChunk] {
        chunks.enumerated().map { index, payload in
            var flags: UInt8 = 0
            if red {
                flags |= DisplayLinkUUIDs.writeImageFlagRed
            }
            if index == 0 {
                flags |= DisplayLinkUUIDs.writeImageFlagFirst
            }
            if rle {
                flags |= DisplayLinkUUIDs.writeImageFlagRLE
            }
            var packet = Data([DisplayLinkUUIDs.writeImageOpcode, flags])
            packet.append(payload)
            return PlannedImageChunk(
                packet: packet,
                withResponse: index == chunks.count - 1,
                isRefresh: false
            )
        }
    }
}
