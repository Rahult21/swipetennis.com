# Athlete models

The men’s and women’s USDZ files in `SwipeTennis/Players` use the MakeHuman Community base mesh, anatomical targets, rig weights and system assets. The source identifies Data Collection AB, Joel Palmius and Jonas Hauquier among its contributors. MakeHuman releases its bundled graphical assets under CC0 1.0. [Asset license](https://github.com/makehumancommunity/makehuman/blob/a8bc2d54ff0ac92e78ff71431b1023eda42bf482/LICENSE.md) · [System asset pack](https://static.makehumancommunity.org/assets/assetpacks/makehuman_system_assets.html)

The two original young-adult athletes use separate face and body recipes. The women’s and men’s builds blend 70 and 96 percent of their respective muscle targets, with additional shaping of the back, hips, legs and face. A fitted scoop-neck tank and a flared skort form the women’s tour outfit. The men’s outfit pairs a midnight-blue panelled polo with longer graphite shorts. Players with customizable outfits can wear the five tour outfits, racquets and shoes, and can also choose individual kit pieces.

Sara uses an original sculpt and texture atlas inspired by the SwipeTennis app icon. Her court model uses the women’s skeleton, grip, wristbands and skort liner. She plays in a white polo and pleated skort with a selectable racquet.

The roster groom follows each fitted scalp. Tapered strands, curls and flyaways bend with the crown and ponytail joints. Asha has a long tied style, Mara a shorter curled ponytail, and the Icon player a swept-back ponytail. The men wear individual short cuts ranging from Luca’s buzz to Finn’s copper curls.

The playable heads use the fitted skin UVs and original generated complexion studies in `Tools/References/AthleteComplexions.jpg`. The bake transfers local pigment and pore contrast while preserving each player’s skin tone. The defocused outdoor court in the locker portrait is an original generated background.

The converter also uses `short01`, `ponytail01`, `low-poly` eyes, `shoes05`, `male_casualsuit06`, facial cards and masked skin textures. It builds the tank, binding, skort, visor, headband, wristbands and polo trim during conversion. Skin and garments share corrective joints at quarter intervals around the shoulders, elbows, hips and knees. The sleeves use the original clothing mask and a tapered underlap at the cuff. The waistband sits inside the moving shirt, and overlapping skin below the shorts and socks keeps the flexing legs covered. The brow and cheek joints carry facial expressions through live play and replay.

## Tour roster

The two reference reels each feature ten players. For each one, the artists’ brief draws on a recognizable silhouette, hair treatment or athletic build. The heights below are game design values in centimetres. Every player has an original face, name and body mesh. [Men’s reference](https://www.youtube.com/shorts/e2NTJhzq6Lw) · [Women’s reference](https://www.youtube.com/shorts/SXX5Q5w9OHk)

| Woman | Reference | Height | Shape or styling in the game |
| --- | --- | ---: | --- |
| Asha | Martina Hingis | 169 | Compact frame, narrow shoulders and tied hair |
| Mara | Serena Williams | 176 | Strong shoulders and thighs, compact curly ponytail |
| Icon player | Steffi Graf | 175 | Long legs, tapered face and a dark swept ponytail |
| Etta | Evonne Goolagong | 171 | Light shoulders, long legs and a short curly ponytail |
| Zuri | Venus Williams | 183 | Long limbs and a trailing braided ponytail |
| Lina | Monica Seles | 177 | Strong rib cage and a compact tied silhouette |
| Bea | Billie Jean King | 165 | Compact stance, broad jaw and sports glasses |
| Sylvie | Chris Evert | 168 | Narrow silhouette, honey-coloured tied hair |
| Tessa | Martina Navratilova | 173 | Developed shoulders, left racket arm and ash-brown ponytail |
| Faye | Margaret Court | 174 | Long-legged frame, broad upper back and tied auburn waves |

| Man | Reference | Height | Shape or styling in the game |
| --- | --- | ---: | --- |
| Theo | Novak Djokovic | 190 | Lean torso, long legs and dark crop |
| Ilan | Roger Federer | 188 | Balanced shoulders and hips, chestnut side sweep |
| Nico | Rafael Nadal | 187 | Developed left arm and thighs, headband |
| Emil | Björn Borg | 185 | Slim trunk, strong legs and a fair swept crop |
| Anton | Ivan Lendl | 195 | Tall torso, long limbs and angular jaw |
| Luca | Andre Agassi | 185 | Compact legs, strong upper back and a close buzz cut |
| Finn | John McEnroe | 189 | Lean build, left racket arm and copper curls |
| Remy | Jimmy Connors | 182 | Compact lower body, left racket arm and dark cropped hair |
| Tomas | Pete Sampras | 193 | Broad shoulders, long legs and close dark curls |
| Ellis | Rod Laver | 186 | Compact build, developed left forearm and chestnut hair |
| Midnight Blue | Original concept | 188 | Swept chestnut hair, compact jaw and navy crew neck with copper piping |

The women average 173.1 cm and the men 188.0 cm. Each rig has its own leg-to-trunk ratio, rib depth, shoulder and pelvic breadth, and thigh and calf volume. The sculpt moves the clothing and bind joints along with the skin. Stature is measured from the outsole to the scalp in the standing bind pose. A loaded ready stance naturally reads shorter.

Grand Slam entrant data show that players’ builds have varied over time. An anthropometric study of elite juniors measured upper-arm, thigh and calf girths separately. These informed the choice of independent sculpt controls. MRI measurements in professional players found greater volume in several muscles on the racket side. In the game that appears as a modest increase in mid-arm and forearm thickness that tapers to the elbow and wrist. [Nevill and colleagues](https://doi.org/10.1080/17461391.2016.1192690) · [Sánchez-Muñoz and colleagues](https://doi.org/10.1136/bjsm.2007.037119) · [Sanchís-Moysi and colleagues](https://doi.org/10.1111/j.1600-0838.2009.00969.x)

## Rebuilding

Use the MakeHuman asset revision `a8bc2d54ff0ac92e78ff71431b1023eda42bf482`. In a local source directory place `base.obj`, `default.mhskel` and `default_weights.mhw`. From `makehuman/data/targets` in that revision, copy the files listed in `athlete_targets("female")` and `athlete_targets("male")` into the same directory, using their basenames and the `.target` extension. Supply the MakeHuman system asset ZIP as the second argument. The converters use Python, NumPy, Pillow, OpenUSD’s Python bindings, the Apple USD tools, Swift and Core Graphics. [Source tree](https://github.com/makehumancommunity/makehuman/tree/a8bc2d54ff0ac92e78ff71431b1023eda42bf482/makehuman/data)

```sh
python3 apple/Tools/build_athletes.py /path/to/source /path/to/system-assets.zip apple/SwipeTennis/Players
python3 apple/Tools/build_icon_player.py /path/to/source /path/to/system-assets.zip
python3 apple/Tools/build_tour_players.py /path/to/source /path/to/system-assets.zip
fitted=$(mktemp -d)
python3 apple/Tools/fit_tour_athletes.py apple/SwipeTennis/Players "$fitted"
cp "$fitted/MaraKnot.jpg" "$fitted/IconWaves.png" apple/SwipeTennis/Players/
sculpted=$(mktemp -d)
python3 apple/Tools/sculpt_tour_roster.py "$fitted" "$sculpted"
shaped=$(mktemp -d)
python3 apple/Tools/refine_tour_fit.py "$sculpted" "$shaped"
# Finish the sleeveless openings, sleeve caps, supported tops and leg contours.
python3 apple/Tools/fit_sleeveless.py "$shaped" apple/SwipeTennis/Players
python3 apple/Tools/bake_tour_complexions.py "$fitted" apple/SwipeTennis/Players
expression_maps=$(mktemp -d)
python3 apple/Tools/bake_tour_complexions.py apple/SwipeTennis/Players apple/SwipeTennis/Players --expression-output "$expression_maps"
cp "$expression_maps/"*.jpg apple/SwipeTennis/Players/
ink_maps=$(mktemp -d)
python3 apple/Tools/bake_tour_ink.py apple/SwipeTennis/Players "$ink_maps"
cp "$ink_maps/"*.jpg apple/SwipeTennis/Players/
python3 apple/Tools/bake_custom_face_maps.py apple/SwipeTennis/Players
python3 apple/Tools/bake_skin_roughness.py
swift apple/Tools/bake_tour_kit.swift apple/SwipeTennis/Players
python3 apple/Tools/bake_weave_normal.py
swift apple/Tools/bake_tour_shoes.swift apple/SwipeTennis/Players
python3 apple/Tools/build_midnight_blue.py apple/SwipeTennis/Players
python3 apple/generate_project.py
```

The ball, court, camera, real-time retargeting and racket contact use the SwipeTennis engine. The licensed movement recordings and their derivatives have separate credits. [Motion credits](MotionCredits.md)

## Venue light

The three sky and lighting maps use CC0 photographs from Poly Haven. Daylight uses Kloppenheim 03 Pure Sky. Clay and night use separate grades of Kloppenheim 06 Pure Sky. [Daylight panorama](https://polyhaven.com/a/kloppenheim_03_puresky) · [Evening panorama](https://polyhaven.com/a/kloppenheim_06_puresky) · [License](https://polyhaven.com/license)

To rebuild the maps, download the 1K Radiance versions and run the following command from the repository root.

```sh
swift apple/Tools/bake_match_materials.swift kloppenheim_03_puresky_1k.hdr kloppenheim_06_puresky_1k.hdr apple/SwipeTennis/Assets.xcassets
```


## Spectators and first-run film

Sixteen individually dressed spectators use the same CC0 source rigs. The four atlases show them seated, following play, clapping, rising and standing. Each pose has eight horizontal views and three elevations. A section selects its view as the camera moves, while individual seats vary their timing. The tree silhouettes use a repeatable branch-and-leaf generator.

```sh
swiftc -O apple/Tools/bake_grandstand.swift -o /tmp/bake-grandstand
assets=apple/SwipeTennis/Assets.xcassets
players=apple/SwipeTennis/Players
/tmp/bake-grandstand "$players" "$assets/grandstand-spectators.imageset/seated.png"
/tmp/bake-grandstand "$players" "$assets/grandstand-life.imageset/life.png" life
/tmp/bake-grandstand "$players" "$assets/grandstand-rise.imageset/rise.png" rise
/tmp/bake-grandstand "$players" "$assets/grandstand-ovation.imageset/ovation.png" ovation
swift -O apple/Tools/bake_stadium_trees.swift apple/SwipeTennis/Assets.xcassets/venue-trees.imageset/grove.png
```

The four chapters of the first-run film use the native Stroke studio's **Export 0.5× video** action. Export Serve, Run, Forehand and Backhand, then assemble the clips and gesture overlays. Use a new output path and replace the bundled `Media/QuickStart.mp4` after reviewing the result.

```sh
swift apple/Tools/make_quick_start.swift /tmp/QuickStart.mp4 serve.mp4 run.mp4 forehand.mp4 backhand.mp4
```

## Rebuilding the court fits from build 144

Start with clean build 144 assets from commit `0f7e7de`. The fit operations alter bind geometry and should run once. Use Python with NumPy and usd-core from the repository root. The following commands write into a temporary directory for comparison.

```sh
work=$(mktemp -d)
git archive 0f7e7de apple/SwipeTennis/Players | tar -x -C "$work"
old="$work/apple/SwipeTennis/Players"
mkdir "$work/fitted"
python3 apple/Tools/finish_raul.py "$old/CourtRaul.usdz" "$work/fitted/CourtRaul.usdz"
cp -R "$old" "$work/tied"
python3 apple/Tools/tour_hair.py "$old" "$work/tied" IconPlayer Faye Etta Bea
python3 apple/Tools/finish_court_fit.py "$work/tied" "$work/fitted"
```

Build 146 refits Raul’s legs around his ankle, knee and hip pivots. Both legs sample the same strip of fine texture. The leg, sock and neck coordinates in `finish_raul.py` and the `raulPortrait` shader use the original 1536 × 3584 atlas. The collar and the shorter head pivot in `RaulDriver` are fitted together. Run `testCourtAfterSelectingTomasAndRaul` to compare the main Court portraits after selecting each player.

After replacing the player assets, run `python3 apple/Tools/verify_court_rigs.py`. It checks all packages, skeleton transforms, skin weights, finger joints and face indices. Inspect the locker, contact and run previews as well. Raul’s 38-joint skeleton and the joint order in `RaulDriver` must ship together. Sara keeps her own texture atlas, including the hair gathered behind her ears.

The four `Slam*.imageset` stadium backgrounds are original AI-generated illustrations for the invitation and award ceremony. They depict fictional settings inspired by each host city. The player and the award are rendered live in RealityKit. The turned metal cups and the rosewater dish are original interpretations of the championship trophies.

The 23 small `Tour*.imageset` headshots are renders of the shipped athletes. To refresh them on a clean simulator without a custom face, run `testCareerHeadshots` and export its JPEG attachments with `xcresulttool export attachments`. Use the athlete's raw model name without spaces for the asset suffix. Asha maps to Woman and Theo maps to Man. The 216-pixel images keep the picker and draw independent of live 3D renderers. The invitation previews the actual model and kit.
