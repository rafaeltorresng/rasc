import Foundation
import MeetingProbeCore

let args = Array(CommandLine.arguments.dropFirst())
let options: CLIOptions
do {
    options = try CLIOptions.parse(arguments: args)
} catch {
    fputs("Error: \(error.localizedDescription)\n\n\(CLIOptions.usage)\n", stderr)
    exit(1)
}

if options.showHelp {
    print(CLIOptions.usage)
    exit(0)
}

let code = await MeetingProbeApp.run(options: options)
exit(code)
