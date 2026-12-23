#!/usr/bin/env python3
"""Writes the licences of everything linked into the Tailscale node to the end
of NOTICE.md. Run it after changing Tailnet/go.mod and building once:
    python3 scripts/tailnet-notices.py"""
import glob, os, re, subprocess

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = ROOT + "/.build-tailnet"
GOROOT = sorted(glob.glob(OUT + "/go-*/go"))[-1]
TAGS = ",".join(l.strip() for l in open(ROOT + "/Tailnet/tags.txt") if l.strip() and not l.startswith("#"))
MARK = "\n---\n\n## Tailscale and what it is made of\n"

modules = {"Go": ("", GOROOT)}
for goos, arch, package in [("darwin", "arm64", "./cmd/cx-tailnet"), ("linux", "arm64", "./cmd/cx-tailnet"),
                            ("linux", "amd64", "./cmd/cx-tailnet"), ("ios", "arm64", "./ios"), ("darwin", "arm64", "./ios")]:
    env = dict(os.environ, GOROOT=GOROOT, GOPATH=OUT + "/gopath", GOCACHE=OUT + "/cache", GOTOOLCHAIN="local", GOENV="off",
               GOFLAGS="-mod=readonly", GOTELEMETRY="off", GOOS=goos, GOARCH=arch, CGO_ENABLED="0" if goos == "linux" else "1")
    said = subprocess.run([GOROOT + "/bin/go", "list", "-deps", "-tags", TAGS + (",ios" if goos == "ios" else ""), "-f",
                           "{{with .Module}}{{.Path}}\t{{.Version}}\t{{.Dir}}{{end}}", package],
                          cwd=ROOT + "/Tailnet", env=env, check=True, capture_output=True, text=True).stdout
    for line in filter(None, said.split("\n")):
        path, version, folder = line.split("\t")
        if version:
            modules[path] = (version, folder)

# One text for all who use it, each with their own copyright lines.
texts = {}
for path, (version, folder) in sorted(modules.items(), key=lambda m: (m[0] != "tailscale.com", m[0].lower())):
    files = sorted(f for f in glob.glob(folder + "/*") if re.match(r"(LICEN[CS]E|COPYING|NOTICE)", os.path.basename(f), re.I) and not f.endswith(".go") and os.path.isfile(f))
    if not any(re.match("LICEN|COPYING", os.path.basename(f), re.I) for f in files):
        raise SystemExit(f"{path}: no licence found in {folder}")
    for f in files:
        text = open(f, encoding="utf-8").read().strip()
        lines = text.split("\n")
        # Not in a long text, where the word turns up in the terms themselves.
        whose = [l.strip() for l in lines if re.match(r"\s*Copyright\b.*(\d{4}|\(c\)|©|Authors)", l, re.I)] if len(lines) < 60 else []
        body = "\n".join(l.rstrip() for l in lines if l.strip() not in whose).strip()
        key = re.sub(r"\W+", " ", body).lower().strip()
        users = texts.setdefault(key, (body, []))[1]
        users.append((path + (" " + version if version else ""), whose))

out = [MARK, "\n`cx-tailnet`, and the same code in the app for iPhone and iPad, contain Tailscale and\n"
       "these Go modules, unchanged. Conterm X is not affiliated with Tailscale Inc.\n"
       "\"Tailscale\" is a trademark of Tailscale Inc.\n\n<https://github.com/tailscale/tailscale>\n"]
for body, users in texts.values():
    out.append("\n")
    for name, whose in users:
        out.append(f"- {name}" + "".join(f"  \n  {w}" for w in whose) + "\n")
    out.append(f"\n```\n{body}\n```\n")
p = ROOT + "/NOTICE.md"
s = open(p, encoding="utf-8").read()
open(p, "w", encoding="utf-8").write(s.split(MARK)[0].rstrip("\n") + "\n" + "".join(out))
print(f"{len(modules)} modules, {len(texts)} texts")
