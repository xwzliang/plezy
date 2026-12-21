"""Install a previously built macOS release without touching user data."""

import plistlib
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / "build/macos/Build/Products/Release/Plezy.app"
INSTALLED = Path("/Applications/Plezy.app")


def check_bundle(app: Path) -> None:
    if app.is_symlink():
        raise ValueError(f"Refusing to replace a symlink: {app}")
    with (app / "Contents/Info.plist").open("rb") as info:
        if plistlib.load(info).get("CFBundleIdentifier") != "com.edde746.plezy":
            raise ValueError(f"Unexpected bundle identifier in {app}")


def verify(app: Path) -> None:
    subprocess.run(["codesign", "--verify", "--deep", "--strict", app], check=True)


def stage_build(source: Path, staged: Path) -> None:
    subprocess.run(["ditto", source, staged], check=True)
    try:
        verify(staged)
    except subprocess.CalledProcessError:
        # Incremental Flutter builds can leave the outer ad-hoc signature
        # pointing at an older App.framework. Never replace a signing identity.
        signature = subprocess.run(
            ["codesign", "-dv", staged], capture_output=True, text=True, check=True
        )
        if "Signature=adhoc" not in signature.stderr.splitlines():
            raise
        subprocess.run(
            [
                "codesign", "--force", "--sign", "-",
                "--preserve-metadata=identifier,entitlements,flags,runtime", staged,
            ],
            check=True,
        )
        verify(staged)


def install(source: Path, destination: Path) -> None:
    check_bundle(source)
    replacing = destination.exists() or destination.is_symlink()
    if replacing:
        check_bundle(destination)

    # Keep every rename on the same volume, even with a custom TMPDIR.
    work = Path(tempfile.mkdtemp(prefix=".plezy-install-", dir=destination.parent))
    staged, backup = work / "Plezy.app", work / "previous"
    installed = False
    try:
        stage_build(source, staged)
        if replacing:
            destination.rename(backup)
        try:
            staged.rename(destination)
            verify(destination)
            installed = True
        except BaseException:
            if not staged.exists():
                destination.rename(staged)
            if replacing:
                backup.rename(destination)
            raise
        print(f"Installed and verified {destination}")
    finally:
        # Keep the old bundle for recovery if rollback itself failed.
        if backup.exists() and not installed:
            print(f"Previous Plezy preserved at {backup}", file=sys.stderr)
        else:
            shutil.rmtree(work)


if __name__ == "__main__":
    if sys.platform != "darwin":
        sys.exit("The Plezy macOS installer requires macOS.")
    install(BUILD, INSTALLED)
