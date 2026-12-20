# Psi iOS apps

This folder now contains two SwiftUI apps with a shared Psi Code visual language:

- **`bot/` — Bot**: a SwiftUI-only Grok-style multi-bot client. The hamburger—or a right-edge swipe from the chat—slides the chat away to a full-screen **Bots** feed; the title is small grey text and rows have no selection highlight. Bot replies sit in clean grey bubbles with an iMessage bottom-left tail; your messages use the bot's color with a bottom-right tail. No message carries a profile picture or timestamp. Long-press any message for the emoji reaction bar plus Reply and Copy; Reply quotes the message above the composer. The top-center bot profile symbol is tappable to rename. New Bot offers desktop **Grok Bot** mascot shapes plus an SF Symbol mode, and the composer has a leading + for photos/files. The UI uses the desktop Bot palette (`#121212` canvas, `#2C2C2E` assistant bubbles) with no name/tagline text at the top. The app ships wired to the always-on chat harness—no sign-in or connection screen.
- **`psi/` — Psi**: the normal personal-assistant chat plus a **Code** feed of Psi Code sessions from your Mac. The compact symbol-only Chat/Code switcher sits at the top center; its Code icon is the cube.

The apps share `PsiMobileKit`: the dark palette, spinning cube and working-shimmer animations, avatars/symbols, markdown/code cards, message rows, composers, and cloud clients. Bot uses the Plane app icon; the Psi app uses the Cube app icon. The Bot default personas are Assistant, Scout, and Builder, each with a symbol. Hold a bot chat or a code chat to rename it (code renames are local to the phone).

The Bot chat harness lives at `psi-chat` on Cloud Run. It gives each bot its own conversation ID, web search/fetch, and durable profile memory (for example, "I study computer science" is remembered and recalled in a new chat). The app also persists its bot list, threads, selected bot, and symbols locally, while the harness persists conversations and the profile in GCS. The app build contains a bundled `chat-backend.json` (ignored by git) so there is no user setup step.

Attachments are copied into the app's storage, shown as thumbnails in the composer and chat, and their extracted text is sent with the turn (plain text/source files, PDFs, and image OCR/classification). The composer + supports Photo Library and Files; the chat keyboard can be dismissed from its grabber or by tapping the hamburger, and scrolling the transcript does not dismiss it.

Open `PsiApps.xcworkspace` to see both apps in one Xcode window. The old single-chat `PsiPhone` project at this level is the previous pilot and is kept for reference.

## Previews

Rendered from the shared SwiftUI views with sample data:

| Bot chat | Bots feed |
| --- | --- |
| ![Bot chat](Previews/bot.png) | ![Bots feed](Previews/bot-chats.png) |

| Message actions | New bot |
| --- | --- |
| ![Message actions](Previews/bot-actions.png) | ![New bot](Previews/bot-new.png) |

| Psi Chat | Psi Code feed |
| --- | --- |
| ![Psi Chat](Previews/psi-chat.png) | ![Psi Code](Previews/psi-code.png) |

## Build

Requires Xcode 16 or later.

```bash
cd app-layer/ios
(cd bot && xcodegen generate)
(cd psi && xcodegen generate)
open PsiApps.xcworkspace
```

Select the **Bot** or **Psi** scheme, choose an iPhone/simulator, and set a Development Team in Signing & Capabilities.

The shared package can be compile-checked without opening Xcode:

```bash
cd app-layer/ios/PsiMobileKit
SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk swift build
```

## Connections

The Psi app has a Settings button with its **Connections** sheet. The Bot app does not: its chat harness endpoint/token is baked into the build for the single owner.

The Psi app also has a **Code history** section. Use your `code.example.com` Access service-token pair and paste a JSON config if you prefer. Psi app secrets are stored in the iOS Keychain, not in the repository.

The models and engine keys stay on the server/Mac. Bot chats use the always-on chat harness; normal Psi chats and Psi Code coding sessions remain separate backend conversations.

## Architecture

See [ARCHITECTURE.md](ARCHITECTURE.md) for the Cloud Run/Firestore/Access layout, session presence flow, auth boundaries, and limits.
