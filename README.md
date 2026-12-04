# GalaxiaXR

An iPhone AR app for FRC teams. Point your phone at the field, and GalaxiaXR lines up a virtual
copy of the field **from the AprilTags it sees**, then draws your robot where it *thinks* it is
next to where it *should* be. You can walk around the robot while it drives and see path
following, odometry drift and vision problems right on the carpet.

Built for iPhone 17 Pro Max (works on any iPhone with ARKit; LiDAR models are more accurate).

## What it does

**Field alignment from AprilTags**
- Detects FRC 36h11 tags with the AprilTag 3 library on every camera frame (about 15 per second).
- Solves each tag's pose, sharpens the range with LiDAR depth when it agrees, and places it in
  ARKit's world.
- Fits the official WPILib field layout to everything it has seen: a weighted 4-DOF fit
  (yaw + position, ARKit already knows which way is down) with outlier rejection. One tag
  is enough to start. More tags, further apart, makes it tighter.
- Keeps refining as you walk (fixes ARKit drift), or lock it in place.
- Quality readout ("4 tags · ±1.8 cm") and a per-tag breakdown.
- **Practice field survey:** shows which tags are mounted away from the official spot, and
  exports a WPILib layout JSON with what the phone measured.
- No tags? Place the field by hand at full size, or as a 1:20 **tabletop** model.

**Real 3D robot models**
- A built-in swerve bot (bumpers in alliance color, swerve modules, elevator, intake), sized to
  your robot in Settings.
- Import your team's CAD in **AdvantageScope's robot format**: a folder with `config.json`,
  `model.glb` and `model_0.glb`, `model_1.glb`… for moving parts. The same folder works in both
  apps. A single `.glb` works too.
- Articulated components follow a robot-relative `Pose3d[]` topic, exactly like AdvantageScope
  (`zeroedRotations` / `zeroedPosition` in the config).
- In-app 90° turns and position offsets for models that import sideways, saved back to `config.json`.
- The target ghost uses the same model, drawn see-through.

**Robot vs. target**
- Connects straight to the robot over NetworkTables 4 (no laptop needed), or to a simulator.
- Solid robot at the actual pose, see-through "ghost" at the target pose, and a line between them
  that turns yellow/red as the error grows.
- Live error card: distance, heading, forward/left offset in the robot's frame, 10 s RMS and max,
  and a sparkline with your limit drawn in.
- Floating label above the robot in AR.
- Vibrates when the error passes your limit.
- Planned path (PathPlanner/Choreo trajectories) and the trail the robot actually drove.
- Extra pose topics as colored markers: vision estimates, other robots, game pieces.
- Bumper color follows the alliance from FMS info; shows Disabled/Auto/Teleop/E-stop.

**Tools**
- **Measure:** tap the floor for field coordinates, tap twice for a distance.
- **Send:** tap the floor to publish a `struct:Pose2d` to `/GalaxiaXR/TapTarget`. Have your robot
  drive there to test go-to-pose code.
- **Sessions:** record everything, replay it on the field with a scrubber and 0.25×–2× speed,
  share it, or export a CSV of actual vs. target with errors.
- **Screen recording** of the AR view.
- **Demo robot** so you can try everything with no robot.
- Hide virtual objects behind real ones (LiDAR occlusion).

## Data it reads

| What | Default topic | Types |
| --- | --- | --- |
| Robot pose | `/AdvantageKit/RealOutputs/Odometry/Robot` | `struct:Pose2d`, `struct:Pose3d`, `double[]` |
| Target pose | `/PathPlanner/targetPose` | same |
| Planned path | `/PathPlanner/activePath` | `struct:Pose2d[]`, `double[]` |
| Mechanism components | (off) | `struct:Pose3d[]` |
| Alliance / mode | `/FMSInfo/IsRedAlliance`, `/FMSInfo/FMSControlData` | |

Change any of them in **Settings → Data**. When connected, the picker lists every pose topic the
robot publishes. Poses use the WPILib blue-origin field frame.

If you set a target yourself, publish it from robot code, for example with AdvantageKit:

```java
Logger.recordOutput("Odometry/Robot", drive.getPose());
Logger.recordOutput("Drive/TargetPose", targetPose); // then pick this topic in the app
```

## Install on your iPhone

Apple only lets apps onto an iPhone if they're signed, so there are three ways in. All of them
work with a free Apple ID (free signing expires after 7 days; just reinstall).

### Option A: no Mac, using Windows or a Mac (Sideloadly)

1. Download **GalaxiaXR.ipa** from the [latest release](https://github.com/DavidMasin/GalaxiaXR/releases/tag/latest).
   GitHub builds it automatically on every change.
2. Install [Sideloadly](https://sideloadly.io) on your computer (on Windows also install iTunes and
   iCloud from apple.com, not the Microsoft Store).
3. Plug the iPhone in with a cable, tap **Trust** on the phone.
4. Drag the .ipa into Sideloadly, enter your Apple ID, press **Start**.
5. On the iPhone: Settings → General → VPN & Device Management → your Apple ID → **Trust**.
6. Turn on Developer Mode if iOS asks (Settings → Privacy & Security → Developer Mode), restart.

AltStore works the same way if you prefer it.

### Option B: build it yourself on a Mac (Xcode)

You need Xcode 16 or newer.

```sh
brew install xcodegen
git clone https://github.com/DavidMasin/GalaxiaXR.git
cd GalaxiaXR
xcodegen generate
open GalaxiaXR.xcodeproj
```

In Xcode: Settings → Accounts → add your Apple ID. Then select the **GalaxiaXR** target →
*Signing & Capabilities* → pick your team (Personal Team is fine). If it complains the bundle id is
taken, change it to something unique like `com.yourname.galaxiaxr`. Plug in the iPhone, pick it as
the run destination, press Run. Then do steps 5 and 6 above.

### Option C: TestFlight (for the whole team)

With a paid Apple Developer account ($99/year) you can archive in Xcode and upload to TestFlight,
then everyone on the team installs it from the TestFlight app and it doesn't expire after 7 days.

Every push is also built and tested by GitHub Actions (see `.github/workflows/build.yml`).

## Using it at the field

1. Join the robot's Wi-Fi. In Settings, enter your team number (or the simulator's IP).
2. Point the phone at an AprilTag. The field appears. Look at two or three more tags on different
   walls until the pill says *Good* or *Excellent*.
3. Optional: lock the alignment from the Align menu.
4. Enable the robot and watch the ghost vs. the real robot.

Tips: tags 1–4 m away work best. If the field looks off, open the alignment details: an orange tag
is one that doesn't match the layout (moved, or a different field version). Ignore it in Settings.

## Adding your robot's 3D model

1. Export your robot from CAD as binary glTF (`.glb`). AdvantageScope's docs have a step-by-step
   guide (Onshape → glTF). Keep mechanisms that move as separate files.
2. Put the files in one folder: `model.glb` for the robot without moving parts, `model_0.glb`,
   `model_1.glb`… for moving parts, and an optional `config.json`:

   ```json
   {
     "name": "Our 2026 robot",
     "rotations": [{ "axis": "x", "degrees": 90 }, { "axis": "z", "degrees": 90 }],
     "position": [0, 0, 0],
     "components": [{ "zeroedRotations": [], "zeroedPosition": [0.25, 0, -0.3] }]
   }
   ```
3. Send the folder to the phone (AirDrop or iCloud Drive) and pick it in
   **Settings → Robot → 3D model → Import**. If it shows up sideways, use *Adjust orientation*.
4. For moving parts, publish one robot-relative `Pose3d` per part, for example
   `Logger.recordOutput("Mechanism/Components", new Pose3d[] { elevatorPose, armPose });`, and pick that
   topic under **Settings → Data → Mechanism component poses**.

Phones handle a few hundred thousand triangles comfortably. Simplify very detailed CAD before
exporting. Compressed glTF (Draco/meshopt) isn't supported.

## How the alignment works

For every frame the detector returns tag corners. `estimate_tag_pose` gives the tag's pose in the
camera frame; if LiDAR depth at the tag center agrees within 20% it replaces the range. The pose is
moved into ARKit's world with the camera transform (`TagGeometry.worldPoseOfTag`).

`FieldAligner` keeps the last 30 s of sightings per tag, takes a robust average for each tag, then
solves for the field-to-world transform with a weighted 2D Procrustes fit on the tag centers plus
the tag face directions (so a single tag gives a full answer). Tags whose residual is far above
the median are dropped and the fit is redone. The app eases between fits so it never jumps.

The math lives in `Packages/GalaxiaKit` with unit tests, including a synthetic camera render that
checks detection, pose and frame conventions end to end.

## Project layout

```
GalaxiaXR/                 iOS app (SwiftUI + ARKit + RealityKit)
  App/AppModel.swift       state, NT data routing, recording, replay, demo
  AR/                      AR session, tag pipeline, RealityKit scene
  UI/                      HUD, settings, alignment details, sessions
Packages/GalaxiaKit/
  CAprilTag                AprilTag 3 C library (tag36h11 only) + a tiny C API
  AprilTagKit              Swift wrapper
  GalaxiaCore              NT4 client, MessagePack, WPILib struct decoding, field layouts,
                           alignment solver, error tracking, recordings, glTF (.glb) loader,
                           AdvantageScope robot config, built-in robot model
project.yml                XcodeGen spec
```

## Credits

- AprilTag 3 by the APRIL Robotics Laboratory, University of Michigan (BSD 2-Clause),
  see `Packages/GalaxiaKit/Sources/CAprilTag/LICENSE-apriltag.md`.
- 2026 REBUILT AprilTag layouts from WPILib (BSD 3-Clause).
- Inspired by the idea of AR robot visualization popularized in the FRC community. GalaxiaXR is an
  independent project with its own code.
