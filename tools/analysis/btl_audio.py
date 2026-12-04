#!/usr/bin/env python3
"""Audio analysis helpers for the Bury the Light M19 mod.

Subcommands
  info       <song>                 length, leading silence and the 150 BPM beat phase of a song file,
                                    with a suggested "Global offset" for the mod
  align      <recording> <song>     which part of the song plays at each moment of a recording
                                    (e.g. a gameplay video), labelled with the mod's song sections
  repeats    <recording>            passages that repeat inside a recording (loops of an adaptive mix)
  transcribe <file>                 speech/vocal transcription with faster-whisper (optional dependency)
  selftest                          checks info and align on synthetic audio (no files needed)

Any input format ffmpeg can read works (mp4, mkv, webm, m4a, mp3, ogg, flac, wav ...).
Run with -h after a subcommand for its options. Requirements: see requirements.txt.
"""
from __future__ import annotations

import argparse
import hashlib
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
REPO = HERE.parent.parent
LUA_SCRIPT = REPO / "mod" / "reframework" / "autorun" / "BuryTheLight_M19.lua"
CACHE = HERE / ".cache"

SR = 22050
HOP = 2205          # 0.1 s feature hop
DT = 0.2            # analysis step after pairing frames
BPM = 150.0
BEAT = 60.0 / BPM   # 0.4 s
GRID_ORIGIN = 2.25  # downbeat of bar 1 of the 150 BPM grid in the official 9:43 release


# ------------------------------------------------------------------------------------------------
# helpers
# ------------------------------------------------------------------------------------------------

def fmt(t: float) -> str:
    sign = "-" if t < 0 else ""
    t = abs(t)
    return f"{sign}{int(t) // 60:d}:{t % 60:05.2f}"


def parse_time(s: str) -> float:
    """'83.5', '1:23.5' or '0:01:23.5' -> seconds"""
    parts = [float(p) for p in s.split(":")]
    v = 0.0
    for p in parts:
        v = v * 60 + p
    return v


def load_audio(path: str | Path, sr: int = SR) -> np.ndarray:
    """Mono float32 audio at `sr`, decoded by ffmpeg (falls back to librosa)."""
    path = str(path)
    if shutil.which("ffmpeg"):
        cmd = ["ffmpeg", "-v", "error", "-nostdin", "-i", path, "-vn", "-ac", "1", "-ar", str(sr), "-f", "f32le", "-"]
        out = subprocess.run(cmd, capture_output=True, check=False)
        if out.returncode == 0 and out.stdout:
            return np.frombuffer(out.stdout, dtype=np.float32).copy()
        sys.stderr.write(out.stderr.decode(errors="replace"))
    import librosa
    y, _ = librosa.load(path, sr=sr, mono=True)
    return y.astype(np.float32)


def _cache_key(path: str | Path, tag: str) -> Path:
    p = Path(path).resolve()
    st = p.stat()
    h = hashlib.sha1(f"{p}|{st.st_size}|{st.st_mtime_ns}|{tag}".encode()).hexdigest()[:16]
    return CACHE / f"{p.stem[:40]}-{h}.npz"


def features(path: str | Path, use_cache: bool = True) -> dict:
    """Chroma (36 bins/oct CQT folded to 12) + MFCC 1..23 at 0.1 s, onset strength."""
    key = _cache_key(path, f"feat-v1-{SR}-{HOP}")
    if use_cache and key.exists():
        d = np.load(key)
        return {k: d[k] for k in d.files}
    import librosa
    y = load_audio(path)
    C = librosa.feature.chroma_cqt(y=y, sr=SR, hop_length=HOP, bins_per_octave=36)
    M = librosa.feature.mfcc(y=y, sr=SR, hop_length=HOP, n_mfcc=24)[1:]
    O = librosa.onset.onset_strength(y=y, sr=SR, hop_length=HOP)
    n = min(C.shape[1], M.shape[1], len(O))
    d = {"C": C[:, :n].astype(np.float32), "M": M[:, :n].astype(np.float32), "O": O[:n].astype(np.float32),
         "duration": np.float32(len(y) / SR)}
    if use_cache:
        CACHE.mkdir(parents=True, exist_ok=True)
        np.savez_compressed(key, **d)
    return d


def _norm(X: np.ndarray) -> np.ndarray:
    return X / (np.linalg.norm(X, axis=0, keepdims=True) + 1e-9)


def feature_matrix(d: dict, timbre: float = 0.7) -> np.ndarray:
    """Unit-norm columns at DT (0.2 s): chroma + z-scored MFCC (weight `timbre`)."""
    C, M = d["C"], d["M"]
    M = (M - M.mean(1, keepdims=True)) / (M.std(1, keepdims=True) + 1e-9)
    F = np.vstack([_norm(C), timbre * _norm(M)])
    n = F.shape[1] // 2 * 2
    F = 0.5 * (F[:, 0:n:2] + F[:, 1:n:2])
    return _norm(F).astype(np.float32)


def diag_smooth(S: np.ndarray, w: int) -> np.ndarray:
    """Sd[i, j] = mean_k S[i+k, j+k], k < w (sequence similarity over w steps)."""
    Sd = np.zeros_like(S)
    n0, n1 = S.shape
    for k in range(w):
        Sd[: n0 - k, : n1 - k] += S[k:, k:]
    return Sd / w


def song_sections(offset: float = 0.0) -> list[dict]:
    """The mod's song map, read from the Lua script (DEFAULT song table)."""
    out = []
    if not LUA_SCRIPT.exists():
        return out
    pat = re.compile(r'\{\s*id\s*=\s*"(\w+)",\s*name\s*=\s*"((?:[^"\\]|\\.)*)",\s*start\s*=\s*([\d.]+),\s*\["end"\]\s*=\s*(-?[\d.]+)')
    for m in pat.finditer(LUA_SCRIPT.read_text(encoding="utf-8")):
        sid, name, a, b = m.group(1), m.group(2).replace('\\"', '"'), float(m.group(3)), float(m.group(4))
        if any(s["id"] == sid for s in out):
            continue
        out.append({"id": sid, "name": name, "start": a + offset, "end": (b + offset) if b >= 0 else 1e9})
    return out


def label(t: float, secs: list[dict]) -> str:
    for s in secs:
        if s["start"] <= t < s["end"]:
            return s["id"]
    return "?"


def labels_between(a: float, b: float, secs: list[dict]) -> str:
    ids = []
    for s in secs:
        if s["end"] > a and s["start"] < b:
            ids.append(s["id"])
    return "+".join(ids) if ids else "?"


# ------------------------------------------------------------------------------------------------
# info: length, leading silence, beat phase -> suggested offset
# ------------------------------------------------------------------------------------------------

def beat_phase(y: np.ndarray, sr: int = SR) -> tuple[float, float]:
    """Phase (s, mod 0.4) of the 150 BPM pulse and its strength 0..1, over the whole file."""
    import librosa
    hop = 64
    o = librosa.onset.onset_strength(y=y, sr=sr, hop_length=hop, aggregate=np.median)
    fps = sr / hop
    t = np.arange(len(o)) / fps
    o = o - o.mean()
    z = np.sum(o * np.exp(-2j * np.pi * t / BEAT))
    strength = float(np.abs(z) / (np.sum(np.abs(o)) + 1e-9))
    # pulses at phi + k*T give angle(z) = -2*pi*phi/T
    phase = float((-np.angle(z) / (2 * np.pi) * BEAT) % BEAT)
    return phase, strength


def cmd_info(a) -> None:
    y = load_audio(a.song)
    dur = len(y) / SR
    env = np.abs(y)
    thr = 10 ** (-50 / 20)
    nz = np.flatnonzero(env > thr)
    lead = nz[0] / SR if len(nz) else 0.0
    tail = dur - nz[-1] / SR if len(nz) else 0.0
    ph, st = beat_phase(y)
    ref = GRID_ORIGIN % BEAT
    d = (ph - ref + BEAT / 2) % BEAT - BEAT / 2
    print(f"file              {a.song}")
    print(f"length            {fmt(dur)}  ({dur:.2f} s; the official release is 9:43 = 583 s, diff {dur - 583.0:+.2f} s)")
    print(f"leading silence   {lead:.2f} s   trailing {tail:.2f} s  (below -50 dBFS)")
    print(f"150 BPM pulse     phase {ph:.3f} s mod 0.4, strength {st:.3f}  (grid expects {ref:.3f})")
    print(f"beat shift        {d:+.3f} s  (+ any whole number of beats, 0.4 s)")
    # whole-beat ambiguity: pick the candidate closest to the length difference
    k = round(((dur - 583.0) - d) / BEAT)
    guess = d + k * BEAT if abs(dur - 583.0) > BEAT / 2 else d
    print(f"suggested offset  {guess:+.3f} s  -> Sync & transitions -> Global offset (then check with Preview start)")
    if st < 0.05:
        print("note: weak pulse, the phase estimate is unreliable")


# ------------------------------------------------------------------------------------------------
# align: recording time -> song time
# ------------------------------------------------------------------------------------------------

def best_path_runs(Sd: np.ndarray, thr: float, min_len: float, max_jitter: int = 1):
    """For each recording step the best song step; group steps with a constant lag into runs."""
    n0 = Sd.shape[0]
    best_j = np.argmax(Sd, axis=1)
    best_v = Sd[np.arange(n0), best_j]
    runs = []
    i = 0
    while i < n0:
        if best_v[i] < thr:
            i += 1
            continue
        lag = best_j[i] - i
        k = i
        while k + 1 < n0 and best_v[k + 1] >= thr and abs((best_j[k + 1] - (k + 1)) - lag) <= max_jitter:
            k += 1
        if (k - i + 1) * DT >= min_len:
            runs.append((i, k, int(np.median(best_j[i:k + 1] - np.arange(i, k + 1))), float(best_v[i:k + 1].mean())))
        i = k + 1
    return runs, best_j, best_v


def cmd_align(a) -> None:
    secs = song_sections(a.offset)
    fr, fs = features(a.recording, not a.no_cache), features(a.song, not a.no_cache)
    Fr, Fs = feature_matrix(fr, a.timbre), feature_matrix(fs, a.timbre)
    r0 = int(parse_time(a.start) / DT) if a.start else 0
    r1 = int(parse_time(a.end) / DT) if a.end else Fr.shape[1]
    Fr = Fr[:, r0:r1]
    w = max(1, int(round(a.window / DT)))
    S = Fr.T @ Fs
    Sd = diag_smooth(S, w)
    Sd[:, max(0, Fs.shape[1] - w):] = -1  # incomplete windows at the end of the song
    Sd[max(0, Sd.shape[0] - w):, :] = -1
    best = Sd.max(axis=1)
    # adaptive: most of a gameplay recording is NOT a confident match (dialogue, other cues, the
    # game's own variations), so only the upper quarter of the best-match scores counts by default
    thr = a.threshold if a.threshold is not None else float(max(0.75, np.percentile(best[best > -1], 75)))
    runs, best_j, best_v = best_path_runs(Sd, thr, a.min_len)
    print(f"recording {a.recording}  ({fmt(float(fr['duration']))})")
    print(f"song      {a.song}  ({fmt(float(fs['duration']))}), offset {a.offset:+.2f} s, window {a.window:.1f} s, "
          f"threshold {thr:.3f} (median best {np.median(best):.3f})")
    print(f"{'recording':>21}   {'song':>19}   {'len':>5}  {'sim':>5}  sections")
    rows = []
    for i, k, lag, sim in runs:
        ra, rb = (r0 + i) * DT, (r0 + k) * DT + a.window
        sa, sb = (i + lag) * DT, (k + lag) * DT + a.window
        sect = labels_between(sa, sb, secs)
        rows.append((ra, rb, sa, sb, sim, sect))
        print(f"{fmt(ra):>9} - {fmt(rb):>9}   {fmt(sa):>8} - {fmt(sb):>8}   {rb - ra:5.1f}  {sim:5.3f}  {sect}")
    if a.csv:
        with open(a.csv, "w", encoding="utf-8") as f:
            f.write("rec_start,rec_end,song_start,song_end,similarity,sections\n")
            for r in rows:
                f.write(f"{r[0]:.2f},{r[1]:.2f},{r[2]:.2f},{r[3]:.2f},{r[4]:.4f},{r[5]}\n")
        print(f"wrote {a.csv}")
    if a.plot:
        import matplotlib
        matplotlib.use("Agg")
        import matplotlib.pyplot as plt
        n0, n1 = Sd.shape
        fig, ax = plt.subplots(figsize=(min(60, 4 + n0 * DT / 15), 4 + n1 * DT / 30), dpi=60)
        ext = [r0 * DT, (r0 + n0) * DT, 0, n1 * DT]
        v = Sd[Sd > -1]
        ax.imshow(Sd.T, origin="lower", aspect="auto", cmap="magma", extent=ext,
                  vmin=np.percentile(v, 60), vmax=np.percentile(v, 99.8), interpolation="nearest")
        ok = best_v >= thr
        ax.plot((r0 + np.arange(n0))[ok] * DT, best_j[ok] * DT, ",", color="cyan")
        for s in secs:
            if s["start"] < n1 * DT:
                ax.axhline(s["start"], color="white", lw=0.5, alpha=0.5)
                ax.text(ext[0], s["start"], " " + s["id"], color="white", fontsize=9, va="bottom")
        xt = np.arange(np.ceil(ext[0] / 30) * 30, ext[1], 30)
        ax.set_xticks(xt, [fmt(t)[:-3] for t in xt], rotation=90)
        yt = np.arange(0, n1 * DT, 30)
        ax.set_yticks(yt, [fmt(t)[:-3] for t in yt])
        ax.set_xlabel("recording")
        ax.set_ylabel("song")
        fig.tight_layout()
        fig.savefig(a.plot)
        print(f"wrote {a.plot}")


# ------------------------------------------------------------------------------------------------
# repeats: passages that occur twice inside one recording
# ------------------------------------------------------------------------------------------------

def cmd_repeats(a) -> None:
    d = features(a.recording, not a.no_cache)
    F = feature_matrix(d, a.timbre)
    w = max(1, int(round(a.window / DT)))
    S = F.T @ F
    Sd = diag_smooth(S, w)
    n = Sd.shape[0]
    min_lag = int(a.min_lag / DT)
    runs = []
    for L in range(min_lag, n - w):
        dg = np.diagonal(Sd, offset=L)[: n - w - L]
        ok = dg >= a.threshold
        if not ok.any():
            continue
        ok2 = ok.copy()
        ok2[1:-1] |= ok[:-2] & ok[2:]
        idx = np.flatnonzero(np.diff(np.concatenate([[0], ok2.astype(int), [0]])))
        for s, e in zip(idx[::2], idx[1::2]):
            if (e - s) * DT >= a.min_len:
                runs.append((s * DT, (e - 1 + w) * DT, L * DT, float(dg[s:e].mean())))
    runs.sort()
    for s, e, L, sim in runs:
        print(f"{fmt(s):>9} - {fmt(e):>9}  =  {fmt(s + L):>9} - {fmt(e + L):>9}   lag {L:7.1f}  len {e - s:5.1f}  sim {sim:.3f}")
    print(f"{len(runs)} run(s), threshold {a.threshold}")


# ------------------------------------------------------------------------------------------------
# transcribe (optional): faster-whisper
# ------------------------------------------------------------------------------------------------

def cmd_transcribe(a) -> None:
    try:
        from faster_whisper import WhisperModel
    except ImportError:
        sys.exit("faster-whisper is not installed: pip install faster-whisper")
    audio = load_audio(a.file, 16000)
    regions = [(0.0, len(audio) / 16000)]
    if a.regions:
        regions = [tuple(parse_time(x) for x in r.split("-")) for r in a.regions.split(",")]
    m = WhisperModel(a.model, device=a.device, compute_type="int8" if a.device == "cpu" else "float16")
    prompt = Path(a.prompt_file).read_text(encoding="utf-8")[:600] if a.prompt_file else None
    for r0, r1 in regions:
        seg = audio[int(r0 * 16000):int(r1 * 16000)]
        segs, _ = m.transcribe(seg, language=a.language, vad_filter=False, beam_size=5,
                               condition_on_previous_text=False, initial_prompt=prompt)
        for s in segs:
            print(f"{fmt(r0 + s.start):>9} - {fmt(r0 + s.end):>9}  {s.text.strip()}", flush=True)


# ------------------------------------------------------------------------------------------------
# selftest: synthetic audio with a known answer
# ------------------------------------------------------------------------------------------------

def _clicks(dur: float, first: float, sr: int = SR) -> np.ndarray:
    y = np.zeros(int(dur * sr), np.float32)
    n = int(0.03 * sr)
    env = np.sin(2 * np.pi * 1000 * np.arange(n) / sr) * np.exp(-np.arange(n) / (0.005 * sr))
    k = 0
    while first + k * BEAT < dur - 0.1:
        i = int((first + k * BEAT) * sr)
        y[i:i + n] += (1.0 if k % 4 == 0 else 0.5) * env
        k += 1
    return y


def _chords(dur: float, seed: int, sr: int = SR) -> np.ndarray:
    rng = np.random.default_rng(seed)
    bar = 4 * BEAT
    t = np.arange(int(bar * sr)) / sr
    out = []
    for _ in range(int(np.ceil(dur / bar))):
        root = rng.integers(0, 12)
        notes = [48 + root, 60 + root, 60 + root + rng.choice([3, 4]), 67 + root + rng.integers(-1, 2)]
        x = sum(np.sin(2 * np.pi * 440 * 2 ** ((m - 69) / 12) * t) for m in notes) * np.exp(-t / 1.2)
        out.append(x.astype(np.float32))
    return np.concatenate(out)[: int(dur * sr)] * 0.2 + _clicks(dur, 0.0, sr) * 0.3


def cmd_selftest(a) -> None:
    import tempfile
    import soundfile as sf
    ok = True
    with tempfile.TemporaryDirectory() as td:
        td = Path(td)
        # info: a file that starts 0.3 s later than the official one (0.3 s longer), and one that
        # starts 1.0 s earlier (1.0 s shorter): the whole-beat ambiguity is resolved by the length
        base = _clicks(584.3, GRID_ORIGIN + 0.3)
        for name, y, want in (("late", base[: int(583.3 * SR)], 0.3), ("early", base[int(1.3 * SR): int(583.3 * SR)], -1.0)):
            ph, _ = beat_phase(y)
            d = (ph - GRID_ORIGIN % BEAT + BEAT / 2) % BEAT - BEAT / 2
            dur = len(y) / SR
            k = round(((dur - 583.0) - d) / BEAT)
            guess = d + k * BEAT
            good = abs(guess - want) < 0.03
            ok &= good
            print(f"info  {name:5s}: suggested offset {guess:+.3f} s, expected {want:+.3f}  {'ok' if good else 'FAIL'}")
        # align: recording = song[30:60] + noise + song[90:110] + song[0:20]
        song = _chords(120.0, 1)
        rng = np.random.default_rng(7)
        noise = (rng.standard_normal(int(20 * SR)) * 0.05).astype(np.float32)
        cut = lambda a0, a1: song[int(a0 * SR): int(a1 * SR)]
        rec = np.concatenate([cut(30, 60), noise, cut(90, 110), cut(0, 20)])
        sf.write(td / "song.wav", song, SR)
        sf.write(td / "rec.wav", rec, SR)
        Fr = feature_matrix(features(td / "rec.wav", False))
        Fs = feature_matrix(features(td / "song.wav", False))
        w = 16
        Sd = diag_smooth(Fr.T @ Fs, w)
        Sd[:, Fs.shape[1] - w:] = -1
        Sd[Sd.shape[0] - w:, :] = -1
        runs, _, _ = best_path_runs(Sd, 0.9, 5.0)
        for r_at, s_at in ((10.0, 40.0), (55.0, 95.0), (75.0, 5.0)):
            hit = [r for r in runs if r[0] * DT <= r_at <= r[1] * DT + w * DT]
            lag_ok = any(abs((r_at / DT + r[2]) * DT - s_at) <= 0.21 for r in hit)
            ok &= lag_ok
            print(f"align recording {fmt(r_at)} -> song {fmt(s_at)}  {'ok' if lag_ok else 'FAIL'}")
    print("SELFTEST OK" if ok else "SELFTEST FAILED")
    if not ok:
        sys.exit(1)


# ------------------------------------------------------------------------------------------------

def main(argv=None) -> None:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="cmd", required=True)

    q = sub.add_parser("info", help="length, silence, beat phase, suggested offset")
    q.add_argument("song")
    q.set_defaults(fn=cmd_info)

    q = sub.add_parser("align", help="map a recording onto the song")
    q.add_argument("recording", help="gameplay video / its audio / an instrumental stem of it")
    q.add_argument("song", help="the song file used with the mod (or its instrumental stem)")
    q.add_argument("--offset", type=float, default=0.0, help="the mod's Global offset for this file (s)")
    q.add_argument("--start", help="analyse the recording from this time (m:ss)")
    q.add_argument("--end", help="... up to this time")
    q.add_argument("--window", type=float, default=3.2, help="sequence length compared (s), default 3.2 = 2 bars")
    q.add_argument("--threshold", type=float, help="similarity threshold (default: adaptive)")
    q.add_argument("--min-len", type=float, default=2.0, help="shortest reported run (s)")
    q.add_argument("--timbre", type=float, default=0.7, help="MFCC weight vs chroma (0 = harmony only)")
    q.add_argument("--csv", help="write the runs as CSV")
    q.add_argument("--plot", help="write a cross-similarity image (png)")
    q.add_argument("--no-cache", action="store_true")
    q.set_defaults(fn=cmd_align)

    q = sub.add_parser("repeats", help="repeated passages inside a recording")
    q.add_argument("recording")
    q.add_argument("--window", type=float, default=3.2)
    q.add_argument("--threshold", type=float, default=0.85)
    q.add_argument("--min-len", type=float, default=10.0)
    q.add_argument("--min-lag", type=float, default=5.0)
    q.add_argument("--timbre", type=float, default=0.7)
    q.add_argument("--no-cache", action="store_true")
    q.set_defaults(fn=cmd_repeats)

    q = sub.add_parser("transcribe", help="faster-whisper transcription (optional)")
    q.add_argument("file")
    q.add_argument("--regions", help="comma-separated a-b ranges, e.g. 5:30-6:10,14:20-15:00")
    q.add_argument("--model", default="large-v3")
    q.add_argument("--device", default="cpu", choices=["cpu", "cuda"])
    q.add_argument("--language", default="en")
    q.add_argument("--prompt-file", help="text file with expected words (improves sung lyrics)")
    q.set_defaults(fn=cmd_transcribe)

    q = sub.add_parser("selftest", help="check the tools on synthetic audio")
    q.set_defaults(fn=cmd_selftest)

    a = p.parse_args(argv)
    a.fn(a)


if __name__ == "__main__":
    main()
