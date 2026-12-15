// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)

import Foundation

/// Single master switch controlling the entire "Send logs" feature.
///
/// Flip `isEnabled` to `false` for a public release build to disable:
/// - In-memory ring buffer and capped log file recording
/// - MetricKit diagnostic payload registration and disk persistence
/// - Diagnostic `.zip` creation and sharing
/// - All "Send Logs" buttons in Settings, sign-in failure, and playback error UI
public enum AstralDiagnosticsConfig {
    /// Enabled automatically in DEBUG builds or when `ASTRAL_ENABLE_DIAGNOSTICS` is defined
    /// (for pre-release hardware testing). Remove `ASTRAL_ENABLE_DIAGNOSTICS` from Release build
    /// settings in `project.yml` before public distribution.
    #if DEBUG || ASTRAL_ENABLE_DIAGNOSTICS
    public static let isEnabled: Bool = true
    #else
    public static let isEnabled: Bool = false
    #endif
}
