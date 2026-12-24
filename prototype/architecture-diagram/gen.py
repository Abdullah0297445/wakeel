import pathlib
import sys

SKINS = {
    "light": dict(paper="#f5f5f5", ink="#2d3142", muted="#4f5d75", soft="#5a6580", accent="#bf4520", link="#2e5aa8",
                  tint="rgba(191,69,32,0.08)", white="#ffffff", rgb="45,49,66", mrgb="79,93,117"),
    "dark": dict(paper="#2d3142", ink="#f5f5f5", muted="#bfc0c0", soft="#949eb2", accent="#f08a59", link="#739fdf",
                 tint="rgba(240,138,89,0.10)", white="#393e53", rgb="245,245,245", mrgb="191,192,192"),
}
SANS = "'Geist', system-ui, sans-serif"
MONO = "'Geist Mono', ui-monospace, monospace"


class Canvas:
    def __init__(self, slug, title, desc, w, h, skin):
        self.slug, self.title, self.desc, self.w, self.h = slug, title, desc, w, h
        self.c = SKINS[skin]
        self.zones, self.lines, self.nodes = [], [], []

    def ink(self, a):
        return f"rgba({self.c['rgb']},{a})"

    def text(self, x, y, s, size=12, fill="ink", weight=400, font=MONO, anchor="middle", track=None):
        t = f' letter-spacing="{track}"' if track else ""
        return (f'<text x="{x}" y="{y}" fill="{self.c[fill]}" font-size="{size}" font-weight="{weight}" '
                f'font-family="{font}" text-anchor="{anchor}"{t}>{s}</text>')

    def style(self, kind):
        c = self.c
        return {
            "focal": (c["tint"], c["accent"], ""),
            "project": (c["white"], c["ink"], ""),
            "store": (self.ink(0.05), c["muted"], ""),
            "external": (self.ink(0.03), self.ink(0.45), ""),
            "input": (f"rgba({c['mrgb']},0.10)", c["soft"], ""),
        }[kind]

    def node(self, x, y, w, h, name, sub=None, kind="project"):
        fill, stroke, _ = self.style(kind)
        cx = x + w / 2
        self.nodes.append(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="6" fill="{self.c["paper"]}"/>')
        self.nodes.append(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="6" fill="{fill}" stroke="{stroke}" stroke-width="1"/>')
        mid = y + h / 2
        if sub:
            self.nodes.append(self.text(cx, mid - 3, name, 16, "ink", 600, SANS))
            self.nodes.append(self.text(cx, mid + 17, sub, 12, "muted"))
        else:
            self.nodes.append(self.text(cx, mid + 6, name, 16, "ink", 600, SANS))

    def zone(self, x, y, w, h, dashed=False, a=0.02, s=0.16):
        d = ' stroke-dasharray="4,4"' if dashed else ""
        self.zones.append(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="8" fill="{self.ink(a)}" stroke="{self.ink(s)}" stroke-width="1"{d}/>')

    def path(self, d, kind="muted", dashed=False):
        m = {"muted": "arrow", "accent": "arrow-accent", "link": "arrow-link"}[kind]
        dash = ' stroke-dasharray="5,4"' if dashed else ""
        self.lines.append(f'<path d="{d}" fill="none" stroke="{self.c[kind]}" stroke-width="1.2"{dash} marker-end="url(#{m})"/>')

    def label(self, cx, y, s, fill="soft"):
        w = round((len(s) * 8.2 + 8) / 4) * 4
        self.lines.append(f'<rect x="{cx - w / 2}" y="{y}" width="{w}" height="16" rx="2" fill="{self.c["paper"]}"/>')
        self.lines.append(self.text(cx, y + 12, s, 12, fill, track="0.06em"))

    def svg(self):
        c = self.c
        mk = "".join(
            f'<marker id="{i}" markerWidth="8" markerHeight="6" refX="7" refY="3" orient="auto"><polygon points="0 0, 8 3, 0 6" fill="{c[k]}"/></marker>'
            for i, k in (("arrow", "muted"), ("arrow-accent", "accent"), ("arrow-link", "link")))
        body = "\n".join(self.zones + self.lines + self.nodes)
        return (f'<svg viewBox="0 0 {self.w} {self.h}" xmlns="http://www.w3.org/2000/svg" role="img" aria-labelledby="{self.slug}-title {self.slug}-desc">\n'
                f'<title id="{self.slug}-title">{self.title}</title>\n<desc id="{self.slug}-desc">{self.desc}</desc>\n<defs>{mk}</defs>\n'
                f'<rect width="100%" height="100%" fill="{c["paper"]}"/>\n{body}\n</svg>')

    def html(self):
        return f'''<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<title>{self.title}</title>
<link href="https://fonts.googleapis.com/css2?family=Geist:wght@400;500;600&family=Geist+Mono:wght@400;500;600&display=swap" rel="stylesheet">
<style>
body {{ margin: 0; background: {self.c["paper"]}; }}
.diagram-container {{ width: 100%; max-width: {self.w}px; margin: 0 auto; overflow-x: auto; }}
svg {{ width: 100%; min-width: {self.w}px; display: block; }}
@media print {{ .diagram-container {{ overflow-x: visible; }} svg {{ min-width: 0; }} }}
</style>
</head>
<body>
<div class="diagram-container">
{self.svg()}
</div>
</body>
</html>
'''


def stack(slug, skin):
    v = Canvas(slug, "Wakeel: the whole stack",
               "Every compose project in wakeel, and the only places they meet: Traefik's proxy network, the data network Metabase reads over, and the volumes backup sends to an S3 bucket.",
               960, 696, skin)
    v.zone(40, 136, 880, 408, dashed=True, a=0.0, s=0.45)
    v.zones.append(v.text(64, 160, "WAKEEL: ONE COMPOSE PROJECT PER BOX", 12, "soft", anchor="start", track="0.06em"))
    v.zone(52, 364, 500, 72, a=0.06, s=0.30)
    v.node(344, 40, 272, 56, "Team and Claude", "browser and MCP", "input")
    v.path("M480,96 V172", "link")
    v.label(516, 104, "HTTPS", "link")
    v.node(64, 172, 832, 56, "Traefik", "the only open ports, 80 and 443", "focal")
    cards = [(64, "Kaneo", "tasks"), (188, "Outline", "docs"), (312, "Twenty", "clients"), (436, "n8n", "automation"),
             (668, "Metabase", "reports"), (792, "Infisical", "secrets")]
    for x, name, job in cards:
        cx = x + 52
        v.path(f"M{cx},228 V296")
        v.path(f"M{cx},396 V468")
        v.nodes.append(f'<rect x="{x}" y="296" width="104" height="100" rx="6" fill="{v.c["paper"]}"/>')
        v.nodes.append(f'<rect x="{x}" y="296" width="104" height="100" rx="6" fill="{v.c["white"]}" stroke="{v.c["ink"]}" stroke-width="1"/>')
        v.nodes.append(f'<line x1="{x}" y1="360" x2="{x + 104}" y2="360" stroke="{v.ink(0.25)}" stroke-width="1"/>')
        v.nodes.append(v.text(cx, 325, name, 16, "ink", 600, SANS))
        v.nodes.append(v.text(cx, 345, job, 12, "muted"))
        v.nodes.append(v.text(cx, 382, "Postgres", 12, "muted"))
    v.label(178, 254, "wakeel_proxy")
    v.lines.append(v.text(178, 420, "wakeel_data", 12, "soft", track="0.06em"))
    v.path("M552,380 H602 Q610,380 610,372 V336 Q610,328 618,328 H668", "link")
    v.label(606, 300, "READ ONLY", "link")
    v.node(64, 468, 832, 56, "backup", "every night, sends each project's dumps and files", "project")
    v.path("M200,524 V600")
    v.label(252, 560, "ENCRYPTED")
    v.path("M760,524 V600")
    v.label(804, 560, "REPORTS")
    v.node(64, 600, 272, 56, "S3 bucket", "nothing is ever deleted", "external")
    v.node(624, 600, 272, 56, "Healthchecks", "each dump reports here too", "external")
    return v


def closeup(slug, skin):
    v = Canvas(slug, "Wakeel: one app up close",
               "Kaneo as one compose project: its settings come from Infisical through bin/up, visitors reach it through Traefik, Metabase reads its database, and its nightly dump goes to an S3 bucket and reports to Healthchecks.",
               960, 612, skin)
    a, b, c, d, w, h = 40, 276, 512, 748, 172, 64
    r1, r2, r3, r4 = 80, 200, 320, 440
    v.zone(496, 40, 204, 488, dashed=True, a=0.02, s=0.45)
    v.zones.append(v.text(598, 62, "ONE COMPOSE PROJECT", 12, "soft", track="0.06em"))
    v.node(a, r1, w, h, "Infisical", "holds the secrets", "project")
    v.node(b, r1, w, h, "bin/up", "writes each .env", "project")
    v.node(c, r1, w, h, "kaneo/.env", "all its settings", "store")
    v.node(a, r2, w, h, "Team and Claude", "browser and MCP", "input")
    v.node(b, r2, w, h, "Traefik", "on wakeel_proxy", "project")
    v.node(c, r2, w, h, "Kaneo", "tasks.example.com", "focal")
    v.node(c, r3, w, h, "Postgres", "Kaneo's own", "store")
    v.node(d, r3, w, h, "Metabase", "on wakeel_data", "project")
    v.node(a, r4, w, h, "S3 bucket", "encrypted", "external")
    v.node(b, r4, w, h, "backup", "nightly, 01:00 UTC", "project")
    v.node(c, r4, w, h, "dump", "nightly, 00:00 UTC", "project")
    v.node(d, r4, w, h, "Healthchecks", "alerts on failure", "external")
    for x in (a, b):
        v.path(f"M{x + w},{r1 + 32} H{x + w + 64}")
    v.path(f"M{a + w},{r2 + 32} H{b}", "link")
    v.label(244, r2 + 8, "HTTPS", "link")
    v.path(f"M{b + w},{r2 + 32} H{c}", "link")
    for r in (r1, r2, r3):
        v.path(f"M{c + 86},{r + h} V{r + 120}")
    v.path(f"M{c + w},{r3 + 32} H{d}", "link")
    v.label(728, r3 + 8, "READ", "link")
    v.path(f"M{c},{r4 + 32} H{b + w}")
    v.path(f"M{b},{r4 + 32} H{a + w}")
    v.path(f"M{c + w},{r4 + 32} H{d}", dashed=True)
    v.path(f"M{b + 86},{r4 + h} V544 Q{b + 86},552 {b + 94},552 H{d + 78} Q{d + 86},552 {d + 86},544 V{r4 + h}", dashed=True)
    v.label(598, 560, "REPORTS")
    v.nodes.append(v.text(d, 100, "ONE PROJECT EACH", 12, "soft", anchor="start", track="0.06em"))
    for i, (n, s) in enumerate((("Outline", "docs"), ("Twenty", "clients"), ("n8n", "automation"), ("Metabase", "reports"), ("Infisical", "secrets"))):
        y = 128 + i * 28
        v.nodes.append(v.text(d, y, n, 16, "ink", 600, SANS, "start"))
        v.nodes.append(v.text(d + w, y, s, 12, "muted", anchor="end"))
    return v


def journeys(slug, skin):
    v = Canvas(slug, "Wakeel: three journeys",
               "How a visit reaches an app through Traefik, how bin/up turns stored secrets into each project's .env, and how each night's dumps reach an S3 bucket and report to Healthchecks.",
               960, 664, skin)
    a, b, c, d, w, h = 40, 276, 512, 748, 172, 64

    def head(y, n, t, s):
        v.nodes.append(v.text(a, y, f"{n}. {t}", 16, "ink", 600, SANS, "start"))
        v.nodes.append(v.text(b, y, s, 12, "muted", anchor="start"))

    def rule(y):
        v.zones.append(f'<line x1="40" y1="{y}" x2="920" y2="{y}" stroke="{v.ink(0.16)}" stroke-width="1"/>')

    head(56, 1, "A visit", "Traefik is the only way in. Each app keeps its own database.")
    y = 80
    v.node(a, y, w, h, "Team and Claude", "browser and MCP", "input")
    v.node(b, y, w, h, "Traefik", "ports 80 and 443", "focal")
    v.node(c, y, w, h, "Each app", "its own Postgres", "project")
    v.node(d, y, w, h, "Metabase", "reports on them", "project")
    v.path(f"M{a + w},{y + 32} H{b}", "link")
    v.label(244, y + 8, "HTTPS", "link")
    v.path(f"M{b + w},{y + 32} H{c}", "link")
    v.path(f"M{c + w},{y + 32} H{d}", "link")
    v.label(716, y + 8, "READ", "link")
    rule(176)
    head(208, 2, "A secret", "bin/up fills every .env, so nobody writes one by hand.")
    v.node(a, 232, w, 56, "Parameter Store", "what starts first", "external")
    v.node(a, 304, w, 56, "Infisical", "for the apps", "project")
    v.node(b, 264, w, h, "bin/up", "the one script", "project")
    v.node(c, 264, w, h, "Each .env", "one per project", "store")
    v.node(d, 264, w, h, "Each project", "started by Compose", "project")
    v.path(f"M{a + w},260 H236 Q244,260 244,268 V276 Q244,284 252,284 H{b}")
    v.path(f"M{a + w},332 H236 Q244,332 244,324 V316 Q244,308 252,308 H{b}")
    v.path(f"M{b + w},296 H{c}")
    v.path(f"M{c + w},296 H{d}")
    rule(392)
    head(424, 3, "A night", "Every dump and every backup says whether it worked.")
    y = 448
    v.node(a, y, w, h, "Each Postgres", "one per app", "store")
    v.node(b, y, w, h, "dump", "00:00 UTC", "project")
    v.node(c, y, w, h, "backup", "01:00 UTC + files", "project")
    v.node(d, y, w, h, "S3 bucket", "encrypted", "external")
    for x in (a, b, c):
        v.path(f"M{x + w},{y + 32} H{x + w + 64}")
    v.node(b, 568, 408, 56, "Healthchecks", "alerts you when one fails or stays silent", "external")
    v.path(f"M{b + 86},{y + h} V568", dashed=True)
    v.path(f"M{c + 86},{y + h} V568", dashed=True)
    v.label(480, 532, "REPORTS")
    return v


here = pathlib.Path(__file__).parent
for fn, slug in ((stack, "stack"), (closeup, "closeup"), (journeys, "journeys")):
    for skin in ("light", "dark"):
        name = slug if skin == "light" else f"{slug}-dark"
        (here / f"{name}.html").write_text(fn(name, skin).html())
