#!/usr/bin/env python3
"""Voice integration test helper: synthesizes the corpus with macOS `say`, scores transcripts (word error rate).

  voicetest.py generate OUTDIR         corpus.tsv → OUTDIR/<id>.wav, <id>-noisy.wav, silence/noise files, manifest.json
  voicetest.py score MANIFEST RESULTS [LABEL]   RESULTS = JSON lines from `skyprobe transcribe --json`; prints a table,
                                                exit 1 when an utterance is over its word-error threshold
  voicetest.py summary TABLE…          one line per scored table
"""
import json, os, random, re, struct, subprocess, sys, wave

HERE = os.path.dirname(os.path.abspath(__file__))
RATE = 16000

# ---------------------------------------------------------------- generation

def voices():
    out = {}
    for line in subprocess.run(["say", "-v", "?"], capture_output=True, text=True).stdout.splitlines():
        m = re.match(r"^(.*?)\s+([a-z]{2}_[A-Z]{2})\s+#", line)
        if m:
            full, locale = m.group(1).strip(), m.group(2)
            out.setdefault((full.split(" (")[0], locale), full)
    return out

def read_wav(path):
    with wave.open(path, "rb") as w:
        assert w.getframerate() == RATE and w.getnchannels() == 1 and w.getsampwidth() == 2, path
        return list(struct.unpack("<%dh" % w.getnframes(), w.readframes(w.getnframes())))

def write_wav(path, samples):
    with wave.open(path, "wb") as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(RATE)
        w.writeframes(struct.pack("<%dh" % len(samples), *[max(-32768, min(32767, int(round(s)))) for s in samples]))

def rms(samples):
    return (sum(s * s for s in samples) / max(1, len(samples))) ** 0.5

def noisy(samples, rng, snr_db=12.0, gain=0.35, pad=0.4):
    """A harder variant, closer to a laptop microphone: quieter speech, room noise 12 dB below it, silence around it."""
    speech = [s * gain for s in samples]
    voiced = [s for s in speech if abs(s) > 200] or speech
    sigma = rms(voiced) / (10 ** (snr_db / 20))
    n = int(pad * RATE)
    padded = [0.0] * n + speech + [0.0] * n
    prev = 0.0
    out = []
    for s in padded:                       # low-passed noise: more like a room than white noise
        prev = 0.7 * prev + 0.3 * rng.gauss(0, sigma * 2.2)
        out.append(s + prev)
    return out

def generate(outdir):
    os.makedirs(outdir, exist_ok=True)
    available = voices()
    rng = random.Random(7)
    manifest = []
    for line in open(os.path.join(HERE, "corpus.tsv"), encoding="utf-8"):
        if not line.strip() or line.startswith("#"):
            continue
        uid, lang, voice, rate, text, *flags = line.rstrip("\n").split("\t")
        name, locale = voice.split(":")
        full = available.get((name, locale))
        if not full:
            print(f"warning: voice {voice} is not installed; skipping {uid}", file=sys.stderr)
            continue
        aiff, wav = os.path.join(outdir, uid + ".aiff"), os.path.join(outdir, uid + ".wav")
        cmd = ["say", "-v", full, "-o", aiff] + (["-r", rate] if rate != "0" else []) + [text]
        subprocess.run(cmd, check=True)
        subprocess.run(["afconvert", "-f", "WAVE", "-d", "LEI16@16000", "-c", "1", aiff, wav], check=True)
        os.remove(aiff)
        samples = read_wav(wav)
        write_wav(os.path.join(outdir, uid + "-noisy.wav"), noisy(samples, rng))
        for variant in ("", "-noisy"):
            manifest.append({"id": uid + variant, "file": os.path.join(outdir, uid + variant + ".wav"), "lang": lang,
                             "text": text, "voice": full, "known_miss": bool(variant) and "noisy-known-miss" in flags, "seconds": round(len(samples) / RATE + (0.8 if variant else 0), 2)})
    # Nothing was said: digital silence, a quiet room, a loud hum/hiss, two key clicks. All must come back empty.
    write_wav(os.path.join(outdir, "silence.wav"), [0] * (2 * RATE))
    write_wav(os.path.join(outdir, "room.wav"), [rng.gauss(0, 30) for _ in range(3 * RATE)])
    write_wav(os.path.join(outdir, "hiss.wav"), [rng.gauss(0, 600) for _ in range(3 * RATE)])
    clicks = [rng.gauss(0, 20) for _ in range(2 * RATE)]
    for start in (8000, 20000):
        for i in range(160):
            clicks[start + i] += 9000 * (1 - i / 160) * (1 if i % 2 else -1)
    write_wav(os.path.join(outdir, "clicks.wav"), clicks)
    for name, secs in (("silence", 2), ("room", 3), ("hiss", 3), ("clicks", 2)):
        manifest.append({"id": name, "file": os.path.join(outdir, name + ".wav"), "lang": "", "text": "", "voice": "-", "seconds": secs})
    json.dump(manifest, open(os.path.join(outdir, "manifest.json"), "w"), ensure_ascii=False, indent=1)
    print(f"{len(manifest)} files in {outdir}")

# ---------------------------------------------------------------- scoring

DE_UNITS = {"null": 0, "ein": 1, "eins": 1, "eine": 1, "zwei": 2, "drei": 3, "vier": 4, "fünf": 5, "sechs": 6, "sieben": 7, "acht": 8,
            "neun": 9, "zehn": 10, "elf": 11, "zwölf": 12, "dreizehn": 13, "vierzehn": 14, "fünfzehn": 15, "sechzehn": 16,
            "siebzehn": 17, "achtzehn": 18, "neunzehn": 19}
DE_TENS = {"zwanzig": 20, "dreißig": 30, "dreissig": 30, "vierzig": 40, "fünfzig": 50, "sechzig": 60, "siebzig": 70, "achtzig": 80,
           "neunzig": 90}
EN_UNITS = {"zero": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10,
            "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16, "seventeen": 17,
            "eighteen": 18, "nineteen": 19}
EN_TENS = {"twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90}
# Number words that are also ordinary words stay words ("eine E-Mail", "open one").
AMBIGUOUS = {"ein", "eine", "eins", "one"}

def de_number(word):
    if word in DE_TENS: return DE_TENS[word]
    if word in DE_UNITS: return DE_UNITS[word]
    m = re.match(r"^(.+)und(.+)$", word)
    if m and m.group(1) in DE_UNITS and DE_UNITS[m.group(1)] < 10 and m.group(2) in DE_TENS:
        return DE_TENS[m.group(2)] + DE_UNITS[m.group(1)]
    return None

def normalize(text):
    """Lowercase, no punctuation, numbers as digits, spelling variants unified → list of words."""
    t = text.lower().replace("ß", "ss").replace("e-mail", "email").replace("e mail", "email")
    t = re.sub(r"(?<=\d)\s*[x×*]\s*(?=\d)", " mal ", t)          # 17 x 23 → 17 mal 23
    t = re.sub(r"[^\w\s]", " ", t, flags=re.UNICODE).replace("_", " ")
    words, out = t.split(), []
    i = 0
    while i < len(words):
        w = words[i]
        n = None
        if w not in AMBIGUOUS:
            n = de_number(w.replace("ss", "ß")) if de_number(w.replace("ss", "ß")) is not None else de_number(w)
            if n is None and w in EN_TENS:
                n = EN_TENS[w]
                if i + 1 < len(words) and words[i + 1] in EN_UNITS and 0 < EN_UNITS[words[i + 1]] < 10:
                    n += EN_UNITS[words[i + 1]]; i += 1
            elif n is None and w in EN_UNITS:
                n = EN_UNITS[w]
        out.append(str(n) if n is not None else w)
        i += 1
    return out

def edit_distance(a, b):
    row = list(range(len(b) + 1))
    for i in range(1, len(a) + 1):
        prev, row[0] = row[0], i
        for j in range(1, len(b) + 1):
            prev, row[j] = row[j], min(row[j] + 1, row[j - 1] + 1, prev + (a[i - 1] != b[j - 1]))
    return row[-1]

def wer(reference, hypothesis):
    r, h = normalize(reference), normalize(hypothesis)
    return edit_distance(r, h) / max(1, len(r))

def threshold(reference, uid):
    """Clean synthetic speech must be nearly exact; the noisy variant may miss one word in a long command."""
    words = len(normalize(reference))
    if uid.endswith("-noisy"):
        return 0.0 if words <= 2 else 1.0 / words + 1e-9 if words < 8 else 0.20
    return 0.0 if words < 6 else 0.15

def score(manifest_path, results_path, label):
    manifest = {m["file"]: m for m in json.load(open(manifest_path))}
    runs = {}
    for line in open(results_path, encoding="utf-8"):
        line = line.strip()
        if line.startswith("{"):
            r = json.loads(line)
            runs.setdefault(r["file"], []).append(r)
    failures, misses, rows, latencies, wers = 0, 0, [], [], {"de": [], "en": []}
    for path, m in manifest.items():
        got = runs.get(path)
        if not got or "error" in got[-1]:
            rows.append((m["id"], m["seconds"], "-", "-", "FAIL", (got[-1]["error"] if got else "no result")[:60])); failures += 1
            continue
        best = min(got, key=lambda r: r["seconds"])        # repeated runs: the warm one
        last = got[-1]
        if m["text"] == "":
            ok = last["text"] == ""
            rows.append((m["id"], m["seconds"], "-", f'{best["seconds"]:.2f}', "ok" if ok else "FAIL", repr(last["text"])[:70]))
        else:
            e, limit = wer(m["text"], last["text"]), threshold(m["text"], m["id"])
            ok = e <= limit and last["language"] == m["lang"]
            wers[m["lang"]].append(e); latencies.append(best["seconds"])
            note = "" if last["language"] == m["lang"] else f' [language {last["language"] or "?"}]'
            verdict = "ok" if ok else "miss" if m.get("known_miss") else "FAIL"
            rows.append((m["id"], m["seconds"], f"{e:.2f}", f'{best["seconds"]:.2f}', verdict, (last["text"] or "(nothing)")[:70] + note))
            misses += 0 if ok else 1
            ok = ok or m.get("known_miss", False)
        failures += 0 if ok else 1
    print(f"\n== {label} ==")
    print(f'{"utterance":<20} {"audio s":>7} {"WER":>5} {"lat s":>6}  {"":4} text')
    for r in rows:
        print(f"{r[0]:<20} {r[1]:>7} {r[2]:>5} {r[3]:>6}  {r[4]:<4} {r[5]}")
    lat = sorted(latencies)
    mean = lambda xs: sum(xs) / max(1, len(xs))
    summary = {"label": label, "failures": failures, "missed": misses, "utterances": len(latencies), "wer_de": round(mean(wers["de"]), 3), "wer_en": round(mean(wers["en"]), 3),
               "lat_median": round(lat[len(lat) // 2], 2) if lat else 0, "lat_max": round(lat[-1], 2) if lat else 0}
    print("SUMMARY " + json.dumps(summary))
    return failures

if __name__ == "__main__":
    if len(sys.argv) >= 3 and sys.argv[1] == "generate":
        generate(sys.argv[2])
    elif len(sys.argv) >= 4 and sys.argv[1] == "score":
        sys.exit(1 if score(sys.argv[2], sys.argv[3], sys.argv[4] if len(sys.argv) > 4 else "") else 0)
    elif len(sys.argv) >= 3 and sys.argv[1] == "summary":
        print(f'\n{"configuration":<34} {"wrong":>7} {"WER de":>7} {"WER en":>7} {"median s":>9} {"max s":>6} {"asserts":>8}')
        for path in sys.argv[2:]:
            for line in open(path, encoding="utf-8"):
                if line.startswith("SUMMARY "):
                    r = json.loads(line[8:])
                    print(f'{r["label"]:<34} {str(r["missed"]) + "/" + str(r["utterances"]):>7} {r["wer_de"]:>7.3f} {r["wer_en"]:>7.3f} '
                          f'{r["lat_median"]:>9.2f} {r["lat_max"]:>6.2f} {("ok" if r["failures"] == 0 else str(r["failures"]) + " fail"):>8}')
    else:
        print(__doc__); sys.exit(2)
