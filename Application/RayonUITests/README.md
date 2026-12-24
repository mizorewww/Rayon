# Rayon UI tests

Smoke tests that drive the iOS app on a simulator: launch, the shared
Settings layout and font picker, and a Quick Connect session in the Ghostty
terminal (to a closed local port, so no server is contacted).

```sh
make build-ios   # signed ad hoc: unsigned, the app could not save a server
make test-ui     # on a simulator made for the run; needs XcodeGen
```

Screenshots are attached to the result bundle, `.build/DerivedData/UITests.xcresult`.
