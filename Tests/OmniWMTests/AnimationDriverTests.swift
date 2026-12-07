// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import XCTest

@MainActor
final class AnimationDriverTests: XCTestCase {
    private let workspaceId = WorkspaceDescriptor.ID()

    private func state(viewOffset: CGFloat) -> ViewportState {
        var state = ViewportState()
        state.viewOffset = viewOffset
        return state
    }

    private func commit(
        _ driver: AnimationDriver,
        previous: CGFloat?,
        at time: TimeInterval = CACurrentMediaTime(),
        mutate: (inout ViewportState) -> Void
    ) -> ViewportState {
        var next = state(viewOffset: previous ?? 0)
        mutate(&next)
        driver.reconcileViewportCommit(
            workspaceId: workspaceId,
            previous: previous.map(state(viewOffset:)),
            next: next,
            transition: next.offsetTransition,
            at: time
        )
        return next
    }

    func testScrollOverlaySweepsWindowsThatEnterDuringTheMotion() {
        func item(from presented: CGRect) -> NiriScrollOverlay.Item {
            NiriScrollOverlay.Item(
                handle: WindowHandle(id: WindowToken(pid: 1, windowId: 9)),
                windowId: 9,
                frame: CGRect(x: 1200, y: 0, width: 500, height: 800),
                presented: presented,
                hiddenAtRest: false
            )
        }
        let visible = CGRect(x: 0, y: 0, width: 1000, height: 800)

        let entering = item(from: CGRect(x: 900, y: 0, width: 500, height: 800))
        XCTAssertTrue(entering.isSwept(in: visible))
        XCTAssertEqual(entering.remainingTravel, 300)
        XCTAssertTrue(entering.keepsSize)
        XCTAssertFalse(item(from: CGRect(x: 1300, y: 0, width: 500, height: 800)).isSwept(in: visible))
        XCTAssertFalse(item(from: CGRect(x: 900, y: 0, width: 400, height: 800)).keepsSize)
    }

    func testDisplayNeighborsFindDisplaysBesideTheWorkingFrame() {
        defer { NiriDisplayNeighbors.displayFrames = [] }
        let working = CGRect(x: 0, y: 0, width: 3440, height: 1410)
        NiriDisplayNeighbors.displayFrames = [
            CGRect(x: 0, y: 0, width: 3440, height: 1440),
            CGRect(x: -1800, y: -931, width: 1800, height: 1169)
        ]
        XCTAssertEqual(NiriDisplayNeighbors.edges(of: working).minimum, true)
        XCTAssertEqual(NiriDisplayNeighbors.edges(of: working).maximum, false)

        NiriDisplayNeighbors.displayFrames = [CGRect(x: 0, y: 0, width: 3440, height: 1440)]
        XCTAssertEqual(NiriDisplayNeighbors.edges(of: working).minimum, false)
    }

    func testScrollOverlayRejectsImagesOfAnotherShape() {
        let frame = CGRect(x: 0, y: 0, width: 870, height: 1092)

        XCTAssertTrue(NiriScrollOverlay.imageFits(imageSize: CGSize(width: 1740, height: 2184), frame: frame))
        XCTAssertTrue(NiriScrollOverlay.imageFits(imageSize: CGSize(width: 1741, height: 2184), frame: frame))
        XCTAssertFalse(NiriScrollOverlay.imageFits(imageSize: CGSize(width: 1775, height: 2184), frame: frame))
        XCTAssertFalse(NiriScrollOverlay.imageFits(imageSize: CGSize(width: 2622, height: 2184), frame: frame))
        XCTAssertFalse(NiriScrollOverlay.imageFits(imageSize: .zero, frame: frame))
    }

    func testScrollOverlayClipsColumnsHiddenAtRestWhereTheyFinish() {
        func item(_ windowId: Int, _ frame: CGRect, hiddenAtRest: Bool) -> NiriScrollOverlay.Item {
            NiriScrollOverlay.Item(
                handle: WindowHandle(id: WindowToken(pid: 1, windowId: windowId)),
                windowId: windowId,
                frame: frame,
                presented: frame,
                hiddenAtRest: hiddenAtRest
            )
        }
        let visible = CGRect(x: 0, y: 0, width: 1000, height: 800)

        let items = [
            item(1, CGRect(x: -800, y: 0, width: 808, height: 800), hiddenAtRest: true),
            item(2, CGRect(x: 20, y: 0, width: 960, height: 800), hiddenAtRest: false),
            item(3, CGRect(x: 992, y: 0, width: 800, height: 800), hiddenAtRest: true),
            item(4, CGRect(x: 2000, y: 0, width: 800, height: 800), hiddenAtRest: true)
        ]

        XCTAssertEqual(
            NiriScrollOverlay.clipRect(for: items, in: visible, offset: 0),
            CGRect(x: 8, y: 0, width: 984, height: 800)
        )
        XCTAssertEqual(
            NiriScrollOverlay.clipRect(for: items, in: visible, offset: 100),
            CGRect(x: 4, y: 0, width: 992, height: 800)
        )
        XCTAssertEqual(NiriScrollOverlay.clipRect(for: items, in: visible, offset: -500), visible)
    }

    func testHeldSpringStaysAtItsStartUntilTheHoldEnds() throws {
        let driver = AnimationDriver()
        var next = state(viewOffset: 0)
        next.springOffset(to: 900)
        driver.reconcileViewportCommit(
            workspaceId: workspaceId,
            previous: state(viewOffset: 0),
            next: next,
            transition: next.offsetTransition,
            at: 100
        )
        _ = driver.tickResult(in: workspaceId, at: 100)
        driver.holdMotionStart(in: workspaceId, until: 100.05)

        let held = try XCTUnwrap(driver.renderOffsets(in: workspaceId, semanticOffset: 900, at: 100.04).liveOffset)
        let moving = try XCTUnwrap(driver.renderOffsets(in: workspaceId, semanticOffset: 900, at: 100.06).liveOffset)

        XCTAssertEqual(held, 0, accuracy: 0.001)
        XCTAssertGreaterThan(moving, 0)
    }

    func testMoveAnimationHoldsItsStartUntilTheFirstDisplayTick() {
        let window = NiriWindow(token: WindowToken(pid: 1, windowId: 77))
        window.animateMoveFrom(
            displacement: CGPoint(x: 400, y: 0),
            clock: nil,
            config: .niriHorizontalViewMovement,
            displayRefreshRate: 120,
            animated: true
        )
        let start = CACurrentMediaTime()

        XCTAssertEqual(window.renderOffset(at: start + 0.1).x, 400, accuracy: 0.5)
        XCTAssertTrue(window.tickMoveAnimations(at: start + 0.1))
        XCTAssertEqual(window.renderOffset(at: start + 0.1).x, 400, accuracy: 0.5)
        XCTAssertLessThan(window.renderOffset(at: start + 0.15).x, 400)
    }

    func testSpringResumesWhenNoDisplayTickArrives() throws {
        let driver = AnimationDriver()
        var next = state(viewOffset: 0)
        next.springOffset(to: 900)
        driver.reconcileViewportCommit(
            workspaceId: workspaceId,
            previous: state(viewOffset: 0),
            next: next,
            transition: next.offsetTransition,
            at: 100
        )

        let offset = try XCTUnwrap(driver.renderOffsets(in: workspaceId, semanticOffset: 900, at: 105).liveOffset)

        XCTAssertEqual(offset, 900, accuracy: 0.001)
    }

    func testOffsetMutatorsAccumulateRebaseAndLastKindWins() {
        var state = state(viewOffset: 10)

        state.rebaseOffset(by: 5)
        XCTAssertEqual(state.viewOffset, 15)
        XCTAssertEqual(state.offsetTransition.rebaseDelta, 5)
        XCTAssertNil(state.offsetTransition.kind)

        state.springOffset(to: 100)
        XCTAssertEqual(state.viewOffset, 100)
        XCTAssertTrue(state.hasPendingOffsetAnimation)

        state.rebaseOffset(by: -3)
        XCTAssertEqual(state.viewOffset, 97)
        XCTAssertEqual(state.offsetTransition.rebaseDelta, 2)
        XCTAssertTrue(state.hasPendingOffsetAnimation)

        state.jumpOffset(to: 40)
        XCTAssertEqual(state.offsetTransition.kind, .jump)
        XCTAssertFalse(state.hasPendingOffsetAnimation)

        state.clearOffsetTransition()
        XCTAssertEqual(state.offsetTransition, OffsetTransition())
    }

    func testOnlyAGestureMomentumOrEdgeScrollCountsAsUserMotion() {
        let driver = AnimationDriver()
        XCTAssertFalse(driver.hasUserMotion(in: workspaceId))

        _ = commit(driver, previous: 0) { $0.springOffset(to: 200) }
        XCTAssertTrue(driver.hasMotion(in: workspaceId))
        XCTAssertFalse(driver.hasUserMotion(in: workspaceId))

        driver.beginGesture(in: workspaceId, isTrackpad: true)
        XCTAssertTrue(driver.hasUserMotion(in: workspaceId))

        driver.removeMotions(for: [workspaceId])
        _ = commit(driver, previous: 0) { $0.edgeScrollOffset(to: 500, speed: 1_000) }
        XCTAssertTrue(driver.hasUserMotion(in: workspaceId))
    }

    func testJumpCommitClearsMotion() {
        let driver = AnimationDriver()
        _ = commit(driver, previous: 0) { $0.springOffset(to: 200) }
        XCTAssertTrue(driver.hasMotion(in: workspaceId))

        _ = commit(driver, previous: 200) { $0.jumpOffset(to: 50) }
        XCTAssertFalse(driver.hasMotion(in: workspaceId))
    }

    func testSpringCommitFromIdleStartsAtPreviousSemanticOffset() {
        let driver = AnimationDriver()
        let time: TimeInterval = 100
        _ = commit(driver, previous: 10, at: time) { $0.springOffset(to: 110) }

        let live = driver.liveViewOffset(in: workspaceId, semanticOffset: 110, at: time)!
        XCTAssertEqual(live, 10)
    }

    func testRebaseCommitShiftsLiveSpring() {
        let driver = AnimationDriver()
        _ = commit(driver, previous: 0) { $0.springOffset(to: 100) }
        let time = CACurrentMediaTime()
        let before = driver.liveViewOffset(in: workspaceId, semanticOffset: 100, at: time)!

        _ = commit(driver, previous: 100) { $0.rebaseOffset(by: 30) }
        let after = driver.liveViewOffset(in: workspaceId, semanticOffset: 130, at: time)!
        XCTAssertEqual(after - before, 30)
        XCTAssertTrue(driver.hasMotion(in: workspaceId))
    }

    func testSpringCommitRetargetsLiveSpringContinuously() {
        let driver = AnimationDriver()
        _ = commit(driver, previous: 0, at: 100) { $0.springOffset(to: 100) }
        let retargetTime: TimeInterval = 100.05
        let liveBefore = driver.liveViewOffset(in: workspaceId, semanticOffset: 100, at: retargetTime)!

        _ = commit(driver, previous: 100, at: retargetTime) { $0.springOffset(to: 300) }
        let liveAfter = driver.liveViewOffset(in: workspaceId, semanticOffset: 300, at: retargetTime)!
        XCTAssertEqual(liveAfter, 300 + (liveBefore - 300))
        XCTAssertTrue(driver.hasMotion(in: workspaceId))
    }

    func testGestureRidesSemanticRebaseAndSurvivesPlainCommits() {
        let driver = AnimationDriver()
        driver.beginGesture(in: workspaceId, isTrackpad: true)
        driver.updateGesture(
            in: workspaceId,
            delta: 60,
            timestamp: 1.0,
            isTrackpad: true,
            viewportWidth: AnimationDriver.gestureWorkingAreaMovement
        )
        XCTAssertEqual(driver.liveViewOffset(in: workspaceId, semanticOffset: 0)!, 60)

        _ = commit(driver, previous: 0) { $0.rebaseOffset(by: -20) }
        XCTAssertTrue(driver.hasGesture(in: workspaceId))
        XCTAssertEqual(driver.liveViewOffset(in: workspaceId, semanticOffset: -20)!, 40)
    }

    func testSpringCommitConvertsGestureWithPositionContinuity() {
        let driver = AnimationDriver()
        driver.beginGesture(in: workspaceId, isTrackpad: true)
        driver.updateGesture(
            in: workspaceId,
            delta: 60,
            timestamp: 1.0,
            isTrackpad: true,
            viewportWidth: AnimationDriver.gestureWorkingAreaMovement
        )
        let sample = driver.sampleGestureEnd(
            in: workspaceId,
            isTrackpad: true,
            viewportWidth: AnimationDriver.gestureWorkingAreaMovement,
            timestamp: 1.1
        )
        XCTAssertEqual(sample!.relativeOffset, 60)
        XCTAssertTrue(driver.hasGesture(in: workspaceId))

        let time: TimeInterval = 100
        _ = commit(driver, previous: 0, at: time) { state in
            state.rebaseOffset(by: -10)
            state.springOffset(to: 120)
        }
        XCTAssertTrue(driver.hasMotion(in: workspaceId))
        XCTAssertFalse(driver.hasGesture(in: workspaceId))
        let live = driver.liveViewOffset(in: workspaceId, semanticOffset: 110, at: time)!
        XCTAssertEqual(live, 50)
    }

    func testGestureEndAfterStillTailProjectsCurrentOffset() {
        let driver = AnimationDriver()
        driver.beginGesture(in: workspaceId, isTrackpad: true)
        driver.updateGesture(
            in: workspaceId,
            delta: 120,
            timestamp: 1.00,
            isTrackpad: true,
            viewportWidth: AnimationDriver.gestureWorkingAreaMovement
        )
        driver.updateGesture(
            in: workspaceId,
            delta: 0,
            timestamp: 1.04,
            isTrackpad: true,
            viewportWidth: AnimationDriver.gestureWorkingAreaMovement
        )

        let sample = driver.sampleGestureEnd(
            in: workspaceId,
            isTrackpad: true,
            viewportWidth: AnimationDriver.gestureWorkingAreaMovement,
            timestamp: 1.09
        )!

        XCTAssertEqual(sample.relativeOffset, 120)
        XCTAssertEqual(sample.relativeProjectedOffset, sample.relativeOffset)
    }

    func testBelowFloorGestureEndCommitsCompletedDeceleration() {
        let driver = AnimationDriver()
        driver.beginGesture(in: workspaceId, isTrackpad: true)
        driver.updateGesture(
            in: workspaceId,
            delta: 4,
            timestamp: 1.00,
            isTrackpad: true,
            viewportWidth: AnimationDriver.gestureWorkingAreaMovement
        )

        let sample = driver.sampleGestureEnd(
            in: workspaceId,
            isTrackpad: true,
            viewportWidth: AnimationDriver.gestureWorkingAreaMovement,
            timestamp: 1.05
        )!

        XCTAssertEqual(sample.relativeProjectedOffset, sample.relativeOffset)

        _ = commit(driver, previous: 0) { state in
            state.decelerateOffset(to: CGFloat(sample.relativeProjectedOffset))
        }

        XCTAssertFalse(driver.tick(in: workspaceId, at: CACurrentMediaTime()))
        XCTAssertFalse(driver.hasMotion(in: workspaceId))
    }

    func testFlingGestureEndProjectsAndCommitsDeceleration() {
        let driver = AnimationDriver()
        driver.beginGesture(in: workspaceId, isTrackpad: true)
        driver.updateGesture(
            in: workspaceId,
            delta: 120,
            timestamp: 1.00,
            isTrackpad: true,
            viewportWidth: AnimationDriver.gestureWorkingAreaMovement
        )

        let sample = driver.sampleGestureEnd(
            in: workspaceId,
            isTrackpad: true,
            viewportWidth: AnimationDriver.gestureWorkingAreaMovement,
            timestamp: 1.04
        )!
        let expectedVelocity = 120.0 / (1.04 - 1.00)

        XCTAssertEqual(
            sample.relativeProjectedOffset - sample.relativeOffset,
            120.0 - expectedVelocity / DecelerationAnimation.decayRate - 120.0
        )

        _ = commit(driver, previous: 0) { state in
            state.decelerateOffset(to: CGFloat(sample.relativeProjectedOffset))
        }

        XCTAssertTrue(driver.tick(in: workspaceId, at: CACurrentMediaTime()))
    }

    func testJumpThenSpringCommitStartsAtJumpedOffset() {
        let driver = AnimationDriver()
        let time: TimeInterval = 100
        _ = commit(driver, previous: 0, at: time) { state in
            state.jumpOffset(to: 80)
            state.springOffset(to: 200)
        }
        let live = driver.liveViewOffset(in: workspaceId, semanticOffset: 200, at: time)!
        XCTAssertEqual(live, 80)
    }

    func testJumpCommitClearsActiveGesture() {
        let driver = AnimationDriver()
        driver.beginGesture(in: workspaceId, isTrackpad: true)
        _ = commit(driver, previous: 0) { $0.jumpOffset(to: 25) }
        XCTAssertFalse(driver.hasGesture(in: workspaceId))
        XCTAssertNil(driver.liveViewOffset(in: workspaceId, semanticOffset: 25))
    }

    func testTickExpiresGestureOneSecondAfterLastUpdateAndCompletesSpring() throws {
        let driver = AnimationDriver()
        let livenessClock = GestureLivenessTestClock(time: 10)
        driver.gestureLivenessNow = { livenessClock.time }
        let sessionID = try XCTUnwrap(
            driver.beginGesture(in: workspaceId, isTrackpad: true, timestamp: 10)
        )
        livenessClock.time = 10.25
        driver.updateGesture(
            in: workspaceId,
            delta: 10,
            timestamp: 10.25,
            isTrackpad: true,
            viewportWidth: AnimationDriver.gestureWorkingAreaMovement
        )
        XCTAssertTrue(driver.tick(in: workspaceId, at: 11.249))
        XCTAssertEqual(
            driver.tickResult(in: workspaceId, at: 11.25),
            .expiredGesture(relativeOffset: 10, sessionID: sessionID)
        )
        XCTAssertFalse(driver.hasGesture(in: workspaceId))

        _ = commit(driver, previous: 0) { $0.springOffset(to: 100) }
        XCTAssertTrue(driver.tick(in: workspaceId, at: CACurrentMediaTime()))
        XCTAssertFalse(driver.tick(in: workspaceId, at: CACurrentMediaTime() + 600))
        XCTAssertFalse(driver.hasMotion(in: workspaceId))
    }

    func testNonfiniteGestureInputFailsClosed() {
        let driver = AnimationDriver()
        driver.beginGesture(in: workspaceId, isTrackpad: true, timestamp: .nan)
        XCTAssertFalse(driver.hasGesture(in: workspaceId))

        driver.beginGesture(in: workspaceId, isTrackpad: true, timestamp: 1)
        driver.gestureLivenessNow = { .nan }
        driver.updateGesture(
            in: workspaceId,
            delta: .infinity,
            timestamp: 1.1,
            isTrackpad: true,
            viewportWidth: AnimationDriver.gestureWorkingAreaMovement
        )
        XCTAssertEqual(driver.liveViewOffset(in: workspaceId, semanticOffset: 50), 50)
        XCTAssertFalse(driver.tick(in: workspaceId, at: .nan))
        XCTAssertFalse(driver.hasGesture(in: workspaceId))
    }

    func testRemoveMotionsDropsWorkspaceState() {
        let driver = AnimationDriver()
        _ = commit(driver, previous: 0) { $0.springOffset(to: 100) }
        driver.removeMotions(for: [workspaceId])
        XCTAssertFalse(driver.hasMotion(in: workspaceId))
        XCTAssertFalse(driver.tick(in: workspaceId, at: CACurrentMediaTime()))
    }
}

@MainActor
private final class GestureLivenessTestClock {
    var time: TimeInterval

    init(time: TimeInterval) {
        self.time = time
    }
}
