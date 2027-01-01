// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later
// Adapted from Sonara's ypm_extensions_core/lib/audio/room_calibration_dsp.dart.

import Foundation

/// Relative sound pressure on Sonara's 64-point logarithmic grid. The capture
/// side subtracts the mean level over 250–1500 Hz. No microphone audio is saved.
struct RoomMeasurement: Codable, Equatable {
    static let frequencies: [Double] = (0..<64).map { 20 * pow(1_000.0, Double($0) / 63) }

    let curveDB: [Double]
    let snrDB: Double
    let rolloffHz: Double
    let bands: [RoomBand]

    enum Failure: LocalizedError {
        case invalidResponse, weakSignal
        var errorDescription: String? {
            switch self {
            case .invalidResponse: return "测量数据不完整，请重新测量。"
            case .weakSignal: return "信噪比不足，请保持房间安静后重试。"
            }
        }
    }

    init(curveDB: [Double], snrDB: Double) throws {
        let grid = Self.frequencies
        guard curveDB.count == grid.count, curveDB.allSatisfy({ $0.isFinite && abs($0) <= 160 }),
              snrDB.isFinite, snrDB <= 120 else { throw Failure.invalidResponse }
        guard snrDB >= 25 else { throw Failure.weakSignal }
        self.curveDB = curveDB
        self.snrDB = snrDB
        if let index = grid.indices.last(where: { grid[$0] <= 250 && curveDB[$0] <= -12 }) {
            rolloffHz = max(30, min(220, (grid[index] * 10).rounded() / 10))
        } else {
            rolloffHz = 35
        }
        bands = Self.fit(curveDB, rolloff: rolloffHz)
    }

    // Validate saved measurements again and recompute the filters after an update.
    private enum CodingKeys: String, CodingKey { case curveDB, snrDB }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(curveDB: values.decode([Double].self, forKey: .curveDB),
                      snrDB: values.decode(Double.self, forKey: .snrDB))
    }

    /// Continuity microphones may apply gain control. Use Sonara's conservative
    /// 80–8000 Hz fitting range with a 0.7 dB/octave downward target.
    private static func fit(_ curve: [Double], rolloff: Double) -> [RoomBand] {
        let grid = frequencies
        let range = grid.indices.filter { (80...8_000).contains(grid[$0]) }
        let target = grid.map { max(-3.5, min(2.5, -0.7 * log2($0 / 1_000))) }
        let desired = zip(target, curve).map(-)
        var residual = desired
        var result: [RoomBand] = []
        for _ in 0..<9 {
            var best = 0.75
            var index: Int?
            for i in range {
                let error = residual[i]
                // Don't try to fill acoustic nulls or push a small speaker
                // below its rolloff. Limit the sum of overlapping boosts.
                let applied = desired[i] - error
                if error > 0 && (grid[i] < rolloff || desired[i] > 6 || applied > 2.4) { continue }
                if error < 0 && applied < -8.4 { continue }
                let score = abs(error) * (error < 0 ? 1.15 : 0.75)
                if score > best {
                    best = score
                    index = i
                }
            }
            guard let center = index else { break }
            let error = residual[center]
            let cut = error < 0
            var left = center, right = center
            func inBand(_ i: Int) -> Bool {
                cut ? residual[i] < 0.45 * error : residual[i] > 0.45 * error
            }
            while left > 0 && inBand(left - 1) { left -= 1 }
            while right + 1 < grid.count && inBand(right + 1) { right += 1 }
            let width = max(0.25, min(2.2, log2(grid[right] / grid[left])))
            let maxQ = cut ? 6.0 : 2.0
            let q = max(0.7, min(maxQ, 1.414 / width))
            let hz = (grid[center] * 10).rounded() / 10
            let alreadyApplied = desired[center] - error
            let gain = cut ? max(-4, error, -9 - alreadyApplied) : min(3, error, 3 - alreadyApplied)
            guard abs(gain) >= 0.6 else { break }

            // Refine the Q and gain of this band against all usable frequencies.
            var lowestCost = range.reduce(0.0) { $0 + residual[$1] * residual[$1] }
            var winner: RoomBand?
            for qScale in [1.0, 0.7, 1.35] {
                let candidateQ = max(0.7, min(maxQ, q * qScale))
                for scale in [1.0, 0.75, 0.9] {
                    let candidate = RoomBand(hz, (gain * scale * 100).rounded() / 100,
                                             (candidateQ * 100).rounded() / 100)
                    var cost = 0.0
                    for i in range {
                        let after = residual[i] - candidate.responseDB(at: grid[i])
                        // Multiple nearby corrections can overlap even when
                        // each band by itself respects the per-band limits.
                        guard (-9.05...3.05).contains(desired[i] - after) else {
                            cost = .infinity
                            break
                        }
                        cost += after * after
                    }
                    if cost < lowestCost {
                        lowestCost = cost
                        winner = candidate
                    }
                }
            }
            guard let band = winner else { break }
            result.append(band)
            for i in grid.indices { residual[i] -= band.responseDB(at: grid[i]) }
        }
        return result.sorted { $0.hz < $1.hz }
    }
}
