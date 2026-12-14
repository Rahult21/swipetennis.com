"""Stage a simulator-only app. Never patch the shipping target in place."""
from pathlib import Path
import os
import plistlib
import shutil
import subprocess
import sys
import tempfile

here = Path(__file__).resolve().parent
source = here.parents[1] / "apple"
work = Path(tempfile.mkdtemp(prefix="rig-lab-", dir=os.environ["TMPDIR"]))
for name in ("SwipeTennis", "SwipeTennisUITests", "SwipeTennis.xcodeproj"):
    shutil.copytree(source / name, work / name)
app = work / "SwipeTennis"
info = app / "Info.plist"
settings = plistlib.loads(info.read_bytes())
settings.update(CFBundleDisplayName="Rig Lab", CFBundleVersion="1")
settings.pop("CFBundleURLTypes", None)
info.write_bytes(plistlib.dumps(settings))

# Keep the game's non-entry SwiftUI declarations. The lab has no account,
# match or notification setup and cannot accept production deep links.
entry = app / "SwipeTennisApp.swift"
body = entry.read_text()
entry.write_text((here / "Studio.swift").read_text() + "\n" + body[body.index("struct RootView: View {"):])
with (app / "Game/CourtAvatarFit.swift").open("a") as out:
    out.write("\n" + (here / "Rig.swift").read_text())

loader = app / "Game/AnatomicalAthlete.swift"
body = loader.read_text()
def patch(old, new):
    global body
    if body.count(old) != 1:
        raise RuntimeError("Review changed player loader: " + old)
    body = body.replace(old, new)

# Cache by identity, load geometry by base. Skin, iris, grooming colours,
# wardrobe and stature remain separate from the geometry.
patch("let name = kit.model.meshName", """let name = kit.model.meshName
    let profile = RigProfile.players.first { $0.slot == kit.model }
    let sourceModel = profile?.base ?? kit.model""")
patch('forResource:name,withExtension:"usdz"', 'forResource:sourceModel.meshName,withExtension:"usdz"')
patch("CourtAvatarFit.refine(model,athlete:kit.model)", """CourtAvatarFit.refine(model,athlete:sourceModel)
      if let profile { CourtAvatarFit.rigLab(model,profile:profile) }""")
# For geometry comparisons use identical base materials for a whole row.
kit = app / "Game/AthleteKit.swift"
kit.write_text(kit.read_text().replace("struct AthleteKit {", "struct AthleteKit {\n  var rigNeutral = false", 1))
patch("let base = Self.material(name,kit:kit,personalSkin:personalSkin)", """let palette = kit.rigNeutral ? AthleteKit.tour(sourceModel) : kit
        let base = Self.material(name,kit:palette,personalSkin:personalSkin)""")
patch('Self.texture(kit.model.meshName+"SkinZones.png")','Self.texture(palette.model.meshName+"SkinZones.png")')
patch("Self.apparelMaterial(name,kit:kit,base:base)", "Self.apparelMaterial(name,kit:palette,base:base)")
loader.write_text(body)

# Omit every other body asset, including the six wardrobe donors. Ilan is
# required solely by the unchanged RaulDriver as its motion solver.
for asset in (app / "Players").glob("Court*.usdz"):
    if asset.stem not in {"CourtMan", "CourtWoman", "CourtRaul", "CourtSara", "CourtIlan"}:
        asset.unlink()
generator = work / "generate_project.py"
shutil.copyfile(source / generator.name, generator)
subprocess.run([sys.executable, generator], check=True, stdout=sys.stderr)
print(work)
