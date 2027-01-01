import WayGate

struct ServerCommands {
    private enum Command: String, CaseIterable {
        case help, version, list

        var description: String {
            switch self {
            case .help: "List available commands"
            case .version: "Show the server version"
            case .list: "List online players"
            }
        }
    }

    static let available = AvailableCommands(
        enumValues: Command.allCases.map(\.rawValue),
        enums: [.init(name: "command", valueIndices: Command.allCases.indices.map { UInt32($0) })],
        commands: Command.allCases.map {
            let parameters: [AvailableCommands.Parameter] = $0 == .help
                ? [.init(name: "command", type: 0x300000, optional: true)] : []
            return .init(name: $0.rawValue, description: $0.description, overloads: [.init(parameters: parameters)])
        }
    )

    let gameVersion: String

    func execute(_ request: CommandRequest, playerNames: [String] = []) -> CommandOutput {
        guard request.origin.kind == .player, !request.isInternal else {
            return reply("Command unavailable", to: request, success: false)
        }

        let words = request.commandLine.split(whereSeparator: \.isWhitespace)
        guard let name = words.first, name.first == "/",
              let command = Command(rawValue: name.dropFirst().lowercased()) else {
            return reply("Unknown command", to: request, success: false)
        }
        if command == .help, words.count == 2 {
            let name = words[1].lowercased()
            let lookup = name.hasPrefix("/") ? String(name.dropFirst()) : name
            guard let target = Command(rawValue: lookup) else {
                return reply("Unknown command", to: request, success: false)
            }
            return reply("/\(target.rawValue): \(target.description)", to: request)
        }
        guard words.count == 1 else {
            return reply("Usage: /\(command.rawValue)", to: request, success: false)
        }

        switch command {
        case .help:
            let names = Command.allCases.map { "/\($0.rawValue)" }.joined(separator: ", ")
            return reply("Commands: \(names)", to: request)
        case .list:
            let names = playerNames.joined(separator: ", ")
            let message = playerNames.isEmpty ? "Players online: 0" : "Players online (\(playerNames.count)): \(names)"
            return reply(message, to: request)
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
