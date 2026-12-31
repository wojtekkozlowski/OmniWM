// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import XCTest

@MainActor
final class MotionClockTests: XCTestCase {
    private let config = SpringConfig.niriWindowMovement

    func testAWaitingDecayStartsAtItsFirstTick() {
        var decay = SpringAnimation.UnitDecay(startTime: 10, config: config, awaitsFirstTick: true)
        XCTAssertEqual(decay.value(at: 10.1), 1)

        decay.advanceTick(to: 10.1)

        XCTAssertEqual(decay.startTime, 10.1)
        XCTAssertEqual(decay.value(at: 10.1), 1)
        XCTAssertLessThan(decay.value(at: 10.12), 1)
        XCTAssertFalse(decay.isComplete(at: 10 + decay.duration))
        XCTAssertTrue(decay.isComplete(at: 10.1 + decay.duration + 0.001))
    }

    func testADecayWithoutTicksStillFinishes() {
        let decay = SpringAnimation.UnitDecay(startTime: 10, config: config, awaitsFirstTick: true)
        XCTAssertTrue(decay.isComplete(at: 11 + decay.duration))
    }

    func testADecayMadeFromAWaitingSpringSharesItsFirstTick() {
        let spring = SpringAnimation(from: 1, to: 0, startTime: 10, config: config, awaitsFirstTick: true)
        var decay = SpringAnimation.UnitDecay(spring)

        spring.advanceTick(to: 10.05)
        decay.advanceTick(to: 10.05)

        XCTAssertEqual(decay.startTime, spring.startTime)
        XCTAssertEqual(decay.value(at: 10.1), CGFloat(spring.value(at: 10.1)), accuracy: 1e-9)
    }

    func testAColumnShiftStartsAtItsFirstTickAndCanBeHeld() {
        let column = NiriContainer()
        let timing = SpringAnimation.UnitDecay(startTime: 10, config: config, awaitsFirstTick: true)
        column.shift(by: 100, orientation: .horizontal, timing: timing)

        XCTAssertTrue(column.tickMoveAnimation(at: 10.08))
        XCTAssertEqual(column.renderOffset(at: 10.08).x, 100)

        column.holdAnimations(until: 10.2)
        XCTAssertEqual(column.renderOffset(at: 10.2).x, 100)
        XCTAssertLessThan(column.renderOffset(at: 10.25).x, 100)
        XCTAssertFalse(column.tickMoveAnimation(at: 10.2 + timing.duration + 0.001))
    }

    func testAHoldPausesARunningMotionWhereItIs() {
        let spring = SpringAnimation(from: 1, to: 0, startTime: 10, config: config, awaitsFirstTick: true)
        let unheld = SpringAnimation(from: 1, to: 0, startTime: 10, config: config, awaitsFirstTick: true)
        for time in [10, 10.1] {
            spring.advanceTick(to: time)
            unheld.advanceTick(to: time)
        }
        let paused = spring.value(at: 10.1)
        XCTAssertLessThan(paused, 1)

        spring.holdStart(until: 10.15)

        XCTAssertEqual(spring.value(at: 10.12), paused, accuracy: 1e-9)
        XCTAssertEqual(spring.value(at: 10.15), paused, accuracy: 1e-9)
        XCTAssertEqual(spring.value(at: 10.2), unheld.value(at: 10.15), accuracy: 1e-9)
    }

    func testRepeatedHoldsNearTheEndLetAMotionFinish() {
        let spring = SpringAnimation(from: 1, to: 0, startTime: 10, config: config, awaitsFirstTick: true)
        spring.advanceTick(to: 10)
        var time = 10 + spring.duration * 0.9
        for _ in 0 ..< 20 where !spring.isComplete(at: time) {
            spring.advanceTick(to: time)
            spring.holdStart(until: time + 0.016)
            time += 0.05
        }
        XCTAssertTrue(spring.isComplete(at: time))
    }
}
