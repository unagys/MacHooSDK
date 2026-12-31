import Foundation
import MacHooSDK

// MARK: - Launch Option Errors

/// Describes command-line argument parsing failures for `machoo-sim`.
public enum SimulatorLaunchOptionsError: Error, Sendable, Equatable, LocalizedError {

    /// A flag requiring an argument value was passed at the end of the argument list or with an empty value.
    case missingValue(flag: String)

    /// An unrecognized command-line flag was supplied.
    case unknownFlag(String)

    /// The requested `--scenario` identifier does not match any scenario in `SimulatorScenarioCatalog`.
    case unknownScenario(String)

    /// Returns a human-readable diagnostic describing the invalid command-line input.
    public var errorDescription: String? {

        switch self {
        case .missingValue(let flag):
            "Missing required value for \(flag)."
        case .unknownFlag(let flag):
            "Unknown option '\(flag)'. Run with --help for usage."
        case .unknownScenario(let id):
            "Unknown scenario '\(id)'. Run with --list-scenarios to see available scenario IDs."
        }

    }

}

// MARK: - Launch Options

/// Encapsulates parsed command-line options for the standalone `machoo-sim` executable.
public struct SimulatorLaunchOptions: Sendable, Equatable {

    // MARK: - Properties

    /// Filesystem URL of the local Unix domain socket bound by `MacHooIPCServer`.
    public let socketURL: URL

    /// Indicates whether the opt-in development inspector should open immediately at launch.
    public let inspect: Bool

    /// Optional canonical scenario identifier from `SimulatorScenarioCatalog` to execute on startup.
    public let scenarioID: String?

    /// Indicates whether `machoo-sim` should run a headless socket readiness self-check and exit.
    public let selfCheck: Bool

    /// Indicates whether `machoo-sim` should print the scenario catalog and exit.
    public let listScenarios: Bool

    /// Indicates whether `machoo-sim` should print CLI usage instructions and exit.
    public let showHelp: Bool
    /// Keep the simulator serving IPC without activating an AppKit window.
    public let headless: Bool

    // MARK: - Initialization

    /// Creates parsed simulator launch options.
    ///
    /// - Parameters:
    ///   - socketURL: Unix domain socket path bound by the simulator server.
    ///   - inspect: Pass `true` to open the opt-in development inspector at launch.
    ///   - scenarioID: Optional canonical scenario ID to execute after server startup.
    ///   - selfCheck: Pass `true` to run headless socket readiness verification and exit.
    ///   - listScenarios: Pass `true` to print available deterministic scenarios and exit.
    ///   - showHelp: Pass `true` to print CLI usage and exit.
    public init(
        socketURL: URL = MacHooSDK.defaultSocketURL,
        inspect: Bool = false,
        scenarioID: String? = nil,
        selfCheck: Bool = false,
        listScenarios: Bool = false,
        showHelp: Bool = false,
        headless: Bool = false
    ) {

        self.socketURL     = socketURL
        self.inspect       = inspect
        self.scenarioID    = scenarioID
        self.selfCheck     = selfCheck
        self.listScenarios = listScenarios
        self.showHelp      = showHelp
        self.headless      = headless

    }

    // MARK: - Parsing

    /// Parses command-line arguments (excluding `argv[0]`) into validated `SimulatorLaunchOptions`.
    ///
    /// Supported flags:
    /// - `--socket <path>` / `--socket=<path>`
    /// - `--inspect`
    /// - `--scenario <id>` / `--scenario=<id>`
    /// - `--self-check`
    /// - `--list-scenarios`
    /// - `--help` / `-h`
    ///
    /// - Parameters:
    ///   - arguments: Raw argument strings following the executable name.
    ///   - defaultSocketURL: Fallback Unix socket URL when `--socket` is omitted.
    ///
    /// - Returns: Validated `SimulatorLaunchOptions`.
    ///
    /// - Throws: `SimulatorLaunchOptionsError` if a flag is unknown, missing its value, or names an unknown scenario.
    public static func parse(
        _ arguments: [String],
        defaultSocketURL: URL = MacHooSDK.defaultSocketURL
    ) throws(SimulatorLaunchOptionsError) -> SimulatorLaunchOptions {

        var socketURL     = defaultSocketURL
        var inspect       = false
        var scenarioID: String?
        var selfCheck     = false
        var listScenarios = false
        var showHelp      = false
        var headless      = false

        var index = 0
        while index < arguments.count {

            let arg = arguments[index]

            if arg == "--inspect" {

                inspect = true
                index += 1

            } else if arg == "--headless" {

                headless = true
                index += 1

            } else if arg == "--self-check" {

                selfCheck = true
                index += 1

            } else if arg == "--list-scenarios" {

                listScenarios = true
                index += 1

            } else if arg == "--help" || arg == "-h" {

                showHelp = true
                index += 1

            } else if arg == "--socket" {

                guard index + 1 < arguments.count else {

                    throw .missingValue(flag: "--socket")

                }
                let value = arguments[index + 1].trimmingCharacters(in: .whitespacesAndNewlines)
                guard !value.isEmpty, !value.hasPrefix("-") else {

                    throw .missingValue(flag: "--socket")

                }
                socketURL = URL(fileURLWithPath: value)
                index += 2

            } else if arg.hasPrefix("--socket=") {

                let value = String(arg.dropFirst("--socket=".count)).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !value.isEmpty else {

                    throw .missingValue(flag: "--socket")

                }
                socketURL = URL(fileURLWithPath: value)
                index += 1

            } else if arg == "--scenario" {

                guard index + 1 < arguments.count else {

                    throw .missingValue(flag: "--scenario")

                }
                let raw = arguments[index + 1].trimmingCharacters(in: .whitespacesAndNewlines)
                guard !raw.isEmpty, !raw.hasPrefix("-") else {

                    throw .missingValue(flag: "--scenario")

                }
                guard let canonical = SimulatorScenarioCatalog.canonicalID(for: raw) else {

                    throw .unknownScenario(raw)

                }
                scenarioID = canonical
                index += 2

            } else if arg.hasPrefix("--scenario=") {

                let raw = String(arg.dropFirst("--scenario=".count)).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !raw.isEmpty else {

                    throw .missingValue(flag: "--scenario")

                }
                guard let canonical = SimulatorScenarioCatalog.canonicalID(for: raw) else {

                    throw .unknownScenario(raw)

                }
                scenarioID = canonical
                index += 1

            } else {

                throw .unknownFlag(arg)

            }

        }

        return SimulatorLaunchOptions(
            socketURL: socketURL,
            inspect: inspect,
            scenarioID: scenarioID,
            selfCheck: selfCheck,
            listScenarios: listScenarios,
            showHelp: showHelp,
            headless: headless
        )

    }

    // MARK: - Usage Text

    /// Returns formatted CLI help text describing all supported `machoo-sim` flags.
    public static var usageText: String {

        """
        Usage: machoo-sim [options]

        Options:
          --socket <path>       Bind the local AF_UNIX IPC server to a custom socket path.
          --inspect             Open the opt-in development inspector immediately at launch.
          --scenario <id>       Execute a deterministic named IPC scenario after startup.
          --list-scenarios      Print all available deterministic scenario identifiers and exit.
          --self-check          Verify socket bind/unlink health headlessly and print JSON status.
          --headless            Keep serving extensions without creating a window.
          -h, --help            Show this usage message and exit.
        """

    }

}
