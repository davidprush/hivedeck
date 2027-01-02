import Foundation

/// Combines the authoritative runtime memory guard with the model-fit advisor pre-load check.
/// Guarantee: the advisor may ONLY make loading more conservative, never allow a load
/// that the runtime guard would block.
public struct CombinedLoadDecision: Equatable, Sendable {
    public let allowed: Bool
    public let blockedByRuntimeGuard: Bool
    public let blockedByFitAdvisor: Bool
    public let warningMessage: String?
    public let reason: String

    public init(
        allowed: Bool,
        blockedByRuntimeGuard: Bool,
        blockedByFitAdvisor: Bool,
        warningMessage: String?,
        reason: String
    ) {
        self.allowed = allowed
        self.blockedByRuntimeGuard = blockedByRuntimeGuard
        self.blockedByFitAdvisor = blockedByFitAdvisor
        self.warningMessage = warningMessage
        self.reason = reason
    }
}

public enum LoadGatePolicy {
    public static func evaluate(
        runtimeGuardAllowed: Bool,
        runtimeGuardReason: String,
        fitResult: ModelFitResult
    ) -> CombinedLoadDecision {
        // Authoritative runtime guard always wins on block.
        if !runtimeGuardAllowed {
            return CombinedLoadDecision(
                allowed: false,
                blockedByRuntimeGuard: true,
                blockedByFitAdvisor: !fitResult.allowsLoad,
                warningMessage: nil,
                reason: runtimeGuardReason
            )
        }

        // Advisor can make loading more conservative (block when excluded or does not fit).
        switch fitResult.category {
        case .excludedByPolicy:
            return CombinedLoadDecision(
                allowed: false,
                blockedByRuntimeGuard: false,
                blockedByFitAdvisor: true,
                warningMessage: nil,
                reason: fitResult.reason
            )
        case .doesNotFit:
            return CombinedLoadDecision(
                allowed: false,
                blockedByRuntimeGuard: false,
                blockedByFitAdvisor: true,
                warningMessage: nil,
                reason: "Blocked by model-fit advisor: \(fitResult.reason)"
            )
        case .tight:
            return CombinedLoadDecision(
                allowed: true,
                blockedByRuntimeGuard: false,
                blockedByFitAdvisor: false,
                warningMessage: fitResult.reason,
                reason: fitResult.reason
            )
        case .unknown:
            return CombinedLoadDecision(
                allowed: true,
                blockedByRuntimeGuard: false,
                blockedByFitAdvisor: false,
                warningMessage: "Fit unknown (\(fitResult.reason)) — proceeding under runtime memory guard.",
                reason: runtimeGuardReason
            )
        case .fits:
            return CombinedLoadDecision(
                allowed: true,
                blockedByRuntimeGuard: false,
                blockedByFitAdvisor: false,
                warningMessage: nil,
                reason: fitResult.reason
            )
        }
    }
}
