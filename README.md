<div align="center">

# Phoenix

Minecraft Bedrock Edition server in Swift

![Swift 6.1+](https://img.shields.io/badge/Swift-6.1%2B-orange?style=flat-square&logo=swift)
![NetherNet](https://img.shields.io/badge/transport-NetherNet-orange?style=flat-square)
[![MIT license](https://img.shields.io/github/license/bedrock-swift/phoenix?style=flat-square)](LICENSE)

<img src="assets/phoenix.png" width="720" alt="An orange swift perched on a grass block">

<a href="https://dsc.gg/bedrock-swift"><img src="https://bedrock-swift-discord.truetemm.workers.dev/discord.svg" width="320" alt="Bedrock Swift on Discord"></a>

</div>

Phoenix uses [WayGate](https://github.com/bedrock-swift/waygate) for the game protocol and [NetherNet](https://github.com/bedrock-swift/nethernet) for transport. It currently serves a flat world.

## Getting started

The server runs on Linux with Swift 6.1 or later and [libdatachannel](https://github.com/paullouisageneau/libdatachannel). Copy the example configuration and set the path to the shared library.

```sh
cp config.example.json config.json
swift run phoenix config.json
```

The example binds to loopback. For remote clients, set an IPv4 listen address and allow both TCP and UDP on the configured port. An optional `signingKey` points to a P-384 private key in PEM format for a stable server identity.

## Testing

```sh
swift test
```
