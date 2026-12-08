# Shelly Studio

Native SwiftUI macOS app for discovering and managing Shelly devices on a local network.

<a href="https://www.paypal.com/donate/?hosted_button_id=3RJQGSJNRSHUJ">
  <img src=".github/Donate_eng.png" alt="Mit PayPal spenden" width="220">
</a>

## Build

Open `Untitled Project.xcodeproj` in Xcode and build the `MyApp` target. The project currently targets macOS 26.6.

The app discovers Shelly devices over Bonjour and communicates with them over their local HTTP/RPC interfaces. Credentials are stored in the macOS Keychain by the app.
