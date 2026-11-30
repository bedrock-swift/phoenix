import WayGate

struct ServerCommands {
    let gameVersion: String

    func execute(_ request: CommandRequest) -> CommandOutput {
        guard request.origin.kind == .player, !request.isInternal else {
            return reply("Command unavailable", to: request, success: false)
        }

        let words = request.commandLine.split(whereSeparator: \.isWhitespace)
        guard let name = words.first, name.first == "/" else {
            return reply("Unknown command", to: request, success: false)
        }

        switch name.dropFirst().lowercased() {
        case "help":
            return words.count == 1
                ? reply("Commands: /help, /version", to: request)
                : reply("Usage: /help", to: request, success: false)
        case "version":
            return words.count == 1
                ? reply("Phoenix for Bedrock \(gameVersion)", to: request)
                : reply("Usage: /version", to: request, success: false)
        default:
            return reply("Unknown command", to: request, success: false)
        }
    }

    private func reply(_ text: String, to request: CommandRequest, success: Bool = true) -> CommandOutput {
        CommandOutput(
            origin: request.origin, outputType: .allOutput, successCount: success ? 1 : 0,
            messages: [.init(text: text, success: success)]
        )
    }
}
