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
    /// Set to `false` to turn off the entire diagnostics and "Send logs" feature for release builds.
    public static let isEnabled: Bool = true
}
