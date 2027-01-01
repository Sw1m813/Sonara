// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later
// Swift port of Sonara's ypm_extensions_core/lib/audio/room_acoustics.dart.

import Foundation

enum RoomPlacement: String, Codable, CaseIterable {
    case tvBuiltIn, freeStanding, nearWall, corner

    var title: String {
        switch self {
        case .tvBuiltIn: return "电视内置扬声器"
        case .freeStanding: return "独立音箱"
        case .nearWall: return "靠墙摆放"
        case .corner: return "墙角摆放"
        }
    }

    fileprivate var rolloffHz: Double {
        switch self {
        case .tvBuiltIn: return 95
        case .freeStanding: return 55
        case .nearWall: return 52
        case .corner: return 48
        }
    }

    fileprivate var preset: [RoomBand] {
        switch self {
        case .tvBuiltIn:
            return [.init(70, 0, 0.707, .highPass), .init(125, 1.6, 1.1),
                    .init(290, -2.4, 1.3), .init(2_400, 2.2, 1.1), .init(8_500, -1.2, 0.7, .highShelf)]
        case .freeStanding:
            return [.init(80, 0.6, 1), .init(9_000, -0.5, 0.7, .highShelf)]
        case .nearWall:
            return [.init(110, -2.8, 1), .init(220, -1.2, 1.2), .init(2_800, 0.8, 1.1)]
        case .corner:
            return [.init(85, -5.2, 1.1), .init(175, -2.6, 1.2),
                    .init(340, -1, 1.3), .init(2_600, 1, 1.1)]
        }
    }
}

enum RoomTone: String, Codable, CaseIterable {
    case natural, vocal, cinema, night

    var title: String {
        switch self {
        case .natural: return "自然"
        case .vocal: return "人声"
        case .cinema: return "影院"
        case .night: return "夜间"
        }
    }
}

struct RoomSettings: Codable, Equatable {
    var enabled = false
    var placement: RoomPlacement = .tvBuiltIn {
        didSet {
            if oldValue != placement { measurement = nil }
        }
    }
    var tone: RoomTone = .natural
    var strength: Double = 0.85
    var reduceBass = false
    var enhanceDialogue = false
    var bassTrimDB: Double = 0
    var clarityDB: Double = 0
    var measurement: RoomMeasurement?

    var plan: RoomPlan {
        guard enabled, strength.isFinite, strength > 0 else { return RoomPlan(bands: []) }
        let rolloff = measurement?.rolloffHz ?? placement.rolloffHz
        let base = measurement?.bands ?? placement.preset
        var bands = base.compactMap { band -> RoomBand? in
            if band.kind == .highPass { return strength >= 0.25 ? band : nil }
            let gain = band.gainDB * min(strength, 1)
            guard abs(gain) >= 0.08, gain < 0 || band.hz >= rolloff else { return nil }
            return RoomBand(band.hz, max(-10, min(4.5, gain)), band.q, band.kind)
        }

        // As in Sonara, strength scales the calibration. Tone and trims are
        // independent listening preferences. Zero strength bypasses everything.
        switch tone {
        case .natural: break
        case .vocal:
            bands += [.init(210, -1.6, 1.1), .init(2_200, 2, 1.1)]
        case .cinema:
            bands += [.init(max(65, rolloff * 1.1), 2, 0.9), .init(9_500, 1.2, 0.7, .highShelf)]
        case .night:
            bands += [.init(52, -4.5, 0.85), .init(2_500, 1.6, 1.1)]
        }
        if reduceBass { bands.append(.init(85, -5.5, 0.72, .lowShelf)) }
        if enhanceDialogue { bands += [.init(240, -1.4, 1.2), .init(2_250, 2.2, 1.05)] }
        if bassTrimDB.isFinite, abs(bassTrimDB) >= 0.08 {
            bands.append(.init(max(95, rolloff * 1.25), max(-6, min(3, bassTrimDB)), 0.95))
        }
        if clarityDB.isFinite, abs(clarityDB) >= 0.08 {
            bands.append(.init(2_400, max(-3, min(4, clarityDB)), 1.1))
        }
        return RoomPlan(bands: bands)
    }
}

struct RoomBand: Equatable {
    enum Kind { case peak, highPass, lowShelf, highShelf }
    let hz: Double
    let gainDB: Double
    let q: Double
    let kind: Kind

    init(_ hz: Double, _ gainDB: Double, _ q: Double, _ kind: Kind = .peak) {
        self.hz = hz
        self.gainDB = gainDB
        self.q = q
        self.kind = kind
    }

    /// Audio EQ Cookbook biquad magnitude at Sonara's reference rate (48 kHz).
    /// Factor out the common unit delay before squaring the two magnitudes.
    func responseDB(at frequency: Double) -> Double {
        let w0 = Double.pi * hz / 24_000
        let w = Double.pi * max(10, min(23_520, frequency)) / 24_000
        let c0 = cos(w0), c = cos(w)
        let real = c - c0
        let imag = sin(w0) * sin(w) / (2 * q)
        let a = pow(10, gainDB / 40)
        func square(_ x: Double) -> Double { x * x }
        let ratio: Double
        switch kind {
        case .peak:
            ratio = (square(real) + square(imag * a)) / (square(real) + square(imag / a))
        case .highPass:
            ratio = square((1 + c0) * (c - 1) / 2) / (square(real) + square(imag))
        case .highShelf, .lowShelf:
            let p = (a + 1) * real
            let r = (kind == .lowShelf ? 1.0 : -1.0) * (a - 1) * (1 - c * c0)
            let d = 4 * a * square(imag)
            ratio = square(a) * (square(p + r) + d) / (square(p - r) + d)
        }
        return 10 * log10(max(1e-12, ratio))
    }
}

struct RoomPlan: Equatable {
    // Up to 9 fitted bands, 2 tone bands, 3 quick controls and 2 trims.
    static let capacity = 16
    let bands: [RoomBand]
    let preampDB: Double
    var isActive: Bool { !bands.isEmpty }

    fileprivate init(bands: [RoomBand]) {
        self.bands = bands
        guard !bands.isEmpty else {
            preampDB = 0
            return
        }
        // Sample the combined response, including exact filter centers, to
        // account for overlapping boosts. Leave 0.5 dB additional headroom.
        let grid = (0..<96).map { 20 * pow(1_000.0, Double($0) / 95) }
        let peak = (grid + bands.map(\.hz)).reduce(0.0) { peak, hz in
            max(peak, bands.reduce(0.0) { $0 + $1.responseDB(at: hz) })
        }
        preampDB = peak > 0.05 ? -(peak + 0.5) : 0
    }

    func responseDB(at hz: Double) -> Double {
        bands.reduce(0) { $0 + $1.responseDB(at: hz) }
    }

    func outputDB(at hz: Double) -> Double { responseDB(at: hz) + preampDB }
}
