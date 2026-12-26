// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation

@MainActor
final class LayoutDiffExecutor {
    struct FrameOnlyPreparation {
        let frameUpdates: [AXFrameApplicationTarget]
        let terminalRecoveryFrameUpdates: [AXFrameApplicationTarget]
        let onlyForwardNavigationSamples: Bool
    }

    private unowned let refreshController: LayoutRefreshController

    init(refreshController: LayoutRefreshController) {
        self.refreshController = refreshController
    }

    static func frameBackedLayoutTransientRestoreFrame(
        hiddenState: HiddenState,
        frameChange: CGRect?
    ) -> CGRect? {
        guard hiddenState.offscreenSide != nil else { return nil }
        return frameChange
    }

    func execute(_ plan: WorkspaceLayoutPlan, controller: WMController) {
        guard let monitor = resolveMonitor(from: plan.monitor, controller: controller) else { return }
        if Self.isFrameOnly(plan.diff) {
            executeFrameOnly(plan.diff, plan: plan, monitor: monitor, controller: controller)
            return
        }
        var application = LayoutVisibilityApplication(
            plan: plan, monitor: monitor, controller: controller, refreshController: refreshController
        )
        application.execute()
    }

    nonisolated static func isFrameOnly(_ diff: WorkspaceLayoutDiff) -> Bool {
        diff.visibilityChanges.isEmpty &&
            diff.restoreChanges.isEmpty &&
            diff.deferredHides.isEmpty
    }

    func prepareFrameOnlyUpdates(
        _ changes: [LayoutFrameChange],
        controller: WMController
    ) -> FrameOnlyPreparation {
        var frameUpdates: [AXFrameApplicationTarget] = []
        frameUpdates.reserveCapacity(changes.count)
        var terminalRecoveryFrameUpdates: [AXFrameApplicationTarget] = []
        var onlyForwardNavigationSamples = !changes.isEmpty

        for change in changes {
            if !change.isForwardNavigationSample { onlyForwardNavigationSamples = false }
            guard let (axRef, isNativeFullscreen) = controller.workspaceManager.withEntry(change.token, {
                      ($0.axRef, $0.layoutReason == .nativeFullscreen)
                  }),
                  !isNativeFullscreen
            else {
                continue
            }
            guard let axRef else {
                controller.shellAppWindowManager.setFrame(
                    change.applicationFrame,
                    for: change.token,
                    components: change.components
                )
                continue
            }
            let forceNativeFullscreenRestoreApply = refreshController
                .consumeNativeFullscreenRestoredFrameApply(for: change.token)
            if change.forceApply || forceNativeFullscreenRestoreApply {
                onlyForwardNavigationSamples = false
                controller.axManager.forceApplyNextFrame(for: change.token.windowId)
            }
            let frameUpdate = AXFrameApplicationTarget(
                pid: change.token.pid,
                window: axRef,
                frame: change.applicationFrame,
                components: change.components,
                restoresNativeFullscreen: forceNativeFullscreenRestoreApply,
                allowsPostConfirmationReversion: change.allowsPostConfirmationReversion,
                widthPresetGeneration: change.widthPresetGeneration
            )
            if change.allowsTerminalRecovery {
                terminalRecoveryFrameUpdates.append(frameUpdate)
            } else {
                frameUpdates.append(frameUpdate)
            }
        }

        return FrameOnlyPreparation(
            frameUpdates: frameUpdates,
            terminalRecoveryFrameUpdates: terminalRecoveryFrameUpdates,
            onlyForwardNavigationSamples: onlyForwardNavigationSamples
        )
    }

    private func executeFrameOnly(
        _ diff: WorkspaceLayoutDiff,
        plan: WorkspaceLayoutPlan,
        monitor: Monitor,
        controller: WMController
    ) {
        let preparation = prepareFrameOnlyUpdates(diff.frameChanges, controller: controller)
        let refreshController = refreshController
        Self.applyFrameUpdates(
            preparation.frameUpdates,
            isAnimationTick: plan.isAnimationTick,
            onlyForwardNavigationSamples: preparation.onlyForwardNavigationSamples,
            isInteractiveResize: plan.isInteractiveResize,
            startsMotion: Self.startsMotion(plan, controller: controller),
            displayId: monitor.displayId,
            workspaceId: plan.workspaceId,
            refreshController: refreshController,
            controller: controller
        )
        refreshController.applyWorkspaceMonitorRelocationFrameUpdates(
            preparation.terminalRecoveryFrameUpdates,
            workspaceId: plan.workspaceId,
            monitorId: monitor.id,
            controller: controller
        )
    }

    static func applyFrameUpdates(
        _ frameUpdates: [AXFrameApplicationTarget],
        isAnimationTick: Bool,
        onlyForwardNavigationSamples: Bool = false,
        isInteractiveResize: Bool = false,
        startsMotion: Bool = false,
        displayId: CGDirectDisplayID? = nil,
        workspaceId: WorkspaceDescriptor.ID? = nil,
        refreshController: LayoutRefreshController? = nil,
        controller: WMController
    ) {
        guard !frameUpdates.isEmpty else { return }
        let axManager = controller.axManager
        var canSkipReadback = onlyForwardNavigationSamples
        if !isAnimationTick {
            for update in frameUpdates where axManager.skyLightLivePosition(for: update.windowId) != nil {
                axManager.forceApplyNextFrame(for: update.windowId)
                canSkipReadback = false
            }
        }
        let animationDisplay: CGDirectDisplayID? = if let displayId, let refreshController {
            refreshController.frameAnimationDisplay(on: displayId, in: workspaceId, isAnimationTick: isAnimationTick)
        } else {
            nil
        }
        if startsMotion, axManager.workspaceFrameSettlements.isEmpty {
            axManager.applyFramesParallel(
                frameUpdates.map(axManager.motionFrameTarget), verify: false, animationDisplay: animationDisplay
            )
            return
        }
        guard isInteractiveResize else {
            let skipReadback = canSkipReadback && animationDisplay != nil && axManager.workspaceFrameSettlements.isEmpty
            axManager.applyFramesParallel(
                frameUpdates, verify: !isAnimationTick && !skipReadback, animationDisplay: animationDisplay
            )
            return
        }
        let moves = frameUpdates.filter { $0.components == .position }
        axManager.applyFramesParallel(moves, verify: false)
        axManager.applyFramesParallel(frameUpdates.filter { $0.components != .position })
    }

    // Ticks follow these frames and the settling frame verifies, so a readback here would
    // only hold the app's first animated writes back.
    static func startsMotion(_ plan: WorkspaceLayoutPlan, controller: WMController) -> Bool {
        guard !plan.isAnimationTick, controller.motionPolicy.animationsEnabled else { return false }
        return plan.continuesMotion || plan.animationDirectives.contains {
            if case .startNiriScroll = $0 { true } else { false }
        }
    }

    private func resolveMonitor(
        from snapshot: LayoutMonitorSnapshot,
        controller: WMController
    ) -> Monitor? {
        if let monitor = controller.workspaceManager.monitor(byId: snapshot.monitorId) {
            return monitor
        }

        return controller.workspaceManager.monitors.first(where: { $0.displayId == snapshot.displayId })
    }
}
