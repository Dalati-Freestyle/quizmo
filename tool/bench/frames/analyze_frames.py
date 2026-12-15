"""Summarizes the runs of run_frames.mjs.

    python tool/bench/frames/analyze_frames.py <result dir> <summary.json>

Frames: per renderer, CPU rate and scene the median of the runs of
* fps: browser animation frames per second (what the eye sees),
* jank: share of browser frame gaps longer than 1.5 display intervals,
* work_p50 / work_p95: Flutter build + raster time per frame (ms),
* flutter_fps: frames Flutter drew per second,
* in_budget: share of Flutter frames done within 16.7 ms (a 60 Hz phone).
Load: median first frame per renderer, CPU rate and network.
"""

import json
import pathlib
import statistics
import sys


def pct(values, q):
    if not values:
        return 0.0
    values = sorted(values)
    return values[min(len(values) - 1, int(q * len(values)))]


def main():
    folder = pathlib.Path(sys.argv[1])
    frames, loads = {}, {}
    for path in sorted(folder.glob('*.json')):
        run = json.loads(path.read_text())
        if run['mode'] == 'frames':
            for scene, gaps in run['raf'].items():
                if not gaps:
                    continue
                interval = statistics.median(gaps)
                seconds = sum(gaps) / 1000
                work = [(f[0] + f[1]) / 1000 for f in run['frames'].get(scene, [])]
                key = (run['renderer'], run['cpuRate'], scene)
                frames.setdefault(key, []).append({
                    'fps': len(gaps) / seconds,
                    'jank': sum(g > 1.5 * interval for g in gaps) / len(gaps),
                    'work_p50': pct(work, 0.5),
                    'work_p95': pct(work, 0.95),
                    'flutter_frames': len(work),
                    'flutter_fps': len(work) / seconds,
                    'in_budget': (sum(w <= 1000 / 60 for w in work) / len(work)
                                  if work else 1.0),
                })
            key = (run['renderer'], run['cpuRate'], 'decode')
            frames.setdefault(key, []).append(
                {'decode_ms': run['decode']['msPerDecode'],
                 'decode_bytes': run['decode']['bytes']})
        else:
            renderer = run.get('renderer') or (
                'wasm' if 'wasm' in run['url'] or ':8704' in run['url'] else 'js')
            key = (renderer, run['cpuRate'], run['network'])
            loads.setdefault(key, []).append(run['firstFrameMs'])

    summary = {'frames': [], 'load': []}
    for (renderer, rate, scene), runs in sorted(frames.items()):
        entry = {'renderer': renderer, 'cpuRate': rate, 'scene': scene,
                 'runs': len(runs)}
        for metric in runs[0]:
            entry[metric] = round(statistics.median(r[metric] for r in runs), 3)
        summary['frames'].append(entry)
    for (renderer, rate, network), values in sorted(loads.items()):
        summary['load'].append({
            'renderer': renderer, 'cpuRate': rate, 'network': network,
            'runs': [round(v) for v in values],
            'median': round(statistics.median(values)),
        })
    pathlib.Path(sys.argv[2]).write_text(json.dumps(summary, indent=1))
    for entry in summary['frames']:
        print(entry)
    for entry in summary['load']:
        print(entry)


if __name__ == '__main__':
    main()
