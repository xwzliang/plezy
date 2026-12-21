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

Skip this workflow for read-only requests. Do not create a release or
build iOS as part of local installation.
