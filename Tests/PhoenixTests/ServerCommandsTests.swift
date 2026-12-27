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

    let origin = CommandOrigin(kind: .player, id: UUID())
    for command in advertised.commands {
        #expect(command.permission == .any)
        #expect(command.overloads == [.init()])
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
