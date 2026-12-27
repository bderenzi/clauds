# Clauds Local (Acompa build)

Our build of [Clauds](https://github.com/codeFi/clauds) (MIT) for jiko: branch `acompa` of
bderenzi/clauds = upstream release tag + the `Acompa build:` commits. Bundle id
`com.acompahealth.clauds`, product "Clauds Local", Developer ID (team HUYCRD9366), notarized.

- Build: `scripts/acompa-release.sh [--publish] [--install]` (on jiko only).
- Updates: Sparkle from https://apps.sawfish-sun.ts.net/clauds/appcast.xml, EdDSA key in the login
  keychain (account `clauds-local`, back it up to 1Password as `studio/clauds-sparkle`). Upstream's
  feed and key are not in any build of this branch.
- Daily job: `jiko/clauds-update.sh` (studioctl job `clauds-update`, 04:45), deployed with
  `studioctl deploy ~/src/personal/clauds/jiko --ref acompa`.
- Do not run upstream's `build.sh`/`release.sh` for releases: they sign ad hoc.
- `scripts/acompa-release.sh` does the same steps as upstream's `build.sh` (icons, the worklog-guard plugin). It
  stops when a new upstream release changes `build.sh`: bring the change over, then update `UPSTREAM_BUILD_SH`.

## Exception

Clauds keeps its own menu-bar item and offers (asks once) to add itself as a login item. That is the
app itself, a user-facing tool, not service status, so it stays as upstream wrote it. It is Swift 5
with a generated XcodeGen project (not Swift 6, project not committed) to keep the fork's diff from
upstream small. Revisit if upstream stops being maintained.
