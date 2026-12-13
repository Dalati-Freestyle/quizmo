"""Charts for docs/performance.md from docs/benchmarks/*.json.

Plain SVG, no packages needed:  python tool/bench/charts.py
"""
import json
import os

ROOT = os.path.join(os.path.dirname(__file__), '..', '..', 'docs', 'benchmarks')
BLUE = '#3f6fd8'
ORANGE = '#e8833a'
GREY = '#555b66'
FONT = 'font-family="Segoe UI, Arial, sans-serif"'


def load(name):
    path = os.path.join(ROOT, name)
    if not os.path.exists(path):
        return None
    with open(path, encoding='utf-8') as f:
        return json.load(f)


def bars(filename, title, unit, groups, series, log=False):
    """groups: x labels; series: [(name, colour, [values])]."""
    width, height = 760, 360
    left, right, top, bottom = 70, 20, 50, 60
    plot_w, plot_h = width - left - right, height - top - bottom
    peak = max(v for _, _, values in series for v in values if v is not None) or 1
    peak *= 1.15
    out = [f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {width} {height}" {FONT}>',
           f'<rect width="{width}" height="{height}" fill="white"/>',
           f'<text x="{left}" y="28" font-size="18" font-weight="700" fill="#131417">{title}</text>']
    for i in range(5):
        value = peak * i / 4
        y = top + plot_h - plot_h * i / 4
        out.append(f'<line x1="{left}" x2="{width - right}" y1="{y:.1f}" y2="{y:.1f}" stroke="#e2e4e8"/>')
        label = f'{value:,.0f}'.replace(',', '.') if value >= 10 else f'{value:.1f}'
        out.append(f'<text x="{left - 8}" y="{y + 4:.1f}" font-size="12" text-anchor="end" fill="{GREY}">{label}</text>')
    out.append(f'<text x="16" y="{top + plot_h / 2}" font-size="12" fill="{GREY}" '
               f'transform="rotate(-90 16 {top + plot_h / 2})" text-anchor="middle">{unit}</text>')
    group_w = plot_w / len(groups)
    bar_w = group_w * 0.7 / len(series)
    for g, label in enumerate(groups):
        x0 = left + g * group_w + group_w * 0.15
        for s, (_, colour, values) in enumerate(series):
            value = values[g]
            if value is None:
                continue
            h = plot_h * value / peak
            x = x0 + s * bar_w
            y = top + plot_h - h
            out.append(f'<rect x="{x:.1f}" y="{y:.1f}" width="{bar_w - 2:.1f}" height="{h:.1f}" fill="{colour}"/>')
            text = f'{value:,.0f}'.replace(',', '.') if value >= 10 else f'{value:.2f}'
            out.append(f'<text x="{x + bar_w / 2 - 1:.1f}" y="{y - 4:.1f}" font-size="11" text-anchor="middle" fill="#131417">{text}</text>')
        out.append(f'<text x="{left + g * group_w + group_w / 2:.1f}" y="{top + plot_h + 20}" font-size="13" text-anchor="middle" fill="#131417">{label}</text>')
    lx = left
    for name, colour, _ in series:
        out.append(f'<rect x="{lx}" y="{height - 22}" width="14" height="14" fill="{colour}"/>')
        out.append(f'<text x="{lx + 20}" y="{height - 10}" font-size="13" fill="#131417">{name}</text>')
        lx += 30 + 8 * len(name)
    out.append('</svg>')
    with open(os.path.join(ROOT, filename), 'w', encoding='utf-8') as f:
        f.write('\n'.join(out))


def library_charts():
    before = load('library-baseline.json')
    after = load('library-media-store.json')
    if not before or not after:
        return
    for kind, label in (('memes', 'Meme-Bibliothek'), ('quizzes', 'Quiz-Bibliothek')):
        b = [r for r in before['results'] if r['kind'] == kind]
        a = [r for r in after['results'] if r['kind'] == kind]
        groups = [f"{r['megabytes']} MB" for r in b]
        for key, title, unit, scale in (
            ('loadMs', f'{label}: Laden', 'Sekunden', 1000),
            ('saveSmallChangeMs', f'{label}: kleine Änderung speichern', 'Sekunden', 1000),
            ('maxRssMb', f'{label}: Speicherspitze des Prozesses', 'MB', 1),
            ('saveAllMs', f'{label}: alles speichern (Import)', 'Sekunden', 1000),
        ):
            bars(f'library-{kind}-{key}.svg', title, unit, groups, [
                ('vorher (ein JSON-Dokument, Base64)', ORANGE, [r[key] / scale for r in b]),
                ('nachher (Index + Medienspeicher)', BLUE, [r[key] / scale for r in a]),
            ])


def load_charts():
    before = load('load-before.json')
    after = load('load-after.json')
    if not before or not after:
        return
    b, a = before['results'], after['results']
    groups = [str(r['players']) for r in b]
    for key, title, unit in (
        ('snapshotP50Ms', 'Snapshot an alle Spieler: Median', 'Millisekunden'),
        ('snapshotMaxMs', 'Snapshot an alle Spieler: langsamstes Gerät', 'Millisekunden'),
        ('hostMaxRssMb', 'Speicherspitze des Hosts', 'MB'),
    ):
        bars(f'load-{key}.svg', title, unit, groups, [
            ('vorher', ORANGE, [r[key] for r in b]),
            ('nachher (einmal kodieren, 40-ms-Bündelung)', BLUE, [r[key] for r in a]),
        ])


def wasm_charts():
    data = load('wasm.json')
    if not data:
        return
    rows = data['results']
    groups = [r['label'] for r in rows]
    bars('wasm-size.svg', 'Web-Player: Größe', 'MB', groups, [
        ('zum Start geladen', BLUE, [r['startMb'] for r in rows]),
        ('gesamt (gepackt)', ORANGE, [r['bundleMb'] for r in rows]),
    ])
    if all('loadMs' in r for r in rows):
        bars('wasm-load.svg', 'Web-Player: bis Beitreten möglich', 'Millisekunden', groups, [
            ('kalt', BLUE, [r['loadMs'] for r in rows]),
            ('warm', ORANGE, [r.get('warmMs') for r in rows]),
        ])


if __name__ == '__main__':
    library_charts()
    load_charts()
    wasm_charts()
    print('charts written to', os.path.abspath(ROOT))
