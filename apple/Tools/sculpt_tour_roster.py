"""Sculpt the tour roster from six freshly fitted MakeHuman USDZs.

Usage: python sculpt_tour_roster.py TEMPLATE_DIR PLAYER_DIR
Requires numpy and usd-core. The source and output directories must differ.
The skinned geometry is baked offline so iOS 17 and newer use the same rigs.
"""
import argparse
from pathlib import Path
from tempfile import TemporaryDirectory
from zipfile import ZipFile

import numpy as np
from tour_hair import author, refresh_hair
from pxr import Gf, Sdf, Usd, UsdGeom, UsdSkel, UsdUtils, Vt

# Template, leg share (metres), shoulder breadth, pelvic breadth, rib depth,
# upper-arm and thigh girth, jaw breadth, cheek prominence, hair length.
# Breadths and girths below are fractional deviations from the fitted mesh.
PROFILES = {
    "Woman":     ("Woman",     -.012,-.045,-.030,-.032,-.025, .018,-.055, .16,-.10),
    "Mara":      ("Mara",      -.016, .100, .052, .095, .145, .130, .060, .18,-.08),
    "IconPlayer":("IconPlayer", .015, .015,-.030, .018, .024, .078,-.025, .10, .06),
    "Etta":      ("IconPlayer", .020,-.060,-.032,-.015,-.040, .004, .055,-.08,-.22),
    "Zuri":      ("Woman",      .030, .055,-.032,-.016, .042, .036,-.045, .19, .23),
    "Lina":      ("Mara",      -.010, .075, .043, .058, .077, .062, .023,-.16, .12),
    "Bea":       ("IconPlayer",-.026, .061, .027, .048, .080, .091, .062, .03,-.27),
    "Sylvie":    ("Woman",     -.006,-.047,-.048,-.046,-.036,-.012,-.027,-.19, .04),
    "Tessa":     ("Mara",       .011, .087,-.013, .067, .108, .094,-.030, .04, .17),
    "Faye":      ("IconPlayer", .020, .051, .010, .038, .065, .060, .028, .20, .16),
    "Man":       ("Man",        .026,-.025,-.043,-.050,-.028, .024, .040, .10,-.10),
    "Ilan":      ("Ilan",       .008, .034,-.020, .013, .034, .039,-.033, .06, .12),
    "Nico":      ("Nico",      -.008, .100,-.010, .076, .148, .134, .056,-.05,-.13),
    "Emil":      ("Ilan",       .019,-.038,-.044,-.026,-.016, .076, .034, .19, .34),
    "Anton":     ("Man",        .025, .054, .018, .069, .052, .073, .062,-.12,-.27),
    "Luca":      ("Man",       -.023, .086, .030, .083, .123, .104,-.012, .08,-.63),
    "Finn":      ("Nico",       .032,-.060,-.047,-.038,-.050,-.017,-.053, .16, .23),
    "Remy":      ("Ilan",      -.024, .028, .025, .050, .058, .100, .072,-.13,-.14),
    "Tomas":     ("Nico",       .018, .066, .003, .052, .069, .055,-.037,-.06,-.07),
    "Ellis":     ("Man",       -.018, .045,-.006, .030, .114, .065, .021, .20, .18),
}
# Deviations in millimetres from each hair rig's neutral adult face. Values
# describe the width of each half-feature, not the total facial width.
# Eye spacing, lid height, brow slope, zygomatic width, nasal wings, tip
# projection, mouth width, chin length, chin projection, and jaw angle.
FEATURES = {
    "Woman":     ( 1, 1, 1,-2,-1, 1, 1,-4, 1,-2),
    "Mara":      ( 4, 1,-2, 4, 3, 0, 3, 2,-1, 4),
    "IconPlayer":(-1, 0, 2, 1,-1, 2, 1, 1, 1, 0),
    "Etta":      ( 3, 1, 1, 4, 2,-2, 2,-3, 0, 1),
    "Zuri":      ( 2, 2, 2, 0, 3,-1, 3, 4, 1,-2),
    "Lina":      (-2,-1,-2, 2, 1, 3,-2, 0, 2, 3),
    "Bea":       ( 0, 1,-1, 2, 2,-2, 3,-5, 2, 5),
    "Sylvie":    (-2, 0, 2,-3,-3, 1,-2,-2,-1,-3),
    "Tessa":     ( 2,-1,-2, 3,-1, 4,-1, 4, 3, 1),
    "Faye":      ( 0,-1, 1, 3, 0, 0, 2, 2, 2, 3),
    "Man":       (-1,-1,-2,-2,-1, 2, 0, 4, 2, 1),
    "Ilan":      ( 1, 0,-1, 1, 2, 4, 2, 1,-1,-2),
    "Nico":      ( 2,-1,-2, 4, 2, 2, 3, 2, 3, 4),
    "Emil":      ( 2, 2, 1, 4,-2, 1,-1, 3, 2,-2),
    "Anton":     (-2,-1,-3, 1,-1, 5,-2, 5, 4, 4),
    "Luca":      ( 3, 1, 1, 4, 3,-2, 4,-4, 0, 3),
    "Finn":      ( 0, 1, 3, 0,-2,-1, 1,-2,-1,-3),
    "Remy":      (-2, 0,-1, 2, 1,-2, 3,-4, 4, 5),
    "Tomas":     ( 1,-2,-2,-3, 3, 5,-1, 3, 2,-1),
    "Ellis":     ( 2, 1, 2, 2, 0,-1, 2,-2, 0, 2),
}
# Fitted waist expansion, chosen from the chest and hip breadth of the
# individual athlete. The same envelope fits either top, the skin and skirt.
WAIST_GAIN = {
    "Woman":.27, "Mara":.38, "IconPlayer":.31, "Etta":.26, "Zuri":.35,
    "Lina":.36, "Bea":.34, "Sylvie":.25, "Tessa":.36, "Faye":.34,
}

# Extra forward depth in metres at the fullest part of the supported top.
TOP_PROJECTION = {
    "Woman":.005, "Mara":.014, "IconPlayer":.011, "Etta":.007, "Zuri":.010,
    "Lina":.012, "Bea":.016, "Sylvie":.004, "Tessa":.009, "Faye":.013,
}
FITTED_TOP = {"Tank", "TankBinding", "TankSkin"}
SLEEVED_TOP = {"Shirt", "CrewSkin", "SidePanel", "Placket", "PoloButtons", "Collar", "CollarEdge"}

# Local overrides for the cheek and jaw fit. Keep the fitted coefficients
# above for the hair, eyewear, sockets and the rest of the rig. Columns
# are jaw breadth, cheek fullness, malar width, jaw angle, chin length,
# chin projection, alar width and tip projection (last six in millimetres).
FACE_CONTOUR = {
    "Mara":       (-0.038, 0.090, 0,-1, 2,-1, 3, 0),
    "IconPlayer": (-0.035, 0.100,-1,-1, 1, 1,-1, 2),
    "Etta":       (-0.061, 0.030,-1,-2,-3, 0, 2,-2),
    "Lina":       (-0.021, 0.130, 0,-2, 0, 2, 1, 3),
    "Bea":        (-0.029, 0.130, 0, 0,-5, 2, 2,-2),
    "Sylvie":     (-0.015, 0.080, 0,-1,-2,-1,-3, 1),
    "Tessa":      (-0.025, 0.030,-1, 0, 4, 3,-1, 4),
    "Faye":       (-0.047, 0.100, 0,-1, 2, 2, 0, 0),
    "Ilan":       ( 0.027, 0.040,-1, 0, 4, 0, 0, 1),
    "Nico":       ( 0.018, 0.110, 2, 2, 3, 2, 1, 0),
    "Emil":       ( 0.002, 0.090,-2,-1, 1, 1,-1,-1),
    "Anton":      ( 0.022, 0.080, 1,-1, 2, 1, 1, 0),
    "Luca":       (-0.018, 0.100, 2, 0, 0, 1, 1, 1),
    "Remy":       ( 0.032, 0.000, 0, 2,-1, 2, 1,-1),
}

# Rebalance the original lower-face sculpt around the fitted cheek planes.
# The remaining share preserves distinctions between the source heads.
MIDFACE_BLEND = {"Mara":.88, "Lina":.79, "Tessa":.84, "IconPlayer":.55,
                 "Etta":.63, "Bea":.70, "Faye":.60,
                 "Ilan":.85, "Nico":.84, "Emil":.87, "Remy":.78}

# Nasal dorsum, tip projection, alar half-width, and tip height (mm).
# These broad fields keep the sidewalls continuous into the midface.
NOSE_FORM = {"Ilan":(-1.0,-1.5,-0.6,0.4), "Nico":(1.3,1.1,0.8,-0.6),
             "Emil":(-1.6,-1.0,0.4,0.1), "Anton":(-0.5,-1.3,0.3,0.7),
             "Luca":(0.8,0.2,-0.5,-0.6), "Remy":(-0.7,-1.2,-0.5,0.5)}

# Length adjustment to shoulder–elbow and elbow–wrist segments. The three
# imported women's builds have proportionally shorter arms in the bind pose.
# The long-reach and compact players retain distinct fingertip spans.
REACH = {
    "Woman":.065, "Mara":.054, "IconPlayer":.095, "Etta":.115, "Zuri":.165,
    "Lina":.052, "Bea":.032, "Sylvie":.080, "Tessa":.085, "Faye":.106,
    "Man":.022, "Ilan":.008, "Nico":-.012, "Emil":.008, "Anton":.020,
    "Luca":-.031, "Finn":.028, "Remy":-.028, "Tomas":.018, "Ellis":-.012,
}
LEFT = {"Mara","Nico","Tessa","Finn","Remy","Ellis"}


def smooth(a, b, v):
    t = np.clip((v-a)/(b-a), 0, 1)
    return t*t*(3-2*t)


class Sculpt:
    def __init__(self, name, anchors, sole, scalp):
        self.name, self.anchors = name, anchors
        self.sole, self.scalp = sole, scalp
        self.profile = PROFILES[name]

    def __call__(self, points, surface="", torso_weight=0):
        source = np.asarray(points, dtype=float)
        out = source.copy()
        x, y, z = source.T
        _, leg, shoulder, hips, depth, arm, thigh, jaw, cheek, hair = self.profile
        a = self.anchors
        belt, socket, neck = a["thighR"][1], a["upperArmR"][1], a["neck"][1]
        # Shift the hip landmark without changing standing stature. Move the
        # entire chain and the shorts with it, including the clothing seams.
        out[:,1] += leg*(smooth(self.sole,belt,y)-smooth(belt,neck,y))
        pelvis = np.exp(-((y-belt)/.125)**2)
        ribs = np.exp(-((y-socket+.045)/.125)**2)
        out[:,0] += x*(hips*pelvis+shoulder*ribs)*(1-smooth(.19,.31,abs(x)))
        out[:,0] += np.sign(x)*shoulder*a["upperArmR"][0]*smooth(.15,.28,abs(x))*smooth(belt-.02,belt+.09,y)
        out[:,2] += (z-a["waist"][2])*depth*ribs*(1-smooth(.15,.27,abs(x)))
        if self.name in WAIST_GAIN:
            # Centre the correction on the old fit_body midriff. The gradual
            # pelvic taper supports the waistband without widening the thighs.
            waist = 1-smooth(0,.17,abs(y-1.080))
            gain = WAIST_GAIN[self.name]*waist*torso_weight*(1-smooth(.17,.25,abs(x)))
            out[:,0] *= 1+gain
            out[:,2] += (out[:,2]-.012)*gain
            if surface in FITTED_TOP or surface in SLEEVED_TOP:
                # In front of the rib cage the knit bridges the sternum and
                # rounds into both armholes. Blend out below the support band.
                height = y - (socket-.095)
                band = smooth(-.089,-.046,height)*(1-smooth(.046,.099,height))
                front = (1-smooth(.128,.165,abs(x)))*(1-smooth(-.065,-.025,z))
                ease = .008 if surface in SLEEVED_TOP else 0
                height = np.clip(height,-.089,.099)
                depth_at_center = .118 + .10*height + TOP_PROJECTION[self.name]*np.exp(-(height/.074)**2)
                # Fit the front and sides along the same rounded section. A
                # front-only depth adjustment can leave a ridge in profile.
                half_width = .131 + .22*height + ease
                half_depth = depth_at_center + ease - .023
                radius = ((abs(x)/half_width)**2.35 + (abs(z+.023)/half_depth)**2.35)**(1/2.35)
                stretch = .91*band*front*torso_weight*(1/np.maximum(radius,.5)-1)
                out[:,0] += stretch*x
                out[:,2] += stretch*(z+.023)
        # Expand perpendicular to the bone, tapering to zero at both sockets.
        # The racket arm gets a little extra muscle without lengthening it.
        for side in ("L","R"):
            dominant = (side=="L") == (self.name in LEFT)
            shoulder_at, elbow, wrist = (a[key+side] for key in ("upperArm","forearm","hand"))
            humerus, forearm = elbow-shoulder_at, wrist-elbow
            upper_t = np.clip(((source-shoulder_at)@humerus)/(humerus@humerus),0,1)
            fore_t = np.clip(((source-elbow)@forearm)/(forearm@forearm),0,2.05)
            upper_gap = np.linalg.norm(source-shoulder_at-upper_t[:,None]*humerus,axis=1)
            lower_gap = np.linalg.norm(source-elbow-fore_t[:,None]*forearm,axis=1)
            arm_mask = 1-smooth(.112,.165,np.minimum(upper_gap,lower_gap))
            elongation = upper_t[:,None]*humerus+np.minimum(1,fore_t)[:,None]*forearm
            out += (arm_mask*REACH[self.name])[:,None]*elongation
            if self.profile[0] in ("Man","Ilan","Nico"):
                # Keep wrist, knuckles, finger chains and their skin together.
                palm_mask = smooth(.92,1.08,fore_t)*arm_mask
                out -= .086*palm_mask[:,None]*(source-wrist)
            for first,last,radius,girth in [
                    ("upperArm","forearm",.095,arm+(.045 if dominant else 0)),
                    ("forearm","hand",.080,arm*.58+(.052 if dominant else 0)),
                    ("thigh","shin",.141,thigh), ("shin","foot",.095,thigh*.62)]:
                start, end = a[first+side], a[last+side]
                axis = end-start
                fraction = np.clip(((source-start)@axis)/(axis@axis),0,1)
                radial = source-start-fraction[:,None]*axis
                distance = np.linalg.norm(radial,axis=1)
                weight = girth*np.sin(np.pi*fraction)**2*(1-smooth(radius,radius*1.35,distance))
                out += radial*weight[:,None]
        if self.name in WAIST_GAIN:
            # Measure from the previously fitted surface, so the same 20%
            # reduction applies to every build. Keep the rib cage and seat.
            waist_fit = (1-smooth(.025,.125,abs(y-1.080)))*torso_weight
            out[:,0] *= 1-.20*waist_fit
            out[:,2] += .20*waist_fit*(a["waist"][2]-out[:,2])
            if surface in {"Skin","Shorts","Liner","Sock"}:
                # Trim girth about each leg's own centreline, keeping joint
                # height, stance, knees and shoe attachments in place.
                hip,knee,ankle = (a[j+"R"] for j in ("thigh","shin","foot"))
                axis_x = np.interp(y,[ankle[1],knee[1],hip[1]],[ankle[0],knee[0],hip[0]])
                axis_z = np.interp(y,[ankle[1],knee[1],hip[1]],[ankle[2],knee[2],hip[2]])
                fit = .20*smooth(ankle[1]+.008,ankle[1]+.085,y)*(1-smooth(hip[1]-.059,hip[1]+.045,y))
                fit *= 1-smooth(.13,.18,abs(abs(x)-axis_x))
                # Join the two short legs continuously across the crotch.
                join_width = .009+.039*smooth(hip[1]-.15,hip[1]-.04,y)
                center = np.sign(x)*axis_x*smooth(0,join_width,abs(x))
                out[:,0] += fit*(center-out[:,0])
                out[:,2] += fit*(axis_z-out[:,2])
        # Apply the same face field to the eye, lid and teeth anchors and all
        # facial cards. Cheekbones, jaw angle and nasal bridge vary separately.
        eye = a["eyeR"][1]
        front = 1-smooth(a["head"][2]-.037,a["head"][2]+.025,z)
        chin = np.exp(-((y-(eye-.080))/.044)**2)*front
        cheeks = np.exp(-((y-(eye-.035))/.026)**2)*smooth(.018,.047,abs(x))*front
        nose = np.exp(-(x/.021)**2-((y-eye+.030)/.043)**2)*front
        face_surfaces = {"Skin","CrewSkin","TankSkin","Eyes","Teeth","Brows","Lashes","SportsFrames"}
        face_joint = surface.startswith(("eye","lid","brow","cheek","lipCorner")) or surface in {"jaw","upperLip"}
        spacing, lid, brow, cheek_width, wings, tip, mouth, length, chin_tip, angle = np.array(FEATURES[self.name])*.001
        if self.name in FACE_CONTOUR and (surface in {"Skin","CrewSkin","TankSkin","Teeth"} or face_joint):
            # Leave the eyelids and globes fitted together as the cheeks move.
            orbit = np.exp(-((abs(x)-abs(a["eyeR"][0]))/.024)**4-((y-eye)/.017)**4)
            blend = smooth(eye-.150,eye-.115,y)*(1-smooth(eye-.018,eye+.003,y))*(1-orbit)
            previous = (jaw,cheek,cheek_width,angle,length,chin_tip,wings,tip)
            target = np.array(FACE_CONTOUR[self.name])*[1,1,.001,.001,.001,.001,.001,.001]
            jaw,cheek,cheek_width,angle,length,chin_tip,wings,tip = (
                old+(new-old)*blend for old,new in zip(previous,target))
        out[:,0] += x*(jaw*chin+.10*cheek*cheeks)
        out[:,2] -= .012*cheek*cheeks+.012*jaw*chin+.008*cheek*nose
        side = np.tanh(x/.012)
        def region(ax, ay, width, height):
            return np.exp(-((abs(x)-ax)/width)**2-((y-ay)/height)**2)*front
        orbit = region(a["eyeR"][0],eye,.027,.020)
        brow_zone = region(a["browR"][0],a["browR"][1],.034,.020)
        midface = region(a["cheekR"][0],a["cheekR"][1],.030,.031)
        ala = region(.014,eye-.039,.011,.016)
        lips = region(.017,a["upperLip"][1],.026,.019)
        mandible = region(.047,eye-.087,.036,.036)
        lower_chin = region(0,eye-.106,.037,.030)
        out[:,0] += side*(spacing*orbit+.57*cheek_width*midface+.68*wings*ala+.70*mouth*lips+angle*mandible)
        out[:,1] += lid*orbit+.68*brow*(abs(x)-a["browR"][0])/.026*brow_zone-length*lower_chin
        out[:,2] -= .62*tip*nose+chin_tip*lower_chin+.26*cheek_width*midface
        # Sculpt in metres around the orbital and lip landmarks. Use the same
        # continuous displacement for the skin, eyelids, teeth and facial rig.
        # The hairline, ears and back of the skull retain their fitted shape.
        if surface in face_surfaces or face_joint:
            female = self.profile[0] in ("Woman","Mara","IconPlayer")
            cheekbone = region(.061, eye-.023, .040, .045)
            jawline = region(.056, eye-.073, .034, .036)
            # The upperLip joint pivots at the philtrum. Locate the visible
            # vermilion seam on the fitted skin rather than at that pivot.
            seam = eye - (.062 if female else .072)
            lip_center = region(0, seam, .032, .022)
            commissure = region(.023, seam, .010, .014)
            bridge = region(0, eye-.015, .013, .032)
            out[:,0] -= side*((.0058 if female else .0024)*cheekbone
                              + (.0063 if female else .0018)*jawline)
            # Ease the cheekbone into the lower cheek. The original narrow
            # jaw and separately raised zygoma otherwise leave a sharp hollow
            # when the face turns into profile.
            buccal = region(.052,eye-.054,.029,.030)
            out[:,0] += side*.0025*buccal
            out[:,2] -= .0028*buccal
            out[:,1] += .0010*cheekbone
            out[:,2] -= .0018*bridge + (.0020 if female else .0032)*lower_chin
            # Flatten lip roll and keep a continuous transition into the
            # chin and philtrum. A broad field keeps both corners relaxed.
            out[:,1] -= (y-seam)*(.34 if female else .53)*lip_center
            out[:,2] += (.0048 if female else .0054)*lip_center
            out[:,0] += side*.0018*commissure
            out[:,1] += (.00145 if female else .0008)*commissure
            if female:
                # Two soft peaks flank the philtrum. Carry skin and facial
                # anchors through the same field as the mouth opens or smiles.
                bow = region(.0055,seam+.0055,.0045,.0050)
                out[:,1] += .00055*bow
                out[:,2] -= .0007*bow
            orbit_lid = region(abs(a["eyeR"][0]), eye, .025, .021)
            out[:,1] += (y-eye)*.11*orbit_lid
            if female and surface not in ("Eyes","SportsFrames") and not surface.startswith("eye"):
                # Lower the steep outer corner, lift the tear duct and let the
                # upper lid crest just inside the iris. The globe stays round.
                across = abs(x)-abs(a["eyeR"][0])
                opening = region(abs(a["eyeR"][0]),eye,.024,.014)
                slope = .066 if self.profile[0] == "Mara" else .126
                out[:,1] += (-slope*across+.0011*np.exp(-((across+.003)/.008)**2))*opening
                # Brows start fuller and nearly level at the nose, arch in the
                # outer third, then taper down toward the temple.
                brow_line = eye+np.interp(across,[-.018,-.012,-.003,.009,.018,.025],
                                         [.007,.009,.012,.0154,.0145,.0115])
                brow_band = np.exp(-((y-brow_line)/.0055)**2)*front
                brow_band *= smooth(-.025,-.016,across)*(1-smooth(.022,.030,across))
                out[:,1] += brow_band*(.0023*(1-smooth(-.013,.004,across))-.0023*smooth(.009,.024,across))
                if surface == "Brows":
                    out[:,1] += (y-brow_line)*.38*(1-.45*smooth(.009,.025,across))
                if surface == "Lashes":
                    # Fan the upper tips out beyond the lash roots. The low
                    # row remains short and follows the lower lid through blinks.
                    tips = smooth(.0038,.010,y-eye)*smooth(-.014,.002,across)
                    out[:,1] += .0012*tips
                    out[:,0] += side*.0015*tips
            if not female and surface in ("Skin","Lashes"):
                # Follow the shallow arc under the iris into the upper cheek.
                # Keep the wet rim fitted to the globe; soften the crest below
                # it and fill the adjacent trough instead of hollowing the eye.
                across = abs(x)-abs(a["eyeR"][0])
                rim = eye-.006+.0025*np.minimum(1,(across/.015)**2)
                below = rim-y
                width = np.exp(-(across/.017)**4)*front
                crest = np.exp(-((below-.003)/.004)**2)*smooth(0,.0025,below)
                trough = np.exp(-((below-.011)/.006)**2)
                relief = {"Man":.87,"Ilan":.62,"Nico":1.0}[self.profile[0]]
                out[:,2] += relief*width*(.0012*crest-.00135*trough)*smooth(-.001,.003,below)
                out[:,1] += .00055*width*np.exp(-(below/.007)**2)
            if surface == "Eyes":
                out[:,2] += .00065
            if self.name == "IconPlayer":
                # The portrait has a soft lower cheek, short chin and a
                # gently lifted outer canthus. Carry the lids, lashes and
                # their pivots through the same field as the eye surface.
                across = abs(x)-abs(a["eyeR"][0])
                socket_fit = region(abs(a["eyeR"][0]),eye,.025,.017)
                out[:,0] += side*.055*across*socket_fit
                out[:,1] += (.095*across+.065*(y-eye))*socket_fit
                out[:,1] += .0027*lower_chin
                out[:,2] -= .0018*midface
            # A gentle taper from bridge to tip, respecting the player's
            # individual alar width and the fold at the base of each nostril.
            sidewall = region(.009,eye-(.031 if female else .037),.008,.013)
            out[:,0] -= side*.0012*sidewall
            out[:,2] += .0009*region(0,eye-(.036 if female else .041),.010,.009)
            if self.name in NOSE_FORM and surface in {"Skin","TankSkin","CrewSkin"}:
                dorsum, tip_depth, wing_width, tip_lift = np.array(NOSE_FORM[self.name])*.001
                ridge = region(0,eye-.024,.012,.029)
                lobule = region(0,eye-.043,.012,.012)
                wings = region(.014,eye-.045,.009,.012)
                out[:,2] -= dorsum*ridge+tip_depth*lobule
                out[:,0] += side*wing_width*wings
                out[:,1] += tip_lift*(lobule+.36*wings)
        if surface in ("Hair","HairTie","Knot","Waves") or surface.startswith("lock") or surface.startswith("tail"):
            back = smooth(a["head"][2]+.012,a["head"][2]+.080,z)
            below = np.maximum(0,eye+.045-y)
            out[:,1] -= below*hair*back
            crest = smooth(eye+.012,self.scalp,y)
            out[:,1] += hair*.043*crest
            out[:,0] += hair*.032*crest
            # Shoulder-length layers and the tails of the tied styles carry
            # their own weight. Keep the roots fixed while changing the outline.
            sweep = {"Emil":.030,"Sylvie":.022,"Faye":-.025,"Zuri":-.037,"Finn":.012}.get(self.name,0)
            out[:,0] += sweep*back*smooth(.015,.125,below)
            if self.name in ("Emil","Finn"):
                fringe = smooth(.019,.063,abs(x))*smooth(eye-.07,eye+.035,y)
                out[:,1] -= (.044 if self.name=="Emil" else .019)*fringe
                out[:,2] += (.030 if self.name=="Emil" else .012)*back
            if self.name == "IconPlayer" and surface in {"Hair","Waves"}:
                layers = smooth(.035,.077,abs(x))*smooth(-.025,.095,eye-y)
                wave = np.sin((eye-y)*50 + z*14)
                out[:,0] += np.sign(x)*layers*(.005+.010*wave)
                out[:,2] += .008*layers*np.cos((eye-y)*50+z*14)
                # Lift the part and break up the edge of the side-swept
                # fringe on the fitted bob itself, following its moving locks.
                fringe = (1-smooth(.028,.072,abs(y-eye-.039)))*front
                fringe *= 1-smooth(.065,.094,abs(x))
                out[:,1] += fringe*(.006*np.sin(x*89+.45)-.003*np.cos(x*155))
                out[:,2] -= fringe*(.003+.0025*np.sin(x*97))
        # Runtime sets physical stature. All rig assets have the same neutral
        # scalp-to-outsole reference length, without including hair or a visor.
        out[:,1] -= self.sole
        return out*(1.80/(self.scalp-self.sole))


def join_neck_normals(stage, eye):
    """Match normals where the fitted head meets both selectable necklines."""
    entries = {}
    fields = {}
    for name in ("Skin","TankSkin","CrewSkin"):
        mesh = UsdGeom.Mesh.Get(stage,"/Athlete/"+name)
        points = np.asarray(mesh.GetPointsAttr().Get())
        normals = np.array(mesh.GetNormalsAttr().Get())
        fields[name] = mesh,normals
        neck = (points[:,1]>eye-.156)&(points[:,1]<eye-.063)&(abs(points[:,0])<.112)
        for i in np.flatnonzero(neck):
            entries.setdefault(tuple(np.round(points[i],5)),{}).setdefault(name,[]).append(i)
    for parts in entries.values():
        if "Skin" not in parts or len(parts)<2: continue
        # Crew and tank duplicate the same skin on the torso side of the
        # cut. Give that side the same contribution as the head.
        head = fields["Skin"][1][parts["Skin"]].mean(0)
        torso = np.mean([fields[name][1][ids].mean(0) for name,ids in parts.items() if name!="Skin"],axis=0)
        common = head+torso
        common /= max(1e-10,np.linalg.norm(common))
        for name,ids in parts.items(): fields[name][1][ids] = common
    for mesh,normals in fields.values():
        mesh.GetNormalsAttr().Set(Vt.Vec3fArray.FromNumpy(normals.astype('f')))


def join_womens_jaw(stage, eye):
    """Render face and neck as one continuous skin surface in either neckline."""
    def attributes(mesh):
        binding = UsdSkel.BindingAPI(mesh)
        return (mesh.GetPointsAttr(), mesh.GetNormalsAttr(), UsdGeom.PrimvarsAPI(mesh).GetPrimvar("st"),
                binding.GetJointIndicesPrimvar(), binding.GetJointWeightsPrimvar())

    def read(mesh):
        faces = np.asarray(mesh.GetFaceVertexIndicesAttr().Get()).reshape(-1,3)
        data = [np.asarray(field.Get()).reshape(-1,width)
                for field,width in zip(attributes(mesh),(3,3,2,4,4))]
        return data,faces

    def write(mesh, data, faces):
        used, local = np.unique(faces,return_inverse=True)
        types = (Vt.Vec3fArray,Vt.Vec3fArray,Vt.Vec2fArray,Vt.IntArray,Vt.FloatArray)
        for field,values,kind in zip(attributes(mesh),data,types):
            v = values[used]
            if kind in (Vt.IntArray,Vt.FloatArray): v = v.ravel()
            field.Set(kind.FromNumpy(np.ascontiguousarray(v)))
        mesh.GetFaceVertexIndicesAttr().Set(Vt.IntArray.FromNumpy(local.ravel().astype('i')))
        mesh.GetFaceVertexCountsAttr().Set(Vt.IntArray.FromNumpy(np.full(len(faces),3,dtype='i')))
        points = data[0][used]
        mesh.GetExtentAttr().Set([Gf.Vec3f(*points.min(0).tolist()),Gf.Vec3f(*points.max(0).tolist())])

    skin = UsdGeom.Mesh.Get(stage,"/Athlete/Skin")
    source,faces = read(skin)
    # In bind pose the head is disconnected from the legs and hands in
    # this mesh. Its original lower border is high on the jaw.
    head = source[0][faces,1].min(axis=1) > eye-.15
    for part in ("TankSkin","CrewSkin"):
        neck = UsdGeom.Mesh.Get(stage,"/Athlete/"+part)
        data,neck_faces = read(neck)
        offset = len(data[0])
        combined = [np.concatenate((body,face)) for body,face in zip(data,source)]
        surface = np.concatenate((neck_faces,faces[head]+offset))
        # Weld the old cut, retaining split vertices at actual UV and
        # weight seams. Both sides already have a common smoothed normal.
        vertex = np.column_stack(combined)
        _, first, remap = np.unique(vertex,axis=0,return_index=True,return_inverse=True)
        write(neck,[values[first] for values in combined],remap[surface])
    write(skin,source,faces[~head])


def balance_midface(stage, neutral, eye, head_z, strength, cheeks_only):
    """Blend corresponding fitted surfaces around the cheeks, jaw and nose."""
    for part in ("Skin","TankSkin","CrewSkin","Teeth"):
        mesh = UsdGeom.Mesh.Get(stage,"/Athlete/"+part)
        ref = UsdGeom.Mesh.Get(neutral,"/Athlete/"+part)
        points = np.array(mesh.GetPointsAttr().Get())
        target = np.asarray(ref.GetPointsAttr().Get())
        normals = np.array(mesh.GetNormalsAttr().Get())
        target_normals = np.asarray(ref.GetNormalsAttr().Get())
        x,y,z = points.T
        # On the men's rigs, follow the narrow nasal bridge up between the
        # sockets. The women's correction ends beside the nose and lips.
        upper = eye if cheeks_only else eye+.023*(1-smooth(.010,.026,abs(x)))
        weight = strength*smooth(eye-.150,eye-.110,y)*(1-smooth(upper-.016,upper+.008,y))
        if cheeks_only:
            weight *= smooth(.018,.039,abs(x))
        orbit = np.exp(-((abs(x)-.030)/.024)**4-((y-eye)/.017)**4)
        weight *= (1-orbit)*(1-smooth(head_z-.030,head_z-.002,z))
        ids = np.flatnonzero(weight)
        if not len(ids): continue
        def uv(m):
            return np.asarray(UsdGeom.PrimvarsAPI(m).GetPrimvar("st").Get())
        st, other = uv(mesh),uv(ref)
        if np.array_equal(st,other):
            matches = ids
        else:
            # Styled scalps can split off a few polygons, changing point
            # indices. Their inherited UVs still identify the same landmarks.
            by_uv = {}
            for i,coord in enumerate(other):
                by_uv.setdefault(tuple(coord),[]).append(i)
            matches = []
            for i in ids:
                candidates = by_uv[tuple(st[i])]
                matches.append(min(candidates,key=lambda j:np.linalg.norm(target[j]-points[i])))
        blend = weight[ids,None]
        points[ids] += blend*(target[matches]-points[ids])
        normals[ids] += blend*(target_normals[matches]-normals[ids])
        normals[ids] /= np.maximum(1e-12,np.linalg.norm(normals[ids],axis=1)[:,None])
        mesh.GetPointsAttr().Set(Vt.Vec3fArray.FromNumpy(points))
        mesh.GetNormalsAttr().Set(Vt.Vec3fArray.FromNumpy(normals))


def refine_eyes(stage):
    """Round the polygonal eye surface while retaining each iris UV island."""
    mesh = UsdGeom.Mesh.Get(stage,"/Athlete/Eyes")
    pts = np.asarray(mesh.GetPointsAttr().Get())
    norm = np.asarray(mesh.GetNormalsAttr().Get())
    st = UsdGeom.PrimvarsAPI(mesh).GetPrimvar("st")
    uv = np.asarray(st.Get())
    faces = np.asarray(mesh.GetFaceVertexIndicesAttr().Get()).reshape(-1,3)
    # Each globe is rigidly bound to its own gaze joint. Fit its centre
    # separately so the new vertices follow the original optical surface.
    binding = UsdSkel.BindingAPI(mesh)
    indices = np.asarray(binding.GetJointIndicesPrimvar().Get()).reshape(-1,4)
    centers = {}
    for joint in np.unique(indices[:,0]):
        points = pts[indices[:,0]==joint]
        system = np.column_stack([2*points,np.ones(len(points))])
        centers[joint] = np.linalg.lstsq(system,(points*points).sum(1),rcond=None)[0][:3]
    positions,normals,coords,bones = list(pts),list(norm),list(uv),list(indices)
    edges,refined = {},[]
    def midpoint(i,j):
        key = tuple(sorted((i,j)))
        if key not in edges:
            center = centers[indices[i,0]]
            a,b = pts[i]-center,pts[j]-center
            direction = (a+b)/np.linalg.norm(a+b)
            radius = .5*(np.linalg.norm(a)+np.linalg.norm(b))
            edges[key] = len(positions)
            positions.append(center+direction*radius)
            normals.append(direction)
            coords.append((uv[i]+uv[j])*.5)
            bones.append(indices[i])
        return edges[key]
    for a,b,c in faces:
        ab,bc,ca = midpoint(a,b),midpoint(b,c),midpoint(c,a)
        refined.extend(((a,ab,ca),(ab,b,bc),(ca,bc,c),(ab,bc,ca)))
    mesh.GetPointsAttr().Set(Vt.Vec3fArray.FromNumpy(np.asarray(positions,dtype='f')))
    mesh.GetNormalsAttr().Set(Vt.Vec3fArray.FromNumpy(np.asarray(normals,dtype='f')))
    st.Set(Vt.Vec2fArray.FromNumpy(np.asarray(coords,dtype='f')))
    mesh.GetFaceVertexCountsAttr().Set(Vt.IntArray.FromNumpy(np.full(len(refined),3,dtype='i')))
    mesh.GetFaceVertexIndicesAttr().Set(Vt.IntArray.FromNumpy(np.asarray(refined,dtype='i').ravel()))
    binding.GetJointIndicesPrimvar().Set(Vt.IntArray.FromNumpy(np.asarray(bones,dtype='i').ravel()))
    weights = np.zeros((len(bones),4),dtype='f');weights[:,0] = 1
    binding.GetJointWeightsPrimvar().Set(Vt.FloatArray.FromNumpy(weights.ravel()))


def bake(name, src, dst):
    stage = Usd.Stage.Open(str(src))
    rig = UsdSkel.Skeleton.Get(stage,"/Athlete/Rig")
    base = np.array(rig.GetBindTransformsAttr().Get())
    paths = list(rig.GetJointsAttr().Get())
    lookup = {str(path):i for i,path in enumerate(paths)}
    tags = [str(path).split("/")[-1] for path in paths]
    anchors = dict(zip(tags,base[:,3,:3]))
    def vertices(part):
        return np.array(UsdGeom.Mesh.Get(stage,"/Athlete/"+part).GetPointsAttr().Get())
    scalp = vertices("Skin")[:,1].max()
    if stage.GetPrimAtPath("/Athlete/HairRoots"):
        scalp = max(scalp,vertices("HairRoots")[:,1].max())
    sculpt = Sculpt(name,anchors,vertices("Shoe")[:,1].min(),scalp)
    # Flatten the source archive so the new stage has its own writable layer.
    with TemporaryDirectory() as folder:
        path = Path(folder)/"athlete.usdc"
        stage.Flatten().Export(str(path))
        stage = Usd.Stage.Open(str(path))
        rig = UsdSkel.Skeleton.Get(stage,"/Athlete/Rig")
        refine_eyes(stage)
        author(stage,name,anchors,{tag:i for i,tag in enumerate(tags)})
        if name in MIDFACE_BLEND:
            neutral = "Woman" if name in WAIST_GAIN else "Man"
            reference = Usd.Stage.Open(str(src.with_name(f"Court{neutral}.usdz")))
            balance_midface(stage,reference,anchors["eyeR"][1],anchors["head"][2],
                            MIDFACE_BLEND[name],cheeks_only=name in WAIST_GAIN)
        # A sleeve or wrist can share a waist vertex's height and lateral
        # position in bind space. Only expand skin and cloth carried by the torso.
        torso = np.array([tag in {"pelvis","waist","chest"} or
                         tag.startswith(("hipCap","hem","drape","seamTop","seamHem"))
                         for tag in tags],dtype=float)
        bind = base.copy()
        for i,tag in enumerate(tags):
            if tag != "root":
                bind[i,3,:3] = sculpt(base[i:i+1,3,:3],tag,torso[i])[0]
        rest = bind.copy()
        for i,key in enumerate(paths):
            parent = str(key).rpartition("/")[0]
            if parent:
                rest[i] = bind[i] @ np.linalg.inv(bind[lookup[parent]])
        rig.GetBindTransformsAttr().Set(Vt.Matrix4dArray.FromNumpy(bind))
        rig.GetRestTransformsAttr().Set(Vt.Matrix4dArray.FromNumpy(rest))
        for prim in stage.Traverse():
            if not prim.IsA(UsdGeom.Mesh): continue
            mesh = UsdGeom.Mesh(prim)
            points = np.array(mesh.GetPointsAttr().Get(),dtype=float)
            surface = prim.GetName()
            torso_weight = 0
            if name in WAIST_GAIN:
                binding = UsdSkel.BindingAPI(mesh)
                indices = np.asarray(binding.GetJointIndicesPrimvar().Get()).reshape(len(points),-1)
                weights = np.asarray(binding.GetJointWeightsPrimvar().Get()).reshape(indices.shape)
                torso_weight = (torso[indices]*weights).sum(axis=1)
            moved = sculpt(points,surface,torso_weight)
            mesh.GetPointsAttr().Set(Vt.Vec3fArray.FromNumpy(moved.astype('f')))
            mesh.GetExtentAttr().Set([Gf.Vec3f(*moved.min(axis=0)),Gf.Vec3f(*moved.max(axis=0))])
            normals = np.array(mesh.GetNormalsAttr().Get())
            # Preserve material-boundary smoothing by transporting the normal
            # with the inverse transpose of the local deformation gradient.
            cols=[(sculpt(points+axis*.00005,surface,torso_weight)-moved)/.00005 for axis in np.eye(3)]
            n=sum(np.cross(cols[(i+1)%3],cols[(i+2)%3])*normals[:,i,None] for i in range(3))
            n /= np.maximum(1e-12,np.linalg.norm(n,axis=1)[:,None])
            mesh.GetNormalsAttr().Set(Vt.Vec3fArray.FromNumpy(n.astype('f')))
        join_neck_normals(stage,bind[tags.index("eyeR"),3,1])
        if name in WAIST_GAIN:
            join_womens_jaw(stage,bind[tags.index("eyeR"),3,1])
        refresh_hair(stage,name)
        stage.GetRootLayer().Save()
        package = Path(folder)/dst.name
        if not UsdUtils.CreateNewUsdzPackage(Sdf.AssetPath(str(path)), str(package)): raise RuntimeError(name)
        with ZipFile(package) as archive:
            assert archive.testzip() is None
        dst.write_bytes(package.read_bytes())


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("templates",type=Path)
    parser.add_argument("players",type=Path)
    args=parser.parse_args()
    if args.templates.resolve()==args.players.resolve(): parser.error("Use a separate directory for the fitted templates.")
    args.players.mkdir(parents=True,exist_ok=True)
    for name,profile in PROFILES.items():
        bake(name,args.templates/f"Court{profile[0]}.usdz",args.players/f"Court{name}.usdz")

if __name__=="__main__":
    main()
