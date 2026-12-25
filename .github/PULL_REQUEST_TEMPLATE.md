## Summary

<!-- Briefly explain what this PR changes and why. -->

## Related Issue

<!-- Fixes #123 (if applicable) -->

## Changes

- 

## Verification Checklist

- [ ] `swift test` passes locally with zero failures
- [ ] `swift build -c release` succeeds with zero Swift 6 concurrency warnings
- [ ] Added or updated unit tests in `Tests/BarScaleTests/BarScaleTests.swift` for core policy, geometry, discovery, or state-machine changes
- [ ] Verified graceful degradation on macOS without `MenuBarClientCore` and without TCC permissions
- [ ] Updated `README.md` / `README.zh-CN.md` / `docs/SPEC.md` if user-facing behavior, shortcuts, or persistence keys changed
- [ ] No hardcoded local machine paths, secrets, or unnecessary external dependencies introduced
