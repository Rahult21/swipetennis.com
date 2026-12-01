# Tennis transition capture

The editable motion asset `SwipeTennis/Core/Motion/tennis-transitions.csv` is adapted from **Tennis-MoCap**, maintained by Juan Diego Pulgarin-Giraldo with Sergio Garcia-Vega, Luis Gerardo Melo-Betancourt, Santiago Ramos-Bermudez, Andres Marino Alvarez-Meza and German Castellanos. The original data and this adapted CSV are available under [CC BY-SA 3.0](https://creativecommons.org/licenses/by-sa/3.0/). [Original recordings and credits](https://github.com/jdpulgarin/Tennis-MoCap)

The two source recordings are `lvargas_Derecha_7seg.bvh` and `lvargas_VDerecha.bvh`. SwipeTennis uses excerpts of the forehand plant and recovery, and forehand-volley preparation. The conversion evaluates the BVH joint hierarchy, projects offsets into player-relative coordinates, subtracts the starting pose, converts centimetres to metres and resamples from 100 to 50 Hz. Run `Tools/retarget_tennis.py` with those two recordings and an output CSV path to reproduce it. The game blends the measurements with ball contact and foot placement on its own rig.

Pulgarin-Giraldo et al. (2017), [A Similarity Indicator for Differentiating Kinematic Performance Between Qualified Tennis Players](https://doi.org/10.1007/978-3-319-52277-7_38).

## Stroke capture

The separate editable asset `SwipeTennis/Core/Motion/court-strokes.csv` is also adapted from Tennis-MoCap by the credited research team and distributed under CC BY-SA 3.0. It contains five excerpts sampled at 50 Hz from the pinned recordings below. The contact landmark is an estimated reference frame near peak wrist speed. SwipeTennis aligns it with the ball contact computed by the game. [Original data](https://github.com/jdpulgarin/Tennis-MoCap/tree/9af88bb4df4e78b22127719744fdca993ced2733/data) · [License](https://creativecommons.org/licenses/by-sa/3.0/)

| Stroke | Recording | Landmark at 100 Hz |
| --- | --- | --- |
| Serve | lvargas_Servicio_21seg.bvh | 413 |
| Overhead | lvargas_Remate.bvh | 2386 |
| Backhand | lvargas_Reves.bvh | 910 |
| Forehand | lvargas_Derecha_7seg.bvh | 299 |
| Volley | lvargas_VDerecha.bvh | 1227 |

The conversion projects the tracked joints into player-relative coordinates and derives trunk rotations, elbow bending directions, free-hand motion and rear-foot displacement. Racket orientation is calculated separately. To recreate the CSV, run `python3 apple/Tools/bake_stroke_capture.py /path/to/original/recordings apple/SwipeTennis/Core/Motion/court-strokes.csv`.

## Running stride

The runner’s shoulder rotation, pelvic rotation and height, elbows and hands come from trial 16_55 of the Carnegie Mellon Graphics Lab Motion Capture Database. The database was created with funding from NSF EIA-0196217. [Subject 16 catalog](https://mocap.cs.cmu.edu/search.php?subjectnumber=16) · [Database and usage terms](https://mocap.cs.cmu.edu/)

The editable stride uses 36 samples from a left-foot contact to the next. The converter subtracts each shoulder position from its wrist, normalizes arm length, and removes drift at the cycle boundary. The game turns the cycle into the direction of travel and blends it with the racket carry, braking and shot preparation. Regenerate the asset with `python3 apple/Tools/bake_run_capture.py 16_55.c3d apple/SwipeTennis/Core/Motion/running-stride.csv`.

## Walk to the net

The walking cycle uses subject 7, trial 01 of the Carnegie Mellon Graphics Lab Motion Capture Database, created with funding from NSF EIA-0196217. It uses frames 54–184 (zero-based at 120 Hz) for the pelvis, shoulders, arm directions and heel-to-toe roll. Frames 137–184 supply the swing of the shoe between fixed footprints. The game adapts these measurements to the approach distance, turns, racket hand and each avatar’s limb lengths. Regenerate the samples with `python3 apple/Tools/bake_walk_capture.py 07_01.c3d apple/SwipeTennis/Core/WalkingCapture.swift`. [Subject 7 catalog](https://mocap.cs.cmu.edu/search.php?subjectnumber=7) · [Database and usage terms](https://mocap.cs.cmu.edu/)

## Full-stretch diving return

Wimbledon’s diving compilation shows the player driving off an outside foot, reaching with the racket before the free hand braces, trailing the feet and gathering a knee to get up. The sequence around 4:33 shows these phases from court level. The game authors the motion against the incoming ball’s actual flight, from approach through recovery. The outgoing shot starts at the interception point. The two-link limb solves preserve the fitted bone lengths through the slide. [Wimbledon’s diving shots](https://www.youtube.com/watch?v=OmGZaWmExXc&t=273s)

The clay-court braking study found greater sliding distances on the lower-friction conditions it tested. SwipeTennis uses a shorter slide on hard court and a longer one on clay, with grass between them. The three slide times are animation choices. [Court-surface friction study](https://pubmed.ncbi.nlm.nih.gov/27692798/)
