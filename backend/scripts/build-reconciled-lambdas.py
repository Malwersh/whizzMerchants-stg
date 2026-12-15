"""Build reconciled Merchant handlers from reviewed source and lockfiles."""

import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
from tempfile import TemporaryDirectory
from zipfile import ZIP_DEFLATED, ZipFile

BACKEND = Path(__file__).resolve().parents[1]


def build(name, layout, destination):
    function_dir = BACKEND / "functions" / layout["directory"]
    with TemporaryDirectory(prefix=f"{name}-", dir=destination) as tmp:
        package = Path(tmp)
        for lockfile in ("package.json", "package-lock.json"):
            shutil.copyfile(function_dir / lockfile, package / lockfile)
        subprocess.run(
            ["npm", "ci", "--omit=dev", "--ignore-scripts", "--no-audit", "--no-fund"],
            cwd=package,
            check=True,
        )
        for source in layout["sourceFiles"]:
            target = package / source
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(BACKEND / source, target)
        entry = layout["entry"]
        module = f"./functions/{layout['directory']}/{entry}.js"
        (package / f"{entry}.js").write_text(f"module.exports = require('{module}');\n")
        subprocess.run(
            ["node", "-e", f"if (typeof require('./{entry}').handler !== 'function') process.exit(1)"],
            cwd=package,
            env={
                "PATH": os.environ["PATH"],
                "AWS_REGION": "us-east-1",
                "AWS_EC2_METADATA_DISABLED": "true",
                "WEBSOCKET_CONNECTIONS_TABLE": "local-build-check",
                "WIZZUSER_API_BASE_URL": "https://build-check.invalid",
            },
            check=True,
        )
        with ZipFile(destination / f"{name}.zip", "x", ZIP_DEFLATED) as archive:
            for item in sorted(package.rglob("*")):
                if item.is_file():
                    archive.write(item, item.relative_to(package))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("--function", action="append", help="Build only the named function")
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    manifest = json.loads((Path(__file__).with_name("reconciled-lambda-layout.json")).read_text())
    selected = args.function or list(manifest)
    for name in selected:
        if name not in manifest:
            parser.error(f"unknown function: {name}")
        build(name, manifest[name], args.output.resolve())


if __name__ == "__main__":
    main()
