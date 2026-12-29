#!/bin/bash
# Builds the completion engines and packs them into Gezweig/Resources/assistant.pack (not checked in, CI builds it):
#   csharp      Roslyn as WebAssembly   typescript  TypeScript's language service
#   python      basedpyright            general     every other language
# Needs Node.js and the .NET 10 SDK. Without the file the app falls back to keywords and words from the open file.
set -euo pipefail
cd "$(dirname "$0")"
export DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_NOLOGO=1
rm -rf build
(cd web && npm ci --no-audit --no-fund && node build.mjs ../build/site)

dotnet publish csharp -c Release -o build/publish
mkdir -p build/site/csharp/refs
cp -R build/publish/wwwroot/_framework build/site/csharp/
PACKAGES="${NUGET_PACKAGES:-$HOME/.nuget/packages}"
for name in microsoft.netcore.app.ref microsoft.aspnetcore.app.ref; do
  cp "$PACKAGES/$name"/10.0.16/ref/net10.0/*.dll build/site/csharp/refs/
done
python3 pack.py build/site ../Gezweig/Resources/assistant.pack
