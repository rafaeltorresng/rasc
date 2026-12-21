import Foundation

public struct CLIOptions: Sendable, Equatable {
    public let modelPath: String
    public let outputDirectory: String
    public let aecEnabled: Bool
    public let maxMinutes: Int
    public let keepAudio: Bool
    public let vadModelPath: String?
    public let showHelp: Bool

    public init(
        modelPath: String,
        outputDirectory: String,
        aecEnabled: Bool = true,
        maxMinutes: Int = 240,
        keepAudio: Bool = false,
        vadModelPath: String? = nil,
        showHelp: Bool = false
    ) {
        self.modelPath = modelPath
        self.outputDirectory = outputDirectory
        self.aecEnabled = aecEnabled
        self.maxMinutes = maxMinutes
        self.keepAudio = keepAudio
        self.vadModelPath = vadModelPath
        self.showHelp = showHelp
    }

    public static let usage: String = """
    Usage:
      MeetingProbe --model <path> --out <dir> [--aec on|off] [--max-minutes <n>] [--keep-audio] [--vad-model <dir>] [--help]

    Options:
      --model <path>        Path to local Fluid Speech Pro model directory (never downloaded).
      --out <dir>           Output directory for <date>-meeting.md and <date>-metrics.json.
      --aec on|off          Enable AVAudioEngine voice processing (default: on).
      --max-minutes <n>     Maximum session length in minutes (default: 240).
      --keep-audio          Write debug WAV files to --out (default: off; audio stays in memory).
      --vad-model <dir>     Optional local directory containing silero-vad-unified-256ms-v6.0.0.mlmodelc.
                            Defaults to offline adaptive energy VAD (no downloads).
      --help, -h            Show this help and exit.
    """

    public enum ParseError: Error, LocalizedError, Equatable {
        case missingValue(String)
        case invalidValue(flag: String, value: String)
        case unknownFlag(String)
        case missingRequired(String)

        public var errorDescription: String? {
            switch self {
            case .missingValue(let flag):
                "Missing value for \(flag)."
            case .invalidValue(let flag, let value):
                "Invalid value '\(value)' for \(flag)."
            case .unknownFlag(let flag):
                "Unknown argument: \(flag)."
            case .missingRequired(let flag):
                "Missing required argument: \(flag)."
            }
        }
    }

    public static func parse(arguments: [String]) throws -> CLIOptions {
        var modelPath: String?
        var outputDirectory: String?
        var aecEnabled = true
        var maxMinutes = 240
        var keepAudio = false
        var vadModelPath: String?

        var index = 0
        while index < arguments.count {
            let arg = arguments[index]
            switch arg {
            case "--help", "-h":
                return CLIOptions(
                    modelPath: "",
                    outputDirectory: "",
                    aecEnabled: aecEnabled,
                    maxMinutes: maxMinutes,
                    keepAudio: keepAudio,
                    vadModelPath: vadModelPath,
                    showHelp: true
                )
            case "--model":
                guard index + 1 < arguments.count else { throw ParseError.missingValue(arg) }
                let value = arguments[index + 1]
                guard !value.isEmpty, !value.hasPrefix("--") else { throw ParseError.invalidValue(flag: arg, value: value) }
                modelPath = value
                index += 2
            case "--out":
                guard index + 1 < arguments.count else { throw ParseError.missingValue(arg) }
                let value = arguments[index + 1]
                guard !value.isEmpty, !value.hasPrefix("--") else { throw ParseError.invalidValue(flag: arg, value: value) }
                outputDirectory = value
                index += 2
            case "--aec":
                guard index + 1 < arguments.count else { throw ParseError.missingValue(arg) }
                let value = arguments[index + 1].lowercased()
                switch value {
                case "on", "true", "1": aecEnabled = true
                case "off", "false", "0": aecEnabled = false
                default: throw ParseError.invalidValue(flag: arg, value: arguments[index + 1])
                }
                index += 2
            case "--max-minutes":
                guard index + 1 < arguments.count else { throw ParseError.missingValue(arg) }
                let value = arguments[index + 1]
                guard let parsed = Int(value), parsed > 0, parsed <= 1440 else {
                    throw ParseError.invalidValue(flag: arg, value: value)
                }
                maxMinutes = parsed
                index += 2
            case "--keep-audio":
                keepAudio = true
                index += 1
            case "--vad-model":
                guard index + 1 < arguments.count else { throw ParseError.missingValue(arg) }
                let value = arguments[index + 1]
                guard !value.isEmpty, !value.hasPrefix("--") else { throw ParseError.invalidValue(flag: arg, value: value) }
                vadModelPath = value
                index += 2
            default:
                throw ParseError.unknownFlag(arg)
            }
        }

        guard let modelPath else { throw ParseError.missingRequired("--model") }
        guard let outputDirectory else { throw ParseError.missingRequired("--out") }

        return CLIOptions(
            modelPath: expandTilde(modelPath),
            outputDirectory: expandTilde(outputDirectory),
            aecEnabled: aecEnabled,
            maxMinutes: maxMinutes,
            keepAudio: keepAudio,
            vadModelPath: vadModelPath.map(expandTilde),
            showHelp: false
        )
    }

    private static func expandTilde(_ path: String) -> String {
        (path as NSString).expandingTildeInPath
    }
}
