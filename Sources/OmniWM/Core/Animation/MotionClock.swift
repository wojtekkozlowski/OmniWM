// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

/// When a motion began and how far along it is, counted in display ticks.
struct MotionClock {
    private static let firstTickGracePeriod: TimeInterval = 0.5

    private(set) var startTime: TimeInterval
    private(set) var latestTickTime: TimeInterval
    private var awaitsFirstTick: Bool

    init(startTime: TimeInterval, awaitsFirstTick: Bool) {
        self.startTime = startTime
        self.awaitsFirstTick = awaitsFirstTick
        latestTickTime = startTime
    }

    // Main-thread work between committing a motion and its first display tick must not count
    // as elapsed time, or that tick lands far along the curve and the window visibly jumps.
    mutating func advanceTick(to time: TimeInterval) {
        guard time.isFinite else { return }
        if awaitsFirstTick {
            awaitsFirstTick = false
            if time - startTime < Self.firstTickGracePeriod {
                startTime = max(startTime, time)
            } else {
                startTime += Self.firstTickGracePeriod
            }
        }
        latestTickTime = max(latestTickTime, time)
    }

    // A motion already under way pauses where it is. Rewinding it would replay the motion, and
    // whatever asked for the hold could then ask again on every replay.
    mutating func holdStart(until time: TimeInterval) {
        guard time.isFinite else { return }
        let progress = max(0, latestTickTime - startTime)
        startTime = max(startTime, time - progress)
        latestTickTime = max(latestTickTime, time)
    }

    // Without a tick the display link isn't running, so the clock resumes rather than leaving
    // the motion frozen at its start.
    func elapsed(at time: TimeInterval) -> TimeInterval {
        // Ticks sample their future presentation time, so a frame sampled at the current time
        // between ticks must not land behind the frame already on its way to the screen.
        let elapsed = max(0, max(time, latestTickTime) - startTime)
        return awaitsFirstTick ? max(0, elapsed - Self.firstTickGracePeriod) : elapsed
    }
}
