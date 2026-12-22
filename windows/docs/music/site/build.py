"""Build docs/music/site/index.html from the Markdown pages in docs/music.

Run:  python docs/music/site/build.py
The page is one self-contained HTML file (React + marked from cdnjs).
"""
import json, re, pathlib

here = pathlib.Path(__file__).resolve().parent
docs = here.parent
repo = "https://github.com/alexeightsix/nixstart"

PAGES = [  # id, file, short name
    ("ableton", "ableton-how-to.md", "Ableton how-to"),
    ("mixing", "mixing-and-tone.md", "Mixing & tone"),
    ("trouble", "troubleshooting.md", "Troubleshooting"),
    ("gear", "gear-and-setup.md", "Gear & setup"),
    ("log", "qa-log.md", "Q&A log"),
]
file_to_id = {f: i for i, f, _ in PAGES}
file_to_id["README.md"] = "home"


def slug(s):
    s = re.sub(r"[^a-z0-9]+", "-", s.lower()).strip("-")
    return s or "top"


def fix_links(md):
    def sub(m):
        text, target = m.group(1), m.group(2)
        if target.startswith("http"):
            return m.group(0)
        if target.startswith("../../"):
            path = target[6:]
            if "#" in path or path.endswith(".md"):
                p, _, a = path.partition("#")
                url = f"{repo}/blob/main/windows/{p}" + (f"#{a}" if a else "")
            else:
                url = f"{repo}/tree/main/windows/{path}"
            return f"[{text}]({url})"
        f, _, anchor = target.partition("#")
        if f in file_to_id:
            pid = file_to_id[f]
            return f"[{text}](#{pid}--{anchor})" if anchor else f"[{text}](#{pid})"
        return m.group(0)
    return re.sub(r"\[([^\]]+)\]\(([^)\s]+)\)", sub, md)


def split(md):
    md = re.sub(r"\s*\[Back to index\]\(README\.md\)", "", md)
    md = fix_links(md)
    lines = md.splitlines()
    title = lines[0].lstrip("# ").strip()
    intro, sections, cur = [], [], None
    for ln in lines[1:]:
        if ln.startswith("## "):
            cur = {"h": ln[3:].strip(), "md": ""}
            cur["id"] = slug(cur["h"])
            sections.append(cur)
        elif cur is None:
            intro.append(ln)
        else:
            cur["md"] += ln + "\n"
    return title, "\n".join(intro).strip(), sections


data = []
for pid, f, short in PAGES:
    title, intro, sections = split((docs / f).read_text(encoding="utf-8"))
    data.append({"id": pid, "short": short, "title": title, "intro": intro, "sections": sections})

readme = (docs / "README.md").read_text(encoding="utf-8")
blurbs = dict(re.findall(r"^\| \[[^\]]+\]\(([^)]+)\) \| (.+?) \|$", readme, re.M))
for p, (_, f, _) in zip(data, PAGES):
    p["blurb"] = blurbs.get(f, "")
lead = readme.splitlines()[2].strip()
home = fix_links(readme[readme.index("## Where this came from"):])
payload = json.dumps({"pages": data, "home": home, "lead": lead}, ensure_ascii=False).replace("</", "<\\/")
html = (here / "template.html").read_text(encoding="utf-8").replace("/*DATA*/null", payload)
(here / "index.html").write_bytes(html.encode("utf-8"))
print("wrote", here / "index.html", len(html), "bytes")
