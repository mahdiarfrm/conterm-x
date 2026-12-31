#!/usr/bin/env python3
"""Makes the pages of docs/guide from the Markdown in guide and PLUGINS.md.

With --check it writes nothing and fails if a page is out of date. It knows the
Markdown that is used there and stops at what it doesn't know.
"""
import functools, html, json, os, re, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "docs", "guide")
SOURCE = "https://github.com/mahdiarfrm/conterm-x/blob/main/"
RAW = "https://raw.githubusercontent.com/mahdiarfrm/conterm-x/main/"
PAGES = [
    ("Begin", ["index", "concepts"]),
    ("In the app", ["window", "sessions", "share", "restore", "files", "neovim", "browser", "agent-status", "todo", "checks", "shortcuts", "design"]),
    ("Other machines", ["machines", "tailscale", "ssh", "phone", "linux", "server"]),
    ("Automate", ["cx", "recipes", "agents", "mcp", "init", "lua", "events"]),
    ("Extend", ["find-plugins", "blocks", "plugins", "resume"]),
    ("Look up", ["commands", "settings", "actions", "lua-reference", "api", "paths"]),
    ("Trust and trouble", ["security", "troubleshooting"]),
]


def read(path):
    with open(os.path.join(ROOT, path), encoding="utf-8") as f:
        return f.read()


def sources():
    """The Markdown of each page, and the file it is edited in."""
    whole = read("PLUGINS.md")
    start, end = whole.index("\n## Blocks\n") + 1, whole.index("\n## Scripts\n") + 1
    blocks = re.sub(r"^#(#+ )", r"\1", whole[start:end], flags=re.M)
    made = {"plugins": (whole[:start] + whole[end:], "PLUGINS.md"), "blocks": (blocks, "PLUGINS.md")}
    usage = re.search(r'let usage = """\n(.*?)\n"""', read("Sources/cx/main.swift"), re.S).group(1)
    for _, names in PAGES:
        for n in names:
            if n not in made:
                text = read(f"guide/{n}.md").replace("<!-- cx help -->", f"```\n{usage}\n```").replace("<!-- plugins -->", plugins())
                made[n] = (text, f"guide/{n}.md")
    return made


def plugins():
    """What plugins.json lists, each with the line that installs it."""
    out = []
    for p in json.loads(read("plugins.json")):
        if not re.fullmatch(r"[a-z][a-z0-9_-]*", p["name"]) or not p["address"].startswith("https://"):
            sys.exit(f"plugins.json: {p['name']} needs a proper name and an https address")
        if set(p["needs"]) - {"look", "read", "web", "run"}:
            sys.exit(f"plugins.json: {p['name']} asks for what there isn't")
        if p["address"] == SOURCE.split("/blob/")[0]:
            own = json.loads(read(p["path"] + "/plugin.json"))
            if (own["name"], own["needs"]) != (p["name"], p["needs"]):
                sys.exit(f"plugins.json: {p['name']} isn't what {p['path']}/plugin.json says")
        needs = ", ".join(f"`{n}`" for n in p["needs"]) or "nothing"
        where = p["address"] + (f" --path {p['path']}" if p.get("path") else "")
        words = [re.sub(r"[|`<>\[\]*\n]", " ", p[k]) for k in ("about", "by")]
        out.append(f"### {p['name']}\n\n{words[0]}. By {words[1]}. Asks for {needs}.\n\n```sh\ncx plugin install {where}\n```")
    return "\n\n".join(out)


def slug(text):
    return re.sub(r"[^a-z0-9]+", "-", re.sub(r"[`*]", "", text).lower()).strip("-")


@functools.cache
def headings(page):
    return {slug(h) for h in re.findall(r"^#+ (.+)$", sources()[page][0], flags=re.M)}


def link(to, page):
    # PLUGINS.md is one page there and two here.
    other = {"plugins": "blocks", "blocks": "plugins"}.get(page)
    if other and to.startswith("#") and to[1:] not in headings(page):
        return f"{other}.html" + ("" if to == f"#{other}" else to)
    if re.match(r"https?://|#", to):
        return to
    m = re.fullmatch(r"([\w-]+)\.md(#.*)?", to)
    if m and os.path.exists(os.path.join(ROOT, "guide", m[1] + ".md")) or m and m[1] in ("plugins", "blocks"):
        return m[1] + ".html" + (m[2] or "")
    if not os.path.exists(os.path.join(ROOT, to)):
        sys.exit(f"{page}: there is no {to}")
    return SOURCE + to


def inline(text, page):
    kept = []

    def keep(s):
        kept.append(s)
        return f"\0{len(kept) - 1}\0"

    text = re.sub(r"`([^`]+)`", lambda m: keep(f"<code{' class=whole' if len(m[1]) < 18 else ''}>{html.escape(m[1], quote=False)}</code>"), text)
    text = html.escape(text, quote=False)
    text = re.sub(r"\[([^\]]+)\]\(([^)]+)\)", lambda m: keep(f'<a href="{html.escape(link(m[2], page))}">') + m[1] + "</a>", text)
    text = re.sub(r"\*\*([^*]+)\*\*", r"<strong>\1</strong>", text)
    text = re.sub(r"\*([^*]+)\*", r"<em>\1</em>", text)
    # What is kept can hold what was kept before it.
    while "\0" in text:
        text = re.sub(r"\0(\d+)\0", lambda m: kept[int(m[1])], text)
    return text


def code(lines, kind):
    note = {"sh": r"(^|\s{2,})(# .*)$", "lua": r"(^\s*|\s{2,})(-- .*)$"}.get(kind)
    out = []
    for line in lines:
        m = note and re.search(note, line)
        if m:
            at = m.start(2)
            out.append(html.escape(line[:at], quote=False) + f"<i>{html.escape(line[at:], quote=False)}</i>")
        else:
            out.append(html.escape(line, quote=False))
    return '<div class="code"><pre tabindex="0"><code>' + "\n".join(out) + "</code></pre></div>"


def cells(line):
    parts = re.split(r"(?<!\\)\|", line.strip().strip("|"))
    return [p.strip().replace("\\|", "|") for p in parts]


def render(text, page):
    """The HTML, the title, the headings, and the words under each for search."""
    lines, out, heads, i = text.split("\n"), [], [], 0
    title = None

    def note(words):
        if heads:
            heads[-1]["text"] += " " + re.sub(r"[`*]|\]\([^)]*\)|\[", "", words)

    while i < len(lines):
        line = lines[i]
        if not line.strip():
            i += 1
        elif line.startswith("```"):
            end = next(j for j in range(i + 1, len(lines)) if lines[j].startswith("```"))
            out.append(code(lines[i + 1:end], line[3:].strip()))
            note(" ".join(lines[i + 1:end]))
            i = end + 1
        elif re.match(r"#+ ", line):
            marks, words = line.split(" ", 1)
            level, name = len(marks), slug(words)
            if level == 1:
                title = words
                out.append(f"<h1>{inline(words, page)}</h1>")
            else:
                while any(h["id"] == name for h in heads):
                    name += "-more"
                out.append(f'<h{level} id="{name}"><a href="#{name}">{inline(words, page)}</a></h{level}>')
            heads.append({"id": name if level > 1 else "", "level": level, "title": re.sub("`", "", words), "text": ""})
            i += 1
        elif line.startswith("|"):
            rows = []
            while i < len(lines) and lines[i].startswith("|"):
                rows.append(cells(lines[i]))
                i += 1
            head, rows = rows[0], rows[2:]
            body = "".join("<tr>" + "".join(f"<td>{inline(c, page)}</td>" for c in r) + "</tr>" for r in rows)
            top = "<thead><tr>" + "".join(f"<th>{inline(c, page)}</th>" for c in head) + "</tr></thead>" if any(head) else ""
            out.append(f'<div class="table"><table>{top}<tbody>{body}</tbody></table></div>')
            note(" ".join(" ".join(r) for r in rows))
        elif re.match(r"(- |\d+\. )", line):
            tag, items = ("ul" if line.startswith("- ") else "ol"), []
            while i < len(lines) and lines[i].strip():
                m = re.match(r"(?:- |\d+\. )(.*)", lines[i])
                if m:
                    items.append(m[1])
                else:
                    items[-1] += " " + lines[i].strip()
                i += 1
            out.append(f"<{tag}>" + "".join(f"<li>{inline(t, page)}</li>" for t in items) + f"</{tag}>")
            note(" ".join(items))
        elif line.startswith((">", "<", "    ", "![")):
            sys.exit(f"{page}: can't make a page of: {line}")
        else:
            words = []
            while i < len(lines) and lines[i].strip() and not re.match(r"```|#+ |\||- ", lines[i]):
                words.append(lines[i].strip())
                i += 1
            out.append(f"<p>{inline(' '.join(words), page)}</p>")
            note(" ".join(words))
    return "\n".join(out), title, heads


def build():
    made, files = {n: (render(t, n), at) for n, (t, at) in sources().items()}, {}
    order = [n for _, names in PAGES for n in names]
    for n in order:
        (body, title, heads), at = made[n]
        nav = "".join(
            f"<h2>{group}</h2><ul>" + "".join(
                f'<li><a href="{x}.html"{" aria-current=" + chr(34) + "page" + chr(34) if x == n else ""}>{inline(made[x][0][1], x)}</a></li>' for x in names)
            + "</ul>" for group, names in PAGES)
        parts = [h for h in heads if h["level"] == 2]
        here = "".join(f'<li><a href="#{h["id"]}">{html.escape(h["title"])}</a></li>' for h in parts) if len(parts) > 1 else ""
        k = order.index(n)
        turn = "".join(
            f'<a class="{c}" href="{order[j]}.html"><span>{w}</span>{inline(made[order[j]][0][1], order[j])}</a>'
            for c, w, j in (("before", "Before", k - 1), ("after", "Next", k + 1)) if 0 <= j < len(order))
        plain = re.sub("`", "", title)
        first = re.sub(r"<[^>]+>", "", re.search(r"<p>(.*?)</p>", body, re.S)[1])
        files[n + ".html"] = TEMPLATE.format(
            title=html.escape(plain), about=first.replace('"', "&quot;"), nav=nav, body=body, turn=turn, source=SOURCE + at,
            here=f'<aside aria-label="On this page"><h2>On this page</h2><ul>{here}</ul></aside>' if here else "")
    index = [{"page": n + ".html", "of": re.sub("`", "", made[n][0][1]), "id": h["id"], "title": h["title"], "text": h["text"].strip()}
             for n in order for h in made[n][0][2]]
    files["search.json"] = json.dumps(index, ensure_ascii=False, separators=(",", ":")) + "\n"
    files["llms.txt"] = "# Conterm X\n\n> A terminal whose shells run in a server and outlive its windows. These are the pages of its guide.\n" + "".join(
        f"\n## {group}\n\n" + "".join(f"- [{re.sub('`', '', made[n][0][1])}]({RAW}{made[n][1]})\n" for n in names) for group, names in PAGES)
    links(files)
    return files


def links(files):
    """Every link from one page to another has to lead somewhere."""
    for name, text in files.items():
        for to in re.findall(r'href="([^"]+)"', text) if name.endswith(".html") else []:
            page, _, part = to.partition("#")
            if re.match(r"https?:|\.\./|guide\.css", to):
                continue
            there = files.get(page or name)
            if there is None or part and f'id="{part}"' not in there:
                sys.exit(f"{name}: nothing is at {to}")


TEMPLATE = """<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<title>{title} · Conterm X</title>
<meta name="description" content="{about}">
<meta name="theme-color" content="#000000">
<meta name="color-scheme" content="dark">
<link rel="icon" href="../assets/icon.png">
<link rel="stylesheet" href="guide.css">
<script>document.documentElement.className = "js"</script>
<script src="guide.js" defer></script>
</head>
<body>
<a class="skip" href="#main">Skip to content</a>
<header>
<a class="logo" href="../index.html"><img src="../assets/text-logo.png" alt="Conterm X" width="1190" height="380"></a>
<button id="menu" type="button" aria-expanded="false" aria-controls="pages">Pages</button>
</header>
<div class="columns">
<nav id="pages" aria-label="Guide">
<div class="search" hidden><input id="find" type="search" placeholder="Search" aria-label="Search the guide" autocomplete="off" spellcheck="false"><ol id="found" hidden></ol></div>
<div id="all">{nav}</div>
</nav>
<main id="main">
{body}
<footer><div class="turn">{turn}</div><p><a href="{source}">Source of this page</a></p></footer>
</main>
{here}
</div>
</body>
</html>
"""


def main():
    files, check = build(), "--check" in sys.argv
    made_by_hand = {"guide.css", "guide.js"}
    there = set(os.listdir(OUT)) - made_by_hand if os.path.isdir(OUT) else set()
    old = sorted(there - set(files))
    for name, text in files.items():
        path = os.path.join(OUT, name)
        if check:
            if name not in there or read(os.path.join("docs", "guide", name)) != text:
                old.append(name)
        else:
            os.makedirs(OUT, exist_ok=True)
            with open(path, "w", encoding="utf-8") as f:
                f.write(text)
    if check and old:
        sys.exit("out of date, run scripts/build-guide.py: " + ", ".join(old))
    if not check:
        for name in old:
            os.remove(os.path.join(OUT, name))
        print(f"{sum(n.endswith('.html') for n in files)} pages in docs/guide")


main()
