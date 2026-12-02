import Foundation
import Testing
import WayGate
@testable import Phoenix

@Test func commandRepliesPreserveTheRequestOrigin() throws {
    let commands = ServerCommands(gameVersion: "1.26.60")
    let origin = CommandOrigin(kind: .player, id: UUID(), requestID: "request")
    let request = CommandRequest(commandLine: "  /VERSION  ", origin: origin, version: "1")
    let reply = commands.execute(try CommandRequest(decoding: request.packet()))
    #expect(try CommandOutput(decoding: reply.packet()) == reply)
    #expect(reply.origin == origin)
    #expect(reply.successCount == 1)
    #expect(reply.messages.map(\.text) == ["Phoenix for Bedrock 1.26.60"])
}

@Test func advertisedCommandsCanBeRunByPlayers() throws {
    let commands = ServerCommands(gameVersion: "1.26.60")
    let advertised = try AvailableCommands(decoding: ServerCommands.available.packet())
    #expect(advertised.commands.map(\.name) == ["help", "version"])

    let origin = CommandOrigin(kind: .player, id: UUID())
    for command in advertised.commands {
        #expect(command.permission == .any)
        #expect(command.overloads == [.init()])
        let request = CommandRequest(commandLine: "/\(command.name)", origin: origin, version: "1")
        #expect(commands.execute(request).successCount == 1)
    }
}

@Test func commandsRejectInvalidArgumentsAndNonPlayerOrigins() {
    let commands = ServerCommands(gameVersion: "1.26.60")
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
