"""Extract plain text from a PDF with PyMuPDF.

Used as a fallback when MATLAB Text Analytics cannot read a PDF (corrupted file,
no text layer, or column/layout edge case). Output is a UTF-8 text file plus a
one-line JSON status on stdout; the MATLAB caller decides what to do with an
empty result.
"""
import argparse
import json
import sys


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--pdf", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--max-pages", type=int, default=0)
    args = ap.parse_args()
    try:
        import fitz  # PyMuPDF
    except Exception as exc:  # pragma: no cover - environment dependent
        print(json.dumps({"ok": False, "error": "pymupdf import failed: %s" % exc}))
        return 0
    try:
        doc = fitz.open(args.pdf)
    except Exception as exc:
        print(json.dumps({"ok": False, "error": "open failed: %s" % exc}))
        return 0
    pages = []
    try:
        total = len(doc)
        limit = total if args.max_pages <= 0 else min(total, args.max_pages)
        for i in range(limit):
            page = doc.load_page(i)
            try:
                pages.append(page.get_text("text"))
            except Exception:
                pages.append("")
    finally:
        try:
            doc.close()
        except Exception:
            pass
    text = "\n".join(pages)
    # Normalize NULs; preserve newlines so section headings survive.
    text = text.replace("\x00", "")
    try:
        with open(args.out, "w", encoding="utf-8", newline="\n") as fh:
            fh.write(text)
    except Exception as exc:
        print(json.dumps({"ok": False, "error": "write failed: %s" % exc}))
        return 0
    print(json.dumps({"ok": True, "chars": len(text), "pages": len(pages),
                      "renderer": "pymupdf"}))
    return 0


if __name__ == "__main__":
    sys.exit(main())
