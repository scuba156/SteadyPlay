# SteadyPlay project instructions

## Git commits

- Make one focused commit per feature, bug fix, issue, or documentation change.
- Split requests with multiple independent changes into separate commits. Keep the implementation, tests, and documentation for each change together.
- Review the staged diff before each commit and leave unrelated changes out. Use a short, imperative commit subject that describes the change.

## Version numbers

- Change the release version or build number only when the user explicitly asks for that change. This applies to both `CFBundleShortVersionString` and `CFBundleVersion` in `Info.plist`.
