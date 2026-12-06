"""Recover equations from a PDF whose formula layer cannot be trusted.

Why this exists
---------------
Born-digital PDFs frequently carry a broken equation layer:

* math fonts (PSMath / Symbol / CMMI / Cambria Math) without a usable ToUnicode
  map -> operators come out as mojibake (``1/2ATP`` for ``[ATP]``) or vanish;
* sub/superscripts, fraction bars, radicals and overbraces are separate text
  spans or vector strokes, so the linear text order does not match the formula
  (LaTeX ``\\overbrace`` in particular extracts as ``z }| {`` fragments);
* two-column journals interleave the columns in naive text extraction;
* scanned/photocopied papers have no text layer at all.

The text layer is therefore only a *navigation index*.  The authoritative
content of an equation is its rendered appearance.  This tool does not OCR:
it classifies each page, finds the regions that matter, renders them at a
legible DPI, and writes a manifest plus a Markdown stub.  A multimodal reader
(agent ``read_image``, or a vision model) transcribes each crop to LaTeX, and
the transcription is checked numerically (limits, dimensions, parameter table).

Outputs (all deterministic for the same PDF + options):
    crops/*.png          rendered equation regions
    math_report.json     per-page diagnosis: verdict, columns, moji, bands
    math_manifest.json   every crop: page, bbox, kind, pixels, text guess
    equations.md         transcription stub, one section per crop
"""
from __future__ import annotations

import argparse
import json
import math
import re
import sys
from pathlib import Path

try:
    import pymupdf
except Exception:  # pragma: no cover - very old PyMuPDF
    try:
        import fitz as pymupdf  # type: ignore
    except Exception:
        print(json.dumps({"ok": False, "error": "PyMuPDF is required"}))
        raise SystemExit(0)

SCHEMA_REPORT = "bma.pdfMath.v1"
SCHEMA_MANIFEST = "bma.pdfMathCrops.v1"

# Font families that carry math glyphs.  A line using one of these is almost
# certainly an equation or an inline symbol, never running prose.
MATH_FONT_RE = re.compile(
    r"(cmmi|cmsy|cmr|cmex|cmsl|cmtt|msam|msbm|eufm|rsfs|stix|math"
    r"|symbol|advpsmp|advpssym|advpsfgc|euclid|mtmi|mtsy|mt-extra"
    r"|latinmodern|lmroman|asana|txmi|txsy|txex|pxmi|pxsy|xits|libertinus"
    r"|kpfonts|cambria[_\s-]?math|segoeui[_-]?symbol|dejavu[_-]?math"
    r"|rtxmi|txsy|txex)",
    re.IGNORECASE,
)

# Characters that appear when a symbol font is decoded with a Latin-1 fallback.
# Deliberately excludes legitimate typography (middle dot, degree, plus-minus).
MOJI_RE = re.compile(r"[\u00bd\u00bc\u00be\u00d0\u00de\u00fe\u00df\u00dd\u00fd\u00ff\ufffd]")

# Control-code glyphs leak through when a font maps math operators to C0 codes
# (for example 0x02 for multiplication).  They make the text layer unusable.
CTRL_RE = re.compile(r"[\x01-\x08\x0b\x0c\x0e-\x1f]")

# LaTeX \overbrace extracts as fragments like "z }| {".
OVERBRACE_RE = re.compile(r"z\s*\}\s*\||\}\s*\|\s*\{")

MATH_SYM_RE = re.compile(r"[=><\u2248\u2264\u2265\u2211\u222b\u221a\u2202\u2207\u2192\u2261\u00b7\u00d7]")

PROSE_RE = re.compile(
    r"\b(the|this|that|with|where|which|from|were|was|are|is|of|and|for|by|we|"
    r"respectively|however|therefore|shown|figure|table|eqs?\.?)\b",
    re.IGNORECASE,
)


# ---------------------------------------------------------------- heuristics


def is_math_font(name: str) -> bool:
    return bool(MATH_FONT_RE.search(name or ""))


def line_math_score(text: str, fonts: list[str], n_sym: int) -> float:
    """Score in roughly [0, 6]; >= 2.5 is treated as math-looking."""
    score = 0.0
    if any(is_math_font(f) for f in fonts):
        score += 2.0
    moji = len(MOJI_RE.findall(text)) + len(CTRL_RE.findall(text))
    score += min(3.0, moji / 4.0)
    score += min(2.0, n_sym / 3.0)
    if "=" in text and len(text) < 140:
        score += 0.8
    if len(PROSE_RE.findall(text)) >= 3:
        score -= 1.5
    if len(text) > 150:
        score -= 1.5
    alnum = sum(1 for ch in text if ch.isascii() and ch.isalnum())
    if text and alnum / len(text) > 0.85 and "=" not in text:
        score -= 1.0
    return score


def line_union(boxes) -> tuple[float, float, float, float]:
    return (
        min(b[0] for b in boxes),
        min(b[1] for b in boxes),
        max(b[2] for b in boxes),
        max(b[3] for b in boxes),
    )


def collect_lines(blocks) -> list[dict]:
    lines = []
    for block in blocks:
        if block.get("type") != 0:
            continue
        for ln in block.get("lines", []):
            spans = ln.get("spans", [])
            if not spans:
                continue
            text = "".join(s.get("text", "") for s in spans)
            if not text.strip():
                continue
            fonts = [s.get("font", "") for s in spans]
            size = max((s.get("size", 0) for s in spans), default=0)
            lines.append(
                {
                    "text": text,
                    "bbox": tuple(float(v) for v in ln["bbox"]),
                    "size": float(size),
                    "fonts": fonts,
                    "score": line_math_score(text, fonts, len(MATH_SYM_RE.findall(text))),
                }
            )
    return lines


def page_columns(page, blocks) -> list[tuple[float, float]]:
    """Return column x-ranges.  Two entries when a stable gutter is found.

    A real gutter is a vertical strip that *no* text block crosses, with
    content on both sides.  Printed paragraphs leave small gaps inside a
    column, so the widest free strip is chosen instead of the first one.
    """
    width = page.rect.width
    text_blocks = [b for b in blocks if b.get("type") == 0]
    if len(text_blocks) < 4:
        return [(0.0, width)]
    spans = [
        (b["bbox"][0], b["bbox"][2])
        for b in text_blocks
        if (b["bbox"][2] - b["bbox"][0]) < 0.6 * width
    ]
    lo, hi = width * 0.30, width * 0.70
    runs: list[tuple[float, float]] = []
    x = lo
    step = max(2.0, width / 300.0)
    while x <= hi:
        if not any(s0 < x < s1 for s0, s1 in spans):
            start = x
            while x <= hi and not any(s0 < x < s1 for s0, s1 in spans):
                x += step
            runs.append((start, x - step))
        x += step
    best = None
    for a, b in runs:
        g = (a + b) / 2.0
        n_left = sum(1 for s0, s1 in spans if s1 <= g)
        n_right = sum(1 for s0, s1 in spans if s0 >= g)
        if n_left >= 2 and n_right >= 2:
            score = (min(n_left, n_right), b - a)
            if best is None or score > best[0]:
                best = (score, g)
    if not best:
        return [(0.0, width)]
    gutter = best[1]
    return [(0.0, gutter - 3.0), (gutter + 3.0, width)]


def _gutter_from_profile(dark, width: float, np):
    """Best gutter x (in points) for one horizontal slice, or None."""
    w = len(dark)
    lo, hi = int(0.30 * w), int(0.70 * w)
    if hi - lo < 10:
        return None
    g = lo + int(np.argmin(dark[lo:hi]))
    if dark[g] >= 0.03:
        return None
    left = float(dark[:g].mean()) if g > 0 else 0.0
    right = float(dark[g:].mean()) if g < w else 0.0
    if left < 0.04 or right < 0.04:
        return None
    a = b = g
    while a > lo and dark[a - 1] < 0.03:
        a -= 1
    while b < hi - 1 and dark[b + 1] < 0.03:
        b += 1
    return (a + b) / 2.0 / w * width


def bitmap_columns(page) -> list[tuple[float, float]]:
    """Gutter detection from the rendered page (for scans with no text layer).

    A figure spanning both columns can blank the middle of one horizontal
    slice, so the page is voted on in three bands and the median gutter wins.
    """
    width = page.rect.width
    try:
        import numpy as np
    except Exception:
        return [(0.0, width)]
    try:
        pix = page.get_pixmap(dpi=72, colorspace=pymupdf.csGRAY, alpha=False)
        arr = np.frombuffer(pix.samples, dtype=np.uint8).reshape(pix.height, pix.width)
    except Exception:
        return [(0.0, width)]
    h = arr.shape[0]
    votes = []
    for k in range(3):
        y0 = int(h * (0.08 + 0.30 * k))
        y1 = int(h * (0.08 + 0.30 * (k + 1)))
        if y1 - y0 < 20:
            continue
        dark = (arr[y0:y1] < 190).mean(axis=0)
        g = _gutter_from_profile(dark, width, np)
        if g is not None:
            votes.append(g)
    if len(votes) < 2:
        return [(0.0, width)]
    votes.sort()
    if votes[-1] - votes[0] > 0.04 * width:
        return [(0.0, width)]
    gutter = votes[len(votes) // 2]
    return [(0.0, gutter - 3.0), (gutter + 3.0, width)]


def _can_absorb(bbox, ln: dict) -> bool:
    """True when ``ln`` looks like part of the formula box ``bbox``."""
    bx0, by0, bx1, by1 = bbox
    cx0, cy0, cx1, cy1 = ln["bbox"]
    v_gap = max(cy0 - by1, by0 - cy1, 0.0)
    if v_gap > 7.0:
        return False
    text = ln["text"].strip()
    if not text or len(text) > 220:
        return False
    width = cx1 - cx0
    x_overlap = min(bx1, cx1) - max(bx0, cx0)
    if width >= 45.0 and x_overlap < 0.25 * min(bx1 - bx0, width):
        return False
    alnum = sum(1 for ch in text if ch.isascii() and ch.isalnum())
    symbolic = alnum / len(text) < 0.55
    eq_no = bool(re.fullmatch(r"[\(\[]?\s*\d{1,2}[a-z]?\s*[\)\]\u00de\u00d0]", text))
    return symbolic or eq_no or (ln["score"] >= 1.8 and not PROSE_RE.search(text))


def group_bands(lines: list[dict], columns) -> list[dict]:
    """Merge consecutive math lines inside one column into vertical bands."""
    bands: list[dict] = []
    for ci, (cx0, cx1) in enumerate(columns):
        col_lines = [
            ln
            for ln in lines
            if cx0 - 1 <= (ln["bbox"][0] + ln["bbox"][2]) / 2.0 <= cx1 + 1
        ]
        col_lines.sort(key=lambda d: (d["bbox"][1], d["bbox"][0]))
        current = None
        local_bands: list[dict] = []
        for ln in col_lines:
            if ln["score"] < 2.5:
                continue
            if current is not None:
                gap = ln["bbox"][1] - current["lines"][-1]["bbox"][3]
                tol = max(6.0, 1.8 * max(ln["size"], 1.0))
                if gap <= tol:
                    current["lines"].append(ln)
                    continue
                local_bands.append(current)
            current = {"lines": [ln], "col": ci}
        if current is not None:
            local_bands.append(current)

        # A formula is often split into several text lines (continuation line,
        # equation number, stacked fractions) that score low on their own.
        # Absorb neighbours that are physically adjacent and look symbolic.
        used = {id(l) for b in local_bands for l in b["lines"]}
        for band in local_bands:
            for _ in range(12):
                bbox = line_union([l["bbox"] for l in band["lines"]])
                absorbed = False
                for ln in col_lines:
                    if id(ln) in used:
                        continue
                    if _can_absorb(bbox, ln):
                        band["lines"].append(ln)
                        used.add(id(ln))
                        absorbed = True
                        break
                if not absorbed:
                    break
        local_bands.sort(key=lambda b: (b["lines"][0]["bbox"][1], b["lines"][0]["bbox"][0]))
        bands.extend(local_bands)

    out = []
    for band in bands:
        xs0, ys0, xs1, ys1 = line_union([l["bbox"] for l in band["lines"]])
        out.append(
            {
                "col": band["col"],
                "bbox": (xs0, ys0, xs1, ys1),
                "text": " ".join(l["text"].strip() for l in band["lines"]),
                "n_lines": len(band["lines"]),
                "math_fonts": sorted(
                    {f for l in band["lines"] for f in l["fonts"] if is_math_font(f)}
                )[:4],
            }
        )
    out.sort(key=lambda b: (b["bbox"][1], b["bbox"][0]))
    return out


def split_tall(bbox, max_height: float) -> list[tuple[float, float, float, float]]:
    """Split one tall equation block into overlapping vertical parts."""
    x0, y0, x1, y1 = bbox
    h = y1 - y0
    if h <= max_height:
        return [tuple(bbox)]
    parts = int(math.ceil(h / max_height))
    step = h / parts
    out = []
    for k in range(parts):
        a = y0 + k * step
        b = min(y1, a + step * 1.12)
        out.append((x0, a, x1, b))
    return out


def _is_prose_band(text: str, fonts: list[str]) -> bool:
    """A long letter-heavy line is running prose, even with inline variables.

    Display equations are symbol heavy (operators, brackets, subscripts), so
    their ASCII-letter ratio stays low.  Explanatory sentences that merely
    contain ``p_{N,L} = 0`` are mostly letters and get dropped here.
    """
    tokens = text.split()
    if len(tokens) < 6:
        return False
    alnum = sum(1 for ch in text if ch.isascii() and ch.isalnum())
    return alnum / max(1, len(text)) > 0.5


def page_text_stats(lines) -> dict:
    text = "".join(l["text"] for l in lines)
    return {
        "chars": len(text),
        "moji": len(MOJI_RE.findall(text)),
        "ctrl": len(CTRL_RE.findall(text)),
        "overbrace": len(OVERBRACE_RE.findall(text)),
    }


def classify_page(stats: dict, n_bands: int, fragmented: int, columns) -> str:
    if stats["chars"] < 80:
        return "scanned_no_text"
    if stats["moji"] >= 8 or stats["ctrl"] >= 6:
        return "text_layer_mojibake"
    if stats["overbrace"] >= 1 or fragmented >= 2:
        return "formula_structure_loss"
    if len(columns) == 2 and n_bands:
        return "two_column_math"
    if n_bands:
        return "math_text_layer"
    return "clean_text"


def render_crop(page, rect, dpi: int, path: Path) -> tuple[int, int]:
    """Render ``rect`` to ``path``; cap the pixel size of very tall regions."""
    rect = pymupdf.Rect(rect)
    scale = dpi / 72.0
    max_px = 4200
    while max(rect.width, rect.height) * scale > max_px and dpi > 200:
        dpi -= 50
        scale = dpi / 72.0
    pix = page.get_pixmap(clip=rect, dpi=dpi, alpha=False)
    path.parent.mkdir(parents=True, exist_ok=True)
    pix.save(str(path))
    return pix.width, pix.height


def parse_pages(spec: str, total: int) -> list[int]:
    if not spec:
        return list(range(total))
    pages: list[int] = []
    for part in spec.split(","):
        part = part.strip()
        if not part:
            continue
        if "-" in part:
            a, b = part.split("-", 1)
            pages.extend(range(int(a) - 1, int(b)))
        else:
            pages.append(int(part) - 1)
    return [p for p in pages if 0 <= p < total]


# ---------------------------------------------------------------------- main


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--pdf", required=True)
    ap.add_argument("--out-dir", required=True)
    ap.add_argument("--out-json", default="")
    ap.add_argument("--pages", default="", help="1-based, e.g. 4-9 or 2,5,7")
    ap.add_argument("--max-pages", type=int, default=0)
    ap.add_argument("--dpi", type=int, default=400)
    ap.add_argument("--max-crops", type=int, default=24)
    ap.add_argument("--min-crop-points", type=float, default=10.0)
    ap.add_argument("--max-band-points", type=float, default=420.0,
                    help="tall equation blocks are split into parts of this height")
    ap.add_argument("--scan-crops", action="store_true")
    ap.add_argument("--scan-chunk", type=float, default=420.0)
    args = ap.parse_args()

    pdf = Path(args.pdf)
    out = Path(args.out_dir)
    crops_dir = out / "crops"
    crops_dir.mkdir(parents=True, exist_ok=True)

    doc = pymupdf.open(str(pdf))
    total = len(doc)
    page_ids = parse_pages(args.pages, total)
    if args.max_pages and args.max_pages > 0:
        page_ids = page_ids[: args.max_pages]

    report = {
        "schema": SCHEMA_REPORT,
        "pdf": str(pdf),
        "pages_total": total,
        "pages_scanned": len(page_ids),
        "dpi": args.dpi,
        "verdicts": {},
        "pages": [],
    }
    manifest = []
    counter = 0
    verdict_counts: dict[str, int] = {}

    for pno in page_ids:
        page = doc.load_page(pno)
        blocks = page.get_text("dict").get("blocks", [])
        lines = collect_lines(blocks)
        text_blocks = [b for b in blocks if b.get("type") == 0]
        columns = page_columns(page, blocks)
        if len(columns) == 1 and len(text_blocks) < 4:
            columns = bitmap_columns(page)  # scanned page: look at the pixels
        bands = group_bands(lines, columns)
        stats = page_text_stats(lines)
        fragmented = sum(1 for b in bands if b["n_lines"] >= 5)
        prose_bands = sum(1 for b in bands if _is_prose_band(b["text"], b["math_fonts"]))

        images = [b for b in blocks if b.get("type") == 1]
        formula_images = []
        for b in images:
            r = pymupdf.Rect(b["bbox"])
            # Inline equation bitmaps are one text line tall; larger images are
            # figures.  Page-1 headers usually carry the journal logo.
            if r.height >= 55.0 or r.width >= 0.55 * page.rect.width:
                continue
            if pno == 0 and r.y0 < 0.15 * page.rect.height:
                continue
            formula_images.append(r)

        verdict = classify_page(stats, len(bands), fragmented, columns)
        verdict_counts[verdict] = verdict_counts.get(verdict, 0) + 1

        report["pages"].append(
            {
                "page": pno + 1,
                "chars": stats["chars"],
                "lines": len(lines),
                "gutter": round(columns[0][1], 1) if len(columns) == 2 else None,
                "column_count": len(columns),
                "moji_chars": stats["moji"],
                "ctrl_chars": stats["ctrl"],
                "overbrace_fragments": stats["overbrace"],
                "math_bands": len(bands),
                "fragmented_bands": fragmented,
                "prose_bands": prose_bands,
                "images": len(images),
                "formula_images": len(formula_images),
                "verdict": verdict,
            }
        )

        for band in bands:
            if counter >= args.max_crops:
                break
            if _is_prose_band(band["text"], band["math_fonts"]):
                continue
            x0, y0, x1, y1 = band["bbox"]
            if (y1 - y0) < args.min_crop_points:
                continue
            cx0, cx1 = columns[band["col"]]
            for part in split_tall((x0, y0, x1, y1), args.max_band_points):
                if counter >= args.max_crops:
                    break
                px0 = max(cx0, part[0] - 4.0)
                py0 = max(0.0, part[1] - 4.0)
                px1 = min(cx1, part[2] + 4.0)
                py1 = min(page.rect.height, part[3] + 4.0)
                rect = (px0, py0, px1, py1)
                counter += 1
                name = f"p{pno + 1:02d}_eq{counter:02d}.png"
                px_w, px_h = render_crop(page, rect, args.dpi, crops_dir / name)
                manifest.append(
                    {
                        "id": f"p{pno + 1}_eq{counter}",
                        "page": pno + 1,
                        "bbox": [round(v, 1) for v in rect],
                        "kind": "equation",
                        "file": f"crops/{name}",
                        "pixels": [px_w, px_h],
                        "math_fonts": band["math_fonts"],
                        "n_lines": band["n_lines"],
                        "text_guess": band["text"][:300],
                    }
                )

        for r in formula_images:
            if counter >= args.max_crops:
                break
            counter += 1
            name = f"p{pno + 1:02d}_img{counter:02d}.png"
            px_w, px_h = render_crop(page, tuple(r), args.dpi, crops_dir / name)
            manifest.append(
                {
                    "id": f"p{pno + 1}_img{counter}",
                    "page": pno + 1,
                    "bbox": [round(v, 1) for v in r],
                    "kind": "formula_image",
                    "file": f"crops/{name}",
                    "pixels": [px_w, px_h],
                    "math_fonts": [],
                    "n_lines": 0,
                    "text_guess": "",
                }
            )

        # No text layer at all: chunk the columns so a vision reader can still
        # transcribe the page.  Only pages explicitly requested are rendered.
        if verdict == "scanned_no_text" and args.scan_crops:
            for ci, (cx0, cx1) in enumerate(columns):
                y = 36.0
                limit_y = page.rect.height - 36.0
                while y < limit_y - 40 and counter < args.max_crops:
                    h = min(args.scan_chunk, limit_y - y)
                    rect = (cx0 + 6.0, y, cx1 - 6.0, y + h)
                    counter += 1
                    name = f"p{pno + 1:02d}_col{ci + 1}_{int(y):03d}.png"
                    px_w, px_h = render_crop(page, rect, args.dpi, crops_dir / name)
                    manifest.append(
                        {
                            "id": f"p{pno + 1}_col{ci + 1}_{int(y)}",
                            "page": pno + 1,
                            "bbox": [round(v, 1) for v in rect],
                            "kind": "page_region",
                            "file": f"crops/{name}",
                            "pixels": [px_w, px_h],
                            "math_fonts": [],
                            "n_lines": 0,
                            "text_guess": "",
                        }
                    )
                    y += h + 8.0

    report["verdicts"] = verdict_counts
    report["crops"] = len(manifest)
    report["broken"] = any(
        k in verdict_counts
        for k in ("text_layer_mojibake", "formula_structure_loss", "scanned_no_text")
    )
    (out / "math_report.json").write_text(
        json.dumps(report, ensure_ascii=False, indent=1), encoding="utf-8"
    )
    (out / "math_manifest.json").write_text(
        json.dumps(
            {"schema": SCHEMA_MANIFEST, "pdf": str(pdf), "dpi": args.dpi,
             "crops": manifest},
            ensure_ascii=False,
            indent=1,
        ),
        encoding="utf-8",
    )

    md = [
        f"# Equation crops — {pdf.name}",
        "",
        "Each crop is the rendered source of truth. Transcribe it to LaTeX, then",
        "check the result numerically (limits, dimensions, parameter table).",
        "`text_guess` is the (often corrupted) text layer: use it only to match",
        "the equation number, never as the formula itself. Write `?` for a",
        "symbol you cannot read; do not guess.",
        "",
    ]
    for m in manifest:
        md.append(f"## {m['id']} — page {m['page']}, bbox {m['bbox']} ({m['kind']})")
        md.append("")
        md.append(f"![{m['id']}]({m['file']})")
        md.append("")
        md.append("$$ ? $$")
        md.append("")
        if m["text_guess"]:
            md.append(f"<!-- text_guess: {m['text_guess']} -->")
            md.append("")
    (out / "equations.md").write_text("\n".join(md), encoding="utf-8")

    doc.close()
    payload = {
        "ok": True,
        "schema": SCHEMA_REPORT,
        "crops": len(manifest),
        "verdicts": verdict_counts,
        "broken": report["broken"],
        "report": str(out / "math_report.json"),
        "manifest": str(out / "math_manifest.json"),
    }
    if args.out_json:
        Path(args.out_json).write_text(
            json.dumps(payload, ensure_ascii=False, indent=1), encoding="utf-8"
        )
    print(json.dumps(payload, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    sys.exit(main())
