# Why this package is vendored

Upstream `nfc_manager` 3.5.1's iOS plugin (`ios/Classes/SwiftNfcManagerPlugin.swift`) always
queries NDEF status (`queryNDEFStatus`) on every discovered `.iso7816` tag before delivering it
to the Dart `onDiscovered` callback. For a custom ISO7816 smart card applet that never registered
the NDEF Tag Application, this query can fail or take long enough that the plugin silently drops
the tag — `onDiscovered` never fires and the Dart-side session just times out with no error.

The one-line fix (`ios/Classes/Translator.swift`, `getNFCTagMapAsync`, `.iso7816` case) skips
the NDEF probe for the `.iso7816` tag family and hands the tag straight to Dart:

```diff
-  case .iso7816(let tag): getNDEFTagMapAsync(tag) { data, error in completionHandler(tag, data, error) }
+  case .iso7816(let tag):
+    completionHandler(tag, getNDEFTagMap(tag), nil)
```

No upstream issue/PR has been filed yet. Once nfc_manager ships a fix (or a config flag to skip
the NDEF probe), this override and the `dependency_overrides` entry in `pubspec.yaml` should be
removed in favor of the real published package.

This is a full local copy of the `nfc_manager` 3.5.1 package (`example/` trimmed out) rather than
a git fork, purely because that was the fastest path during development. Before merging upstream,
consider replacing this with either:
- a proper fork of `nfc_manager` referenced via a `git:` pubspec dependency, or
- an upstream PR to `nfc_manager` plus pinning to a released version once it lands.
