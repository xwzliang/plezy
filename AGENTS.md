# Local macOS installation

In a macOS checkout with the ignored file `.plezy-auto-install-macos` at
the repository root, the user wants Plezy installed after every completed
project update. The file is an opt-in marker. Never execute its contents.
Create it with `touch .plezy-auto-install-macos` to opt in locally.

Once per task that changes this project, after validation and final Git
integration, do the following unless the user asks to skip installation.

1. Build the final tree with `flutter build macos --release --no-pub`.
   Resolve dependencies first if needed. Preserve the user's local edits.
2. After a successful build, quit any running Plezy normally so playback
   progress is saved. Run `python3 scripts/install_macos.py` from the repo
   root. This replaces only `/Applications/Plezy.app`.
3. Launch `/Applications/Plezy.app` and verify the installed copy opens.
   Report the result, including any build or installation failure.

Skip this workflow for read-only requests. The Mac opt-in alone does
not authorize publishing anything.

# GitHub IPA updates

In this macOS checkout, the ignored marker `.plezy-auto-publish-ios`
opts into publishing one unsigned universal iPhone and iPad IPA per
completed project update. Treat it as a presence flag only. This applies
only to `main` on `origin` at `github.com/xwzliang/plezy`. Skip read-only
requests and honor any explicit request to skip publication.

1. After validation, integration and a verified push of the final commit,
   run `scripts/release_local.sh --ios --release auto` from the clean
   checkout. Run this separately from the local Mac installation. Use
   `--notes` for a short summary when appropriate.
2. Verify that the GitHub release tag points at that commit and the
   uploaded `plezy-ios.ipa` matches the local size and SHA-256 digest.
   Report the release and direct download links.
3. If publication fails, preserve existing releases and local changes.
   Resolve the failure and retry for the same commit. Report any remaining
   blocker and the local IPA path if available.
