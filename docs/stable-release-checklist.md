# Stable release checklist

The 1.2 release uses GitHub-hosted tests and an owner-operated signing Mac. The [protected release workflow](protected-release-workflow.md) remains available for repositories with dedicated runners and independently reviewed environments. Use one publication path per tag.

## Verify the source

1. Match the Xcode app version and build, README and release notes. Check the license, bundled third-party notices, language files and current test counts. A final note describes the release. Report the artifacts and test results separately.
2. Check CI for the proposed source, including unit tests, CLI smoke, release guards and CSV analysis. Dispatch CI with `run_ui_smoke=true` and `ui_smoke_scope=full` on the release branch. Each language has its own disposable Mac. Each run checks the app process log for crashes, including failures during teardown or relaunch. Keep UI tests off an active desktop.
3. Check the unsigned dry run. It uses synthetic data in a temporary home to build from the v1.0.5 tag, rehearse migration and prove rollback. It also runs Release Analyze, creates a universal DMG, verifies it, and rechecks the downloaded artifact in a separate job. This rehearsal does not use a live archive or claim independent clean-account acceptance.
4. Fast-forward main only after reviewing the changes. Verify the tested commit and tag target, and make sure the candidate tree is clean. A tag push checks that the tag resolves to a commit on main. The optional protected workflow stages candidates only when explicitly configured.

## Build and inspect on the signing Mac

Keep signing identities and notary credentials in the owner's Keychain. Use secure timestamps and sign embedded frameworks, then the app with hardened runtime, then the DMG. Set the release-specific environment on the signing Mac.

```sh
CODESIGN_IDENTITY="$IDENTITY" CODE_SIGNING_ALLOWED=NO REQUIRE_SIGNING=1 \
  REQUIRE_NOTARIZATION=1 NOTARY_KEYCHAIN_PROFILE="$PROFILE" \
  DMG_VERSION="$TAG" ./scripts/build_dmg.sh
EXPECTED_TEAM_IDENTIFIER="$TEAM_ID" ./script/inspect_release_artifact.sh "dist/Chronicle-$TAG.dmg" release
(cd dist && shasum -a 256 -c "Chronicle-$TAG.dmg.sha256")
```

- Confirm the architectures, deployment targets, app metadata, bundled notices, signing team, timestamps, ticket and Gatekeeper result. Recompute the checksum after stapling. Never silently replace a published file.
- If the owner authorizes a signed release without a notary ticket, report the actual signing, notarization and Gatekeeper status prominently. The `signed` inspection mode still checks the app and disk image signatures and reports Gatekeeper's assessment. This exception does not grant a notary ticket. Link to [Apple's guidance](https://support.apple.com/en-us/102445).
- Keep any operating-system permissions, device-specific diagnostics and private evidence out of the repository.

## Publish and check the download

- Verify the remote tag matches the source. Create a draft with only the DMG and its matching SHA-256 file. Check the release ID, version and tag before publishing. Compare a fresh download with the local bytes. Publish a stable release only when the selected path's evidence is complete.
- Check the public latest release, redownload both assets, verify their hash and compare them with the signed originals. Use the read-only asset inspector for an additional check.

```sh
./script/check_release_assets.sh "$TAG" published latest '' '' observe
```

The GitHub Release API provides no server-enforced strong precondition for publication. Use a cooperative single-writer, repository-scoped publication window. Other maintainers and jobs must not create a same-tag Release or edit the workflow-created Draft during that window. If a write has an ambiguous result, read the exact release ID and inspect its assets before doing anything else.
