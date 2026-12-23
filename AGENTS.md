# SteadyPlay project instructions

## Git commits

- Make one focused commit per feature, bug fix, issue, or documentation change.
- Split requests with multiple independent changes into separate commits. Keep the implementation, tests, and documentation for each change together.
- Review the staged diff before each commit and leave unrelated changes out. Use a short, imperative commit subject that describes the change.

## Version numbers

- Change the release version or build number only when the user explicitly asks for that change. This applies to both `CFBundleShortVersionString` and `CFBundleVersion` in `Info.plist`.

## Build and test

- Run `./build.sh` on macOS with the Xcode Command Line Tools. See [Build and verify](README.md#build-and-verify) for the portable C policy test commands.
- Run the policy tests relevant to the change. Report what you verified and which checks still need macOS.

## Manual verification

- For detection or automation changes, verify on macOS that SteadyPlay detects the start and end of a stream. Check that it restores AWDL and Game Mode when activity ends or the app quits, if SteadyPlay changed those settings.

## Compatibility

- Support Intel and Apple silicon Macs on macOS 13 or later. Keep Game Mode limited to Apple silicon on macOS 14 or later.
- Preserve existing user settings across updates and keep each app's AWDL and Game Mode rules independent.

## Permissions and signing

- Limit the administrator-approved AWDL permission to `/sbin/ifconfig awdl0 up` and `/sbin/ifconfig awdl0 down`.
- Keep the `gamepolicyctl` executable out of Git, release assets, and DMGs. Provision it from local Xcode, a previous installation, or a file selected by the user. Verify its original Apple signature.
- Ask for explicit button approval before setting up AWDL permissions or copying or replacing the Game Mode helper.

## Packaging and releases

- Package a DMG only when the user requests a package or a release.
- Include `SteadyPlay.app`, the `Applications` shortcut, `Source`, and `Read Me.md` in the DMG.
- Name the GitHub release installer `SteadyPlay-<version>.dmg`, using the release tag without its leading `v` or optional build metadata. Keep any pre-release suffix.
- Keep the `SteadyPlay.dmg` compatibility asset on v0.2.5 so earlier versions can update through it.
- Publish a GitHub release only when the user explicitly requests one.
