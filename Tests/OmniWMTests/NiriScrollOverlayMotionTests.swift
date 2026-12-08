// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class NiriScrollOverlayMotionTests: XCTestCase {
    private static let visible = CGRect(x: 0, y: 0, width: 1600, height: 900)
    private static let handle = WindowHandle(id: WindowToken(pid: 1, windowId: 7))
    private static let start: TimeInterval = 100
    private static let length: TimeInterval = 0.1

    private func item(at x: CGFloat, finishingAt destination: CGFloat = 600) -> NiriScrollOverlay.Item {
        NiriScrollOverlay.Item(
            handle: Self.handle,
            windowId: 7,
            frame: CGRect(x: destination, y: 100, width: 500, height: 400),
            presented: CGRect(x: x, y: 100, width: 500, height: 400),
            hiddenAtRest: false
        )
    }

    // Moves from 100 to 600 at a constant speed over `length`, then rests.
    private func linearScroll(_ time: TimeInterval) -> [NiriScrollOverlay.Item] {
        let progress = min(1, max(0, (time - Self.start) / Self.length))
        return [item(at: 100 + 500 * CGFloat(progress))]
    }

    func testSamplesTheMotionUntilEveryWindowRests() throws {
        let motion = try XCTUnwrap(NiriScrollOverlayMotion.sample(from: Self.start, in: Self.visible, linearScroll))
        let frames = try XCTUnwrap(motion.frames(for: Self.handle))

        XCTAssertEqual(frames.first?.minX, 100)
        XCTAssertEqual(frames.last?.minX, 600)
        XCTAssertGreaterThanOrEqual(motion.duration, Self.length)
        XCTAssertEqual(motion.keyTimes.first?.doubleValue, 0)
        XCTAssertEqual(motion.keyTimes.last?.doubleValue, 1)
        XCTAssertEqual(try XCTUnwrap(motion.frame(for: Self.handle, at: Self.start + 0.05)).minX, 350, accuracy: 0.01)
    }

    func testNothingIsSampledForAWindowAlreadyAtRestOrOneThatNeverSettles() {
        XCTAssertNil(NiriScrollOverlayMotion.sample(from: Self.start, in: Self.visible) { _ in [self.item(at: 600)] })
        XCTAssertNil(NiriScrollOverlayMotion.sample(from: Self.start, in: Self.visible) { time in
            [self.item(at: CGFloat(time - Self.start) * 100, finishingAt: 10_000)]
        })
    }

    func testOnlyTheSampledPathIsPredicted() throws {
        let motion = try XCTUnwrap(NiriScrollOverlayMotion.sample(from: Self.start, in: Self.visible, linearScroll))
        let midway = Self.start + 0.05

        XCTAssertTrue(motion.predicts(linearScroll(midway), at: midway))
        XCTAssertFalse(motion.predicts([item(at: 350, finishingAt: 1_100)], at: midway))
        XCTAssertFalse(motion.predicts([item(at: 350 + NiriScrollOverlayMotion.tolerance + 1)], at: midway))
    }

    func testOverlayHandsTheMotionOverUntilARetargetAndClearsItOnFinish() throws {
        let image = try XCTUnwrap(CGContext(
            data: nil, width: 1_000, height: 800, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )?.makeImage())
        let overlay = NiriScrollOverlay(
            ownedWindowRegistry: OwnedWindowRegistry(),
            backdrop: WorkspaceSwipeBackdrop(wallpaperCache: OverviewWallpaperCache(captureWallpaper: { _ in image })),
            hasCaptureAccess: { true },
            captureWindow: { _ in image }
        )
        defer { overlay.stop() }
        let monitor = Monitor(
            id: .init(displayId: 1), displayId: 1, frame: Self.visible, visibleFrame: Self.visible,
            hasNotch: false, name: "Scroll overlay test"
        )
        var samplings = 0
        let sampler: () -> (@MainActor (TimeInterval) -> [NiriScrollOverlay.Item])? = {
            samplings += 1
            return self.linearScroll
        }

        XCTAssertTrue(overlay.present(linearScroll(Self.start), monitor: monitor))
        overlay.follow(linearScroll(Self.start), at: Self.start, sampler: sampler)
        let installed = try XCTUnwrap(overlay.motion)

        let midway = Self.start + 0.05
        XCTAssertTrue(overlay.present(linearScroll(midway), monitor: monitor))
        overlay.follow(linearScroll(midway), at: midway, sampler: sampler)
        XCTAssertEqual(samplings, 1)
        XCTAssertEqual(overlay.motion?.start, installed.start)

        let retargeted = [item(at: 350, finishingAt: 1_000)]
        XCTAssertTrue(overlay.present(retargeted, monitor: monitor))
        overlay.follow(retargeted, at: midway) {
            samplings += 1
            return { time in [self.item(at: min(1_000, 350 + CGFloat(time - midway) * 5_000), finishingAt: 1_000)] }
        }
        XCTAssertEqual(samplings, 2)
        XCTAssertEqual(overlay.motion?.start, midway)

        overlay.finish(settling: [item(at: 1_000, finishingAt: 1_000)])
        XCTAssertNil(overlay.motion)
    }
}
