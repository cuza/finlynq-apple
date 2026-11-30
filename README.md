# Finlynq for iPhone, iPad and Mac

A native SwiftUI client for [Finlynq](https://github.com/finlynq/finlynq), the open-source personal finance tracker. It signs in to any Finlynq server, finlynq.com or your own, and uses the same REST API as the web app.

It covers Home, Activity, Budget, Bills, Goals, Accounts, Investments, Debts, Insights, the import review queue and Settings, including category editing. On iPhone it can also log Apple Pay purchases through a Shortcuts automation (see [Shortcuts/README.md](Shortcuts/README.md)).

Requires iOS 18 or macOS 15.

## Build

You need Xcode 27.2 or later, [XcodeGen](https://github.com/yonaskolb/XcodeGen) 2.46 or later, and [SwiftLint](https://github.com/realm/SwiftLint).

```sh
brew install xcodegen swiftlint
xcodegen generate
open Finlynq.xcodeproj
```

To sign with your own Apple developer team, create `Config/Local.xcconfig` (it is gitignored):

```
DEVELOPMENT_TEAM = <your team id>
```

Without it, pass `CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM=` to `xcodebuild` to sign ad-hoc, which is enough for the simulator and the Mac.

## Tests

```sh
swiftlint --strict
xcodebuild -project Finlynq.xcodeproj -scheme Finlynq -destination 'platform=macOS' -only-testing:FinlynqTests test
xcodebuild -project Finlynq.xcodeproj -scheme FinlynqUI -destination 'platform=iOS Simulator,name=iPhone 17' test
```

The unit tests run on macOS. The UI tests run the app against the saved responses in `Fixtures/`, with no server.

`FINLYNQ_FIXTURES=1` runs the app on those saved responses. They were recorded from the public demo account on finlynq.com.

## Layout

- `Finlynq/API`: the REST client and models.
- `Finlynq/Features`: one folder per screen.
- `Finlynq/Design`: colors, icons, charts and the width classes that pick a layout.

## License

AGPL-3.0, the same license as Finlynq. See [LICENSE](LICENSE).
