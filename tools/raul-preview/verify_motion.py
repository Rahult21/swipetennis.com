"""Check the retargeted poses against the reference rig in a simulator report."""
from pathlib import Path
import sys
import math

for filename in sys.argv[1:]:
    lines = Path(filename).read_text().splitlines()
    _, model, _, count = next(line.split() for line in lines if line.startswith("model "))
    samples = [list(map(float, line.split()[1:])) for line in lines if line.startswith("sample ")]
    assert lines[-1] == f"DONE {count}" and len(samples) == int(count)
    assert all(len(row) == 17 and all(map(math.isfinite, row)) for row in samples)
    print(model, len(samples), "paired poses")
    for k, name in enumerate(["serve","forehand","backhand","volley","recovery","forward","lateral"]):
        rows = [row for row in samples if row[1] == k]
        error = max(abs(r[i]-r[i+1]) for r in rows for i in (5,11))
        peak = max(max(r[6],r[12]) for r in rows)
        spread = max(abs(r[7]-r[13]) for r in rows)
        depth = max(abs(r[9]-r[15]) for r in rows)
        print(f"{name:10} peak knee {peak:.1f} deg, max error {error:.2f} deg, ankle gaps X {spread:.2f} m Z {depth:.2f} m")
        assert error < 3 and peak > 35
        if k == 5:
            assert peak > 85 and depth > .60
        if k == 6:
            assert peak > 55 and spread > .65
        if k in (1,2):
            assert any(-36 <= r[2] < 0 and max(r[6],r[12]) > 55 for r in rows)
