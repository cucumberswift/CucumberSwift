#!/usr/bin/env python3
"""Build the package for Apple platforms the way the Swift Package Index does (#625).

  python3 .github/scripts/spi_build.py [--list-only] [--ref <commit>] <platform>...

<platform> is a platform name from .spi.yml: ios, macos-xcodebuild, tvos, visionos or
watchos. For each one, the script picks a scheme as the index's builder does, then runs
the index's build command for that platform, as its build details pages show it:

  xcodebuild -IDEClonedSourcePackagesDirPathOverride=$PWD/.dependencies -skipMacroValidation
    -skipPackagePluginValidation -derivedDataPath $PWD/.derivedData build
    -scheme <scheme> -destination generic/platform=<platform>

The builder clones the repository, so the script works in a copy of the files git tracks
at HEAD, or at --ref (`git archive`), not the checkout: CucumberSwift.xcworkspace is ignored and only
exists locally. The builds share one folder of package checkouts, where the builder
fetches them for each build. It sets SPI_BUILD, as the builder does, so Package.swift turns the Macros
trait on.

How the builder picks a scheme, from https://swiftpackageindex.com/docs/builds and its
build logs:

- When .spi.yml names a scheme for the platform, it builds that scheme at once, in
  whatever project xcodebuild opens. It doesn't list schemes or remove anything. With
  CucumberSwift.xcodeproj at the root, xcodebuild opens the project, not the package.
- Otherwise it runs `xcodebuild -list -json`. With one scheme it builds that one. With
  several, it builds the one that ends in -Package. With neither, it removes the Xcode
  projects and workspaces at the root and lists again, so that xcodebuild opens the
  package and SwiftPM generates its schemes.

--list-only picks the scheme and prints it, without building. When .spi.yml names a
scheme, it also fails unless xcodebuild finds that scheme. --ref builds another commit
than HEAD, such as one from `git stash create` to try uncommitted changes.

Only the standard library is used, so .spi.yml is read with a parser that knows only the
`builder: configs:` list of `platform:` and `scheme:` entries.
"""
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile

# .spi.yml's platform names, and xcodebuild's for the generic destination.
DESTINATIONS = {
    "ios": "iOS",
    "macos-xcodebuild": "macOS",
    "tvos": "tvOS",
    "visionos": "visionOS",
    "watchos": "watchOS",
}


def config_entries(text):
    """The `key: value` pairs of each entry in .spi.yml's builder configs, as dicts."""
    entries = []
    in_configs = False
    for raw in text.splitlines():
        line = raw.split("#", 1)[0].rstrip()
        stripped = line.strip()
        if not stripped:
            continue
        if not line.startswith(" "):
            in_configs = False
        elif stripped == "configs:":
            in_configs = True
        elif in_configs:
            if stripped.startswith("- "):
                entries.append({})
                stripped = stripped[2:].strip()
            if entries and ":" in stripped:
                key, value = (part.strip() for part in stripped.split(":", 1))
                entries[-1][key] = value.strip("'\"")
    return entries


def configured_schemes(text):
    """Map each platform in .spi.yml's builder configs to the scheme it names.

    A config with a scheme and no platform applies to every platform, under the key None.
    """
    return {entry.get("platform"): entry["scheme"] for entry in config_entries(text) if "scheme" in entry}


def scheme_for(platform, schemes):
    return schemes.get(platform, schemes.get(None))


def listed_schemes(listing):
    """The schemes in `xcodebuild -list -json`'s output, from a project or a workspace."""
    data = json.loads(listing)
    for key in ("workspace", "project"):
        if key in data:
            return data[key].get("schemes", [])
    return []


def choose(schemes):
    """The scheme the builder picks from a listing, or None when it removes the projects."""
    if len(schemes) == 1:
        return schemes[0]
    package = [scheme for scheme in schemes if scheme.endswith("-Package")]
    if package:
        return package[0]
    return None


def xcodebuild_list(folder):
    result = subprocess.run(["xcodebuild", "-list", "-json"], cwd=folder, check=True,
                            capture_output=True, text=True, env=dict(os.environ, SPI_BUILD="1"))
    return listed_schemes(result.stdout)


def remove_projects(folder):
    """Remove the Xcode projects and workspaces at the root, as the builder does."""
    removed = []
    for name in sorted(os.listdir(folder)):
        if name.endswith((".xcodeproj", ".xcworkspace")):
            shutil.rmtree(os.path.join(folder, name))
            removed.append(name)
    return removed


def pick_scheme(folder, platform, configured):
    schemes = xcodebuild_list(folder)
    if configured:
        # The builder doesn't list schemes here, but xcodebuild fails at once unless the scheme
        # is in what it opens, so check that without building.
        print(f"{platform}: .spi.yml names {configured}, so the builder builds it without listing schemes")
        if configured not in schemes:
            raise SystemExit(f"{platform}: xcodebuild finds no scheme named {configured} at the root, "
                             f"only {', '.join(schemes) or 'none'}")
        return configured
    print(f"{platform}: xcodebuild -list finds {', '.join(schemes) or 'no schemes'}")
    scheme = choose(schemes)
    if scheme is None:
        removed = remove_projects(folder)
        print(f"{platform}: no single scheme and none ending in -Package, so the builder removes "
              f"{', '.join(removed) or 'nothing'}")
        schemes = xcodebuild_list(folder)
        print(f"{platform}: xcodebuild -list then finds {', '.join(schemes) or 'no schemes'}")
        scheme = choose(schemes)
    if scheme is None:
        raise SystemExit(f"{platform}: the builder would find no scheme to build")
    print(f"{platform}: the builder builds {scheme}")
    return scheme


SCHEME = re.compile(r"[A-Za-z0-9_.-]+")


def build_command(folder, dependencies, scheme, platform):
    if not SCHEME.fullmatch(scheme):
        raise SystemExit(f"{scheme!r} is not a scheme name")
    return [
        "xcrun", "xcodebuild",
        f"-IDEClonedSourcePackagesDirPathOverride={dependencies}",
        "-skipMacroValidation", "-skipPackagePluginValidation",
        "-derivedDataPath", f"{folder}/.derivedData",
        "build", "-scheme", scheme, "-destination", f"generic/platform={DESTINATIONS[platform]}",
    ]


def export_commit(folder, ref):
    """Copy the files git tracks at ref into folder, as the builder's clone has them."""
    archive = subprocess.run(["git", "archive", "--format=tar", ref], check=True,
                             capture_output=True).stdout
    subprocess.run(["tar", "-x", "-C", folder], input=archive, check=True)


def parse_arguments(argv):
    """Return (list_only, ref, platforms) from the command line, or exit with the usage."""
    argv = list(argv)
    list_only = "--list-only" in argv
    if list_only:
        argv.remove("--list-only")
    ref = "HEAD"
    if "--ref" in argv:
        index = argv.index("--ref")
        if index + 1 >= len(argv):
            raise SystemExit("--ref needs a commit")
        ref = argv[index + 1]
        del argv[index:index + 2]
    unknown = [platform for platform in argv if platform not in DESTINATIONS]
    if not argv or unknown:
        raise SystemExit(f"usage: spi_build.py [--list-only] [--ref <commit>] <platform>..., with platforms from "
                         f"{', '.join(DESTINATIONS)}" + (f" (unknown: {', '.join(unknown)})" if unknown else ""))
    return list_only, ref, argv


def run_build(command, folder, platform):
    """Run the index's build command with no shell. True when it succeeds."""
    print("Running: SPI_BUILD=1", " ".join(command), flush=True)
    env = dict(os.environ, SPI_BUILD="1")
    # The command is the index's, built from a platform in DESTINATIONS and a scheme that
    # SCHEME accepts, with no shell.
    # nosemgrep: dangerous-subprocess-use-audit, dangerous-subprocess-use-tainted-env-args
    if subprocess.run(command, cwd=folder, env=env, check=False).returncode != 0:
        print(f"::error::The Swift Package Index's build for {platform} fails")
        return False
    return True


def main(argv):
    list_only, ref, platforms = parse_arguments(argv)
    spi = subprocess.run(["git", "show", f"{ref}:.spi.yml"], check=True, capture_output=True, text=True).stdout
    schemes = configured_schemes(spi)
    with tempfile.TemporaryDirectory(prefix="spi-builder-workspace-") as parent:
        # The builder clones afresh for each build. Platforms that .spi.yml treats alike pick
        # the same scheme in the same copy, so they share one, and every build shares the
        # package checkouts: that saves fetching and building swift-syntax's host tools again.
        dependencies = os.path.join(parent, ".dependencies")
        copies = {}
        failed = []
        for platform in platforms:
            configured = scheme_for(platform, schemes)
            if configured not in copies:
                folder = os.path.join(parent, f"copy-{len(copies)}")
                os.mkdir(folder)
                export_commit(folder, ref)
                copies[configured] = (folder, pick_scheme(folder, platform, configured))
            else:
                print(f"{platform}: same .spi.yml config as a platform before it, so the builder builds "
                      f"{copies[configured][1]}")
            folder, scheme = copies[configured]
            if list_only:
                continue
            command = build_command(folder, dependencies, scheme, platform)
            if not run_build(command, folder, platform):
                failed.append(platform)
        if failed:
            raise SystemExit(f"Failed on {', '.join(failed)}")


if __name__ == "__main__":
    main(sys.argv[1:])
