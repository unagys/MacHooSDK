import Foundation

// MARK: - Watchdog Verdict

/// Represents the enforcement decision produced by `ResourceBudgetPolicy.evaluate(_:)`.
public enum ResourceWatchdogVerdict: String, Sendable, Hashable, Codable {

    /// Plugin is well within memory, CPU, and IPC budgets.
    case healthy

    /// Plugin crossed a soft warning threshold and should be surfaced in Dev Inspector.
    case warning

    /// Plugin exceeded its IPC burst rate and should have non-critical upserts throttled.
    case throttle

    /// Plugin breached a hard memory or sustained CPU limit and should be hibernated or terminated.
    case hibernate

}

// MARK: - Resource Telemetry Snapshot

/// Captures live physical memory, CPU, IPC throughput, and lifecycle state for one out-of-process plugin.
public struct ExtensionTelemetrySnapshot: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// Reverse-DNS identifier of the monitored plugin.
    public let pluginID: String

    /// Operating system process identifier, or `nil` while hibernated (0 MB RAM).
    public let processID: Int32?

    /// Resident physical memory footprint in bytes (`0` when hibernated).
    public let residentBytes: UInt64

    /// Sampled CPU usage percentage over the last measurement window.
    public let cpuPercent: Double

    /// Outbound IPC frame rate (frames per second) over the last measurement window.
    public let ipcFramesPerSecond: Double

    /// Indicates whether the plugin process is currently hibernated at zero resident memory.
    public let isHibernated: Bool

    /// Indicates whether the host is actively throttling outbound upserts from this plugin.
    public let isThrottled: Bool

    /// Timestamp when this telemetry sample was collected.
    public let sampledAt: Date

    // MARK: - Lifecycle

    /// Creates a plugin resource telemetry snapshot.
    ///
    /// - Parameters:
    ///   - pluginID: Reverse-DNS plugin identifier.
    ///   - processID: Live OS PID, or `nil` if hibernated.
    ///   - residentBytes: Resident memory in bytes.
    ///   - cpuPercent: Sampled CPU percentage.
    ///   - ipcFramesPerSecond: Observed IPC upsert/frame rate per second.
    ///   - isHibernated: `true` when the child process is stopped for idle memory savings.
    ///   - isThrottled: `true` when rate-limiting is currently engaged.
    ///   - sampledAt: Sampling timestamp; defaults to the current date.
    public init(
        pluginID: String,
        processID: Int32? = nil,
        residentBytes: UInt64 = 0,
        cpuPercent: Double = 0,
        ipcFramesPerSecond: Double = 0,
        isHibernated: Bool = false,
        isThrottled: Bool = false,
        sampledAt: Date = Date()
    ) {

        self.pluginID           = pluginID
        self.processID          = processID
        self.residentBytes      = residentBytes
        self.cpuPercent         = cpuPercent.isFinite ? max(0, cpuPercent) : 0
        self.ipcFramesPerSecond = ipcFramesPerSecond.isFinite ? max(0, ipcFramesPerSecond) : 0
        self.isHibernated       = isHibernated
        self.isThrottled        = isThrottled
        self.sampledAt          = sampledAt

    }

}

// MARK: - Resource Budget Policy

/// Enforces ultra-lightweight RAM, CPU, and IPC ceilings across installed out-of-process extensions.
public struct ResourceBudgetPolicy: Sendable, Hashable, Codable {

    // MARK: - Constants

    /// Default lightweight resource budget (25 MiB RSS ceiling, 10 frames/sec IPC ceiling, 15% sustained CPU ceiling).
    public static let `default` = ResourceBudgetPolicy()

    // MARK: - Properties

    /// Soft memory warning threshold in bytes (defaults to `16 MiB`).
    public let warningRSSBytes: UInt64

    /// Hard memory ceiling in bytes triggering hibernation or restart (defaults to `25 MiB`).
    public let maxRSSBytes: UInt64

    /// Maximum sustained CPU percentage before flagging or hibernating (defaults to `15.0%`).
    public let maxCPUPercent: Double

    /// Maximum IPC upsert frames per second before engaging automatic throttling (defaults to `10.0`).
    public let maxIPCFramesPerSecond: Double

    // MARK: - Lifecycle

    /// Creates a resource watchdog budget policy.
    ///
    /// - Parameters:
    ///   - warningRSSBytes: Soft RSS warning threshold in bytes; defaults to `16 MiB`.
    ///   - maxRSSBytes: Hard RSS limit in bytes; defaults to `25 MiB`.
    ///   - maxCPUPercent: Maximum sustained CPU percentage; defaults to `15.0`.
    ///   - maxIPCFramesPerSecond: Maximum IPC frames per second before throttling; defaults to `10.0`.
    public init(
        warningRSSBytes: UInt64 = 16 * 1_024 * 1_024,
        maxRSSBytes: UInt64 = 25 * 1_024 * 1_024,
        maxCPUPercent: Double = 15.0,
        maxIPCFramesPerSecond: Double = 10.0
    ) {

        self.warningRSSBytes       = min(warningRSSBytes, maxRSSBytes)
        self.maxRSSBytes           = max(1_024 * 1_024, maxRSSBytes)
        self.maxCPUPercent         = max(1.0, maxCPUPercent)
        self.maxIPCFramesPerSecond = max(1.0, maxIPCFramesPerSecond)

    }

    // MARK: - Evaluation

    /// Evaluates `snapshot` against configured memory, CPU, and IPC ceilings.
    ///
    /// - Parameter snapshot: Latest resource sample captured for an extension.
    ///
    /// - Returns: The strictest applicable `ResourceWatchdogVerdict`.
    public func evaluate(_ snapshot: ExtensionTelemetrySnapshot) -> ResourceWatchdogVerdict {

        if snapshot.isHibernated { return .healthy }

        // Hard memory or sustained CPU breaches take precedence over rate throttling because a runaway
        // allocator or spin-loop threatens the entire host's energy and physical RAM budget.
        if snapshot.residentBytes > maxRSSBytes || snapshot.cpuPercent > maxCPUPercent {

            return .hibernate

        }
        if snapshot.ipcFramesPerSecond > maxIPCFramesPerSecond {

            return .throttle

        }
        if snapshot.residentBytes >= warningRSSBytes || snapshot.cpuPercent >= (maxCPUPercent * 0.7) {

            return .warning

        }
        return .healthy

    }

}
