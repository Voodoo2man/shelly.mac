# Shelly Mac

Native SwiftUI macOS app for discovering and managing Shelly devices on a local network.

## Build

Open `Untitled Project.xcodeproj` in Xcode and build the `MyApp` target. The project currently targets macOS 26.6.

The app discovers Shelly devices over Bonjour and communicates with them over their local HTTP/RPC interfaces. Credentials are stored in the macOS Keychain by the app.
