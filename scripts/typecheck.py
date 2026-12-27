"""Type-checks the app from the compiler's own flags in the last build log.

Used by `scripts/daijin check`: half a minute instead of a whole build. Needs one
build before it, and another whenever DaijinCore's public names have changed.
"""
import glob
import os
import re
import shlex
import subprocess
import sys

root, log, derived = sys.argv[1:4]
lines = open(log, errors="replace").read().splitlines()
call = next((line for line in lines if "builtin-SwiftDriver" in line and "-module-name Daijin " in line), None)
if call is None:
    sys.exit("Build once first: scripts/daijin app")

# What makes files or needs a build system is left out. The rest is what a build uses.
alone = {
    "-c", "-g", "-incremental", "-enable-batch-mode", "-emit-module", "-emit-objc-header", "-emit-dependencies",
    "-serialize-diagnostics", "-emit-const-values", "-experimental-emit-module-separately", "-validate-clang-modules-once",
}
with_value = {
    "-index-store-path", "-emit-module-path", "-output-file-map", "-emit-objc-header-path", "-working-directory", "-clang-build-session-file",
}
words, flags = iter(shlex.split(call.split(" -- ", 1)[1])), []
for word in words:
    if word in with_value:
        next(words, None)
    elif word not in alone and not word.startswith("@") and not re.fullmatch(r"-j\d+", word):
        flags.append(word)

app = os.path.join(root, "Daijin")
files = [
    os.path.join(folder, name)
    for part in ("App", "DesignSystem", "Features", "Intents", "WidgetShared")
    for folder, _, names in os.walk(os.path.join(app, part)) for name in names if name.endswith(".swift")
]
files += glob.glob(os.path.join(derived, "Build/Intermediates.noindex/Daijin.build/*/Daijin.build/DerivedSources/GeneratedAssetSymbols.swift"))[:1]
done = subprocess.run(flags + ["-typecheck", "-j2", "-enable-batch-mode"] + files, capture_output=True, text=True)
said = {line.replace(root + "/", "") for line in (done.stdout + done.stderr).splitlines() if re.match(r"/.*: (error|warning):", line)}
print("\n".join(sorted(said)[:60]) or "clean")
sys.exit(done.returncode)
