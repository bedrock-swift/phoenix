import Foundation
import Testing
import WayGate
@testable import Phoenix

@Test func commandRepliesPreserveTheRequestOrigin() throws {
    let commands = ServerCommands(gameVersion: BedrockProtocol.currentVersion)
    let origin = CommandOrigin(kind: .player, id: UUID(), requestID: "request")
    let request = CommandRequest(commandLine: "  /VERSION  ", origin: origin, version: "1")
    let reply = commands.execute(try CommandRequest(decoding: request.packet()))
    let packet = try reply.packet(protocolVersion: BedrockProtocol.currentNumber)
    #expect(try CommandOutput(decoding: packet, protocolVersion: BedrockProtocol.currentNumber) == reply)
    #expect(reply.origin == origin)
    #expect(reply.successCount == 1)
    #expect(reply.messages.map(\.text) == ["Phoenix for Bedrock \(BedrockProtocol.currentVersion)"])
}

@Test func advertisedCommandsCanBeRunByPlayers() throws {
    let commands = ServerCommands(gameVersion: BedrockProtocol.currentVersion)
    let advertised = try AvailableCommands(decoding: ServerCommands.available.packet())
    #expect(advertised.commands.map(\.name) == ["help", "version", "list"])
    #expect(advertised.enumValues == ["help", "version", "list"])
    #expect(advertised.enums == [.init(name: "command", valueIndices: [0, 1, 2])])

    let origin = CommandOrigin(kind: .player, id: UUID())
    for command in advertised.commands {
        #expect(command.permission == .any)
        let parameters: [AvailableCommands.Parameter] = command.name == "help"
            ? [.init(name: "command", type: 0x300000, optional: true)] : []
        #expect(command.overloads == [.init(parameters: parameters)])
        let request = CommandRequest(commandLine: "/\(command.name)", origin: origin, version: "1")
        #expect(commands.execute(request).successCount == 1)
    }
}

@Test func commandsRejectInvalidArgumentsAndNonPlayerOrigins() {
    let commands = ServerCommands(gameVersion: BedrockProtocol.currentVersion)
    let origin = CommandOrigin(kind: .player, id: UUID())
    let console = CommandOrigin(kind: .devConsole, id: UUID())
    for request in [
        CommandRequest(commandLine: "/version extra", origin: origin, version: "1"),
        CommandRequest(commandLine: "/unknown", origin: origin, version: "1"),
        CommandRequest(commandLine: "/help", origin: console, version: "1"),
        CommandRequest(commandLine: "/help", origin: origin, isInternal: true, version: "1")
    ] {
        let reply = commands.execute(request)
        #expect(reply.successCount == 0)
        #expect(reply.messages.first?.success == false)
    }
}

@Test func listCommandReportsTheCurrentPlayers() throws {
    let commands = ServerCommands(gameVersion: BedrockProtocol.currentVersion)
    let origin = CommandOrigin(kind: .player, id: UUID(), requestID: "list")
    let request = CommandRequest(commandLine: "/list", origin: origin, version: "1")
    let empty = commands.execute(request)
    #expect(empty.messages.map(\.text) == ["Players online: 0"])
    let populated = commands.execute(request, playerNames: ["Alex", "Steve"])
    #expect(populated.origin == origin)
    #expect(populated.successCount == 1)
    #expect(populated.messages.map(\.text) == ["Players online (2): Alex, Steve"])
    let packet = try populated.packet(protocolVersion: BedrockProtocol.currentNumber)
    #expect(try CommandOutput(decoding: packet, protocolVersion: BedrockProtocol.currentNumber) == populated)
    let invalid = CommandRequest(commandLine: "/list extra", origin: origin, version: "1")
    #expect(commands.execute(invalid, playerNames: ["Alex"]).successCount == 0)
}

@Test func helpDescribesIndividualCommands() {
    let commands = ServerCommands(gameVersion: BedrockProtocol.currentVersion)
    let origin = CommandOrigin(kind: .player, id: UUID(), requestID: "help")
    for input in ["/help version", "/HELP /VERSION"] {
        let request = CommandRequest(commandLine: input, origin: origin, version: "1")
        let output = commands.execute(request)
        #expect(output.origin == origin)
        #expect(output.successCount == 1)
        #expect(output.messages.map(\.text) == ["/version: Show the server version"])
    }
    for input in ["/help unknown", "/help version extra"] {
        let request = CommandRequest(commandLine: input, origin: origin, version: "1")
        #expect(commands.execute(request).successCount == 0)
    }
}
