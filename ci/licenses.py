"""Collects the license texts of everything shipped inside the app into Gitwerk/Resources/licenses.json.

Run after changing a dependency:  python3 ci/licenses.py <checkouts> <nuget packages>
<checkouts> holds clones of libgit2 (tag 1.9.2), swift-nio, swift-crypto, swift-atomics, swift-collections,
swift-system, swift-asn1, golang/crypto and python/typeshed. Needs `npm ci` in editor/ and assistant/web/ and `pip install striprtf`.
"""
import glob, json, os, re, sys
from striprtf.striprtf import rtf_to_text

checkouts, nuget = sys.argv[1:]
repo = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")


def read(path):
    matches = sorted(glob.glob(path))
    if not matches:
        sys.exit(f"missing: {path}")
    with open(matches[-1], encoding="utf-8", errors="replace") as file:
        text = file.read()
    return rtf_to_text(text, errors="ignore") if path.endswith(".rtf") else text


def tidy(text):
    """Joins hard-wrapped lines so that the text flows on a phone. Words stay untouched."""
    lines = [line.replace("\t", "    ").rstrip().replace("\f", "") for line in text.replace("\r\n", "\n").split("\n")]
    out = []
    for line in lines:
        words = line.strip()
        previous = out[-1] if out else ""
        starts_item = re.match(r"([-*•=_#]|\(?[0-9a-zA-Z]{1,3}[.)] |Copyright|\(c\)|https?:)", words)
        if words and previous and len(previous.rsplit("\n", 1)[-1]) > 52 and not starts_item and not re.search(r"[-=*_]{5}$", previous):
            out[-1] = f"{previous} {words}"
        else:
            out.append(words)
    return re.sub(r"\n{3,}", "\n\n", "\n".join(out)).strip()


def npm(folder, scopes):
    """All packages of a folder, grouped by identical license text."""
    texts = {}
    for scope in scopes:
        for path in sorted(glob.glob(f"{repo}/{folder}/node_modules/{scope}/LICENSE*")):
            texts.setdefault(read(path).strip(), []).append(os.path.relpath(os.path.dirname(path), f"{repo}/{folder}/node_modules"))
    return "\n\n".join(f"{', '.join(names)}\n\n{text}" for text, names in texts.items())


def swift(name):
    notice = f"{checkouts}/{name}/NOTICE.txt"
    return read(f"{checkouts}/{name}/LICENSE.txt") + ("\n\n" + read(notice) if os.path.exists(notice) else "")


MIT = read(f"{repo}/assistant/web/node_modules/@types/node/LICENSE")
mit = lambda holder: re.sub(r"Copyright \(c\).*", holder, MIT)
web = f"{repo}/assistant/web/node_modules"

entries = [
    ("Git", "libgit2", "GPLv2 + Linking Exception", "https://github.com/ibrahimcetin/libgit2/tree/1.9.2",
     read(f"{checkouts}/lg/COPYING")),
    ("Git", "SwiftNIO SSH", "Apache 2.0", "https://github.com/Joannis/swift-nio-ssh", read(f"{repo}/Packages/GitwerkSSH/LICENSE.txt")
     + "\n\nThe copy in Gitwerk is modified: own key types may state a different algorithm name for sign-in."),
    ("Git", "Go Cryptography (Blowfish)", "BSD", "https://github.com/golang/crypto", read(f"{checkouts}/crypto/LICENSE")),
    ("Swift", "SwiftNIO", "Apache 2.0", "https://github.com/apple/swift-nio", swift("swift-nio")),
    ("Swift", "Swift Crypto", "Apache 2.0", "https://github.com/apple/swift-crypto", swift("swift-crypto")),
    ("Swift", "Swift ASN.1", "Apache 2.0", "https://github.com/apple/swift-asn1", swift("swift-asn1")),
    ("Swift", "Swift Atomics", "Apache 2.0", "https://github.com/apple/swift-atomics", swift("swift-atomics")),
    ("Swift", "Swift Collections", "Apache 2.0", "https://github.com/apple/swift-collections", swift("swift-collections")),
    ("Swift", "Swift System", "Apache 2.0", "https://github.com/apple/swift-system", swift("swift-system")),
    ("Editor", "CodeMirror & Lezer", "MIT", "https://codemirror.net",
     npm("editor", ["codemirror", "@codemirror/*", "@lezer/*", "@marijn/*", "crelt", "style-mod", "w3c-keyname"])),
    ("Vorschläge", "Roslyn (C#)", "MIT", "https://github.com/dotnet/roslyn",
     mit("Copyright (c) .NET Foundation and Contributors") + "\n\n----------\n\n" + read(f"{nuget}/microsoft.codeanalysis.csharp/*/ThirdPartyNotices.rtf")),
    ("Vorschläge", ".NET & ASP.NET Core", "MIT", "https://github.com/dotnet/dotnet",
     read(f"{nuget}/microsoft.netcore.app.runtime.mono.browser-wasm/*/LICENSE.TXT") + "\n\n----------\n\n"
     + read(f"{nuget}/microsoft.netcore.app.runtime.mono.browser-wasm/*/THIRD-PARTY-NOTICES.TXT")),
    ("Vorschläge", "Humanizer", "MIT", "https://github.com/Humanizr/Humanizer", mit("Copyright (c) .NET Foundation and Contributors")),
    ("Vorschläge", "TypeScript", "Apache 2.0", "https://github.com/microsoft/TypeScript",
     read(f"{web}/typescript/LICENSE.txt") + "\n\n----------\n\n" + read(f"{web}/typescript/ThirdPartyNoticeText.txt")),
    ("Vorschläge", "DefinitelyTyped", "MIT", "https://github.com/DefinitelyTyped/DefinitelyTyped",
     npm("assistant/web", ["@types/node", "@types/react", "@types/react-dom", "undici-types", "csstype"])),
    ("Vorschläge", "basedpyright (Python)", "MIT", "https://github.com/DetachHead/basedpyright", read(f"{web}/browser-basedpyright/LICENSE.txt")),
    ("Vorschläge", "typeshed", "Apache 2.0", "https://github.com/python/typeshed", read(f"{checkouts}/typeshed/LICENSE")),
]
result = [dict(zip(("group", "name", "license", "url", "text"), (*entry[:4], tidy(entry[4])))) for entry in entries]
with open(f"{repo}/Gitwerk/Resources/licenses.json", "w", encoding="utf-8") as file:
    json.dump(result, file, ensure_ascii=False, indent=1)
for entry in result:
    print(f"{entry['name']}: {len(entry['text']) // 1000} kB")
