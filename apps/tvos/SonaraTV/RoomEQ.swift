// SPDX-License-Identifier: GPL-3.0-or-later

import AVFAudio
import Foundation

extension RoomPlan {
    /// Keep a single EQ node in the graph for uninterrupted A/B comparisons.
    /// Always clear unused slots and the preamp when leaving a room or bypassing.
    func apply(to eq: AVAudioUnitEQ, bypass: Bool = false) {
        let filters = eq.bands
        let active = isActive && !bypass && filters.count >= bands.count
        let gain: Float = active ? Float(preampDB) : 0
        if gain < eq.globalGain { eq.globalGain = gain }
        for (index, filter) in filters.enumerated() {
            guard active, index < bands.count else {
                filter.bypass = true
                continue
            }
            let band = bands[index]
            switch band.kind {
            case .peak: filter.filterType = .parametric
            case .highPass: filter.filterType = .highPass
            case .lowShelf: filter.filterType = .lowShelf
            case .highShelf: filter.filterType = .highShelf
            }
            filter.frequency = Float(band.hz)
            // Apple's parametric EQ takes octaves, Sonara stores Q.
            if band.kind == .peak {
                let octaves = 2 * asinh(0.5 / band.q) / log(2.0)
                filter.bandwidth = Float(max(0.05, min(5, octaves)))
            }
            filter.gain = Float(band.gainDB)
            filter.bypass = false
        }
        eq.globalGain = gain
    }
}
