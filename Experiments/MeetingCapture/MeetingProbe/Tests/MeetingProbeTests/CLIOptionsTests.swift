import Foundation
import MeetingProbeCore
import Testing

@Suite("CLIOptions")
struct CLIOptionsTests {
    @Test("Parses valid options with defaults")
    func parsesDefaults() throws {
        let opts = try CLIOptions.parse(arguments: ["--model", "/tmp/model", "--out", "/tmp/out"])
        #expect(opts.modelPath == "/tmp/model")
        #expect(opts.outputDirectory == "/tmp/out")
        #expect(opts.aecEnabled == true)
        #expect(opts.maxMinutes == 240)
        #expect(opts.keepAudio == false)
        #expect(opts.vadModelPath == nil)
        #expect(opts.showHelp == false)
    }

    @Test("Parses explicit flags")
    func parsesExplicitFlags() throws {
        let opts = try CLIOptions.parse(arguments: [
            "--model", "/tmp/m",
            "--out", "/tmp/o",
            "--aec", "off",
            "--max-minutes", "90",
            "--keep-audio",
            "--vad-model", "/tmp/vad"
        ])
        #expect(opts.aecEnabled == false)
        #expect(opts.maxMinutes == 90)
        #expect(opts.keepAudio == true)
        #expect(opts.vadModelPath == "/tmp/vad")
    }

    @Test("Handles --help cleanly")
    func parsesHelp() throws {
        let opts = try CLIOptions.parse(arguments: ["--help"])
        #expect(opts.showHelp == true)
    }

    @Test("Rejects invalid args")
    func rejectsInvalidArgs() {
        #expect(throws: CLIOptions.ParseError.self) {
            try CLIOptions.parse(arguments: ["--model", "/tmp/m"])
        }
        #expect(throws: CLIOptions.ParseError.self) {
            try CLIOptions.parse(arguments: ["--model", "/tmp/m", "--out", "/tmp/o", "--aec", "maybe"])
        }
        #expect(throws: CLIOptions.ParseError.self) {
            try CLIOptions.parse(arguments: ["--model", "/tmp/m", "--out", "/tmp/o", "--max-minutes", "0"])
        }
        #expect(throws: CLIOptions.ParseError.self) {
            try CLIOptions.parse(arguments: ["--model", "/tmp/m", "--out", "/tmp/o", "--bogus"])
        }
    }
}
