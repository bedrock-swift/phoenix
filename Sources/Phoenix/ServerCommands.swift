import WayGate

struct ServerCommands {
    private enum Command: String, CaseIterable {
        case help, version

        var description: String {
            switch self {
            case .help: "List available commands"
            case .version: "Show the server version"
            }
        }
    }

    static let available = AvailableCommands(commands: Command.allCases.map {
        .init(name: $0.rawValue, description: $0.description)
    })

    let gameVersion: String

    func execute(_ request: CommandRequest) -> CommandOutput {
        guard request.origin.kind == .player, !request.isInternal else {
            return reply("Command unavailable", to: request, success: false)
        }

        let words = request.commandLine.split(whereSeparator: \.isWhitespace)
        guard let name = words.first, name.first == "/",
              let command = Command(rawValue: name.dropFirst().lowercased()) else {
            return reply("Unknown command", to: request, success: false)
        }
        guard words.count == 1 else {
            return reply("Usage: /\(command.rawValue)", to: request, success: false)
        }

        switch command {
        case .help:
            let names = Command.allCases.map { "/\($0.rawValue)" }.joined(separator: ", ")
            return reply("Commands: \(names)", to: request)
        case .version:
            return reply("Phoenix for Bedrock \(gameVersion)", to: request)
        }
    }

    private func reply(_ text: String, to request: CommandRequest, success: Bool = true) -> CommandOutput {
        CommandOutput(
            origin: request.origin, outputType: .allOutput, successCount: success ? 1 : 0,
            messages: [.init(text: text, success: success)]
        )
    }
}
