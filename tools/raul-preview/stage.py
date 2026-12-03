"""Stage the simulator-only review app in a fresh directory."""
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

here = Path(__file__).resolve().parent
source = here.parents[1] / "apple"
work = Path(tempfile.mkdtemp(prefix="raul-review-"))
for name in ("SwipeTennis", "SwipeTennisUITests", "SwipeTennis.xcodeproj"):
    shutil.copytree(source / name, work / name)
app = work / "SwipeTennis"
shutil.copyfile(here / "Raul.usdz", app / "Players/Raul.usdz")
entry = app / "SwipeTennisApp.swift"
root = "struct RootView: View {"
body = entry.read_text()
entry.write_text((here / "Entry.swift").read_text() + body[body.index(root):])
for name, sections in {
    "AnatomicalAthlete": ["Legs"],
    "ReplayAthlete": ["Bridge"],
    "ReplayCourt": ["View", "Motion"],
}.items():
    with (app / "Game" / (name + ".swift")).open("a") as out:
        for section in sections:
            out.write("\n" + (here / (section + ".swift")).read_text())
generator = work / "generate_project.py"
shutil.copyfile(source / generator.name, generator)
subprocess.run([sys.executable, generator], check=True, stdout=sys.stderr)
print(work)
