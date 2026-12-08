// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation

/// One scroll of the overlay sampled ahead from the layout's own springs, so the window server
/// can play every frame of it without waiting on OmniWM's main thread.
struct NiriScrollOverlayMotion {
    static let sampleInterval: TimeInterval = 1.0 / 120.0
    static let longestMotion: TimeInterval = 1.5
    // Sampling at 120 Hz leaves the fastest part of a scroll about two points off a straight line
    // between samples, well below the change a retargeted motion makes.
    static let tolerance: CGFloat = 4

    let start: TimeInterval
    private let samples: [[WindowHandle: CGRect]]
    private let destinations: [WindowHandle: CGRect]
    let clips: [CGRect]

    var duration: TimeInterval {
        Double(samples.count - 1) * Self.sampleInterval
    }

    var keyTimes: [NSNumber] {
        let last = Double(samples.count - 1)
        return samples.indices.map { NSNumber(value: Double($0) / last) }
    }

    /// Samples from `start` until every window rests where it finishes. Nil when nothing moves,
    /// or when the motion does not settle in time, as a pointer held at a screen edge keeps it going.
    @MainActor
    static func sample(
        from start: TimeInterval,
        in visible: CGRect,
        _ itemsAt: (TimeInterval) -> [NiriScrollOverlay.Item]
    ) -> Self? {
        var samples: [[WindowHandle: CGRect]] = []
        var clips: [CGRect] = []
        var destinations: [WindowHandle: CGRect] = [:]
        let limit = Int((longestMotion / sampleInterval).rounded(.up))
        for index in 0 ... limit {
            let items = itemsAt(start + Double(index) * sampleInterval)
            guard !items.isEmpty else { return nil }
            // The last sample is exactly where the windows finish, which is where `finish` puts them.
            let rests = items.allSatisfy(\.isAtRest)
            samples.append(Dictionary(
                items.map { ($0.handle, rests ? $0.frame : $0.presented) },
                uniquingKeysWith: { first, _ in first }
            ))
            clips.append(NiriScrollOverlay.clipRect(
                for: items, in: visible, offset: items.map(\.remainingTravel).max() ?? 0
            ))
            if index == 0 {
                destinations = Dictionary(items.map { ($0.handle, $0.frame) }, uniquingKeysWith: { first, _ in first })
            }
            if rests {
                return samples.count > 1
                    ? Self(start: start, samples: samples, destinations: destinations, clips: clips)
                    : nil
            }
        }
        return nil
    }

    /// Every sampled frame of one window, with the samples it is missing from filled by its nearest
    /// known frame. Nil for a window the motion never saw.
    func frames(for handle: WindowHandle) -> [CGRect]? {
        guard let first = samples.lazy.compactMap({ $0[handle] }).first else { return nil }
        var last = first
        return samples.map { sample in
            if let frame = sample[handle] { last = frame }
            return last
        }
    }

    func frame(for handle: WindowHandle, at time: TimeInterval) -> CGRect? {
        guard let frames = frames(for: handle) else { return nil }
        let position = min(max(0, (time - start) / Self.sampleInterval), Double(frames.count - 1))
        let index = Int(position)
        guard index + 1 < frames.count else { return frames[index] }
        let fraction = CGFloat(position - Double(index))
        let from = frames[index]
        let to = frames[index + 1]
        return CGRect(
            x: from.minX + (to.minX - from.minX) * fraction,
            y: from.minY + (to.minY - from.minY) * fraction,
            width: from.width,
            height: from.height
        )
    }

    /// Whether the layout at `time` is still the motion that was sampled. A new command changes
    /// where windows finish at once; anything else shows up as a window off the sampled path.
    func predicts(_ items: [NiriScrollOverlay.Item], at time: TimeInterval) -> Bool {
        items.allSatisfy { item in
            guard let destination = destinations[item.handle],
                  destination.approximatelyEqual(to: item.frame, tolerance: 0.5),
                  let predicted = frame(for: item.handle, at: time)
            else { return false }
            return abs(predicted.minX - item.presented.minX) <= Self.tolerance
                && abs(predicted.minY - item.presented.minY) <= Self.tolerance
        }
    }
}
