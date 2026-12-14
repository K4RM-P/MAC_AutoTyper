import os
import random

SAMPLE = open(os.path.join(os.path.dirname(__file__), "..", "samples", "prose.txt"), encoding="utf-8").read()

CODE = '''def fibonacci(n: int) -> list[int]:
    """Return the first n numbers."""
    seq = [0, 1]
    while len(seq) < n:
        seq.append(seq[-1] + seq[-2])
    return seq[:n]

if __name__ == "__main__":
\tprint({"a": 1, 'b': [2, 3]})  # tab-indented line
'''
MIXED = "The Quick BROWN Fox JUMPS over McDonald's LAZY Dog. NASA, FBI and iPhone Are ALL Fine; OK?"
SYMBOLS = "!@#$%^&*()_+{}|:\"<>?~`-=[]\\;',./ 0123456789 a@b.c #hash $5.00 50% (x+y)*z^2 {a|b}"
UNICODE = "café — “quotes” 😀 naïve Привет 你好 日本語 résumé ñandú"
ONE = "a"
NEWLINES = "\n\n\n\n"
EDGE = "  leading and trailing spaces  \n\n"
SMALL = [SAMPLE[:600], CODE, MIXED, SYMBOLS, UNICODE, ONE, NEWLINES, EDGE, "Hello\r\nWorld\rEnd"]


def essay(n=20000) -> str:
    rng = random.Random(7)
    words = SAMPLE.split()
    out, size = [], 0
    while size < n:
        w = rng.choice(words)
        out.append(w)
        size += len(w) + 1
    return " ".join(out)[:n]
